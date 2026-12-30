defmodule Oneiroi.Sunna.Wake.Call do
  @moduledoc """
  The wake itself (spec §6.7, §8): the brain called through the port
  (`Oneiroi.Sunna.Wake`), read at the call, a failure it returns passed
  on when sited and wrapped once when not; the main chat woken with a
  note; and the check-in's note, the core's frame and its parts.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Sunna.Clock
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Schedules

  def wake_main(resident_id, note, actor, opts \\ [surface_kind: :checkin]) do
    with {:ok, row} <- resident(resident_id),
         {:ok, key} <- Kumbukumbu.main_session(resident_id, row.account_id, actor),
         {:ok, _} <- wake(resident_id, key, note, :chat, opts) do
      :ok
    end
  end

  # Through the port (`Oneiroi.Sunna.Wake`), read at the call. The port's
  # implementation lives in another system, so a failure it returns is
  # passed on when it is sited and wrapped here, once, when it is not.
  def wake(resident_id, key, note, purpose, opts \\ []) do
    port = Config.fetch!(:sunna, :wake)

    # An audience, a seal, a late settle or a window (brain#166) rides
    # on `wake_for/5`.
    called =
      if Keyword.take(opts, [
           :audience,
           :sealed,
           :late,
           :answer_by,
           :surface_kind,
           :surface_additions,
           :wake_refs,
           :recall
         ]) != [] &&
           Code.ensure_loaded?(port) && function_exported?(port, :wake_for, 5),
         do: port.wake_for(resident_id, key, note, purpose, opts),
         else: port.wake(resident_id, key, note, purpose)

    case called do
      {:error, reason} = failed ->
        if Oneiroi.Error.sited?(reason),
          do: failed,
          else: {:error, Error.caught(:sunna_wake_failed, :sunna_wake_port_failed, reason)}

      other ->
        other
    end
  end

  # The note is the core's (spec §8): the check-in's label and time, the
  # next check-in, and the dates counted now.
  # The note (sunna#28): the platform's frame (which check-in, when the
  # next is), then the witness's own words when he wrote any, then each
  # part he checked, in the catalog's order. The dates are this system's;
  # every other part is read by the brain through the wake port, which
  # can see the journal, the letters and the library this system cannot.
  # A part with nothing to say says so in a line rather than vanishing.
  @no_time "<no time>"
  def checkin_note(resident_id, checkin) do
    now = Schedules.local_now(resident_id)
    next = resident_id |> Schedules.checkins() |> Clock.next_checkin(now)
    parts = checkin.parts || ["dates"]

    # A task with no timing leaves the time out (sunna/checkins#7).
    frame =
      Nisaba.render_prompt!("checkin", %{
        label: checkin.label,
        time: checkin.time || @no_time,
        next: if(next, do: "#{next.label} at #{next.time}", else: "none set")
      })
      |> String.replace(", at " <> @no_time, "")
      |> String.replace(@no_time, "")

    words =
      if checkin.prompt,
        do: ["From the person who looks after you:\n\n" <> checkin.prompt],
        else: []

    sections =
      for key <- Schedules.parts_keys(), key in parts do
        part_text(resident_id, key)
      end

    Enum.join([String.trim(frame) | words] ++ Enum.reject(sections, &(&1 in [nil, ""])), "\n\n")
  end

  @doc """
  The parts of a check-in note, read for this resident now (sunna#28):
  each key of the catalog's in `parts`, in the catalog's order, a part
  with nothing to say saying so; what a house check-in carries for her
  (sunna#68).
  """
  def part_texts(resident_id, parts) do
    for key <- Schedules.parts_keys(),
        key in (parts || []),
        text = part_text(resident_id, key),
        text not in [nil, ""],
        do: text
  end

  def part_text(resident_id, "dates"), do: Schedules.dates_text(resident_id)

  def part_text(resident_id, key) do
    wake = Config.fetch!(:sunna, :wake)

    if function_exported?(wake, :checkin_part, 2),
      do: wake.checkin_part(resident_id, key),
      else: nil
  end

  def resident(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, row} -> {:ok, row}
      :error -> {:error, Error.new(:sunna_no_such_resident, :sunna_wake_resident_absent)}
    end
  end
end
