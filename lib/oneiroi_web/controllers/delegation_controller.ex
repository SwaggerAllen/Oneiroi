defmodule OneiroiWeb.DelegationController do
  @moduledoc """
  A secondary's run, registered before `oneiroi-delegate` starts it and
  ended after (sunna#218, kumbukumbu#170). Only her primary coder's
  adapter token reaches either: a coder adapter of hers whose runtime is
  her primary; any other principal is told the resident is not there.
  """
  use OneiroiWeb, :controller

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.AgathosDaimon.AdapterPrincipal
  alias Oneiroi.AgathosDaimon.Error, as: ResidentError
  alias Oneiroi.Sunna
  alias OneiroiWeb.DelegationJSON
  alias OpenApiSpex.Schema

  tags(["adapters"])

  plug(:primary_only)

  operation(:register,
    summary:
      "Registers a run of her secondary coder for a step (sunna#218): the lease from the delegating turn's context, the step bound to that conversation, her secondary not limited, the worktree free and a place under her cap; each refusal names its check (details.refusal)",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the run", "application/json",
       %Schema{
         type: :object,
         properties: %{
           step: %Schema{type: :string},
           lease: %Schema{type: :string},
           worktree: %Schema{type: :string}
         },
         required: [:step, :lease, :worktree]
       }},
    responses: [
      created:
        {"registered", "application/json",
         %Schema{
           type: :object,
           properties: %{
             delegation_id: %Schema{type: :string},
             runtime: %Schema{type: :string},
             step: %Schema{type: :string},
             turn_ref: %Schema{type: :string},
             session_key: %Schema{type: :string},
             cap: %Schema{type: :integer},
             running: %Schema{type: :integer},
             fallback: %Schema{type: :boolean}
           }
         }}
    ]
  )

  def register(conn, %{"id" => id} = p) do
    case Sunna.delegation_register(id, Map.take(p, ~w(step lease worktree)), actor(conn)) do
      {:ok, registered} -> conn |> put_status(201) |> json(DelegationJSON.registered(registered))
      {:error, %{kind: kind} = e} -> error(conn, DelegationJSON.status(kind), e)
    end
  end

  operation(:finish,
    summary:
      "Records a run's end (sunna#218), once: a repeat answers the first. Answers her fallback and the late letter's fate: none (the delegating turn is still open), sent, held (its binding ended) or bell (the step's binding is gone)",
    parameters: [id: [in: :path, type: :string], delegation_id: [in: :path, type: :string]],
    request_body:
      {"the run's end", "application/json",
       %Schema{
         type: :object,
         properties: %{
           outcome: %Schema{type: :string, enum: ~w(done failed limited)},
           reason: %Schema{type: :string, nullable: true},
           model: %Schema{type: :string, nullable: true},
           started_at: %Schema{type: :string, format: :"date-time", nullable: true},
           ended_at: %Schema{type: :string, format: :"date-time", nullable: true},
           reset: %Schema{type: :string, format: :"date-time", nullable: true},
           brief: %Schema{type: :string, nullable: true},
           final_message: %Schema{type: :string, nullable: true},
           worker_session_id: %Schema{type: :string, nullable: true},
           worker_turn_id: %Schema{type: :string, nullable: true}
         },
         required: [:outcome]
       }},
    responses: [
      ok:
        {"ended", "application/json",
         %Schema{
           type: :object,
           properties: %{
             delegation_id: %Schema{type: :string},
             outcome: %Schema{type: :string},
             fallback: %Schema{type: :boolean},
             letter: %Schema{type: :string, enum: ~w(none sent held bell)}
           }
         }}
    ]
  )

  def finish(conn, %{"id" => id, "delegation_id" => delegation_id} = p) do
    case Sunna.delegation_finish(id, delegation_id, p, actor(conn)) do
      {:ok, ended} -> json(conn, ended)
      {:error, %{kind: kind} = e} -> error(conn, DelegationJSON.status(kind), e)
    end
  end

  defp primary_only(%{params: %{"id" => id}} = conn, _opts) do
    with %AdapterPrincipal{resident_id: ^id, role: "brain", adapter: name} <- adapter(conn),
         runtime when is_binary(runtime) <- AgathosDaimon.adapter_runtime(name),
         ^runtime <- AgathosDaimon.coders(id).primary do
      conn
    else
      _other ->
        conn
        |> error(
          404,
          ResidentError.new(
            :agathos_daimon_not_witnessed,
            :agathos_daimon_web_delegations_not_primary
          )
        )
        |> halt()
    end
  end
end
