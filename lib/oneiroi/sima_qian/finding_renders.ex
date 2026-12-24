defmodule Oneiroi.SimaQian.FindingRenders do
  @moduledoc """
  Which rendered files a finding's change moves (sima-qian#99). For each
  finding her rendered files show, the backup keeps which of the two
  readers it was open to at that rendering; each night it runs the test
  again, and a finding whose answer changed (or that no rendering has
  seen yet: the first backup after this renders every file that shows
  one) has its day's reading copy written again and its turn's and
  session's files asked for again. Kept only once the night's commits
  have landed; a commit already made is never recalled.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian.RecordFilesWorker

  @table "sima_qian_finding_render"

  @doc "The findings whose answer changed since her files last showed them, with the state each has now."
  @spec moved(String.t()) :: [map()]
  def moved(resident_id) do
    kept =
      Scope.resident(resident_id, fn ->
        Repo.all(
          from(r in @table,
            where: r.resident_id == type(^resident_id, :binary_id),
            select: {r.decision, r.resident_open, r.witness_open}
          )
        )
      end)
      |> Map.new(fn {decision, resident, witness} -> {decision, {resident, witness}} end)

    resident_id
    |> Kumbukumbu.finding_states()
    |> Enum.reject(&(kept[&1.decision] == {&1.resident, &1.witness}))
  end

  @doc "The UTC days whose reading copy a moved finding shows."
  @spec days([map()]) :: MapSet.t(String.t())
  def days(moved),
    do:
      for(
        %{at: %DateTime{} = at} <- moved,
        into: MapSet.new(),
        do: at |> DateTime.to_date() |> Date.to_iso8601()
      )

  @doc "Once the night's commits landed: the moved findings kept as rendered, and their turns' files asked for again."
  @spec rendered(String.t(), [map()]) :: :ok
  def rendered(_resident_id, []), do: :ok

  def rendered(resident_id, moved) do
    now = Clock.now()
    {:ok, id} = Ecto.UUID.dump(resident_id)

    rows =
      for f <- moved,
          do: %{
            resident_id: id,
            decision: f.decision,
            resident_open: f.resident,
            witness_open: f.witness,
            at: now
          }

    Scope.resident(resident_id, fn ->
      Repo.insert_all(@table, rows,
        on_conflict: {:replace, [:resident_open, :witness_open, :at]},
        conflict_target: [:resident_id, :decision]
      )
    end)

    moved
    |> Enum.filter(&(is_binary(&1.session_key) and is_binary(&1.turn_ref)))
    |> Enum.uniq_by(&{&1.session_key, &1.turn_ref})
    |> Enum.each(fn %{session_key: key, turn_ref: ref} ->
      Jobs.enqueue(RecordFilesWorker, %{
        "resident_id" => resident_id,
        "record" => "turn",
        "key" => key,
        "turn" => ref
      })
    end)

    :ok
  end
end
