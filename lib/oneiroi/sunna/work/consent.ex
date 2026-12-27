defmodule Oneiroi.Sunna.Work.Consent do
  @moduledoc """
  Who reads her work sessions (sunna/work#3, "Who reads it"; sunna/work#5's
  "Who"): her own witness, once she has agreed, and only the sessions
  opened at or after her yes. The yes is hers alone, on her work line's
  stream (`WorkReadsAgreed`): by her own act (`work_consent`), or her yes
  already given, recorded for her by the platform with the citation of
  where she gave it. Nothing takes it back, and nothing else sets it.

  A house task's work session opens private (kumbukumbu#28) unless her
  yes came at or before its open; one opened before stays locked until she
  shares it. This module answers, for a witness, which of a task's
  sessions he reads and writes to and, when not, which check said no.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.Store.WorkSession

  @type consent :: %{given_at: DateTime.t(), citation: String.t() | nil, by: String.t()}

  @doc "Her yes to her witness reading her work sessions: when, its citation and by whose hand (`resident` or `platform`); nil until she gives it."
  @spec of(String.t()) :: consent() | nil
  def of(resident_id) do
    case Scope.resident(resident_id, fn -> Store.work_line() end) do
      %{reads_agreed_at: %DateTime{} = at} = row ->
        %{given_at: at, citation: row.reads_citation, by: row.reads_agreed_by}

      _none ->
        nil
    end
  end

  @doc """
  Records her yes (sunna/work#3): `actor` is she, by her own act, or the
  platform recording a yes she already gave, which must carry `citation`.
  Refused by name for anyone else, and for the platform with no citation.
  Once: a second yes records nothing.
  """
  @spec agree(String.t(), String.t() | nil, Actor.t()) :: :ok | {:error, Error.t()}
  def agree(resident_id, citation, %Actor{} = actor) do
    command = %Commands.AgreeWorkReads{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      citation: citation
    }

    with {:ok, _} <- Commands.work_dispatch(command), do: :ok
  end

  @doc """
  Shares one of her work sessions with her witness (kumbukumbu#28,
  sunna/work#3): hers, from her own turn, by its key; refused by name for
  a key that is no work session of hers, or anyone but her.
  """
  @spec share(String.t(), String.t(), String.t() | nil, Actor.t()) :: :ok | {:error, term()}
  def share(resident_id, key, note, %Actor{kind: :resident, id: resident_id} = actor) do
    case Scope.resident(resident_id, fn -> Store.work_session_by_key(key) end) do
      nil ->
        {:error,
         Error.new(:sunna_work_share_no_such_session, :sunna_work_share_no_such_session, key: key)}

      _hers ->
        note =
          if is_binary(note) and String.trim(note) != "",
            do: note,
            else: "shared with her witness"

        Kumbukumbu.share_session(resident_id, key, note, actor)
    end
  end

  def share(_resident_id, _key, _note, _actor),
    do: {:error, Error.new(:sunna_work_reads_not_hers, :sunna_work_share_not_hers)}

  @doc "Whether her witness reads a work session of hers opened at `opened_at`: her yes given at or before it."
  @spec reads?(String.t(), DateTime.t()) :: boolean()
  def reads?(resident_id, %DateTime{} = opened_at) do
    case of(resident_id) do
      %{given_at: at} -> DateTime.compare(at, opened_at) != :gt
      nil -> false
    end
  end

  @doc """
  Whether `account_id` may write to her work session `key` (sunna/work#5):
  `:ok`, `:not_work` for a key that is no task session of hers (the
  route's other rules decide), or the check that refused: her witness's
  only (`:other_witness`), open to him (`:not_agreed`,
  `:opened_before_consent`), and on an open task (`:closed`), as its
  error (`refusal/1`).
  """
  @spec writable(String.t(), String.t(), String.t()) :: :ok | :not_work | {:error, Error.t()}
  def writable(account_id, resident_id, key) do
    case Scope.resident(resident_id, fn -> Store.work_session_by_key(key) end) do
      nil ->
        :not_work

      # Another witness's resident: said only to a member of her house,
      # who sees that it exists (sunna/work#5); to anyone else it is none.
      %WorkSession{} = row ->
        if own?(account_id, resident_id) or housemate?(account_id, resident_id),
          do: row_writable(account_id, resident_id, row),
          else: :not_work
    end
  end

  defp row_writable(account_id, resident_id, %WorkSession{} = row) do
    entry = entry_access(account_id, resident_id, row, task_open?(row.space, row.task))

    if entry.writable, do: :ok, else: {:error, refusal(entry_check(entry))}
  end

  @doc "The error a write refusal names (sunna/work#5): one kind a check."
  @spec refusal(atom()) :: Error.t()
  def refusal(:other_witness),
    do: Error.new(:sunna_work_session_other_witness, :sunna_work_session_other_witness)

  def refusal(:not_agreed),
    do: Error.new(:sunna_work_session_not_agreed, :sunna_work_session_not_agreed)

  def refusal(:opened_before_consent),
    do:
      Error.new(
        :sunna_work_session_opened_before_consent,
        :sunna_work_session_opened_before_consent
      )

  def refusal(:closed), do: Error.new(:sunna_work_session_closed, :sunna_work_session_closed)

  @doc """
  A task's sessions as `account_id` sees them (client#43): one entry for
  each resident on the task, in the household's order, and the task's
  worker or nil. `{:ok, %{residents, worker}}`, or the task absent.
  """
  @spec task_sessions(String.t(), pos_integer(), String.t()) :: {:ok, map()} | {:error, Error.t()}
  def task_sessions(household_id, task, account_id) do
    case Queue.task(household_id, task) do
      nil ->
        {:error, Error.new(:sunna_queue_no_such_task, :sunna_work_sessions_task_absent)}

      page ->
        open? = open?(page.task)
        on = on_task(page)
        rows = Scope.platform(fn -> Store.task_work_sessions(household_id, task) end)
        names = names(household_id)

        residents =
          for id <- on do
            row = latest(rows, id)

            Map.merge(
              %{resident_id: id, name: names[id], session_key: row && row.session_key},
              access(account_id, id, row, open?)
            )
          end

        {:ok, %{residents: residents, worker: worker(household_id, task, names)}}
    end
  end

  @doc """
  Opens her task session for her witness's first message (sunna/work#5:
  writing to a resident on the task with no session yet opens one), under
  the message route's refusals: `{:ok, key}`, her open session's key when
  she has one he may write to. The open itself is `Oneiroi.Sunna.open_task_session_for/3`.
  """
  @spec open_for(String.t(), pos_integer(), String.t(), String.t()) ::
          {:ok, String.t()} | {:error, Error.t()}
  def open_for(household_id, task, account_id, resident_id) do
    with {:ok, %{residents: residents}} <- task_sessions(household_id, task, account_id),
         {:ok, entry} <- on(residents, resident_id) do
      cond do
        not entry.writable -> {:error, refusal(entry_check(entry))}
        entry.state == "open" -> {:ok, entry.session_key}
        true -> open_session(household_id, task, resident_id)
      end
    end
  end

  defp on(residents, resident_id) do
    case Enum.find(residents, &(&1.resident_id == resident_id)) do
      nil ->
        {:error,
         Error.new(:sunna_work_session_not_on_task, :sunna_work_session_not_on_task,
           resident_id: resident_id
         )}

      entry ->
        {:ok, entry}
    end
  end

  defp entry_check(%{locked_reason: reason}) when is_binary(reason),
    do: String.to_existing_atom(reason)

  defp entry_check(_entry), do: :closed

  # Part of the task session's own build (sunna/work#3's "One session"):
  # called by name until it is on this branch.
  defp open_session(household_id, task, resident_id) do
    # By name at run time: the facade gains it with part of this build
    # (sunna/coder#3, sunna/work#3) not yet on this branch.
    sunna = Module.concat(["Oneiroi", "Sunna"])

    if Code.ensure_loaded?(sunna) and function_exported?(sunna, :open_task_session_for, 3),
      do: sunna.open_task_session_for(household_id, task, resident_id),
      else:
        {:error, Error.new(:sunna_work_session_open_unbuilt, :sunna_work_session_open_unbuilt)}
  end

  # One entry's state and reads (client#43, sunna/work#5).
  defp access(account_id, id, nil, open?) do
    own? = own?(account_id, id)
    agreed? = of(id) != nil

    %{
      state: "none",
      readable: false,
      # Writing to her opens her session (sunna/work#5): open to him only
      # when her yes precedes that open.
      writable: own? and agreed? and open?,
      locked_reason:
        cond do
          not own? -> "other_witness"
          not agreed? -> "not_agreed"
          true -> nil
        end
    }
  end

  defp access(account_id, id, %WorkSession{} = row, open?),
    do: entry_access(account_id, id, row, open?)

  defp entry_access(account_id, id, row, open?) do
    own? = own?(account_id, id)
    state = if row.released_at == nil and open?, do: "open", else: "closed"
    locked = locked(id, row.session_key)

    reason =
      cond do
        not own? -> "other_witness"
        locked and of(id) == nil -> "not_agreed"
        locked -> "opened_before_consent"
        true -> nil
      end

    readable = reason == nil

    %{
      state: state,
      readable: readable,
      writable: readable and state == "open",
      locked_reason: reason
    }
  end

  # Private to the account and not shared (kumbukumbu#28): the lock itself,
  # read off her session, never recomputed from the instants.
  defp locked(resident_id, key) do
    case Kumbukumbu.visible_session({:resident, resident_id}, key) do
      {:ok, %{private: true, shared: shared}} -> shared != true
      _open_or_absent -> false
    end
  end

  defp housemate?(account_id, resident_id) do
    house = Gaia.household_of(Actor.new(:resident, resident_id))
    is_binary(house) and Gaia.household_member?(house, Actor.new(:witness, account_id)) == true
  end

  defp own?(account_id, resident_id),
    do: is_binary(account_id) and resident_id in Gaia.witnessed_residents(account_id)

  defp task_open?(space, task) do
    case Queue.task(space, task) do
      %{task: task} -> open?(task)
      nil -> false
    end
  end

  defp open?(task), do: task.status == "open" and Map.get(task, :archived_at) == nil

  # The residents on the task (seshat/turns#2): its owner and the holder
  # of any step in any layer, a coder's step counting as hers.
  defp on_task(page) do
    holders =
      for layer <- page.layers, a <- layer, do: a.assignee

    [page.task.owner | holders]
    |> Enum.flat_map(fn who ->
      case Rules.assignee_parse(who) do
        {:ok, %{kind: kind, id: id}} when kind in [:resident, :coder] -> [id]
        _other -> []
      end
    end)
    |> Enum.uniq()
  end

  defp latest(rows, id),
    do:
      rows
      |> Enum.filter(&(&1.resident_id == id))
      |> Enum.max_by(& &1.opened_at, DateTime, fn -> nil end)

  defp names(household_id) do
    for %{kind: "resident", id: id} = m <- Gaia.household_members(household_id),
        into: %{},
        do: {id, Map.get(m, :name)}
  end

  # The task's worker (sunna/coder#3), once `task_worker/2` exists: its
  # entry has no words and no box.
  defp worker(household_id, task, names) do
    # By name at run time: the facade gains it with part of this build
    # (sunna/coder#3, sunna/work#3) not yet on this branch.
    sunna = Module.concat(["Oneiroi", "Sunna"])

    with true <- Code.ensure_loaded?(sunna) and function_exported?(sunna, :task_worker, 2),
         %{resident_id: id} = w <- sunna.task_worker(household_id, task) do
      %{
        resident_id: id,
        name: "#{names[id] || "her"}'s coder",
        state: w.state,
        started_at: w.started_at
      }
    else
      _none -> nil
    end
  end

  @doc """
  Locks, once, every house task's work session opened before her yes
  (sunna/work#3), as the platform: the aggregate records nothing for one
  private already or shared. Its sessions, `{resident_id, key}`.
  """
  @spec lock_earlier() :: :ok | {:error, term()}
  def lock_earlier do
    Scope.platform(fn ->
      # oneiroi:allow tenant_predicate: every resident's task sessions, read once under the platform scope by name
      Repo.all(from(s in WorkSession, order_by: [s.opened_at]))
    end)
    |> Enum.reject(&reads?(&1.resident_id, &1.opened_at))
    |> Enum.reduce_while(:ok, fn s, :ok ->
      case Kumbukumbu.make_session_private(s.resident_id, s.session_key, Actor.platform()) do
        :ok -> {:cont, :ok}
        # A row whose conversation is gone has nothing to lock.
        {:error, %{kind: :kumbukumbu_no_such_session}} -> {:cont, :ok}
        failed -> {:halt, failed}
      end
    end)
  end
end
