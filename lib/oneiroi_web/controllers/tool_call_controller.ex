defmodule OneiroiWeb.ToolCallController do
  @moduledoc """
  A turn's tool calls opened raw (kumbukumbu#258): the witness's read.
  The server decides what he is given: a sealed turn or a private session
  she has not shared answers which it is, with no calls and no count.
  """
  use OneiroiWeb, :controller

  alias Oneiroi.Brain
  alias OneiroiWeb.ToolCallJSON
  alias OpenApiSpex.Reference

  tags(["memory"])

  plug(OneiroiWeb.Plugs.Witnessed, site: :agathos_daimon_web_tool_calls_not_witnessed)

  operation(:index,
    summary: "A turn's tool calls in order (kumbukumbu#258): number, tool, action, refused",
    parameters: [id: [in: :path, type: :string], turn_ref: [in: :path, type: :string]],
    responses: [
      ok:
        {"the calls", "application/json", %Reference{"$ref": "#/components/schemas/ToolCallList"}},
      not_found: "Not a turn of hers you can open"
    ]
  )

  def index(%{assigns: %{principal: p}} = conn, %{"id" => id, "turn_ref" => turn_ref}) do
    case Brain.tool_calls({:account, p.account_id}, id, turn_ref) do
      {:ok, list} -> json(conn, ToolCallJSON.list(list))
      :not_found -> absent(conn)
    end
  end

  operation(:show,
    summary:
      "One tool call whole (kumbukumbu#258, brain#227): arguments as emitted and as received, their comparison, the schema offered on that turn and the result as returned",
    parameters: [
      id: [in: :path, type: :string],
      turn_ref: [in: :path, type: :string],
      n: [in: :path, type: :integer, description: "the call's number in the turn, from 1"]
    ],
    responses: [
      ok: {"the call", "application/json", %Reference{"$ref": "#/components/schemas/ToolCall"}},
      not_found: "Not a turn of hers you can open, or past its last call"
    ]
  )

  def show(%{assigns: %{principal: p}} = conn, %{"id" => id, "turn_ref" => turn_ref, "n" => n}) do
    with {number, ""} when number > 0 <- Integer.parse(n),
         {:ok, call} <- Brain.tool_call({:account, p.account_id}, id, turn_ref, number) do
      json(conn, ToolCallJSON.call(call))
    else
      {:past, count} ->
        problem(
          conn,
          404,
          :not_found,
          :web_tool_call_past,
          "This turn has #{count} #{if count == 1, do: "call", else: "calls"}; there is no call #{n}."
        )

      _absent ->
        absent(conn)
    end
  end

  defp absent(conn),
    do: problem(conn, 404, :not_found, :web_tool_calls_absent, "Not available to you.")
end
