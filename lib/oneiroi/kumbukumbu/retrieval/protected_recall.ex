defmodule Oneiroi.Kumbukumbu.Retrieval.ProtectedRecall do
  @moduledoc """
  Resident-only local envelope (kumbukumbu#223). No live adapter offers it.
  Each row holds one settled fixture turn. The ordered inputs suffice to
  rebuild the counts, use citations and learned weights without a cache.
  """
  use Ecto.Schema
  import Ecto.Query, only: [from: 2]
  alias Oneiroi.Actor
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Edges
  alias Oneiroi.Kumbukumbu.Edges.Learning
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall
  alias Oneiroi.Kumbukumbu.Retrieval.RecallReceipts
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @sandbox Application.compile_env(:oneiroi, :sandbox_callers, false)
  @primary_key false
  schema "kumbukumbu_protected_recall" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:turn_ref, :string, primary_key: true)
    field(:record, :map, redact: true)
  end

  def local(
        %Actor{kind: :resident, id: id},
        %{resident_id: id, envelope: :protected, mode: :local_fixture, surface: surface} = ctx,
        %{
          version: version,
          proposed_by: :witness,
          agreed_by: :resident,
          state: :in_force,
          full_preview_exception: :resident_private_recall
        },
        load,
        limits
      )
      when is_integer(version) and version > 6 and surface in [:chat, :work, :household] do
    if @sandbox and Config.fetch!(:brain, :resident_private_memory_enabled) do
      started = System.monotonic_time(:microsecond)
      sources = load.() |> Enum.filter(&permitted?(&1, id)) |> Enum.map(&authorized_vector/1)
      input = Map.put(capture(ctx, sources, limits), "agreement_version", version)
      elapsed = System.monotonic_time(:microsecond) - started
      Scope.resident(id, fn -> append(id, ctx.ref, input, elapsed) end)
    else
      :unavailable
    end
  end

  def local(_, _, _, _, _), do: :unavailable

  defp capture(ctx, sources, limits) do
    candidates = Enum.map(sources, & &1.candidate)
    ranked = if ctx.ranked, do: candidates, else: []
    result = CommonRecall.select(ctx.query, ranked, [], MapSet.new(), limits)
    targets = MapSet.new(candidates, & &1.citation)

    reads =
      for s <- sources,
          s.candidate.citation in ctx.opens,
          do: %{
            target: s.candidate.citation,
            words: Map.get(s, :body, s.candidate.excerpt),
            via: "open",
            revision: s.candidate.revision,
            labels: s.candidate.labels
          }

    %{
      surface: ctx.surface,
      identity: ctx.identity,
      query: ctx.query,
      sources: Enum.map(sources, &Map.update!(&1, :candidate, fn c -> Map.from_struct(c) end)),
      returned: Enum.map(result.ranked, &item/1),
      considered: result.considered,
      read: Enum.uniq_by(reads, & &1.target),
      tools: tools(ctx, reads, candidates, limits),
      feedback: feedback(ctx, targets),
      tokens: result.ranked_tokens,
      allocation: limits.ranked,
      parameters: parameters()
    }
    |> Jason.encode!()
    |> Jason.decode!()
  end

  defp tools(ctx, reads, candidates, limits) do
    searches =
      for query <- Map.get(ctx, :searches, []) do
        hits = CommonRecall.select(query, candidates, [], MapSet.new(), limits)
        %{via: "search", arguments: query, result: Enum.map(hits.ranked, &item/1)}
      end

    opens =
      for target <- ctx.opens,
          do: %{via: "open", arguments: target, result: Enum.find(reads, &(&1.target == target))}

    searches ++ opens
  end

  defp feedback(%{learning: false}, _), do: nil

  defp feedback(ctx, targets) do
    reading = Map.get(ctx, :reading, "list")
    list = if reading == "list", do: ctx.used, else: []
    text = Map.get(ctx, :output, [])
    %{reading: reading, list: admitted(list, targets), text: admitted(text, targets)}
  end

  defp admitted(items, targets),
    do: items |> Enum.filter(&MapSet.member?(targets, &1)) |> Enum.uniq()

  defp item(e),
    do: %{
      target: e.candidate.citation,
      words: CommonRecall.line(e.candidate),
      labels: e.candidate.labels,
      revision: e.candidate.revision,
      score: e.score,
      origins: e.origins
    }

  defp authorized_vector(
         %{owner: id, vector: %{owner: id, current: true, authorized: true}} = source
       ),
       do: source

  defp authorized_vector(source) do
    source |> Map.delete(:vector) |> Map.update!(:candidate, &%{&1 | semantic: nil})
  end

  defp permitted?(%{owner: id, sources: [_ | _] = sources}, id),
    do: Enum.all?(sources, &authority?(&1, id)) and Enum.any?(sources, &(&1.kind != :common))

  defp permitted?(_, _), do: false

  defp authority?(%{kind: :solo, owner: id, current: true}, id), do: true
  defp authority?(%{kind: :sealed, parties: parties, current: true}, id), do: id in parties
  defp authority?(%{kind: :common, current: true}, _), do: true
  defp authority?(_, _), do: false

  defp parameters do
    %{
      a: Config.fetch!(:kumbukumbu, :edge_turn_permille) / 1000,
      b: Config.fetch!(:kumbukumbu, :edge_paid_permille) / 1000,
      d: Config.fetch!(:kumbukumbu, :edge_couse_permille) / 1000,
      e: Config.fetch!(:kumbukumbu, :edge_charged_permille) / 1000,
      r: Config.fetch!(:kumbukumbu, :edge_tick_permille) / 1000,
      floor: Config.fetch!(:kumbukumbu, :edge_floor_permille) / 1000
    }
  end

  defp settle(input, previous) do
    feedback = input["feedback"] || %{"list" => [], "text" => []}
    used = Enum.uniq(feedback["list"] ++ feedback["text"])

    citations =
      for target <- used, input["identity"] != nil do
        via = for route <- ["list", "text"], target in feedback[route], do: route
        %{"from" => input["identity"], "to" => target, "via" => via}
      end

    paths =
      Map.new(input["returned"], fn row ->
        {bare(row["target"]), for(%{"path" => path} <- row["origins"], is_list(path), do: path)}
      end)

    steps =
      Learning.steps(%{
        returned: Map.new(paths, fn {target, _} -> {target, "reached"} end),
        paths: paths,
        indexed: input["feedback"] != nil,
        reading: feedback["reading"],
        used: Enum.map(used, &bare/1),
        text: Enum.map(feedback["text"], &bare/1),
        identity: input["identity"]
      })

    {weights, changes} = fold(steps, previous["weights"] || %{}, input["parameters"])
    counts = count(input, used, previous["counts"] || %{})

    Map.merge(input, %{
      "used" => used,
      "citations" => citations,
      "steps" => steps,
      "weights" => weights,
      "changes" => changes,
      "counts" => counts,
      "position" => (previous["position"] || 0) + 1
    })
  end

  defp bare(citation), do: citation |> String.split(":", parts: 2) |> List.last()

  defp count(input, used, previous) do
    hits = for %{"via" => "search", "result" => hits} <- input["tools"], hit <- hits, do: hit

    facts = [
      {"considered", input["considered"]},
      {"returned", Enum.map(input["returned"] ++ hits, & &1["target"])},
      {"read", Enum.map(input["read"], & &1["target"])},
      {"used", used}
    ]

    for {stage, targets} <- facts, target <- Enum.uniq(targets), reduce: previous do
      counts ->
        Map.update(counts, target, %{stage => 1}, &Map.update(&1, stage, 1, fn n -> n + 1 end))
    end
  end

  defp fold(steps, weights, p) do
    numbers = %{a: p["a"], b: p["b"], d: p["d"], e: p["e"], r: p["r"]}

    Enum.reduce(Enum.sort(steps), {weights, []}, fn {edge, order}, {weights, changes} ->
      {w, trail} = Learning.run(weights[edge], order, numbers)

      {w, trail} =
        if w != nil and Edges.below_floor?(w, p["floor"]),
          do: {nil, trail ++ [{"floor", w, nil}]},
          else: {w, trail}

      deltas =
        for {step, before, after_} <- trail,
            do: %{"edge" => edge, "step" => step, "before" => before, "after" => after_}

      updated = if w == nil, do: Map.delete(weights, edge), else: Map.put(weights, edge, w)
      {updated, changes ++ deltas}
    end)
  end

  defp append(id, ref, input, elapsed) do
    lock(id)

    case get(id, ref) do
      nil ->
        record = insert(id, ref, settle(input, latest(id) || %{}))
        RecallReceipts.delivery(id, ref, input["agreement_version"], elapsed, input)
        record

      record ->
        if inputs(record) == input, do: record, else: :unavailable
    end
  end

  defp lock(id), do: Repo.query!("SELECT pg_advisory_xact_lock(hashtext($1))", [id], log: false)

  defp insert(id, ref, record) do
    Repo.insert!(%__MODULE__{resident_id: id, turn_ref: ref, record: record}, log: false)
    record
  end

  def inspect_turn(%Actor{kind: :resident, id: id}, ref),
    do: Scope.resident(id, fn -> get(id, ref) end)

  def inspect_turn(_, _), do: nil

  defp get(id, ref),
    do:
      Repo.one(
        from(r in __MODULE__,
          where: r.resident_id == ^id and r.turn_ref == ^ref,
          select: r.record
        ),
        log: false
      )

  defp rows(id),
    do:
      Repo.all(from(r in __MODULE__, where: r.resident_id == ^id), log: false)
      |> Enum.sort_by(& &1.record["position"])

  defp latest(id) do
    Repo.one(
      from(r in __MODULE__,
        where: r.resident_id == ^id,
        order_by: [desc: fragment("?->'position'", r.record)],
        limit: 1,
        select: r.record
      ),
      log: false
    )
  end

  defp inputs(record),
    do: Map.drop(record, ~w(position counts used citations steps weights changes))

  @doc "Settled source evidence only, for the resident's local custody fixture."
  def archive(%Actor{kind: :resident, id: id}) do
    Scope.resident(id, fn ->
      for row <- rows(id), do: %{"ref" => row.turn_ref, "input" => inputs(row.record)}
    end)
  end

  def archive(_), do: :unavailable

  @doc "Rebuild projection from ordered inputs in a fresh resident store."
  def restore(%Actor{kind: :resident, id: id}, turns) when is_list(turns) do
    Scope.resident(id, fn ->
      lock(id)

      if @sandbox and rows(id) == [] do
        replay(id, turns, %{})
      else
        :unavailable
      end
    end)
  end

  def restore(_, _), do: :unavailable

  defp replay(_, [], _), do: :ok

  defp replay(id, [%{"ref" => ref, "input" => input} | turns], previous) do
    next = insert(id, ref, settle(input, previous))
    replay(id, turns, next)
  end
end
