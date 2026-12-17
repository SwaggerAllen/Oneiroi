defmodule Oneiroi.Kumbukumbu.CoderSlots do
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
  alias Oneiroi.Kumbukumbu.Conversation
  alias Oneiroi.Kumbukumbu.MemoryCommands
  alias Oneiroi.Kumbukumbu.MemoryRouter
  alias Oneiroi.Kumbukumbu.Store.{CoderSlot, Session, Wake}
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
          order_by: [desc: s.cause_id],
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
    |> Enum.filter(&(AgathosDaimon.adapter_runtime(&1.adapter) == runtime))
  end

  def eligible_sessions(_resident_id, _runtime), do: []

  @doc "The current replacement for a bumped key, even if the replacement has since ended."
  @spec supersession(String.t(), String.t() | nil) :: map() | nil
  def supersession(resident_id, key) when is_binary(key) do
    runtime =
      Scope.resident(resident_id, fn ->
        Repo.one(
          from(s in CoderSlot,
            where: s.resident_id == ^resident_id and ^key in s.superseded_keys,
            order_by: [desc: s.cause_id],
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
      Scope.resident(resident_id, fn ->
        Repo.one(from(s in Session, where: s.resident_id == ^resident_id and s.key == ^key))
      end)
      |> case do
        %Session{} = session -> Conversation.title(session)
        nil -> key
      end
      |> String.replace(
        ~r/[
]+/,
        " "
      )

    %{session_key: key, title: title}
  end

  @doc "Takes a slot for the conversation's recorded open or resume. Requires the resident lock."
  @spec take(String.t(), String.t(), String.t()) :: :ok | {:error, term()}
  def take(resident_id, key, cause) do
    runtime = AgathosDaimon.coders(resident_id).primary
    eligible = eligible_sessions(resident_id, runtime)

    case Enum.find(eligible, &(&1.key == key)) do
      %Session{lifecycle_sequence: sequence} when is_integer(sequence) ->
        decide(resident_id, key, runtime, cause, sequence, eligible)

      _ ->
        :ok
    end
  end

  defp decide(id, key, runtime, cause, sequence, eligible) do
    prior = latest(id, runtime)
    open = Enum.map(eligible, & &1.key)

    case prior do
      %{cause_id: previous} when sequence <= previous ->
        :ok

      _ ->
        superseded =
          case prior do
            nil -> List.delete(open, key)
            %{session_key: holder} -> Enum.filter(open, &(&1 == holder and holder != key))
          end

        dispatch(%MemoryCommands.TakeCoderSlot{
          actor: Actor.platform(),
          at: Clock.now(),
          id: id,
          runtime: runtime,
          session_key: key,
          superseded_keys: Enum.sort(superseded),
          cause: cause,
          cause_id: sequence
        })
    end
  end

  @doc "All unfinished sweeps in recorded order, even when nothing remains to be moved."
  @spec unfinished(String.t()) :: [CoderSlot.t()]
  def unfinished(resident_id) do
    Scope.resident(resident_id, fn ->
      Repo.all(
        from(s in CoderSlot,
          where: s.resident_id == ^resident_id and is_nil(s.completed_at),
          order_by: [asc: s.cause_id]
        )
      )
    end)
  end

  @doc "Records that every step of this slot's sweep succeeded."
  @spec complete(String.t(), integer()) :: :ok | {:error, term()}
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
    with {:ok, _} <- MemoryRouter.dispatch_sited(command), do: :ok
  end
end
