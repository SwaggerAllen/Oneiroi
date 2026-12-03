defmodule OneiroiWeb.AdapterJSON do
  @moduledoc """
  The shape the adapters route answers with (spec §8; apsu#49): an
  adapter registered for the resident, as
  `OneiroiWeb.ResidentController.adapters/2` renders it. The adapter
  test holds the answer to it, and the client's `Adapter` is generated
  from it.
  """

  alias OpenApiSpex.Schema

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "Adapter" => %Schema{
        title: "Adapter",
        description:
          "An adapter registered for the resident (spec §8): a runtime that speaks for her (`brain`) or her hands (`reader`, `worker`).",
        type: :object,
        additionalProperties: false,
        required: [:adapter, :role, :registered_at, :revoked_at],
        properties: %{
          adapter: %Schema{type: :string},
          role: %Schema{type: :string},
          registered_at: %Schema{type: :string, format: :"date-time"},
          revoked_at: %Schema{type: :string, format: :"date-time", nullable: true}
        }
      }
    }
  end
end
