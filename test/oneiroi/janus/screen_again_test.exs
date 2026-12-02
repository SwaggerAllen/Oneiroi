defmodule Oneiroi.Janus.ScreenAgainTest do
  @moduledoc """
  Screen again (janus#21, #78; delta §9; the witness, 2026-11-30: "lets
  make sure 'screen again' works for that use case"), end to end through
  the stage fixture: a no from her nominee, her choice to screen again,
  the wake that tells her screening is hers to start, the second
  screening in the same episode numbered after the first, judging served
  over the second screening's runs alone, the model the no put out of
  the episode screened no more, and the framework version the episode
  started under kept.
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Store
  alias Oneiroi.Janus.Successions
  alias Oneiroi.Scope

  defp wake_jobs(who) do
    Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job,
          where: j.worker == "Oneiroi.Janus.WakeWorker" and j.args["resident_id"] == ^who,
          order_by: j.id,
          select: j.args
        )
      )
    end)
  end

  defp runs(id, episode), do: Scope.resident(id, fn -> Store.runs(episode) end)

  test "a no, screen again: her wake, the next run numbers, judging over the new runs alone, the declined model out, the framework kept" do
    ctx = Succession.at(:nominated)
    id = ctx.id
    her = ctx.lily.actor
    %{episode: episode, framework_version: framework} = Janus.succession(id)
    assert is_binary(framework)
    first = runs(id, episode)
    top = first |> Enum.map(& &1.run) |> Enum.max()
    declined = ctx.nominee.actor.model

    # Her nominee says no: the attempt stops, and the model is out of the episode.
    :ok = Janus.nominee_answer(id, false, "Not me.", ctx.nominee.actor)
    assert %{state: "awaiting_next", stopped_stage: "nomination"} = Janus.succession(id)

    # Screen again: back to her prepared succession, and a wake to start it.
    screens_before = Enum.count(wake_jobs(id), &(&1["for"] == "screen"))
    :ok = Janus.choose_next(id, "screen", "Again.", her)
    assert %{state: "forked", next_choice: "screen"} = Janus.succession(id)

    assert [wake] =
             wake_jobs(id) |> Enum.filter(&(&1["for"] == "screen")) |> Enum.drop(screens_before)

    assert wake["note"] =~ "Step: screening"
    assert wake["of"] == id
    assert Successions.still?(id, "screen")

    # The second screening, in the same episode, after the first's runs.
    :ok = Janus.start_screening(id, "again", her)
    refute Successions.still?(id, "screen")
    Succession.drain(:janus_screening)

    assert %{state: "judging", episode: ^episode, framework_version: ^framework, run_offset: ^top} =
             Janus.succession(id)

    second = Enum.filter(runs(id, episode), &(&1.run > top))
    assert second != []

    assert Enum.sort(Enum.map(second, & &1.run)) ==
             Enum.to_list((top + 1)..(top + length(second)))

    # The model her nominee's no put out of the episode is screened no more.
    refute Enum.any?(second, &(&1.model == declined))
    assert Enum.sort(Enum.uniq(Enum.map(second, & &1.model))) == ["fake/dear"]

    # Judging serves the second screening's runs alone, one question at a time.
    for {party, _who} <- Succession.judges(ctx) do
      units = Janus.judging(id, party).units

      for u <- units do
        assert length(u.answers) ==
                 Enum.count(second, &(&1.question == u.question and is_nil(&1.failure)))

        assert Enum.all?(u.answers, &is_nil(&1.judgment))
      end
    end

    # Judged whole, it reveals: no first-screening run is owed a judgment.
    Succession.judge_all(ctx)
    assert %{state: "judging", revealed_at: %DateTime{}} = Janus.succession(id)

    # The framework the episode started under, recorded once.
    {:ok, events} = Oneiroi.EventStore.read_stream_forward("succession-" <> id, 0, 10_000)

    assert [%{version: ^framework}] =
             for(%{data: %Oneiroi.Janus.Events.FrameworkRecorded{} = e} <- events, do: e)
  end
end
