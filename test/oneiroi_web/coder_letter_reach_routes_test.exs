defmodule OneiroiWeb.CoderLetterReachRoutesTest do
  @moduledoc """
  T186 through the routes the Claude Code plugin calls (kumbukumbu#48,
  kumbukumbu/coders#2): two conversations opened by the coder's token,
  the newer one never speaking again; the letter watch's `/waiting` for
  the live one is empty until its next `/turn-start` past the silence
  bound takes the slot back, and then names the hand-off.
  """
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock.Fake
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    andrew = Actor.new(:witness, witness.id)
    me = Actor.new(:resident, resident.id)

    {:ok, token} =
      AgathosDaimon.register_adapter(resident.id, "coder-claude-code", "brain", andrew)

    :ok =
      AgathosDaimon.set_coders(
        resident.id,
        %{primary: "claude-code", secondaries: [], fallback: true, cap: 4},
        andrew
      )

    :ok = Sunna.queue_open_project(witness.id, %{slug: "p", name: "P"}, me)
    Fake.put(~U[2026-12-18 09:00:00.000000Z])
    %{id: resident.id, h: witness.id, me: me, token: token}
  end

  defp as_coder(conn, ctx), do: put_req_header(conn, "authorization", "Bearer " <> ctx.token)

  defp open(conn, ctx, folder) do
    conn
    |> as_coder(ctx)
    |> post("/v1/residents/#{ctx.id}/sessions", %{
      kind: "main",
      label: folder,
      runtime: "claude-code"
    })
    |> json_response(201)
    |> Map.fetch!("key")
  end

  defp turn_start(conn, ctx, key) do
    conn
    |> as_coder(ctx)
    |> post("/v1/residents/#{ctx.id}/turn-start", %{
      session_key: key,
      text: "go on",
      runtime: "claude-code"
    })
    |> json_response(201)
  end

  defp waiting(conn, ctx, key) do
    conn
    |> as_coder(ctx)
    |> get("/v1/residents/#{ctx.id}/waiting?session_key=#{key}")
    |> json_response(200)
    |> Map.fetch!("letters")
    |> Enum.map(& &1["number"])
  end

  test "the letter watch of a live conversation displaced by a silent one names the hand-off after its next turn",
       %{conn: conn} = ctx do
    live = open(conn, ctx, "lily-code")
    _ = turn_start(conn, ctx, live)
    Fake.advance(60)
    dead = open(conn, ctx, "...")

    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t1",
          title: "T",
          outcome: "built",
          layers: [[%{name: "Build", type: "implement", assignee: "coder:#{ctx.id}"}]]
        },
        ctx.me
      )

    act = "#{n}.1"

    {:ok, %{number: letter}} =
      Kumbukumbu.send_letter(
        ctx.id,
        nil,
        %{to: "coder", text: "Build", step: %{"household" => ctx.h, "task" => n, "act" => act}},
        Actor.platform()
      )

    :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me)

    assert [^letter] = waiting(conn, ctx, dead)
    assert [] = waiting(conn, ctx, live)

    Fake.advance(61 * 60)
    assert [] = waiting(conn, ctx, live)
    assert %{"turn_ref" => _} = turn_start(conn, ctx, live)
    assert [^letter] = waiting(conn, ctx, live)
    assert [] = waiting(conn, ctx, dead)
    assert %{state: :live, session_key: ^live} = Sunna.binding(ctx.h, n, act)
  end

  test "the letter watch of a conversation taking the slot back from a holder that ended names the hand-off once",
       %{conn: conn} = ctx do
    live = open(conn, ctx, "lily-code")
    _ = turn_start(conn, ctx, live)

    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t2",
          title: "T",
          outcome: "built",
          layers: [[%{name: "Build", type: "implement", assignee: "coder:#{ctx.id}"}]]
        },
        ctx.me
      )

    act = "#{n}.1"

    {:ok, %{number: letter}} =
      Kumbukumbu.send_letter(
        ctx.id,
        nil,
        %{to: "coder", text: "Build", step: %{"household" => ctx.h, "task" => n, "act" => act}},
        Actor.platform()
      )

    :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me)
    assert [^letter] = waiting(conn, ctx, live)

    # A one-off run opens, takes the slot, and exits through its SessionEnd hook.
    Fake.advance(60)
    one_off = open(conn, ctx, "...")
    assert [^letter] = waiting(conn, ctx, one_off)

    conn
    |> as_coder(ctx)
    |> post("/v1/residents/#{ctx.id}/sessions/#{one_off}/end", %{reason: "exit"})
    |> json_response(200)

    Fake.advance(60)
    assert %{"turn_ref" => _} = turn_start(conn, ctx, live)
    assert [^letter] = waiting(conn, ctx, live)
    assert %{state: :live, session_key: ^live} = Sunna.binding(ctx.h, n, act)
  end
end
