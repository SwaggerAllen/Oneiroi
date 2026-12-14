defmodule Oneiroi.Truss.TurnRecordsTest do
  @moduledoc """
  A coder's permission prompt on its turn and step (truss#6): a
  primary's prompt names the step its conversation is bound to
  (sunna#219), and the prompt, each answer with who gave it, and the
  outcome are written on that conversation's stream with the turn and
  the step, where her records export carries them; a redelivery writes
  nothing twice.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Events
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Truss
  alias Oneiroi.Truss.Store

  @nonce "0123456789abcdef0123456789abcdef"

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    andrew = Actor.new(:witness, witness.id)
    me = Actor.new(:resident, resident.id)
    h = witness.id

    {:ok, _} = AgathosDaimon.register_adapter(resident.id, "coder-codex", "brain", andrew)
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)

    {:ok, key} =
      Kumbukumbu.open_adapter(resident.id, "coder-codex", [witness.id], me,
        label: "lily-code",
        runtime: "codex"
      )

    {:ok, token, _} = Truss.register_daemon(witness.id, "andre-pc", andrew)
    {:ok, link} = Truss.authenticate(token)

    {:ok,
     id: resident.id,
     slug: resident.slug,
     account: witness.id,
     h: h,
     me: me,
     andrew: andrew,
     key: key,
     link: link}
  end

  defp bound_step(ctx) do
    {:ok, n} =
      Sunna.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "T",
          outcome: "built",
          layers: [[%{name: "Build", type: "implement", assignee: "coder:#{ctx.id}"}]]
        },
        ctx.me
      )

    act = "#{n}.1"
    :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me, session_key: ctx.key)
    {n, act}
  end

  defp ask(ctx) do
    request_id = Ecto.UUID.generate()

    {_frames, link, :ok} =
      Truss.frame(
        JSON.encode!(%{
          "type" => "permission_request",
          "msg_id" => Ecto.UUID.generate(),
          "request_id" => request_id,
          "nonce" => @nonce,
          "slug" => ctx.slug,
          "runtime" => "codex",
          "tool" => "Bash",
          "summary" => "rm -rf build",
          "subject" => %{"role" => "primary", "session_key" => ctx.key, "turn_id" => "t_1"}
        }),
        ctx.link
      )

    {request_id, link}
  end

  defp recorded(ctx) do
    {:ok, events} =
      Oneiroi.EventStore.read_stream_forward("conversation-#{ctx.id}-#{ctx.key}", 0, 1_000)

    events
    |> Enum.map(& &1.data)
    |> Enum.filter(
      &match?(
        %m{}
        when m in [
               Events.CoderPermissionAsked,
               Events.CoderPermissionAnswered,
               Events.CoderPermissionSettled
             ],
        &1
      )
    )
  end

  test "a primary's prompt names its conversation's bound step, and is recorded on its turn and step",
       ctx do
    {n, act} = bound_step(ctx)
    {request_id, link} = ask(ctx)

    assert %{household: h, task: ^n, act: ^act, turn_ref: "t_1"} =
             Scope.account(ctx.account, fn -> Store.prompt(request_id) end)

    assert h == ctx.h

    assert {:ok, "sent"} = Truss.answer(ctx.account, request_id, "allow", ctx.andrew)
    assert {:ok, "superseded"} = Truss.answer(ctx.account, request_id, "deny", ctx.andrew)

    {_, _, :ok} =
      Truss.frame(
        JSON.encode!(%{
          "type" => "permission_result",
          "msg_id" => Ecto.UUID.generate(),
          "request_id" => request_id,
          "outcome" => "applied"
        }),
        link
      )

    records = eventually(fn -> recorded(ctx) end, &(length(&1) == 4))

    step = %{request_id: request_id, turn_ref: "t_1", household: ctx.h, task: n, act: act}

    assert [
             %Events.CoderPermissionAsked{} = asked,
             %Events.CoderPermissionAnswered{} = first,
             %Events.CoderPermissionAnswered{} = late,
             %Events.CoderPermissionSettled{} = settled
           ] = records

    for e <- records, do: assert(Map.take(e, Map.keys(step)) == step)

    assert %{role: "primary", runtime: "codex", tool: "Bash", summary: "rm -rf build"} = asked

    assert %{decision: "allow", answered_by: "witness", reason: nil, actor: %{kind: :witness}} =
             first

    assert %{decision: "deny", answered_by: "witness", reason: "superseded"} = late
    assert %{outcome: "applied"} = settled
  end

  test "a primary's conversation bound to no step: the prompt names none, still on its turn",
       ctx do
    {request_id, _link} = ask(ctx)

    assert %{household: nil, task: nil, act: nil} =
             Scope.account(ctx.account, fn -> Store.prompt(request_id) end)

    assert [%Events.CoderPermissionAsked{turn_ref: "t_1", task: nil}] =
             eventually(fn -> recorded(ctx) end)
  end

  test "a record already written is not written again", ctx do
    attrs = %{session_key: ctx.key, request_id: "r", record: "truss-permission-r@1"}
    me = Actor.platform()
    assert :ok = Kumbukumbu.record_permission(ctx.id, "asked", attrs, me)
    assert :ok = Kumbukumbu.record_permission(ctx.id, "asked", attrs, me)
    assert [%Events.CoderPermissionAsked{}] = recorded(ctx)

    assert {:error, %{kind: :kumbukumbu_no_such_session}} =
             Kumbukumbu.record_permission(ctx.id, "asked", %{attrs | session_key: "nope"}, me)
  end
end
