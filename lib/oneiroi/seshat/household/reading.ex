defmodule Oneiroi.Seshat.Household.Reading do
  @moduledoc """
  One path read (seshat#61, #64): a thread, a document, `CONTRACT.md`
  or `SHEET.md`, by path or by citation, and what a witness may see.

  An imported space (seshat#162) is read from the read model's rows by
  direct queries (`Household.Model`): the one thread, the one file, the
  threads on a document, a thread's reacts, never the whole house. At a
  pin the rows know (seshat#164) a thread is its posts then and a file
  unchanged since is its row; a file changed since is one read of the
  repository at the pin, and a commit the rows do not know (from before
  the import) is the repository's tree at it, its blobs from the rows.
  A space not yet imported is read from the repository as before.

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household.Changes
  alias Oneiroi.Seshat.Household.Edits
  alias Oneiroi.Seshat.Household.Retrieval
  alias Oneiroi.Seshat.Household.Units
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Turns
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.Space
  alias Oneiroi.SimaQian

  @contract "CONTRACT.md"
  @workspace "WORKSPACE.md"
  @sheet "SHEET.md"
  @cutover "records/work-queue-at-cutover.md"

  @doc false
  # `space:` names the workspace (seshat#114): the house, the default, or
  # `{:succession, id}`.
  def read(%Actor{} = actor, name, opts \\ []),
    do: read_path(actor, Keyword.get(opts, :space, :house), name, opts)

  defp read_path(actor, :house, @contract, opts),
    do: Workspace.core_reading_contract(actor, &read_at(actor, &1, @contract, opts))

  defp read_path(actor, space, name, opts),
    do: Workspace.core_reading(actor, space, &read_at(actor, &1, name, opts))

  defp read_at(actor, w, name, opts) do
    with {:ok, now} <- Workspace.core_read_view(w),
         {:ok, current, head} <- source(now),
         {:ok, src, commit} <- pinned(current, Keyword.get(opts, :at), head),
         {:ok, doc} <- read_in(w, src, name),
         {:ok, doc} <- authorize(actor, w, now, doc, opts),
         doc = with_reacts(doc, src, commit),
         {:ok, doc} <- after_point(current, doc, Keyword.get(opts, :since)) do
      # Reading a thread in a house wake is answering it (seshat#90).
      if w.kind == :household and actor.kind == :resident and is_binary(name) and
           Workspace.files_thread_path(name),
         do: Turns.house_working_reading(w.id, actor.id, Workspace.files_thread_path(name))

      cover(actor, w, now, doc, opts)

      {:ok,
       doc
       |> Map.put(:commit, commit)
       |> Map.put(:cited_as, cited_as(w, doc, commit))
       |> Map.put(:since, since(current, doc, commit, head))}
    end
  end

  defp authorize(_, %{kind: :succession}, _, doc, _), do: {:ok, doc}

  defp authorize(_, _, _, %{path: p} = doc, _) when p in [@contract, @sheet, @cutover],
    do: {:ok, doc}

  defp authorize(actor, w, view, doc, opts) do
    if Units.governed?(view) or opts[:audience] != nil do
      id = Retrieval.payer(actor, w)
      audience = opts[:audience] || Kumbukumbu.audience("dyad", id || actor.id)
      check_read(id, Units.enumerate(w, view), doc, audience)
    else
      {:ok, doc}
    end
  end

  defp check_read(id, rows, doc, audience) do
    paths = [doc.path, get_in(doc, [:doc, :path])]
    relevant = Enum.filter(rows, &(&1.path in paths))
    visible = Retrieval.readable(id, rows, audience)
    allowed = MapSet.new(visible, & &1.unit)

    if Enum.all?(relevant, &MapSet.member?(allowed, &1.unit)) and
         (relevant != [] or audience.kind == "dyad") do
      {:ok, visible_links(doc, visible)}
    else
      decision = Units.decide(id, relevant, audience)

      {:error,
       %{
         Error.new(:seshat_household_invalid, :seshat_house_read_policy)
         | meaning: "withheld_by_policy (decision #{decision.id})",
           remedy: "The current house policy withholds this read."
       }}
    end
  end

  defp visible_links(%{discussed: links} = doc, rows) do
    paths = MapSet.new(rows, & &1.path)
    %{doc | discussed: Enum.filter(links, &MapSet.member?(paths, &1.path))}
  end

  defp visible_links(doc, _), do: doc

  # A whole thread or document returned on one page, the house as it
  # stands, reaches her coverage while a change set of hers is open
  # (seshat#155); a pinned or partial read does not. Written once the
  # read's transaction ends.
  defp cover(actor, w, now, doc, opts) do
    case Keyword.get(opts, :cover) do
      # A followed reply is a delivery of that reply alone (seshat#171).
      {:reply, n} -> cover_reply(actor, w, now, doc, n)
      false -> :ok
      nil -> cover_whole(actor, w, now, doc, opts)
    end
  end

  defp cover_reply(actor, w, now, doc, n) do
    if w.kind == :household and actor.kind == :resident,
      do:
        Workspace.core_after_reading(fn ->
          _ = Changes.cover_read(w.id, actor.id, now, doc, n)
        end)

    :ok
  end

  defp cover_whole(actor, w, now, doc, opts) do
    if w.kind == :household and actor.kind == :resident and is_nil(Keyword.get(opts, :at)) and
         is_nil(Keyword.get(opts, :since)),
       do:
         Workspace.core_after_reading(fn -> _ = Changes.cover_read(w.id, actor.id, now, doc) end)

    :ok
  end

  # ---- where a read reads from (seshat#162, #164) ----

  # An imported space's head view (`Files.view/1` keeps its workspace as
  # `model`) is read from the rows, `seq` nil at the head; any other
  # view from the repository, as before.
  defp source(%{model: w} = now) do
    {:ok, head} = Workspace.model_head(w)
    {:ok, %{model: w, now: now, seq: nil, pin: nil}, head && head.sha}
  end

  defp source(view) do
    with {:ok, head} <- Workspace.files_head(view), do: {:ok, %{view: view}, head}
  end

  # A file's whole text: at the head its row; at a pin the rows know,
  # its row when no later commit wrote it, else the repository's at the
  # pin, one read (a file gone since included).
  defp text(%{view: view}, path), do: Workspace.files_file(view, path)

  defp text(%{model: w, seq: nil}, path), do: Workspace.model_file(w, path)

  defp text(%{model: w, seq: seq, pin: pin, now: now}, path) do
    if Workspace.model_file_changed_since?(w, path, seq),
      do: SimaQian.repo_text_at(now.repo, pin, path),
      else: Workspace.model_file(w, path)
  end

  # A thread whole, its posts as they stood at the pin: a thread only
  # grows.
  defp thread(%{view: view}, thread), do: Workspace.files_load_thread(view, thread)

  defp thread(%{model: w, seq: seq}, thread) do
    case Workspace.model_thread(w, thread, at_seq: seq) do
      {:ok, t} -> {:ok, t}
      {:error, _absent} -> Workspace.files_no_thread(thread)
    end
  end

  # A thread's `reacts.md` as it stood at the pin (seshat#161).
  defp reacts_text(%{model: w, seq: seq}, thread), do: Workspace.model_reacts_text(w, thread, seq)

  defp reacts_text(src, thread), do: text(src, Path.join(thread, "reacts.md"))

  # The threads on a document (seshat#83). From the rows, each thread on
  # it now; at a pin those that stood then, their replies counted then.
  # At a commit the rows do not know, its tree says which stood and how
  # many replies each had, with no post read.
  defp discussed(%{model: w, seq: nil}, path), do: Workspace.model_discussed(w, path)

  defp discussed(%{model: w, seq: seq}, path) do
    for d <- Workspace.model_discussed(w, path),
        {:ok, t} <- [Workspace.model_thread(w, d.path, at_seq: seq)],
        do: %{d | replies: length(t.replies)}
  end

  defp discussed(%{view: %{model: w} = view}, path) do
    for d <- Workspace.model_discussed(w, path),
        Workspace.files_has?(view, Path.join(d.path, "trunk.md")),
        do: %{
          d
          | replies:
              length(
                SimaQian.repo_under(Workspace.files_files(view), Path.join(d.path, "replies"))
              )
        }
  end

  defp discussed(%{view: view}, path), do: Workspace.files_discussed(view, path)

  # The document a document post is on (seshat#83): `Files.posted_doc/2`,
  # its words read as the read reads every file and its draft from its
  # row.
  defp posted_doc(%{view: view}, t), do: Workspace.files_posted_doc(view, t)

  defp posted_doc(%{now: now} = src, %{trunk: %{meta: %{"doc" => path}}}),
    do:
      Workspace.files_posted_document(
        path,
        Workspace.files_doc_commit(now, path),
        text(src, path)
      )

  defp posted_doc(_src, _t), do: nil

  # A thread's reacts as its `reacts.md` stood at the commit read
  # (seshat#161): each after its post, marked as of that commit; a react
  # recorded after it never shows. A display of the file, never the
  # ledger, and never counted as a reply.
  defp with_reacts(%{kind: "thread", path: thread} = doc, src, commit) do
    reacts = src |> reacts_text(thread) |> Kumbukumbu.react_rules_shown()

    content =
      Workspace.files_thread_text(
        thread,
        %{trunk: doc.trunk, replies: doc.replies},
        doc.ballot,
        doc.doc,
        {reacts, commit}
      )

    %{doc | content: content} |> Map.put(:reacts, reacts)
  end

  defp with_reacts(doc, _src, _commit), do: doc

  @doc false
  def read_cited(actor, cite, opts \\ [])

  # A succession's citation (seshat#116): found on the reader's own roster
  # rows alone, so a reader not on its roster is refused as one, and none
  # is read once its workspace was removed.
  def read_cited(%Actor{} = actor, %{succession: name, path: path, at: at}, opts) do
    with {:ok, space} <- cited_succession(actor, name),
         do: read(actor, path, opts |> Keyword.put(:at, at) |> Keyword.put(:space, space))
  end

  def read_cited(%Actor{} = actor, %{house: house, path: path, at: at}, opts) do
    with {:ok, %Space{id: mine}} <- Workspace.core_workspace(actor) do
      case Gaia.household_by_slug(house) do
        ^mine ->
          read_target(actor, path, Keyword.put(opts, :at, at))

        nil ->
          {:error,
           Error.new(:seshat_household_no_such_document, :seshat_household_cited_house_unknown,
             house: house
           )}

        _another ->
          {:error,
           Error.new(:seshat_household_not_member, :seshat_household_cited_house_not_mine,
             house: house
           )}
      end
    end
  end

  defp require_reply(doc, number, path) do
    if Enum.any?(doc.replies, &(to_string(&1.meta["reply"]) == number)),
      do: {:ok, doc},
      else:
        {:error,
         Error.new(:seshat_household_no_such_document, :seshat_house_unknown_reply, path: path)}
  end

  defp read_target(actor, path, opts) do
    case Regex.run(~r{^(threads/[^/]+)/([0-9]+)$}, path) do
      [_, thread, number] ->
        with {:ok, doc} <- read(actor, thread, opts), do: require_reply(doc, number, path)

      nil ->
        read(actor, path, opts)
    end
  end

  @doc false
  # The queue a house's or a succession's citation names (sunna#223), for
  # a reader who may read it: the house's own workspace's id, or a
  # succession's on her roster; refused as `read_cited/3` refuses.
  def cited_space(%Actor{} = actor, {:succession, name}) do
    with {:ok, {:succession, id}} <- cited_succession(actor, name), do: {:ok, id}
  end

  # A house task's short form, `T<n>` (apsu#92): the reader's own house,
  # with its name for the label.
  def cited_space(%Actor{} = actor, :own_house) do
    with {:ok, %Space{id: id} = w} <- Workspace.core_workspace(actor), do: {:ok, id, w.slug}
  end

  def cited_space(%Actor{} = actor, {:house, house}) do
    with {:ok, %Space{id: mine}} <- Workspace.core_workspace(actor) do
      case Gaia.household_by_slug(house) do
        ^mine ->
          {:ok, mine}

        nil ->
          {:error,
           Error.new(:seshat_household_no_such_document, :seshat_household_queue_house_unknown,
             house: house
           )}

        _another ->
          {:error,
           Error.new(:seshat_household_not_member, :seshat_household_queue_house_not_mine,
             house: house
           )}
      end
    end
  end

  defp cited_succession(actor, name) do
    found =
      Enum.find(Gaia.workspaces_of(actor), fn w ->
        w.kind == "succession" and succession_name(w) == name
      end)

    case found do
      %{state: "removed"} ->
        {:error, Error.new(:seshat_workspace_removed, :seshat_workspace_cited_removed)}

      %{id: id} ->
        {:ok, {:succession, id}}

      nil ->
        {:error,
         Error.new(:seshat_workspace_not_member, :seshat_workspace_cited_not_member,
           succession: name
         )}
    end
  end

  defp succession_name(w) do
    case AgathosDaimon.fetch(w.resident_id) do
      {:ok, r} -> "#{r.slug}-#{w.episode}"
      _gone -> nil
    end
  end

  # A thread's replies after a point (seshat#112): a reply number, or a
  # commit, whose last reply then is the point; `new` on the thread read.
  # A thread absent at that commit had no replies then. Anything but a
  # thread is read as it is, and the caller says since is a thread's.
  defp after_point(_current, doc, nil), do: {:ok, doc}

  defp after_point(_current, %{kind: "thread"} = doc, {:reply, n}),
    do: {:ok, Map.put(doc, :new, Workspace.files_replies_after(doc, doc.doc, n))}

  defp after_point(current, %{kind: "thread"} = doc, {:commit, at}) do
    with {:ok, then_src, _commit} <- pinned(current, at, nil) do
      n =
        case thread(then_src, doc.path) do
          {:ok, then} -> Workspace.files_last_reply(then)
          _absent -> 0
        end

      {:ok,
       Map.put(doc, :new, Map.put(Workspace.files_replies_after(doc, doc.doc, n), :commit, at))}
    end
  end

  defp after_point(_current, doc, _since), do: {:ok, doc}

  # A succession's has WORKSPACE.md in the house's charter's place
  # (seshat#114), and no contract, sheet or cutover.
  defp read_in(%Space{kind: :succession} = w, src, name) do
    cond do
      name in [@workspace, "workspace"] -> read_workspace(src)
      thread = Workspace.files_thread_path(name) -> read_thread(w, src, thread)
      true -> read_document(w, src, name)
    end
  end

  defp read_in(w, src, name) do
    cond do
      name in [@contract, "contract"] -> read_contract(src)
      name in [@sheet, "sheet"] -> read_sheet(src)
      name == @cutover -> read_cutover(src)
      thread = Workspace.files_thread_path(name) -> read_thread(w, src, thread)
      true -> read_document(w, src, name)
    end
  end

  defp read_workspace(src),
    do:
      {:ok,
       %{
         path: @workspace,
         kind: "workspace",
         title: "The succession's workspace",
         content: text(src, @workspace) || ""
       }}

  # The house as it stood at a commit a citation pinned (sima-qian#61),
  # or as it stands now: from the rows at a commit they know (seshat#164),
  # else the repository's tree at it.
  defp pinned(src, nil, head), do: {:ok, src, head}

  defp pinned(%{model: w, now: now} = src, at, _head) do
    case Workspace.model_commit_seq(w, at) do
      {:ok, seq} ->
        {:ok, %{src | seq: seq, pin: at}, at}

      :unknown ->
        with {:ok, view} <- Workspace.files_at_commit(now, at), do: {:ok, %{view: view}, at}
    end
  end

  defp pinned(%{view: now}, at, _head) do
    with {:ok, view} <- Workspace.files_at_commit(now, at), do: {:ok, %{view: view}, at}
  end

  @doc false
  # The workspace's citation prefix (seshat#113), the house's
  # `house/<slug>:`, nil while it is unnamed.
  def cited_as(workspace, doc, commit) do
    with prefix when is_binary(prefix) <- Workspace.house(workspace).cite_prefix,
         sha when is_binary(sha) <- commit do
      ref =
        case doc.kind do
          "thread" -> "thread/" <> String.replace_prefix(doc.path, "threads/", "")
          _document -> "doc/" <> doc.path
        end

      "#{prefix}#{ref}@#{String.slice(sha, 0, 12)}"
    else
      _unnamed -> nil
    end
  end

  # What changed since the pin, said plainly (sima-qian#61): a thread
  # only grows (its replies are create-only), so how many replies came
  # since; a document, whether its words are still the ones cited. Nil
  # when read as it stands.
  defp since(_current, _doc, _commit, nil), do: nil

  defp since(current, doc, commit, head) do
    cond do
      String.starts_with?(head, commit) -> nil
      doc.kind == "thread" -> thread_since(current, doc)
      true -> document_since(current, doc)
    end
  end

  # The thread as it stands, its posts alone: how many replies it has.
  defp thread_since(current, doc) do
    case thread(current, doc.path) do
      {:ok, t} -> replies_since(length(t.replies) - length(doc.replies))
      _gone -> "the thread is no longer on the shelf"
    end
  end

  defp replies_since(n) when n <= 0, do: nil

  defp replies_since(1), do: "1 reply since it was cited"

  defp replies_since(n), do: "#{n} replies since it was cited"

  defp document_since(current, doc) do
    case text(current, doc.path) do
      nil -> "the document is no longer on the shelf"
      same when same == doc.content -> nil
      _other -> "changed since it was cited; read it without the commit for its words now"
    end
  end

  # The contract's rendering, at the root of a directory the household's
  # id named; no request value reaches the path.
  defp read_contract(src),
    do:
      {:ok,
       %{
         path: @contract,
         kind: "contract",
         title: "The household contract",
         content: text(src, @contract) || ""
       }}

  # The old queues' record at the cutover (sunna#84), the platform's
  # rendering at a path the household's id named.
  defp read_cutover(src) do
    case text(src, @cutover) do
      text when is_binary(text) ->
        {:ok, %{path: @cutover, kind: "house", title: "The work queue at cutover", content: text}}

      _absent ->
        {:error,
         Error.new(:seshat_household_no_such_document, :seshat_household_cutover_absent,
           path: @cutover
         )}
    end
  end

  # The sheet's record (seshat#159), at the root as the contract is;
  # before the sheet's first event it is not there yet.
  defp read_sheet(src) do
    case text(src, @sheet) do
      text when is_binary(text) ->
        {:ok, %{path: @sheet, kind: "sheet", title: "The house's sign-up sheet", content: text}}

      _absent ->
        {:error,
         Error.new(:seshat_household_no_such_document, :seshat_household_sheet_absent,
           path: @sheet
         )}
    end
  end

  defp read_thread(w, src, thread) do
    with {:ok, t} <- thread(src, thread) do
      ballot =
        if Workspace.runs?(w, :ballots),
          do: Gaia.household_ballot_for_thread(w.id, thread, w.members)

      doc = posted_doc(src, t)

      {:ok,
       %{
         path: thread,
         kind: "thread",
         title: t.trunk.meta["title"],
         # Its kind and task (seshat#128, #129), fixed at its opening.
         thread_kind: Workspace.files_thread_kind(t),
         task: Workspace.files_thread_task(t),
         trunk: t.trunk,
         replies: Enum.map(t.replies, &entry/1),
         ballot: ballot,
         doc: doc,
         content: Workspace.files_thread_text(thread, t, ballot, doc)
       }}
    end
  end

  # A reply as Work and the house read it: who wrote it, by kind, and for
  # a link line (seshat#130) the post it jumps to.
  defp entry(%{meta: meta} = r) do
    kind =
      if meta["by_kind"] in ~w(resident witness platform link),
        do: meta["by_kind"],
        else: "platform"

    r = Map.put(r, :by_kind, kind)

    if kind == "link",
      do:
        Map.put(r, :link, %{
          thread: meta["link_thread"],
          reply: Workspace.files_integer(int(meta["link_reply"])) || 0,
          doc: meta["doc"],
          author: meta["link_author"],
          first_words: r.body |> String.split(": ", parts: 2) |> List.last() |> String.trim()
        }),
      else: r
  end

  defp int(v) do
    case Integer.parse(to_string(v || "")) do
      {n, ""} -> n
      _other -> nil
    end
  end

  defp read_document(w, src, name) do
    with {:ok, path} <- Workspace.files_household_path(name),
         text when is_binary(text) <- text(src, path) || :absent do
      {meta, _body} = Workspace.files_frontmatter(text)
      share = Edits.sharing_of(meta)

      {:ok,
       %{
         path: path,
         kind: Kinds.kind_of(path).kind,
         title: meta["title"] || path,
         content: text,
         writing_turn: Workspace.files_writing_turn(meta),
         sharing: Map.put(share, :owner, owner_name(w, share.owner_id)),
         discussed: discussed(src, path)
       }}
    else
      {:error, %Error{}} = refused ->
        refused

      _absent ->
        {:error,
         Error.new(:seshat_household_no_such_document, :seshat_household_read_absent, path: name)}
    end
  end

  # From the members the workspace was read with: the house's are its
  # household's.
  defp owner_name(w, owner_id), do: Workspace.name_of(w, owner_id)

  @doc false
  # Citation backlinks follow the same closed list as path reads.
  def readable?(%Actor{} = actor, {:household, _id} = repo, path) do
    entry =
      if path == @contract,
        do: Workspace.core_workspace(actor),
        else: Workspace.core_participate(actor)

    with {:ok, %Space{repo: ^repo} = w} <- entry,
         {:ok, view} <- Workspace.core_read_view(w) do
      path == @contract or not Units.governed?(view) or visible_path?(actor, w, view, path)
    else
      _ -> false
    end
  end

  def readable?(%Actor{} = actor, repo, _path), do: match?({:ok, _}, workspace_of(actor, repo))

  defp visible_path?(actor, w, view, path) do
    id = Retrieval.payer(actor, w)
    rows = Units.enumerate(w, view)
    relevant = Enum.filter(rows, &(&1.path == path or String.starts_with?(path, &1.path <> "/")))
    visible = Retrieval.readable(id, relevant, Kumbukumbu.audience("dyad", id || actor.id))
    length(visible) == length(relevant)
  end

  defp workspace_of(actor, repo) do
    Enum.find_value(Gaia.workspaces_of(actor), :none, fn
      %{kind: "succession", state: state, id: id} when state != "removed" ->
        case Workspace.core_workspace(actor, {:succession, id}) do
          {:ok, %Space{repo: ^repo} = w} -> {:ok, w}
          _other -> nil
        end

      _other ->
        nil
    end)
  end
end
