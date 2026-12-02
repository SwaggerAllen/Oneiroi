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

  A leaf: it names no other module, so every system can read it without
  a dependency, and the compile-connected ratchet stays at 0.
  """

  # A ref opens and closes on a letter, a digit, `-` or `_`, so the full
  # stop closing a sentence stays with the sentence; `-` and `_` because a
  # session key is base64url and opens or closes on them about one time
  # in sixteen, which cut a transcript citation short.
  @ref "([A-Za-z0-9_-](?:[A-Za-z0-9_.\\/#:-]*[A-Za-z0-9_-])?)"

  # A house's ref stops before `@` and never takes a `:`, so the commit
  # is its own group.
  @house_ref "([A-Za-z0-9_-](?:[A-Za-z0-9_.\\/#-]*[A-Za-z0-9_-])?)(?:@([0-9a-f]{7,40}))?"
  @house_name "([a-z][a-z0-9-]{1,39})"
  @succession_name "([a-z][a-z0-9-]*-[0-9]+)"

  @house_citation Regex.compile!(
                    "(?<![\\w\\/:])house\\/" <> @house_name <> ":(thread|doc)\\/" <> @house_ref
                  )
  @house_whole Regex.compile!(
                 "\\Ahouse\\/" <> @house_name <> ":(thread|doc)\\/" <> @house_ref <> "\\z"
               )
  @succession_citation Regex.compile!(
                         "(?<![\\w\\/:])succession\\/" <>
                           @succession_name <> ":(thread|doc)\\/" <> @house_ref
                       )
  @succession_whole Regex.compile!(
                      "\\Asuccession\\/" <>
                        @succession_name <> ":(thread|doc)\\/" <> @house_ref <> "\\z"
                    )

  # The record kinds a citation names, rows and not documents (seshat#14);
  # every document kind comes from the library's registry at the call.
  @record_kinds ~w(bookmark position prediction date figure transcript habit seed soul commitment web doc)

  # A document kind with no folder: its file is its name at the root
  # (seshat#29, #43, #44).
  @root_kinds ~w(keepsake root goals)

  # `<slug>:<rest>`: the slug and everything after its colon, for a
  # reader that dispatches on the rest itself (C0's items, janus#9).
  @split ~r{\A(?<slug>[a-z0-9][a-z0-9-]*):(?<rest>.+)\z}

  # A housemate's published draft (seshat#85): `<slug>:<path>`, with
  # `@<commit>` when pinned.
  @housemate ~r/\A([a-z0-9][a-z0-9-]{0,63}):([^@\s]+?)(?:@([0-9a-f]{7,40}))?\z/

  @typedoc "A citation as found: the slug, the kind, the ref and the target as written."
  @type citation :: %{slug: String.t(), kind: String.t(), ref: String.t(), target: String.t()}

  @doc "The record kinds a citation names (rows, not documents)."
  @spec record_kinds() :: [String.t()]
  def record_kinds, do: @record_kinds

  @doc "The document kinds whose file sits at the repository's root."
  @spec root_kinds() :: [String.t()]
  def root_kinds, do: @root_kinds

  @doc """
  The pattern that finds `<slug>:<kind>/<ref>` in a text, for `kinds`
  (the record kinds and the registry's document kinds, in that order).
  Compiling it costs; the library caches it per node.
  """
  @spec pattern([String.t()]) :: Regex.t()
  def pattern(kinds) when is_list(kinds),
    do: Regex.compile!("(?<![\\w\\/:])([a-z][a-z0-9-]*):(#{Enum.join(kinds, "|")})\\/" <> @ref)

  @doc """
  Every citation in a text, in order of first appearance, each once:
  slug, kind, ref, the target as written and its ordinal. `pattern` is
  `pattern/1`'s, for the kinds in force; a house's citations are marked
  `house/<name>` and a succession's `succession/<name>`, so neither ever
  shares a slug with a resident.
  """
  @spec extract(String.t(), Regex.t()) :: [map()]
  def extract(text, %Regex{} = pattern) when is_binary(text) do
    own =
      for [{at, _}, slug, kind, ref] <- scan(pattern, text),
          do: {at, %{slug: slug, kind: kind, ref: ref, target: format(slug, kind, ref)}}

    # An unpinned one has no commit group at all: a trailing group that
    # took no part is left out of the match, not given as "".
    houses =
      for [{at, _}, house, kind, ref | pin] <- scan(@house_citation, text) do
        ref = pinned(ref, pin_of(pin))
        {at, %{slug: "house/" <> house, kind: kind, ref: ref, target: house(house, kind, ref)}}
      end

    successions =
      for [{at, _}, name, kind, ref | pin] <- scan(@succession_citation, text) do
        ref = pinned(ref, pin_of(pin))

        {at,
         %{
           slug: "succession/" <> name,
           kind: kind,
           ref: ref,
           target: succession(name, kind, ref)
         }}
      end

    (own ++ houses ++ successions)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
    |> Enum.uniq_by(& &1.target)
    |> Enum.with_index(1)
    |> Enum.map(fn {c, i} -> Map.put(c, :ordinal, i) end)
  end

  defp pin_of([]), do: nil
  defp pin_of([""]), do: nil
  defp pin_of([commit | _]), do: commit

  # The match's offset, then its groups as text, an unmatched one "".
  defp scan(regex, text) do
    for [whole | parts] <- Regex.scan(regex, text, return: :index),
        do: [whole | Enum.map(parts, &group(text, &1))]
  end

  defp group(_text, {s, _l}) when s < 0, do: ""
  defp group(text, {s, l}), do: binary_part(text, s, l)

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

  @doc """
  A house citation's parts: `{:ok, %{house, kind, ref, path, at}}`, `path`
  what `household_read` takes; `:error` for anything else.
  """
  @spec parse_house(term()) :: {:ok, map()} | :error
  def parse_house(text) when is_binary(text) do
    case Regex.run(@house_whole, String.trim(text)) do
      [_, house, kind, ref | pin] ->
        {:ok, %{house: house, kind: kind, ref: ref, path: shelf_path(kind, ref), at: at(pin)}}

      nil ->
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
    case Regex.run(@succession_whole, String.trim(text)) do
      [_, name, kind, ref | pin] ->
        {:ok, %{succession: name, kind: kind, ref: ref, path: shelf_path(kind, ref), at: at(pin)}}

      nil ->
        :error
    end
  end

  def parse_succession(_other), do: :error

  defp shelf_path("thread", ref), do: "threads/" <> ref
  defp shelf_path(_doc, ref), do: ref

  defp at(pin) do
    case Enum.at(pin, 0, "") do
      "" -> nil
      commit -> commit
    end
  end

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
  """
  @spec bookmark_numbers(String.t()) :: [{String.t(), pos_integer()}]
  def bookmark_numbers(text) when is_binary(text) do
    ~r/(?<![\w\/:])([a-z][a-z0-9-]*):bookmark\/(\d+)/
    |> Regex.scan(text, capture: :all_but_first)
    |> Enum.map(fn [slug, n] -> {slug, String.to_integer(n)} end)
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
  def document_path(kind, ref) do
    ref = ref |> to_string() |> String.split("#") |> hd()
    name = if Path.extname(ref) == "", do: "#{ref}.md", else: ref
    if kind in @root_kinds, do: name, else: "#{kind}/#{name}"
  end
end
