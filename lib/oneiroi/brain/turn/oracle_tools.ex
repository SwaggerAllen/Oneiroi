defmodule Oneiroi.Brain.Turn.OracleTools do
  @moduledoc """
  Questions put to the oracle, a second pass that answers by letter
  (brain#49).
  """

  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat

  import Oneiroi.Brain.Toolkit

  # The audiences a policy can filter for (kumbukumbu/audience#10): the dyad and
  # her own conversations are hers, so nothing is filtered for them.
  @by_id ~w(workspace correspondent processor)

  @reviewable ~w(household person publication researcher) ++ @by_id

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "oracle_ask",
        "Ask the oracle: an invocation of you, with all your memory and every read tool, for questions too long to read in a turn. Each question is named and read on its own, in parallel; give the sources it should read beside your memory (bookmark/<n>, transcript/<conversation>, a library path, repo:<path>, source:<path>), or none. A conversation is read for it only by range, transcript/<conversation>@<from>-<to> (message numbers, both included); named whole, the oracle searches and pages it with its tools rather than reading it from start to finish. Each answer is written under oracle/ with its confidence, and this conversation gets a letter when it lands. It writes nothing else and keeps nothing after.",
        %{
          questions: %{
            type: "array",
            items: %{
              type: "object",
              properties: %{
                question: %{type: "string"},
                sources: %{type: "array", items: %{type: "string"}}
              },
              required: ["question"]
            }
          },
          audience: %{
            type: "string",
            enum: @reviewable,
            description:
              "who the answers are composed for, when they are bound past you and your witness: the oracle's context is soft-filtered for that audience, withholding what it may not hear (household; person with to as your sibling's name; correspondent with to as platform:account; publication; researcher; workspace or processor with to as its id). None (the default) is yours, everything read"
          },
          to: %{type: "string"}
        },
        [:questions],
        kind: :write,
        switch: "oracle",
        constraints: [
          %{when: {"audience", ~w(person workspace correspondent processor)}, all: ~w(to)}
        ],
        coerce: %{"questions" => :wrap, "questions[].sources" => :wrap}
      ),
      spec(
        "oracle_list",
        "The oracle's questions, newest first, found deliberately: source (one named at dispatch), read (one it read, named or opened, e.g. bookmark/12), used (one its answer drew on), status (open, answered, failed), asked_by (resident, witness), q (words in the question).",
        %{
          source: %{type: "string"},
          read: %{type: "string"},
          used: %{type: "string"},
          status: %{type: "string", enum: ["open", "answered", "failed"]},
          asked_by: %{type: "string"},
          q: %{type: "string"},
          limit: %{type: "integer", minimum: 1}
        },
        [],
        kind: :read,
        switch: "oracle"
      )
    ]
  end

  # The oracle (brain#49): named questions, dispatched together, each
  # read in the background; the numbers come back now and the answers
  # by letter.
  @doc "Runs one of its tools for the turn's resident."
  def call("oracle_ask", args, turn) do
    questions = args["questions"] |> List.wrap()
    bound = Oneiroi.Config.fetch!(:brain, :oracle_batch)

    with :ok <- within_batch(questions, bound),
         {:ok, composed_for} <- oracle_audience(args["audience"], args["to"], turn),
         {:ok, numbers} <-
           Seshat.dispatch_oracle(turn.resident_id, turn.session_key, questions, turn.resident) do
      # Each answer inherits the asking turn's context (kumbukumbu#84),
      # and is composed for the audience named, if any (kumbukumbu/audience#10).
      asked = Kumbukumbu.turn_ledger(turn.resident_id, turn.session_key, turn.turn_ref)
      Enum.each(numbers, &oracle_worker().enqueue(turn.resident_id, &1, asked, composed_for))
      dispatched(numbers)
    end
  end

  def call("oracle_list", args, turn) do
    opts =
      [
        source: args["source"],
        read: args["read"],
        used: args["used"],
        status: args["status"],
        asked_by: args["asked_by"],
        q: args["q"],
        limit: integer(args["limit"]) || 20
      ]
      |> Enum.reject(fn {_k, v} -> v in [nil, ""] end)

    case Seshat.oracles(turn.resident_id, opts) do
      [] -> "No oracle question matches."
      rows -> Enum.map_join(rows, "\n", &oracle_line(&1, turn.resident_id))
    end
  end

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  def answered(_name, _args, turn), do: {text(:ok), turn}

  # The oracle's worker, named at the call rather than aliased: the
  # worker reaches the turn, which reaches these tools, and a reference
  # here would close that cycle (the compile-connected rule's reason).
  defp oracle_worker, do: Module.concat([Oneiroi, Brain, Turn, OracleWorker])

  defp within_batch(questions, bound) when length(questions) <= bound, do: :ok

  defp within_batch(_questions, bound),
    do: not_done() <> "at most #{bound} questions a dispatch (a bound); send the rest in another."

  defp dispatched(numbers) do
    "Dispatched as question#{if length(numbers) == 1, do: "", else: "s"} #{Enum.map_join(numbers, ", ", &"##{&1}")}. " <>
      "Each answer is written under oracle/ and this conversation gets a letter when it lands."
  end

  # Who wanted to know (the resident's floor ask, letter #15): the asker
  # and the conversation they asked from, so a dispatch can be pointed at.
  defp oracle_line(o, resident_id) do
    from =
      case Kumbukumbu.conversation_name(resident_id, o.session_key) do
        nil -> ""
        name -> " from #{name}"
      end

    asked =
      "asked by the #{o.asked_by}#{from}, #{local_day(o.dispatched_at)}" <>
        if(o.model, do: ", read by #{o.model}", else: "")

    settled =
      if o.path,
        do:
          " → #{o.path}, confidence #{o.confidence}; read #{length(o.read)}, used #{Enum.join(o.used, ", ")}",
        else: ""

    reason = if o.reason, do: " → #{o.reason}", else: ""
    "##{o.number} [#{o.status}] #{o.question} (#{asked})#{settled}#{reason}"
  end

  defp spec(name, description, params, required, rules),
    do: Toolkit.spec_new(name, description, params, required, rules)
end
