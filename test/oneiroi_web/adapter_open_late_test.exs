defmodule OneiroiWeb.AdapterOpenLateTest do
  @moduledoc """
  An adapter's open recorded with its read copy late answers its key
  (kumbukumbu/conversations#6): one conversation, never a refusal the kit
  would open another for, and the coder slot taken all the same.

  The timeout is forced on one command alone, by a handler on Commanded's
  dispatch telemetry, so the rest dispatches as it would. Commanded reads
  its consistency timeout from the application env at the wait, so these
  tests are not async.
  """
  use OneiroiWeb.ConnCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Conversation.Commands.OpenSession
  alias Oneiroi.Kumbukumbu.Events.SessionOpened
  alias Oneiroi.Kumbukumbu.MemoryStream.Commands.TakeCoderSlot

  setup do
    account = Fixtures.account!()
    lily = Fixtures.resident!(account)
    andrew = Actor.new(:witness, account.id)
    {:ok, token} = AgathosDaimon.register_adapter(lily.id, "coder-claude-code", "brain", andrew)
    on_exit(fn -> Application.delete_env(:commanded, :dispatch_consistency_timeout) end)
    {:ok, lily: lily, token: token}
  end

  # Commanded's consistency wait forced to nothing for `command` alone.
  defp late_for(command) do
    handler = "late-#{inspect(command)}-#{System.unique_integer()}"

    :ok =
      :telemetry.attach_many(
        handler,
        [
          [:commanded, :application, :dispatch, :start],
          [:commanded, :application, :dispatch, :stop]
        ],
        &__MODULE__.forced/4,
        command
      )

    on_exit(fn -> :telemetry.detach(handler) end)
  end

  @doc false
  def forced([_, _, _, :start], _m, %{execution_context: %{command: %struct{}}}, struct),
    do: Application.put_env(:commanded, :dispatch_consistency_timeout, 0)

  def forced([_, _, _, :stop], _m, %{execution_context: %{command: %struct{}}}, struct),
    do: Application.delete_env(:commanded, :dispatch_consistency_timeout)

  def forced(_event, _m, _metadata, _config), do: :ok

  defp open(ctx) do
    build_conn()
    |> put_req_header("authorization", "Bearer " <> ctx.token)
    |> post("/v1/residents/#{ctx.lily.id}/sessions", %{
      kind: "main",
      label: "lily-code",
      runtime: "claude-code"
    })
  end

  defp openings(id, key) do
    {:ok, events} = Oneiroi.EventStore.read_stream_forward("conversation-#{id}-#{key}", 0, 100)
    for %{data: %SessionOpened{} = e} <- events, do: e
  end

  test "an open recorded late answers its key, once, and the slot is its holder's", ctx do
    late_for(OpenSession)

    assert %{"key" => key} = ctx |> open() |> json_response(201)
    assert [%SessionOpened{coder_slot: true}] = openings(ctx.lily.id, key)
    assert [_one] = Kumbukumbu.sessions({:resident, ctx.lily.id})
    assert eventually(fn -> Kumbukumbu.coder_slot_key(ctx.lily.id, "claude-code") == key end)
  end

  test "a slot taking recorded late after the open never fails the open", ctx do
    late_for(TakeCoderSlot)

    assert %{"key" => key} = ctx |> open() |> json_response(201)
    assert [_one] = openings(ctx.lily.id, key)
    assert eventually(fn -> Kumbukumbu.coder_slot_key(ctx.lily.id, "claude-code") == key end)
  end
end
