defmodule Oneiroi.WorkTurnSession do
  @moduledoc """
  A fake wake port's stand-in for the session's start of a work run's
  turn (sunna/work#13): `use Oneiroi.WorkTurnSession` in a port that
  defines `wake/4` gives it a `wake_for/5` that, for a wake carrying a
  run, sends the start the session sends (the holder, the step's lease,
  the start) before the port's own `wake/4`, and its completion path
  after: a refused start's own work, then the lease's release. A port
  standing in for the brain otherwise skips the start, and the line then
  reads every turn as never begun.
  """
  use Boundary, top_level?: true, deps: [Oneiroi.Sunna]

  defmacro __using__(_opts) do
    quote do
      def wake_for(resident_id, key, note, purpose, opts),
        do:
          Oneiroi.WorkTurnSession.run(resident_id, opts, fn ->
            wake(resident_id, key, note, purpose)
          end)
    end
  end

  @doc "Runs `fun` as the session runs a turn's body: started first when the wake carries a run; `cleanup?` false skips a refused start's own work."
  def run(resident_id, opts, fun, cleanup? \\ true) do
    refs = Keyword.get(opts, :wake_refs) || %{}

    case refs[:work_run] do
      nil -> fun.()
      _run -> started(resident_id, refs, fun, cleanup?)
    end
  end

  defp started(resident_id, refs, fun, cleanup?) do
    ref = "test-turn-#{System.unique_integer([:positive])}"

    case Oneiroi.Sunna.work_turn_start(resident_id, refs, ref) do
      {:ok, _seconds} ->
        try do
          fun.()
        after
          Oneiroi.Sunna.work_turn_release(resident_id, ref)
        end

      {:error, _} = refused ->
        # `cleanup?` false stands for a refused start's own work failing
        # (a store fault): the session logs it and goes on.
        if cleanup?, do: Oneiroi.Sunna.work_turn_refused(resident_id, refs, refused)
        _ = Oneiroi.Sunna.work_turn_release(resident_id, ref)
        refused
    end
  end
end
