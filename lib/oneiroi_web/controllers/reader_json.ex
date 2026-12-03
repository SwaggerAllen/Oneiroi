defmodule OneiroiWeb.ReaderJSON do
  @moduledoc """
  The shapes the reader's routes answer with (apsu#49): its two
  allowlists (xenia#16) and the research questions put to it (seshat#38),
  as `OneiroiWeb.ReaderController` renders them. The reader kit test
  holds each answer to its schema, and the client's types are generated
  from these.
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "ReaderSites" => sites_schema(),
      "ResearchStatus" => status_schema(),
      "ResearchQuestion" => question_schema()
    }
  end

  defp strings, do: %Schema{type: :array, items: %Schema{type: :string}}

  defp sites_schema do
    %Schema{
      title: "ReaderSites",
      description:
        "The reader's two allowlists (xenia#16): the origins its browser may reach when reading correspondence (`scrape`) and when researching (`research`), each an origin (scheme, host, optional port) or `*` for any site. `set_at` is null until the witness first sets them.",
      type: :object,
      additionalProperties: false,
      required: [:scrape, :research, :set_at],
      properties: %{
        scrape: strings(),
        research: strings(),
        set_at: %Schema{type: :string, format: :"date-time", nullable: true}
      }
    }
  end

  defp status_schema do
    %Schema{
      title: "ResearchStatus",
      description: "Where a research question stands: open, answered, or failed.",
      type: :string,
      enum: ~w(open answered failed)
    }
  end

  defp question_schema do
    %Schema{
      title: "ResearchQuestion",
      description:
        "A research question put to the reader (seshat#38): its notes land in the library at `<path>/task.md`; a failed one says why in `reason`.",
      type: :object,
      additionalProperties: false,
      required: ~w(number question urls sources asked_by status path reason asked_at settled_at)a,
      properties: %{
        number: %Schema{type: :integer},
        question: %Schema{type: :string},
        urls: strings(),
        sources: strings(),
        asked_by: %Schema{
          type: :string,
          description: "the asking party's kind: resident or witness"
        },
        status: %Reference{"$ref": "#/components/schemas/ResearchStatus"},
        path: %Schema{type: :string, nullable: true},
        reason: %Schema{type: :string, nullable: true},
        asked_at: %Schema{type: :string, format: :"date-time"},
        settled_at: %Schema{type: :string, format: :"date-time", nullable: true}
      }
    }
  end
end
