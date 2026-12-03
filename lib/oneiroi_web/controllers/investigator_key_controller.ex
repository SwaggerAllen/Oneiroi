defmodule OneiroiWeb.InvestigatorKeyController do
  @moduledoc """
  A witness's investigator keys (kvasir#25; Andrew's q8 ruling): the
  public keys whose signatures custody accepts on a request for her
  records. Registered and retired from Settings beside the adapter
  tokens; claude-code's is one a machine.
  """
  use OneiroiWeb, :controller

  alias OpenApiSpex.Schema

  tags(["custody"])

  operation(:index,
    summary:
      "The investigator keys this witness registered, newest first: label, id, active, when; never the key",
    responses: [ok: {"keys", "application/json", %Schema{type: :array}}]
  )

  def index(%{assigns: %{principal: p}} = conn, _params),
    do: json(conn, Oneiroi.Kvasir.investigator_keys(p.account_id))

  operation(:create,
    summary: "Register an investigator's Ed25519 public key (32 bytes, base64) under a label",
    request_body:
      {"the key", "application/json",
       %Schema{
         type: :object,
         required: [:label, :public_key],
         properties: %{label: %Schema{type: :string}, public_key: %Schema{type: :string}}
       }},
    responses: [created: {"the key's id and label", "application/json", %Schema{type: :object}}]
  )

  def create(%{assigns: %{principal: p}} = conn, params) do
    case Oneiroi.Kvasir.register_investigator_key(
           p.account_id,
           params["label"],
           params["public_key"]
         ) do
      {:ok, key} -> conn |> put_status(201) |> json(key)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:delete,
    summary:
      "Retire an investigator key this witness registered: its signatures no longer verify",
    parameters: [id: [in: :path, type: :string]],
    responses: [no_content: "retired"]
  )

  def delete(%{assigns: %{principal: p}} = conn, %{"id" => id}) do
    case Oneiroi.Kvasir.retire_investigator_key(p.account_id, id) do
      :ok -> send_resp(conn, 204, "")
      {:error, e} -> error(conn, 404, e)
    end
  end
end
