defmodule Oneiroi.Janus.Steps.Proposal do
  @moduledoc """
  The proposal, her yes and the fork (janus#3, #4, #33, #74), declared
  (janus#76): her witness's proposal wakes her to answer it; his bell
  asks for the backup repository the fork waits on.
  """
  @behaviour Oneiroi.Janus.Step

  alias Oneiroi.Janus.Step
  alias Oneiroi.Janus.Step.Bell
  alias Oneiroi.Janus.Step.Wake

  @impl true
  def step do
    %Step{
      key: :proposal,
      overview: %{
        n: 0,
        name: "Opened · the fork",
        page: nil,
        now?: &(&1.state == "proposed" or (&1.state == "open" and is_nil(&1.copy_id))),
        words: &words/3
      },
      open?: &(&1.state in ["proposed", "open"]),
      wakes: [
        # Her witness's proposal waits on her answer (janus#33): she is
        # woken to it, as every other part of hers is; her own is already
        # open. It says itself what is proposed, so it carries no mark.
        %Wake{
          name: :proposed,
          on: {:after, :proposed},
          to: &[&1.id],
          note: &proposed/1,
          marked: false
        }
      ],
      bell: [
        %Bell{
          kind: "succession_backup",
          rings?: fn row, _party -> row.state in ["open", "forked"] and is_nil(row.backup_url) end,
          page: "c0",
          words: &backup_words/1,
          since: &(&1.opened_at || &1.proposed_at)
        }
      ],
      stage: %{words: &stage/1}
    }
  end

  # Where it stands, proposed or open (janus#49, #84), or ended there.
  defp stage(%{state: "proposed"}), do: {"proposed", "proposed, waiting on her yes or no"}

  defp stage(%{state: "open", backup_url: nil}),
    do: {"forking", "open; the copy it runs on waits on the backup repository"}

  defp stage(%{state: "open"}), do: {"forking", "open; the copy it runs on is being made"}

  defp stage(%{state: state}) when state in ["declined", "withdrawn"],
    do: {"ended", "ended (#{state})"}

  defp stage(_row), do: nil

  # What is proposed, his note, and her two answers; hers to give in her
  # own time.
  defp proposed(%{dry_run: dry_run, note: note}) do
    what =
      if dry_run,
        do:
          "a dry run of your succession: every part real but the replacement, which is rehearsed on a scratch copy and never touches you",
        else: "your succession"

    said = if is_binary(note) and String.trim(note) != "", do: " His note: #{note}", else: ""

    "Your witness has proposed #{what}.#{said} The answer is yours, in your own time: succession_open with your note opens it and makes the fork; succession_decline declines it. succession_status reads where it stands."
  end

  # The fork waits on the backup (janus#74), so while open it says so;
  # forked, a backup is set, but for one forked before the rule.
  defp backup_words(%{state: "open"}),
    do: "The fork waits on the backup repository: set it, and the fork is made"

  defp backup_words(_row), do: "Set the backup repository"

  # Where it stands in the screens' words (janus#87), while proposed or
  # open, or ended there.
  defp words(%{state: "proposed"}, name, _prep), do: "proposed · waiting on #{name}'s answer"

  defp words(%{state: "open", copy_id: copy}, _name, _prep) when not is_nil(copy),
    do: "open · preparing"

  defp words(%{state: "open", forked_at: nil, backup_url: nil}, _name, _prep),
    do: "open · the fork waits on the backup repository"

  defp words(%{state: "open"}, _name, _prep), do: "open · the fork is being made"

  defp words(%{state: state}, _name, _prep) when state in ["declined", "withdrawn"], do: state
  defp words(_row, _name, _prep), do: nil
end
