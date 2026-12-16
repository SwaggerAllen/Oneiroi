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
  alias Oneiroi.Sunna
  alias Oneiroi.Truss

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
