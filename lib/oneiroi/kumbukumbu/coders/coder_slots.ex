defmodule Oneiroi.Kumbukumbu.Coders.CoderSlots do
  @moduledoc """
  The recorded primary coder slot and its unfinished sweeps
  (kumbukumbu#178 and #179). The memory stream serializes its decisions.
  The resident lock orders command edges that span conversation and
  memory streams, including opening, lease issuance and turning a nonce
  into a turn. A completed sweep is durable independently of that lock.
  """
  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kumbukumbu.ConversationStore.{CoderSlot, Session, Wake}
  alias Oneiroi.Kumbukumbu.Error
  alias Oneiroi.Kumbukumbu.MemoryStream
  alias Oneiroi.Kumbukumbu.MemoryStream.Commands, as: MemoryCommands
  alias Oneiroi.Kumbukumbu.Sessions
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @doc "Serializes the resident's cross-stream coder edges. Callers must not reenter."
  @spec locked(String.t(), (-> result)) :: result | :aborted when result: var
  def locked(resident_id, fun), do: :global.trans({{__MODULE__, resident_id}, self()}, fun)

  @doc "The last slot decision in a runtime, including a holder that has since ended."
  @spec latest(String.t(), String.t()) :: CoderSlot.t() | nil
  def latest(resident_id, runtime) when is_binary(runtime) do
    Scope.resident(resident_id, fn ->
      Repo.one(
        from(s in CoderSlot,
          where: s.resident_id == ^resident_id and s.runtime == ^runtime,
          order_by: [desc: s.sequence],
          limit: 1
        )
      )
    end)
  end

  def latest(_resident_id, _runtime), do: nil

  @doc "The key on the latest decision."
  @spec key(String.t(), String.t()) :: String.t() | nil
  def key(id, runtime) do
    case latest(id, runtime) do
      %CoderSlot{session_key: key} -> key
      nil -> nil
    end
  end

  @doc "Open sessions identified by their recorded coder adapter, including the old adapter name."
  @spec eligible_sessions(String.t(), String.t()) :: [Session.t()]
  def eligible_sessions(resident_id, runtime) when is_binary(runtime) do
    Scope.resident(resident_id, fn ->
      Repo.all(
        from(s in Session,
          where:
            s.resident_id == ^resident_id and s.kind == "adapter" and s.runtime == ^runtime and
              is_nil(s.ended_at)
        )
      )
    end)
    |> Enum.filter(&eligible?(&1, runtime))
  end

  def eligible_sessions(_resident_id, _runtime), do: []

  @doc "Whether an open conversation's runtime and adapter both identify this coder."
  @spec eligible?(Session.t() | nil, String.t() | nil) :: boolean()
  def eligible?(
        %Session{kind: "adapter", adapter: adapter, runtime: runtime, ended_at: nil},
        runtime
      )
      when is_binary(runtime),
      do: AgathosDaimon.adapter_runtime(adapter) == runtime

  def eligible?(_session, _runtime), do: false

  @doc """
  When a conversation was last heard from (kumbukumbu/coders#2): now while a
  turn of it is in flight within `KUMBUKUMBU_IN_FLIGHT_HOURS`
  (kumbukumbu#119), else when it last spoke or opened; nil for no
  conversation.
  """
  @spec heard_at(String.t(), String.t() | nil) :: DateTime.t() | nil
  def heard_at(resident_id, key) when is_binary(key) do
    case session(resident_id, key) do
      %Session{} = s -> heard(s, Clock.now())
      nil -> nil
    end
  end

  def heard_at(_resident_id, _key), do: nil

  defp heard(%Session{open_turn_at: %DateTime{} = open} = s, now) do
    flight = DateTime.add(now, -Oneiroi.Config.fetch!(:kumbukumbu, :in_flight_hours) * 3600)
    if DateTime.compare(open, flight) == :lt, do: Session.last_at(s), else: now
  end

  defp heard(%Session{} = s, _now), do: Session.last_at(s)

  @doc """
  Whether a conversation has gone silent (kumbukumbu/coders#2): no
  conversation, one that ended, or nothing heard from it within
  `KUMBUKUMBU_CODER_SILENT_MINUTES`.
  """
  @spec silent?(String.t(), String.t() | nil) :: boolean()
  def silent?(resident_id, key) when is_binary(key) do
    case session(resident_id, key) do
      %Session{ended_at: nil} = s -> quiet?(s, Clock.now())
      _ended_or_none -> true
    end
  end

  def silent?(_resident_id, _key), do: true

  defp quiet?(s, now) do
    bound = DateTime.add(now, -Oneiroi.Config.fetch!(:kumbukumbu, :coder_silent_minutes) * 60)
    DateTime.compare(heard(s, now), bound) != :gt
  end

  @doc """
  Whether a turn starting in `session` takes the slot back
  (kumbukumbu/coders#2): it is a conversation of her primary's runtime that a
  slot-taking displaced, and the slot's holder has gone silent.
  """
  @spec reclaimable?(String.t(), Session.t() | nil, String.t() | nil) :: boolean()
  def reclaimable?(resident_id, %Session{kind: "adapter", runtime: runtime} = s, runtime)
      when is_binary(runtime) do
    AgathosDaimon.adapter_runtime(s.adapter) == runtime and
      match?(%{session_key: _}, supersession(resident_id, s.key)) and
      silent?(resident_id, key(resident_id, runtime))
  end

  def reclaimable?(_resident_id, _session, _runtime), do: false

  @doc "The current replacement for a bumped key, even if the replacement has since ended."
  @spec supersession(String.t(), String.t() | nil) :: map() | nil
  def supersession(resident_id, key) when is_binary(key) do
    runtime =
      Scope.resident(resident_id, fn ->
        Repo.one(
          from(s in CoderSlot,
            where: s.resident_id == ^resident_id and ^key in s.superseded_keys,
            order_by: [desc: s.sequence],
            limit: 1,
            select: s.runtime
          )
        )
      end)

    case latest(resident_id, runtime) do
      %CoderSlot{session_key: current} when current != key -> target(resident_id, current)
      _ -> nil
    end
  end

  def supersession(_resident_id, _key), do: nil

  @doc "Description of a slot target, using its key if its conversation is unavailable."
  @spec target(String.t(), String.t()) :: %{session_key: String.t(), title: String.t()}
  def target(resident_id, key) do
    title =
      resident_id
      |> session(key)
      |> case do
        %Session{} = session -> Sessions.title(session)
        nil -> key
      end
      |> String.replace(
        ~r/[
]+/,
        " "
      )

    %{session_key: key, title: title}
  end

  @doc """
  Takes the slot for the recorded opening or resume, if it is still
  current. An eventual retry supplies the exact lifecycle stream version.
  Requires the resident lock.
  """
  @spec take(String.t(), String.t(), String.t(), integer() | nil) :: :ok | {:error, term()}
  def take(resident_id, key, cause, version \\ nil) do
    case session(resident_id, key) do
      %Session{lifecycle_version: current} = session
      when is_integer(current) and (is_nil(version) or version == current) ->
        decide(resident_id, session, cause)

      %Session{lifecycle_version: current} when is_integer(current) and current > version ->
        :ok

      _ when is_integer(version) ->
        {:error,
         Error.new(:kumbukumbu_dispatch_failed, :kumbukumbu_coder_slots_lifecycle_pending)}

      _ ->
        :ok
    end
  end

  defp decide(id, session, cause) do
    runtime = AgathosDaimon.coders(id).primary

    if eligible?(session, runtime) do
      take_eligible(id, session, cause, latest(id, runtime))
    else
      :ok
    end
  end

  defp take_eligible(id, session, cause, prior) do
    cause_id = "#{session.key}/#{session.lifecycle_version}"

    if match?(%CoderSlot{cause_id: ^cause_id}, prior) or later_holder?(id, session, prior) do
      :ok
    else
      dispatch(%MemoryCommands.TakeCoderSlot{
        actor: Actor.platform(),
        at: Clock.now(),
        id: id,
        runtime: session.runtime,
        session_key: session.key,
        superseded_keys: superseded_keys(id, session, prior),
        cause: cause,
        cause_id: cause_id
      })
    end
  end

  defp later_holder?(_id, _session, nil), do: false

  defp later_holder?(id, candidate, prior) do
    case session(id, prior.session_key) do
      %Session{lifecycle_position: position} when is_integer(position) ->
        position > candidate.lifecycle_position

      _ ->
        false
    end
  end

  defp superseded_keys(id, session, prior) do
    older_keys =
      id
      |> eligible_sessions(session.runtime)
      |> Enum.filter(fn older ->
        older.key != session.key and
          (is_nil(older.lifecycle_position) or
             older.lifecycle_position < session.lifecycle_position)
      end)
      |> Enum.map(& &1.key)

    prior_key = prior && prior.session_key
    displaced = displaced_keys(id, session.runtime, List.delete(older_keys, prior_key))

    older_keys
    |> Enum.reject(&MapSet.member?(displaced, &1))
    |> Enum.concat(ended_holders(id, session))
    |> Enum.uniq()
    |> Enum.sort()
  end

  # Taking the slot back (kumbukumbu/coders#2): every holder that has ended
  # since the slot-taking that last displaced the conversation taking the
  # slot is superseded too, so their unread coder letters and their
  # bindings, live or already ended, come to it, and later letters for
  # their steps follow. A holder a later slot-taking already superseded is
  # left to that one. Only for a conversation a slot-taking displaced: a
  # new opening after an end takes nothing from the ended one (sunna#219,
  # #221), and a holder from before the displacement is not reached.
  defp ended_holders(id, %Session{key: key, runtime: runtime}) do
    rows =
      Scope.resident(id, fn ->
        Repo.all(
          from(s in CoderSlot,
            where: s.resident_id == ^id and s.runtime == ^runtime,
            order_by: [asc: s.sequence]
          )
        )
      end)
      |> since_displaced(key)

    rows
    |> Enum.with_index()
    |> Enum.reject(fn {row, i} ->
      row.session_key == key or
        rows |> Enum.drop(i + 1) |> Enum.any?(&(row.session_key in &1.superseded_keys))
    end)
    |> Enum.map(fn {row, _i} -> row.session_key end)
    |> Enum.uniq()
    |> Enum.filter(&match?(%Session{ended_at: %DateTime{}}, session(id, &1)))
  end

  # The slot rows from the one that last displaced `key` onward; none when
  # no slot-taking ever displaced it.
  defp since_displaced(rows, key) do
    case rows |> Enum.reverse() |> Enum.find_index(&(key in &1.superseded_keys)) do
      nil -> []
      back -> Enum.drop(rows, length(rows) - 1 - back)
    end
  end

  defp displaced_keys(_id, _runtime, []), do: MapSet.new()

  defp displaced_keys(id, runtime, eligible_keys) do
    Scope.resident(id, fn ->
      Repo.all(
        from(s in CoderSlot,
          where: s.resident_id == ^id and s.runtime == ^runtime,
          where: fragment("? && ?", s.superseded_keys, type(^eligible_keys, {:array, :string})),
          select: s.superseded_keys
        )
      )
    end)
    |> List.flatten()
    |> MapSet.new()
    |> MapSet.intersection(MapSet.new(eligible_keys))
  end

  defp session(id, key) do
    Scope.resident(id, fn ->
      Repo.one(from(s in Session, where: s.resident_id == ^id and s.key == ^key))
    end)
  end

  @doc "All unfinished sweeps in recorded order, even when nothing remains to be moved."
  @spec unfinished(String.t()) :: [CoderSlot.t()]
  def unfinished(resident_id) do
    Scope.resident(resident_id, fn ->
      Repo.all(
        from(s in CoderSlot,
          where: s.resident_id == ^resident_id and is_nil(s.completed_at),
          order_by: [asc: s.sequence]
        )
      )
    end)
  end

  @doc "Records that every step of this slot's sweep succeeded."
  @spec complete(String.t(), String.t()) :: :ok | {:error, term()}
  def complete(id, cause_id) do
    dispatch(%MemoryCommands.CompleteCoderSweep{
      actor: Actor.platform(),
      at: Clock.now(),
      id: id,
      cause_id: cause_id
    })
  end

  @doc "Marks the displaced conversation's outstanding nonces without answering them."
  @spec supersede_wakes(String.t(), String.t(), String.t()) :: :ok | {:error, term()}
  def supersede_wakes(id, old, replacement) do
    dispatch(%MemoryCommands.SupersedeCoderWakes{
      actor: Actor.platform(),
      at: Clock.now(),
      id: id,
      session_key: old,
      replacement: replacement
    })
  end

  @doc "Whether the wake's durable superseded mark rules it out, even after a resume."
  @spec superseded_wake?(String.t(), String.t()) :: boolean()
  def superseded_wake?(resident_id, wake_id) do
    Scope.resident(resident_id, fn ->
      Repo.exists?(
        from(w in Wake,
          where:
            w.resident_id == ^resident_id and w.wake_id == ^wake_id and
              not is_nil(w.superseded_by)
        )
      )
    end)
  end

  @doc "Moves the old key's unread coder letters, including stepless ones."
  @spec move_letters(String.t(), String.t(), String.t()) :: :ok | {:error, term()}
  def move_letters(id, old, replacement) do
    dispatch(%MemoryCommands.MoveCoderLetters{
      actor: Actor.platform(),
      at: Clock.now(),
      id: id,
      from_session: old,
      to_session: replacement
    })
  end

  @doc "Asks the queue to recover outstanding work while the caller holds the resident lock."
  @spec recover(String.t()) :: :ok | {:error, term()}
  def recover(id) do
    if unfinished(id) == [] do
      :ok
    else
      Oneiroi.Config.fetch!(:kumbukumbu, :coder_sweep_port).recover(id)
    end
  end

  @doc "Tries the recorded holder's unfinished sweeps; its event reaction also retries them."
  @spec recover_holder(String.t(), String.t()) :: :ok
  def recover_holder(id, key) do
    if match?(%CoderSlot{session_key: ^key}, latest(id, AgathosDaimon.coders(id).primary)) do
      _result = recover(id)
    end

    :ok
  end

  defp dispatch(command) do
    with {:ok, _} <- MemoryStream.dispatch_sited(command), do: :ok
  end
end
