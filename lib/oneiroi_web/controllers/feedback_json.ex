defmodule OneiroiWeb.FeedbackJSON do
  @moduledoc """
  The shape the platform report lists answer with (gaia#20; apsu#49): a
  report as `OneiroiWeb.FeedbackController` renders one row. The
  feedback test holds the answer to it, and the client's
  `FeedbackReport` is generated from it. The operator's reads answer a
  `TriagedReport`: the same, with its triage candidate (gaia#66), which
  the reporter's own list does not carry.
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    report = report()

    %{
      "FeedbackReport" => report,
      "TriageCandidate" => candidate(),
      "TriagedReport" => %Schema{
        report
        | title: "TriagedReport",
          description:
            "A platform report as the operator reads it (gaia#20): the report, and its triage candidate if it has been converted (gaia#66).",
          required: report.required ++ [:candidate],
          properties:
            Map.put(report.properties, :candidate, %Schema{
              allOf: [%Reference{"$ref": "#/components/schemas/TriageCandidate"}],
              nullable: true
            })
      }
    }
  end

  @doc "A report's candidate as the operator and the triage resident read it, or nil when none."
  @spec candidate(map()) :: map() | nil
  def candidate(%{candidate_disposition: nil}), do: nil

  def candidate(f),
    do: %{
      source: f.number,
      disposition: f.candidate_disposition,
      duplicate_of: f.candidate_duplicate_of,
      delivered_by: f.candidate_delivered_by,
      task: f.candidate_task,
      note: f.candidate_note,
      by: f.candidate_by,
      at: f.candidate_at
    }

  defp candidate do
    %Schema{
      title: "TriageCandidate",
      description:
        "A report converted into a triage candidate (gaia#66): its source is the report's own number; one disposition, with the one thing it names; a note; who converted it and when. It carries none of the report's words, opens no task and moves no status.",
      type: :object,
      additionalProperties: false,
      required: ~w(source disposition duplicate_of delivered_by task note by at)a,
      properties: %{
        source: %Schema{type: :integer, description: "the report's own number, its citation"},
        disposition: %Schema{
          type: :string,
          enum: ~w(duplicate already_delivered needs_investigation accepted_as_task)
        },
        duplicate_of: %Schema{
          type: :integer,
          nullable: true,
          description: "a duplicate's: the report it repeats"
        },
        delivered_by: %Schema{
          type: :string,
          nullable: true,
          description: "already delivered's: the pull request (#187) or decision (gaia#20)"
        },
        task: %Schema{
          type: :integer,
          nullable: true,
          description: "accepted as a task's: the house queue task opened for it"
        },
        note: %Schema{type: :string},
        by: %Schema{type: :string, description: "who converted it, kind:id"},
        at: %Schema{type: :string, format: :"date-time"}
      }
    }
  end

  defp report do
    %Schema{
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
  end
end
