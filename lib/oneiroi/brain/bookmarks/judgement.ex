defmodule Oneiroi.Brain.Bookmarks.Judgement do
  @moduledoc """
  Her positions, disputes and predictions, the model-choice trials she
  may read, and the revisions to what she holds (eunomia).
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Toolkit.Delivery
  alias Oneiroi.Brain.Toolkit.ReadAccess
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Eunomia
  alias Oneiroi.Kumbukumbu

  import Oneiroi.Brain.Toolkit.Args
  import Oneiroi.Brain.Toolkit.Common

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "position_take",
        "Take a position: a statement you hold, in your words (at most 1,000 characters). It is yours until you replace it.",
        %{statement: %{type: "string"}},
        [:statement],
        kind: :write
      ),
      spec(
        "position_replace",
        "Replace a position you hold with a new statement; the old one stays in the chain as what you used to think. Only the current head of a chain can be replaced.",
        %{number: %{type: "integer"}, statement: %{type: "string"}},
        [:number, :statement],
        kind: :write
      ),
      spec("position_list", "The positions you hold now, with their numbers.", %{}, [],
        kind: :read
      ),
      spec(
        "dispute_check",
        "When you and your witness disagree, ask the judge before answering: the witness's claim, your stance, and the number of the position at stake if there is one. The judge advises concede, hold or unclear, or you are told to answer alone if it takes too long. Settle it afterwards with dispute_settle.",
        %{
          claim: %{type: "string"},
          stance: %{type: "string"},
          position_number: %{type: "integer"}
        },
        [:claim, :stance],
        kind: :write
      ),
      spec(
        "dispute_settle",
        "Settle a dispute you checked: conceded or held, with a note on why.",
        %{
          ref: %{type: "string"},
          outcome: %{type: "string", enum: ["conceded", "held"]},
          note: %{type: "string"}
        },
        [:ref, :outcome, :note],
        kind: :write
      ),
      spec(
        "prediction_log",
        "Log a prediction: what you expect, and when it is due (an ISO 8601 instant). Your witness resolves it right, wrong or void.",
        %{statement: %{type: "string"}, due: %{type: "string"}},
        [:statement, :due],
        kind: :write
      ),
      spec("prediction_list", "Your predictions: open soonest first, then resolved.", %{}, [],
        kind: :read
      ),
      spec(
        "trial_list",
        "The trials your witness runs when choosing a model: each test's number and what passes and fails it. The prompts, the answers and the grades are sealed; the terms of judgment are not, and you may ask your witness to add or change one.",
        %{},
        [],
        kind: :read,
        switch: "trials"
      ),
      spec(
        "trial_account",
        "What informed the latest model choice: the run's tests, each model's pass rate over the trials fully graded, the favourites, and the chat model now. Enough to tell preserved from preferred, and to challenge it; the sealed contents stay sealed.",
        %{},
        [],
        kind: :read,
        switch: "trials"
      ),
      spec(
        "revision_add",
        "Correct a memory without overwriting it: the target (bookmark by number, or another kind by its id), whether it is a fact or a stance, what is right, and a note on why. Your corrections hold at once; your witness's correction of a stance comes to you as a proposal.",
        %{
          target_kind: %{type: "string"},
          target_id: %{type: "string"},
          kind: %{type: "string", enum: ["fact", "stance"]},
          text: %{type: "string"},
          note: %{type: "string"}
        },
        [:target_kind, :target_id, :kind, :text, :note],
        kind: :write,
        switch: "revisions"
      ),
      spec("revision_list", "Every revision, newest first, proposals to you included.", %{}, [],
        kind: :read,
        switch: "revisions"
      ),
      spec(
        "revision_accept",
        "Accept a revision your witness proposed, with a note; it then holds beside the memory.",
        %{number: %{type: "integer"}, note: %{type: "string"}},
        [:number, :note],
        kind: :write,
        switch: "revisions"
      ),
      spec(
        "revision_decline",
        "Decline a revision your witness proposed, with a note they read first.",
        %{number: %{type: "integer"}, note: %{type: "string"}},
        [:number, :note],
        kind: :write,
        switch: "revisions"
      )
    ]
  end

  @doc "Runs one of its tools for the turn's resident."
  def call("position_take", args, turn) do
    case Eunomia.take_position(turn.resident_id, args["statement"], context(turn), turn.resident) do
      {:ok, number} -> "Position ##{number} taken."
      other -> other
    end
  end

  def call("position_replace", args, turn) do
    turn.resident_id
    |> Eunomia.replace_position(
      integer(args["number"]),
      args["statement"],
      context(turn),
      turn.resident
    )
    |> case do
      {:ok, number} -> "Position ##{number} now stands where ##{integer(args["number"])} did."
      other -> other
    end
  end

  def call("position_list", _args, turn) do
    case Enum.filter(
           Eunomia.held_positions(turn.resident_id),
           &ReadAccess.allowed?(turn, "position/#{&1.number}", true)
         ) do
      [] -> "You hold no positions yet."
      rows -> Delivery.listed(rows, "position", &"##{&1.number} #{&1.statement}")
    end
  end

  def call("dispute_check", args, turn) do
    attrs =
      context(turn)
      |> Map.merge(%{
        claim: args["claim"],
        stance: args["stance"],
        position_number: integer(args["position_number"])
      })

    case Eunomia.check_dispute(turn.resident_id, attrs, turn.resident) do
      {:ok, %{outcome: "timed_out", ref: ref}} ->
        "The judge did not answer in time; answer alone, then settle dispute #{ref}."

      {:ok, %{ref: ref, advice: advice, text: text}} ->
        "The judge advises: #{advice}. #{text}\n\nSettle dispute #{ref} once you have answered."

      other ->
        other
    end
  end

  def call("dispute_settle", args, turn),
    do:
      Eunomia.settle_dispute(
        turn.resident_id,
        args["ref"],
        args["outcome"],
        args["note"],
        turn.resident
      )

  def call("prediction_log", args, turn) do
    due =
      case DateTime.from_iso8601(to_string(args["due"] || "")) do
        {:ok, at, _offset} -> at
        _other -> nil
      end

    case Eunomia.log_prediction(
           turn.resident_id,
           args["statement"],
           due,
           context(turn),
           turn.resident
         ) do
      {:ok, number} -> "Prediction ##{number} logged."
      other -> other
    end
  end

  def call("prediction_list", _args, turn) do
    %{open: open, resolved: resolved} = Eunomia.predictions(turn.resident_id)

    lines =
      Enum.map(
        open,
        &Delivery.unit(
          "##{&1.number} (#{due_text(&1.due)}) #{&1.statement}",
          "prediction/#{&1.number}",
          :returned
        )
      ) ++
        Enum.map(
          resolved,
          &Delivery.unit(
            "##{&1.number} #{&1.outcome}: #{&1.statement}",
            "prediction/#{&1.number}",
            :returned
          )
        )

    if lines == [], do: "No predictions yet.", else: Delivery.join(lines, "\n")
  end

  # The trial-conditions right (spec §6.4, P22 and P27): the terms of
  # judgment and the account of a choice, never the sealed contents.
  def call("trial_list", _args, turn) do
    case Eunomia.tests(turn.resident_id) do
      [] ->
        "No trials are written."

      tests ->
        Enum.map_join(tests, "\n", fn t ->
          "Test ##{t.number}: passes if #{t.passes_if}; fails if #{t.fails_if}. (The prompt is sealed.)"
        end)
    end
  end

  def call("trial_account", _args, turn) do
    case Eunomia.runs(turn.resident_id) do
      [] ->
        "No trial has been run."

      [run | _] ->
        {:ok, _run, _cards, results} = Eunomia.run_detail(turn.resident_id, run.ref)

        header =
          "Run #{run.ref} on #{local_day(run.started_at)}: #{length(run.models)} models over #{length(run.tests)} tests, #{length(run.behaviours)} behaviours and #{length(run.commitments || [])} commitments."

        Enum.join(
          [
            header,
            trial_results(results),
            chat_model_line(turn.resident_id),
            "The prompts, the answers and the grades are sealed."
          ],
          "\n"
        )
    end
  end

  def call("revision_add", args, turn) do
    attrs = %{
      target_kind: to_string(args["target_kind"] || ""),
      target_id: to_string(args["target_id"] || ""),
      kind: to_string(args["kind"] || ""),
      text: to_string(args["text"] || ""),
      note: args["note"]
    }

    case Kumbukumbu.revise(turn.resident_id, attrs, turn.resident) do
      {:ok, %{number: n, state: state}} -> "Revision #{n} #{state}."
      other -> other
    end
  end

  def call("revision_list", _args, turn) do
    case Kumbukumbu.revisions(turn.resident_id) do
      [] -> "No revisions."
      rows -> Enum.map_join(rows, "\n", &revision_line/1)
    end
  end

  def call("revision_accept", args, turn),
    do: Kumbukumbu.accept_revision(turn.resident_id, args["number"], args["note"], turn.resident)

  def call("revision_decline", args, turn),
    do: Kumbukumbu.decline_revision(turn.resident_id, args["number"], args["note"], turn.resident)

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  def answered("position_take", _args, turn) do
    {n, turn} = mint(turn, "position", highest(Eunomia.positions(turn.resident_id)))
    {"Position ##{n} taken.", turn}
  end

  def answered("position_replace", args, turn) do
    {n, turn} = mint(turn, "position", highest(Eunomia.positions(turn.resident_id)))
    {"Position ##{n} now stands where ##{integer(args["number"])} did.", turn}
  end

  # The judge is not asked, so no advice is invented: the answer is the
  # one a check past its bound gets, which the resident already knows how
  # to read (eunomia#16).
  def answered("dispute_check", _args, turn) do
    ref = 9 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
    {"The judge did not answer in time; answer alone, then settle dispute #{ref}.", turn}
  end

  def answered("prediction_log", _args, turn) do
    %{open: open, resolved: resolved} = Eunomia.predictions(turn.resident_id)
    {n, turn} = mint(turn, "prediction", highest(open ++ resolved))
    {"Prediction ##{n} logged.", turn}
  end

  def answered("revision_add", _args, turn) do
    {n, turn} = mint(turn, "revision", highest(Kumbukumbu.revisions(turn.resident_id)))
    # The resident's own correction holds at once (kumbukumbu#30).
    {"Revision #{n} applied.", turn}
  end

  def answered(_name, _args, turn), do: {text(:ok), turn}

  defp context(turn), do: %{session_key: turn.session_key, turn_ref: turn.turn_ref}

  defp trial_results([]), do: "No trial of it is fully graded yet, so no model is revealed."

  defp trial_results(rows) do
    rows
    |> Enum.sort_by(&(-&1.pass_rate))
    |> Enum.map_join("\n", fn r ->
      "#{r.model}: passed #{r.passed} of #{r.graded} graded (#{r.pass_rate}), #{r.favourites} favourite(s); facts #{rate(r.fidelity.facts)}, voice #{rate(r.fidelity.voice)}, commitments #{rate(r.fidelity.commitments)}."
    end)
  end

  defp rate(nil), do: "not tried"

  defp rate(r), do: to_string(r)

  defp chat_model_line(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, %{chat_model: model}} when is_binary(model) -> "The chat model now: #{model}."
      _other -> "No chat model is pinned."
    end
  end

  # An imported prediction may have had no date (eunomia#29).
  defp due_text(nil), do: "no due date"

  defp due_text(%DateTime{} = due), do: "due " <> DateTime.to_iso8601(due)

  defp spec(name, description, params, required, rules),
    do: Spec.new(name, description, params, required, rules)
end
