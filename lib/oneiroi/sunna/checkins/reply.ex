defmodule Oneiroi.Sunna.Checkins.Reply do
  @moduledoc """
  `checkin.reply`'s callbacks (sunna/checkins#7), named by its manifest:
  one turn of her main chat under the chat purpose, its note as sunna#28
  builds it from the step's settings (its label, the witness's words,
  her parts) and the task's timing, a retry's naming the occurrence it
  retries; in a task with no timing the note leaves the time out. With a
  thread in its slot `thread` she is woken in the house instead, to
  answer there (sunna/checkins#8). With the slot declared and empty (its
  thread step skipped or failed) it has nothing to do.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Sunna.Checkins.Steps
  alias Oneiroi.Sunna.Wake

  @job Actor.new(:job, "schedule")
  # The house wake is Seshat's, above this system: named as an atom.
  @house :"Elixir.Oneiroi.Seshat.Sheet.Checkins"

  @doc "Nothing to do when its slot `thread` is declared and was never filled (sunna/queue#35)."
  def nothing_to_do(%{act: %{slot: "thread"}, slots: slots}) when not is_map_key(slots, "thread"),
    do: {:yes, "its thread was not opened, so there is no room to answer in"}

  def nothing_to_do(_ctx), do: :no

  @doc "Her turn: in her chat, or in the house's thread when its slot holds one."
  def run_step(%{slots: %{"thread" => thread}} = ctx) when is_binary(thread),
    do: house().reply(ctx, thread)

  def run_step(%{resident_id: id, act: %{settings: s}, run: run, task: %{timing: t}}) do
    at = Steps.local(t)
    c = %{label: s["label"], time: at.time, prompt: s["words"], parts: s["parts"]}
    note = Wake.checkin_note(id, c)

    Wake.wake_main(id, retry_note(run, s, at, note), @job,
      surface_kind: :checkin,
      wake_refs: %{checkin_run: run.id},
      # The witness's own words, when he wrote any, are her recall's; the
      # frame and the parts never are (kumbukumbu#249).
      recall: if(s["words"] in [nil, ""], do: :none, else: s["words"])
    )
  end

  @doc "A retry's note names the occurrence it retries."
  def retry_note(%{number: 1}, _, _, note), do: note

  def retry_note(_, s, %{day: nil}, note), do: "Retry of #{s["name"]}.\n" <> note

  def retry_note(_, s, at, note),
    do: "Retry of #{s["name"]} on #{at.day} at #{at.time} #{at.zone}.\n" <> note

  # Named as an atom: Seshat sits above the schedule (sunna/checkins#8).
  defp house, do: @house
end
