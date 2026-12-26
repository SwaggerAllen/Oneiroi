defmodule Oneiroi.Brain.PresentationsTest do
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Tools.SurfaceKind
  alias Oneiroi.Brain.Turn
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.ConversationStore.TurnSurface
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    actor = Actor.new(:witness, account.id)
    :ok = Oneiroi.Gaia.store_key(account.id, "sk-or-test", actor)
    {:ok, key} = Kumbukumbu.main_session(resident.id, account.id, actor)
    configure(%{{:brain, :tool_rounds} => 1})

    {:ok,
     id: resident.id,
     key: key,
     actor: actor,
     resident: Actor.new(:resident, resident.id, "fake/model")}
  end

  @list {:calls, [%{name: "bookmark", arguments: %{action: "list"}}]}
  @bad {:calls, [%{name: "memory", arguments: %{action: "feedback"}}], "answer"}
  @done {:ok, "done"}

  test "plain turns share a snapshot and a resident can read the recorded notice", ctx do
    Fixtures.agreed!(ctx.id, ctx.actor.id)
    {first, [request]} = run(ctx, [@done], ["opened"])
    {second, _} = run(ctx, [@done], ["opened"])
    assert first.surface_digest == second.surface_digest
    assert map_size(snapshots()) == 1
    assert Kumbukumbu.turn_surface(Ecto.UUID.generate(), ctx.key, first.turn_ref) == nil
    assert first.notice =~ "Folded families:"
    assert Enum.any?(request.messages, &String.contains?(&1.content || "", first.notice))
    assert_header(ctx, first, request.model)
  end

  test "last word after spending the rounds on memory gets the feedback surface", ctx do
    anchor(ctx)

    {:ok, _} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: ctx.key, anchor_ref: "old", line: "remember this", summary: "a memory"},
        ctx.resident
      )

    {surface, [_, _, final]} = run(ctx, [@list, @list, @done], ~w(opened opened feedback))
    assert final.tools == Tools.feedback_definition(%{resident_id: ctx.id, surface_kind: :chat})
    assert_header(ctx, surface, final.model)
  end

  test "terminal repair gets the feedback surface", ctx do
    {surface, [_, final]} = run(ctx, [@bad, @done], ~w(opened feedback))
    assert final.tools == Tools.feedback_definition(%{resident_id: ctx.id, surface_kind: :chat})
    assert_header(ctx, surface, final.model)
  end

  test "last word without memory disables tools but still carries the opened list", ctx do
    read = {:calls, [%{name: "judgement", arguments: %{action: "figure_list"}}]}

    {_, [first, _, final]} =
      run(ctx, [read, read, @done], ~w(opened opened opened), &without_memory/1)

    assert final.tool_choice == "none"
    assert final.tools == first.tools
  end

  test "an older capture explicitly reports the gap", ctx do
    anchor(ctx)
    assert read(ctx, "old") =~ "Tool surface was not kept"
  end

  test "a pre-digest turn keeps its known choices and an explicit gap", ctx do
    {:ok, _} = Kumbukumbu.open_turn_surface(ctx.id, ctx.key, "old", "chat", [], ctx.resident)
    anchor(ctx)

    :ok =
      Kumbukumbu.record_context(
        ctx.id,
        ctx.key,
        "old",
        [%{label: "context", tokens: 1, digest: "abc"}],
        ctx.resident
      )

    words = read(ctx, "old")
    assert words =~ "kind chat · additions [] · none folded"
    assert words =~ "Tool surface was not kept"
  end

  test "trial and oracle leave neither presentations nor snapshots", ctx do
    Fake.reply("done")
    assert {:ok, _, _} = Turn.trial(ctx.id, "fake/model", "hello", ctx.actor, surface_kind: :chat)
    {:ok, row} = Oneiroi.AgathosDaimon.fetch(ctx.id)
    assert {:ok, _, _} = Turn.Run.oracle(row, ctx.id, "fake/model", "hello")
    assert Scope.resident(ctx.id, fn -> Repo.all(TurnSurface) end) == []
    assert snapshots() == %{}
  end

  defp anchor(ctx) do
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.key,
        "old",
        at,
        [%{role: :user, content: "old words", sent_at: at, actor: ctx.actor}],
        ctx.resident
      )
  end

  # Normal assembly can supply memory even to a new resident. Exercise the
  # same loop and capture with no retrieved items or memory sections.
  defp without_memory(ctx) do
    ref = Kumbukumbu.turn_ref()
    {:ok, _} = Kumbukumbu.open_turn_surface(ctx.id, ctx.key, ref, "chat", [], ctx.resident)
    at = Clock.now()

    turn =
      Tools.open_surface(%Oneiroi.Brain.Turn.Run{
        resident_id: ctx.id,
        session_key: ctx.key,
        turn_ref: ref,
        started_at: at,
        model: ctx.resident.model,
        resident: ctx.resident,
        purpose: :chat,
        surface: SurfaceKind.state(:chat),
        opening: %{role: :user, content: "hello", actor: ctx.actor, sent_at: at}
      })

    turn
    |> Turn.Loop.converse([%{role: :user, content: "hello"}], 0)
    |> Turn.Capture.conclude(turn)
  end

  defp platform(ctx) do
    Turn.Run.run(ctx.id, ctx.key, Kumbukumbu.turn_ref(), ctx.actor,
      surface_kind: :chat,
      surface_additions: ["letter"]
    )
  end

  defp run(ctx, script, roles, start \\ &platform/1) do
    Process.put(:script, script)
    Process.put(:sent, [])

    Fake.script(fn request ->
      [answer | rest] = Process.get(:script)
      Process.put(:script, rest)
      Process.put(:sent, [request | Process.get(:sent)])
      answer
    end)

    assert {:ok, %{turn_ref: ref}} = start.(ctx)

    requests = Enum.reverse(Process.get(:sent))
    assert length(requests) == length(roles)
    surface = Kumbukumbu.turn_surface(ctx.id, ctx.key, ref)
    stored = snapshots()

    expected =
      requests
      |> Enum.zip(roles)
      |> Enum.with_index()
      |> Enum.map(fn {{request, role}, round} ->
        tools = Jason.decode!(Jason.encode!(request.tools))
        assert tools != []
        digest = :crypto.hash(:sha256, canonical(tools)) |> Base.encode16(case: :lower)
        assert Map.fetch!(stored, digest) == tools
        %{"role" => role, "digest" => digest, "first_round" => round}
      end)
      |> Enum.uniq_by(& &1["digest"])

    assert surface.presentations == expected
    assert surface.surface_digest == hd(expected)["digest"]
    {surface, requests}
  end

  defp canonical(map) when is_map(map) do
    fields = for {k, v} <- Enum.sort(map), do: [Jason.encode!(k), ":", canonical(v)]
    ["{", Enum.intersperse(fields, ","), "}"]
  end

  defp canonical(list) when is_list(list),
    do: ["[", Enum.intersperse(Enum.map(list, &canonical/1), ","), "]"]

  defp canonical(value), do: Jason.encode!(value)

  defp snapshots do
    Scope.platform(fn ->
      Repo.all(from(s in "brain_surface_snapshot", select: {s.digest, s.definitions}))
      |> Map.new()
    end)
  end

  defp read(ctx, ref) do
    args = Jason.encode!(%{action: "read", session: ctx.key, message: ref})

    turn = %{
      resident_id: ctx.id,
      session_key: ctx.key,
      turn_ref: "reading",
      resident: ctx.resident,
      started_at: Clock.now()
    }

    {words, _} = Tools.execute("transcript", args, turn)
    words
  end

  defp assert_header(ctx, surface, model) do
    words = read(ctx, surface.turn_ref)

    assert String.starts_with?(
             words,
             "Tool surface · kind chat · additions [letter] · #{surface.notice} · model #{model}"
           )

    for entry <- surface.presentations,
        do: assert(words =~ entry["role"] <> " " <> entry["digest"])
  end
end
