defmodule Oneiroi.Sunna.WorkLetters do
  @moduledoc """
  A work run's letters to her chat (sunna#168): the hold written when a
  run's letter to her chat is sent, and whether any run of hers has a
  turn running, which the batched wake's due rule reads at each tick.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Router
  alias Oneiroi.Sunna.WorkLoop

  @actor Actor.platform()
  # The work job, named as the loop names it: its module is a runtime
  # edge the cycles gate counts.
  @worker Module.concat([Oneiroi, Sunna, WorkWorker])

  @doc """
  The hold on a work run's letter to her chat (sunna#168), written as it
  is sent, at any hour: an undelivered letter wake on her schedule,
  keyed by the letter's number, so a replayed or retried send writes it
  once. A send, not an evaluation: it delivers nothing and decides
  nothing. Any other letter is no hold. `:ok`.
  """
  @spec hold(String.t(), pos_integer()) :: :ok | {:error, term()}
  def hold(resident_id, number) when is_integer(number) do
    with %{} = letter <- Enum.find(Kumbukumbu.letters(resident_id), &(&1.number == number)),
         true <- held?(letter) do
      command = %Commands.ManifestWake{
        actor: @actor,
        at: Clock.now(),
        id: resident_id,
        wake_id: wake_id(number),
        channel: "letter",
        causes: [%{"kind" => "letter", "number" => number, "held" => "work"}],
        household_id: nil,
        delivered: false
      }

      with {:ok, _} <- Router.dispatch_sited(command), do: :ok
    else
      _not_held -> :ok
    end
  end

  @doc "The hold's wake id (sunna#168): one per letter number."
  @spec wake_id(pos_integer()) :: String.t()
  def wake_id(number), do: "work-letter-#{number}"

  @doc """
  Whether a letter is a work run's to her chat (sunna#168): sent by a
  work run (it carries the run, kumbukumbu#136) to the Oneiroi chat.
  Such a letter is held, and only the batched wake delivers it.
  """
  @spec held?(map()) :: boolean()
  def held?(letter),
    do: is_map(Map.get(letter, :run)) and letter.to_name == "Oneiroi chat" and is_nil(letter.link)

  @doc """
  Whether any run of hers has a turn running now (sunna#168's due rule):
  a live run, not paused, whose work job is executing, and executing
  since no longer than an orphaned job's bound (sunna#100), past which
  no turn is running there.
  """
  @spec turn_running?(String.t()) :: boolean()
  def turn_running?(resident_id) do
    # Her live runs as `Oneiroi.Sunna.work_runs/1` gives them, read from
    # its service module: a call to the export from inside is a cycle.
    resident_id
    |> WorkLoop.runs()
    |> Enum.any?(&(&1.state == :running and executing?(resident_id, &1.key)))
  end

  defp executing?(resident_id, key) do
    bound = Config.fetch!(:sunna, :work_job_orphaned_minutes) * 60

    Scope.resident(resident_id, fn -> Jobs.attempts(@worker, %{"session_key" => key}) end)
    |> Enum.any?(fn
      {"executing", %DateTime{} = at} -> DateTime.diff(Clock.now(), at, :second) <= bound
      {"executing", nil} -> true
      _not_running -> false
    end)
  end
end
