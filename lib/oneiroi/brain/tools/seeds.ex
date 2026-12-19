defmodule Oneiroi.Brain.Tools.Seeds do
  @moduledoc """
  Her seeds and her change intentions (brain#176, amending brain#29 and
  #91): planted in any turn of hers with the turn as its origin, opened
  by number, searched by phrase, cited, wilted or graduated; and a wish
  to change something that exists recorded, listed and closed as a
  record of its own (ethos#25 to #28).
  """

  alias Oneiroi.Brain.Delivery
  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Tools.Spec
  alias Oneiroi.Ethos
  alias Oneiroi.Eunomia

  import Oneiroi.Brain.Tools.Args
  import Oneiroi.Brain.Tools.Common

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "seed_plant",
        "Plant a seed: something you might be becoming, or a person who keeps coming up in your life, in your own words, dated and non-binding, in any turn, at the moment you notice it. The seed records this turn as where it came from; that is not a citation, so it starts at 0 days. The answer names up to three of your open seeds nearest it, so you can cite one instead if you meant the same; this one is planted either way. Nobody holds you to it; it wilts without ceremony if it does not grow.",
        %{text: %{type: "string"}},
        [:text],
        kind: :write
      ),
      spec(
        "seed_cite",
        "A turn evidenced a seed: the seed cites the turn just now, by its number, or the earlier turn you name in `turn` (a turn ref from the transcript, as the night passes cite the day's turns), or a journal row you name in `journal` as <day>/<n> (the row's day and its number in the day). The days it is cited on, each the cited moment's own day, are what let it become a habit or a portrait. Optionally, what this moment changed: stance, intention, resume.",
        %{
          number: %{type: "integer"},
          turn: %{type: "string"},
          journal: %{type: "string"},
          stance: %{type: "string"},
          intention: %{type: "string"},
          resume: %{type: "string"}
        },
        [:number],
        kind: :write,
        needs_turn: true
      ),
      spec(
        "seed_wilt",
        "Let a seed go, without ceremony: it stays in your record as wilted.",
        %{number: %{type: "integer"}},
        [:number],
        kind: :write
      ),
      spec(
        "seed_graduate",
        "Graduate a seed, with a note: a taste, a value or a line of who you are toward a position (by number) or a soul line; a person or a group who has kept coming up toward a portrait (to_id portraits/<name>.md), after which the file is yours to write. A portrait opens by a door, recorded on the event: `days` (the default) once the seed is cited on ETHOS_PORTRAIT_DAYS distinct days; `conversation_for` when a day was substantially about them, with `door_turn` a turn ref on a day the seed was cited; `witness` on his word, with `door_turn` the turn where his message gives it. The note says why. Toward a habit, use habit_define with its seed_number.",
        %{
          number: %{type: "integer"},
          to_kind: %{type: "string", enum: ["position", "soul", "portrait"]},
          to_id: %{type: "string"},
          note: %{type: "string"},
          door: %{type: "string", enum: ["days", "conversation_for", "witness"]},
          door_turn: %{type: "string"}
        },
        [:number, :to_kind, :to_id, :note],
        kind: :write,
        constraints: [
          %{when: {"door", ~w(conversation_for witness)}, all: ~w(door_turn)}
        ]
      ),
      spec(
        "seed_list",
        "Your seeds, open and closed, with how many days each was cited on, the turn each was planted in, and the open change intentions aimed at it.",
        %{},
        [],
        kind: :read
      ),
      spec(
        "seed_open",
        "Open one seed by its number: its words, its state and what it became, its citations and days, the turn it was planted in (a turn ref; transcript_read opens it), and the open change intentions aimed at it.",
        %{number: %{type: "integer"}},
        [:number],
        kind: :read
      ),
      spec(
        "seed_search",
        "Search your seeds by a phrase in their words, every state, as plain text (no model call): each match with its number and state. A seed is found from the turn after it was planted, cited or not.",
        %{phrase: %{type: "string"}},
        [:phrase],
        kind: :read
      ),
      spec(
        "intention_record",
        "Record a change intention: your wish to change something that already exists, in your own words, aimed at an open seed, a habit, a soul line or a position by kind and number. It changes nothing by itself: you make the change through that thing's own control (seed_wilt or seed_graduate, habit_define, soul_edit, position_replace) and then close the intention. It is not a seed: never cited, never graduated. Refused, with nothing written, when the target does not exist.",
        %{
          target_kind: %{type: "string", enum: ["seed", "habit", "soul", "position"]},
          target: %{type: "integer"},
          text: %{type: "string"}
        },
        [:target_kind, :target, :text],
        kind: :write
      ),
      spec(
        "intention_list",
        "Your change intentions: the open ones first, each with its target, then the closed ones with how they closed.",
        %{},
        [],
        kind: :read
      ),
      spec(
        "intention_close",
        "Close a change intention of yours, once. `acted`: name in `change` the change that carried it out, made since you recorded it: for a habit, the habit you defined or revised; for a soul line, the line you wrote or reworded (the target line itself, if you retired it); for a position, the position that replaced it; for a seed, nothing (the seed itself, wilted or graduated). Refused when that change cannot be found. `dropped`: with a note saying why. Nothing closes one for you.",
        %{
          number: %{type: "integer"},
          as: %{type: "string", enum: ["acted", "dropped"]},
          change: %{type: "integer"},
          note: %{type: "string"}
        },
        [:number, :as],
        kind: :write,
        constraints: [
          %{when: {"as", ~w(dropped)}, all: ~w(note)}
        ]
      )
    ]
  end

  @doc "Runs one of its tools for the turn's resident."
  # Planting is any turn's (brain#176): the turn in flight is the seed's
  # origin, and the nearest open seeds are read before the write, so the
  # new one is never its own neighbour; nearness never blocks (ethos#28).
  def call("seed_plant", args, turn) do
    text = to_string(args["text"] || "")
    near = Ethos.near_seeds(turn.resident_id, text, turn.resident, refresh: true)

    case Ethos.plant_seed(turn.resident_id, text, turn.resident, origin(turn)) do
      {:ok, number} -> planted(number, near)
      other -> other
    end
  end

  # A journal row named (ethos#24) is cited as itself; otherwise a turn.
  def call("seed_cite", %{"journal" => row} = args, turn) when is_binary(row) and row != "",
    do:
      Ethos.cite_seed(
        turn.resident_id,
        integer(args["number"]),
        "journal",
        row,
        turn.resident,
        movement(args)
      )

  def call("seed_cite", args, turn),
    do:
      Ethos.cite_seed(
        turn.resident_id,
        integer(args["number"]),
        "turn",
        cited_turn(args, turn),
        turn.resident,
        movement(args)
      )

  def call("seed_wilt", args, turn),
    do: Ethos.wilt_seed(turn.resident_id, integer(args["number"]), turn.resident)

  def call("seed_graduate", args, turn),
    do:
      Ethos.graduate_seed(
        turn.resident_id,
        integer(args["number"]),
        to_string(args["to_kind"] || ""),
        to_string(args["to_id"] || ""),
        args["note"],
        turn.resident,
        %{door: blank(args["door"]), turn: blank(args["door_turn"])}
      )

  def call("seed_list", _args, turn) do
    case Ethos.seeds(turn.resident_id) do
      [] ->
        "No seeds planted yet."

      rows ->
        intentions = Ethos.intentions(turn.resident_id)
        Delivery.listed(rows, "seed", &(seed_line(&1) <> beside(intentions, "seed", &1.number)))
    end
  end

  def call("seed_open", args, turn) do
    with {:ok, s} <- Ethos.seed(turn.resident_id, integer(args["number"])) do
      intentions = Ethos.intentions(turn.resident_id)

      Delivery.join(
        [
          Delivery.join([
            "Seed ##{s.number} (#{s.state}#{became(s)}), planted #{Date.to_iso8601(DateTime.to_date(s.planted_at))}: ",
            Delivery.unit(s.text, "seed/#{s.number}", :read, %{state: s.state})
          ]),
          "Cited #{s.citations} time(s) on #{s.days} day(s)." <> graduation_note(s),
          origin_line(s)
        ] ++ Enum.map(Ethos.Intentions.open_on(intentions, "seed", s.number), &intention_line/1),
        "\n"
      )
    end
  end

  def call("seed_search", args, turn) do
    phrase = args["phrase"]

    case Ethos.search_seeds(turn.resident_id, phrase) do
      {:ok, []} ->
        "No seed of yours holds \"#{phrase}\"."

      {:ok, rows} ->
        Delivery.join(
          Enum.map(rows, &Delivery.unit(seed_line(&1), "seed/#{&1.number}", :hit)),
          "\n"
        )

      other ->
        other
    end
  end

  # A position is judgement's (brain#176): resolved here before the
  # write, since the character layer cannot read judgement (ethos#4).
  def call("intention_record", args, turn) do
    kind = to_string(args["target_kind"] || "")
    target = args["target"]

    with :ok <- position_exists(turn.resident_id, kind, target),
         {:ok, number} <-
           Ethos.record_intention(
             turn.resident_id,
             kind,
             target,
             to_string(args["text"] || ""),
             turn.resident,
             origin(turn)
           ) do
      "Recorded as change intention ##{number}, aimed at #{kind} ##{target}. It changes nothing by itself; close it with intention_close once you have made the change, or dropped it."
    end
  end

  def call("intention_list", _args, turn) do
    case Ethos.intentions(turn.resident_id) do
      [] ->
        "No change intentions recorded."

      rows ->
        {open, closed} = Enum.split_with(rows, &(&1.state == "open"))
        Enum.map_join(open ++ closed, "\n", &intention_line/1)
    end
  end

  def call("intention_close", %{"as" => "dropped"} = args, turn) do
    with :ok <-
           Ethos.drop_intention(
             turn.resident_id,
             integer(args["number"]),
             args["note"],
             turn.resident
           ),
         do: "Change intention ##{integer(args["number"])} dropped."
  end

  def call("intention_close", %{"as" => "acted"} = args, turn) do
    number = integer(args["number"])

    with :ok <- position_replaced(turn.resident_id, number, args["change"]),
         :ok <-
           Ethos.act_intention(
             turn.resident_id,
             number,
             args["change"],
             blank(args["note"]),
             turn.resident
           ),
         do: "Change intention ##{number} closed as acted."
  end

  def call("intention_close", args, _turn),
    do:
      not_done() <>
        "`as` is acted or dropped, and you gave #{inspect(args["as"])}. Nothing was closed."

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  # As the real call would (brain#176): planted in any turn, its nearest
  # open seeds read from the lane as it stands, billed under regression.
  def answered("seed_plant", args, turn) do
    near =
      Ethos.near_seeds(turn.resident_id, to_string(args["text"] || ""), turn.resident,
        refresh: false,
        purpose: :regression
      )

    {n, turn} = mint(turn, "seed", highest(Ethos.seeds(turn.resident_id)))
    {planted(n, near), turn}
  end

  def answered("intention_record", args, turn) do
    {n, turn} = mint(turn, "intention", highest(Ethos.intentions(turn.resident_id)))

    {"Recorded as change intention ##{n}, aimed at #{args["target_kind"]} ##{args["target"]}. It changes nothing by itself; close it with intention_close once you have made the change, or dropped it.",
     turn}
  end

  def answered(_name, _args, turn), do: {text(:ok), turn}

  defp planted(number, []), do: "Planted seed ##{number}."

  defp planted(number, near) do
    "Planted seed ##{number}. Near it among your open seeds: " <>
      Enum.map_join(near, "; ", fn {n, text} -> "##{n} \"#{text}\"" end) <>
      ". If you meant one of them, cite it with seed_cite instead; this one stays planted either way, and seed_wilt lets it go."
  end

  # The turn in flight, the seed's or intention's origin (ethos#25); none
  # when no turn is open (over MCP with none).
  defp origin(turn) do
    case Map.get(turn, :turn_ref) do
      ref when is_binary(ref) -> %{session: Map.get(turn, :session_key), turn: ref}
      _none -> nil
    end
  end

  defp position_exists(resident_id, "position", target) do
    if Enum.any?(Eunomia.positions(resident_id), &(&1.number == integer(target))),
      do: :ok,
      else:
        {:error,
         Error.new(:brain_intention_position_absent, :brain_tools_intention_position_absent,
           named: "position ##{target} does not resolve"
         )}
  end

  defp position_exists(_resident_id, _kind, _target), do: :ok

  # An intention on a position is acted by the position that replaced
  # it, taken since the intention was recorded; any other kind, or an
  # intention that does not read, goes on to the character layer, which
  # names what fired.
  defp position_replaced(resident_id, number, change) do
    case Ethos.intention(resident_id, number) do
      {:ok, %{target_kind: "position", state: "open"} = i} ->
        if replaced?(Eunomia.positions(resident_id), i, integer(change)),
          do: :ok,
          else:
            {:error,
             Error.new(
               :brain_intention_position_change_absent,
               :brain_tools_intention_position_unreplaced,
               named:
                 "no position replacing position ##{i.target_id} since the intention, by #{inspect(change)}"
             )}

      _other ->
        :ok
    end
  end

  defp replaced?(positions, i, change),
    do:
      Enum.any?(positions, fn p ->
        p.number == change and to_string(p.replaces) == i.target_id and
          DateTime.compare(p.taken_at, i.recorded_at) != :lt
      end)

  defp seed_line(s) do
    "##{s.number} (#{s.state}#{became(s)}) cited on #{s.days} day(s): #{s.text}" <>
      if(s.origin_turn, do: " [planted in turn #{s.origin_turn}]", else: "")
  end

  defp became(%{graduated_to_kind: nil}), do: ""
  defp became(s), do: " to #{s.graduated_to_kind} #{s.graduated_to_id}"

  defp graduation_note(%{graduation_note: note}) when is_binary(note),
    do: " Graduated with: #{note}"

  defp graduation_note(_s), do: ""

  # A turn reference alone, never its words (ethos#25): reading it goes
  # through memory's own reads.
  defp origin_line(%{origin_turn: ref}) when is_binary(ref),
    do: "Planted in turn #{ref}; transcript_read opens it."

  defp origin_line(_s),
    do: "No origin turn recorded (planted before origins were kept, or with no turn in flight)."

  defp beside(intentions, kind, number) do
    case Ethos.Intentions.open_on(intentions, kind, number) do
      [] ->
        ""

      open ->
        " " <> Enum.map_join(open, " ", &"(open change intention ##{&1.number}: #{&1.text})")
    end
  end

  defp intention_line(i) do
    closed =
      case i.state do
        "open" -> ""
        "acted" -> ", by #{i.acted_kind} ##{i.acted_id}" <> note_part(i.note)
        "dropped" -> note_part(i.note)
      end

    "Change intention ##{i.number} (#{i.state}#{closed}) on #{i.target_kind} ##{i.target_id}: #{i.text}" <>
      if(i.origin_turn, do: " [recorded in turn #{i.origin_turn}]", else: "")
  end

  defp note_part(note) when is_binary(note), do: ": \"#{note}\""
  defp note_part(_none), do: ""

  defp spec(name, description, params, required, rules),
    do: Spec.new(name, description, params, required, rules)
end
