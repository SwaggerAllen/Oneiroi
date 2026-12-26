defmodule Oneiroi.Kumbukumbu.ContextSitedTest do
  @moduledoc """
  A turn's context read and its retrieval recording are spanned exports
  (daedalus#14), so what they answer leaves sited (daedalus#11): a turn
  with no context the scope may read is a sited refusal, which the
  inspector's list reads as empty.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Conversations

  setup do
    ref = make_ref()
    me = self()
    id = {__MODULE__, ref}

    :telemetry.attach_many(
      id,
      [
        [:oneiroi, :kumbukumbu, :context_of, :stop],
        [:oneiroi, :"kumbukumbu/conversations", :context_of, :stop],
        [:oneiroi, :"kumbukumbu/conversations", :injections, :stop]
      ],
      fn event, _measures, meta, _config -> send(me, {ref, event, meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
    {:ok, ref: ref, scope: {:account, Ecto.UUID.generate()}}
  end

  test "no readable turn is a sited refusal, through both facades, each in its span", ctx do
    for read <- [&Kumbukumbu.context_of/2, &Conversations.context_of/2] do
      assert {:error,
              %Kumbukumbu.Error{
                kind: :kumbukumbu_no_such_context,
                site: :kumbukumbu_conversations_context_absent
              }} = read.(ctx.scope, "no-such-turn")
    end

    for facade <- [:kumbukumbu, :"kumbukumbu/conversations"] do
      assert_receive {ref, [:oneiroi, ^facade, :context_of, :stop], meta} when ref == ctx.ref
      assert meta.error_kind == :kumbukumbu_no_such_context
    end
  end

  test "the inspector's list reads a refusal as no sections, in its span", ctx do
    assert [] == Conversations.injections(ctx.scope, "no-such-turn")
    assert [] == Kumbukumbu.injections(ctx.scope, "no-such-turn")

    assert_receive {ref, [:oneiroi, :"kumbukumbu/conversations", :injections, :stop], _meta}
                   when ref == ctx.ref
  end
end
