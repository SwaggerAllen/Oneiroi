defmodule Oneiroi.Brain.Toolkit.Uses do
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

  alias Oneiroi.Brain.Toolkit.Delivery
  alias Oneiroi.Ref
  alias Oneiroi.Seshat

  @type use :: %{target: String.t(), stage: String.t(), via: String.t()}

  # A section's refs, by its label, as the kind they number; the index's
  # are counted with its near-misses below. `movement`'s refs are turn
  # refs, which have no citation form of their own yet.
  @section_kinds %{"madeleine" => "bookmark", "character" => "habit"}

  @doc "The uses a turn's sections record: what the index ranked and listed, and what each other section carried."
  @spec from_injections([map()], keyword()) :: [use()]
  # A carried section is carried whatever the caller, so present: true
  # and the default read the same.
  def from_injections(injections, _opts \\ []) when is_list(injections) do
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
        "index" when is_map_key(inj, :common) ->
          Enum.map(Map.get(inj, :noun_holds, []), &held/1) ++
            Enum.flat_map(inj.common, &common_return(&1, reports(inj))) ++
            Enum.map(inj.seeds, &use("bookmark/#{&1}", "seed", "index"))

        "index" ->
          explored = inj |> field(:explored) |> List.wrap()
          seeds = inj |> field(:seeds) |> List.wrap()
          paths = field(inj, :paths)

          Enum.flat_map(
            refs -- explored,
            &index_return(Ref.target("bookmark", &1), paths, reports(inj))
          ) ++
            Enum.map(explored, &use(Ref.target("bookmark", &1), "returned", "explored")) ++
            Enum.map(seeds, &use(Ref.target("bookmark", &1), "seed", "index"))

        # The exploration's draws (brain#68): returned through `explored`
        # alone, never considered, as before they had a slot of their own.
        "exploration" when is_list(inj.draws) ->
          Enum.map(inj.draws, &Map.put(use(&1.target, "returned", "explored"), :evidence, &1))

        "exploration" ->
          Enum.map(refs, &use(Ref.target("bookmark", &1), "returned", "explored"))

        "near-miss" when is_map_key(inj, :scored) ->
          Enum.map(inj.scored, &Map.put(use(&1.target, "considered", "index"), :evidence, &1))

        "cited_memories" ->
          Enum.map(refs, &use(Ref.target("bookmark", &1), "returned", "citation"))

        "near-miss" ->
          inj
          |> field(:considered)
          |> List.wrap()
          |> Enum.map(&use(Ref.target("bookmark", &1), "considered", "index"))

        _ ->
          section_uses(label, inj, refs)
      end
    end)
    |> Enum.map(&put_citation_paths(&1, citation_paths))
  end

  defp carried(target, label, inj) do
    fact = use(target, "carried", label)

    case get_in(inj, [:revisions, target]) do
      nil -> fact
      revision -> Map.put(fact, :evidence, %{revision: revision})
    end
  end

  defp section_uses(label, inj, refs) do
    case label do
      "promised" ->
        Enum.map(refs, &use("commitment/#{&1}", "carried", label))

      carried when carried in ["state", "journal", "dates", "figures"] ->
        Enum.map(field(inj, :source_refs) || [], &carried(&1, label, inj))

      "character" when is_map_key(inj, :source_refs) ->
        Enum.flat_map(Enum.uniq(inj.source_refs), &both(&1, label))

      label when is_map_key(@section_kinds, label) ->
        kind = @section_kinds[label]
        Enum.flat_map(refs, &both(Ref.target(kind, &1), label))

      _other ->
        []
    end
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

  def feedback(%{used: targets} = answer, ref) do
    evidence = Map.get(answer, :evidence, %{})

    uses =
      for target <- targets do
        case evidence[target] do
          nil -> use(target, "used", "feedback")
          given -> Map.put(use(target, "used", "feedback"), :evidence, given)
        end
      end

    [%{target: "turn/#{ref}", stage: "feedback", via: "feedback"} | uses]
  end

  @doc """
  The uses a tool call records, from its name, its arguments and what it
  answered. A call that did not do it ("Not done: ...") records nothing.
  """
  @spec from_call(String.t(), map(), String.t() | Delivery.t(), String.t() | nil) :: [use()]
  def from_call(_name, _args, "", _slug), do: []
  def from_call(_name, _args, "Not done" <> _, _slug), do: []

  # Plain text has no proof of which units were delivered. Only renderers
  # may supply the intervals. An output citation still comes from the
  # successful write's submitted words.
  # The splat tool's returns are returned items of the turn's retrieval
  # record, each with every path it came by, and teach by default
  # context's one rule (kumbukumbu/edges#3).
  def from_call("memory_splat", _args, %Delivery{} = delivery, _slug) do
    for fact <- Delivery.facts(delivery, "splat") do
      case fact do
        %{evidence: %{paths: paths} = evidence} ->
          fact |> Map.put(:paths, paths) |> Map.put(:evidence, Map.delete(evidence, :paths))

        _other ->
          fact
      end
    end
  end

  def from_call(name, _args, %Delivery{} = delivery, _slug), do: Delivery.facts(delivery, name)

  # What a document written through the flow cites is used by writing it.
  def from_call("document_write", args, _output, slug),
    do: cited(to_string(args["content"] || ""), slug, "document_write")

  # What a letter she sends cites is used by sending it: one of the
  # turn's own outputs (kumbukumbu#156), as her reply and her documents.
  def from_call("letter_send", args, _output, slug),
    do: cited(to_string(args["text"] || ""), slug, "letter_send")

  def from_call(_name, _args, _output, _slug), do: []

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
    |> Seshat.citation_extract()
    |> Enum.filter(&((&1.slug == slug or &1.form == :house) and is_nil(&1[:malformed])))
    |> Enum.map(fn
      %{form: :house} = c ->
        use(c.target, "used", via)

      c ->
        ref = if c.kind == "transcript", do: c.identity, else: Ref.anchored(c)
        u = use(target(c.kind, ref), "used", via)

        if c[:anchor] || c[:pin] || c[:spelling] in [:turn_anchor, :sequence],
          do: Map.put(u, :evidence, Map.take(c, [:pin, :anchor, :target])),
          else: u
    end)
    |> Enum.uniq()
  end

  @doc "Normalize a resolved target to the grain shared by output and feedback."
  def target("root", "STATE.md#" <> key), do: "state/" <> key
  def target("root", "STATE#" <> key), do: "state/" <> key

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
    do:
      Ref.target(
        kind,
        ref |> String.split("#", parts: 2) |> hd() |> String.replace_suffix(".md", "")
      )

  defp both(target, via), do: [use(target, "considered", via), use(target, "returned", via)]

  # An index return, carrying the paths it came along when the index
  # recorded them (kumbukumbu#159): `[]` when it came by similarity, and
  # no `paths` at all from an index that recorded none, so the learner
  # reads it as reached with its path missing.
  defp held(report), do: Map.put(use(report["target"], "held", "index"), :reports, [report])

  defp reports(inj), do: field(inj, :reports) || %{}

  defp common_return(e, reports) do
    paths = for %{path: [_ | _] = path} <- e.origins, do: path
    [considered, returned] = index_return(e.target, %{e.target => paths}, reports)
    [Map.put(considered, :evidence, e), Map.put(returned, :evidence, e)]
  end

  defp index_return(target, nil, _), do: both(target, "index")

  defp index_return(target, paths, reports) do
    [considered, returned] = both(target, "index")
    returned = Map.put(returned, :paths, field(paths, target) || [])

    case reports[target] do
      notes when is_list(notes) ->
        [considered, Map.put(returned, :reports, notes)]

      nil ->
        [considered, returned]

      n ->
        [considered, Map.put(%{returned | paths: []}, :reports, [report(n, target, "returned")])]
    end
  end

  def report(n, target, how),
    do: %{"filing" => n, "origin" => "report", "paths" => [], "target" => target, "how" => how}

  defp use(target, stage, via), do: %{target: target, stage: stage, via: via}

  defp field(map, key), do: Map.get(map, key) || Map.get(map, to_string(key))
end
