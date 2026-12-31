defmodule Oneiroi.Brain.Runner do
  @moduledoc """
  A resident's turns on a runner (brain#154 to #159;
  `systems/brain/runner.md`): where her turn runs, the board, and the
  runner's side of the service. This module is the subsystem's facade;
  the routing is `Oneiroi.Brain.Runner.Routing`.
  """
  use Boundary,
    deps: [
      Oneiroi.Brain.Error,
      Oneiroi.Brain.Live,
      Oneiroi.Brain.Tools,
      Oneiroi.AgathosDaimon,
      Oneiroi.Nisaba,
      Oneiroi.Sunna
    ],
    exports: []

  use Oneiroi.Subsystem, system: :brain, slug: :runner

  # What this subsystem declares to the system's registries (apsu#93),
  # gathered by Oneiroi.Brain's own callbacks.

  @doc false
  def config,
    do: [
      {:runner_lease_seconds, "BRAIN_RUNNER_LEASE_SECONDS",
       cast: :integer,
       default: "120",
       tag: :bound,
       usage:
         "how long a runner holds a turn it leased before the turn goes back to the queue (brain#157), unless a start, a status or a heartbeat naming it extends it; two heartbeats' worth and more, a guess"},
      {:runner_lapses, "BRAIN_RUNNER_LAPSES",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "how many times a turn's lease may lapse (or its run crash) before the turn fails rather than going back to the queue (brain#157); a guess"},
      {:runner_wait_seconds, "BRAIN_RUNNER_WAIT_SECONDS",
       cast: :integer,
       default: "25",
       tag: :bound,
       usage:
         "the longest one runner poll for her next turn waits before answering none (brain#156), under common proxies' idle timeouts; a bound"},
      {:runner_heartbeat_seconds, "BRAIN_RUNNER_HEARTBEAT_SECONDS",
       cast: :integer,
       default: "30",
       tag: :bound,
       usage:
         "how often a runner is asked to say it is alive (brain#158, `RunnerAlive.every_seconds`); a guess"},
      {:runner_silence_seconds, "BRAIN_RUNNER_SILENCE_SECONDS",
       cast: :integer,
       default: "90",
       tag: :bound,
       usage:
         "how long a runner may go unheard before it counts as offline (brain#158): three heartbeats; a bound"},
      {:runner_limit_seconds, "BRAIN_RUNNER_LIMIT_SECONDS",
       cast: :integer,
       default: "900",
       tag: :bound,
       usage:
         "how long a rate limit a runner reports without a reset time holds her turns (brain#158); a guess"},
      {:runner_slots_max, "BRAIN_RUNNER_SLOTS_MAX",
       cast: :integer,
       default: "4",
       tag: :bound,
       usage:
         "the most of one resident's turns her runner runs at once (brain#171, #173), whatever her work line's places: the slots her runner is told, and the leases the board gives one adapter, are her places and one more for her chat, never above this; a bound on one witness's machine and subscription, a guess"},
      {:runner_sweep_ms, "BRAIN_RUNNER_SWEEP_MS",
       cast: :integer,
       default: "5000",
       tag: :bound,
       usage:
         "how often the runner's board lapses leases past their time and falls back what her setting says to (brain#157, #158); 0 turns the sweep off, as the suite does, which sweeps by hand"}
    ]

  @doc false
  def errors,
    do: [
      {:brain_runner_offline,
       "her runner is away (or at its plan's limit) and her setting is not to take messages meanwhile (brain#158)",
       remedy:
         "send it when her runner is back; her witness may set her runtime to fall back instead"},
      {:brain_runner_setting_invalid,
       "a runtime is platform or runner, a backend claude-code, and while away dont_accept or fall_back (brain#154, #160)",
       remedy: "name one of each"},
      {:brain_runner_backend_unbuilt, "that backend is reserved and not built yet (brain#154)",
       remedy: "use claude-code"},
      {:brain_runner_model_not_anthropic,
       "her model is not an Anthropic model, so a Claude Code runner cannot run it (brain#154)",
       remedy: "pin an Anthropic model first, or keep her on the platform"},
      {:brain_runner_model_unresolved,
       "her model floats, and the catalog lists no exact version of its family for the runner to run (brain#160)",
       remedy: "refresh the catalog, or pin an exact version"},
      {:brain_runner_model_unpriced,
       "the catalog has no price for her model, so a runner's turns could not be counted against her budgets (brain#160)",
       remedy: "refresh the catalog, or pin a model it prices"},
      {:brain_runner_no_such_turn,
       "no turn of hers by that ref is waiting for a runner (brain#157)",
       remedy: "ask for the next turn"},
      {:brain_runner_lease_lapsed,
       "the turn's lease is not this runner's: it lapsed and the turn went back to the queue, or another runner holds it (brain#157)",
       remedy: "drop the run and ask for the next turn"},
      {:brain_runner_turn_stopped, "the turn was stopped (brain#61, brain/turn#2)",
       remedy: "end the run; the stop is already captured"},
      {:brain_runner_lapsed,
       "the turn's lease lapsed more times than the bound allows, so the turn failed (brain#157)",
       remedy: "check the runner on her witness's machine, then retry the turn"},
      {:brain_runner_model_unavailable,
       "the runner's backend could not run her model (brain#157)",
       remedy: "check the backend's model access on her witness's machine, then retry the turn"},
      {:brain_runner_not_runner, "that token is not her runner's (brain#155)",
       remedy: "register a runner adapter for her and use its token"}
    ]

  @doc false
  def processes, do: [{:brain_runner_board, :local}]

  @doc false
  def children,
    do: [
      # The turns waiting for a runner, and its presence (brain#157).
      Oneiroi.Brain.Runner.Board
    ]

  @doc false
  def pubsub_topics, do: [:runner]

  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Runner.Routing
  alias Oneiroi.Brain.Runner.Service

  @doc "See `Oneiroi.Brain.Runner.Service.accepting/1`."
  defexport(accepting(resident_id), do: Service.accepting(resident_id))

  @doc "Her runtime as her witness reads it (`ResidentRuntime`)."
  defexport(runtime(resident_id), do: Service.runtime(resident_id))

  @doc "See `Oneiroi.Brain.Runner.Service.set_runtime/3`."
  defexport(set_runtime(resident_id, attrs, actor),
    do: Service.set_runtime(resident_id, attrs, actor)
  )

  @doc "The next turn for her runner, leased to `adapter` while it holds fewer than her runner's places (brain#173), or `:none` after `wait` seconds at most."
  defexport(next(resident_id, adapter, wait), do: Service.next(resident_id, adapter, wait))

  @doc "Starts a leased turn: its context, opened as the platform's turn opens."
  defexport(start(resident_id, ref, adapter), do: Service.start(resident_id, ref, adapter))

  @doc "What a leased turn is doing, said to the app; the lease extended."
  defexport(status(resident_id, ref, adapter, state, tool),
    do: Service.status(resident_id, ref, adapter, state, tool)
  )

  @doc "Ends a leased turn with her words: captured into its conversation."
  defexport(complete(resident_id, ref, adapter, done),
    do: Service.complete(resident_id, ref, adapter, done)
  )

  @doc "The runner could not run a leased turn: what was done with it (`RunnerOutcome.outcome`)."
  defexport(failed(resident_id, ref, adapter, reason, reset_at),
    do: Service.failed(resident_id, ref, adapter, reason, reset_at)
  )

  @doc "The runner is alive: when to say so next, whether her turns still run there, and how many it may run at once (brain#171)."
  defexport(heartbeat(resident_id, adapter, beat),
    do: Service.heartbeat(resident_id, adapter, beat)
  )

  @doc "See `Oneiroi.Brain.Runner.Service.turn_for/5`."
  defexport(turn_for(resident_id, adapter, named, pinned, label),
    do: Service.turn_for(resident_id, adapter, named, pinned, label)
  )

  @doc "Ask the turn task for this lease's listing without opening its context."
  defexport(listing(resident_id, adapter, named, pinned),
    do: Service.listing(resident_id, adapter, named, pinned)
  )

  @doc "Keeps a tool call her runner turn made through MCP, captured with the turn as the platform's are."
  defexport(tool_called(resident_id, ref, record),
    do: Service.tool_called(resident_id, ref, record)
  )

  @doc "See `Oneiroi.Brain.Runner.Routing.route/3`."
  defexport(route(row, resident_id, opts), do: Routing.route(row, resident_id, opts))

  @doc "See `Oneiroi.Brain.Runner.Routing.run/4`."
  defexport(run(entry, open, platform, endings), do: Routing.run(entry, open, platform, endings))
  @doc "The refusal of a token that is not the resident's own runner's (brain#155)."
  @spec not_runner() :: Oneiroi.Error.t()
  defexport(not_runner(), do: Error.new(:brain_runner_not_runner, :brain_runner_not_runner))
end
