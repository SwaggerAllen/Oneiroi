defmodule OneiroiWeb.ResidentJSON do
  @moduledoc """
  What the resident routes answer with (apsu#45, apsu#49): a resident's
  row as `OneiroiWeb.ResidentController` builds it. `schemas/0` says
  what it is, so the OpenAPI document carries it, a test holds the
  answer to it and the client's `Resident` type is generated from it.
  """

  alias OpenApiSpex.Schema

  @doc "The named schemas the resident routes answer with, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas, do: %{"Resident" => resident_schema()}

  defp instant(opts \\ []),
    do: struct(%Schema{type: :string, format: :"date-time"}, opts)

  defp resident_schema do
    %Schema{
      title: "Resident",
      description: "A resident as their witness reads them.",
      type: :object,
      additionalProperties: false,
      required: ~w(id slug name state admission custody export_wall first_contact_at
                   formation_until chat_model timezone model_pinned_at exported_through import
                   remote last_backup created_at)a,
      properties: %{
        id: %Schema{type: :string, format: :uuid},
        slug: %Schema{type: :string},
        name: %Schema{type: :string},
        state: %Schema{type: :string},
        admission: %Schema{
          type: :string,
          enum: ["forming", "witness_only", "open"],
          description:
            "who may reach them (agathos-daimon#46): forming until woken, then the witness's alone until their first agreement is in force"
        },
        custody: %Schema{type: :string},
        export_wall: %Schema{type: :string, nullable: true},
        first_contact_at: instant(nullable: true),
        formation_until: instant(nullable: true),
        chat_model: %Schema{type: :string, nullable: true},
        timezone: %Schema{type: :string},
        model_pinned_at: instant(nullable: true),
        exported_through: %Schema{type: :integer},
        import: %Schema{
          type: :object,
          additionalProperties: false,
          required: [:source, :attestation, :not_transferred, :reasons, :translated, :told],
          description: "what an import brought and left, when the resident came from one",
          properties: %{
            source: %Schema{type: :string, nullable: true},
            attestation: %Schema{type: :string, nullable: true},
            not_transferred: %Schema{type: :array, items: %Schema{type: :string}, nullable: true},
            reasons: %Schema{
              type: :object,
              additionalProperties: %Schema{type: :string},
              nullable: true
            },
            translated: %Schema{
              type: :object,
              nullable: true,
              additionalProperties: false,
              required: [:source, :counts],
              properties: %{
                source: %Schema{type: :string},
                counts: %Schema{type: :object, additionalProperties: %Schema{type: :integer}}
              }
            },
            told: %Schema{type: :boolean, nullable: true}
          }
        },
        remote: %Schema{
          type: :string,
          nullable: true,
          description: "where the records are pushed each night: the URL only, never the token"
        },
        last_backup: %Schema{
          type: :object,
          additionalProperties: false,
          required: [:at, :sequence, :root, :commit],
          description: "the last push that landed",
          properties: %{
            at: instant(nullable: true),
            sequence: %Schema{type: :integer, nullable: true},
            root: %Schema{type: :string, nullable: true},
            commit: %Schema{type: :string, nullable: true}
          }
        },
        created_at: instant()
      }
    }
  end
end
