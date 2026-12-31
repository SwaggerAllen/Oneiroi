defmodule Oneiroi.Sunna.Wake.Log do
  @moduledoc """
  The wake log (sunna#71; Lily's `design/wake-mail-visibility.md` §2
  Gaps 1 and 4): every wake that goes to a resident is manifested, with
  its channel and the envelopes it carried (never what the turn said),
  and read when its note goes into her turn. A wake declined (she was
  not active, or in her quiet hours) or never run stays unread, so the
  gap shows; one whose turn then failed is recorded failed, with the
  error's kind and meaning, so it never reads as delivered (sunna/wake#3). Both the witness and the resident read the same rows.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Store.Wake

  @doc """
  Manifests a wake: its channel, its causes (each a map with a `kind`),
  and, as options, the household it is for and whether it was delivered
  (false for a mention banked unwoken). Answers its id.
  """
  def manifest(resident_id, channel, causes, opts \\ []) do
    wake_id = Keyword.get_lazy(opts, :wake_id, &Ecto.UUID.generate/0)

    command = %Commands.ManifestWake{
      actor: Keyword.get(opts, :actor, Actor.platform()),
      at: Clock.now(),
      id: resident_id,
      wake_id: wake_id,
      channel: channel,
      causes: Enum.map(causes, &stringify/1),
      household_id: Keyword.get(opts, :household_id),
      delivered: Keyword.get(opts, :delivered, true)
    }

    with {:ok, _} <- manifested(command), do: {:ok, wake_id}
  end

  # A manifest whose outcome is unknown (the command bus failed, not a
  # refusal) is sent once more under the same wake id, which the schedule
  # records once (sunna/wake#3): never a second wake for one.
  defp manifested(command) do
    case dispatch(command) do
      {:error, %{kind: :sunna_dispatch_failed}} -> dispatch(command)
      other -> other
    end
  end

  @doc "Marks a wake read: its note went into her turn. Nothing for nil, or a wake read already."
  def read(_resident_id, nil), do: :ok

  def read(resident_id, wake_id) do
    command = %Commands.ReadWake{
      actor: Actor.platform(),
      at: Clock.now(),
      id: resident_id,
      wake_id: wake_id
    }

    with {:ok, _} <- dispatch(command), do: :ok
  end

  @doc """
  Records a wake's turn failed (sunna/wake#3): the error's kind and
  meaning, never what the turn said. Nothing for nil, or for a wake that
  outlasted the wait (brain#97), which is still her turn running.
  Answers what it was given, so a caller passes its wake's result through.
  """
  def fail(_resident_id, nil, result), do: result
  def fail(_resident_id, _wake_id, {:error, %{kind: :brain_wake_outlasted}} = result), do: result

  def fail(resident_id, wake_id, {:error, reason} = result) do
    command = %Commands.FailWake{
      actor: Actor.platform(),
      at: Clock.now(),
      id: resident_id,
      wake_id: wake_id,
      kind: failure_kind(reason),
      reason: failure_reason(reason)
    }

    _ = dispatch(command)
    result
  end

  def fail(_resident_id, _wake_id, result), do: result

  # A turn that crashed or never ran (sunna/wake#3): its own process
  # stopped, the provider failed it, its session was busy or could not
  # start, or the port or the log failed under it. Never a decline, a
  # wait outlasted (still her turn running) or a budget spent.
  @retried [
    :brain_turn_crashed,
    :brain_turn_failed,
    :brain_session_busy,
    :brain_session_unavailable,
    :sunna_wake_failed,
    :sunna_dispatch_failed
  ]

  @doc """
  Whether a wake's failure is one its caller tries again (sunna/wake#3):
  its turn crashed or never ran, as opposed to a decline, a wait
  outlasted or a budget spent, which another try would only repeat.
  """
  def retry?(%{kind: kind}), do: kind in @retried
  def retry?(_other), do: false

  @doc """
  How long after its `failures`th failure a retried wake waits
  (sunna/questions#3, sunna/wakes#4): a minute, then two, then four, so
  a crashed turn's cause (a query cancelled, a session restarting) is
  given time to clear.
  """
  def retry_seconds(failures) when is_integer(failures),
    do: 60 * Integer.pow(2, max(failures - 1, 0))

  defp failure_kind(%{kind: kind}) when is_atom(kind), do: Atom.to_string(kind)
  defp failure_kind(_other), do: "unknown"

  defp failure_reason(%{meaning: meaning}) when is_binary(meaning), do: meaning
  defp failure_reason(other), do: inspect(other, limit: 5, printable_limit: 200)

  @doc """
  Whether a wake was marked read (gaia#78): its note went into her turn,
  so delivery was attempted. False for nil and for a wake never read, so
  a turn's stage agrees with this log's read or not read.
  """
  def read?(_resident_id, nil), do: false

  def read?(resident_id, wake_id) do
    Scope.platform(fn ->
      Repo.exists?(
        from(w in Wake,
          where: w.resident_id == ^resident_id and w.wake_id == ^wake_id and not is_nil(w.read_at)
        )
      )
    end)
  end

  @doc "Manifests a wake and marks it read at once: a wake that runs as it is made (a letter's, free time's)."
  def run(resident_id, channel, causes, opts \\ []) do
    with {:ok, wake_id} <- manifest(resident_id, channel, causes, opts),
         :ok <- read(resident_id, wake_id),
         do: {:ok, wake_id}
  end

  @doc "The wakes of these residents, newest first, at most `limit`: rows as the log reads them."
  def list(resident_ids, limit \\ 100) do
    Scope.platform(fn ->
      Repo.all(
        from(w in Wake,
          where: w.resident_id in ^resident_ids,
          order_by: [desc: w.manifested_at],
          limit: ^limit
        )
      )
    end)
    |> Enum.map(&row/1)
  end

  defp row(%Wake{} = w),
    do: %{
      resident_id: w.resident_id,
      wake_id: w.wake_id,
      household_id: w.household_id,
      channel: w.channel,
      causes: Map.get(w.causes || %{}, "list", []),
      delivered: w.delivered,
      at: w.manifested_at,
      read_at: w.read_at,
      failed_at: w.failed_at,
      failure: w.failure
    }

  defp stringify(%{} = cause), do: Map.new(cause, fn {k, v} -> {to_string(k), v} end)

  # The schedule's sited dispatch (`Oneiroi.Router`). Recorded with its
  # read copy late counts as recorded: the wake goes on under the id it
  # already has and is not tried again (conventions §8).
  defp dispatch(command) do
    case Commands.schedule_dispatch_sited(command) do
      {:ok, _} = ok -> ok
      {:error, %{cause: :consistency_timeout}} -> {:ok, []}
      {:error, _} = failed -> failed
    end
  end
end
