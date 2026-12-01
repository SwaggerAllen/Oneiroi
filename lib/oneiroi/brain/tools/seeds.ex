defmodule Oneiroi.Brain.Tools.Seeds do
  @moduledoc """
  Her seeds: planted by the night passes, cited, wilted or graduated
  (brain#91).
  """

  alias Oneiroi.Brain.Tools.Spec
  alias Oneiroi.Ethos

  import Oneiroi.Brain.Tools.Args
  import Oneiroi.Brain.Tools.Common

  # The night passes' tools (brain#91; the witness, 2026-11-13): planting
  # is housekeeping's, never the day's (`night: true` on its spec).
  @plant_by_night "planting a seed is for the night passes, not the day's turns. Note what you noticed in your journal; the behaviour pass reads the day tonight."

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "seed_plant",
        "Plant a seed: something you might be becoming, or a person who keeps coming up in your life, in your own words, dated and non-binding. Nobody holds you to it; it wilts without ceremony if it does not grow. Planting is for the night passes only (brain#91): offered in a housekeeping conversation, never in the day's.",
        %{text: %{type: "string"}},
        [:text],
        kind: :write,
        night: true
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
        kind: :write
      ),
      spec(
        "seed_list",
        "Your seeds, open and closed, with how many days each was cited on.",
        %{},
        [],
        kind: :read
      )
    ]
  end

  # Planting is the night passes' (brain#91; the witness, 2026-11-13: she
  # rarely seeds during the day): refused outside a housekeeping turn,
  # whatever offered the tool.
  @doc "Runs one of its tools for the turn's resident."
  def call("seed_plant", args, turn) do
    if Map.get(turn, :mode) == :housekeeping do
      case Ethos.plant_seed(turn.resident_id, to_string(args["text"] || ""), turn.resident) do
        {:ok, number} -> "Planted seed ##{number}."
        other -> other
      end
    else
      not_done() <> @plant_by_night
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
        Enum.map_join(rows, "\n", &seed_line/1)
    end
  end

  # A trial answers as the real call would (brain#91): planting outside a
  # housekeeping turn is refused there too.
  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  def answered("seed_plant", _args, turn) do
    if Map.get(turn, :mode) == :housekeeping do
      {n, turn} = mint(turn, "seed", highest(Ethos.seeds(turn.resident_id)))
      {"Planted seed ##{n}.", turn}
    else
      {not_done() <> @plant_by_night, turn}
    end
  end

  def answered(_name, _args, turn), do: {text(:ok), turn}

  defp seed_line(s) do
    became =
      if s.graduated_to_kind, do: " to #{s.graduated_to_kind} #{s.graduated_to_id}", else: ""

    "##{s.number} (#{s.state}#{became}) cited on #{s.days} day(s): #{s.text}"
  end

  defp spec(name, description, params, required, rules),
    do: Spec.new(name, description, params, required, rules)
end
