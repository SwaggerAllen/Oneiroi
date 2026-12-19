defmodule OneiroiWeb.ToolUseController do
  @moduledoc "Tool-use reports (brain#214). The household follows the authenticated witness."
  use OneiroiWeb, :controller

  alias Oneiroi.Brain
  alias OpenApiSpex.Schema

  tags(["tool use"])

  plug(
    OneiroiWeb.Plugs.Witnessed,
    [site: :agathos_daimon_web_tool_use_not_witnessed] when action == :show
  )

  plug(
    OneiroiWeb.Plugs.Operator,
    [site: :web_tool_use_not_operator, meaning: "platform tool-use sums are for operators"]
    when action == :platform
  )

  @report {"Tool-use counts by UTC day or month", "application/json",
           %Schema{
             type: :object,
             properties: %{
               counts: %Schema{
                 type: :array,
                 items: %Schema{
                   type: :object,
                   properties: %{
                     period: %Schema{type: :string},
                     family: %Schema{type: :string},
                     action: %Schema{type: :string},
                     kind: %Schema{type: :string},
                     outcome: %Schema{type: :string},
                     model: %Schema{type: :string},
                     turn_kind: %Schema{type: :string},
                     calls: %Schema{type: :integer}
                   }
                 }
               }
             }
           }}

  operation(:show,
    summary: "Read counts while the witness switch permits",
    parameters: [id: [in: :path, type: :string]],
    responses: [ok: @report, forbidden: "Agreement withholds this read"]
  )

  def show(conn, %{"id" => id}) do
    case Brain.tool_use({:witness, id}) do
      nil ->
        problem(
          conn,
          403,
          :switched_off,
          :web_tool_use_off,
          "Your agreement does not give you this read."
        )

      counts ->
        report(conn, counts)
    end
  end

  operation(:household,
    summary: "Sum participating members of your household",
    responses: [ok: @report]
  )

  def household(conn, _params),
    do: report(conn, Brain.tool_use({:household, conn.assigns.principal.account_id}))

  operation(:platform,
    summary: "Sum participating residents without identifiers",
    responses: [ok: @report]
  )

  def platform(conn, _params), do: report(conn, Brain.tool_use(:platform))

  defp report(conn, counts),
    do: conn |> put_resp_header("cache-control", "no-store") |> json(%{counts: counts})
end
