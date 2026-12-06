defmodule OneiroiWeb.WorkJSON do
  @moduledoc """
  The shapes the work line route answers with (sunna#33, #86; apsu#49):
  the line as `Oneiroi.Sunna.work_line/1` reads it, with where its
  running turn is (`Oneiroi.Brain.progress/2`, brain#119), which
  `OneiroiWeb.WorkController` renders. The work test holds the answer to
  it, and the client's types are generated from these.
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas, do: %{"RunProgress" => progress_schema(), "WorkQueue" => queue_schema()}

  defp string, do: %Schema{type: :string}
  defp nullable_string, do: %Schema{type: :string, nullable: true}
  defp integer, do: %Schema{type: :integer}
  defp instant, do: %Schema{type: :string, format: :"date-time"}
  defp nullable_instant, do: %Schema{type: :string, format: :"date-time", nullable: true}

  defp object(required, properties, extra \\ []) do
    struct!(
      %Schema{
        type: :object,
        additionalProperties: false,
        required: required,
        properties: properties
      },
      extra
    )
  end

  defp progress_schema do
    object(
      ~w(turn_ref started_at doing tool since rounds calls)a,
      %{
        turn_ref: string(),
        started_at: instant(),
        doing: %Schema{
          type: :string,
          description: "`thinking` (a round's call to the model) or `tool`"
        },
        tool: %Schema{
          type: :string,
          nullable: true,
          description: "the tool's name, while one runs"
        },
        since: instant(),
        rounds: integer(),
        calls: integer()
      },
      title: "RunProgress",
      description:
        "Where a running turn is (brain#119): what it is doing and since when, never its words."
    )
  end

  defp queue_schema do
    object(
      ~w(running_since running_act running_task running_key progress rested rested_at runs_today
         runs_a_day activity_runs runs_an_activity cut budget work_in_quiet_hours held)a,
      %{
        running_since: nullable_instant(),
        running_act: %Schema{
          type: :string,
          nullable: true,
          description: "The house queue activity running on the line (sunna#86): its id."
        },
        running_task: %Schema{type: :integer, nullable: true, description: "and its task"},
        running_key: %Schema{
          type: :string,
          nullable: true,
          description: "The run's conversation (brain#119)."
        },
        progress: %Schema{
          allOf: [%Reference{"$ref": "#/components/schemas/RunProgress"}],
          nullable: true,
          description: "Where its turn is (brain#119): receipts, never words."
        },
        rested: %Schema{type: :string, nullable: true, description: "why the line rests"},
        rested_at: nullable_instant(),
        runs_today: integer(),
        runs_a_day: integer(),
        activity_runs: %Schema{
          type: :array,
          description: "Her runs of each house queue activity since it last moved (sunna#101).",
          items: object([:act, :runs], %{act: string(), runs: integer()})
        },
        runs_an_activity: integer(),
        cut:
          object(
            [:act, :key, :since, :at],
            %{
              act: string(),
              key: nullable_string(),
              since: nullable_instant(),
              at: nullable_instant()
            },
            nullable: true,
            description: "The last run the platform ended rather than she (sunna#100)."
          ),
        budget:
          object(
            [:cap, :spent, :left, :period],
            %{cap: integer(), spent: integer(), left: integer(), period: string()},
            nullable: true,
            description: "The work purpose's budget, in nanos, when it has a cap."
          ),
        work_in_quiet_hours: %Schema{
          type: :string,
          enum: ~w(on held),
          description:
            "Work in quiet hours (sunna#173), her witness's setting, in the Schedule screen's words."
        },
        held:
          object(
            [:words, :quiet_until, :free_time],
            %{
              words: string(),
              quiet_until: %Schema{
                type: :string,
                nullable: true,
                description: "HH:MM in her zone: when the quiet hold ends, while one is open"
              },
              free_time: %Schema{type: :boolean, description: "her free time holds it too"}
            },
            nullable: true,
            description:
              "While a step of the live run is held (sunna#175): every hold that applies, named as a rest names them."
          )
      },
      title: "WorkQueue",
      description:
        "A resident's work line (sunna#33, #86): what runs on it from the house queue, why it rests, and its runs. The old queue's items are retired (sunna#102)."
    )
  end
end
