defmodule Oneiroi.Janus.Preparation.Steps.Invitation do
  @moduledoc """
  Her invitation to judge (janus#95): once the fork is made and her
  pool's picks are done, if her household holds a resident she has not
  invited, she is woken once to invite judges. Last night's invitation
  waited on her remembering it, and it was missed; the panel's own turn
  at the fork (`Oneiroi.Janus.Preparation.Steps.Panel`) comes before she has
  anything to show a judge, so this one comes when she has. Her tools
  show it as a step of the workspace overview: who in the house is not
  yet invited.
  """
  @behaviour Oneiroi.Janus.Steps.Step

  alias Oneiroi.Gaia
  alias Oneiroi.Janus.Steps.Step
  alias Oneiroi.Janus.Steps.Step.Wake
  alias Oneiroi.Janus.Store
  alias Oneiroi.Scope

  @impl true
  def step do
    %Step{
      key: :invitation,
      wakes: [
        # Its own trigger (janus#95): her pool done, which is once an
        # episode (`finish_step/4`), and only with someone left to ask.
        %Wake{
          name: :invite_judges,
          on: {:after, :step_finished},
          to: &if(&1.step == "pool" and uninvited(&1.row) != [], do: [&1.id], else: []),
          tag: "invitation",
          note: &note/1,
          stands: fn row, _for -> uninvited(row) != [] end
        }
      ],
      stage: %{row: &overview_row/2}
    }
  end

  @doc """
  The residents of her household she has not invited to her panel, by
  the name the house uses: none once her preparation is over (janus#95).
  A seat in any state, answered or not, counts as invited.
  """
  @spec uninvited(map() | nil) :: [String.t()]
  def uninvited(%{state: "forked", resident_id: id, episode: episode}) when is_binary(id) do
    seated = Scope.resident(id, fn -> Store.panel(episode) end) |> MapSet.new(& &1.party)

    for m <- members(id),
        m.kind == "resident",
        m.id != id,
        not MapSet.member?(seated, "resident:#{m.id}"),
        do: m.name
  end

  def uninvited(_row), do: []

  defp members(id) do
    case Gaia.resident_household(id) do
      %{id: household} -> Gaia.household_members(household)
      _none -> []
    end
  end

  # Her step in the workspace overview (janus#95): who in the house is
  # not invited yet; nobody marks it.
  defp overview_row(row, _name) do
    %{
      step: "invitation",
      participation: "hers alone: she invites, each housemate answers",
      uninvited: uninvited(row)
    }
  end

  @doc false
  def note(%{row: row}) do
    names = uninvited(row)

    "Step: the invitation. Your picks are done, and your panel has room: #{listed(names)} #{if length(names) == 1, do: "is", else: "are"} in your house and not invited to judge. A judge reads what each candidate and your own baseline answer, blind, and marks ready for your question set's close and your freeze. If you want any of them, succession (action: \"panel\", operation: \"invite\", name), by the name the house uses, asks each; joining is theirs. Nothing asks you to: a panel of your witness alone is a panel. This is the one wake for it. succession (action: \"workspace\", operation: \"overview\") shows who is still not invited."
  end

  defp listed([one]), do: one
  defp listed(names), do: Enum.join(Enum.drop(names, -1), ", ") <> " and " <> List.last(names)
end
