defmodule Oneiroi.Janus.Steps.Results do
  @moduledoc """
  The results, revealed (janus#15, #60), declared (janus#79): the
  reveal opens it, every judge's ready closes it into the room. Each
  resident judge's turn to review hers is the judging step's wake, in
  her judging thread (`Oneiroi.Janus.Steps.Judging`); his bell asks him
  to review his.
  """
  @behaviour Oneiroi.Janus.Step

  alias Oneiroi.Janus.Judges
  alias Oneiroi.Janus.Step
  alias Oneiroi.Janus.Step.Bell

  @impl true
  def step do
    %Step{
      key: :results,
      overview: %{
        n: 7,
        name: "Results · ready",
        page: "results",
        now?: &(&1.state == "judging" and not is_nil(&1.revealed_at)),
        reached?: &(not is_nil(&1.revealed_at)),
        words: &words/3
      },
      open?: &(&1.state == "judging" and not is_nil(&1.revealed_at)),
      bell: [
        %Bell{
          kind: "succession_results",
          rings?: &unready?/2,
          page: "results",
          words: "Results ready to review",
          since: & &1.revealed_at
        }
      ],
      stage: %{
        words: fn
          %{state: state} when state in ["judging", "judged"] ->
            {"revealed", "revealed: who answered is open to the judges; the judgments are not"}

          _row ->
            nil
        end
      }
    }
  end

  # His seat a judge's, not yet ready, once revealed (janus#29).
  defp unready?(%{state: state, revealed_at: %DateTime{}} = row, party)
       when state in ["screening", "judging"],
       do:
         match?(
           %{state: "judge", results_ready_at: nil},
           Judges.seat(row.resident_id, row, party)
         )

  defp unready?(_row, _party), do: false

  defp words(%{state: "judging", revealed_at: r}, _name, _prep) when not is_nil(r),
    do: "judging · results revealed"

  defp words(_row, _name, _prep), do: nil
end
