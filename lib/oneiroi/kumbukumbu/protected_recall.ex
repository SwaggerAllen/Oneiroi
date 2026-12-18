defmodule Oneiroi.Kumbukumbu.ProtectedRecall do
  @moduledoc """
  Resident-only local envelope (kumbukumbu#184). No live adapter offers it.
  There is deliberately no account id, public turn join or event dispatch.
  """
  use Ecto.Schema
  import Ecto.Query, only: [from: 2]
  alias Oneiroi.Actor
  alias Oneiroi.Kumbukumbu.CommonRecall
  alias Oneiroi.Kumbukumbu.Learning
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @primary_key false
  schema "kumbukumbu_protected_recall" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:turn_ref, :string, primary_key: true)
    field(:record, :map)
  end

  def local(
        %Actor{kind: :resident, id: id},
        %{resident_id: id, envelope: :protected, mode: :local_fixture} = ctx,
        sources,
        limits
      ) do
    allowed = Enum.filter(sources, &permitted?(&1, id))
    ranked = if ctx.ranked, do: Enum.map(allowed, & &1.candidate), else: []
    result = CommonRecall.select(ctx.query, ranked, [], MapSet.new(), limits)
    delivered = Enum.map(result.ranked, &item/1)

    reads =
      for s <- allowed,
          s.candidate.citation in ctx.opens,
          do: %{target: s.candidate.citation, words: s.candidate.excerpt, via: "open"}

    targets = MapSet.new(allowed, & &1.candidate.citation)

    used =
      if ctx.learning,
        do: Enum.uniq(Enum.filter(ctx.used, &MapSet.member?(targets, &1))),
        else: []

    steps =
      Learning.steps(%{
        returned: %{},
        paths: %{},
        indexed: false,
        reading: "list",
        used: used,
        text: [],
        identity: ctx.identity
      })

    record = %{
      query: ctx.query,
      returned: delivered,
      read: reads,
      used: used,
      steps: steps,
      tokens: result.ranked_tokens,
      allocation: limits.ranked
    }

    store(id, ctx.ref, record)
  end

  def local(_, _, _, _), do: :unavailable

  defp item(e),
    do: %{
      target: e.candidate.citation,
      words: CommonRecall.line(e.candidate),
      labels: e.candidate.labels,
      revision: e.candidate.revision,
      origins: e.origins
    }

  defp permitted?(%{owner: id, sources: [_ | _] = sources}, id),
    do: Enum.all?(sources, &authority?(&1, id))

  defp permitted?(_, _), do: false

  defp authority?(%{kind: :solo, owner: id, current: true}, id), do: true
  defp authority?(%{kind: :sealed, parties: parties, current: true}, id), do: id in parties
  defp authority?(_, _), do: false

  defp store(id, ref, record) do
    Scope.resident(id, fn ->
      Repo.insert!(%__MODULE__{resident_id: id, turn_ref: ref, record: record},
        on_conflict: :nothing
      )

      get(id, ref)
    end)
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
        )
      )
end
