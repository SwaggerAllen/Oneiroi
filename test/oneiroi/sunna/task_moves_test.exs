defmodule Oneiroi.Sunna.TaskMovesTest do
  use ExUnit.Case, async: true

  alias Oneiroi.Sunna.TaskMoves
  alias Oneiroi.Sunna.TaskRouter

  # Compiled imports include aliases, qualified calls and captures.
  # The router's generated dispatch_sited wrapper calls dispatch/2.
  test "only TaskMoves dispatches to the task router outside its own wrapper" do
    calls =
      for module <- Application.spec(:oneiroi, :modules),
          {TaskRouter, name, arity} <- imports(module),
          name in [:dispatch_sited, :dispatch],
          do: {module, name, arity}

    assert Enum.sort(calls) == [{TaskMoves, :dispatch_sited, 1}, {TaskRouter, :dispatch, 2}]
  end

  # Imports collapse repeated calls in one module. Check the functions
  # within the one permitted caller as well.
  test "every sited dispatch in TaskMoves goes through dispatch_move" do
    {:ok, {TaskMoves, [debug_info: {:debug_info_v1, backend, data}]}} =
      :beam_lib.chunks(:code.which(TaskMoves), [:debug_info])

    {:ok, info} = backend.debug_info(:elixir_v1, TaskMoves, data, [])

    callers =
      for {function, _, _, clauses} <- info.definitions,
          {_, _, _, body} <- clauses,
          {:., _, [TaskRouter, :dispatch_sited]} <- Macro.prewalker(body),
          uniq: true,
          do: function

    assert callers == [dispatch_move: 1]
  end

  test "a nested move leaves the household locked until the outer operation finishes" do
    id = make_ref()
    key = {{:"Elixir.Oneiroi.Sunna.Queues", :waits, id}, make_ref()}

    TaskMoves.locked(id, fn ->
      assert :ok = TaskMoves.locked(id, fn -> :ok end)
      assert :aborted = :global.trans(key, fn -> :entered end, [node()], 0)
    end)

    assert :entered = :global.trans(key, fn -> :entered end, [node()], 0)
  end

  defp imports(module) do
    {:ok, {^module, [imports: imports]}} = :beam_lib.chunks(:code.which(module), [:imports])
    imports
  end
end
