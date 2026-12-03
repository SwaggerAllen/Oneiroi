defmodule OneiroiWeb.AskJSON do
  @moduledoc """
  The shape the asks route answers with (agathos-daimon#35; apsu#49): an
  ask of the witness as `Oneiroi.AgathosDaimon.asks/1` reads it, which
  `OneiroiWeb.AskController` renders whole. The asks test holds the
  answer to it, and the client's `Ask` is generated from it.
  """

  alias OpenApiSpex.Schema

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "Ask" => %Schema{
        title: "Ask",
        description:
          "An ask of the witness (agathos-daimon#35): a tool she lacked, or leave for an act, and the answer.",
        type: :object,
        additionalProperties: false,
        required: ~w(number kind subject why asked_at decision note answered_at)a,
        properties: %{
          number: %Schema{type: :integer},
          kind: %Schema{type: :string, enum: ~w(tool act)},
          subject: %Schema{type: :string},
          why: %Schema{type: :string},
          asked_at: %Schema{type: :string, format: :"date-time"},
          decision: %Schema{type: :string, enum: ~w(approve decline noted), nullable: true},
          note: %Schema{type: :string, nullable: true},
          answered_at: %Schema{type: :string, format: :"date-time", nullable: true}
        }
      }
    }
  end
end
