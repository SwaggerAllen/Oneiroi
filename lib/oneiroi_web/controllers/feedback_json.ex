defmodule OneiroiWeb.FeedbackJSON do
  @moduledoc """
  The shape the platform report lists answer with (gaia#20; apsu#49): a
  report as `OneiroiWeb.FeedbackController` renders one row. The
  feedback test holds the answer to it, and the client's
  `FeedbackReport` is generated from it.
  """

  alias OpenApiSpex.Schema

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "FeedbackReport" => %Schema{
        title: "FeedbackReport",
        description:
          "A platform report (gaia#20): a bug or a feature request, who filed it, and where the operator has moved it.",
        type: :object,
        additionalProperties: false,
        required: ~w(number kind surface body trace_id author_kind author_id account_id
                     resident_id status note filed_at moved_at moved_by)a,
        properties: %{
          number: %Schema{type: :integer},
          kind: %Schema{type: :string, enum: ~w(bug feature_request)},
          surface: %Schema{type: :string, nullable: true},
          body: %Schema{type: :string},
          trace_id: %Schema{type: :string, nullable: true},
          author_kind: %Schema{type: :string},
          author_id: %Schema{type: :string, nullable: true},
          account_id: %Schema{type: :string},
          resident_id: %Schema{type: :string, nullable: true},
          status: %Schema{type: :string, enum: ~w(new in_work resolved closed)},
          note: %Schema{
            type: :string,
            nullable: true,
            description: "the operator's note on its last move, which the reporter reads"
          },
          filed_at: %Schema{type: :string, format: :"date-time"},
          moved_at: %Schema{type: :string, format: :"date-time", nullable: true},
          moved_by: %Schema{type: :string, nullable: true}
        }
      }
    }
  end
end
