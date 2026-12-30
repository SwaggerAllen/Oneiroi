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
  def schemas,
    do: %{
      "RunProgress" => progress_schema(),
      "WorkQueue" => queue_schema(),
      "WorkRun" => run_schema(),
      "WorkParallel" => parallel_schema(),
      "ClaudeCodeCaps" => caps_schema()
    }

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

  defp run_schema do
    object(
      ~w(run_id key title space household task task_title act since turn state paused_at stale
         progress)a,
      %{
        run_id: %Schema{
          type: :string,
          description: "The run's id, its conversation's key (sunna#163, #169)."
        },
        key: %Schema{type: :string, description: "The same value, named for the conversation."},
        title: %Schema{
          type: :string,
          description:
            "Its conversation's title for people (kumbukumbu#136), never an address: `Work · #<task>`, a succession workspace's carrying its space."
        },
        space: %Schema{
          type: :string,
          description: "`house`, or `succession:<her slug>-<episode>` (sunna#163)."
        },
        household: %Schema{type: :string, nullable: true, description: "The queue's key."},
        task: %Schema{type: :integer, nullable: true},
        task_title: nullable_string(),
        act: string(),
        since: instant(),
        turn: %Schema{
          type: :integer,
          nullable: true,
          description: "The turn now or last; null before its first, or at its closing turn."
        },
        state: %Schema{type: :string, enum: ["running", "paused"]},
        paused_at: nullable_instant(),
        progress: %Schema{
          allOf: [%Reference{"$ref": "#/components/schemas/RunProgress"}],
          nullable: true,
          description: "Where its turn is (brain#119): receipts, never words; null between turns."
        },
        stale: %Schema{
          type: :boolean,
          description:
            "Paused past the stale bound (sunna#165): it keeps its place, and its stale clock starts again at the resume."
        }
      },
      title: "WorkRun",
      description: "One live run of her work line (sunna#169), oldest first."
    )
  end

  defp parallel_schema do
    object(
      ~w(n ceiling platform_ceiling m household_live)a,
      %{
        n: %Schema{
          type: :integer,
          description: "Her N: how many of her activities run at once, the witness's (sunna#162)."
        },
        ceiling: %Schema{
          type: :integer,
          description:
            "The ceiling on N in force: her household's M when its witness set it, else the platform's default (sunna#179)."
        },
        platform_ceiling: %Schema{
          type: :integer,
          description:
            "The platform's default runs at once (SUNNA_WORK_PARALLEL_RUNS): the ceiling on N while M is unset."
        },
        m: %Schema{
          type: :integer,
          nullable: true,
          description:
            "Her household's M, the most runs live at once across its residents, its witness's (sunna#179); null when unset."
        },
        household_live: %Schema{
          type: :integer,
          description: "The household's live runs now, across its residents."
        }
      },
      title: "WorkParallel",
      description: "Her N and its limits (sunna#162, #179)."
    )
  end

  defp caps_schema do
    class =
      object(
        ~w(cap count counted input waiting)a,
        %{
          cap: %Schema{
            type: :integer,
            description: "The cap, her witness's, 4 until he sets it (sunna#215)."
          },
          count: %Schema{
            type: :integer,
            description:
              "Her Claude Code's steps of the class handed off and still in progress, in every queue it works in; it may stand past the cap after a race, the deploy or a lowering."
          },
          counted: %Schema{
            type: :array,
            items: string(),
            description:
              "The steps counted, each its act id (a queue other than her household's before it)."
          },
          input: %Schema{
            type: :array,
            items: string(),
            description:
              "The steps handed off and in progress that are not counted, waiting on input (sunna/coder#5): resting on an open question of their own, or their finish held by triage."
          },
          waiting: %Schema{
            type: :array,
            items: string(),
            description: "The steps waiting for the class's slot, in the one order (sunna#143)."
          }
        }
      )

    object(
      ~w(code docs words)a,
      %{
        code: %{class | description: "implement, resolve-conflicts and any other type"},
        docs: %{class | description: "decision-transfer"},
        words: %Schema{
          type: :string,
          description:
            "The same in one line: `code: 3 of 4 (120.8, 123.8, 124.8), not counting 127.8 (waiting on input); docs: 1 of 4 (126.5); waiting for code: 125.8`."
        }
      },
      title: "ClaudeCodeCaps",
      description:
        "Her Claude Code's code and docs caps and what it holds against each (sunna#215): a step past its class's cap waits for a slot."
    )
  end

  defp queue_schema do
    object(
      ~w(running_since running_act running_task running_key progress rested rested_at runs_today
         runs_a_day activity_runs runs_an_activity cut budget runs parallel caps money
         work_in_quiet_hours held consent)a,
      %{
        running_since: %Schema{
          type: :string,
          format: :"date-time",
          nullable: true,
          description: "The oldest live run's (sunna#169); `runs` has each."
        },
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
        runs: %Schema{
          type: :array,
          description: "Her live runs, oldest first (sunna#169); `running_*` is the first.",
          items: %Reference{"$ref": "#/components/schemas/WorkRun"}
        },
        parallel: %Reference{"$ref": "#/components/schemas/WorkParallel"},
        caps: %Reference{"$ref": "#/components/schemas/ClaudeCodeCaps"},
        consent:
          object(
            [:given_at, :citation, :by],
            %{
              given_at: %Schema{type: :string, format: :"date-time"},
              citation: nullable_string(),
              by: %Schema{type: :string, enum: ~w(resident platform)}
            },
            nullable: true,
            description:
              "Her yes to her witness reading her work sessions (sunna/work#3): when, where she gave it and by whose hand, hers or the platform's record of a yes she gave; null until she gives it. Only the sessions opened at or after it are his to read."
          ),
        money:
          object(
            [:overrun_nanos],
            %{overrun_nanos: integer()},
            description: "The overrun past the cap, as recorded (sunna#166); 0 when none."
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
              "While a step of a live run is held (sunna#175): every hold that applies, named as a rest names them."
          )
      },
      title: "WorkQueue",
      description:
        "A resident's work line (sunna#33, #86): what runs on it from the house queue, why it rests, and its runs. The old queue's items are retired (sunna#102)."
    )
  end
end
