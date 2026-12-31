defmodule Oneiroi.Brain.RunnerBoardTest do
  @moduledoc """
  The board's attribution of an unpinned MCP call, over many boards
  (brain#155, brain#157, brain#172; T219): a call naming a turn this
  adapter holds that her witness stopped is refused by that name; any
  other call lands on the turn it names when this adapter holds it
  unstopped, else on this adapter's newest held turn that is not
  stopped, nil when there is none. tools/list resolves the same way.
  """
  # Sync: the board is the platform's one process, and the runner routes'
  # tests sweep it at a later instant.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Runner.Board

  @adapters ["runner", "another-runner"]

  # A turn: which adapter holds it and whether her witness stopped it.
  defp turns do
    list_of(tuple({member_of(@adapters), boolean()}), min_length: 1, max_length: 5)
  end

  # What the call names: one of the turns by place, a ref not on the
  # board, or nothing.
  defp named(n), do: one_of([integer(0..(n - 1)), constant(:absent), constant(nil)])

  # Posts the turns oldest first, leases each to its adapter in that
  # order (the board leases the oldest waiting), then stops those marked.
  defp board(spec) do
    id = Ecto.UUID.generate()
    now = Clock.now()

    turns =
      for {{adapter, stopped}, i} <- Enum.with_index(spec) do
        pid = spawn(fn -> Process.sleep(:infinity) end)
        ref = "ref-#{i}-" <> String.slice(id, 0, 8)
        at = DateTime.add(now, i)

        :ok =
          Board.post(
            %{resident_id: id, turn_ref: ref, session_key: "s#{i}", offline: "dont_accept"},
            pid,
            at
          )

        assert {:ok, %{turn_ref: ^ref}} = Board.next(id, adapter, 0, at, 10)
        %{ref: ref, pid: pid, adapter: adapter, stopped: stopped, at: at}
      end

    for %{stopped: true, ref: ref} <- turns, do: :ok = Board.stop(id, ref)
    {id, turns}
  end

  defp expected(turns, named) do
    named_turn = Enum.find(turns, &(&1.ref == named))
    eligible = Enum.filter(turns, &(&1.adapter == "runner" and not &1.stopped))

    cond do
      match?(%{adapter: "runner", stopped: true}, named_turn) -> {:refused, named}
      named_turn in eligible and named_turn != nil -> {:turn, named_turn}
      eligible == [] -> nil
      true -> {:turn, Enum.max_by(eligible, & &1.at, DateTime)}
    end
  end

  property "an unpinned call naming her witness-stopped turn is refused by name; any other lands as brain#172 says" do
    check all(spec <- turns(), pick <- named(length(spec)), max_runs: 60) do
      {id, turns} = board(spec)

      named =
        case pick do
          i when is_integer(i) -> Enum.at(turns, i).ref
          :absent -> "ref-absent-0001"
          nil -> nil
        end

      try do
        call = Board.held_turn(id, "runner", named)
        listing = Board.listing_target(id, "runner", named, nil)

        case expected(turns, named) do
          {:refused, ref} ->
            assert {:error, %{kind: :brain_runner_turn_stopped} = error} = call
            assert inspect(error) =~ ref
            assert {:error, %{kind: :brain_runner_turn_stopped}} = listing

          {:turn, turn} ->
            assert {:ok, %{turn_ref: ref, stopped: nil}} = call
            assert ref == turn.ref
            assert {:ok, pid, _lease} = listing
            assert pid == turn.pid

          nil ->
            assert call == nil
            assert listing == nil
        end
      after
        for t <- turns, do: Process.exit(t.pid, :kill)
      end
    end
  end
end
