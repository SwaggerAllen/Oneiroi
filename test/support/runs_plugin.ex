defmodule Oneiroi.Test.RunsPlugin do
  @moduledoc """
  The suite's activity plugin for the runs' examples (sunna/work#9, #10,
  sunna/queue#35 to #40): state files at both scopes, a run folder, a
  turn bound of 3, an opening, the nothing-to-do check and a
  settlement. Named to `Oneiroi.Sunna.Rules.Plugins` by
  `config/test.exs`; production names none.

  What a callback answers is read off the task's title, so a test picks
  it as it opens the task: `[nothing]` has nothing to do, `[finish]`
  finishes at the opening; a settlement fails while
  `settle_fails/3` holds for the task.
  """
  use Boundary, top_level?: true, deps: [Oneiroi.Sunna]
  @behaviour Oneiroi.Sunna.Plugin

  @state %{
    name: "state.md",
    scope: :task,
    fields: ["progress", "opened_at"],
    initial: "---\nprogress: none\nopened_at: \n---\nThe task's state.\n",
    opening_fields: ["opened_at"]
  }

  @notes %{name: "notes.md", scope: :root, fields: [], initial: "# Notes\n", opening_fields: []}

  @variables [
    %{name: "task_number", source: {:task, :number}, budget: 20},
    %{name: "state", source: {:state, "state.md"}, budget: 2000},
    %{name: "opened_at", source: {:opening, :opened_at}, budget: 100},
    %{name: "listing", source: :listing, budget: 2000},
    %{name: "bound", source: :turn_bound, budget: 10},
    %{
      name: "scheduled_for",
      source: {:timing, :scheduled_for},
      budget: 100,
      absent: "not scheduled"
    },
    %{name: "hint", source: {:read, "hint"}, budget: 200}
  ]

  @doc "The test plugin's manifests, as the fields of `Oneiroi.Sunna.Rules.Plugins.Manifest`: one a resident holds, one the platform holds, one that skips an unwakeable holder, one to her main chat."
  def manifests do
    [
      manifest("test.runs", "test-run", [:resident], %{
        turns_to: :line,
        turn_bound: 3,
        owes_finish: false,
        unwakeable: :wait
      }),
      manifest("test.skips", "test-skip", [:resident], %{
        turns_to: :line,
        turn_bound: 1,
        owes_finish: false,
        unwakeable: :skip
      }),
      manifest("test.chat", "test-chat", [:resident], %{
        turns_to: :main_chat,
        turn_bound: 1,
        owes_finish: false,
        unwakeable: :wait
      }),
      manifest("test.platform", "test-platform", [:platform], %{
        turns_to: :platform,
        turn_bound: 1,
        owes_finish: false,
        unwakeable: :wait
      })
    ]
  end

  defp manifest(key, verb, holders, run) do
    %{
      key: key,
      version: 1,
      plugin: "test-runs",
      verbs: [verb],
      artifact: :folder,
      holders: holders,
      guidance: if(run.turns_to == :platform, do: nil, else: "plugin_example"),
      variables: if(run.turns_to == :platform, do: [], else: @variables),
      state_files: [@state, @notes],
      opening: true,
      run_folder: true,
      run: run,
      nothing_to_do: true,
      settlement: true,
      impl: __MODULE__
    }
  end

  @impl true
  def opening(%{task: %{title: title}}) do
    if title =~ "[finish]",
      do: {:finish, "Nothing to open"},
      else: {:ok, %{"opened_at" => "2026-12-10T06:00"}}
  end

  @impl true
  def nothing_to_do(%{task: %{title: title}}),
    do: if(title =~ "[nothing]", do: {:yes, "the test says so"}, else: :no)

  @impl true
  def settle(%{household_id: h, task: %{number: n}, act: %{id: act}}) do
    key = {__MODULE__, :settled, h, n}
    :persistent_term.put(key, [act | :persistent_term.get(key, [])])

    if :persistent_term.get({__MODULE__, :fails, h, n}, false),
      do: {:error, "the test holds it"},
      else: :ok
  end

  @impl true
  def reads("hint", %{household_id: h, task: %{number: n}}) do
    if :persistent_term.get({__MODULE__, :noread, h, n}, false),
      do: {:error, "the test holds it back"},
      else: {:ok, "a hint from the plugin"}
  end

  def reads(name, _ctx), do: {:error, "no read #{name}"}

  @doc "Makes the task's `hint` read fail, or pass again."
  def hold_reads(h, n, held?), do: :persistent_term.put({__MODULE__, :noread, h, n}, held?)

  @doc "Makes the task's settlements fail, or pass again."
  def settle_fails(h, n, fails?), do: :persistent_term.put({__MODULE__, :fails, h, n}, fails?)

  @doc "The activities settled for the task, latest first."
  def settled(h, n), do: :persistent_term.get({__MODULE__, :settled, h, n}, [])
end
