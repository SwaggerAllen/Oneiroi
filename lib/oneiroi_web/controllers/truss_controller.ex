defmodule OneiroiWeb.TrussController do
  @moduledoc """
  The witness's side of truss (truss#3, #6): register, list and revoke
  the daemons on his machines, and answer a coder's permission prompt.
  Only the account's own session or full-reach token: a scoped token (a
  daemon's `truss`, an `ops`) is refused here as everywhere.
  """
  use OneiroiWeb, :controller

  alias Oneiroi.Gaia.Principal
  alias Oneiroi.Truss
  alias OneiroiWeb.TrussJSON
  alias OpenApiSpex.Schema

  tags(["truss"])

  plug(:witness when action in [:index, :create, :delete, :answer])

  @registration %Schema{
    type: :object,
    properties: %{
      token_hash: %Schema{type: :string},
      machine: %Schema{type: :string},
      daemon_id: %Schema{type: :string, nullable: true},
      online: %Schema{type: :boolean},
      since: %Schema{type: :string, format: :"date-time", nullable: true},
      version: %Schema{type: :string, nullable: true}
    }
  }

  operation(:index,
    summary:
      "The truss daemons registered on the witness's machines, each online or offline since when",
    responses: [
      ok: {"registrations", "application/json", %Schema{type: :array, items: @registration}}
    ]
  )

  def index(%{assigns: %{principal: p}} = conn, _params),
    do: json(conn, Enum.map(Truss.daemons(p.account_id), &TrussJSON.registration/1))

  operation(:create,
    summary: "Register a truss daemon for a machine; its token is shown once",
    request_body:
      {"the machine", "application/json",
       %Schema{
         type: :object,
         required: [:machine],
         properties: %{machine: %Schema{type: :string}}
       }},
    responses: [
      created:
        {"the token and the registration", "application/json",
         %Schema{
           type: :object,
           properties: %{token: %Schema{type: :string}, registration: @registration}
         }}
    ]
  )

  def create(%{assigns: %{principal: p}} = conn, params) do
    case Truss.register_daemon(p.account_id, params["machine"], actor(conn)) do
      {:ok, token, registration} ->
        conn
        |> put_status(201)
        |> json(%{token: token, registration: TrussJSON.registration(registration)})

      {:error, e} ->
        error(conn, 422, e)
    end
  end

  operation(:delete,
    summary: "Revoke a truss daemon: its token, its socket; every other credential keeps working",
    parameters: [token_hash: [in: :path, type: :string]],
    responses: [no_content: "revoked"]
  )

  def delete(%{assigns: %{principal: p}} = conn, %{"token_hash" => hash}) do
    case Truss.revoke_daemon(p.account_id, hash, actor(conn)) do
      :ok -> send_resp(conn, 204, "")
      {:error, %{kind: :truss_no_such_daemon} = e} -> error(conn, 404, e)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:answer,
    summary:
      "Answer a coder's permission prompt; the first answer wins, a later one is told why it did nothing",
    parameters: [request_id: [in: :path, type: :string]],
    request_body:
      {"the decision", "application/json",
       %Schema{
         type: :object,
         required: [:decision],
         properties: %{decision: %Schema{type: :string, enum: ["allow", "deny"]}}
       }},
    responses: [
      ok:
        {"the outcome", "application/json",
         %Schema{
           type: :object,
           properties: %{
             outcome: %Schema{
               type: :string,
               enum: ["sent", "expired", "superseded", "answered_at_machine"]
             }
           }
         }}
    ]
  )

  def answer(%{assigns: %{principal: p}} = conn, %{"request_id" => id} = params) do
    case Truss.answer(p.account_id, id, params["decision"], actor(conn)) do
      {:ok, outcome} -> json(conn, %{outcome: outcome})
      {:error, %{kind: :truss_no_such_request} = e} -> error(conn, 404, e)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:release, false)

  # The daemon's release for setup (contract §12 Q1's lean): served from
  # TRUSS_RELEASE_DIR; setup checks the pinned hash. The path is never
  # the caller's: the target must be one of the three named, and the
  # file name is built from it.
  # sobelow_skip ["Traversal.SendFile"]
  def release(conn, %{"target" => target}) do
    case Truss.release(target) do
      {:ok, path} ->
        conn
        |> put_resp_content_type("application/gzip")
        |> send_file(200, path)

      {:error, e} ->
        error(conn, 404, e)
    end
  end

  # His own session, or a token with the account's whole reach.
  defp witness(%{assigns: %{principal: %Principal{scope: nil}}} = conn, _opts), do: conn

  defp witness(conn, _opts) do
    conn
    |> problem(
      403,
      :truss_witness_only,
      :web_truss_witness_only,
      "the witness's own session or token answers here"
    )
    |> halt()
  end
end
