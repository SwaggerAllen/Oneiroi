defmodule Oneiroi.Ref.Grammar do
  @moduledoc """
  The citation grammar (apsu#63, #64): one shape for every citation,
  `<scope>[@<server>]:<kind>/<ref>[@<pin>][#<anchor>]`, read by its
  characters and the kinds table alone. Nothing here asks whether a
  resident, a house, a row or a file exists: that is resolution's.

  - **Scopes.** A resident's slug, `house/<name>`, `succession/<name>`
    (each with an optional `@<server>`), or a code repository,
    `github/<owner>/<repo>`, which names its own host and takes no
    server.
  - **Kinds.** After a slug, a kind of the table the caller passes (the
    record kinds, a letter and a letter to her next self among them,
    the library's document kinds, her own and `folder`); after `house/` and
    `succession/`, `thread` or `doc`, or a queue's `task`, `step` or
    `question` (sunna#223); after `github/`, `pr`, `file` or a numbered
    `decision` (seshat#169). Any other word in the kind's place is plain
    text.
  - **Exact refs** (apsu#70). A letter's, a letter to her next self's
    and a task's ref is one positive number with no leading zero; a
    step's exactly two, `<task>.<k>`; a question's a step's, then
    `/q<n>`; a decision's its document's path without `.md`, then
    `/<n>`. A section's (apsu#71) its document's path without `.md`,
    then its number, decimal components joined by `.`, each with no
    leading zero (`0` included). A message's and a reply draft's one
    positive number. A thread's, its id alone or its id, `/` and a
    reply's positive number; a third component or a trailing `/` is
    malformed. Any other ref of those kinds is a malformed ref, never
    the nearest valid one.
  - **A folder** (seshat/citations#5). Its path includes its closing
    slash, before the pin if one is present. With the server named,
    `folder/<path>/` is canonical even without an extension.
  - **A spec section's short form** (apsu#71). `spec §<n>`, with or
    without a space after the `§`, is a section of the platform's own
    repository's `design/oneiroi-spec.md`, read by the one pattern the
    `docs` check reads spec citations with (`spec_section_pattern/0`),
    stored exactly as written, never refused and never pinned. A bare
    `§<n>`, `conventions §<n>` and `spec section <n>` are prose.
  - **A decision's short form** (apsu#70). `<name>#<n>`, with `system:`
    or `screen:` before a name that is both, is a decision of the
    platform's own repository wherever `<name>` is in the build's table
    of decision documents (`decision_documents/0`): the names of the
    `systems/` and `screens/` documents. It has no scope form, is read
    with the repository the caller names (`pulls_repo`), and is stored
    exactly as written. A subsystem's decision (apsu#91),
    `<system>/<subsystem>#<n>`, unprefixed (`system:` in front is a
    resident citation's shape), is the same form for a system that has a
    `systems/` document: `systems/<system>/<subsystem>/<n>`. Prose
    shorthand (`2.18`, `54.8/q1`, `#2552`, `task #66`) has no scope and
    kind, and is never a citation.
  - **A house task's short form** (apsu#92). `T<n>`, a capital `T` and a
    positive number with no leading zero standing alone, is task `<n>` of
    the reader's own house queue: kind `task`, ref `<n>`, its house the
    one the caller names (`house`) or, unnamed, the reader's own at
    resolution. Stored exactly as written, never pinned.
  - **A bare number is no citation** (apsu#92). Where one citation is
    expected, a bare `#<n>` is refused as ambiguous, never guessed:
    `ambiguous_number/1` names it and the forms to write instead.
  - **Pins and anchors.** A pin is 7 to 40 hex characters; anything
    else after the ref's `@` is a malformed pin, never unpinned. A pin
    on a record (a transcript among them) is malformed too.
  - **Exclusions.** Inline code spans, fenced blocks and addresses
    (`<scheme>://…` or `mailto:…` up to whitespace) hold no citation;
    the code host's whole pull-request and blob addresses are read as
    their targets.
  - **The reader's other spellings.** A scope without its server, a
    document without its extension, `transcript/<session>#<turn>` and
    the ledger's `transcript/<session>/<sequence>`, and the legacy
    `github:pr/<n>`, whose repository the caller names
    (`BRAIN_PULLS_REPO`, sunna#212).

  Each distinct as-written string is one occurrence with its count, in
  order of first appearance; two strings are never folded into one.

  A leaf, like `Oneiroi.Ref`: it names no module outside itself.
  """

  @version 6

  # A house's and a succession's shelf (thread, doc) and its queue's
  # targets (sunna#223).
  @queue_kinds ~w(task step question)
  @house_kinds ~w(thread doc) ++ @queue_kinds
  @code_kinds ~w(pr file decision section)
  # A record whose ref is one number (apsu#70, #71): a letter, a letter
  # to her next self, an outside message and a drafted reply.
  @numbered_records ~w(letter self_letter message reply_draft)

  @one ~r/\A[1-9][0-9]*\z/
  @step ~r/\A[1-9][0-9]*\.[1-9][0-9]*\z/
  @question ~r/\A[1-9][0-9]*\.[1-9][0-9]*\/q[1-9][0-9]*\z/
  @decision_ref ~r/\A[a-z0-9][a-z0-9_-]*(?:\/[a-z0-9][a-z0-9_.-]*)*\/[1-9][0-9]*\z/
  # A section (apsu#71): a document's path, then a heading's number.
  @section_ref ~r/\A[A-Za-z0-9_-][A-Za-z0-9_.-]*(?:\/[A-Za-z0-9_.-]+)*\/(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*))*\z/
  # A thread whole, or one reply of it (apsu#71): an id holds no `/`.
  @thread_ref ~r/\A[A-Za-z0-9_.:-]+(?:\/[1-9][0-9]*)?\z/
  # The spec's section short form (apsu#71): the one pattern the `docs`
  # check reads spec citations with (apsu#37), held here.
  @spec_section ~r/\bspec\s+§\s?(\d+(?:\.\d+)*)/
  @spec_document "design/oneiroi-spec"

  # The decision documents (apsu#70): every `systems/` and `screens/`
  # document but a README and a reasons sibling, read from the tree at
  # the build and versioned with the code, never from the live tree.
  @root Path.expand("../../../..", __DIR__)
  @decision_dirs ~w(systems screens)
  @decision_files for dir <- @decision_dirs,
                      file <- Path.wildcard(Path.join([@root, dir, "*.md"])),
                      name = Path.basename(file, ".md"),
                      name != "README" and not String.ends_with?(name, ".reasons"),
                      do: {dir, name, file}
  for dir <- @decision_dirs, do: @external_resource(Path.join(@root, dir))
  for {_dir, _name, file} <- @decision_files, do: @external_resource(file)

  @decision_documents @decision_files
                      |> Enum.map(fn {dir, name, _f} -> {dir, name} end)
                      |> Enum.sort()
  @short Regex.compile!(
           "(?<![A-Za-z0-9_\\/.:#&@-])(?:(?<prefix>system|screen):)?" <>
             "(?<name>[a-z][a-z0-9-]*[a-z0-9])(?:\\/(?<sub>[a-z](?:[a-z0-9_-]*[a-z0-9])?))?" <>
             "#(?<n>[1-9][0-9]*)(?![A-Za-z0-9_])"
         )
  # A house task's short form (apsu#92): `T<n>` standing alone.
  # A sentence's full stop or a colon may follow it; `T12.3`, `T12/3` and
  # `T12-x` are no task.
  @short_task ~r/(?<![A-Za-z0-9_\/.:#&@-])T(?<n>[1-9][0-9]*)(?![A-Za-z0-9_\/@-]|[.:][A-Za-z0-9])/
  # A bare number given where one citation is expected (apsu#92).
  @bare_number ~r/\A#[0-9]+\z/
  # Outside sources take a pin (seshat#151); every other record kind is a
  # record, and a pin on it is malformed (apsu#63).
  @pinnable_records ~w(web doc)

  @boundary "(?<![A-Za-z0-9\\/.:@_-])"
  @slug "[a-z][a-z0-9-]*"
  @house "house\\/[a-z][a-z0-9-]{1,39}"
  @succession "succession\\/[a-z][a-z0-9-]*-[0-9]+"
  @code "github\\/[A-Za-z0-9_.-]+\\/[A-Za-z0-9_.-]+"
  @server "[a-z0-9-]+(?:\\.[a-z0-9-]+)+"
  @ref "[A-Za-z0-9_-](?:[A-Za-z0-9_.\\/:-]*[A-Za-z0-9_-])?"
  @anchor "[A-Za-z0-9_-](?:[A-Za-z0-9_.:-]*[A-Za-z0-9_-])?"

  @citation Regex.compile!(
              @boundary <>
                "(?<scope>#{@code}|#{@house}|#{@succession}|#{@slug})" <>
                "(?:@(?<server>#{@server}))?" <>
                ":(?<kind>[a-z][a-z0-9_-]*)\\/(?<ref>#{@ref})" <>
                "(?<pin>@[A-Za-z0-9]*)?" <>
                "(?:#(?<anchor>#{@anchor}))?"
            )

  @address ~r{(?<![A-Za-z0-9])(?:[a-zA-Z][a-zA-Z0-9+.-]*://|mailto:)\S+}
  @pull_address ~r{\Ahttps://github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/pull/(\d+)/?}
  @blob_address ~r|\Ahttps://github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/blob/([0-9a-f]{7,40})/([A-Za-z0-9_./-]*[A-Za-z0-9_-])(?:#(L\d+(?:-L\d+)?))?|
  @commit ~r/\A[0-9a-f]{7,40}\z/
  @server_shape Regex.compile!("\\A#{@server}\\z")
  @root_kinds ~w(keepsake root goals)

  @typedoc "Which scope form an occurrence is in."
  @type form :: :resident | :house | :succession | :code

  @typedoc """
  The kinds the grammar knows for a slug: `records`, the record kinds,
  rows rather than documents (`Oneiroi.Ref.Kinds.citable/0`), and
  `documents`, every document kind (the library's and her own).
  """
  @type table :: %{records: [String.t()], documents: [String.t()], version: pos_integer()}

  @typedoc "One occurrence: a distinct as-written string, with its parts and its count."
  @type occurrence :: %{
          string: String.t(),
          form: form(),
          scope: String.t() | nil,
          server: String.t() | nil,
          kind: String.t(),
          ref: String.t(),
          pin: String.t() | nil,
          anchor: String.t() | nil,
          identity: String.t() | nil,
          spelling: atom(),
          malformed: String.t() | nil,
          count: pos_integer(),
          at: non_neg_integer()
        }

  @doc "The grammar's version: a kind added in code changes it, and older text extracts the new kind at the next rebuild."
  @spec version() :: pos_integer()
  def version, do: @version

  @doc "The table for a slug's kinds: the record kinds and the document kinds, each list as given."
  @spec table([String.t()], [String.t()]) :: table()
  def table(records, documents),
    do: %{records: records, documents: documents -- records, version: @version}

  @doc "The kinds a house's or a succession's citation takes."
  @spec house_kinds() :: [String.t()]
  def house_kinds, do: @house_kinds

  @doc "The kinds a code repository's citation takes."
  @spec code_kinds() :: [String.t()]
  def code_kinds, do: @code_kinds

  @doc "The kinds of a queue's targets after `house/` or `succession/` (sunna#223)."
  @spec queue_kinds() :: [String.t()]
  def queue_kinds, do: @queue_kinds

  @doc """
  The decision documents a short form `<name>#<n>` names (apsu#70), each
  `{dir, name}`, `dir` `systems` or `screens`, sorted: the build's table,
  versioned with the code.
  """
  @spec decision_documents() :: [{String.t(), String.t()}]
  def decision_documents, do: @decision_documents

  @doc """
  Where one citation is expected and the whole text is a bare `#<n>`
  (apsu#92): `{:ambiguous, words}`, the refusal naming the forms to
  write instead, never a guess at which it meant; `:ok` for anything
  else, which the caller reads as it always has.
  """
  @spec ambiguous_number(term()) :: :ok | {:ambiguous, String.t()}
  def ambiguous_number(text) when is_binary(text) do
    trimmed = String.trim(text)

    if Regex.match?(@bare_number, trimmed) do
      "#" <> n = trimmed

      {:ambiguous,
       "#{trimmed} is ambiguous: a bare number names nothing on its own. Write T#{n} for a house task, PR ##{n} for a pull request, letter ##{n} for a letter, or <system>##{n} for a decision (sunna##{n})"}
    else
      :ok
    end
  end

  def ambiguous_number(_text), do: :ok

  # The rule tables drive the parser and its shared examples (seshat/citations#7).
  @exact_refs %{
    "letter" => @one,
    "self_letter" => @one,
    "task" => @one,
    "message" => @one,
    "reply_draft" => @one,
    "step" => @step,
    "question" => @question,
    "decision" => @decision_ref,
    "section" => @section_ref,
    "thread" => @thread_ref
  }
  @trailing %{"thread" => :reply, "folder" => :folder}
  @spellings ~w(short canonical turn_anchor sequence legacy full address short_decision short_section short_task)a

  @doc "Kinds with a rule of their own, including refs that consume a trailing slash."
  @spec rule_kinds() :: [String.t()]
  def rule_kinds,
    do:
      Enum.uniq(
        Map.keys(@exact_refs) ++ Map.keys(@trailing) ++ @pinnable_records ++ ["transcript"]
      )

  @doc "The spellings the grammar distinguishes."
  @spec spellings() :: [atom()]
  def spellings, do: @spellings

  @doc "Whether `ref` is an exact ref of `kind` (apsu#70); a kind with no rule of its own takes any."
  @spec exact_ref?(String.t(), String.t()) :: boolean()
  def exact_ref?(kind, ref) do
    case @exact_refs[kind] do
      nil -> true
      regex -> Regex.match?(regex, ref)
    end
  end

  @doc """
  The spec's section short form, `spec §<n>` (apsu#71): the one pattern
  both the `docs` check (apsu#37) and the extractor read it with, its
  one group the number.
  """
  @spec spec_section_pattern() :: Regex.t()
  def spec_section_pattern, do: @spec_section

  @doc "The document `spec §<n>` names, its path without `.md` (apsu#71)."
  @spec spec_document() :: String.t()
  def spec_document, do: @spec_document

  @doc "Whether `text` is a server's spelling: lowercase labels of letters, digits and `-`, at least two, joined by `.` (apsu#64)."
  @spec server?(term()) :: boolean()
  def server?(text) when is_binary(text), do: Regex.match?(@server_shape, text)
  def server?(_other), do: false

  @doc """
  Every occurrence in `text`, in order of first appearance, each distinct
  string once with its count. `opts[:pulls_repo]` is the repository the
  legacy `github:pr/<n>` names (`owner/name`); without it, that form's
  scope and identity are nil.
  """
  @spec occurrences(String.t(), table(), keyword()) :: [occurrence()]
  def occurrences(text, %{} = table, opts \\ []) when is_binary(text) do
    text
    |> spans(table, opts)
    |> Enum.group_by(& &1.string)
    |> Enum.map(fn {_string, [first | _] = all} -> Map.put(first, :count, length(all)) end)
    |> Enum.sort_by(& &1.at)
  end

  @doc """
  Every appearance in `text`, in order, ungrouped: each occurrence where
  it stands, `at` its byte offset (a rewrite replaces each in place,
  seshat#150).
  """
  @spec spans(String.t(), table(), keyword()) :: [occurrence()]
  def spans(text, %{} = table, opts \\ []) when is_binary(text) do
    code = code(text)
    excluded = code ++ address_ranges(text)

    matched = Regex.scan(@citation, text, return: :index)

    cited =
      for [{at, len} | _] = match <- matched,
          not inside?(at, excluded),
          occ <- List.wrap(occurrence(text, match, table, opts)),
          do: trailing(occ, text, at, len)

    taken = excluded ++ for([{at, len} | _] <- matched, do: {at, at + len})

    Enum.sort_by(
      cited ++
        addresses(text, code) ++
        shorts(text, taken, opts) ++ sections(text, taken, opts) ++ tasks(text, taken, opts),
      & &1.at
    )
  end

  @doc """
  One whole string read as one citation: `{:ok, occurrence}`, or `:error`
  when it is not exactly one citation (surrounding whitespace aside).
  """
  @spec parse(String.t(), table(), keyword()) :: {:ok, occurrence()} | :error
  def parse(text, table, opts \\ [])

  def parse(text, %{} = table, opts) when is_binary(text) do
    trimmed = String.trim(text)

    case occurrences(trimmed, table, opts) do
      [%{string: ^trimmed, count: 1} = occ] -> {:ok, occ}
      _other -> :error
    end
  end

  def parse(_text, _table, _opts), do: :error

  defp trailing(occ, text, at, len) do
    if byte_size(text) > at + len and binary_part(text, at + len, 1) == "/" and
         is_map_key(@trailing, occ.kind) do
      slash(@trailing[occ.kind], occ, text, at, len)
    else
      Map.merge(occ, %{string: binary_part(text, at, len), at: at})
    end
  end

  # A thread's ref followed by `/` (apsu#71): a reply ref with a trailing
  # `/` is malformed, never the thread or the reply before it.
  defp slash(:reply, occ, text, at, len) do
    Map.merge(occ, %{
      string: binary_part(text, at, len + 1),
      at: at,
      ref: occ.ref <> "/",
      identity: occ.ref <> "/",
      pin: nil,
      malformed: "malformed ref"
    })
  end

  # A folder at a commit (seshat/citations#2): `<slug>:folder/<path>/@<commit>`,
  # the path's own `/` closing it before its pin.
  defp slash(:folder, occ, text, at, len) do
    rest = binary_part(text, at + len + 1, byte_size(text) - at - len - 1)

    {pin_text, pin, malformed} =
      case Regex.run(~r/\A@[A-Za-z0-9]*/, rest) do
        [raw] ->
          {pin, malformed} = pin!(raw)
          {raw, pin, malformed}

        nil ->
          {"", nil, nil}
      end

    Map.merge(occ, %{
      string: binary_part(text, at, len + 1 + byte_size(pin_text)),
      at: at,
      ref: occ.ref <> "/",
      identity: "folder/" <> occ.ref <> "/",
      spelling: server_spelling(occ),
      pin: pin,
      malformed: occ.malformed || malformed
    })
  end

  # ---- one match ----

  # A trailing group that took no part is left out of the match.
  defp occurrence(text, match, table, opts) when length(match) < 7,
    do: occurrence(text, match ++ List.duplicate({-1, 0}, 7 - length(match)), table, opts)

  defp occurrence(text, [_whole, scope, server, kind, ref, pin, anchor], table, opts) do
    parts = %{
      scope: group(text, scope),
      server: blank(group(text, server)),
      kind: group(text, kind),
      ref: group(text, ref),
      pin: blank(group(text, pin)),
      anchor: blank(group(text, anchor))
    }

    read(form(parts.scope), parts, table, opts)
  end

  defp form("github/" <> _), do: :code
  defp form("house/" <> _), do: :house
  defp form("succession/" <> _), do: :succession
  defp form(_slug), do: :resident

  # Code names its host and takes no server.
  defp read(:code, %{server: server}, _table, _opts) when not is_nil(server), do: nil

  defp read(:code, %{kind: kind} = p, _table, _opts) when kind in ["decision", "section"] do
    "github/" <> repo = p.scope

    with {:ok, pin, malformed} <- pin(p.pin) do
      malformed = if exact_ref?(kind, p.ref), do: malformed, else: "malformed ref"
      base(:code, p, pin, malformed, :full) |> Map.put(:identity, "#{repo}/#{p.ref}")
    end
  end

  defp read(:code, %{kind: kind} = p, _table, _opts) when kind in @code_kinds do
    "github/" <> repo = p.scope

    with {:ok, pin, malformed} <- pin(p.pin) do
      if kind == "pr" and not Regex.match?(~r/\A\d+\z/, p.ref),
        do: nil,
        else:
          base(:code, p, pin, malformed, :full)
          |> Map.put(:identity, "#{repo}/#{p.ref}")
    end
  end

  # The legacy `github:pr/<n>` (sunna#139): the platform's own repository.
  defp read(:resident, %{scope: "github", server: nil, kind: "pr"} = p, _table, opts) do
    if Regex.match?(~r/\A\d+\z/, p.ref) and is_nil(p.pin) and is_nil(p.anchor) do
      repo = opts[:pulls_repo]

      %{
        base(:code, p, nil, nil, :legacy)
        | scope: repo && "github/" <> repo,
          identity: repo && "#{repo}/#{p.ref}"
      }
    end
  end

  # A queue's task, step or question (sunna#223): a record, its ref exact,
  # a pin malformed.
  defp read(form, %{kind: kind} = p, _table, _opts)
       when form in [:house, :succession] and kind in @queue_kinds do
    malformed =
      cond do
        not exact_ref?(kind, p.ref) -> "malformed ref"
        is_binary(p.pin) -> "malformed pin"
        true -> nil
      end

    %{base(form, p, nil, malformed, server_spelling(p)) | identity: p.ref}
  end

  # A reply of a succession's thread has no form (apsu#71): its thread
  # ref stays seshat#116's, so a ref past the id is a malformed one.
  defp read(form, %{kind: kind} = p, _table, _opts)
       when form in [:house, :succession] and kind in @house_kinds do
    with {:ok, pin, malformed} <- pin(p.pin) do
      identity = if kind == "doc", do: with_extension(p.ref), else: p.ref
      malformed = if thread_exact?(form, kind, p.ref), do: malformed, else: "malformed ref"
      %{base(form, p, pin, malformed, spelling(p, kind, form)) | identity: identity}
    end
  end

  # Her own thread's reply (apsu#71): a record of her scope, unpinned as
  # her thread is; her thread whole stays the document it was.
  defp read(:resident, %{kind: "thread", ref: ref} = p, table, _opts) do
    if String.contains?(ref, "/") do
      malformed =
        cond do
          not exact_ref?("thread", ref) -> "malformed ref"
          is_binary(p.pin) -> "malformed pin"
          true -> nil
        end

      %{base(:resident, p, nil, malformed, server_spelling(p)) | identity: ref}
    else
      read_resident(p, table)
    end
  end

  defp read(:resident, p, table, _opts), do: read_resident(p, table)

  defp read(_form, _parts, _table, _opts), do: nil

  defp read_resident(%{kind: kind} = p, table) do
    cond do
      kind == "transcript" -> transcript(p)
      kind in table.records -> record(p)
      kind in table.documents -> document(p)
      true -> nil
    end
  end

  defp thread_exact?(:house, "thread", ref), do: exact_ref?("thread", ref)
  defp thread_exact?(:succession, "thread", ref), do: not String.contains?(ref, "/")
  defp thread_exact?(_form, _kind, _ref), do: true

  defp record(%{kind: kind} = p) do
    {pin, malformed} =
      cond do
        kind in @numbered_records and not exact_ref?(kind, p.ref) -> {nil, "malformed ref"}
        is_nil(p.pin) -> {nil, nil}
        kind in @pinnable_records -> pin!(p.pin)
        true -> {nil, "malformed pin"}
      end

    %{base(:resident, p, pin, malformed, server_spelling(p)) | identity: p.ref}
  end

  defp document(p) do
    with {:ok, pin, malformed} <- pin(p.pin) do
      path = document_path(p.kind, p.ref)

      spelling =
        if p.server && Path.extname(p.ref) != "", do: :canonical, else: :short

      %{base(:resident, p, pin, malformed, spelling) | identity: path}
    end
  end

  # A transcript (kumbukumbu#163): `<session>/<turn>`, canonical;
  # `<session>#<turn>`, the reader's; `<session>/<sequence>`, the ledger's
  # (all digits); `<session>`, the whole session. A pin is malformed.
  defp transcript(p) do
    malformed = if p.pin, do: "malformed pin"

    {identity, spelling, anchor} =
      case {String.split(p.ref, "/", parts: 2), p.anchor} do
        {[session], nil} ->
          {session, server_spelling(p), nil}

        {[session], turn} ->
          {session <> "/" <> turn, :turn_anchor, nil}

        {[session, segment], anchor} ->
          {session <> "/" <> segment, segment_spelling(p, segment), anchor}
      end

    %{base(:resident, p, nil, malformed, spelling) | identity: identity, anchor: anchor}
  end

  defp segment_spelling(p, segment),
    do: if(Regex.match?(~r/\A\d+\z/, segment), do: :sequence, else: server_spelling(p))

  defp server_spelling(%{server: nil}), do: :short
  defp server_spelling(_p), do: :canonical

  defp spelling(p, "doc", _form),
    do: if(p.server && Path.extname(p.ref) != "", do: :canonical, else: :short)

  defp spelling(p, _kind, _form), do: server_spelling(p)

  defp base(form, p, pin, malformed, spelling) do
    %{
      form: form,
      scope: p.scope,
      server: p.server,
      kind: p.kind,
      ref: p.ref,
      pin: pin,
      anchor: p.anchor,
      identity: nil,
      spelling: spelling,
      malformed: malformed
    }
  end

  # A pin as written: none, a commit, or malformed (`@`, `@xyz`, `@12`).
  defp pin(nil), do: {:ok, nil, nil}

  defp pin(raw) do
    {pin, malformed} = pin!(raw)
    {:ok, pin, malformed}
  end

  defp pin!("@" <> commit) do
    if Regex.match?(@commit, commit), do: {commit, nil}, else: {nil, "malformed pin"}
  end

  # ---- a decision's short form (apsu#70) ----

  # `<name>#<n>` where the name is a decision document's, outside code,
  # addresses and the citations already read: the platform's repository
  # (`pulls_repo`), stored as written.
  defp shorts(text, taken, opts) do
    repo = opts[:pulls_repo]

    for [{at, len}, prefix, name, sub, n] <- Regex.scan(@short, text, return: :index),
        not inside?(at, taken),
        dir = short_dir(group(text, prefix), group(text, name), group(text, sub)),
        is_binary(dir) do
      ref = "#{dir}/#{group(text, name)}/#{sub_part(group(text, sub))}#{group(text, n)}"

      %{
        string: binary_part(text, at, len),
        at: at,
        form: :code,
        scope: repo && "github/" <> repo,
        server: nil,
        kind: "decision",
        ref: ref,
        pin: nil,
        anchor: nil,
        identity: repo && "#{repo}/#{ref}",
        spelling: :short_decision,
        malformed: nil
      }
    end
  end

  defp sub_part(""), do: ""
  defp sub_part(sub), do: sub <> "/"

  # ---- a house task's short form (apsu#92) ----

  # `T<n>` outside code, addresses and the citations already read: task
  # `<n>` of the house the caller names, or of the reader's own house at
  # resolution (scope nil), stored as written.
  defp tasks(text, taken, opts) do
    house = opts[:house]

    for [{at, len}, n] <- Regex.scan(@short_task, text, return: :index),
        not inside?(at, taken) do
      %{
        string: binary_part(text, at, len),
        at: at,
        form: :house,
        scope: house && "house/" <> house,
        server: nil,
        kind: "task",
        ref: group(text, n),
        pin: nil,
        anchor: nil,
        identity: group(text, n),
        spelling: :short_task,
        malformed: nil
      }
    end
  end

  # ---- a spec section's short form (apsu#71) ----

  # `spec §<n>`, by the `docs` check's own pattern, outside code,
  # addresses and the citations already read: a section of the
  # platform's repository's spec, stored as written, never malformed.
  defp sections(text, taken, opts) do
    repo = opts[:pulls_repo]

    for [{at, len}, n] <- Regex.scan(@spec_section, text, return: :index),
        not inside?(at, taken) do
      ref = "#{@spec_document}/#{group(text, n)}"

      %{
        string: binary_part(text, at, len),
        at: at,
        form: :code,
        scope: repo && "github/" <> repo,
        server: nil,
        kind: "section",
        ref: ref,
        pin: nil,
        anchor: nil,
        identity: repo && "#{repo}/#{ref}",
        spelling: :short_section,
        malformed: nil
      }
    end
  end

  # Which document a short form names: its prefix's, or the one directory
  # holding the name; a name both hold, unprefixed, is plain text.
  # A subsystem's decision (apsu#91) is a system's: its system has a
  # `systems/` document, whatever the subsystem.
  # Unprefixed: `system:<name>/<sub>#<n>` is a resident's citation's shape.
  defp short_dir("", name, sub) when sub != "",
    do: if({"systems", name} in @decision_documents, do: "systems")

  defp short_dir(_prefix, _name, sub) when sub != "", do: nil

  defp short_dir("system", name, ""),
    do: if({"systems", name} in @decision_documents, do: "systems")

  defp short_dir("screen", name, ""),
    do: if({"screens", name} in @decision_documents, do: "screens")

  defp short_dir("", name, "") do
    case for({dir, ^name} <- @decision_documents, do: dir) do
      [dir] -> dir
      _none_or_both -> nil
    end
  end

  # ---- addresses ----

  # The code host's whole pull-request and blob addresses, read as their
  # targets; every other address is plain text.
  defp addresses(text, code) do
    for [{at, len}] <- Regex.scan(@address, text, return: :index),
        not inside?(at, code),
        occ <- List.wrap(address(binary_part(text, at, len))),
        do: Map.put(occ, :at, at)
  end

  defp address(address) do
    cond do
      m = Regex.run(@pull_address, address) ->
        [string, owner, repo, n] = m

        code(String.trim_trailing(string, "/"), owner, repo, "pr", n, nil, nil)
        |> Map.put(:identity, "#{owner}/#{repo}/#{n}")

      m = Regex.run(@blob_address, address) ->
        [string, owner, repo, commit, path | anchor] = m

        code(string, owner, repo, "file", path, commit, List.first(anchor))
        |> Map.put(:identity, "#{owner}/#{repo}/#{path}")

      true ->
        nil
    end
  end

  defp code(string, owner, repo, kind, ref, pin, anchor) do
    %{
      string: string,
      form: :code,
      scope: "github/#{owner}/#{repo}",
      server: nil,
      kind: kind,
      ref: ref,
      pin: pin,
      anchor: anchor,
      identity: nil,
      spelling: :address,
      malformed: nil
    }
  end

  # ---- exclusions ----

  # The ranges of code, fenced blocks and inline spans, each `{from, to}`
  # (to exclusive): nothing in them is read, the code host's addresses
  # included.
  defp code(text) do
    fences = fences(text)

    spans =
      for [{at, len} | _] <- Regex.scan(~r/(`+)(?:(?!\1).|\n)+?\1/s, text, return: :index),
          not inside?(at, fences),
          do: {at, at + len}

    fences ++ spans
  end

  defp address_ranges(text),
    do: for([{at, len}] <- Regex.scan(@address, text, return: :index), do: {at, at + len})

  # A fence opens on a line of three or more backticks or tildes and
  # closes on the next line of the same; an unclosed one runs to the end.
  defp fences(text) do
    lines = Regex.scan(~r/^[ ]{0,3}(`{3,}|~{3,})[^\n]*$/m, text, return: :index)

    lines
    |> Enum.map(fn [{at, len}, {fs, _fl}] -> {at, at + len, binary_part(text, fs, 1)} end)
    |> pair_fences(byte_size(text), [])
  end

  defp pair_fences([], _size, acc), do: Enum.reverse(acc)

  defp pair_fences([{from, _to, mark} | rest], size, acc) do
    case Enum.split_while(rest, fn {_f, _t, m} -> m != mark end) do
      {_skipped, [{_f, to, _m} | after_close]} ->
        pair_fences(after_close, size, [{from, to} | acc])

      {_skipped, []} ->
        Enum.reverse([{from, size} | acc])
    end
  end

  defp inside?(at, ranges), do: Enum.any?(ranges, fn {from, to} -> at >= from and at < to end)

  # ---- forms ----

  @doc """
  The string a write stores (apsu#63): the full form, with the server
  for every scope but code's, a document with its extension, a turn as
  `<session>/<turn>`, a pull request as `github/<owner>/<repo>:pr/<n>`.
  `server` is this server's name (`APSU_SERVER_NAME`), used where the
  occurrence names none. `{:refused, :server_name_absent}` when one is
  needed and there is none; `{:refused, :malformed}` for a malformed pin;
  `{:refused, :no_repository}` for a legacy pull request whose repository
  was not named; `{:refused, :sequence}` for the ledger's sequence, which
  only resolution can map to its turn.
  """
  @spec canonical(occurrence(), String.t() | nil) :: {:ok, String.t()} | {:refused, atom()}
  def canonical(%{malformed: why}, _server) when is_binary(why), do: {:refused, :malformed}
  # A decision's short form is stored exactly as written (seshat#169).
  def canonical(%{spelling: :short_decision, string: string}, _server), do: {:ok, string}
  # A spec section's short form too (seshat#171).
  def canonical(%{spelling: :short_section, string: string}, _server), do: {:ok, string}
  # A house task's short form too (apsu#92).
  def canonical(%{spelling: :short_task, string: string}, _server), do: {:ok, string}
  def canonical(%{form: :code, scope: nil}, _server), do: {:refused, :no_repository}

  def canonical(%{form: :code} = o, _server),
    do: {:ok, "#{o.scope}:#{o.kind}/#{o.ref}" <> pin_part(o.pin) <> anchor_part(o.anchor)}

  def canonical(%{spelling: :sequence}, _server), do: {:refused, :sequence}

  def canonical(%{server: nil}, nil), do: {:refused, :server_name_absent}

  def canonical(o, server) do
    server = o.server || server

    {:ok,
     "#{o.scope}@#{server}:#{o.kind}/#{canonical_ref(o)}" <>
       pin_part(o.pin) <> anchor_part(o.anchor)}
  end

  defp canonical_ref(%{kind: "transcript", identity: identity}), do: identity

  defp canonical_ref(%{form: form, kind: "doc", ref: ref}) when form in [:house, :succession],
    do: with_extension(ref)

  defp canonical_ref(%{form: :resident, kind: kind, ref: ref, identity: identity}) do
    if identity == document_path(kind, ref), do: with_extension(ref), else: ref
  end

  defp canonical_ref(%{ref: ref}), do: ref

  defp pin_part(nil), do: ""
  defp pin_part(pin), do: "@" <> pin
  defp anchor_part(nil), do: ""
  defp anchor_part(anchor), do: "#" <> anchor

  @doc "A ref with its extension: `.md` when it has none."
  @spec with_extension(String.t()) :: String.t()
  def with_extension(ref), do: if(Path.extname(ref) == "", do: ref <> ".md", else: ref)

  @doc """
  The file a document citation names: `writing/the-bake-off` is
  `writing/the-bake-off.md`, a ref with an extension is the path itself,
  a root kind's is its name at the root (`keepsake/pocket-andrew` is
  `pocket-andrew.md`), and an anchor after `#` is not part of it.
  """
  @spec document_path(String.t(), String.t() | Date.t()) :: String.t()
  def document_path(kind, ref) do
    name = ref |> to_string() |> String.split("#") |> hd() |> with_extension()
    if kind in @root_kinds, do: name, else: "#{kind}/#{name}"
  end

  @doc "The document kinds whose file sits at the repository's root."
  @spec root_kinds() :: [String.t()]
  def root_kinds, do: @root_kinds

  defp group(_text, {s, _l}) when s < 0, do: ""
  defp group(text, {s, l}), do: binary_part(text, s, l)

  defp blank(""), do: nil
  defp blank(text), do: text
end
