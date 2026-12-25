defmodule Oneiroi.Brain.Runner do
  @moduledoc """
  A resident's turns on a runner (brain#154 to #159): the branch in her
  turn, and the turn's side of the board.

  `Oneiroi.Brain.Turn.run/5` asks `route/3` where the turn runs. On the
  platform nothing changes. On her runner the turn's own task (in her
  session, one turn at a time as ever, brain#45) puts the turn on the
  board (`Oneiroi.Brain.Runner.Board`) and waits there, holding its place
  in the session's queue, until the runner that leased it starts it,
  completes it or says it could not run it, or her setting sends it to
  the platform. Starting it opens the turn exactly as the platform's turn
  opens (`prepare`, compaction, the one assembly, the turn started
  broadcast), so what the runner is given is what the platform's model
  would be sent (brain#156); completing it captures the reply through the
  platform's own endings (`Oneiroi.Brain.Turn.Capture`), the once-only
  notices marked told as a platform turn marks them, and records the turn
  on the ledger at no cost (brain#159).

  A turn is only ever run once: before it is started, falling back opens
  it on the platform; after, falling back sends the platform's model the
  context already opened.
  """
  use Boundary,
    deps: [
      Oneiroi.Brain.Error,
      Oneiroi.Brain.Live,
      Oneiroi.Brain,
      Oneiroi.Brain.Tools,
      Oneiroi.AgathosDaimon,
      Oneiroi.Nisaba,
      Oneiroi.Sunna
    ],
    exports: [
      Board,
      Service
    ]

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
      {:brain_runner_turn_stopped, "the turn was stopped (brain#61, brain#207)",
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

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Live
  alias Oneiroi.Brain.Runner.Board
  alias Oneiroi.Brain.Runner.Models
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Tools.SurfaceKind
  alias Oneiroi.Config
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Result

  require Logger

  @runtimes ~w(platform runner)
  @backends ~w(claude-code codex)
  @offline ~w(dont_accept fall_back)

  @doc "The runtimes, backends and offline settings a witness may name (brain#154, #158)."
  @spec choices() :: %{runtimes: [String.t()], backends: [String.t()], offline: [String.t()]}
  def choices, do: %{runtimes: @runtimes, backends: @backends, offline: @offline}

  @doc "Her runtime setting as her row holds it."
  @spec setting(map()) :: %{runtime: String.t(), backend: String.t(), offline: String.t()}
  def setting(row),
    do: %{
      runtime: Map.get(row, :runtime) || "platform",
      backend: Map.get(row, :runtime_backend) || "claude-code",
      offline: Map.get(row, :runtime_offline) || "dont_accept"
    }

  @doc """
  Where her next turn runs: `:platform`, or `{:runner, entry}` with what
  the board is told of it. Her setting says runner and her model can run
  there; a model that cannot runs on the platform, the setting kept and
  the bell saying so (brain#154). Under `fall_back` with the runner away,
  the platform (brain#158).
  """
  @spec route(map(), String.t(), keyword()) :: :platform | {:runner, map()}
  def route(row, resident_id, opts) do
    setting = setting(row)
    model = row.chat_model || Config.fetch!(:brain, :chat_model)

    with "runner" <- setting.runtime,
         {:ok, resolved} <- Models.resolve(model, setting.backend),
         false <- setting.offline == "fall_back" and away?(resident_id) do
      {:runner,
       %{
         resident_id: resident_id,
         kind: if(Keyword.get(opts, :as) == :note, do: "wake", else: "chat"),
         purpose: to_string(Keyword.get(opts, :purpose, :chat)),
         surface_kind: SurfaceKind.normalize(opts[:surface_kind]),
         surface_additions: Keyword.get(opts, :surface_additions, []),
         wake_refs: Keyword.get(opts, :wake_refs, %{}),
         model: resolved.model,
         backend_model: resolved.backend_model,
         backend: setting.backend,
         prices: Map.take(resolved, [:input_nanos, :output_nanos]),
         offline: setting.offline,
         answer_by: Keyword.get(opts, :answer_by)
       }}
    else
      _platform -> :platform
    end
  end

  # Away, or at its plan's limit (brain#158): the same to her setting.
  defp away?(resident_id) do
    state = Board.state(resident_id, Clock.now())
    not state.online or state.limited_until != nil
  end

  @typedoc "The turn's endings the runner's turn closes through (`Oneiroi.Brain.Turn.Capture` and its kin)."
  @type endings :: %{
          conclude: (term(), map() -> term()),
          record: (map(), String.t(), list(), non_neg_integer() -> map()),
          calls: (map(), list(), list() | nil -> map())
        }

  @doc """
  Runs the turn on her runner, in the turn's task: on the board until it
  ends. `open` opens the turn (`{turn, messages}`), once, when the runner
  starts it or the platform takes it; `platform` runs an opened turn, or
  opens and runs one, on the platform's own loop. `endings` are the
  turn's own: how it concludes, records its opened surface and keeps its
  calls, passed in so the runner never reaches back into the turn.
  """
  @spec run(map(), (-> {map(), list()}), (nil | {map(), list()} -> term()), endings()) :: term()
  def run(entry, open, platform, endings) do
    :ok = Board.post(entry, self(), Clock.now())

    wait(%{
      entry: entry,
      open: open,
      platform: platform,
      endings: endings,
      opened: nil,
      lease: nil,
      mcp: nil
    })
  end

  defp wait(s) do
    receive do
      {:runner_lease, lease} ->
        wait(%{s | lease: lease, mcp: nil})

      {:runner, {:listing, lease}, reply} ->
        list_tools(s, lease, reply)

      # Her budget line read as the platform's call reads it, when the
      # turn would run (brain#160's fourth answer): spent, the turn ends
      # as a platform turn's budget stop does, and the runner is told.
      {:runner, :start, reply} ->
        start(opened(s), reply)

      {:runner, {:safe_word, held}, reply} ->
        missing_words(s, held, reply)

      {:runner, {:complete, done}, reply} ->
        result = complete(s, done)
        answer(reply, :ok)
        result

      {:runner, :fall_back, reply} ->
        answer(reply, :ok)
        s.platform.(s.opened)

      {:runner, {:refuse, error}, reply} ->
        turn = ending_turn(s)
        answer(reply, :ok)
        s.endings.conclude.({{:error, error}, turn}, turn)

      # Her witness's Stop (brain#61): her runner is refused the turn by
      # name, and what was said, nothing yet, is kept with the line.
      {:brain_stop, by} ->
        case Board.stop(s.entry.resident_id, s.entry.turn_ref) do
          {:safe_word, held} ->
            missing_words(s, held, nil)

          :ok ->
            turn = ending_turn(s)
            s.endings.conclude.({{:stopped, by, ""}, turn}, turn)
        end
    end
  end

  defp start(%{opened: {%{dropped_call: _}, []}} = s, reply) do
    turn = ending_turn(s)

    answer(
      reply,
      {:error,
       Error.new(:brain_runner_turn_stopped, :brain_runner_flush_stopped, turn_ref: turn.turn_ref)}
    )

    s.endings.conclude.({{:stopped, :safe_word, ""}, turn}, turn)
  end

  defp start(s, reply) do
    {turn, messages} = s.opened

    case Nisaba.check_budget(turn.resident_id, turn.purpose) do
      :ok ->
        if Map.get(turn, :common_us),
          do:
            Oneiroi.Apsu.common_delivery(
              turn.turn_ref,
              :runner,
              nil,
              s.entry.backend,
              turn.common_us,
              turn.injections
            )

        answer(reply, {:ok, context(turn, messages)})
        wait(s)

      {:error, stop} ->
        answer(reply, {:error, stop})
        turn = ending_turn(s)
        s.endings.conclude.({{:error, stop}, turn}, turn)
    end
  end

  defp missing_words(s, held, reply) do
    done = %{
      reply: "(her words before the stop did not come back from her runner)",
      cause: held.stopped,
      tools: held.tools
    }

    result = complete(s, done)
    answer(reply, :ok)
    result
  end

  # The board can lease a turn before start. Serialize the first listing in
  # the turn task so concurrent requests and capture all use the same value.
  defp list_tools(%{lease: lease} = s, lease, reply) do
    turn = if s.opened, do: elem(s.opened, 0), else: s.entry
    tools = s.mcp || Tools.mcp_listing(turn)
    answer(reply, {:ok, tools})
    wait(%{s | mcp: tools})
  end

  defp list_tools(s, _expired, reply) do
    answer(
      reply,
      {:error,
       Error.new(:brain_runner_lease_lapsed, :brain_runner_listing_lease_lapsed,
         turn_ref: s.entry.turn_ref
       )}
    )

    wait(s)
  end

  defp ending_turn(s) do
    {turn, _messages} = opened(s).opened
    s.endings.record.(turn, "opened", s.mcp || [], 0)
  end

  defp opened(%{opened: nil} = s) do
    {turn, messages} = s.open.()

    :ok =
      Board.put_surface(
        turn.resident_id,
        turn.turn_ref,
        Map.take(turn, [:surface, :started_at, :dropped_call, :wake_refs])
      )

    %{s | opened: {turn, messages}}
  end

  defp opened(s), do: s

  defp answer(nil, _value), do: :ok
  defp answer({pid, tag}, value), do: send(pid, {tag, value})

  @doc """
  Asks a waiting turn's task to do `what` and waits for its word: the
  runner routes' way into the turn. `{:error, gone}` when the task ended
  first.
  """
  @spec ask(pid(), term(), timeout()) :: term()
  def ask(pid, what, timeout) do
    tag = Process.monitor(pid)
    send(pid, {:runner, what, {self(), tag}})

    receive do
      {^tag, value} ->
        Process.demonitor(tag, [:flush])
        value

      {:DOWN, ^tag, :process, _pid, _reason} ->
        {:error, Error.new(:brain_runner_no_such_turn, :brain_runner_turn_ended)}
    after
      timeout ->
        Process.demonitor(tag, [:flush])
        {:error, Error.new(:brain_runner_no_such_turn, :brain_runner_turn_unanswered)}
    end
  end

  @doc """
  The turn's context as the runner is given it (brain#156, #159): every
  message the platform's model would be sent, the opening batch apart.
  `system` is each message before the opening, in order, a system
  message as its text and any other as `[role] text`, one blank line
  between; `opening` is the batch that opens it (brain#66), each with
  when it was said. Rendering the messages the platform's loop sends the
  same way gives the same bytes (the parity test).
  """
  @spec context(map(), list()) :: map()
  def context(turn, messages) do
    batch = Map.get(turn, :batch, 1)
    {before, opening} = Enum.split(messages, -batch)
    times = Enum.map(Map.get(turn, :earlier, []), & &1.sent_at) ++ [turn.started_at]

    %{
      turn_ref: turn.turn_ref,
      system: render(before),
      opening:
        opening
        |> Enum.zip(times)
        |> Enum.map(fn {m, at} -> %{text: to_string(m.content), at: at} end)
    }
  end

  @doc "Messages as the runner's `system` text (`context/2`)."
  @spec render(list()) :: String.t()
  def render(messages), do: Enum.map_join(messages, "\n\n", &line/1)

  defp line(%{role: :system, content: content}), do: to_string(content)
  defp line(%{role: role, content: content}), do: "[#{role}] #{content}"

  # Her reply through the platform's own endings, her tool calls as the
  # MCP server recorded them, and the turn on the ledger under the exact
  # version that ran, priced at the catalog's API price (brain#160). Each
  # of her texts between tool rounds is its own message, before the
  # reply, which comes last and alone (brain#159): a wake's closing
  # message (kumbukumbu#77) is the reply, never her narration before it.
  defp complete(s, done) do
    entry = s.entry
    turn = ending_turn(s)

    said =
      for text <- Map.get(done, :said, []), String.trim(text) != "", do: spoke(turn, entry, text)

    calls = Map.get(done, :tools, [])

    families =
      Enum.reduce(calls, SurfaceKind.families_of(turn), fn call, families ->
        Enum.reduce(Map.get(call, :surface_families, []), families, &MapSet.put(&2, &1))
      end)

    tools = Enum.map(calls, &Map.drop(&1, [:surface_families, :call]))
    received = for %{call: %{} = call} <- calls, do: call

    turn = %{
      turn
      | tools: turn.tools ++ tools ++ said,
        model: entry.model
    }

    turn = turn |> SurfaceKind.put_families(families) |> with_calls(s, received, done)
    text = done.reply
    usage = Map.get(done, :usage) || %{}

    case Nisaba.record_runner(
           turn.resident_id,
           turn.purpose,
           entry.model,
           usage,
           priced(usage, entry.prices),
           turn.resident
         ) do
      :ok ->
        :ok

      {:error, error} ->
        Logger.error(
          "brain: a runner turn was not recorded on the ledger (#{turn.turn_ref})",
          [component: "brain"] ++ Oneiroi.Error.metadata(error)
        )
    end

    case {done.cause, Map.get(done, :stopped)} do
      {{:safe_word, label}, _} -> stopped(s, turn, text, label)
      {_, "ouroboros"} -> stopped(s, turn, text, kit_label(done[:dropped]))
      _ -> s.endings.conclude.({{:ok, %Result{content: text, model: turn.model}}, turn}, turn)
    end
  end

  # Her calls as kept (brain#227): what reached the MCP endpoint, paired
  # with what the kit says Claude Code emitted; an older kit sends none.
  defp with_calls(turn, s, received, done),
    do: s.endings.calls.(turn, received, Map.get(done, :calls))

  defp stopped(s, turn, text, label) do
    s.endings.conclude.({{:stopped, :safe_word, text}, Map.put(turn, :dropped_call, label)}, turn)
  end

  defp kit_label(%{"name" => name, "input" => raw}) when is_binary(name) and is_binary(raw),
    do: Tools.call_label(String.replace_prefix(name, "mcp__oneiroi__", ""), raw)

  defp kit_label(_), do: nil

  defp spoke(turn, entry, text),
    do: %{
      role: :assistant,
      content: text,
      sent_at: Clock.now(),
      actor: Oneiroi.Actor.new(:resident, turn.resident_id, entry.model),
      refusal: false
    }

  @doc "A runner turn's equivalent cost: its reported tokens at the catalog's API price for the version that ran (brain#160)."
  @spec priced(map(), map()) :: non_neg_integer()
  def priced(usage, prices) do
    (Map.get(usage, :input_tokens) || 0) * (prices[:input_nanos] || 0) +
      (Map.get(usage, :output_tokens) || 0) * (prices[:output_nanos] || 0)
  end

  @doc "Says what a runner turn is doing, for the app's indicator, as the platform's turn does."
  @spec status(map(), String.t(), String.t() | nil) :: :ok
  def status(entry, state, tool) do
    turn = %{
      resident_id: entry.resident_id,
      session_key: entry.session_key,
      turn_ref: entry.turn_ref
    }

    Live.status(turn, state, if(tool, do: %{tool: tool}))
    :ok
  end
end
