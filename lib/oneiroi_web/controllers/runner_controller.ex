defmodule OneiroiWeb.RunnerController do
  @moduledoc """
  The runner's routes, declared ahead of their build (brain#154 to #160):
  her witness reads and sets her runtime; the `runner` adapter on the
  witness's machine leases her turns, starts each for its context, says
  what it is doing, completes or fails it, and says it is alive. Every
  action answers 501 `brain_runner_not_built` until the platform's side
  lands; the operations and `OneiroiWeb.RunnerJSON`'s shapes are the
  contract both sides build against.

  Who may call what, once built: the runtime pair her witness alone
  (`Plugs.Witnessed`); every `runner/…` route her own `runner` token
  alone, its resident the path's (brain#155).
  """
  use OneiroiWeb, :controller

  alias OpenApiSpex.Reference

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

  def runtime(conn, _params), do: not_built(conn)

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

  def set_runtime(conn, _params), do: not_built(conn)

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

  def next(conn, _params), do: not_built(conn)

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

  def start(conn, _params), do: not_built(conn)

  operation(:status,
    summary: "What the turn is doing, for the app's indicator; extends the lease (brain#156)",
    parameters: [id: @id, ref: @turn],
    request_body:
      {"the state", "application/json", %Reference{"$ref": "#/components/schemas/RunnerStatus"}},
    responses: [no_content: "told"]
  )

  def status(conn, _params), do: not_built(conn)

  operation(:complete,
    summary:
      "The turn's end: her closing words, captured into the turn's conversation (brain#159)",
    parameters: [id: @id, ref: @turn],
    request_body:
      {"what she said", "application/json",
       %Reference{"$ref": "#/components/schemas/RunnerComplete"}},
    responses: [no_content: "captured"]
  )

  def complete(conn, _params), do: not_built(conn)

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

  def failed(conn, _params), do: not_built(conn)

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

  def heartbeat(conn, _params), do: not_built(conn)

  defp not_built(conn),
    do:
      problem(
        conn,
        501,
        :brain_runner_not_built,
        :web_runner_not_built,
        "the runner's routes are declared (brain#154) and not yet built"
      )
end
