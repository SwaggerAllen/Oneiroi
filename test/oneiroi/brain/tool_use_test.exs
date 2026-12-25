defmodule Oneiroi.Brain.ToolUseTest do
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Tools.ToolUse
  alias Oneiroi.Brain.Tools.ToolUseWorker
  alias Oneiroi.Fixtures
  alias Oneiroi.Scope

  setup do
    account = Fixtures.account!()
    %{id: id} = Fixtures.resident!(account)
    Fixtures.agreed!(id, account.id)

    turn = %{
      resident_id: id,
      resident: Actor.new(:resident, id),
      surface_kind: :free_time,
      model: "test/model",
      session_key: "private",
      turn_ref: "private",
      trace: []
    }

    {:ok, id: id, turn: turn}
  end

  defp call(turn, name, args, opts \\ []) do
    {words, _} = Tools.execute(name, Jason.encode!(args), turn, opts)
    words
  end

  defp counts(id, total) do
    rows =
      eventually(fn -> ToolUse.own(id, %{}) end, fn rows ->
        Enum.sum_by(rows, & &1.calls) >= total
      end)

    assert Enum.sum_by(rows, & &1.calls) == total
    rows
  end

  test "1, 9, 21, 27: the only stored fields, filtered self read and protective report content",
       ctx do
    call(ctx.turn, "journal", %{action: "read", day: "2000-01-01"})

    assert [
             %{
               period: "2026-10-26",
               family: "journal",
               action: "read",
               kind: "read",
               outcome: "done",
               turn_kind: "free_time",
               model: "test/model",
               calls: 1
             }
           ] = counts(ctx.id, 1)

    assert call(ctx.turn, "platform", %{action: "report_file", text: "private report"}) =~ "filed"
    call(ctx.turn, "journal", %{action: "help"})
    rows = counts(ctx.id, 3)

    assert Enum.any?(
             rows,
             &match?(
               %{family: "platform", action: "report_file", kind: "write", outcome: "done"},
               &1
             )
           )

    assert Enum.any?(
             rows,
             &match?(%{family: "journal", action: "help", kind: "read", outcome: "done"}, &1)
           )

    text =
      call(ctx.turn, "platform", %{
        action: "tool_use",
        family: "journal",
        tool_action: "read",
        since: "2026-10-20",
        until: "2026-10-26"
      })

    assert text =~ "journal read"
    refute text =~ "help"
    refute text =~ "report_file"

    assert Enum.any?(
             counts(ctx.id, 4),
             &match?(%{action: "tool_use", outcome: "done", turn_kind: "free_time"}, &1)
           )

    result = Scope.resident(ctx.id, fn -> Repo.query!("SELECT * FROM brain_tool_use") end)

    assert Enum.sort(result.columns) ==
             ~w(action calls family kind model monthly outcome period resident_id turn_kind)

    refute inspect(result.rows) =~ "private"
  end

  test "2, 3, 17, 20, 23: malformed identities, old names, invalid help, paging and structure",
       ctx do
    Tools.execute("document", "[", ctx.turn)
    call(ctx.turn, "bookmark", %{action: "ad"})
    call(ctx.turn, "bookmarks", %{action: "add"})
    call(%{ctx.turn | surface_kind: :oracle}, "arbitrary", %{}, mode: :oracle)
    assert call(ctx.turn, "bookmark_add", %{}) =~ "use bookmark"
    call(ctx.turn, "letter", %{action: "send"})
    call(ctx.turn, "journal", %{action: "help", extra: true})
    call(ctx.turn, "journal", %{action: "read", day: "2026-10-26", from: -1})
    call(ctx.turn, "absent", %{action: "help"})
    rows = counts(ctx.id, 9)
    assert Enum.all?(rows, &(&1.outcome == "malformed"))

    assert Enum.sort(for r <- rows, do: {r.family, r.action, r.kind, r.turn_kind}) ==
             Enum.sort(
               for {family, action} <- [
                     {"document", "unknown"},
                     {"bookmark", "unknown"},
                     {"unknown", "unknown"},
                     {"bookmark", "add"},
                     {"letter", "send"},
                     {"journal", "help"},
                     {"journal", "read"},
                     {"unknown", "help"}
                   ] do
                 {family, action, if(action in ["help", "read"], do: "read", else: "write"),
                  "free_time"}
               end ++ [{"unknown", "unknown", "write", "oracle"}]
             )
  end

  test "before dispatch only a registered family can supply a help selector", ctx do
    Tools.refused_before_execute(ctx.turn, "journal", "help")
    Tools.refused_before_execute(ctx.turn, "invented", "help")

    assert [
             %{family: "journal", action: "help", kind: "read", outcome: "refused"},
             %{family: "unknown", action: "unknown", kind: "write", outcome: "refused"}
           ] = counts(ctx.id, 2)
  end

  test "8, 10: safe, old safe, trial reads and writes do not reach the counters", ctx do
    assert ["contract_safe"] ==
             for(spec <- Tools.Runtime.specs(), not spec.counted, do: spec.name)

    call(ctx.turn, "contract", %{action: "safe", key: "wash", note: "pause"})
    call(ctx.turn, "contract", %{action: "safe"})
    call(ctx.turn, "contract_safe", %{})
    Tools.refused_before_execute(ctx.turn, "contract", "safe")
    assert call(ctx.turn, "platform", %{action: "tool_use"}, mode: :trial) =~ "trial"
    call(ctx.turn, "journal", %{action: "read", day: "2026-10-26"}, mode: :trial)
    call(ctx.turn, "bookmark", %{action: "add"}, mode: :trial)
    call(ctx.turn, "journal", %{action: "help"})
    assert [%{action: "help"}] = counts(ctx.id, 1)
  end

  test "a fork copy cannot read or count even outside trial mode", ctx do
    Scope.platform(fn ->
      Repo.query!("UPDATE agathos_daimon_resident SET fork_of = id WHERE id = $1", [
        Ecto.UUID.dump!(ctx.id)
      ])
    end)

    assert call(ctx.turn, "platform", %{action: "tool_use"}) =~ "fork copy"

    for mode <- [:run, :trial, :oracle],
        do: call(ctx.turn, "journal", %{action: "help"}, mode: mode)

    assert [] == ToolUse.own(ctx.id, %{})
  end

  test "13, 22, 28, 29: oracle reads and refusals, coder flag and runner surface", ctx do
    oracle = %{ctx.turn | surface_kind: :oracle}

    for _ <- 1..3,
        do: call(oracle, "journal", %{action: "read", day: "2026-10-26"}, mode: :oracle)

    call(oracle, "bookmark", %{action: "add"}, mode: :oracle)
    assert call(oracle, "platform", %{action: "tool_use"}, mode: :oracle) =~ "oracle"
    runner = %{ctx.turn | surface_kind: :runner, model: nil}
    assert call(runner, "soul", %{action: "edit"}) =~ "runner rule"
    assert call(runner, "platform", %{action: "tool_use"}) =~ "coder"
    assert call(Map.put(ctx.turn, :coder, true), "platform", %{action: "tool_use"}) =~ "coder"
    rows = counts(ctx.id, 8)

    assert [%{action: "read", calls: 3, turn_kind: "oracle"}] =
             Enum.filter(rows, &(&1.outcome == "done"))

    assert Enum.all?(Enum.reject(rows, &(&1.action == "read")), &(&1.outcome == "refused"))

    assert Enum.sort(for r <- rows, r.action == "tool_use", do: r.turn_kind) ==
             ~w(free_time oracle runner)

    assert Enum.any?(
             rows,
             &match?(
               %{family: "soul", action: "edit", model: "unrecorded", turn_kind: "runner"},
               &1
             )
           )
  end

  test "5: a check raising after resolution is failed, without its arguments in the log", ctx do
    log =
      ExUnit.CaptureLog.capture_log(fn ->
        words =
          call(Map.put(ctx.turn, :coder, :invalid), "journal", %{action: "read", day: "never-log"})

        assert words =~ "failed inside the platform before it ran"
      end)

    refute log =~ "never-log"
    assert log =~ "raised before it ran"
    assert [%{family: "journal", action: "read", outcome: "failed"}] = counts(ctx.id, 1)
  end

  test "a counter fault leaves the dispatch answer intact and logs no content", ctx do
    {expected, _} = Tools.execute("bookmark_add", "{}", ctx.turn)
    configure(%{{:apsu, :clock} => :unavailable})

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert {^expected, _} = Tools.execute("bookmark_add", "private payload", ctx.turn)
      end)

    assert log =~ "tool-use counter failed"
    refute log =~ "private payload"
    assert [%{calls: 1}] = counts(ctx.id, 1)
  end

  test "the configured retention bound counts today", ctx do
    configure(%{{:brain, :tool_use_daily_retention_days} => 1})
    call(ctx.turn, "journal", %{action: "help"})
    Clock.Fake.advance(86_400)
    call(ctx.turn, "journal", %{action: "help"})
    :ok = ToolUseWorker.run(%{})
    assert [%{period: "2026-10"}, %{period: "2026-10-27"}] = counts(ctx.id, 2)
  end

  test "180 UTC days, partial months merge and a duplicate fold is harmless", ctx do
    for _ <- 1..2 do
      call(ctx.turn, "journal", %{action: "help"})
      Clock.Fake.advance(86_400)
    end

    counts(ctx.id, 2)
    Clock.Fake.advance(177 * 86_400)
    :ok = ToolUse.fold()
    assert [%{period: "2026-10-26"}, %{period: "2026-10-27"}] = counts(ctx.id, 2)
    Clock.Fake.advance(86_400)
    :ok = ToolUse.fold()
    assert [%{period: "2026-10"}, %{period: "2026-10-27"}] = counts(ctx.id, 2)
    Clock.Fake.advance(86_400)
    :ok = ToolUse.fold()
    :ok = ToolUse.fold()
    assert [%{period: "2026-10", calls: 2}] = counts(ctx.id, 2)
  end
end
