defmodule OneiroiWeb.RunnerController do
  @moduledoc """
  The runner's routes (brain#154 to #160): her witness reads and sets her
  runtime; the `runner` adapter on the witness's machine leases her
  turns, starts each for its context, says what it is doing, completes
  or fails it, and says it is alive. `OneiroiWeb.RunnerJSON`'s shapes
  are the contract the daemon (`sdk/runner/`) builds against.

  Who may call what: the runtime pair her witness alone
  (`Plugs.Witnessed`); every `runner/…` route her own `runner` token
  alone, its resident the path's (brain#155), which
  `OneiroiWeb.Plugs.RequirePrincipal` lets through to here and nowhere
  else.
  """
  use OneiroiWeb, :controller

  alias Oneiroi.AgathosDaimon.AdapterPrincipal
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Error
  alias OneiroiWeb.Params
  alias OpenApiSpex.Reference

  @witness [:runtime, :set_runtime]

  plug(
    OneiroiWeb.Plugs.Witnessed,
    [site: :agathos_daimon_web_runner_not_witnessed] when action in @witness
  )

  plug(:runner when action not in @witness)

  tags(["runner"])

  @id [in: :path, type: :string]
  @turn [in: :path, type: :string]

  operation(:runtime,
    summary:
      "What her turns run on: the platform or a runner, its backend, what happens while it is offline, whether her model may use one, and the runner's state (brain#154, #158)",
    parameters: [id: @id],
    responses: [
      ok:
        {"her runtime", "application/json",
         %Reference{"$ref": "#/components/schemas/ResidentRuntime"}}
    ]
  )

  def runtime(conn, %{"id" => id}) do
    case Brain.runtime(id) do
      {:ok, runtime} -> json(conn, runtime_json(runtime))
      failed -> respond(conn, failed)
    end
  end

  operation(:set_runtime,
    summary:
      "Her witness sets her runtime; `runner` is refused for a model that is not Anthropic's (brain#154)",
    parameters: [id: @id],
    request_body:
      {"the setting", "application/json",
       %Reference{"$ref": "#/components/schemas/ResidentRuntimeSet"}},
    responses: [
      ok:
        {"her runtime", "application/json",
         %Reference{"$ref": "#/components/schemas/ResidentRuntime"}}
    ]
  )

  def set_runtime(conn, %{"id" => id} = params) do
    case Brain.set_runtime(id, Map.take(params, ~w(runtime backend offline)), actor(conn)) do
      {:ok, runtime} -> json(conn, runtime_json(runtime))
      failed -> respond(conn, failed)
    end
  end

  operation(:next,
    summary:
      "Long-polls for her next turn and leases it to this runner (brain#156, #157); 204 when none came within `wait` seconds",
    parameters: [id: @id, wait: [in: :query, type: :integer]],
    responses: [
      ok:
        {"the leased turn", "application/json",
         %Reference{"$ref": "#/components/schemas/RunnerTurn"}},
      no_content: "nothing waiting"
    ]
  )

  def next(conn, %{"id" => id} = params) do
    wait = Params.integer(params["wait"], 0)

    case Brain.runner_next(id, name(conn), wait) do
      {:ok, turn} -> json(conn, turn_json(turn))
      :none -> send_resp(conn, 204, "")
    end
  end

  operation(:start,
    summary:
      "Starts a leased turn: its whole context as the platform's turn would be given it, and its opening words (brain#156, #159)",
    parameters: [id: @id, ref: @turn],
    responses: [
      ok:
        {"the context", "application/json",
         %Reference{"$ref": "#/components/schemas/RunnerContext"}}
    ]
  )

  def start(conn, %{"id" => id, "ref" => ref}) do
    case Brain.runner_start(id, ref, name(conn)) do
      {:ok, context} ->
        json(conn, %{
          turn_ref: context.turn_ref,
          system: context.system,
          opening: Enum.map(context.opening, &%{text: &1.text, at: &1.at})
        })

      failed ->
        respond(conn, failed)
    end
  end

  operation(:status,
    summary: "What the turn is doing, for the app's indicator; extends the lease (brain#156)",
    parameters: [id: @id, ref: @turn],
    request_body:
      {"the state", "application/json", %Reference{"$ref": "#/components/schemas/RunnerStatus"}},
    responses: [no_content: "told"]
  )

  def status(conn, %{"id" => id, "ref" => ref} = params) do
    case params["state"] do
      state when state in ~w(thinking tool) ->
        respond(conn, Brain.runner_status(id, ref, name(conn), state, params["tool"]))

      _other ->
        problem(
          conn,
          422,
          :brain_runner_setting_invalid,
          :web_runner_status_invalid,
          "state is thinking or tool"
        )
    end
  end

  operation(:complete,
    summary:
      "The turn's end: her closing words, captured into the turn's conversation (brain#159)",
    parameters: [id: @id, ref: @turn],
    request_body:
      {"what she said", "application/json",
       %Reference{"$ref": "#/components/schemas/RunnerComplete"}},
    responses: [no_content: "captured"]
  )

  def complete(conn, %{"id" => id, "ref" => ref} = params) do
    with reply when is_binary(reply) <- params["reply"],
         said when is_list(said) <- params["said"] || [],
         true <- Enum.all?(said, &is_binary/1),
         stopped when stopped in [nil, "ouroboros"] <- params["stopped"] do
      done = %{
        reply: reply,
        said: said,
        stopped: stopped,
        dropped: params["dropped"],
        usage: usage(params["usage"]),
        # The calls the kit saw Claude Code emit (brain#227); an older
        # kit sends none, and its turns say so.
        calls: kit_calls(params["calls"])
      }

      respond(conn, Brain.runner_complete(id, ref, name(conn), done))
    else
      _invalid ->
        problem(
          conn,
          422,
          :brain_runner_setting_invalid,
          :web_runner_complete_invalid,
          "reply is her words; said, a list of her earlier texts; stopped, ouroboros or null"
        )
    end
  end

  operation(:failed,
    summary:
      "The turn could not run here: leased again, held, run on the platform or refused, by her setting (brain#157, #158)",
    parameters: [id: @id, ref: @turn],
    request_body:
      {"why", "application/json", %Reference{"$ref": "#/components/schemas/RunnerFailed"}},
    responses: [
      ok:
        {"what was done with it", "application/json",
         %Reference{"$ref": "#/components/schemas/RunnerOutcome"}}
    ]
  )

  def failed(conn, %{"id" => id, "ref" => ref} = params) do
    with reason when reason in ~w(rate_limited model_unavailable crashed) <- params["reason"],
         {:ok, reset_at} <- instant(params["reset_at"]) do
      case Brain.runner_failed(id, ref, name(conn), reason, reset_at) do
        {:ok, outcome} -> json(conn, %{turn_ref: ref, outcome: outcome})
        failed -> respond(conn, failed)
      end
    else
      _invalid ->
        problem(
          conn,
          422,
          :brain_runner_setting_invalid,
          :web_runner_failed_invalid,
          "reason is rate_limited, model_unavailable or crashed; reset_at an ISO 8601 instant or null"
        )
    end
  end

  operation(:heartbeat,
    summary: "The runner is alive, and the turn it runs, if any, keeps its lease (brain#158)",
    parameters: [id: @id],
    request_body:
      {"the runner", "application/json",
       %Reference{"$ref": "#/components/schemas/RunnerHeartbeat"}},
    responses: [
      ok:
        {"when to send the next", "application/json",
         %Reference{"$ref": "#/components/schemas/RunnerAlive"}}
    ]
  )

  def heartbeat(conn, %{"id" => id} = params) do
    case params["backend"] do
      backend when backend in ~w(claude-code codex) ->
        beat = %{
          backend: backend,
          version: params["backend_version"],
          turn_ref: params["turn_ref"]
        }

        case Brain.runner_heartbeat(id, name(conn), beat) do
          {:ok, alive} -> json(conn, alive)
          failed -> respond(conn, failed)
        end

      _other ->
        problem(
          conn,
          422,
          :brain_runner_setting_invalid,
          :web_runner_heartbeat_invalid,
          "backend is claude-code or codex"
        )
    end
  end

  # Her own runner's token, its resident the path's (brain#155).
  defp runner(%{params: %{"id" => id}} = conn, _opts) do
    case adapter(conn) do
      %AdapterPrincipal{resident_id: ^id, role: "runner"} ->
        conn

      _other ->
        conn
        |> error(403, Error.new(:brain_runner_not_runner, :brain_runner_not_runner))
        |> halt()
    end
  end

  defp name(conn), do: adapter(conn).adapter

  defp runtime_json(r),
    do: %{
      runtime: r.runtime,
      backend: r.backend,
      offline: r.offline,
      eligible: r.eligible,
      runner: %{
        online: r.runner.online,
        last_seen_at: r.runner.last_seen_at,
        held: r.runner.held,
        limited_until: r.runner.limited_until,
        backend_version: r.runner.backend_version
      }
    }

  defp turn_json(t),
    do: %{
      turn_ref: t.turn_ref,
      kind: t.kind,
      purpose: t.purpose,
      session_key: t.session_key,
      model: t.model,
      backend_model: t.backend_model,
      lease_expires_at: t.lease_expires_at,
      answer_by: t.answer_by
    }

  defp usage(%{} = u),
    do: %{
      input_tokens: int(u["input_tokens"]),
      output_tokens: int(u["output_tokens"]),
      duration_ms: int(u["duration_ms"])
    }

  defp usage(_none), do: %{}

  defp int(n) when is_integer(n) and n >= 0, do: n
  defp int(_other), do: 0

  defp instant(nil), do: {:ok, nil}

  defp instant(text) when is_binary(text) do
    case DateTime.from_iso8601(text) do
      {:ok, at, _offset} -> {:ok, at}
      _invalid -> :error
    end
  end

  defp instant(_other), do: :error

  defp kit_calls(calls) when is_list(calls),
    do:
      for(
        %{"name" => name} = c <- calls,
        is_binary(name),
        do: Map.take(c, ["id", "name", "input"])
      )

  defp kit_calls(_none), do: nil
end
