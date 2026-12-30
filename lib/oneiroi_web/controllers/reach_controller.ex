defmodule OneiroiWeb.ReachController do
  @moduledoc """
  The household reach read (seshat/household#8): her witness asks, for
  up to 50 of her document paths, whether each could reach her house.
  It runs her promotion's own checks and writes nothing. Anyone who is
  not her witness gets the answer an unknown resident gives, from the
  witnessed plug, before anything is read.
  """
  use OneiroiWeb, :controller

  alias Oneiroi.Seshat
  alias OpenApiSpex.{Reference, Schema}

  tags(["resident"])

  plug(OneiroiWeb.Plugs.Witnessed, site: :agathos_daimon_web_reach_not_witnessed)

  operation(:show,
    summary:
      "Whether her documents could reach the house (seshat/household#8): each path's current committed version and its reach, open, promotable or held; it writes nothing, and held never says why",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the paths", "application/json",
       %Schema{
         type: :object,
         required: [:paths],
         properties: %{
           paths: %Schema{type: :array, items: %Schema{type: :string}, minItems: 1, maxItems: 50}
         }
       }},
    responses: [
      ok:
        {"each path's reach", "application/json",
         %Reference{"$ref": "#/components/schemas/HouseholdReach"}}
    ]
  )

  def show(conn, %{"id" => id} = params) do
    case Seshat.household_reach(id, params["paths"]) do
      {:ok, rows} -> json(conn, OneiroiWeb.ReachJSON.render(rows))
      {:error, e} -> error(conn, 422, e)
    end
  end
end
