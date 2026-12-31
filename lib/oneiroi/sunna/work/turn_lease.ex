defmodule Oneiroi.Sunna.Work.TurnLease do
  @moduledoc """
  A running work turn's lease on its step (sunna/work#13), one row a step in
  `sunna_work_turn_leases`: taken at the turn's start when no unexpired
  lease holds the step, renewed by the session that runs the turn,
  released when the turn ends, never revived once it has run out. Each
  take, renewal, release and expiry is one statement, timed by the
  database's own clock (`clock_timestamp()`), never a node's.

  It records who is running now and nothing else: no wake, no outcome,
  no history. A row can be emptied without losing anything the line
  reads back; the work stream keeps the runs and their turns.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Config
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Error

  defmodule Row do
    @moduledoc "One step's lease (sunna/work#13): its run, turn and turn's ref, when it runs out, and whether the check asked it to stop."
    use Ecto.Schema
    @primary_key false
    schema "sunna_work_turn_leases" do
      field(:resident_id, :binary_id)
      field(:household, :binary_id, primary_key: true)
      field(:act, :string, primary_key: true)
      field(:run_id, :string)
      field(:turn, :string)
      field(:turn_ref, :string)
      field(:stop_asked, :boolean, default: false)
      field(:taken_at, :utc_datetime_usec)
      field(:expires_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  @doc "The lease's length in seconds (`SUNNA_WORK_TURN_LEASE_SECONDS`)."
  @spec seconds() :: pos_integer()
  def seconds, do: Config.fetch!(:sunna, :work_turn_lease_seconds)

  @doc """
  Takes the step's lease for a turn: `:ok` when no unexpired lease held
  the step (an expired one is taken over in the same statement);
  `{:error, leased}` naming the turn that holds it; `{:error, fault}`
  when the database could not say.
  """
  @spec take(String.t(), map()) :: :ok | {:error, Error.t()}
  def take(resident_id, %{household: h, act: act, run_id: run_id, turn: turn, turn_ref: ref}) do
    statement(fn ->
      %{num_rows: n} =
        Repo.query!(
          """
          INSERT INTO sunna_work_turn_leases AS l
            (resident_id, household, act, run_id, turn, turn_ref, stop_asked, taken_at, expires_at)
          VALUES ($1, $2, $3, $4, $5, $6, false, clock_timestamp(),
                  clock_timestamp() + make_interval(secs => $7))
          ON CONFLICT (household, act) DO UPDATE
             SET resident_id = EXCLUDED.resident_id, run_id = EXCLUDED.run_id,
                 turn = EXCLUDED.turn, turn_ref = EXCLUDED.turn_ref, stop_asked = false,
                 taken_at = EXCLUDED.taken_at, expires_at = EXCLUDED.expires_at
           WHERE l.expires_at <= clock_timestamp()
          """,
          [uuid(resident_id), uuid(h), act, run_id, to_string(turn), ref, seconds()]
        )

      if n == 1,
        do: :ok,
        else: {:error, Error.new(:sunna_work_turn_leased, :sunna_work_turn_lease_held, act: act)}
    end)
  end

  @doc """
  Renews her turn's lease by its ref, in one statement: `{:ok, :live}`
  renewed; `{:ok, :stop_asked}` when the check asked the turn to stop
  (the mark is never cleared, and a marked lease is not extended);
  `{:error, lost}` when the lease has run out or names another turn,
  the row unchanged; `{:error, fault}` when the database could not say.
  """
  @spec renew(String.t(), String.t()) :: {:ok, :live | :stop_asked} | {:error, Error.t()}
  def renew(resident_id, ref) when is_binary(ref) do
    statement(fn ->
      case Repo.query!(
             """
             UPDATE sunna_work_turn_leases
                SET expires_at = CASE WHEN stop_asked THEN expires_at
                                      ELSE clock_timestamp() + make_interval(secs => $2) END
              WHERE resident_id = $3 AND turn_ref = $1 AND expires_at > clock_timestamp()
             RETURNING stop_asked
             """,
             [ref, seconds(), uuid(resident_id)]
           ) do
        %{rows: [[true]]} ->
          {:ok, :stop_asked}

        %{rows: [[false]]} ->
          {:ok, :live}

        %{rows: []} ->
          {:error, Error.new(:sunna_work_turn_lease_lost, :sunna_work_turn_lease_lost)}
      end
    end)
  end

  @doc "Releases her turn's lease by its ref: only that turn's, so a late release frees nothing of another's."
  @spec release(String.t(), String.t()) :: :ok | {:error, Error.t()}
  def release(resident_id, ref) when is_binary(ref) do
    statement(fn ->
      _ =
        Repo.query!(
          "DELETE FROM sunna_work_turn_leases WHERE resident_id = $1 AND turn_ref = $2",
          [uuid(resident_id), ref]
        )

      :ok
    end)
  end

  @doc "Her runs with an unexpired lease, by run id: the check leaves each alone (sunna/work#13)."
  @spec leased_runs(String.t()) :: MapSet.t(String.t())
  def leased_runs(resident_id) do
    Scope.platform(fn ->
      Repo.all(
        from(l in Row,
          where: l.resident_id == ^resident_id and l.expires_at > fragment("clock_timestamp()"),
          select: l.run_id
        )
      )
    end)
    |> MapSet.new()
  end

  @doc """
  Her runs whose turn holds an unexpired lease the check has not yet
  marked (sunna/work#13): an overlong one among them is what the tick
  asks a check for, so the mark gets written.
  """
  @spec unmarked_runs(String.t()) :: MapSet.t(String.t())
  def unmarked_runs(resident_id) do
    Scope.platform(fn ->
      Repo.all(
        from(l in Row,
          where:
            l.resident_id == ^resident_id and l.expires_at > fragment("clock_timestamp()") and
              not l.stop_asked,
          select: l.run_id
        )
      )
    end)
    |> MapSet.new()
  end

  @doc """
  Asks a run's running turn to stop (sunna/work#13): its unexpired lease
  marked, read back by the next renewal that gets through. The number of
  leases marked.
  """
  @spec ask_stop(String.t(), String.t()) :: non_neg_integer()
  def ask_stop(resident_id, run_id) do
    Scope.platform(fn ->
      {n, _} =
        Repo.update_all(
          from(l in Row,
            where:
              l.resident_id == ^resident_id and l.run_id == ^run_id and
                l.expires_at > fragment("clock_timestamp()")
          ),
          set: [stop_asked: true]
        )

      n
    end)
  end

  @doc "Her leases that have run out, deleted: nothing reads one, and the next start takes an expired one over anyway."
  @spec sweep(String.t()) :: non_neg_integer()
  def sweep(resident_id) do
    Scope.platform(fn ->
      {n, _} =
        Repo.delete_all(
          from(l in Row,
            where: l.resident_id == ^resident_id and l.expires_at <= fragment("clock_timestamp()")
          )
        )

      n
    end)
  end

  # One statement under the platform scope (a step's lease is the
  # household's, whichever resident held it last); a fault is named,
  # never raised into the turn.
  defp statement(fun) do
    Scope.platform(fun)
  rescue
    e in [DBConnection.ConnectionError, Postgrex.Error, RuntimeError] ->
      {:error, Error.caught(:sunna_work_turn_lease_fault, :sunna_work_turn_lease_fault, e)}
  end

  defp uuid(id), do: Ecto.UUID.dump!(id)
end
