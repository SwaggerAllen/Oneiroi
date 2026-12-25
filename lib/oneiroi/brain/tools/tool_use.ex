defmodule Oneiroi.Brain.Tools.ToolUse do
  @moduledoc "Daily and monthly counters (brain#211–214). Only the dispatcher sees the call."
  use Ecto.Schema
  import Ecto.Query
  require Logger

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Tools.SurfaceKind
  alias Oneiroi.Config
  alias Oneiroi.Gaia
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @primary_key false
  schema "brain_tool_use" do
    field(:resident_id, :binary_id)
    field(:period, :date)
    field(:monthly, :boolean)
    field(:family, :string)
    field(:action, :string)
    field(:kind, :string)
    field(:outcome, :string)
    field(:turn_kind, :string)
    field(:model, :string)
    field(:calls, :integer)
  end

  @dimensions ~w(family action kind outcome turn_kind model)a
  @group [:period, :monthly | @dimensions]

  # Only the closed row crosses the process boundary. Pool waits, row
  # contention and even a failed transaction cannot hold the answer.
  def count(turn, mode, identity, outcome) do
    unless mode == :trial or Map.get(turn, :mode) == :trial or identity == :exempt do
      {family, action, kind} = identity

      row = %{
        resident_id: turn.resident_id,
        period: today(),
        monthly: false,
        family: family,
        action: action,
        kind: Atom.to_string(kind),
        outcome: Atom.to_string(outcome),
        turn_kind: Atom.to_string(SurfaceKind.kind_of(turn)),
        model: model(turn),
        calls: 1
      }

      write(row)
    end

    :ok
  catch
    kind, cause ->
      log_failure(Error.caught(:brain_tool_raised, :brain_tool_use_count, {kind, cause}))
  end

  # The suite waits for the unlinked writer before releasing its sandbox
  # connection. In production the caller never waits for the database.
  @sandboxed Application.compile_env(:oneiroi, :sandbox_callers, false)
  defp write(row) do
    {:ok, pid} = Task.start(fn -> increment(row) end)

    if @sandboxed do
      ref = Process.monitor(pid)

      receive do
        {:DOWN, ^ref, :process, ^pid, _reason} -> :ok
      end
    end
  end

  defp model(%{model: model}) when is_binary(model), do: model
  defp model(_turn), do: "unrecorded"
  defp today, do: DateTime.to_date(Clock.now())

  defp increment(row) do
    Scope.resident(row.resident_id, fn ->
      if resident?(row.resident_id) do
        Repo.insert_all(__MODULE__, [row],
          conflict_target: [:resident_id | @group],
          on_conflict: [inc: [calls: 1]]
        )
      end
    end)
  catch
    kind, cause ->
      log_failure(Error.caught(:brain_tool_raised, :brain_tool_use_increment, {kind, cause}))
  end

  defp log_failure(error) do
    Logger.error("brain: tool-use counter failed", Oneiroi.Error.metadata(error))
  end

  def resident?(id),
    do: match?({:ok, %{fork_of: nil, state: state}} when state != "fork", AgathosDaimon.fetch(id))

  # DELETE RETURNING claims each day exactly once, even across retries.
  def fold do
    cutoff = Date.add(today(), 1 - Config.fetch!(:brain, :tool_use_daily_retention_days))

    Scope.platform(fn ->
      Repo.query!(
        """
        WITH expired AS (
          DELETE FROM brain_tool_use WHERE NOT monthly AND period < $1
          RETURNING *
        )
        INSERT INTO brain_tool_use
          (resident_id, period, monthly, family, action, kind, outcome, turn_kind, model, calls)
        SELECT resident_id, date_trunc('month', period)::date, true,
               family, action, kind, outcome, turn_kind, model, sum(calls)
          FROM expired GROUP BY 1,2,4,5,6,7,8,9
        ON CONFLICT (resident_id, period, monthly, family, action, kind, outcome, turn_kind, model)
        DO UPDATE SET calls = brain_tool_use.calls + excluded.calls
        """,
        [cutoff]
      )

      :ok
    end)
  end

  def own(id, filters) do
    Scope.resident(id, fn -> rows([id], filters) end)
  end

  def witness(id) do
    if AgathosDaimon.switch_on?(id, "witness_reads_tool_use"), do: own(id, %{})
  end

  def household(account) do
    case Gaia.household_id(account) do
      nil ->
        []

      house ->
        ids = for %{kind: "resident", id: id} <- Gaia.household_members(house), do: id
        sums(ids, "witness_reads_tool_use")
    end
  end

  def platform do
    ids =
      Scope.platform(fn ->
        Repo.all(from(c in __MODULE__, distinct: true, select: c.resident_id))
      end)

    sums(ids, "platform_reads_tool_use")
  end

  defp sums(ids, switch) do
    included = Enum.filter(ids, &AgathosDaimon.switch_on?(&1, switch))
    Scope.platform(fn -> rows(included, %{}) end)
  end

  defp rows(ids, filters) do
    query =
      from(c in __MODULE__,
        where: c.resident_id in ^ids,
        group_by: ^@group,
        order_by: ^@group,
        select: merge(map(c, ^@group), %{calls: fragment("sum(?)::bigint", c.calls)})
      )

    query =
      Enum.reduce(@dimensions, query, fn field, query ->
        key = if field == :action, do: "tool_action", else: Atom.to_string(field)

        case filters[key] do
          nil -> query
          value -> where(query, [c], field(c, ^field) == ^value)
        end
      end)

    query = if filters["since"], do: where(query, [c], c.period >= ^filters["since"]), else: query
    query = if filters["until"], do: where(query, [c], c.period <= ^filters["until"]), else: query

    Enum.map(Repo.all(query), fn row ->
      date = Date.to_iso8601(row.period)

      %{
        Map.delete(row, :monthly)
        | period: if(row.monthly, do: String.slice(date, 0, 7), else: date)
      }
    end)
  end
end
