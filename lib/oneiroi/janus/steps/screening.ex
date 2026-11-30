defmodule Oneiroi.Janus.Steps.Screening do
  @moduledoc """
  Screening's start (janus#13, #57), declared (janus#76): her finished
  preparation (the pool said done, her set closed, C0 frozen) wakes her
  to start screening, from whichever finishes last; dropped if a step
  reopens or screening starts before it runs (janus#56); and her choice
  to screen again after a no wakes her the same way (janus#78).
  """
  @behaviour Oneiroi.Janus.Step

  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Step
  alias Oneiroi.Janus.Step.Wake

  @impl true
  def step do
    %Step{
      key: :screening,
      open?: &(&1.state == "screening"),
      wakes: [
        # The witness, 2026-11-28: "once all of the prep stages are
        # finished she needs an explicit wake to fire to kick off the
        # screening step".
        %Wake{
          name: :screening_turn,
          on: {:after, :prepared},
          to: &if(prepared?(&1.row), do: [&1.id], else: []),
          tag: "screen",
          note: fn _ctx -> screening_turn() end,
          stands: fn row, _for -> prepared?(row) end
        },
        # Screen again (janus#21, #78; the witness, 2026-11-30: "lets make
        # sure 'screen again' works for that use case"): her choice puts
        # her prepared succession back before screening, and the same
        # wake tells her starting it is hers, standing until she does.
        %Wake{
          name: :screen_again,
          on: {:event, Events.NextChosen},
          to: &if(&1.event.choice == "screen" and prepared?(&1.row), do: [&1.id], else: []),
          tag: "screen",
          note: fn _ctx -> screening_turn() end,
          stands: fn row, _for -> prepared?(row) end
        }
      ],
      stage: %{
        words: fn
          %{state: "screening"} -> {"screening", "screening: the runs are being answered"}
          _row -> nil
        end
      }
    }
  end

  # Her preparation finished (janus#57): forked, the pool said done, her
  # set closed and C0 frozen. Back before a second screening (janus#78),
  # the first's start stands for the pool's word: she screened the pool
  # as it was, said done or not, and the pool's step does not reopen.
  defp prepared?(%{state: "forked"} = row),
    do:
      (not is_nil(row.pool_done_at) or not is_nil(row.screening_started_at)) and
        not is_nil(row.questions_done_at) and not is_nil(row.c0_frozen_at)

  defp prepared?(_row), do: false

  defp screening_turn,
    do:
      "Step: screening. Your preparation is finished: your pool is done, your question set closed and C0 frozen. Screening is next, and starting it is yours: succession_screen with your note runs every model in your pool on every question, and your own model on each as your baseline, each once on the copy of you, in a thread of its own. From its start everything prepared is final: no question, C0 or pool change, no reopen. If anything should change first, succession_question reopen or succession_c0 unfreeze (each with your note) opens it again, and your packet stays yours to revise in its sealed thread until then. succession_status reads where it stands."
end
