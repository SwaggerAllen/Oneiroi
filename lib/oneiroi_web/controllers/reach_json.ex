defmodule OneiroiWeb.ReachJSON do
  @moduledoc """
  The shape the household reach read answers with (seshat/household#8;
  apsu#49): for one resident, each path asked, its current committed
  version and its reach, her household the audience. The client's
  `HouseholdReach` is generated from it, and the reach test holds the
  answer to it.
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "HouseholdReach" => %Schema{
        title: "HouseholdReach",
        description:
          "Whether a resident's documents could reach her house (seshat/household#8): each path asked, in the order asked. Advice, never permission: her promotion is checked again when she makes it.",
        type: :object,
        additionalProperties: false,
        required: [:documents],
        properties: %{
          documents: %Schema{
            type: :array,
            items: %Reference{"$ref": "#/components/schemas/HouseholdReachDocument"}
          }
        }
      },
      "HouseholdReachDocument" => %Schema{
        title: "HouseholdReachDocument",
        description:
          "One path's reach: `open`, that commit already published to the house; `promotable`, her promotion of it at that commit would pass every check a promotion makes; `held`, it would be refused, or the path has no committed version. `held` never says why.",
        type: :object,
        additionalProperties: false,
        required: [:path, :commit, :reach],
        properties: %{
          path: %Schema{type: :string, description: "the path as asked"},
          commit: %Schema{
            type: :string,
            nullable: true,
            description:
              "the path's current committed version, in full; null when it has none, or when it is held"
          },
          reach: %Schema{type: :string, enum: ~w(open promotable held)}
        }
      }
    }
  end

  @doc "The answer, one row a path."
  @spec render([map()]) :: map()
  def render(rows),
    do: %{documents: Enum.map(rows, &Map.take(&1, [:path, :commit, :reach]))}
end
