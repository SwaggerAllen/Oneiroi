defmodule Oneiroi.Janus.Preparation.Steps.Tags do
  @moduledoc """
  Her tags (janus#68, #96), a step of their own: her vocabulary for
  her judges, settable at any time before screening starts, whatever
  state her question set is in. The first of her picks done and her set
  closed wakes her once to say so (janus#101): in a real run her picks
  are done first and her set closes only once every judge is ready, so
  a wake on the close alone came after the judges, the tags open all
  the while. Her tools show the step in the workspace overview.
  """
  @behaviour Oneiroi.Janus.Steps.Step

  alias Oneiroi.Janus.Preparation.Rules
  alias Oneiroi.Janus.Steps.Step
  alias Oneiroi.Janus.Steps.Step.Wake
  alias Oneiroi.Janus.Store
  alias Oneiroi.Scope

  @impl true
  def step do
    %Step{
      key: :tags,
      open?: &open?/1,
      wakes: [
        # The first of her picks done and her set closed (janus#96,
        # #101): the tags are their own step, open now, and a tag never
        # needs the set reopened.
        %Wake{
          name: :tags,
          on: {:after, :step_finished},
          to: &if(first_done?(&1.step, &1.row) and open?(&1.row), do: [&1.id], else: []),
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

  # The first of the two to finish (janus#101): her picks while her set
  # is open, or her set while her picks are not yet said done (janus#57:
  # the pool may be the last).
  defp first_done?("pool", %{questions_done_at: nil}), do: true
  defp first_done?("questions", %{pool_done_at: nil}), do: true
  defp first_done?(_step, _row), do: false

  defp tags(row), do: Scope.resident(row.resident_id, fn -> Store.tags(row.episode) end)

  # Her step in the workspace overview (janus#96): how many are live,
  # and whether they may still change.
  defp overview_row(row, _name) do
    tags = tags(row)

    %{
      step: "tags",
      participation: "hers: her vocabulary for her judges, apart from the question set",
      live: Enum.count(tags, &(&1.state == "accepted")),
      open: open?(row)
    }
  end

  @doc false
  def note(%{row: row}) do
    live = Enum.count(tags(row), &(&1.state == "accepted"))

    "Step: your tags. Your tags are a step of their own, open now whatever your question set's state (being written, with your judges, closed), and a tag never needs the set reopened. A tag is a word your judges may put on a whole answer in place of any score, with its definition in your own words. You have #{live} of at most #{Rules.max_tags()} live. They are your own vocabulary and need no one's sign-off: succession (action: \"tag\", operation: \"set\", slug, definition) makes one live at once (a slug and its definition), retire takes one out; succession (action: \"tag\", operation: \"list\") shows where each stands. Tags may change at any time until screening starts, and are fixed from then. None is required. succession (action: \"status\") reads where it stands."
  end
end
