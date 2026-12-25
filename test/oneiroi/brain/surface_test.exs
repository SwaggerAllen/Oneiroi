defmodule Oneiroi.Brain.SurfaceTest do
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock.Fake, as: Clock
  alias Oneiroi.Brain.Tools.Selections
  alias Oneiroi.Brain.Tools.Surface
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu

  @day 86_400
  @week 7 * @day
  @pair ["bookmark", "journal"]

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:resident, resident.id)
    witness_actor = Actor.new(:witness, witness.id)

    {:ok, agreement} =
      AgathosDaimon.propose_contract(
        resident.id,
        %{"solo_sessions_private" => true},
        "Solo sessions are private.",
        "fixture",
        witness_actor
      )

    :ok = AgathosDaimon.agree_contract(resident.id, agreement, "yes", actor)

    {:ok, key} =
      Kumbukumbu.open_session(resident.id, "free_time", "brain", [witness.id], actor,
        private: true
      )

    %{
      id: resident.id,
      witness: witness_actor,
      turn: %{
        resident: actor,
        resident_id: resident.id,
        session_key: key,
        turn_ref: "opens",
        surface_kind: :free_time
      }
    }
  end

  test "five pair turns out of five hundred fall below the pooled share", ctx do
    consent = enable_co_use(ctx)
    count_turns(ctx, consent, 250, [])
    Clock.advance(@week)
    count_turns(ctx, consent, 245, [])
    count_turns(ctx, consent, 5, @pair)

    rows = Surface.execute("co_use_read", %{}, ctx.turn)
    assert Enum.sum(for %{turns: turns} <- rows, do: turns) == 500
    assert [%{count: 5}] = Enum.filter(rows, &Map.has_key?(&1, :count))
    assert [] == Surface.execute("proposals", %{}, ctx.turn)
  end

  test "one pair turn out of four falls below the pooled count floor", ctx do
    consent = enable_co_use(ctx)
    count_turns(ctx, consent, 3, [])
    Clock.advance(@week)
    count_turns(ctx, consent, 1, @pair)

    rows = Surface.execute("co_use_read", %{}, ctx.turn)
    assert Enum.sum(for %{turns: turns} <- rows, do: turns) == 4
    assert [%{count: 1}] = Enum.filter(rows, &Map.has_key?(&1, :count))
    assert [] == Surface.execute("proposals", %{}, ctx.turn)
  end

  test "four pair turns in the earlier week qualify across both weeks", ctx do
    consent = enable_co_use(ctx)
    # Keep the pair below the threshold when its week is first pooled with the prior week.
    count_turns(ctx, consent, 21, [])
    Clock.advance(@week)
    count_turns(ctx, consent, 6, [])
    count_turns(ctx, consent, 4, @pair)
    assert [] == Surface.execute("proposals", %{}, ctx.turn)

    Clock.advance(@week)
    count_turns(ctx, consent, 5, [])

    assert [%{"pair" => @pair, "weeks" => ["2026-11-02", "2026-11-09"]}] =
             Surface.execute("proposals", %{}, ctx.turn)
  end

  test "a pair qualifies with no turns of its kind in the preceding week", ctx do
    consent = enable_co_use(ctx)
    count_turns(ctx, consent, 3, @pair)

    assert [%{"pair" => @pair, "weeks" => ["2026-10-19", "2026-10-26"]}] =
             Surface.execute("proposals", %{}, ctx.turn)
  end

  test "a decline stays quiet for thirty days and fresh weeks qualify afterward", ctx do
    consent = enable_co_use(ctx)
    count_turns(ctx, consent, 1, @pair)
    Clock.advance(@week)
    count_turns(ctx, consent, 2, @pair)

    assert %{"after" => %{"status" => "declined"}} =
             Surface.execute("decline", %{"proposal" => 1}, ctx.turn)

    Clock.advance(22 * @day)
    count_turns(ctx, consent, 1, @pair)
    Clock.advance(@week)
    count_turns(ctx, consent, 2, @pair)

    assert [%{"number" => 1, "status" => "declined"}] =
             Surface.execute("proposals", %{}, ctx.turn)

    Clock.advance(@day)
    count_turns(ctx, consent, 1, @pair)

    assert [
             %{
               "number" => 2,
               "status" => "open",
               "pair" => @pair,
               "weeks" => ["2026-11-23", "2026-11-30"]
             },
             %{"number" => 1, "status" => "declined"}
           ] = Surface.execute("proposals", %{}, ctx.turn)
  end

  test "unclassified expands only the resident's core", ctx do
    assert {:error, %{site: :brain_surface_unclassified_override}} =
             Surface.execute(
               "set_kind",
               %{"kind" => "unclassified", "families" => ["letter"]},
               ctx.turn
             )

    assert Selections.expanded(:unclassified, %{
             surface: %{additions: ["household"]},
             surface_state: %{
               "core" => ["journal"],
               "overrides" => %{"unclassified" => ["letter"]}
             }
           }) == ["journal"]
  end

  test "counts each consented final turn once and never exposes counts through a proposal", ctx do
    assert %{"after" => true} = Surface.execute("co_use", %{"on" => true}, ctx.turn)
    consent = Surface.turn_open(ctx.id)
    assert is_integer(consent)

    first = Clock.advance(1)
    count(ctx, "first", consent, first)
    count(ctx, "first", consent, first)
    second = Clock.advance(7 * 86_400)
    count(ctx, "second", consent, second)
    count(ctx, "third", consent, second)

    assert [%{"pair" => ["bookmark", "journal"], "status" => "open"} = proposal] =
             Surface.execute("proposals", %{}, ctx.turn)

    refute Map.has_key?(proposal, "count")
    refute Map.has_key?(proposal, "share")

    rows = Surface.execute("co_use_read", %{}, ctx.turn)
    assert Enum.sum(for %{turns: turns} <- rows, do: turns) == 3
    assert Enum.sum(for %{count: count} <- rows, do: count) == 3

    assert {:error, message} =
             Surface.execute("co_use_read", %{}, %{ctx.turn | surface_kind: :runner})

    assert message.kind == :brain_surface_private_required
    assert message.details[:words] =~ "private solo"

    nested = Map.put(ctx.turn, :surface, %{kind: :runner})
    assert {:error, _} = Surface.execute("co_use_read", %{}, nested)
    assert {:error, _} = Surface.execute("co_use", %{"on" => false}, nested)

    assert %{"after" => false} = Surface.execute("co_use", %{"on" => false}, ctx.turn)
    assert [] == Surface.execute("co_use_read", %{}, ctx.turn)
    assert [%{"status" => "withdrawn"}] = Surface.execute("proposals", %{}, ctx.turn)

    assert %{"after" => true} = Surface.execute("co_use", %{"on" => true}, ctx.turn)
    count(ctx, "late", consent, Clock.advance(1))
    assert [] == Surface.execute("co_use_read", %{}, ctx.turn)
  end

  test "stand-alone and witness writes refuse, and an in-force change removes private eligibility",
       ctx do
    assert {:error, _} =
             Surface.execute("co_use", %{"on" => true}, %{ctx.turn | resident: ctx.witness})

    assert {:error, _} =
             Surface.execute("co_use", %{"on" => true}, %{ctx.turn | surface_kind: :runner})

    assert [] == Surface.execute("co_use_read", %{}, ctx.turn)

    {:ok, agreement} =
      AgathosDaimon.propose_contract(
        ctx.id,
        %{"solo_sessions_private" => false},
        "Solo words open.",
        "fixture",
        ctx.witness
      )

    :ok = AgathosDaimon.agree_contract(ctx.id, agreement, "yes", ctx.turn.resident)

    assert {:error, message} = Surface.execute("co_use_read", %{}, ctx.turn)
    assert message.kind == :brain_surface_private_required
    assert message.details[:words] =~ "private solo"
  end

  test "renaming keeps selection provenance and a collision refuses without an event", ctx do
    assert %{"number" => 1, "after" => %{"provenance" => provenance}} =
             Surface.execute("define", %{"name" => "old", "families" => ["bookmark"]}, ctx.turn)

    assert %{"number" => 2} =
             Surface.execute("define", %{"name" => "taken", "families" => []}, ctx.turn)

    assert {:error, _} =
             Surface.execute(
               "define",
               %{"name" => "taken", "families" => [], "previous_name" => "old"},
               ctx.turn
             )

    assert %{"number" => 3, "after" => %{"name" => "new", "provenance" => ^provenance}} =
             Surface.execute(
               "define",
               %{"name" => "new", "families" => ["journal"], "previous_name" => "old"},
               ctx.turn
             )
  end

  test "the resident's first core answer seeds only her own saved settings", ctx do
    assert Surface.settings(ctx.id)["core"] == nil

    assert %{"after" => ["journal", "letter"]} =
             Surface.execute("set_core", %{"families" => ["journal", "letter"]}, ctx.turn)

    assert %{"core" => ["journal", "letter"], "core_origin" => "resident_answer"} =
             Surface.execute("read", %{}, ctx.turn)
  end

  defp enable_co_use(ctx) do
    assert %{"after" => true} = Surface.execute("co_use", %{"on" => true}, ctx.turn)
    Clock.advance(1)
    Surface.turn_open(ctx.id)
  end

  defp count_turns(ctx, consent, total, families) do
    Enum.each(1..total, fn _ ->
      now = Clock.advance(1)
      count(ctx, DateTime.to_iso8601(now), consent, now, families)
    end)
  end

  defp count(ctx, marker, consent, now, families \\ ["journal", "bookmark", "journal"]) do
    :ok =
      Surface.turn_end(ctx.id, %{
        kind: :free_time,
        families: families,
        marker: marker,
        consent: consent,
        opened_at: now,
        ended_at: now,
        count?: true
      })
  end
end
