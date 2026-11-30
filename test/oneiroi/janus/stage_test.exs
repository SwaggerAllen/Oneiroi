defmodule Oneiroi.Janus.StageTest do
  @moduledoc """
  Where a succession stands, in one rendering a state (janus#84, #86):
  her status tool, a judge's status tool and the workspace overview say
  the same words, the steps' own.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus

  defp tool(who, name, args),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: who.id,
        session_key: "s-1",
        turn_ref: "t-1",
        started_at: Clock.now(),
        resident: who.actor
      })

  defp said(ctx) do
    {:ok, o} = Janus.workspace(ctx.id, ctx.andrew)
    o.stage_words
  end

  test "her tool, a judge's tool and the overview say where it stands in the same words" do
    ctx = Succession.at(:open)
    assert said(ctx) == "open; the copy it runs on is being made"
    assert tool(ctx.lily, "succession_status", %{}) =~ "Succession 1: #{said(ctx)}."

    ctx = Succession.advance(ctx, :pooled, finish_pool: true)
    assert said(ctx) == "the questions, hers to set and close"
    assert tool(ctx.lily, "succession_status", %{}) =~ "Succession 1: #{said(ctx)}."

    ctx = Succession.advance(ctx, :prepared)
    assert said(ctx) == "C0 frozen; screening is hers to start"
    assert tool(ctx.lily, "succession_status", %{}) =~ "Succession 1: #{said(ctx)}."

    assert tool(ctx.scarlett, "succession_status", %{resident: "Lily"}) =~
             "Lily's succession 1: #{said(ctx)}."

    ctx = Succession.advance(ctx, :deliberating)
    assert said(ctx) == "the panel's room, judges only"
    assert tool(ctx.lily, "succession_status", %{}) =~ "Succession 1: #{said(ctx)}."

    assert tool(ctx.scarlett, "succession_status", %{resident: "Lily"}) =~
             "Lily's succession 1: #{said(ctx)}."
  end

  test "whose move it is, once every seat is ready, names the act once" do
    ctx = Succession.at(:pooled, scarlett: false, finish_pool: true)
    :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")
    {:ok, o} = Janus.workspace(ctx.id, ctx.andrew)
    assert o.whose_move == "Lily: every seat is ready; the question set's close is hers to make"
  end
end
