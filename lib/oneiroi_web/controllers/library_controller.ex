defmodule OneiroiWeb.LibraryController do
  use OneiroiWeb, :controller

  alias Oneiroi.Seshat
  alias OpenApiSpex.{Reference, Schema}

  tags(["library"])

  plug(OneiroiWeb.Plugs.Witnessed, site: :agathos_daimon_web_library_not_witnessed)

  # Raw noun histories and legacy portrait versions never cross the
  # witness route. The noun endpoint projects their readable history.
  plug :projected_only

  defp projected_only(%{params: %{"path" => [folder | _]}} = conn, _)
       when folder in ["portraits", "nouns"] do
    conn |> send_resp(404, "") |> halt()
  end

  defp projected_only(conn, _), do: conn

  operation(:nouns,
    summary: "Nouns and their histories under the witness's direct read rights",
    parameters: [id: [in: :path, type: :string]],
    responses: [ok: {"Noun documents", "application/json", %Schema{type: :object}}]
  )

  def nouns(conn, %{"id" => id}) do
    {docs, _} = Seshat.noun_book(id, {:witness, actor(conn).id}, :outside)
    # An event's page reads its occurrences as his view reaches them (screen:next-records).
    home = Seshat.event_home(id)
    docs = Enum.map(docs, &Seshat.event_page(&1, home))
    {rows, _} = Seshat.noun_book_load(id)
    proposals = for e <- rows, e["op"] == "propose_kind", do: e["kind"]
    decided = for e <- rows, e["op"] in ~w(approve_kind refuse_kind), do: e["kind"]

    conn
    |> put_resp_header("cache-control", "no-store")
    |> json(%{
      documents: docs,
      proposals: Enum.uniq(proposals -- decided),
      goals: goals(id, rows)
    })
  end

  # His GOALS.md list, his framing and the migration's summary
  # (agathos-daimon#78, kumbukumbu/memory#11): his own, read whole.
  defp goals(id, rows) do
    rows = Seshat.noun_book_live(id, rows)

    %{
      cut_over: not is_nil(Oneiroi.AgathosDaimon.goals_cut_over(id)),
      list: Seshat.goals_list(rows),
      framing: Seshat.goals_framing_all(rows),
      migrated: Enum.find(rows, &(&1["op"] == "migrated"))
    }
  end

  # His own acts on a goal or project (kumbukumbu/memory#7): starting
  # one, his statement, its domains, his answers, his list and framing, and
  # merging or splitting two nouns that both carry his statement.
  @statement_ops ~w(create state withdraw domain answer_wording confirm rewrite dismiss adopt decline_offer list framing sign_side merge split)
  @statement_fields ~w(op noun name kind part text status replaced_by revises domain person accept statement_part side entries group other links)

  operation(:statement,
    summary:
      "The witness writes his own statement on a goal or project, and answers what is offered to him",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"One act of his", "application/json",
       %Schema{
         type: :object,
         required: [:op],
         properties: %{op: %Schema{type: :string, enum: @statement_ops}}
       }},
    responses: [ok: {"The rows written", "application/json", %Schema{type: :object}}]
  )

  def statement(conn, %{"id" => id, "op" => op} = params) when op in @statement_ops do
    case Seshat.noun_write(id, Map.take(params, @statement_fields), actor(conn)) do
      {:ok, rows} -> json(conn, %{rows: rows})
      other -> refused(conn, other)
    end
  end

  def statement(conn, _),
    do:
      conn
      |> put_status(422)
      |> json(%{error: "Name one of his acts: " <> Enum.join(@statement_ops, ", ") <> "."})

  operation(:noun_kind,
    summary: "Decide a proposed noun kind",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"A kind decision", "application/json",
       %Schema{
         type: :object,
         required: [:kind, :agree],
         properties: %{kind: %Schema{type: :string}, agree: %Schema{type: :boolean}}
       }},
    responses: [ok: {"Decision", "application/json", %Schema{type: :object}}]
  )

  def noun_kind(conn, %{"id" => id, "kind" => kind, "agree" => agree}) when is_boolean(agree) do
    op = if agree, do: "approve_kind", else: "refuse_kind"

    case Seshat.noun_write(id, %{"op" => op, "kind" => kind}, actor(conn)) do
      {:ok, _} -> json(conn, %{agreed: agree})
      other -> refused(conn, other)
    end
  end

  def noun_kind(conn, _),
    do: conn |> put_status(422) |> json(%{error: "Give the kind and agree."})

  operation(:index,
    summary:
      "The library: the kinds registry, every registered document with its status, the files waiting to be adopted, the latest index runs",
    parameters: [id: [in: :path, type: :string]],
    responses: [
      ok:
        {"the library", "application/json",
         %Reference{"$ref": "#/components/schemas/LibraryIndex"}}
    ]
  )

  def index(conn, %{"id" => id}) do
    json(conn, %{
      # Her shelf (seshat#51): the system's kinds, then her own, whose
      # folders the Records tree shows.
      kinds: Seshat.kinds(id),
      documents:
        id
        |> Seshat.documents()
        |> Enum.reject(&String.starts_with?(&1.path, ["portraits/", "nouns/"]))
        |> Enum.map(&document/1),
      unadopted: Seshat.unadopted(id),
      runs: id |> Seshat.index_runs(5) |> Enum.map(&run/1)
    })
  end

  operation(:show,
    summary:
      "A document: its row, its content, its references resolved now, its discussions; `at` a commit of her repository reads its words at that commit (seshat/library#3), an unknown commit or one without the path refused by name, never answered at her latest; `commit` names the commit answered and `head` the one that last changed the path",
    parameters: [
      id: [in: :path, type: :string],
      path: [in: :path, type: :string],
      at: [in: :query, type: :string, required: false]
    ],
    responses: [ok: {"the document", "application/json", %Schema{type: :object}}]
  )

  def show(conn, %{"id" => id, "path" => path} = params) do
    path = Enum.join(path, "/")

    case read_at(id, path, params["at"]) do
      {:ok, %{document: row, content: content, discussions: discussions} = read} ->
        json(conn, %{
          # The commit answered and the one that last changed the path
          # (seshat/library#3): the same at her latest.
          commit: read.commit,
          head: read.head,
          document: document(row),
          content: content,
          use_citations:
            OneiroiWeb.OutputCitations.for_turn(
              actor(conn),
              id,
              Seshat.writing_turn(id, row.path, content),
              nil
            ),
          # The witness's edit lease on it, held or taken, or null
          # (seshat#55): shown to both parties.
          lease: Seshat.lease(id, path),
          references: Seshat.references(id, path, reader: actor(conn)),
          discussions:
            Enum.map(discussions, &%{session_key: &1.session_key, opened_at: &1.opened_at})
        })

      other ->
        respond(conn, other)
    end
  end

  # A commit names a version, never a reader (seshat/library#3): read at
  # it when one is given, else at her latest.
  defp read_at(id, path, at) when is_binary(at) and at != "", do: Seshat.document_at(id, path, at)

  defp read_at(id, path, _latest) do
    with {:ok, read} <- Seshat.document(id, path) do
      head = Seshat.document_last_changed(id, read.document.path)
      {:ok, Map.merge(read, %{commit: head, head: head})}
    end
  end

  operation(:download,
    summary:
      "A document's file, raw (seshat#50): the bytes as the repository holds them, read the way the document view reads them, as an attachment, always bytes to save",
    parameters: [id: [in: :path, type: :string], path: [in: :path, type: :string]],
    responses: [ok: {"the file", "application/octet-stream", %Schema{type: :string}}]
  )

  def download(conn, %{"id" => id, "path" => path}) do
    path = Enum.join(path, "/")

    case Seshat.document(id, path) do
      {:ok, %{content: content}} ->
        # Always bytes to save, never a page to render: a document's
        # words are hers and the browser must not run them.
        send_download(conn, {:binary, content},
          filename: download_name(path),
          content_type: "application/octet-stream"
        )

      other ->
        respond(conn, other)
    end
  end

  # The file's own name, safe in a header.
  defp download_name(path),
    do: path |> Path.basename() |> String.replace(~r/[^A-Za-z0-9._-]/, "_")

  operation(:write,
    summary:
      "Write a file through the flow; the path says the kind; `note` is what you say of this version (seshat#54), and a write to a path you hold a lease on renews it (seshat#55). It answers once the file and its own row are written (title, status, hash, citations); indexing for search follows in a job, so a search may miss the new words for a moment (seshat/library#5)",
    parameters: [id: [in: :path, type: :string], path: [in: :path, type: :string]],
    request_body:
      {"the file", "application/json",
       %Schema{
         type: :object,
         required: [:content],
         properties: %{content: %Schema{type: :string}, note: %Schema{type: :string}}
       }},
    responses: [ok: {"what happened", "application/json", %Schema{type: :object}}]
  )

  def write(conn, %{"id" => id, "path" => path} = params) do
    note = if is_binary(params["note"]), do: params["note"]

    case Seshat.write(
           id,
           Enum.join(path, "/"),
           to_string(params["content"] || ""),
           actor(conn),
           note: note
         ) do
      {:ok, result} -> json(conn, result)
      other -> respond(conn, other)
    end
  end

  operation(:paste,
    summary:
      "Paste a conversation of yours with another person into her human-correspondence/ (seshat#65): `with` (whom it is with) and an optional `title` start a new document, never over one there; `path` names one there to add to, under a dated heading (seshat#66). Written as you with a note; it answers once the file and its own row are written, and indexing for search follows in a job (seshat/library#5)",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the paste", "application/json",
       %Schema{
         type: :object,
         required: [:text],
         properties: %{
           text: %Schema{type: :string},
           path: %Schema{type: :string},
           with: %Schema{type: :string},
           title: %Schema{type: :string}
         }
       }},
    responses: [ok: {"what happened", "application/json", %Schema{type: :object}}]
  )

  def paste(conn, %{"id" => id} = params) do
    attrs = Map.take(params, ["text", "path", "with", "title"])

    case Seshat.paste_correspondence(id, attrs, actor(conn)) do
      {:ok, result} -> json(conn, result)
      other -> respond(conn, other)
    end
  end

  operation(:versions,
    summary:
      "A document's versions, newest first (seshat#54): each `{version (the words' SHA-256), act, at, actor {kind, id} | null, note, bytes, commit, committed_at, current, restorable}`, from the repository's history joined to the library's record of who wrote what; `current` is the hash of the file now. Identity files (SOUL.md and the rest) by name.",
    parameters: [id: [in: :path, type: :string], path: [in: :path, type: :string]],
    responses: [ok: {"the versions", "application/json", %Schema{type: :object}}]
  )

  def versions(conn, %{"id" => id, "path" => path}) do
    path = Enum.join(path, "/")

    case Seshat.versions(id, path) do
      # With the draft public last (seshat/library#20), the commit, or null.
      {:ok, versions} ->
        json(conn, Map.put(versions, :published, Seshat.published_latest(id, path)))

      other ->
        respond(conn, other)
    end
  end

  operation(:publish_draft,
    summary:
      "Publish a draft to the household (seshat/library#20): a witness's own file in their name-folder, human/<name>/, at one commit (none: its latest); while the file is published, only a draft after the one published. Recorded on this resident's library stream; a markdown file gets the publication in its front matter (`marked`: written, not_markdown or not_written), a commit of its own that is no new draft; `recorded_late: true` means it is recorded and the read copy was still catching up",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the draft", "application/json",
       %Schema{
         type: :object,
         required: [:path],
         properties: %{
           path: %Schema{type: :string},
           commit: %Schema{type: :string},
           note: %Schema{type: :string}
         }
       }},
    responses: [ok: {"published", "application/json", %Schema{type: :object}}]
  )

  def publish_draft(conn, %{"id" => id} = params) do
    case Seshat.publish(
           id,
           to_string(params["path"] || ""),
           params["commit"],
           params["note"],
           actor(conn)
         ) do
      {:ok, published} -> json(conn, published)
      other -> respond(conn, other)
    end
  end

  operation(:unpublish_draft,
    summary:
      "Unpublish a file (seshat/library#21): a witness's own file in their name-folder, human/<name>/; none of its published commits is the household's to read any more, and its published: front matter is removed. Answers the commit public last",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the file", "application/json",
       %Schema{
         type: :object,
         required: [:path],
         properties: %{path: %Schema{type: :string}, note: %Schema{type: :string}}
       }},
    responses: [ok: {"unpublished", "application/json", %Schema{type: :object}}]
  )

  def unpublish_draft(conn, %{"id" => id} = params) do
    case Seshat.unpublish(id, to_string(params["path"] || ""), params["note"], actor(conn)) do
      {:ok, unpublished} -> json(conn, unpublished)
      other -> respond(conn, other)
    end
  end

  operation(:published,
    summary:
      "The documents published in this resident's repository now (seshat/library#22), newest publication first, each once at the path it holds now: `{items: [{path, commit, at, by, note}], total}`, `limit` (at most 200) from `offset`",
    parameters: [
      id: [in: :path, type: :string],
      offset: [in: :query, type: :integer],
      limit: [in: :query, type: :integer]
    ],
    responses: [ok: {"the publications", "application/json", %Schema{type: :object}}]
  )

  def published(conn, %{"id" => id} = params) do
    offset = max(int(params["offset"], 0), 0)
    limit = int(params["limit"], 50) |> max(1) |> min(200)
    {rows, total} = Seshat.published_list(id, offset, limit)
    items = Enum.map(rows, &Map.take(&1, [:path, :commit, :at, :by, :note]))
    json(conn, %{items: items, total: total})
  end

  defp int(nil, default), do: default
  defp int(n, _default) when is_integer(n), do: n

  defp int(text, default) do
    case Integer.parse(to_string(text)) do
      {n, ""} -> n
      _ -> default
    end
  end

  operation(:version,
    summary: "One version's words, by its hash (seshat#54)",
    parameters: [
      id: [in: :path, type: :string],
      path: [in: :path, type: :string],
      version: [in: :query, type: :string]
    ],
    responses: [ok: {"the words", "application/json", %Schema{type: :object}}]
  )

  def version(conn, %{"id" => id, "path" => path} = params) do
    path = Enum.join(path, "/")

    case Seshat.version(id, path, params["version"]) do
      {:ok, content} -> json(conn, %{path: path, version: params["version"], content: content})
      other -> respond(conn, other)
    end
  end

  operation(:diff,
    summary:
      "The line diff between two versions (seshat#54): `from` a version's hash, `to` another or omitted for the file now; `{path, from, to, added, removed, runs: [{op: eq | del | ins, lines}]}`",
    parameters: [
      id: [in: :path, type: :string],
      path: [in: :path, type: :string],
      from: [in: :query, type: :string],
      to: [in: :query, type: :string]
    ],
    responses: [ok: {"the diff", "application/json", %Schema{type: :object}}]
  )

  def diff(conn, %{"id" => id, "path" => path} = params) do
    to = if params["to"] in [nil, ""], do: nil, else: params["to"]

    case Seshat.version_diff(id, Enum.join(path, "/"), params["from"], to) do
      {:ok, diff} -> json(conn, diff)
      other -> respond(conn, other)
    end
  end

  operation(:restore,
    summary:
      "Restore a version (seshat#54): the write the normal path makes, `{path, version, written}`; an identity file after first contact is filed as the soul-edit proposal instead, 202 with `{path, version, proposed: ref}`",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"which version", "application/json",
       %Schema{
         type: :object,
         required: [:path, :version],
         properties: %{
           path: %Schema{type: :string},
           version: %Schema{type: :string},
           note: %Schema{type: :string}
         }
       }},
    responses: [
      ok: {"written", "application/json", %Schema{type: :object}},
      accepted: {"proposed", "application/json", %Schema{type: :object}}
    ]
  )

  def restore(conn, %{"id" => id} = params) do
    case Seshat.restore(
           id,
           to_string(params["path"] || ""),
           params["version"],
           params["note"],
           actor(conn)
         ) do
      {:ok, %{proposed: _} = proposed} -> conn |> put_status(202) |> json(proposed)
      {:ok, restored} -> json(conn, restored)
      other -> respond(conn, other)
    end
  end

  operation(:leases,
    summary: "The edit leases on the library, held or taken (seshat#55)",
    parameters: [id: [in: :path, type: :string]],
    responses: [ok: {"leases", "application/json", %Schema{type: :array}}]
  )

  def leases(conn, %{"id" => id}), do: json(conn, Seshat.leases(id))

  operation(:acquire_lease,
    summary:
      "Acquire the edit lease on a path for your editor, or renew your own (seshat#55): `{path, holder_id, state, acquired_at, renewed_at, takeable_at, takeable, waiting_at, has_draft, taken_at, kept_at}`; 422 `seshat_lease_held` while another account holds it",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the path", "application/json",
       %Schema{type: :object, required: [:path], properties: %{path: %Schema{type: :string}}}},
    responses: [ok: {"the lease", "application/json", %Schema{type: :object}}]
  )

  def acquire_lease(conn, %{"id" => id} = params) do
    case Seshat.acquire_lease(id, to_string(params["path"] || ""), actor(conn)) do
      {:ok, lease} -> json(conn, lease)
      other -> respond(conn, other)
    end
  end

  operation(:renew_lease,
    summary:
      "Renew your lease while you write, with your unsaved draft (seshat#55); 409 `seshat_lease_taken` with `kept_at` once the resident's write took it",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the path and the draft", "application/json",
       %Schema{
         type: :object,
         required: [:path],
         properties: %{path: %Schema{type: :string}, draft: %Schema{type: :string}}
       }},
    responses: [ok: {"the lease", "application/json", %Schema{type: :object}}]
  )

  def renew_lease(conn, %{"id" => id} = params) do
    draft = if is_binary(params["draft"]), do: params["draft"]

    case Seshat.renew_lease(id, to_string(params["path"] || ""), draft, actor(conn)) do
      {:ok, lease} -> json(conn, lease)
      other -> respond(conn, other)
    end
  end

  operation(:release_lease,
    summary: "Release your lease on a path, held or taken (seshat#55)",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the path", "application/json",
       %Schema{type: :object, required: [:path], properties: %{path: %Schema{type: :string}}}},
    responses: [no_content: "released"]
  )

  def release_lease(conn, %{"id" => id} = params),
    do: respond(conn, Seshat.release_lease(id, to_string(params["path"] || ""), actor(conn)))

  operation(:remove,
    summary:
      "Remove a scratch or human document (seshat#33): recorded with you as its actor; every other kind is kept",
    parameters: [id: [in: :path, type: :string], path: [in: :path, type: :string]],
    responses: [no_content: "removed"]
  )

  def remove(conn, %{"id" => id, "path" => path}) do
    case Seshat.remove(id, Enum.join(path, "/"), actor(conn)) do
      :ok -> send_resp(conn, 204, "")
      other -> respond(conn, other)
    end
  end

  operation(:move,
    summary:
      "Move a document from one path, and so one kind, to another, its bytes unchanged (seshat#39); a citation of the old path follows it, and nothing is overwritten",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"from and to", "application/json",
       %Schema{
         type: :object,
         required: [:from, :to],
         properties: %{from: %Schema{type: :string}, to: %Schema{type: :string}}
       }},
    responses: [ok: {"where it went", "application/json", %Schema{type: :object}}]
  )

  def move(conn, %{"id" => id, "from" => from, "to" => to})
      when is_binary(from) and is_binary(to) do
    case Seshat.move(id, from, to, actor(conn)) do
      {:ok, moved} -> json(conn, moved)
      other -> respond(conn, other)
    end
  end

  def move(conn, _params),
    do:
      respond(
        conn,
        {:error, Seshat.Error.new(:seshat_path_invalid, :seshat_web_move_paths_required)}
      )

  operation(:propose_classification,
    summary:
      "The witness proposes a document's classification (seshat#103): a declared domain, or none for the common room; whose life, his (witness) by default or hers (resident). It waits on her answer",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the proposal", "application/json",
       %Schema{
         type: :object,
         required: [:path],
         properties: %{
           path: %Schema{type: :string},
           domain: %Schema{type: :string, nullable: true},
           whose: %Schema{type: :string, enum: ["witness", "resident"]},
           note: %Schema{type: :string}
         }
       }},
    responses: [ok: {"what was proposed", "application/json", %Schema{type: :object}}]
  )

  def propose_classification(conn, %{"id" => id} = params) do
    actor = actor(conn)
    domain = params["domain"] |> to_string() |> String.trim()
    domain = if domain in ["", "none"], do: nil, else: domain

    person =
      if params["whose"] == "resident", do: "resident:" <> id, else: "account:" <> actor.id

    case Seshat.propose_classification(
           id,
           to_string(params["path"] || ""),
           person,
           domain,
           params["note"],
           actor
         ) do
      {:ok, result} -> json(conn, result)
      other -> respond(conn, other)
    end
  end

  operation(:adopt,
    summary: "Adopt a file made outside the flow, as it is",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the file", "application/json",
       %Schema{type: :object, required: [:path], properties: %{path: %Schema{type: :string}}}},
    responses: [ok: {"what happened", "application/json", %Schema{type: :object}}]
  )

  def adopt(conn, %{"id" => id} = params) do
    case Seshat.adopt(id, to_string(params["path"] || ""), actor(conn)) do
      {:ok, result} -> json(conn, result)
      other -> respond(conn, other)
    end
  end

  operation(:review,
    summary:
      "The review copy of a piece: the content with every reference resolved, and the references",
    parameters: [id: [in: :path, type: :string], path: [in: :path, type: :string]],
    responses: [ok: {"the review", "application/json", %Schema{type: :object}}]
  )

  def review(conn, %{"id" => id, "path" => path}) do
    case Seshat.review(id, Enum.join(path, "/")) do
      {:ok, review} -> json(conn, review)
      other -> respond(conn, other)
    end
  end

  operation(:publish_copy,
    summary: "The copy for publishing: frontmatter and citations stripped",
    parameters: [id: [in: :path, type: :string], path: [in: :path, type: :string]],
    responses: [ok: {"the copy", "application/json", %Schema{type: :object}}]
  )

  def publish_copy(conn, %{"id" => id, "path" => path}) do
    case Seshat.publish_copy(id, Enum.join(path, "/")) do
      {:ok, text} -> json(conn, %{content: text})
      other -> respond(conn, other)
    end
  end

  operation(:publish,
    summary: "Publish a piece at a URL (the witness's)",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the publication", "application/json",
       %Schema{
         type: :object,
         required: [:path, :url],
         properties: %{path: %Schema{type: :string}, url: %Schema{type: :string}}
       }},
    responses: [no_content: "published"]
  )

  def publish(conn, %{"id" => id} = params),
    do:
      respond(
        conn,
        Seshat.publish(id, to_string(params["path"] || ""), params["url"], actor(conn))
      )

  operation(:discuss,
    summary: "Link a session to a piece as its discussion",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the link", "application/json",
       %Schema{
         type: :object,
         required: [:path, :session_key],
         properties: %{path: %Schema{type: :string}, session_key: %Schema{type: :string}}
       }},
    responses: [no_content: "linked"]
  )

  def discuss(conn, %{"id" => id} = params),
    do:
      respond(
        conn,
        Seshat.discuss(
          id,
          to_string(params["path"] || ""),
          to_string(params["session_key"] || ""),
          actor(conn)
        )
      )

  operation(:run_index,
    summary: "Run the index now",
    parameters: [id: [in: :path, type: :string]],
    responses: [ok: {"the run", "application/json", %Schema{type: :object}}]
  )

  def run_index(conn, %{"id" => id}) do
    case Seshat.index(id, actor(conn)) do
      {:ok, figures} -> json(conn, figures)
      other -> respond(conn, other)
    end
  end

  operation(:search,
    summary: "Search the index: the nearest chunks to the query",
    parameters: [id: [in: :path, type: :string], q: [in: :query, type: :string]],
    responses: [
      ok:
        {"hits", "application/json",
         %Schema{type: :array, items: %Reference{"$ref": "#/components/schemas/LibraryHit"}}}
    ]
  )

  def search(conn, %{"id" => id} = params) do
    case Seshat.search(id, to_string(params["q"] || ""), actor(conn)) do
      # How the hits were read (seshat#198): exact, or approximate past
      # the search's bound; the body stays the hits.
      {:ok, hits, read} ->
        conn |> put_resp_header("x-oneiroi-search-read", Atom.to_string(read)) |> json(hits)

      other ->
        respond(conn, other)
    end
  end

  operation(:cited_by,
    summary: "The documents citing a target",
    parameters: [id: [in: :path, type: :string], target: [in: :query, type: :string]],
    responses: [ok: {"references", "application/json", %Schema{type: :array}}]
  )

  def cited_by(conn, %{"id" => id} = params),
    do: json(conn, Seshat.cited_by(id, to_string(params["target"] || ""), reader: actor(conn)))

  operation(:follow,
    summary:
      "Follow one citation for the signed-in reader (seshat#146, #147): its label, its notices and where it opens now, or why it does not resolve; `pinned=true` reads it as it stood at its pin",
    parameters: [
      id: [in: :path, type: :string],
      citation: [in: :query, type: :string, required: true],
      from: [
        in: :query,
        type: :string,
        description: "the citing document's path, whose occurrence's binding the follow reads by"
      ],
      pinned: [in: :query, type: :boolean]
    ],
    responses: [
      ok:
        {"the citation followed", "application/json",
         %Reference{"$ref": "#/components/schemas/CitationFollow"}}
    ]
  )

  def follow(conn, %{"id" => id} = params) do
    citation = to_string(params["citation"] || "")
    from = if is_binary(params["from"]) and params["from"] != "", do: {id, params["from"]}
    pinned = params["pinned"] in [true, "true"]

    json(
      conn,
      followed(citation, Seshat.follow(actor(conn), citation, from: from, pinned: pinned))
    )
  end

  defp followed(citation, {:ok, f}),
    do: %{
      citation: citation,
      resolved: true,
      label: f.label,
      notices: Enum.map(f.notices, &notice/1),
      opens: opened(f.opens),
      content: f.content,
      reason: nil,
      words: nil
    }

  defp followed(citation, {:unresolved, u}),
    do: %{
      citation: citation,
      resolved: false,
      label: nil,
      notices: [],
      opens: nil,
      content: nil,
      reason: u.reason && Atom.to_string(u.reason),
      words: u.words
    }

  defp notice(n), do: %{reason: Atom.to_string(n.reason), words: n.words, to: Map.get(n, :to)}

  defp opened(o) do
    Map.merge(
      %{
        scope: nil,
        path: nil,
        commit: nil,
        session: nil,
        turn: nil,
        key: nil,
        ref: nil,
        number: nil,
        act: nil,
        question: nil,
        respell: nil,
        section: nil,
        reply: nil
      },
      # The targets apsu#70 added: a letter's or a task's number, a step's
      # id, a question's citation and the question an old alias names.
      Map.take(o, [
        :scope,
        :kind,
        :path,
        :commit,
        :session,
        :turn,
        :key,
        :ref,
        :number,
        :act,
        :question,
        :respell,
        :section,
        :reply
      ])
    )
  end

  # ---- shapes ----

  defp document(d) do
    %{
      path: d.path,
      kind: d.kind,
      origin: d.origin,
      title: d.title,
      status: d.status,
      bytes: d.bytes,
      versions: d.versions,
      chunks: d.chunks,
      indexed_at: d.indexed_at,
      missing_at: d.missing_at,
      written_at: d.written_at,
      # When it was first registered (seshat#48): the library's created.
      created_at: d.registered_at,
      written_by: d.written_by_kind,
      published_url: d.published_url,
      published_at: d.published_at,
      # Why a keepsake mattered, in the resident's words (seshat#32).
      note: d.note,
      # Her classification (seshat#102) and his proposal waiting on her
      # (seshat#103), each null when there is none.
      classification:
        d.classified_at && %{person: d.class_person, domain: d.class_domain, at: d.classified_at},
      proposal:
        d.proposed_at &&
          %{
            person: d.proposed_person,
            domain: d.proposed_domain,
            note: d.proposed_note,
            at: d.proposed_at
          }
    }
  end

  defp run(r) do
    %{
      at: r.at,
      outcome: r.outcome,
      reason: r.reason,
      model: r.model,
      scanned: r.scanned,
      embedded: r.embedded,
      chunks: r.chunks,
      missing: r.missing,
      by: r.by_kind
    }
  end

  # A refusal of one of his acts says which check fired, the words the
  # page shows him (seshat_noun_invalid names the part, source or
  # recorder it refused).
  defp refused(conn, {:error, %{kind: :seshat_noun_invalid, details: details} = e}),
    do: error(conn, 422, %{e | meaning: Keyword.get(details, :named, e.meaning)})

  defp refused(conn, other), do: respond(conn, other)
end
