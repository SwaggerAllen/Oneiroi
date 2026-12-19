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
  - `used`: the brain acted on it (opened or read it, or cited it in a
    reply or a document it wrote).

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
  @section_kinds %{"madeleine" => "bookmark", "character" => "habit", "promised" => "commitment"}

  @doc "The uses a turn's sections record: what the index ranked and listed, and what each other section carried."
  @spec from_injections([map()], keyword()) :: [use()]
  def from_injections(injections, opts \\ []) when is_list(injections) do
    separate_present? = Keyword.get(opts, :present, false)

    citation_paths = Enum.find_value(injections, %{}, &field(&1, :citation_paths))

    injections
    |> Enum.flat_map(fn inj ->
      label = field(inj, :label)
      refs = inj |> field(:refs) |> List.wrap()

      case label do
        # The ranked index (kumbukumbu#46): the ranked are considered and
        # returned; the explored were drawn, not ranked, so returned
        # through `explored` alone; the seed is recorded as `seed`, what
        # the learned edges are read from and written from.
        "index" ->
          explored = inj |> field(:explored) |> List.wrap()
          seeds = inj |> field(:seeds) |> List.wrap()
          paths = field(inj, :paths)

          Enum.flat_map(
            refs -- explored,
            &index_return(Ref.target("bookmark", &1), paths, field(inj, :reports) || %{})
          ) ++
            Enum.map(explored, &use(Ref.target("bookmark", &1), "returned", "explored")) ++
            Enum.map(seeds, &use(Ref.target("bookmark", &1), "seed", "index"))

        # The exploration's draws (brain#68): returned through `explored`
        # alone, never considered, as before they had a slot of their own.
        "exploration" ->
          Enum.map(refs, &use(Ref.target("bookmark", &1), "returned", "explored"))

        "cited_memories" ->
          Enum.map(refs, &use(Ref.target("bookmark", &1), "returned", "citation"))

        "near-miss" ->
          inj
          |> field(:considered)
          |> List.wrap()
          |> Enum.map(&use(Ref.target("bookmark", &1), "considered", "index"))

        "promised" when separate_present? ->
          Enum.map(refs, &use(Ref.target("commitment", &1), "carried", "promised"))

        label when is_map_key(@section_kinds, label) ->
          kind = @section_kinds[label]
          Enum.flat_map(refs, &both(Ref.target(kind, &1), label))

        _other ->
          []
      end
    end)
    |> Enum.map(&put_citation_paths(&1, citation_paths))
  end

  defp put_citation_paths(%{stage: "returned", target: target} = use, paths)
       when is_map_key(paths, target), do: Map.put(use, :citation_paths, paths[target])

  defp put_citation_paths(use, _paths), do: use

  @doc "Whether the platform turn has context or tool returns to give feedback on."
  @spec memory?([map()], [use()]) :: boolean()
  def memory?(injections, uses \\ []) do
    present(injections) != [] or
      Enum.any?(from_injections(injections, present: true) ++ uses, &(&1.stage == "returned"))
  end

  @doc "What a turn was independently given, from the context actually sent."
  @spec present([map()]) :: [map()]
  def present(injections) do
    Enum.flat_map(injections, fn injection ->
      label = field(injection, :label)

      citations = field(injection, :cites) || []
      refs = field(injection, :refs) || []

      cond do
        label == "state" and refs != [] ->
          [%{section: label, citations: [], records: refs}]

        present_section?(label) and citations != [] ->
          [%{section: label, citations: citations, records: refs}]

        true ->
          []
      end
    end)
  end

  defp present_section?(label),
    do:
      label in ["pins", "promised", "journal", "timeline", "transcript"] or
        label in Oneiroi.AgathosDaimon.identity_files()

  @doc "Retrieval measurements for a feedback answer, including an explicitly empty answer."
  @spec feedback(map() | nil, String.t()) :: [use()]
  def feedback(nil, _ref), do: []
  def feedback(%{used: targets}, _ref), do: Enum.map(targets, &use(&1, "used", "feedback"))

  @doc """
  The uses a tool call records, from its name, its arguments and what it
  answered. A call that did not do it ("Not done: ...") records nothing.
  """
  @spec from_call(String.t(), map(), String.t(), String.t() | nil) :: [use()]
  def from_call(_name, _args, "Not done" <> _, _slug), do: []

  def from_call("bookmark_open", args, _output, _slug) do
    case Args.integer(args["number"]) do
      nil -> []
      n -> [use(Ref.target("bookmark", n), "used", "bookmark_open")]
    end
  end

  def from_call("library_read", args, _output, slug),
    do:
      args["path"]
      |> document_target(slug)
      |> List.wrap()
      |> Enum.map(&use(&1, "used", "library_read"))

  def from_call("writing_get", args, _output, _slug) do
    case to_string(args["slug"] || "") do
      "" -> []
      s -> [use(Ref.target("writing", Path.rootname(s, ".md")), "used", "writing_get")]
    end
  end

  def from_call("library_cited_by", args, _output, slug),
    do:
      args["target"]
      |> cited_target(slug)
      |> List.wrap()
      |> Enum.map(&use(&1, "used", "library_cited_by"))

  # Each line of the list is an index line, `#<number> ...`.
  def from_call("bookmark_list", _args, output, _slug) do
    ~r/^#(\d+) /m
    |> Regex.scan(output, capture: :all_but_first)
    |> Enum.map(fn [n] -> use(Ref.target("bookmark", n), "returned", "bookmark_list") end)
  end

  # Each hit names its document as `[<path>] passage ...`; a document
  # with several passages among the hits is one target, counted once.
  def from_call("library_search", _args, output, slug) do
    ~r/^\[([^\]]+)\] passage /m
    |> Regex.scan(output, capture: :all_but_first)
    |> Enum.map(fn [path] -> document_target(path, slug) end)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.flat_map(&both(&1, "library_search"))
  end

  # Each hit is `[<session>/<turn>] role: ...`; a session is the target.
  def from_call("transcript_search", _args, output, _slug) do
    ~r/^\[([^\/\]]+)\/[^\]]+\] /m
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

  # The platform's own files and her repository's, read whole: used, as
  # library_read's are (kumbukumbu#52). Neither is a ranked node; this is
  # measurement, so a design doc read through source_read is seen read.
  def from_call("source_read", args, _output, _slug), do: read_use("source", args["path"])
  def from_call("repo_read", args, _output, _slug), do: read_use("repo", args["path"])

  def from_call(_name, _args, _output, _slug), do: []

  defp read_use(kind, path) do
    case path |> to_string() |> String.trim() |> String.trim_leading("/") do
      "" -> []
      path -> [use(Ref.target(kind, path), "used", "#{kind}_read")]
    end
  end

  @doc "Keep a successful output's receipt on the platform turn that produced it."
  @spec output(map(), String.t(), String.t(), String.t() | nil, String.t()) :: term()
  def output(%{feedback: %{outputs: outputs}, slug: slug} = turn, kind, ref, body, words) do
    uses = if is_binary(body), do: cited(body, slug, "output"), else: []
    turn = put_in(turn.feedback.outputs, outputs ++ [%{kind: kind, ref: ref}])

    {:turn_update, words, %{turn | uses: turn.uses ++ uses}}
  end

  def output(_turn, _kind, _ref, _body, words), do: words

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

  defp target(kind, ref),
    do: Ref.target(kind, ref |> String.split("#", parts: 2) |> hd() |> strip_text())

  defp strip_text(ref) do
    if Seshat.Kinds.text?(ref), do: Path.rootname(ref), else: ref
  end

  defp both(target, via), do: [use(target, "considered", via), use(target, "returned", via)]

  # An index return, carrying the paths it came along when the index
  # recorded them (kumbukumbu#159): `[]` when it came by similarity, and
  # no `paths` at all from an index that recorded none, so the learner
  # reads it as reached with its path missing.
  defp index_return(target, nil, _), do: both(target, "index")

  defp index_return(target, paths, reports) do
    [considered, returned] = both(target, "index")
    returned = Map.put(returned, :paths, field(paths, target) || [])

    case reports[target] do
      nil -> [considered, returned]
      n -> [considered, Map.put(returned, :reports, [report(n, target, "returned")])]
    end
  end

  def report(n, target, how),
    do: %{"filing" => n, "origin" => "report", "paths" => [], "target" => target, "how" => how}

  defp use(target, stage, via), do: %{target: target, stage: stage, via: via}

  defp field(map, key), do: Map.get(map, key) || Map.get(map, to_string(key))
end
