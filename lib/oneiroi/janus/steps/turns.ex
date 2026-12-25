defmodule Oneiroi.Janus.Steps.Turns do
  @moduledoc """
  A succession wake's turn, as its worker reads it (`WakeWorker`,
  janus#56, #59, #141): whether what it was sent for still stands, what
  its end hands the step whose wake it was, and the nominee's reading
  wake failing, recorded.
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Steps.Engine
  alias Oneiroi.Janus.Steps.Transport
  alias Oneiroi.Janus.Store

  @doc """
  Whether a wake sent for `for` still stands (janus#56), read when the
  wake runs: her preparation still underway, and the step it was sent
  for still open. A wake that names nothing always stands.
  """
  @spec still?(String.t(), String.t()) :: boolean()
  def still?(resident_id, for), do: Engine.still?(resident_id, for, &still_today?/2)

  # A tag no declared step names stands while her preparation is
  # underway; every step's own are its declaration's (janus#76, #80).
  defp still_today?(resident_id, _for),
    do: match?(%{state: state} when state in ["open", "forked"], Store.succession_of(resident_id))

  @doc """
  The nominee's reading wake failed (janus#141, #147): logged, and
  recorded on her succession (`NomineeReadingFailed`) by what failed,
  its kind, never the note, and never read from the copy's session. The
  succession's read carries it to her witness's "Before they met" until
  the nominee answers or is given a turn.
  """
  @spec reading_failed(String.t(), String.t(), term()) :: :ok
  def reading_failed(resident_id, attempt, reason) do
    kind = failure_kind(reason)

    Logger.error(
      "janus: the nominee's reading wake failed (attempt #{attempt}, #{kind})",
      error_kind: :janus_reading_failed,
      error_site: :janus_reading_wake_failed,
      error_cause: kind
    )

    command = %Commands.FailNomineeReading{
      actor: Actor.new(:job, "janus"),
      at: Clock.now(),
      id: resident_id,
      attempt: attempt,
      reason: kind
    }

    case Transport.act(resident_id, command) do
      :ok ->
        :ok

      {:error, error} ->
        Logger.error("janus: the nominee's reading failure was not recorded",
          error_kind: :janus_reading_failed,
          error_site: :janus_reading_failure_unrecorded,
          error_cause: Oneiroi.Error.describe(error)
        )

        :ok
    end
  end

  # What failed, by its kind: the provider's own when the brain's failed
  # turn carries it (`nisaba_credits_exhausted: 402 ...`, nisaba#30), so
  # the witness reads the cause and not the wrapper.
  defp failure_kind(%{kind: kind, details: details}) when is_atom(kind) and is_list(details) do
    with reason when is_binary(reason) <- Keyword.get(details, :reason),
         [inner] <- Regex.run(~r/\A(nisaba_[a-z_]+)(?::|\z)/, reason, capture: :all_but_first) do
      inner
    else
      _none -> Atom.to_string(kind)
    end
  end

  defp failure_kind(%{kind: kind}) when is_atom(kind), do: Atom.to_string(kind)
  defp failure_kind(kind) when is_atom(kind), do: Atom.to_string(kind)
  defp failure_kind(_reason), do: "failed"

  @doc """
  A wake's turn ended (janus#59, #63): the step whose wake it was takes
  what the turn left (a judging turn's units not judged whole, janus#79),
  or, for a room turn, the turn ends with it.
  """
  @spec turn_ended(String.t(), String.t(), map()) :: term()
  def turn_ended(resident_id, for, args),
    do: Engine.turn_ended(resident_id, for, args, Transport.opts())
end
