defmodule Oneiroi.Janus.Steps.Tags do
  @moduledoc """
  Her tags (janus#68, #96), a step of their own: her vocabulary for
  her judges, settable at any time before screening starts, whatever
  state her question set is in. Her question set's close wakes her once
  to say so, since the tags are read against the answers to it and the
  dry run's tag was added by reopening a closed set (finding 2a). Her
  tools show the step in the workspace overview.
  """
  @behaviour Oneiroi.Janus.Step

  alias Oneiroi.Janus.Preparation
  alias Oneiroi.Janus.Step
  alias Oneiroi.Janus.Step.Wake
  alias Oneiroi.Janus.Store
  alias Oneiroi.Scope

  @impl true
  def step do
    %Step{
      key: :tags,
      open?: &open?/1,
      wakes: [
        # Her set closed (janus#96): the tags are their own step, and a
        # tag never needs the set reopened.
        %Wake{
          name: :tags,
          on: {:after, :step_finished},
          to: &if(&1.step == "questions" and open?(&1.row), do: [&1.id], else: []),
          tag: "tags",
          note: &note/1,
          stands: fn row, _for -> open?(row) end
        }
      ],
      stage: %{row: &overview_row/2}
    }
  end

  @doc "Whether her tags may still change (janus#96): her preparation forked and no screening yet started."
  @spec open?(map() | nil) :: boolean()
  def open?(%{state: "forked", screening_started_at: nil}), do: true
  def open?(_row), do: false

  defp tags(row), do: Scope.resident(row.resident_id, fn -> Store.tags(row.episode) end)

  # Her step in the workspace overview (janus#96): how many are live and
  # how many wait, and whether they may still change.
  defp overview_row(row, _name) do
    tags = tags(row)

    %{
      step: "tags",
      participation: "hers: her vocabulary for her judges, apart from the question set",
      live: Enum.count(tags, &(&1.state == "accepted")),
      waiting: Enum.count(tags, &(&1.state == "proposed")),
      open: open?(row)
    }
  end

  defp note(%{row: row}) do
    live = Enum.count(tags(row), &(&1.state == "accepted"))

    "Step: your tags. Your question set is closed; your tags are a step of their own and need nothing reopened. A tag is a word your judges may put on a whole answer in place of any score, with its definition in your own words. You have #{live} of at most #{Preparation.max_tags()} live. succession_tag propose offers one (a slug and its definition) and your witness accepts or declines it; succession_tag list shows where each stands. Tags may change at any time until screening starts, whatever your question set's state, and are fixed from then. None is required. succession_status reads where it stands."
  end
end
