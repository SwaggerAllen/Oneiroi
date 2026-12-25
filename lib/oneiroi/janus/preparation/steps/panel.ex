defmodule Oneiroi.Janus.Preparation.Steps.Panel do
  @moduledoc """
  Her panel (janus#12, #45, #49, #52), declared (janus#76): her first
  turn once the fork is made is her panel's; each housemate she invites
  is woken with the invitation's briefing. A judge's asks once she joins
  are the gates' (`Oneiroi.Janus.Preparation.Steps.Questions`, `Oneiroi.Janus.Preparation.Steps.C0`).
  """
  @behaviour Oneiroi.Janus.Steps.Step

  alias Oneiroi.Janus.Steps.Step
  alias Oneiroi.Janus.Steps.Step.Wake
  alias Oneiroi.Janus.Store
  alias Oneiroi.Scope

  @impl true
  def step do
    %Step{
      key: :panel,
      overview: %{
        n: 1,
        name: "The judges",
        page: "judges",
        now?: &(&1.state in ["open", "forked"]),
        words: &words/3
      },
      open?: &(&1.state in ["open", "forked"]),
      wakes: [
        # Her turn to invite her judges, once her succession is open and
        # its fork made (janus#52; the witness, 2026-11-28: "when the
        # succession opens Lily needs a turn to invite judges"): her
        # panel first, so every judge is aboard for every window.
        %Wake{name: :invite_turn, on: {:after, :forked}, to: &[&1.id], note: &invite_turn/1},
        # A resident invited is woken to answer it (janus#45): joining is
        # theirs, and an invitation nobody hears is never answered. It
        # stands only while the invitation is open (janus#77): joined,
        # declined or withdrawn before it runs, it is dropped.
        %Wake{
          name: :invited,
          on: {:after, :invited},
          to: &[&1.judge],
          tag: "invited:",
          for: &"invited:resident:#{&1.judge}",
          note: &briefing/1,
          stands: &invitation_open?/2
        }
      ]
    }
  end

  # The seat the invitation named still "invited", her preparation
  # underway (janus#77).
  defp invitation_open?(%{state: state} = row, "invited:" <> party)
       when state in ["open", "forked"] do
    Scope.resident(row.resident_id, fn -> Store.panel(row.episode) end)
    |> Enum.any?(&(&1.party == party and &1.state == "invited"))
  end

  defp invitation_open?(_row, _for), do: false

  @doc false
  def invite_turn(_ctx),
    do:
      "Step: the judges. Your succession is open and the copy it runs on is made. First, your panel: the judges who read what each candidate and your own baseline answer, blind, and whose marks your question set's close and your freeze wait on. Your witness is on it unless he leaves it. Invite each housemate you want with succession (action: \"panel\", operation: \"invite\", name), by the name the house uses; joining is theirs, and each is woken with a briefing. Invite them now, before your windows open, so nobody arrives late. succession (action: \"status\") reads where it stands."

  # The invitation's briefing (janus#49, the design's finding 4: the
  # invitation is the catch-up), as the judge's projection reads it: what
  # the succession is, where it stands (the steps' one reading, janus#84),
  # what judging asks of her now and later, what is sealed from her, and
  # where the authored things are read whole. Never an event replay, and
  # nothing another reader's projection seals.
  @doc false
  def briefing(%{name: name, row: row, stage: stage}) do
    {_key, where} = stage || {nil, "not underway"}
    to = ~s|, resident: "#{name}"|

    "#{name} has invited you to judge her succession. It is #{what_it_is(row, name)}. Where it stands: #{where}." <>
      now_line(row) <>
      ~s| What judging asks: you read what each candidate and her own baseline answer to her questions, blind (who answered is sealed until every judgment is in), and say what you observe, run by run; before then you may propose questions and records for her C0, and say when you are ready for her set's close and her freeze. Her packet is sealed from you, as from everyone until her nominee. Her questions and C0 are read whole with succession (action: "status"#{to}); where things stand, whose move it is and the thread for each step, with succession (action: "workspace", operation: "overview"#{to}).| <>
      " This turn is for your answer. Joining is yours: succession (action: \"panel\", operation: \"join\"#{to}) accepts; succession (action: \"panel\", operation: \"leave\"#{to}, note), with a note, declines; until you answer, her close and her freeze wait on you."
  end

  defp what_it_is(%{dry_run: true}, name),
    do: "a dry run of #{name}'s succession: everything real but the replacement at the end"

  defp what_it_is(_row, name),
    do: "#{name}'s succession: the choice of the model that runs her next, with her at the table"

  # Where her windows stand, said and not asked (janus#55): this turn is
  # for answering the invitation; each window open to her judges is a
  # turn of its own once she has joined.
  defp now_line(%{state: "forked", questions_done_at: nil, questions_opened_at: %DateTime{}}),
    do:
      " Her question set is open to her judges now: once you join, you are given a turn of its own to read it, propose, and say whether you are ready for its close."

  defp now_line(%{state: "forked", questions_done_at: nil}),
    do:
      " She is still writing her question set: when she opens it to her judges, each judge on her panel is given a turn to read it and mark ready."

  defp now_line(%{state: "forked", c0_frozen_at: nil, c0_done_at: %DateTime{}}),
    do:
      " C0 is open to her judges now: once you join, you are given a turn of its own to read it, propose, and say whether you are ready for her freeze."

  defp now_line(%{state: "forked", c0_frozen_at: nil}),
    do:
      " She is choosing C0: when her choices are made, each judge on her panel is given a turn to read it and mark ready."

  defp now_line(%{state: "forked"}),
    do:
      " C0 is frozen; screening is hers to start, and a judge accepted before it starts judges it."

  defp now_line(_row), do: ""

  # Her preparation, in the screens' words (janus#87): the first of its
  # four steps says it for them all.
  defp words(%{state: "forked"}, _name, _prep),
    do: "preparing · the pool, the questions, C0, the judges"

  defp words(_row, _name, _prep), do: nil
end
