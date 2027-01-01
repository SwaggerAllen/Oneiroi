defmodule OneiroiWeb.HouseholdWorkJSON do
  @moduledoc """
  The shape Work's threads are read in (seshat#128, #129), as
  `OneiroiWeb.HouseholdController.work_threads/2` answers with it
  (`Oneiroi.Seshat.household_work_threads/2`). Held to that answer by
  `OneiroiWeb.WorkThreadsRoutesTest` (apsu#45, apsu#49).
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "WorkThreads" => threads(),
      "WorkThreadTask" => task(),
      "WorkThreadSummary" => summary()
    }
  end

  defp threads do
    %Schema{
      title: "WorkThreads",
      description:
        "Work's threads (seshat#128): each house queue task with its one thread and its work document threads.",
      type: :object,
      additionalProperties: false,
      required: [:tasks, :commit],
      properties: %{
        commit: %Schema{type: :string, nullable: true},
        tasks: %Schema{type: :array, items: ref("WorkThreadTask")}
      }
    }
  end

  defp task do
    %Schema{
      title: "WorkThreadTask",
      description:
        "One task under Work's Chat: its number, title, project, owner and members (its owner and every step's assignee), its thread and its work document threads.",
      type: :object,
      additionalProperties: false,
      required: [:number, :title, :project, :owner, :members, :thread, :doc_threads],
      properties: %{
        number: %Schema{type: :integer},
        title: %Schema{type: :string},
        project: %Schema{type: :string},
        owner: %Schema{type: :string},
        members: %Schema{type: :array, items: %Schema{type: :string}},
        thread: ref("WorkThreadSummary"),
        doc_threads: %Schema{type: :array, items: ref("WorkThreadSummary")}
      }
    }
  end

  defp summary do
    %Schema{
      title: "WorkThreadSummary",
      description:
        "A task's thread or one of its work document threads (seshat#128, #129): replies, its last post, and the witness's unread there and the mark it counts from.",
      type: :object,
      additionalProperties: false,
      required: [:path, :title, :thread_kind, :doc, :replies, :last_at, :unread, :seen],
      properties: %{
        path: %Schema{type: :string},
        title: %Schema{type: :string},
        thread_kind: %Schema{type: :string, enum: ["task", "work_doc"]},
        doc: %Schema{type: :string, nullable: true},
        replies: %Schema{type: :integer},
        last_at: %Schema{type: :string, nullable: true},
        unread: %Schema{type: :integer},
        seen: %Schema{type: :string, nullable: true}
      }
    }
  end

  defp ref(name), do: %Reference{"$ref": "#/components/schemas/" <> name}
end
