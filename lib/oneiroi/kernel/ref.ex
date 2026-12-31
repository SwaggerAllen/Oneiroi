defmodule Oneiroi.Ref do
  @moduledoc """
  The reference grammar, in one place (spec §3.3, F26): how a record is
  named, cited and found again. Every module that parses or builds a
  citation reads it here; before this module the grammar was written out
  in eight places that each kept their own copy.

  The forms:

  - **A citation**: `<slug>:<kind>/<ref>`, the resident's own records and
    documents; `kind` is a record kind or a document kind from the
    library's registry, which the caller passes (`extract/2`), since the
    registry is the library's and this module is a leaf.
  - **A house citation**: `house/<name>:thread/<id>` or `:doc/<path>`,
    with `@<commit>` when pinned (gaia#44, sima-qian#61).
  - **A succession citation**: `succession/<her slug>-<episode>:` with
    the house's refs and pin (seshat#116).
  - **A target**: the citation without its slug, `<kind>/<ref>`
    (`bookmark/42`, `journal/2026-11-01/3`), how retrieval, the input
    ledger and the labels pass name a record of the resident's own.
  - **A document path**: the file a document citation names
    (`document_path/2`).

  A leaf: it names no module outside itself and its kind table
  (`Oneiroi.Ref.Kinds`), so every system can read it without a
  dependency, and the compile-connected ratchet stays at 0.
  """

  alias Oneiroi.Ref.Grammar
  alias Oneiroi.Ref.Kinds

  # A house's whole citation, for the readers that take one alone.
  @house_table Grammar.table([], [])
  # The shelf's kinds, a thread and a document: a house's queue kinds
  # (task, step, question; sunna#223) are citations but no shelf path.
  @shelf_kinds ~w(thread doc)
  @bookmark_table Grammar.table(["bookmark"], [])
  @code_table Grammar.table([], [])

  # `<slug>:<rest>`: the slug and everything after its colon, for a
  # reader that dispatches on the rest itself (C0's items, janus#9).
  @split ~r{\A(?<slug>[a-z0-9][a-z0-9-]*):(?<rest>.+)\z}

  # A housemate's published draft (seshat/library#20): `<slug>:<path>`, with
  # `@<commit>` when pinned.
  @housemate ~r/\A([a-z0-9][a-z0-9-]{0,63}):([^@\s]+?)(?:@([0-9a-f]{7,40}))?\z/

  @typedoc "A citation as found: the slug, the kind, the ref and the target as written."
  @type citation :: %{slug: String.t(), kind: String.t(), ref: String.t(), target: String.t()}

  @doc "The record kinds a citation names (rows, not documents): the kind table's citable ones (seshat#14)."
  @spec record_kinds() :: [String.t()]
  def record_kinds, do: Kinds.citable()

  @doc "The document kinds whose file sits at the repository's root."
  @spec root_kinds() :: [String.t()]
  def root_kinds, do: Grammar.root_kinds()

  @doc """
  The grammar's table for a slug's kinds (apsu#63): `kinds`, the record
  kinds and the registry's document kinds (hers among them), in that
  order. Building it costs little; the library keeps one per node.
  """
  @spec pattern([String.t()]) :: Grammar.table()
  def pattern(kinds) when is_list(kinds), do: Grammar.table(record_kinds(), kinds)

  @doc """
  Every citation in a text, in order of first appearance, each distinct
  string once with its count (apsu#63): the grammar's occurrence
  (`Oneiroi.Ref.Grammar`), with `slug` (the scope as written without its
  server: a resident's slug, `house/<name>`, `succession/<name>` or
  `github/<owner>/<repo>`), `target` (the string as written) and its
  ordinal. `table` is `pattern/1`'s; `opts[:pulls_repo]` names the
  repository of the legacy `github:pr/<n>`.
  """
  @spec extract(String.t(), Grammar.table(), keyword()) :: [map()]
  def extract(text, %{} = table, opts \\ []) when is_binary(text) do
    text
    |> Grammar.occurrences(table, opts)
    |> Enum.with_index(1)
    |> Enum.map(fn {o, i} -> Map.merge(o, %{slug: o.scope, target: o.string, ordinal: i}) end)
  end

  @doc "Every appearance of a citation in `text`, ungrouped, each with its byte offset `at` (`Grammar.spans/3`)."
  @spec spans(String.t(), Grammar.table(), keyword()) :: [map()]
  def spans(text, %{} = table, opts \\ []) when is_binary(text),
    do: Grammar.spans(text, table, opts)

  @doc "The string a write stores for an occurrence (`Grammar.canonical/2`, apsu#63)."
  @spec canonical(map(), String.t() | nil) :: {:ok, String.t()} | {:refused, atom()}
  def canonical(occurrence, server), do: Grammar.canonical(occurrence, server)

  @doc """
  A pull request's citation, whole (sunna#212): `github/<owner>/<repo>:pr/<n>`,
  the pull request's address, or the legacy `github:pr/<n>`, which names
  `pulls_repo` (`BRAIN_PULLS_REPO`, `owner/name`). `{:ok, %{repo, number,
  full}}`, `full` the form it is stored in; `:error` for anything else.
  """
  @spec pull_request(term(), String.t() | nil) ::
          {:ok, %{repo: String.t(), number: pos_integer(), full: String.t()}} | :error
  def pull_request(citation, pulls_repo) when is_binary(citation) do
    with {:ok, %{form: :code, kind: "pr", scope: "github/" <> repo} = o} <-
           Grammar.parse(citation, @code_table, pulls_repo: pulls_repo),
         {:ok, full} <- Grammar.canonical(o, nil) do
      {:ok, %{repo: repo, number: String.to_integer(o.ref), full: full}}
    else
      _other -> :error
    end
  end

  def pull_request(_citation, _pulls_repo), do: :error

  @doc "Whether a citation names a pull request in any of its spellings, read by its characters alone (sunna#212)."
  @spec pull_request?(term()) :: boolean()
  def pull_request?(citation) when is_binary(citation),
    do: match?({:ok, %{form: :code, kind: "pr"}}, Grammar.parse(citation, @code_table))

  def pull_request?(_citation), do: false

  @doc "A citation's ref with its anchor, `<ref>#<anchor>`, as an outside source's key and a passage are read."
  @spec anchored(map()) :: String.t()
  def anchored(%{ref: ref, anchor: nil}), do: ref
  def anchored(%{ref: ref, anchor: anchor}), do: ref <> "#" <> anchor

  @doc "A resident's citation: `<slug>:<kind>/<ref>`."
  @spec format(String.t(), String.t(), String.t() | integer()) :: String.t()
  def format(slug, kind, ref), do: "#{slug}:#{kind}/#{ref}"

  @doc "A house's citation: `house/<name>:<kind>/<ref>`, the ref carrying its pin."
  @spec house(String.t(), String.t(), String.t()) :: String.t()
  def house(name, kind, ref), do: "house/#{name}:#{kind}/#{ref}"

  @doc "A succession workspace's citation: `succession/<name>:<kind>/<ref>`, the ref carrying its pin."
  @spec succession(String.t(), String.t(), String.t()) :: String.t()
  def succession(name, kind, ref), do: "succession/#{name}:#{kind}/#{ref}"

  @doc "A ref pinned to a commit, `<ref>@<commit>`; the ref itself when there is none."
  @spec pinned(String.t(), String.t() | nil) :: String.t()
  def pinned(ref, nil), do: ref
  def pinned(ref, commit), do: ref <> "@" <> commit

  # What may follow a stored citation's last `@` for it to be a pin: a
  # commit, then the grammar's anchor if any (apsu#101).
  @pin_tail ~r/\A([0-9a-f]{7,40})(?:#([A-Za-z0-9_-](?:[A-Za-z0-9_.:-]*[A-Za-z0-9_-])?))?\s*\z/

  @doc """
  A stored citation and its pin, `{unpinned, pin | nil}`
  (apsu#101): the pin is what follows the text's last `@`
  when that is a commit (7 to 40 lowercase hex characters, an anchor
  `#<anchor>` and trailing whitespace allowed after it), and the
  unpinned text is everything before that `@`, the anchor kept. Anything
  else has no pin and is its own unpinned text, so an `@` in a server's
  name (`house/strut@home.example:doc/a.md`), in an address's path
  (`https://example.com/@lily/today`) or before a malformed pin is never
  read as one. Any string takes it, whether or not the grammar reads it:
  a queue artifact may be an address. The client's `splitPin` is held to
  the same table (`test/fixtures/ref/pins.json`).
  """
  @spec split_pin(String.t()) :: {String.t(), String.t() | nil}
  def split_pin(text) when is_binary(text) do
    case :binary.matches(text, "@") do
      [] ->
        {text, nil}

      found ->
        {at, 1} = List.last(found)
        tail = binary_part(text, at + 1, byte_size(text) - at - 1)
        head = binary_part(text, 0, at)

        case Regex.run(@pin_tail, tail) do
          [_all, pin] -> {head, pin}
          [_all, pin, anchor] -> {head <> "#" <> anchor, pin}
          nil -> {text, nil}
        end
    end
  end

  @doc "A stored citation's pin, or nil (`split_pin/1`, apsu#101)."
  @spec pin_of(String.t() | nil) :: String.t() | nil
  def pin_of(nil), do: nil
  def pin_of(text) when is_binary(text), do: text |> split_pin() |> elem(1)

  @doc "A stored citation without its pin, as written (`split_pin/1`, apsu#101)."
  @spec unpinned(String.t()) :: String.t()
  def unpinned(text) when is_binary(text), do: text |> split_pin() |> elem(0)

  @doc """
  A house citation's parts: `{:ok, %{house, kind, ref, path, at}}`, `path`
  what `household_read` takes; `:error` for anything else.
  """
  @spec parse_house(term()) :: {:ok, map()} | :error
  def parse_house(text) when is_binary(text) do
    case Grammar.parse(text, @house_table) do
      {:ok, %{form: :house, malformed: nil, kind: kind} = o} when kind in @shelf_kinds ->
        "house/" <> house = o.scope

        {:ok,
         %{
           house: house,
           kind: o.kind,
           ref: o.ref,
           path: shelf_path(o.kind, o.ref),
           at: o.pin,
           server: o.server
         }}

      _other ->
        :error
    end
  end

  def parse_house(_other), do: :error

  @doc """
  A succession workspace's citation's parts: `{:ok, %{succession, kind,
  ref, path, at}}`, `succession` the `<her slug>-<episode>` name;
  `:error` for anything else.
  """
  @spec parse_succession(term()) :: {:ok, map()} | :error
  def parse_succession(text) when is_binary(text) do
    case Grammar.parse(text, @house_table) do
      {:ok, %{form: :succession, malformed: nil, kind: kind} = o} when kind in @shelf_kinds ->
        "succession/" <> name = o.scope

        {:ok,
         %{
           succession: name,
           kind: o.kind,
           ref: o.ref,
           path: shelf_path(o.kind, o.ref),
           at: o.pin,
           server: o.server
         }}

      _other ->
        :error
    end
  end

  def parse_succession(_other), do: :error

  defp shelf_path("thread", ref), do: "threads/" <> ref
  defp shelf_path(_doc, ref), do: ref

  @doc """
  `<slug>:<rest>`, split at its first colon: `{:ok, slug, rest}`, or
  `:error` when the text is not of that shape. The rest is the reader's
  to dispatch on; the slug is the reader's to check.
  """
  @spec split(String.t()) :: {:ok, String.t(), String.t()} | :error
  def split(citation) when is_binary(citation) do
    case Regex.named_captures(@split, citation) do
      %{"slug" => slug, "rest" => rest} -> {:ok, slug, rest}
      nil -> :error
    end
  end

  @doc "A housemate's published draft's citation, `<slug>:<path>[@<commit>]`: `{:ok, slug, path, commit | nil}`, or `:error` (a house's is not one)."
  @spec parse_housemate(term()) :: {:ok, String.t(), String.t(), String.t() | nil} | :error
  def parse_housemate(cite) when is_binary(cite) do
    case Regex.run(@housemate, cite) do
      [_, "house" <> _, _ | _] -> :error
      [_, slug, path] -> {:ok, slug, path, nil}
      [_, slug, path, commit] -> {:ok, slug, path, commit}
      _no -> :error
    end
  end

  def parse_housemate(_other), do: :error

  @doc "A housemate's published draft's citation: `<slug>:<path>@<commit>`."
  @spec housemate(String.t(), String.t(), String.t()) :: String.t()
  def housemate(slug, path, commit), do: "#{slug}:#{path}@#{commit}"

  @doc """
  The bookmark numbers `<slug>:bookmark/<n>` names in a text, each as
  `{slug, n}` in order: the digits after `bookmark/`, whatever follows
  them. A bookmark's own words cite others this way (kumbukumbu#53).
  Read through the grammar (apsu#63), so one in a code span is none.
  """
  @spec bookmark_numbers(String.t()) :: [{String.t(), pos_integer()}]
  def bookmark_numbers(text) when is_binary(text) do
    for %{form: :resident, kind: "bookmark", scope: slug, ref: ref, count: count} <-
          Grammar.occurrences(text, @bookmark_table),
        {n, _rest} <- [Integer.parse(ref)],
        n > 0,
        _ <- 1..count,
        do: {slug, n}
  end

  @doc """
  Whether any form of citation names one of `kinds` as its kind: a
  `:<kind>/` anywhere in it, so a resident's, a house's and a
  succession's citation are read alike (janus#43's raw records).
  """
  @spec names_kind?(String.t(), [String.t()]) :: boolean()
  def names_kind?(citation, kinds) when is_binary(citation) and is_list(kinds),
    do: Regex.match?(Regex.compile!(":(#{Enum.join(kinds, "|")})/"), citation)

  @doc """
  A target, the citation without its slug: `<kind>/<ref>`, the ref's
  parts joined by `/` when given as a list (`journal/<day>/<n>`).
  """
  @spec target(String.t(), String.t() | integer() | [String.t() | integer()]) :: String.t()
  def target(kind, parts) when is_list(parts), do: Enum.join([kind | parts], "/")
  def target(kind, ref), do: "#{kind}/#{ref}"

  @doc "A target's kind and ref, split at its first `/`; `:error` when there is none."
  @spec parse_target(String.t()) :: {:ok, String.t(), String.t()} | :error
  def parse_target(target) when is_binary(target) do
    case String.split(target, "/", parts: 2) do
      [kind, ref] when kind != "" and ref != "" -> {:ok, kind, ref}
      _other -> :error
    end
  end

  @doc """
  The file a document citation names: `writing/the-bake-off` is
  `writing/the-bake-off.md`, a ref with an extension is the path itself,
  a root kind's is its name at the root (`keepsake/pocket-andrew` is
  `pocket-andrew.md`), and an anchor after `#` is not part of it.
  """
  @spec document_path(String.t(), String.t() | Date.t()) :: String.t()
  defdelegate document_path(kind, ref), to: Grammar

  @doc """
  Where one citation is expected, a bare `#<n>` refused as ambiguous
  with the forms to write instead (apsu#92), or `:ok`
  (`Grammar.ambiguous_number/1`).
  """
  @spec ambiguous_number(term()) :: :ok | {:ambiguous, String.t()}
  defdelegate ambiguous_number(text), to: Grammar

  @doc "The decision documents a short form may name, `{dir, name}`, at the grammar's version (apsu#70)."
  @spec decision_documents() :: [{String.t(), String.t()}]
  defdelegate decision_documents, to: Grammar
end
