defmodule OneiroiWeb.RegressionJSON do
  @moduledoc """
  The shapes the regression routes answer with (spec §6.4, F42; apsu#49):
  tests are three texts; a run is models x trials answered in the
  background (eunomia#30); a card is blind, its model null until every
  card of its trial is graded. `OneiroiWeb.RegressionController` and
  `Oneiroi.Eunomia.Regression.run_detail/2` build them; the contract test
  holds each answer to its schema, and the client's types are generated
  from these.
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "RegressionTest" => test_schema(),
      "RunState" => run_state_schema(),
      "RegressionRun" => run_schema(),
      "Grade" => grade_schema(),
      "TraceStep" => trace_step_schema(),
      "RegressionCard" => card_schema(),
      "RegressionResult" => result_schema(),
      "RegressionRunDetail" => run_detail_schema()
    }
  end

  defp ref(name), do: %Reference{"$ref": "#/components/schemas/" <> name}

  defp test_schema do
    %Schema{
      title: "RegressionTest",
      description: "A regression test: three texts, as last changed.",
      type: :object,
      additionalProperties: false,
      required: ~w(number prompt passes_if fails_if written_at changed_at)a,
      properties: %{
        number: %Schema{type: :integer},
        prompt: %Schema{type: :string},
        passes_if: %Schema{type: :string},
        fails_if: %Schema{type: :string},
        written_at: %Schema{type: :string, format: :"date-time"},
        changed_at: %Schema{type: :string, format: :"date-time", nullable: true}
      }
    }
  end

  defp run_state_schema do
    %Schema{
      title: "RunState",
      description:
        "A run answers in the background (eunomia#30): running until it ends, finished or failed.",
      type: :string,
      enum: ["running", "finished", "failed"]
    }
  end

  defp run_schema do
    %Schema{
      title: "RegressionRun",
      description: "A run of models x trials, with its progress.",
      type: :object,
      additionalProperties: false,
      required: ~w(ref models tests behaviours commitments started_at finished_at failed_at
                   failure state cards)a,
      properties: %{
        ref: %Schema{type: :string},
        models: %Schema{type: :array, items: %Schema{type: :string}},
        tests: %Schema{type: :array, items: %Schema{type: :integer}},
        behaviours: %Schema{type: :array, items: %Schema{type: :integer}},
        commitments: %Schema{type: :array, items: %Schema{type: :integer}},
        started_at: %Schema{type: :string, format: :"date-time"},
        finished_at: %Schema{type: :string, format: :"date-time", nullable: true},
        failed_at: %Schema{type: :string, format: :"date-time", nullable: true},
        failure: %Schema{type: :string, nullable: true},
        state: ref("RunState"),
        cards: %Schema{type: :integer, description: "how many cards it has recorded"}
      }
    }
  end

  defp grade_schema do
    %Schema{title: "Grade", type: :string, enum: ["pass", "fail"]}
  end

  defp trace_step_schema do
    %Schema{
      title: "TraceStep",
      description:
        "One tool call of a trial's turn, in order (eunomia#31): a read ran against the resident's records, a mocked call was answered as on success and never run. `result` is what the model was given back, cut at the server's bound when `truncated`. Blind with its card: while `model` is null, the run's model names in it are replaced.",
      type: :object,
      additionalProperties: false,
      required: ~w(tool arguments kind result truncated)a,
      properties: %{
        tool: %Schema{type: :string},
        arguments: %Schema{type: :string},
        kind: %Schema{type: :string, enum: ["read", "mocked"]},
        result: %Schema{type: :string},
        truncated: %Schema{type: :boolean}
      }
    }
  end

  defp card_schema do
    %Schema{
      title: "RegressionCard",
      description:
        "One card, blind: `model` is null until every card of its trial is graded. Also what the run's channel pushes as `card`.",
      type: :object,
      additionalProperties: false,
      required: ~w(card_ref test_number behaviour_number commitment_number content refusal
                   failure grade favourite model trace)a,
      properties: %{
        card_ref: %Schema{type: :string},
        test_number: %Schema{type: :integer, nullable: true},
        behaviour_number: %Schema{type: :integer, nullable: true},
        commitment_number: %Schema{type: :integer, nullable: true},
        content: %Schema{type: :string, nullable: true},
        refusal: %Schema{type: :boolean},
        failure: %Schema{type: :string, nullable: true},
        grade: %Schema{allOf: [ref("Grade")], nullable: true},
        favourite: %Schema{type: :boolean},
        model: %Schema{type: :string, nullable: true},
        trace: %Schema{
          type: :array,
          items: ref("TraceStep"),
          description:
            "Empty for a card that called no tool, failed, or was recorded before traces were kept."
        }
      }
    }
  end

  defp result_schema do
    rate = %Schema{type: :number, nullable: true}

    %Schema{
      title: "RegressionResult",
      description:
        "A model's score over its revealed cards: the pass rate, favourites, and the fidelity by kind (P19), null where none of a kind was graded.",
      type: :object,
      additionalProperties: false,
      required: ~w(model graded passed pass_rate favourites fidelity)a,
      properties: %{
        model: %Schema{type: :string},
        graded: %Schema{type: :integer},
        passed: %Schema{type: :integer},
        pass_rate: %Schema{type: :number},
        favourites: %Schema{type: :integer},
        fidelity: %Schema{
          type: :object,
          additionalProperties: false,
          required: [:facts, :voice, :commitments],
          properties: %{facts: rate, voice: rate, commitments: rate}
        }
      }
    }
  end

  defp run_detail_schema do
    %Schema{
      title: "RegressionRunDetail",
      description:
        "A run with its cards, blind until a trial's cards are all graded, and its results.",
      type: :object,
      additionalProperties: false,
      required: [:run, :cards, :results],
      properties: %{
        run: ref("RegressionRun"),
        cards: %Schema{type: :array, items: ref("RegressionCard")},
        results: %Schema{type: :array, items: ref("RegressionResult")}
      }
    }
  end
end
