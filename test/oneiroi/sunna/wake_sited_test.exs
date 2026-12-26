defmodule Oneiroi.Sunna.WakeSitedTest do
  @moduledoc """
  The wake calls are spanned exports (daedalus#14), so what they answer
  leaves sited (daedalus#11): a sited failure from the wake port is passed
  on, and anything else, a bare atom or a map that only looks sited, is
  wrapped once at the call.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Sunna.Wake

  defmodule Sited do
    @moduledoc false
    alias Oneiroi.Brain.Error

    def wake(_resident_id, _key, _note, _purpose),
      do: {:error, Error.new(:brain_wake_outlasted, :brain_session_wake_outlasted)}
  end

  defmodule Bare do
    @moduledoc false
    def wake(_resident_id, _key, _note, _purpose), do: {:error, :timeout}
  end

  defmodule LooksSited do
    @moduledoc false
    def wake(_resident_id, _key, _note, _purpose),
      do: {:error, %{kind: :brain_wake_outlasted, site: :brain_session_wake_outlasted}}
  end

  setup do
    ref = make_ref()
    me = self()
    id = {__MODULE__, ref}

    :telemetry.attach(
      id,
      [:oneiroi, :"sunna/wake", :wake, :stop],
      fn _event, _measures, meta, _config -> send(me, {ref, meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
    {:ok, ref: ref}
  end

  test "a sited failure from the port is passed on, in the wake's span", ctx do
    configure(%{{:sunna, :wake} => Sited})

    assert {:error, %{kind: :brain_wake_outlasted, site: :brain_session_wake_outlasted}} =
             Wake.wake("r", "k", "note", :chat)

    assert_receive {ref, %{error_kind: :brain_wake_outlasted}} when ref == ctx.ref
  end

  test "a bare failure, or a map that only looks sited, is wrapped once at the call", ctx do
    for port <- [Bare, LooksSited] do
      configure(%{{:sunna, :wake} => port})

      assert {:error,
              %Oneiroi.Sunna.Error{kind: :sunna_wake_failed, site: :sunna_wake_port_failed}} =
               Wake.wake("r", "k", "note", :chat, [])

      assert_receive {ref, %{error_kind: :sunna_wake_failed, error_site: :sunna_wake_port_failed}}
                     when ref == ctx.ref
    end
  end
end
