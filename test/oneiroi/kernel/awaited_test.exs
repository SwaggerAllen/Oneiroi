defmodule Oneiroi.AwaitedTest do
  @moduledoc """
  One dispatch waits on named eventual handlers (apsu#41): it returns
  only once each has said it handled the command's last event on its
  stream, a word heard for another stream or an earlier version counts
  for nothing, and a dispatch that wrote nothing waits on nothing. The
  roster's own chain (an act, the roster handler, its Gaia commands, the
  `gaia_workspace` fold) is read with no retry in
  `Oneiroi.Janus.RosterTest` and `Oneiroi.Janus.PromotionTest`.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Awaited

  defp said(name, stream, version), do: PubSub.broadcast(:apsu, :handled, {name, stream, version})

  defp result(stream, version, events),
    do: {:ok, %{aggregate_uuid: stream, aggregate_version: version, events: events}}

  test "returns once every named handler has handled the last event, and not before" do
    stream = "test-" <> Ecto.UUID.generate()
    test = self()

    dispatch = fn opts ->
      assert opts[:returning] == :execution_result

      spawn(fn ->
        # Words that do not count: another stream, an earlier version.
        said("a", "test-other", 9)
        said("a", stream, 2)
        Process.sleep(50)
        said("a", stream, 3)
        said("b", stream, 3)
        send(test, :both_said)
      end)

      result(stream, 3, [:one, :two])
    end

    assert {:ok, [:one, :two]} = Awaited.dispatch(dispatch, ["a", "b"])
    assert_received :both_said
  end

  test "a word said before the dispatch returned is heard: the listener is first" do
    stream = "test-" <> Ecto.UUID.generate()

    dispatch = fn _opts ->
      said("a", stream, 1)
      result(stream, 1, [:one])
    end

    assert {:ok, [:one]} = Awaited.dispatch(dispatch, ["a"])
  end

  test "a dispatch that wrote nothing, or was refused, waits on nothing" do
    assert {:ok, []} = Awaited.dispatch(fn _ -> result("test-x", 4, []) end, ["never"])
    assert {:error, :no} = Awaited.dispatch(fn _ -> {:error, :no} end, ["never"])
  end

  test "no names is the router's own dispatch, its options untouched" do
    assert {:ok, [:e]} = Awaited.dispatch(fn opts -> {:ok, opts ++ [:e]} end, [])
  end

  test "Commanded's own targeted consistency waits on nothing for an eventual handler" do
    # The reason this module exists: an eventual handler is never on the
    # registry, so naming it filters every subscription out.
    refute Enum.any?(
             Commanded.Subscriptions.Registry.all(Oneiroi.Commanded),
             fn {name, _module, _pid} -> name in ~w(janus_workspace_roster gaia_workspace) end
           )
  end
end
