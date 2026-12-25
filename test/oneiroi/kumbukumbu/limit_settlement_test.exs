defmodule Oneiroi.Kumbukumbu.LimitSettlementTest do
  @moduledoc """
  The primary's usage limit is settled per turn from the local attempt
  record, the same in any arrival order (kumbukumbu#171): pending until
  the terminal and every line it counts are in, then `limit` exactly when
  the last root attempt failed with an error the recorded fixture
  matches, reported once a turn (examples 25, 27, 31, 32, 35, 36).

  The Codex fixture's patterns are provisional, written from Codex's
  error as its source describes it until a real limit run records the
  text, so these tests give the session a runtime of their own whose
  fixture is put in the matcher's cache, never the Codex file.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Conversation.LimitMatcher

  @limit "You've hit your usage limit. Try again at 2026-12-13T20:00:00Z."

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    me = Actor.new(:resident, resident.id)

    {:ok, _token} =
      Oneiroi.AgathosDaimon.register_adapter(
        resident.id,
        "coder-codex",
        "brain",
        Actor.new(:witness, witness.id)
      )

    runtime = "limit-test-#{System.unique_integer([:positive])}"

    :persistent_term.put(
      {LimitMatcher, runtime},
      {:ok,
       %{
         "patterns" => [
           %{
             "regex" => "usage limit\\. Try again at (?<reset>\\S+?)\\.?$",
             "reset_capture" => "reset"
           }
         ]
       }}
    )

    on_exit(fn -> :persistent_term.erase({LimitMatcher, runtime}) end)

    {:ok, key} =
      Kumbukumbu.open_adapter(resident.id, "coder-codex", [witness.id], me,
        label: "lily-code",
        runtime: runtime
      )

    ref = Kumbukumbu.turn_ref()
    {:ok, _} = Kumbukumbu.start_turn(resident.id, key, ref, me, %{runtime_turn_id: "T"})
    {:ok, id: resident.id, key: key, me: me, ref: ref}
  end

  defp lines(ctx, lines, terminal \\ nil),
    do: Kumbukumbu.record_attempts(ctx.id, ctx.key, "T", lines, terminal, ctx.me)

  defp failed(seq, error \\ @limit, agent \\ nil),
    do: %{seq: seq, status: "failed", error: error, agent_id: agent}

  defp ok(seq, agent \\ nil), do: %{seq: seq, status: "completed", error: nil, agent_id: agent}

  defp reports(ctx) do
    {:ok, events} =
      Oneiroi.EventStore.read_stream_forward("conversation-#{ctx.id}-#{ctx.key}", 0, 1_000)

    events
    |> Enum.map(& &1.data)
    |> Enum.filter(&match?(%Kumbukumbu.Events.LimitReported{}, &1))
  end

  test "order A: the terminal first reads pending, and the late line settles one limit", ctx do
    assert {:ok, %{settlement: "pending", verdict: nil}} =
             lines(ctx, [ok(1)], %{kind: "stop", n: 2})

    assert Kumbukumbu.settlement_pending?(ctx.id, ctx.key)
    assert [] = reports(ctx)

    assert {:ok, %{settlement: "settled", verdict: "limit"}} = lines(ctx, [failed(2)])
    refute Kumbukumbu.settlement_pending?(ctx.id, ctx.key)

    assert [%{runtime_turn_id: "T", turn_ref: ref, reset: reset, error: @limit}] = reports(ctx)
    assert ref == ctx.ref
    assert DateTime.compare(reset, ~U[2026-12-13 20:00:00Z]) == :eq

    # The terminal closed the turn it names.
    refute Kumbukumbu.turn_open?(ctx.id, ctx.key, ctx.ref)
  end

  test "order B and duplicates: one LimitReported however often each line arrives", ctx do
    assert {:ok, %{settlement: "pending"}} = lines(ctx, [ok(1), failed(2)])
    assert {:ok, %{settlement: "pending"}} = lines(ctx, [ok(1), failed(2)])
    assert {:ok, %{verdict: "limit"}} = lines(ctx, [], %{kind: "stop", n: 2})
    assert {:ok, %{verdict: "limit"}} = lines(ctx, [ok(1), failed(2)], %{kind: "stop", n: 2})
    assert [_one] = reports(ctx)
  end

  test "a count not yet met stays pending and blocks nothing until the last line", ctx do
    assert {:ok, %{settlement: "pending"}} = lines(ctx, [ok(1), failed(3)], %{kind: "stop", n: 3})
    assert [] = reports(ctx)
    assert {:ok, %{settlement: "settled", verdict: "limit"}} = lines(ctx, [ok(2)])
  end

  test "a failed attempt followed by a completed retry is no limit", ctx do
    assert {:ok, %{verdict: "none"}} = lines(ctx, [failed(1), ok(2)], %{kind: "stop", n: 2})
    assert [] = reports(ctx)
  end

  test "a subagent's failure never settles a limit alone, and is kept on the turn", ctx do
    assert {:ok, %{verdict: "none"}} =
             lines(ctx, [ok(1), failed(2, @limit, "sub-1")], %{kind: "stop", n: 2})

    assert [] = reports(ctx)
    assert [_, %{agent_id: "sub-1", status: "failed"}] = Kumbukumbu.attempts(ctx.id, ctx.key, "T")
  end

  test "every attempt completed is an ordinary turn, whatever the reply says", ctx do
    assert {:ok, %{verdict: "none"}} = lines(ctx, [ok(1), ok(2)], %{kind: "stop", n: 2})
    assert [] = reports(ctx)
  end

  test "an error the fixture does not match is no limit", ctx do
    assert {:ok, %{verdict: "none"}} =
             lines(ctx, [failed(1, "connection reset")], %{kind: "interrupt", n: 1})

    assert [] = reports(ctx)
  end

  test "malformed lines and terminals are refused by name", ctx do
    assert {:error, %{kind: :kumbukumbu_attempt_invalid}} =
             lines(ctx, [%{seq: 0, status: "failed"}])

    assert {:error, %{kind: :kumbukumbu_attempt_invalid}} = lines(ctx, [%{seq: 1, status: "odd"}])
    assert {:error, %{kind: :kumbukumbu_attempt_invalid}} = lines(ctx, [], %{kind: "x", n: 1})
  end

  # Provisional until a real run records Codex's limit (kumbukumbu#171):
  # its message, its error type with or without a reset in Unix seconds,
  # and nothing else.
  test "the Codex fixture's provisional patterns read Codex's limit, its reset when given, and nothing else" do
    assert {:ok, %{"runtime" => "codex", "recorded_at" => nil, "source" => source}} =
             LimitMatcher.fixture("codex")

    assert source =~ "provisional, unobserved"

    assert {:limit, nil} =
             LimitMatcher.match(
               "codex",
               "You've hit your usage limit. Upgrade to Pro or try again in 2 days 3 hours."
             )

    assert {:limit, ~U[2025-12-13 20:00:00Z]} =
             LimitMatcher.match(
               "codex",
               ~s({"error":{"type":"usage_limit_reached","message":"x","resets_at":1765656000}})
             )

    assert {:limit, nil} =
             LimitMatcher.match("codex", ~s({"error":{"type":"usage_limit_reached"}}))

    assert :none = LimitMatcher.match("codex", "stream disconnected before completion")
    assert :none = LimitMatcher.match("codex", "rate limit exceeded; retrying")
    assert :none = LimitMatcher.match("codex", nil)
  end

  test "a pattern's reset is an ISO instant or Unix seconds, and none without a capture" do
    assert {:limit, ~U[2026-12-13 20:00:00Z]} =
             LimitMatcher.match_with([{"at (?<r>\\S+)$", "r"}], "at 2026-12-13T20:00:00Z")

    assert {:limit, ~U[1970-01-01 00:01:40Z]} =
             LimitMatcher.match_with([{"at (?<r>\\d+)", "r"}], "at 100")

    assert {:limit, nil} = LimitMatcher.match_with([{"limit", nil}], "limit reached")
    assert :none = LimitMatcher.match_with([{"limit", nil}], "fine")
    assert :none = LimitMatcher.match_with([{"limit", nil}], nil)
  end

  # The kit settles a secondary's limit locally against its own copy
  # (dioscuri#17), so the platform and the kit read one fixture.
  test "the kit's copy of the Codex fixture is the platform's, byte for byte" do
    root = Path.expand("../../..", __DIR__)

    assert File.read!(Path.join(root, "priv/fixtures/limits/codex.json")) ==
             File.read!(Path.join(root, "sdk/coder/limits/codex.json"))
  end
end
