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
      "MemoryReportDescription" => memory(),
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

  @doc "A memory report's description (gaia#67, #68), or nil on a bug or a feature request."
  @spec memory(map()) :: map() | nil
  def memory(%{kind: "memory_report"} = f),
    do: %{
      kind: f.memory_kind,
      reason: f.memory_reason,
      other: f.memory_other,
      record_kind: if(f.memory_restricted, do: "a restricted record", else: f.memory_record_kind),
      day: f.memory_day,
      restricted: f.memory_restricted == true,
      text: Oneiroi.Gaia.memory_report_text(f)
    }

  def memory(_report), do: nil

  defp memory do
    %Schema{
      title: "MemoryReportDescription",
      description:
        "A memory report's description (gaia#67, #68): correction or not-found, its reason and an other's text, the kind of record (\"a restricted record\" for a restricted subject's bare entry), the day it was filed, and the whole report as the platform reads it. Never the private part's words, a path, a citation or a traversal.",
      type: :object,
      additionalProperties: false,
      required: ~w(kind reason other record_kind day restricted text)a,
      properties: %{
        kind: %Schema{type: :string, enum: ~w(correction not_found)},
        reason: %Schema{type: :string},
        other: %Schema{type: :string, nullable: true},
        record_kind: %Schema{type: :string},
        day: %Schema{type: :string, description: "YYYY-MM-DD"},
        restricted: %Schema{type: :boolean},
        text: %Schema{type: :string, description: "the report exactly as the platform reads it"}
      }
    }
  end

  defp report do
    %Schema{
      title: "FeedbackReport",
      description:
        "A platform report (gaia#20): a bug, a feature request or a memory report (gaia#67), who filed it, and where the operator has moved it.",
      type: :object,
      additionalProperties: false,
      required: ~w(number kind surface body trace_id author_kind author_id account_id
                     resident_id status note filed_at moved_at moved_by memory)a,
      properties: %{
        number: %Schema{type: :integer},
        kind: %Schema{type: :string, enum: ~w(bug feature_request memory_report)},
        surface: %Schema{type: :string, nullable: true},
        body: %Schema{
          type: :string,
          nullable: true,
          description: "the reporter's words; a memory report's account, none when withheld"
        },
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
        moved_by: %Schema{type: :string, nullable: true},
        memory: %Schema{
          allOf: [%Reference{"$ref": "#/components/schemas/MemoryReportDescription"}],
          nullable: true
        }
      }
    }
  end
end
