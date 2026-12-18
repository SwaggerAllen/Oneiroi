defmodule Oneiroi.Brain.Uses do
  @moduledoc """
  What retrieval did with each target in a turn, read off what the turn
  already holds (the resident's work order, 2026-11-02; spec §6.3's
  F11 is weighted from it): the sections it was given, the tools it
  called and what it cited. Pure: the turn records the list once
  (`Oneiroi.Kumbukumbu.record_retrieval/5`).

  A use is `%{target, stage, via}`. The target is in citation form
  without the slug (`bookmark/42`, `writing/the-bake-off`, `keepsake/
  pocket-andrew`, `transcript/<key>`, `habit/3`, `commitment/1`), so
  every kind of edge is counted the same way and a later weighting can
  tune any of them. The stages:

  - `considered`: the memory agent ranked it (the index's every ranked
    bookmark, near-misses included; each search hit).
  - `returned`: it was put in front of the brain (injected, or handed
    back by a search or a list).
  - `read`: a deliberate open delivered the record’s words.
  - `used`: a citation in an output or explicit feedback established use.

  Measurement only. Nothing here weighs anything, and the counts are the
  resident's to read before any weighting is tuned from them.
  """

  alias Oneiroi.Brain.Tools.Args
  alias Oneiroi.Ref
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Citations

  @type use :: %{target: String.t(), stage: String.t(), via: String.t()}

  # A section's refs, by its label, as the kind they number; the index's
  # are counted with its near-misses below. `movement`'s refs are turn
  # refs, which have no citation form of their own yet.
  @section_kinds %{"madeleine" => "bookmark", "character" => "habit"}

  @doc "The uses a turn's sections record: what the index ranked and listed, and what each other section carried."
  @spec from_injections([map()]) :: [use()]
  def from_injections(injections) when is_list(injections) do
    Enum.flat_map(injections, fn inj ->
      label = field(inj, :label)
      refs = inj |> field(:refs) |> List.wrap()

      case label do
        # The ranked index (kumbukumbu#46): the ranked are considered and
        # returned; the explored were drawn, not ranked, so returned
        # through `explored` alone; the seed is recorded as `seed`, what
        # the learned edges are read from and written from.
        "index" when is_map_key(inj, :common) ->
          Enum.flat_map(inj.common, &common_return/1) ++
            Enum.map(inj.seeds, &use("bookmark/#{&1}", "seed", "index"))

        "index" ->
          explored = inj |> field(:explored) |> List.wrap()
          seeds = inj |> field(:seeds) |> List.wrap()
          paths = field(inj, :paths)

          Enum.flat_map(refs -- explored, &index_return(Ref.target("bookmark", &1), paths)) ++
            Enum.map(explored, &use(Ref.target("bookmark", &1), "returned", "explored")) ++
            Enum.map(seeds, &use(Ref.target("bookmark", &1), "seed", "index"))

        # The exploration's draws (brain#68): returned through `explored`
        # alone, never considered, as before they had a slot of their own.
        "exploration" ->
          Enum.map(refs, &use(Ref.target("bookmark", &1), "returned", "explored"))

        "near-miss" when is_map_key(inj, :scored) ->
          Enum.map(inj.scored, &use(&1, "considered", "index"))

        "near-miss" ->
          inj
          |> field(:considered)
          |> List.wrap()
          |> Enum.map(&use(Ref.target("bookmark", &1), "considered", "index"))

        _ ->
          section_uses(label, inj, refs)
      end
    end)
  end

  defp section_uses(label, inj, refs) do
    case label do
      "promised" ->
        Enum.map(refs, &use("commitment/#{&1}", "carried", label))

      carried when carried in ["state", "journal"] ->
        Enum.map(field(inj, :source_refs) || [], &use(&1, "carried", label))

      "character" when is_map_key(inj, :source_refs) ->
        Enum.flat_map(Enum.uniq(inj.source_refs), &both(&1, label))

      label when is_map_key(@section_kinds, label) ->
        kind = @section_kinds[label]
        Enum.flat_map(refs, &both(Ref.target(kind, &1), label))

      _other ->
        []
    end
  end

  @doc """
  The uses a tool call records, from its name, its arguments and what it
  answered. A call that did not do it ("Not done: ...") records nothing.
  """
  @spec from_call(String.t(), map(), String.t(), String.t() | nil) :: [use()]
  def from_call(_name, _args, "", _slug), do: []
  def from_call(_name, _args, "Not done" <> _, _slug), do: []

  def from_call("bookmark_open", args, _output, _slug) do
    case Args.integer(args["number"]) do
      nil -> []
      n -> [use(Ref.target("bookmark", n), "read", "bookmark_open")]
    end
  end

  def from_call("library_read", %{"path" => "scenes/" <> file}, output, _) do
    day = String.slice(file, 0, 10)

    delivered(~r/^## (\d+)\. /m, output, "scenes/#{day}", "read", "library_read") ++
      delivered(
        ~r/^### Correction to scene \d+ \(row (\d+),/m,
        output,
        "scenes/#{day}",
        "read",
        "library_read"
      )
  end

  def from_call("library_read", %{"path" => "journal/" <> file}, output, _) do
    journal(String.slice(file, 0, 10), output, "library_read")
  end

  def from_call("library_read", args, output, slug) do
    case Regex.run(~r/^(\S+) \(\w+, (\d+) bytes/m, output) do
      [_, _, "0"] -> []
      [_, "journal/" <> file, _] -> journal(String.slice(file, 0, 10), output, "library_read")
      [_, "scenes/" <> _ = file, _] -> from_call("library_read", %{"path" => file}, output, slug)
      [_, path, _] -> document_read(path, slug)
      nil -> document_read(args["path"], slug)
    end
  end

  def from_call("writing_get", args, _output, _slug) do
    case to_string(args["slug"] || "") do
      "" -> []
      s -> [use(Ref.target("writing", Path.rootname(s, ".md")), "read", "writing_get")]
    end
  end

  # Each line of the list is an index line, `#<number> ...`.
  def from_call("bookmark_list", _args, output, _slug) do
    ~r/^#(\d+) /m
    |> Regex.scan(output, capture: :all_but_first)
    |> Enum.map(fn [n] -> use(Ref.target("bookmark", n), "returned", "bookmark_list") end)
  end

  # Each hit names its document as `[<path>] passage ...`; a document
  # with several passages among the hits is one target, counted once.
  def from_call("library_search", _args, output, slug) do
    ~r/^\[([^\]]+)\] passage (.*?)(?=^\[[^\]]+\] passage |\z)/ms
    |> Regex.scan(output, capture: :all_but_first)
    |> Enum.flat_map(fn [path, words] -> search_targets(path, words, slug) end)
    |> Enum.uniq()
    |> Enum.flat_map(&both(&1, "library_search"))
  end

  def from_call("transcript_read", %{"session" => key}, output, _) when is_binary(key) do
    delivered(
      ~r/^\[([^\]\s]+)\] (?:user|assistant|system|tool), [^\n]+:\s*\S/m,
      output,
      "transcript/#{key}",
      "read",
      "transcript_read"
    )
  end

  def from_call("journal_read", %{"day" => day}, output, _) do
    journal(day, output, "journal_read")
  end

  def from_call("letter_inbox", _, output, _) do
    delivered(~r/^#(\d+) from [^\n]+:\n\S/m, output, "letter", "read", "letter_inbox")
  end

  def from_call("letter_list", %{"number" => n}, output, _) when not is_nil(n) do
    if String.contains?(output, ":\n"), do: [use("letter/#{n}", "read", "letter_list")], else: []
  end

  def from_call(tool, _, output, _)
      when tool in ~w(letter_list habit_list commitment_list position_list prediction_list seed_list figure_list) do
    kind = tool |> String.split("_") |> hd()
    delivered(~r/^#(\d+) /m, output, kind, "returned", tool)
  end

  # Each hit is `[<session>/<turn>] role: ...`; a turn is the target.
  def from_call("transcript_search", _args, output, _slug) do
    ~r/^\[([^\]\s]+\/[^\]\s]+)\] /m
    |> Regex.scan(output, capture: :all_but_first)
    |> Enum.map(fn [key] -> Ref.target("transcript", key) end)
    |> Enum.uniq()
    |> Enum.flat_map(&both(&1, "transcript_search"))
  end

  # A traversal's answer (kumbukumbu#153, brain#178): every record it
  # listed (`[k] <citation>`) and every document it delivered (`===
  # <citation> ===`) is returned through it, once; never considered, and
  # never used. Under her own slug alone.
  def from_call("memory_traverse", _args, output, slug) when is_binary(slug) do
    ~r/^(?:\[\d+\] |=== )([^\s:]+):((?:bookmark|transcript)\/\S+?)(?: ===)?(?: |$)/m
    |> Regex.scan(output, capture: :all_but_first)
    |> Enum.filter(fn [owner, _target] -> owner == slug end)
    |> Enum.map(fn [_owner, target] -> target end)
    |> Enum.uniq()
    |> Enum.map(&use(&1, "returned", "memory_traverse"))
  end

  # What a document written through the flow cites is used by writing it.
  def from_call("document_write", args, _output, slug),
    do: cited(to_string(args["content"] || ""), slug, "document_write")

  # What a letter she sends cites is used by sending it: one of the
  # turn's own outputs (kumbukumbu#156), as her reply and her documents.
  def from_call("letter_send", args, _output, slug),
    do: cited(to_string(args["text"] || ""), slug, "letter_send")

  # The platform's own files and her repository's, read whole, as
  # library_read's are (kumbukumbu#52). Neither is a ranked node; this is
  # measurement, so a design doc read through source_read is seen read.
  def from_call("source_read", args, _output, _slug), do: read_use("source", args["path"])
  def from_call("repo_read", args, _output, _slug), do: read_use("repo", args["path"])

  def from_call(_name, _args, _output, _slug), do: []

  # A rendered day with no row boundary cannot establish row precision.
  defp search_targets(path, words, slug) do
    if String.starts_with?(path, ["journal/", "scenes/"]) do
      body = words |> String.split(": ", parts: 2) |> List.last()
      Enum.map(from_call("library_read", %{"path" => path}, body, slug), & &1.target)
    else
      List.wrap(document_target(path, slug))
    end
  end

  defp document_read(path, slug) do
    for target <- List.wrap(document_target(path, slug)), do: use(target, "read", "library_read")
  end

  defp journal(day, output, via) do
    delivered(~r/^- (?:\[[ x]\] )?\((\d+)\) \S/m, output, "journal/#{day}", "read", via)
  end

  defp delivered(pattern, output, prefix, stage, via) do
    for [ref] <- Regex.scan(pattern, output, capture: :all_but_first),
        uniq: true,
        do: use("#{prefix}/#{ref}", stage, via)
  end

  defp read_use(kind, path) do
    case path |> to_string() |> String.trim() |> String.trim_leading("/") do
      "" -> []
      path -> [use(Ref.target(kind, path), "read", "#{kind}_read")]
    end
  end

  @doc "What a reply cites of the resident's own records: each one used, through the reply."
  @spec from_reply(String.t(), String.t() | nil) :: [use()]
  def from_reply(text, slug) when is_binary(text), do: cited(text, slug, "reply")
  def from_reply(_text, _slug), do: []

  defp cited(_text, nil, _via), do: []

  defp cited(text, slug, via) do
    text
    |> Citations.extract()
    |> Enum.filter(&(&1.slug == slug))
    |> Enum.map(&use(target(&1.kind, Ref.anchored(&1)), "used", via))
    |> Enum.uniq()
  end

  # A document named the way library_read takes it: a path (with or
  # without a `#passage`), or a citation of the resident's own slug.
  defp document_target(name, slug) do
    name = to_string(name || "") |> String.trim()

    case cited_target(name, slug) do
      nil -> path_target(name |> String.split("#", parts: 2) |> hd())
      target -> target
    end
  end

  defp cited_target(name, slug) do
    case Citations.extract(to_string(name || "")) do
      [%{slug: ^slug, kind: kind} = c] -> target(kind, Ref.anchored(c))
      _other -> nil
    end
  end

  defp path_target(path) do
    case Seshat.Kinds.kind_of(path) do
      %{kind: kind} when kind in ["keepsake", "root", "goals"] ->
        Ref.target(kind, Path.rootname(path))

      %{kind: kind, folder: folder} ->
        Ref.target(kind, path |> String.replace_prefix(folder <> "/", "") |> strip_text())

      nil ->
        nil
    end
  end

  @doc "Normalize a resolved target to the grain shared by output and feedback."
  def target(kind, ref) when kind in ~w(transcript journal scenes) do
    case String.split(ref, "#", parts: 2) do
      [name, anchor] ->
        if String.contains?(name, "/"),
          do: Ref.target(kind, name),
          else: Ref.target(kind, [name, anchor])

      [name] ->
        Ref.target(kind, name)
    end
  end

  def target(kind, ref),
    do: Ref.target(kind, ref |> String.split("#", parts: 2) |> hd() |> strip_text())

  defp strip_text(ref) do
    if Seshat.Kinds.text?(ref), do: Path.rootname(ref), else: ref
  end

  defp both(target, via), do: [use(target, "considered", via), use(target, "returned", via)]

  # An index return, carrying the paths it came along when the index
  # recorded them (kumbukumbu#159): `[]` when it came by similarity, and
  # no `paths` at all from an index that recorded none, so the learner
  # reads it as reached with its path missing.
  defp common_return(e) do
    paths = for %{path: [_ | _] = path} <- e.origins, do: path
    [considered, returned] = index_return(e.target, %{e.target => paths})
    [Map.put(considered, :evidence, e), Map.put(returned, :evidence, e)]
  end

  defp index_return(target, nil), do: both(target, "index")

  defp index_return(target, paths) do
    [considered, returned] = both(target, "index")
    [considered, Map.put(returned, :paths, field(paths, target) || [])]
  end

  defp use(target, stage, via), do: %{target: target, stage: stage, via: via}

  defp field(map, key), do: Map.get(map, key) || Map.get(map, to_string(key))
end
