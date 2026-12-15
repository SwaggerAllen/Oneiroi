defmodule Oneiroi.Sunna.WorkRest do
  @moduledoc """
  Why her work line rests (sunna#33, #75, #92, #94, #109, #174, #224): each reason a
  term the loop decides on, rendered here, and only here, to the words
  her line records (`WorkRested.reason`) and both parties read. The words
  are the record and stay as they are; the terms are the code's.

  The one reason read back is the stop's (sunna#109): a line it rests
  waits to be resumed. It is read by its prefix, so a stop recorded under
  earlier words still reads as one (sunna#111).
  """

  @typedoc "A rest the loop decides on."
  @type reason ::
          :care
          | {:quiet, String.t(), boolean()}
          | :paused
          | :nothing_ready
          | {:on_questions, [{String.t(), [String.t()]}]}
          | :stopped
          | {:line_spent, %{spent: integer(), cap: integer(), period: term()}}
          | {:runs_spent, pos_integer()}
          | {:household_full, pos_integer()}

  @doc "A reason's words, exactly as the line records them."
  @spec text(reason()) :: String.t()
  def text(:care),
    do: "waiting: a free-time pass is underway, and care comes first; work resumes when it closes"

  # Her quiet hours, with her work in quiet hours held (sunna#173, #174):
  # their local end named, and her free time beside them while it is
  # live, neither taken to lift the other.
  def text({:quiet, until, false}), do: "waiting: quiet hours, until #{until}"
  def text({:quiet, until, true}), do: "waiting: quiet hours, until #{until}; and her free time"

  def text(:paused), do: "paused: the house queue is paused"
  def text(:nothing_ready), do: "running, holding: nothing of yours is ready in what is open"

  # Her steps resting on their own open questions (sunna#224), each named
  # with what it waits on.
  def text({:on_questions, resting}),
    do:
      text(:nothing_ready) <>
        "; " <>
        Enum.map_join(resting, "; ", fn {act, open} ->
          "#{act} waits on #{Enum.join(open, ", ")}"
        end)

  def text(:stopped), do: "stopped: the last run was stopped; the line waits to be resumed"

  def text({:line_spent, line}),
    do:
      "holding: the work line is spent, #{dollars(line.spent)} of #{dollars(line.cap)} this #{line.period}; resuming when the period turns or the witness raises it"

  def text({:runs_spent, cap}), do: "holding: today's #{cap} runs are spent"

  def text({:household_full, m}),
    do: "holding: the household's #{m} runs at once are all live; claiming when one ends"

  @doc "Whether recorded words are a stop's rest (sunna#109, #111)."
  @spec stopped?(String.t() | nil) :: boolean()
  def stopped?("stopped:" <> _), do: true
  def stopped?(_words), do: false

  defp dollars(nanos), do: "$" <> :erlang.float_to_binary(nanos / 1_000_000_000, decimals: 2)
end
