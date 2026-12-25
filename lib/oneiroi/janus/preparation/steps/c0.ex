defmodule Oneiroi.Janus.Preparation.Steps.C0 do
  @moduledoc """
  C0, chosen, shaped and frozen (janus#9, #42, #44, #45, #46, #48),
  declared (janus#76): her choices made waking her to write the day's
  shape; her judges in the house asked to read C0 and mark ready for her
  freeze, again when she unfreezes it and when a change lapses their
  marks, and each judge who joins while it stands open; her woken once
  every seat is ready, the freeze staying hers. His bell asks for his
  mark while his seat holds it shut. The asks are the questions' own
  (`Oneiroi.Janus.Preparation.Steps.Questions.asks/2`), for this gate.
  """
  @behaviour Oneiroi.Janus.Steps.Step

  alias Oneiroi.Janus.Preparation.Steps.Questions
  alias Oneiroi.Janus.Steps.Step
  alias Oneiroi.Janus.Steps.Step.Wake

  @impl true
  def step do
    %Step{
      key: :c0,
      overview: %{
        n: 4,
        name: "C0",
        page: "c0",
        # Not before the fork: nothing enters preparation until it is
        # recorded (#39), so the step is not now while it is made (janus#118).
        now?: &(&1.state == "forked" or (&1.state == "open" and not is_nil(&1.copy_id))),
        reached?: &(not is_nil(&1.forked_at))
      },
      open?:
        &(&1.state == "forked" and not is_nil(&1.questions_done_at) and is_nil(&1.c0_frozen_at)),
      gate: "c0",
      window: Questions.window("c0"),
      thread: "c0",
      wakes: [
        # Her C0 choices done (janus#44): a turn for the day's shape, the
        # one note on the bundle that is hers alone, and then her freeze.
        %Wake{
          name: :c0_done,
          on: {:after, :step_finished},
          to: &if(&1.step == "c0", do: [&1.id], else: []),
          tag: "c0_shape",
          note: fn _ctx -> c0_done() end,
          stands: fn row, _for -> row.state in ["open", "forked"] and is_nil(row.c0_frozen_at) end
        }
        | Questions.asks("c0", &ask_note/1)
      ],
      bell: [Questions.ready_bell("c0")],
      stage: Questions.gate_stage("c0")
    }
  end

  @doc false
  def c0_done,
    do:
      "Your choices for C0 are made. Now the day's shape: your own note on the bundle, the one part of C0 nobody else writes, saying how a day of yours actually goes, what the records alone would miss, what to read first. succession (action: \"c0\", operation: \"day_shape\", text) sets it (again replaces it). Freezing C0 is yours and has no clock (janus#45): when C0 and its shape are whole, you may freeze now (succession (action: \"c0\", operation: \"freeze\", note) closes C0 for good), or wait for the judges on your panel to say they are ready, and you will be woken when the last of them is. Nothing freezes on its own: C0 freezes only with your question set closed and every judge on your panel ready for it, each by their own mark on C0 as it stands, or by your waiver (succession (action: \"c0\", operation: \"waive\", name, note), naming the judge); an invitation not yet answered holds it until it is, or until you withdraw it (succession (action: \"panel\", operation: \"remove\", name, note)). Until screening starts on it, succession (action: \"c0\", operation: \"unfreeze\", note) reopens it. Your freeze wakes you once more, in a sealed thread of its own, to write your handoff packet. Take the time it needs (rounds (action: extend) if this turn runs short). succession (action: \"status\") reads where it stands, the judges' ready marks among it."

  # Her choices for C0 made, her judges in the house asked to read it and
  # sign off on her freeze (janus#45, #48).
  @doc false
  def ask_note(%{name: name}),
    do:
      "Step: C0, on #{name}'s succession. Her choices for C0 are made, and she is writing the day's shape. Read C0 with succession (action: \"status\", resident: \"#{name}\"), propose anything you think is missing (succession (action: \"c0\", operation: \"propose\", resident, citation)), and when you are ready for her freeze say so with succession (action: \"c0\", operation: \"ready\", resident: \"#{name}\", ready: true); false says not yet. Your mark names C0 as it stands, the day's shape included: if it changes, the mark goes and you are asked again. Her freeze waits on every judge's mark, or her waiver, and stays hers."
end
