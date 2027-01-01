defmodule Oneiroi.Seshat.Citations.CopySource do
  @moduledoc """
  The one resolver every citable write shares (seshat#177, #178): a
  `from`, a citation, turned into the words a copy holds, opened exactly
  as the read for its form opens it, as the caller, and failing with
  that read's own refusal and nothing written.

  - A bare path in her library, today's `from` (seshat#84), reads her
    file at its head and records `<her slug>:<path>@<commit>`, as
    before; her own document citation reads as her library read, at its
    pin when it has one.
  - A housemate's published draft, a house document and a succession
    workspace's document read as the household read of that citation
    reads them (seshat#147, #114): a housemate's only through a commit
    she published, a workspace's for its roster alone.
  - A code citation reads at its pin through the code port as the
    caller (seshat#146, #147), and its recorded commit is the pin as
    written. One naming a resident's memory repository, or a mirror of
    one, is refused before any read, pointing to the library citation.
  - A letter and a transcript turn are followed for the caller marking
    nothing read, then rendered whole by their versioned renderer
    (`Oneiroi.Seshat.Citations.RecordRender`), the copy recording its citation,
    the renderer and the digest, never a commit.

  Every other target is refused by name: a thread, a pull request and
  every record kind without a rendering. Nothing here notes a read on a
  turn's ledger (kumbukumbu#214): the model never read the words.

  Who may receive a copy is `readable_by/2` (each member's own read or
  follow, kumbukumbu#214); a copy's widening reads its source again with
  `sources/3`, `labels_now/2` and `recheck/3` (kumbukumbu#215).
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Ref
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Annotations
  alias Oneiroi.Seshat.Citations.HouseholdPort
  alias Oneiroi.Seshat.Citations.LibraryPort
  alias Oneiroi.Seshat.Citations.Lineages
  alias Oneiroi.Seshat.Citations.PathHistory
  alias Oneiroi.Seshat.Citations.ProvenancePort
  alias Oneiroi.Seshat.Citations.Reasons
  alias Oneiroi.Seshat.Citations.RecordRender
  alias Oneiroi.Seshat.Citations.Resolution
  alias Oneiroi.Seshat.Citations.Service
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Words
  alias Oneiroi.SimaQian

  defp library, do: LibraryPort.impl()
  defp household, do: HouseholdPort.impl()

  # The record kinds that have no rendering yet (seshat#178): each is
  # refused naming its kind.
  @unrendered ~w(bookmark habit seed soul commitment position prediction date figure self_letter message reply_draft task step question decision section web doc thread keepsake_note)
  @queue_kinds ~w(task step question)

  @common_room [%{"kind" => "common_room"}]
  @unclassified [%{"kind" => "unclassified"}]

  @typedoc """
  A source resolved: `form` (`:own`, `:housemate`, `:house`,
  `:succession`, `:code` or `:record`), the citation as written, the
  words copied, the version (`commit`, or `render` and `digest` for a
  record), the birth labels as kept labels, and what a later check
  needs to follow it again (`occurrence`).
  """
  @type t :: %{
          form: atom(),
          citation: String.t(),
          text: String.t(),
          commit: String.t() | nil,
          render: String.t() | nil,
          digest: String.t() | nil,
          source: String.t(),
          labels: [map()],
          path: String.t() | nil,
          full_commit: String.t() | nil,
          anchor: String.t() | nil,
          occurrence: map() | nil
        }

  # ---- resolving ----

  @doc """
  Resolves `from` for a resident's actor: `{:ok, copy}` or the read's
  refusal, nothing written. Anyone else's `from` is refused, as
  seshat#84 refused it.
  """
  @spec resolve(Actor.t(), String.t()) :: {:ok, t()} | {:error, Error.t()}
  def resolve(actor, from) do
    with {:ok, copy} <- resolved(actor, from), do: {:ok, Map.put(copy, :front, front(copy))}
  end

  defp resolved(%Actor{kind: :resident} = actor, from) when is_binary(from) do
    from = String.trim(from)

    cond do
      from == "" -> refuse(from, "a citation is needed")
      String.starts_with?(from, "books/") -> book(from)
      not String.contains?(from, ":") and Service.extract(from) == [] -> bare(actor, from)
      true -> cited(actor, from)
    end
  end

  defp resolved(%Actor{}, _from),
    do: {:error, Error.new(:seshat_household_invalid, :seshat_household_source_residents)}

  # A book and her reading of it stay hers (seshat#98), whichever form
  # names it.
  defp book(from),
    do: {:error, Error.new(:seshat_book_private, :seshat_household_source_book, path: from)}

  # Today's `from` (seshat#84), byte for byte: her file at its head, the
  # draft it is recorded (a publication's front-matter commit is none,
  # seshat/library#20, so a housemate opens the source at the draft).
  defp bare(%Actor{id: id}, path) do
    repo = {:resident, id}

    with {:ok, text, _blob} <- SimaQian.repo_read(repo, path),
         {:ok, commit} <- library().head_draft(id, path),
         {:ok, r} <- AgathosDaimon.fetch(id) do
      {_meta, body} = Words.front_matter(text)

      {:ok,
       document(:own, path, body, "#{r.slug}:#{path}", Words.short_sha(commit), %{
         path: path,
         full_commit: commit,
         labels: own_labels(id, path, commit)
       })}
    else
      _absent ->
        {:error,
         Error.new(:seshat_household_no_such_document, :seshat_household_source_absent,
           path: path
         )}
    end
  end

  defp cited(actor, from) do
    reader = Resolution.reader(actor)

    case Service.extract(from) do
      [%{target: ^from} = occ] -> by_form(reader, occ, from)
      _not_one -> refuse(from, Reasons.unnamed_words(:malformed, text: from))
    end
  end

  defp by_form(_reader, %{kind: "books"}, from), do: book(from)

  defp by_form(reader, %{form: :code, kind: "file"} = occ, from), do: code(reader, occ, from)

  defp by_form(_reader, %{form: :code, kind: "pr"}, from),
    do: refuse(from, "a pull request is not a file; only a file at a commit is copied")

  defp by_form(_reader, %{form: form, kind: "thread"}, from) when form in [:house, :succession],
    do: refuse(from, "a thread is not a document; cite it in the words")

  defp by_form(reader, %{form: form, kind: "doc"} = occ, from) when form in [:house, :succession],
    do: shared(reader, occ, form, from)

  defp by_form(_reader, %{kind: kind}, from) when kind in @queue_kinds,
    do: unrendered(kind, from)

  defp by_form(reader, %{form: :resident, slug: slug} = occ, from) do
    case reader.own do
      %{slug: ^slug} = own -> own(reader, own, occ, from)
      _housemate -> housemate(reader, occ, from)
    end
  end

  defp by_form(_reader, %{kind: kind}, from), do: unrendered(kind, from)

  defp unrendered(kind, from),
    do: refuse(from, "a #{kind} has no rendering for from yet; cite it in the words")

  # ---- her own ----

  defp own(reader, _own, %{kind: "letter"} = occ, from), do: letter(reader, occ, from)
  defp own(reader, own, %{kind: "transcript"} = occ, from), do: turn(reader, own, occ, from)

  defp own(_reader, _own, %{kind: kind}, from) when kind in @unrendered,
    do: unrendered(kind, from)

  # A journal or scene row (`journal/<day>/<n>`) exists in her record but is
  # a row, not a file: there is no rendering a copy can be made from, and
  # the day's file is not the row. Refused naming that, never "no such
  # document" for what exists (a ref that is not a row still reads as a
  # file below).
  defp own(reader, own, %{kind: kind, ref: ref} = occ, from)
       when kind in ["journal", "scenes"] and is_binary(ref) do
    if String.contains?(ref, "/"),
      do: refuse(from, row_words(kind)),
      else: own_file(reader, own, occ, from)
  end

  defp own(reader, own, occ, from), do: own_file(reader, own, occ, from)

  defp row_words("journal"),
    do:
      "a journal row is one entry of a day, not a file, and has no rendering a copy can be made from; copy the day's file, or cite the row in the words"

  defp row_words("scenes"),
    do:
      "a scene is one row of a day, not a file, and has no rendering a copy can be made from; copy the day's file, or cite the scene in the words"

  defp own_file(reader, own, occ, from) do
    path = Ref.document_path(occ.kind, occ.ref)

    with {:ok, followed} <- followed(reader, occ, from, pinned: true, write: true),
         {:ok, text, commit, full} <- own_text(own, path, occ[:pin], followed) do
      {_meta, body} = Words.front_matter(text)

      {:ok,
       document(:own, from, Annotations.strip(own.id, path, body), base(from), commit, %{
         path: path,
         full_commit: full,
         labels: own_labels(own.id, path, full),
         anchor: occ[:anchor],
         occurrence: occ
       })}
    end
  end

  # At its pin, the pinned read's bytes; unpinned, her file at its head
  # and the draft it is (seshat/library#20).
  defp own_text(_own, _path, pin, %{content: text}) when is_binary(pin) and is_binary(text),
    do: {:ok, text, pin, pin}

  defp own_text(own, path, _pin, _followed) do
    repo = {:resident, own.id}

    with {:ok, text, _blob} <- SimaQian.repo_read(repo, path),
         {:ok, commit} <- library().head_draft(own.id, path) do
      {:ok, text, Words.short_sha(commit), commit}
    else
      _absent -> refuse(path, Reasons.words(:no_such_document))
    end
  end

  # Her file's labels (kumbukumbu#85): her classification, else its
  # birth, else unclassified.
  defp own_labels(resident_id, path, commit) do
    case ProvenancePort.impl().of(resident_id, path, commit) do
      {:ok, %{classified: %{domain: nil}}} -> @common_room
      {:ok, %{classified: %{person: p, domain: d}}} -> [%{"person" => p, "domain" => d}]
      {:ok, %{ledger: ledger}} when is_list(ledger) and ledger != [] -> {:ledger, ledger}
      _none -> @unclassified
    end
  end

  # ---- a housemate's published draft ----

  # A housemate's letter is copied only from her own copy of it, by her
  # own number (seshat#178): a letter is copied from the mailbox holding it.
  defp housemate(_reader, %{kind: "letter"}, from),
    do: refuse(from, "a letter is copied from your own copy of it; cite it by your number")

  defp housemate(_reader, %{kind: kind}, from) when kind in @unrendered,
    do: unrendered(kind, from)

  defp housemate(reader, occ, from) do
    with {:ok, followed} <- followed(reader, occ, from, pinned: true),
         {:ok, text, commit} <- housemate_text(reader, occ, from, followed) do
      {_meta, body} = Words.front_matter(text)

      {:ok,
       document(:housemate, from, body, base(from), commit, %{
         labels: @common_room,
         anchor: occ[:anchor],
         occurrence: occ
       })}
    end
  end

  defp housemate_text(_reader, %{pin: pin}, _from, %{content: text})
       when is_binary(pin) and is_binary(text),
       do: {:ok, text, pin}

  # Unpinned: her latest published commit, then the read at it.
  defp housemate_text(reader, occ, from, %{opens: %{commit: commit}}) when is_binary(commit) do
    with {:ok, %{content: text}} when is_binary(text) <-
           followed(reader, %{occ | pin: commit}, from, pinned: true) do
      {:ok, text, Words.short_sha(commit)}
    end
  end

  defp housemate_text(_reader, _occ, from, _followed),
    do: refuse(from, Reasons.words(:not_published))

  # ---- a house's or a succession's document ----

  defp shared(reader, occ, form, from) do
    with {:ok, followed} <- followed(reader, occ, from, pinned: true),
         {:ok, text, commit, full} <- shared_text(reader, occ, form, from, followed) do
      {_meta, body} = Words.front_matter(text)

      {:ok,
       document(form, from, body, base(from), commit, %{
         full_commit: full,
         # A house document is read by every member of the house; a
         # workspace's by its roster alone, so its copy is born
         # unclassified, and narrowing or widening it is hers.
         labels: if(form == :house, do: @common_room, else: @unclassified),
         anchor: occ[:anchor],
         occurrence: occ
       })}
    end
  end

  defp parse_shared(form, from) do
    parsed = if form == :house, do: Service.house(from), else: Service.succession(from)

    case parsed do
      {:ok, cite} -> {:ok, cite}
      :error -> refuse(from, Reasons.unnamed_words(:malformed, text: from))
    end
  end

  # At its pin, the pinned read's bytes; unpinned, the document as it
  # stands now where the follow opened it, and the commit it was read at.
  defp shared_text(_reader, %{pin: pin}, _form, _from, %{content: text})
       when is_binary(pin) and is_binary(text),
       do: {:ok, text, pin, pin}

  defp shared_text(reader, _occ, form, from, %{opens: %{path: path}}) do
    with {:ok, cite} <- parse_shared(form, from) do
      case household().read_cited(reader.actor, %{cite | path: path, at: nil}, cover: false) do
        {:ok, %{content: text, commit: commit}} when is_binary(text) ->
          {:ok, text, Words.short_sha(commit), commit}

        _unread ->
          refuse(from, Reasons.words(:no_such_document))
      end
    end
  end

  # ---- code ----

  defp code(reader, occ, from) do
    with :ok <- not_memory(occ, from),
         {:ok, %{content: text}} when is_binary(text) <-
           followed(reader, occ, from, pinned: true) do
      {:ok,
       document(:code, from, text, base(from), occ.pin, %{
         labels: @common_room,
         anchor: occ[:anchor],
         occurrence: occ
       })}
    end
  end

  # A resident's memory, or a mirror of it, is read as its library
  # citation, which carries the document's own classification
  # (kumbukumbu#214), never as code.
  defp not_memory(%{slug: "github/" <> repo, ref: path}, from) do
    case memory_mirror(repo) do
      nil ->
        :ok

      slug ->
        refuse(
          from,
          "that repository holds a resident's memory; cite the document as #{slug}:#{path}, which carries its own classification"
        )
    end
  end

  defp not_memory(_occ, _from), do: :ok

  # The resident whose memory a repository mirrors (her backup remote,
  # sima-qian#65), by its owner and name; nil for any other.
  defp memory_mirror(repo) do
    wanted = String.downcase(repo)

    Scope.platform(fn -> AgathosDaimon.residents() end)
    |> Enum.find_value(fn r ->
      if mirror_name(Map.get(r, :remote_url)) == wanted, do: r.slug
    end)
  end

  defp mirror_name(url) when is_binary(url) do
    url
    |> String.downcase()
    |> String.replace(~r/\A(https?:\/\/|git@)/, "")
    |> String.replace(~r/\A[^\/:]+[\/:]/, "")
    |> String.replace(~r/\.git\z/, "")
    |> String.trim_trailing("/")
  end

  defp mirror_name(_none), do: nil

  # ---- records (seshat#178) ----

  defp letter(reader, occ, from, version \\ renderer().current("letter")) do
    with {:ok, %{opens: opens}} <- followed(reader, occ, from, write: true),
         n when is_integer(n) <- opens[:number] || :none,
         %{text: text} = letter when is_binary(text) <- Kumbukumbu.letter(reader.own.id, n) do
      record(from, version, letter, letter_labels(reader.own.id, letter), occ)
    else
      _sealed -> refuse(from, Reasons.words(:private_to_her))
    end
  end

  defp turn(reader, own, occ, from, version \\ renderer().current("transcript")) do
    with {:ok, %{opens: opens}} <- followed(reader, occ, from, write: true),
         {:ok, key, ref} <- one_turn(opens, from),
         {:ok, messages} <- turn_messages(own.id, key, ref, from) do
      record(from, version, messages, turn_labels(own.id, ref), occ)
    end
  end

  defp one_turn(%{session: key, turn: ref}, _from) when is_binary(ref), do: {:ok, key, ref}

  defp one_turn(_whole, from),
    do:
      refuse(
        from,
        "a whole conversation is not copied; cite one turn, as <your slug>:transcript/<session>/<turn>"
      )

  # The turn's messages whole, in one pass: no cursor, no page bound.
  defp turn_messages(resident_id, key, ref, from) do
    scope = {:resident, resident_id}

    with {at, n} <- Kumbukumbu.turn_place(scope, key, ref),
         {:ok, _session, messages, _total} <- Kumbukumbu.transcript_range(scope, key, at, n) do
      {:ok, Enum.filter(messages, &(&1.turn_ref == ref))}
    else
      _gone -> refuse(from, Reasons.words(:turn_not_found))
    end
  end

  # A per-process registry lets a fixture introduce the next version
  # without changing the renderer for other callers.
  defp renderer, do: Process.get(RecordRender, RecordRender)

  defp record(from, version, stored, labels, occ) do
    bytes = renderer().render(version, stored)

    {:ok,
     %{
       form: :record,
       kind: occ.kind,
       citation: from,
       text: bytes,
       commit: nil,
       render: version,
       digest: RecordRender.digest(bytes),
       source: from,
       labels: labels,
       path: nil,
       full_commit: nil,
       anchor: nil,
       occurrence: occ
     }}
  end

  # ---- labels (kumbukumbu#214) ----

  @doc """
  A source's labels as they stand now, as kept labels: a letter by her
  classification, else the labels pass's latest derivation, else the
  labels it was sent with; a turn by its messages' labels; a code file
  the common room; nothing found, unclassified.
  """
  @spec labels_now(String.t(), map()) :: [map()]
  def labels_now(resident_id, %{kind: "letter", occurrence: occ}) do
    with {n, ""} <- Integer.parse(to_string(occ.ref)),
         %{} = letter <- Kumbukumbu.letter(resident_id, n) do
      letter_labels(resident_id, letter)
    else
      _gone -> @unclassified
    end
  end

  def labels_now(resident_id, %{kind: "transcript", occurrence: occ}) do
    case String.split(to_string(occ.ref), "/", parts: 2) do
      [_key, ref] -> turn_labels(resident_id, ref)
      _whole -> @unclassified
    end
  end

  def labels_now(_resident_id, %{kind: "code"}), do: @common_room
  def labels_now(_resident_id, _other), do: @unclassified

  defp letter_labels(resident_id, letter) do
    id = Integer.to_string(letter.number)

    [
      Map.get(Kumbukumbu.classified_labels(resident_id, "letter", [id]), id),
      Map.get(Kumbukumbu.derived_labels(resident_id, "letter", [id]), id),
      Kumbukumbu.letter_labels(resident_id, letter)
    ]
    |> Enum.find_value(@unclassified, &kept/1)
  end

  defp turn_labels(resident_id, ref) do
    case Kumbukumbu.turn_label_set(resident_id, ref) do
      [] -> @unclassified
      labels -> labels
    end
  end

  # Labels as kept labels, or nil for none.
  defp kept(labels) when labels in ["common_room", :common_room], do: @common_room

  defp kept(labels) when is_list(labels) and labels != [] do
    Enum.map(labels, fn l ->
      case {field(l, :kind), field(l, :person), field(l, :domain)} do
        {kind, _p, _d} when is_binary(kind) -> %{"kind" => kind}
        {_kind, _p, nil} -> %{"kind" => "common_room"}
        {_kind, person, domain} -> %{"person" => person, "domain" => domain}
      end
    end)
    |> Enum.uniq()
  end

  defp kept(_none), do: nil

  defp field(l, key) when is_map(l), do: Map.get(l, key) || Map.get(l, Atom.to_string(key))
  defp field(_l, _key), do: nil

  @doc "A copy's birth labels as a kept ledger (seshat#100), what its write records."
  @spec ledger(t()) :: [map()]
  def ledger(%{labels: {:ledger, ledger}}), do: ledger
  def ledger(%{labels: labels}), do: Kumbukumbu.labels_ledger(labels)

  # ---- what a copy records and answers (seshat#177) ----

  @doc "The copy's provenance lines, split by kind: a document's or code's citation at its commit; a record's citation, renderer and digest."
  @spec front(t()) :: [{String.t(), String.t()}]
  def front(%{form: :record} = c),
    do: [{"source", c.source}, {"source_render", c.render}, {"source_digest", c.digest}]

  def front(c), do: [{"source", c.source}]

  @doc "What the write's event carries of its source."
  @spec event(t()) :: map()
  def event(%{form: :record} = c),
    do: %{"citation" => c.citation, "render" => c.render, "digest" => c.digest}

  def event(c), do: %{"citation" => c.citation, "commit" => c.commit}

  @doc "The answer's line: what was copied, never its words."
  @spec answer(t()) :: String.t()
  def answer(%{form: :record} = c),
    do:
      "Copied from #{c.citation} (#{c.render}, #{RecordRender.short(c.digest)}), #{String.length(c.text)} characters." <>
        anchor_words(c)

  def answer(c),
    do: "Copied from #{c.source}, #{String.length(c.text)} characters." <> anchor_words(c)

  defp anchor_words(%{anchor: anchor}) when is_binary(anchor),
    do: " The anchor ##{anchor} was not used: a copy is always the whole source."

  defp anchor_words(_c), do: ""

  # ---- who may receive it (kumbukumbu#214) ----

  @doc """
  Whether every member's own read of the source resolves (kumbukumbu#214):
  a code file by the same pinned read, one for each distinct account; a
  record by each member's follow, which must give words; a house,
  housemate or workspace document by each member's read of its citation.
  `:ok`, or `:refused`, never which member failed or why.
  """
  @spec readable_by(t() | map(), [Actor.t()]) :: :ok | :refused
  def readable_by(%{form: :code, occurrence: occ}, members) do
    members
    |> Enum.map(&account/1)
    |> Enum.uniq()
    |> Enum.all?(fn account ->
      match?(
        {:ok, %{content: text}} when is_binary(text),
        Resolution.follow(reader_of(account), occ, pinned: true)
      )
    end)
    |> verdict()
  end

  def readable_by(%{form: :record, occurrence: occ}, members) do
    members
    |> Enum.all?(fn member ->
      match?(
        {:ok, _followed},
        Resolution.follow(Resolution.reader(member), occ, write: true, access_check: true)
      )
    end)
    |> verdict()
  end

  def readable_by(%{form: form, occurrence: occ}, members)
      when form in [:house, :succession, :housemate] do
    members
    |> Enum.all?(&match?({:ok, _followed}, Resolution.follow(Resolution.reader(&1), occ, [])))
    |> verdict()
  end

  def readable_by(_copy, _members), do: :ok

  defp verdict(true), do: :ok
  defp verdict(false), do: :refused

  # Code is read per account (seshat#147): a resident through her
  # witness's account, which she and he share.
  defp account(%Actor{kind: :witness, id: id}), do: id

  defp account(%Actor{kind: :resident, id: id}) do
    case AgathosDaimon.fetch(id) do
      {:ok, %{account_id: account}} -> account
      _none -> nil
    end
  end

  defp reader_of(nil), do: %{actor: Actor.new(:platform, "anonymous"), own: nil}
  defp reader_of(account), do: Resolution.reader(Actor.new(:witness, account))

  # ---- a copy's source, read again (kumbukumbu#215) ----

  @doc "Record and code sources from the writes on the lineage holding this path."
  @spec sources(String.t(), String.t(), String.t() | nil) :: [map()] | :unplaced
  def sources(resident_id, path, commit) do
    library = library().state(resident_id)

    case lineage(library, resident_id, path, commit) do
      {:ok, id} -> library.copy_sources |> Map.get(id, []) |> Enum.flat_map(&source/1)
      _unknown -> :unplaced
    end
  end

  defp lineage(library, _id, path, nil), do: {:ok, Lineages.at(library.lineages, path)}
  defp lineage(_library, id, path, commit), do: PathHistory.lineage_at(id, path, commit)

  defp source(%{"citation" => citation, "render" => render, "digest" => digest}) do
    occ = occurrence(citation)

    [
      %{
        form: :record,
        kind: occ && occ.kind,
        citation: citation,
        render: render,
        digest: digest,
        occurrence: occ
      }
    ]
  end

  defp source(%{"citation" => "github/" <> _ = citation, "commit" => commit}) do
    occ = occurrence(citation)
    [%{form: :code, kind: "code", citation: citation, occurrence: occ && %{occ | pin: commit}}]
  end

  defp source(_document), do: []

  defp occurrence(citation) do
    case Service.extract(citation) do
      [%{target: ^citation} = occ] -> occ
      _invalid -> nil
    end
  end

  @doc """
  Check (3) of a widening (kumbukumbu#215): the source read again as
  every member of the target audience, and a record rendered again by
  its recorded version and its digest compared. `:ok`,
  `{:refused, :unreadable}` or `{:refused, :changed}`.
  """
  @spec recheck(String.t(), map(), [Actor.t()]) :: :ok | {:refused, :unreadable | :changed}
  def recheck(_resident_id, %{occurrence: nil}, _members), do: {:refused, :unreadable}

  def recheck(resident_id, %{form: :record} = source, members) do
    with :ok <- unread(readable_by(source, members)),
         do: same_render(resident_id, source)
  end

  def recheck(_resident_id, %{form: :code} = source, members),
    do: unread(readable_by(source, members))

  defp unread(:ok), do: :ok
  defp unread(:refused), do: {:refused, :unreadable}

  defp same_render(resident_id, source) do
    reader = Resolution.reader(Actor.new(:resident, resident_id))

    with true <- renderer().runs?(source.render),
         %{slug: slug} when slug == source.occurrence.slug <- reader.own,
         {:ok, again} <- rerender(reader, source),
         true <- again.digest == source.digest do
      :ok
    else
      _changed -> {:refused, :changed}
    end
  end

  defp rerender(reader, %{kind: "letter"} = source),
    do: letter(reader, source.occurrence, source.citation, source.render)

  defp rerender(reader, %{kind: "transcript"} = source),
    do: turn(reader, reader.own, source.occurrence, source.citation, source.render)

  # ---- her act on a copy (kumbukumbu#215) ----

  @doc """
  Whether classifying her library file `path` as `person`/`domain` (nil:
  the common room) stays within its source, when the file is a record- or
  code-sourced copy: the same as the source's current labels or narrower,
  under her agreement's domain policies, an unclassified source the
  narrowest (kumbukumbu#215). `:ok` for every other file.
  """
  @spec not_past_source(String.t(), String.t(), String.t() | nil, String.t() | nil) ::
          :ok | {:error, Error.t()}
  def not_past_source(resident_id, path, person, domain) do
    resident_id
    |> sources(path, nil)
    |> Enum.reduce_while(:ok, fn source, :ok ->
      labels = labels_now(resident_id, source)

      if wider?(resident_id, %{person: domain && person, domain: domain}, labels) do
        {:halt,
         {:error,
          Error.new(:seshat_copy_past_source, :seshat_classify_copy_past_source,
            named:
              "withheld: #{path} is a copy of #{source.citation}, whose labels are #{label_words(labels)}; classifying the copy #{domain || "common room"} would reach further than its source. Nothing was changed"
          )}}
      else
        {:cont, :ok}
      end
    end)
  end

  @doc """
  Her acceptance of her witness's proposed classification is her act on
  the copy (kumbukumbu#215), held to its source as her own is.
  """
  @spec accepted_within(String.t(), String.t(), boolean(), [map()]) :: :ok | {:error, Error.t()}
  def accepted_within(resident_id, path, true, proposals) do
    case Enum.find(proposals, &(&1.path == path)) do
      %{} = waiting ->
        not_past_source(resident_id, path, waiting.proposed_person, waiting.proposed_domain)

      nil ->
        :ok
    end
  end

  def accepted_within(_resident_id, _path, _accept, _proposals), do: :ok

  # Wider: some audience the classification would reach that the
  # source's labels do not (kumbukumbu#85's own decision, both ways).
  defp wider?(resident_id, classified, labels) do
    copy = %{classified: classified, ledger: nil, source: "copy"}
    source = %{classified: nil, ledger: Kumbukumbu.labels_ledger(labels), source: "source"}

    resident_id
    |> probes()
    |> Enum.any?(fn audience ->
      reaches?(resident_id, audience, copy) and not reaches?(resident_id, audience, source)
    end)
  end

  defp reaches?(resident_id, audience, file),
    do: match?({:ok, _}, Kumbukumbu.delivery_check_file(resident_id, %{}, audience, file))

  # Every audience past the dyad a classification decides: her house,
  # each workspace she is on, a publication, the researcher.
  defp probes(resident_id) do
    house =
      case Gaia.resident_household(resident_id) do
        %{id: id} -> [Kumbukumbu.audience("household", id)]
        _none -> []
      end

    house ++
      [
        Kumbukumbu.audience("publication", "substack"),
        Kumbukumbu.audience("researcher", "reader")
      ]
  end

  @doc "Kept labels in words: `person/domain` each, the common room, or unclassified."
  @spec label_words([map()] | {:ledger, list()}) :: String.t()
  def label_words({:ledger, _ledger}), do: "her file's"

  def label_words(labels) do
    Enum.map_join(labels, ", ", fn
      %{"kind" => "common_room"} -> "the common room"
      %{"kind" => kind} -> kind
      %{"domain" => domain} -> domain
    end)
  end

  @doc """
  A copy's file in her library (seshat#177): its provenance as its front
  matter, then its words untransformed.
  """
  @spec file(t()) :: String.t()
  def file(copy) do
    lines = Enum.map_join(front(copy), "\n", fn {k, v} -> "#{k}: #{v}" end)
    "---\n" <> lines <> "\n---\n\n" <> copy.text
  end

  # ---- shared ----

  defp followed(reader, occ, from, opts) do
    case Resolution.follow(reader, occ, opts) do
      {:ok, followed} -> {:ok, followed}
      {:unresolved, %{words: words}} -> refuse(from, words)
    end
  end

  defp document(form, citation, text, base, commit, more) do
    Map.merge(
      %{
        form: form,
        kind: if(form == :code, do: "code", else: "document"),
        citation: citation,
        text: text,
        commit: commit,
        render: nil,
        digest: nil,
        source: "#{base}@#{commit}",
        labels: @common_room,
        path: nil,
        full_commit: nil,
        anchor: nil,
        occurrence: nil
      },
      more
    )
  end

  # The citation as written, less its pin and anchor.
  defp base(from),
    do: from |> String.split("#", parts: 2) |> hd() |> String.replace(~r/@[^@\/]*\z/, "")

  defp refuse(citation, words),
    do:
      {:error,
       Error.new(:seshat_copy_refused, :seshat_copy_source_refused,
         named: "from #{citation}: #{words}; nothing was written"
       )}
end
