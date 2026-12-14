defmodule OneiroiWeb.TrussJSON do
  @moduledoc """
  Truss's JSON: a daemon's registration as the witness reads it, and the
  bodies and answers of his truss routes (truss#3, #6). The client's types
  are generated from the schemas here (apsu#45, apsu#49).
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas,
    do: %{
      "TrussRegistration" => registration_schema(),
      "TrussRegister" => register_schema(),
      "TrussRegistered" => registered_schema(),
      "TrussAnswer" => answer_schema(),
      "TrussAnswered" => answered_schema(),
      "TrussRetried" => retried_schema()
    }

  @doc "A registration: machine, pinned daemon id, online or offline since when, version."
  @spec registration(map()) :: map()
  def registration(r) do
    %{
      token_hash: r.token_hash,
      machine: r.machine,
      daemon_id: r.daemon_id,
      online: r.online,
      since: r.since,
      version: r.version
    }
  end

  defp registration_schema do
    %Schema{
      title: "TrussRegistration",
      description:
        "A truss daemon registered on one of the witness's machines (truss#3): its token's hash, the machine, the daemon id its first hello pinned, online or offline since when, and the version it last reported.",
      type: :object,
      additionalProperties: false,
      required: ~w(token_hash machine daemon_id online since version)a,
      properties: %{
        token_hash: %Schema{
          type: :string,
          description: "The SHA-256 of its token: what revoking it names."
        },
        machine: %Schema{type: :string},
        daemon_id: %Schema{
          type: :string,
          nullable: true,
          description: "Pinned by its first hello; null until it has connected."
        },
        online: %Schema{type: :boolean},
        since: %Schema{
          type: :string,
          format: :"date-time",
          nullable: true,
          description: "Online since, or offline since; null when it has never connected."
        },
        version: %Schema{type: :string, nullable: true}
      }
    }
  end

  defp register_schema do
    %Schema{
      title: "TrussRegister",
      description: "A truss daemon to register, for one machine.",
      type: :object,
      additionalProperties: false,
      required: [:machine],
      properties: %{machine: %Schema{type: :string}}
    }
  end

  defp registered_schema do
    %Schema{
      title: "TrussRegistered",
      description: "A daemon registered: its token, shown this once, and its registration.",
      type: :object,
      additionalProperties: false,
      required: [:token, :registration],
      properties: %{
        token: %Schema{type: :string},
        registration: %Reference{"$ref": "#/components/schemas/TrussRegistration"}
      }
    }
  end

  defp answer_schema do
    %Schema{
      title: "TrussAnswer",
      description: "The witness's answer to a coder's permission prompt (truss#6).",
      type: :object,
      additionalProperties: false,
      required: [:decision],
      properties: %{decision: %Schema{type: :string, enum: ["allow", "deny"]}}
    }
  end

  defp answered_schema do
    %Schema{
      title: "TrussAnswered",
      description:
        "What an answer came to (truss#6): sent to the daemon when it was the first, else why it did nothing.",
      type: :object,
      additionalProperties: false,
      required: [:outcome],
      properties: %{
        outcome: %Schema{
          type: :string,
          enum: ["sent", "expired", "superseded", "answered_at_machine"]
        }
      }
    }
  end

  defp retried_schema do
    %Schema{
      title: "TrussRetried",
      description:
        "What Try again on her coder's start came to (truss#10): `sent`, a wake went to the daemon; otherwise why none did (`nothing_pending`, `standing`, `no_daemon`, `offline`, `no_primary`, ...).",
      type: :object,
      additionalProperties: false,
      required: [:result],
      properties: %{result: %Schema{type: :string}}
    }
  end
end
