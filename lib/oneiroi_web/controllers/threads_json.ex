defmodule OneiroiWeb.ThreadsJSON do
  @moduledoc """
  The shape one of a resident's own threads is read whole in (seshat#106),
  as `OneiroiWeb.ThreadsController.show/2` answers with it
  (`Oneiroi.Seshat.thread_read/4`). Held to that answer by
  `OneiroiWeb.PluginsRouteTest` (apsu#45, apsu#49).
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{"ResidentThread" => thread(), "ThreadPost" => post()}
  end

  defp thread do
    %Schema{
      title: "ResidentThread",
      description:
        "One of her own threads whole (seshat#106): its trunk, every reply in order, the document it is on as it stands, and the text her turn reads.",
      type: :object,
      additionalProperties: false,
      required: [:path, :title, :trunk, :replies, :doc, :text],
      properties: %{
        path: %Schema{type: :string},
        title: %Schema{type: :string, nullable: true},
        trunk: ref("ThreadPost"),
        replies: %Schema{type: :array, items: ref("ThreadPost")},
        doc: %Schema{
          type: :object,
          nullable: true,
          additionalProperties: false,
          description:
            "the document it is on: its path, latest commit, and whether it is still there",
          required: [:path, :commit, :present],
          properties: %{
            path: %Schema{type: :string},
            commit: %Schema{type: :string, nullable: true},
            present: %Schema{type: :boolean},
            use_citations: %Schema{type: :array, items: %Schema{type: :string}}
          }
        },
        text: %Schema{type: :string, description: "the thread as her turn reads it"}
      }
    }
  end

  defp post do
    %Schema{
      title: "ThreadPost",
      description:
        "One post of a resident's own thread (seshat#106): its front matter (`by`, `by_kind`: witness, resident, platform or job, `posted_at` or `at`, …) and its body.",
      type: :object,
      additionalProperties: false,
      required: [:meta, :body],
      properties: %{
        number: %Schema{
          type: :integer,
          nullable: true,
          description: "The reply number, counted from 1. Absent on the trunk."
        },
        meta: %Schema{type: :object, additionalProperties: %Schema{type: :string}},
        body: %Schema{type: :string},
        use_citations: %Schema{type: :array, items: %Schema{type: :string}}
      }
    }
  end

  defp ref(name), do: %Reference{"$ref": "#/components/schemas/" <> name}
end
