defmodule OneiroiWeb.DocumentContextJSON do
  @moduledoc """
  The shape the one document screen reads around a document
  (design/document-threads.md §5), as
  `OneiroiWeb.DocumentContextController.show/2` answers with it: its
  thread in her own threads and in the house, the tasks it belongs to,
  and the review of it open for the caller. Held to that answer by
  `OneiroiWeb.QueueRoutesTest` (apsu#45, apsu#49).
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "DocumentContext" => context(),
      "DocThreadSummary" => thread_summary(),
      "DocThreadKind" => thread_kind()
    }
  end

  defp context do
    %Schema{
      title: "DocumentContext",
      description:
        "Around one document (seshat#109, sunna#91): its thread in her own threads (mine) and in the house, the tasks it belongs to, and the review of it open for the caller.",
      type: :object,
      additionalProperties: false,
      required: ~w(citation revision resident_id mine house threads tasks review merge)a,
      properties: %{
        citation: %Schema{
          type: :string,
          description: "the document's key: its citation without the pin"
        },
        revision: %Schema{
          type: :string,
          nullable: true,
          description:
            "The revision this screen shows: its pin, a pull request's head, the house's or her repository's commit; what an approval here names (sunna#110)."
        },
        resident_id: %Schema{type: :string, nullable: true},
        mine: nullable_ref("DocThreadSummary"),
        house: nullable_ref("DocThreadSummary"),
        threads: %Schema{
          type: :array,
          items: ref("DocThreadKind"),
          description:
            "every thread on it in the house (seshat#129): the house document thread and each task's work document thread"
        },
        tasks: %Schema{type: :array, items: ref("QueueTaskRef")},
        review: nullable_ref("QueueCard"),
        review_actions: %Schema{
          type: :array,
          nullable: true,
          items: ref("QueueAction"),
          description:
            "The caller's actions on the open review (sunna/queue#22, client#53), from the one check its decision runs; absent or null, the review controls show none and say so."
        },
        merge: %Schema{
          type: :object,
          nullable: true,
          additionalProperties: false,
          required: [:latest, :range_diff],
          description:
            "The open review's task's merge pass (sunna#202, #204), on doc-to-pr's resolve-conflicts version: its latest fact and the resolution's range-diff, the review's main evidence after a return; null otherwise.",
          properties: %{
            latest: nullable_ref("QueueMergeFact"),
            range_diff: nullable_ref("QueueRangeDiff")
          }
        }
      }
    }
  end

  defp thread_summary do
    %Schema{
      title: "DocThreadSummary",
      description:
        "A document's one thread (seshat#107, #109): its path, title and document; her own thread's carries its reply count.",
      type: :object,
      additionalProperties: false,
      required: [:path, :title, :doc],
      properties: %{
        path: %Schema{type: :string},
        title: %Schema{type: :string, nullable: true},
        doc: %Schema{type: :string},
        replies: %Schema{type: :integer, description: "her own thread's alone"}
      }
    }
  end

  defp thread_kind do
    %Schema{
      title: "DocThreadKind",
      description:
        "A thread on a document in the house, with its kind (seshat#129): House, or Work with its task.",
      type: :object,
      additionalProperties: false,
      required: [:path, :title, :thread_kind, :task],
      properties: %{
        path: %Schema{type: :string},
        title: %Schema{type: :string, nullable: true},
        thread_kind: %Schema{type: :string, enum: ["house", "work_doc"]},
        task: %Schema{type: :integer, nullable: true}
      }
    }
  end

  defp ref(name), do: %Reference{"$ref": "#/components/schemas/" <> name}
  defp nullable_ref(name), do: %Schema{allOf: [ref(name)], nullable: true}
end
