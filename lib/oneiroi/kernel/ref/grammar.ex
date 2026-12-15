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
    the library's document kinds and her own); after `house/` and
    `succession/`, `thread` or `doc`, or a queue's `task`, `step` or
    `question` (sunna#223); after `github/`, `pr`, `file` or a numbered
    `decision` (seshat#169). Any other word in the kind's place is plain
    text.
  - **Exact refs** (apsu#70). A letter's, a letter to her next self's
    and a task's ref is one positive number with no leading zero; a
    step's exactly two, `<task>.<k>`; a question's a step's, then
    `/q<n>`; a decision's its document's path without `.md`, then
    `/<n>`. Any other ref of those kinds is a malformed ref, never the
    nearest valid one.
  - **A decision's short form** (apsu#70). `<name>#<n>`, with `system:`
    or `screen:` before a name that is both, is a decision of the
    platform's own repository wherever `<name>` is in the build's table
    of decision documents (`decision_documents/0`): the names of the
    `systems/` and `screens/` documents. It has no scope form, is read
    with the repository the caller names (`pulls_repo`), and is stored
    exactly as written. Prose shorthand (`2.18`, `54.8/q1`, `#2552`,
    `task #66`) has no scope and kind, and is never a citation.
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

  @version 2

  # A house's and a succession's shelf (thread, doc) and its queue's
  # targets (sunna#223).
  @queue_kinds ~w(task step question)
  @house_kinds ~w(thread doc) ++ @queue_kinds
  @code_kinds ~w(pr file decision)
  # A record whose ref is one number (apsu#70): a letter and a letter to
  # her next self.
  @numbered_records ~w(letter self_letter)

  @one ~r/\A[1-9][0-9]*\z/
  @step ~r/\A[1-9][0-9]*\.[1-9][0-9]*\z/
  @question ~r/\A[1-9][0-9]*\.[1-9][0-9]*\/q[1-9][0-9]*\z/
  @decision_ref ~r/\A[a-z0-9][a-z0-9_-]*(?:\/[a-z0-9][a-z0-9_.-]*)*\/[1-9][0-9]*\z/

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
             "(?<name>[a-z][a-z0-9-]*[a-z0-9])#(?<n>[1-9][0-9]*)(?![A-Za-z0-9_])"
         )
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

  @doc "Whether `ref` is an exact ref of `kind` (apsu#70); a kind with no rule of its own takes any."
  @spec exact_ref?(String.t(), String.t()) :: boolean()
  def exact_ref?(kind, ref) when kind in ["letter", "self_letter", "task"],
    do: Regex.match?(@one, ref)

  def exact_ref?("step", ref), do: Regex.match?(@step, ref)
  def exact_ref?("question", ref), do: Regex.match?(@question, ref)
  def exact_ref?("decision", ref), do: Regex.match?(@decision_ref, ref)
  def exact_ref?(_kind, _ref), do: true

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
          do: Map.merge(occ, %{string: binary_part(text, at, len), at: at})

    taken = excluded ++ for([{at, len} | _] <- matched, do: {at, at + len})

    Enum.sort_by(cited ++ addresses(text, code) ++ shorts(text, taken, opts), & &1.at)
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

  defp read(:code, %{kind: "decision"} = p, _table, _opts) do
    "github/" <> repo = p.scope

    with {:ok, pin, malformed} <- pin(p.pin) do
      malformed = if exact_ref?("decision", p.ref), do: malformed, else: "malformed ref"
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

  defp read(form, %{kind: kind} = p, _table, _opts)
       when form in [:house, :succession] and kind in @house_kinds do
    with {:ok, pin, malformed} <- pin(p.pin) do
      identity = if kind == "doc", do: with_extension(p.ref), else: p.ref
      %{base(form, p, pin, malformed, spelling(p, kind, form)) | identity: identity}
    end
  end

  defp read(:resident, %{kind: kind} = p, table, _opts) do
    cond do
      kind == "transcript" -> transcript(p)
      kind in table.records -> record(p)
      kind in table.documents -> document(p)
      true -> nil
    end
  end

  defp read(_form, _parts, _table, _opts), do: nil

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

    for [{at, len}, prefix, name, n] <- Regex.scan(@short, text, return: :index),
        not inside?(at, taken),
        dir = short_dir(group(text, prefix), group(text, name)),
        is_binary(dir) do
      ref = "#{dir}/#{group(text, name)}/#{group(text, n)}"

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

  # Which document a short form names: its prefix's, or the one directory
  # holding the name; a name both hold, unprefixed, is plain text.
  defp short_dir("system", name), do: if({"systems", name} in @decision_documents, do: "systems")
  defp short_dir("screen", name), do: if({"screens", name} in @decision_documents, do: "screens")

  defp short_dir("", name) do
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
