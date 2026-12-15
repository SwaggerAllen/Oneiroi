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
  alias OpenApiSpex.{Reference, Schema}

  tags(["truss"])

  plug(:witness when action in [:index, :create, :delete, :answer, :retry_start])

  # Named by a literal reference (apsu#45), never by calling TrussJSON at
  # compile time, so the controller stays off the compile-connected ratchet.
  @registration %Reference{"$ref": "#/components/schemas/TrussRegistration"}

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
       %Reference{"$ref": "#/components/schemas/TrussRegister"}},
    responses: [
      created:
        {"the token and the registration", "application/json",
         %Reference{"$ref": "#/components/schemas/TrussRegistered"}}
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
      {"the decision", "application/json", %Reference{"$ref": "#/components/schemas/TrussAnswer"}},
    responses: [
      ok:
        {"the outcome", "application/json",
         %Reference{"$ref": "#/components/schemas/TrussAnswered"}}
    ]
  )

  def answer(%{assigns: %{principal: p}} = conn, %{"request_id" => id} = params) do
    case Truss.answer(p.account_id, id, params["decision"], actor(conn)) do
      {:ok, outcome} -> json(conn, %{outcome: outcome})
      {:error, %{kind: :truss_no_such_request} = e} -> error(conn, 404, e)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:retry_start,
    summary:
      "Try again on her coder's start (truss#10): the wake with no session key considered once, past a parked start; answers what it did",
    parameters: [id: [in: :path, type: :string]],
    responses: [
      ok:
        {"what it did", "application/json",
         %Reference{"$ref": "#/components/schemas/TrussRetried"}}
    ]
  )

  def retry_start(%{assigns: %{principal: p}} = conn, %{"id" => id}) do
    case Truss.retry_start(p.account_id, id) do
      {:ok, result} -> json(conn, %{result: result})
      {:error, e} -> error(conn, 404, e)
    end
  end

  operation(:release_manifest, false)

  # The daemon's releases (truss#3), written by the image's own truss
  # stage: the manifest names this build's version and each binary's
  # SHA-256, which setup and the daemon's update check read. It changes
  # with each build, so it is revalidated every time, by its ETag.
  def release_manifest(conn, _params) do
    case Truss.release_manifest() do
      {:ok, %{body: body}} ->
        conn
        |> put_resp_header("cache-control", "no-cache")
        |> cached(etag(:crypto.hash(:sha256, body) |> Base.encode16(case: :lower)), fn conn ->
          conn |> put_resp_content_type("application/json") |> send_resp(200, body)
        end)

      {:error, e} ->
        error(conn, 404, e)
    end
  end

  operation(:release, false)

  # One target's binary of the manifest's version, at a path that names
  # that build for good: cached as immutable, its ETag its SHA-256. The
  # path is never the caller's: only the manifest's version and one of
  # its targets are served, and the file name is built from them.
  # sobelow_skip ["Traversal.SendFile"]
  def release(conn, %{"version" => version, "target" => target}) do
    case Truss.release(version, target) do
      {:ok, %{path: path, sha256: sha}} ->
        conn
        |> put_resp_header("cache-control", "public, max-age=31536000, immutable")
        |> cached(etag(sha), fn conn ->
          conn
          |> put_resp_content_type("application/octet-stream", nil)
          |> put_resp_header(
            "content-disposition",
            ~s(attachment; filename="oneiroi-truss-#{target}")
          )
          |> send_file(200, path)
        end)

      {:error, e} ->
        error(conn, 404, e)
    end
  end

  defp etag(hex), do: ~s("#{hex}")

  # A request already holding this ETag is answered 304 with no body.
  defp cached(conn, etag, send) do
    conn = put_resp_header(conn, "etag", etag)

    if etag in get_req_header(conn, "if-none-match"),
      do: send_resp(conn, 304, ""),
      else: send.(conn)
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
