defmodule Oneiroi.Brain.Bookmarks.Practice do
  @moduledoc """
  Her figures, habits, commitments and the state lines her turns carry
  (brain#47).
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Spec

  alias Oneiroi.Ethos
  alias Oneiroi.HuginnMuninn

  import Oneiroi.Brain.Toolkit

  @trigger_keys ~w(words tags times)

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "figure_list",
        "The figures: counters your witness defined, with their values counted from every increment, and countdowns to dates.",
        %{},
        [],
        kind: :read
      ),
      spec(
        "figure_increment",
        "Increment a counter by its key (by 1 unless said; negative corrects), with a note on why: your increment carries your name.",
        %{key: %{type: "string"}, by: %{type: "integer"}, note: %{type: "string"}},
        [:key, :note],
        kind: :write
      ),
      spec(
        "habit_define",
        "Name how you tend to act, in your own words, with the situation that calls for it (words your witness uses, tags on the conversation, times of day: morning, afternoon, evening, night) and whether you mean to keep or change it. With seed_number and a note, the seed graduates into this habit, which is refused until the seed has been cited on enough days.",
        %{
          name: %{type: "string"},
          words: %{type: "array", items: %{type: "string"}},
          tags: %{type: "array", items: %{type: "string"}},
          times: %{
            type: "array",
            items: %{type: "string", enum: ["morning", "afternoon", "evening", "night"]}
          },
          stance: %{type: "string", enum: ["keep", "change"]},
          seed_number: %{type: "integer"},
          note: %{type: "string"}
        },
        [:name, :stance],
        kind: :write,
        constraints: [
          %{when: {"seed_number", :any}, all: ~w(note)},
          %{at_least_one: ~w(words tags times)}
        ],
        coerce: %{"tags" => :wrap, "times" => :wrap, "words" => :wrap}
      ),
      spec(
        "habit_cite",
        "A turn was one: the habit cites the turn just now, by its number, or the earlier turn you name in `turn` (a turn ref from the transcript). Optionally, what this moment changed: the stance that followed, the intention adopted, where it can resume; each a phrase.",
        %{
          number: %{type: "integer"},
          turn: %{type: "string"},
          stance: %{type: "string"},
          intention: %{type: "string"},
          resume: %{type: "string"}
        },
        [:number],
        kind: :write,
        needs_turn: true
      ),
      spec(
        "habit_revise",
        "Revise one of your habits, by its number: give only what changes, its name, its words, tags or times (each list replaces that one, [] clears it), or its stance; whatever you leave out stays as it is. A revision is the same disposition said again: reworded, retargeted, or with its stance turned. A different disposition is a new habit_define.",
        %{
          number: %{type: "integer"},
          name: %{type: "string"},
          words: %{type: "array", items: %{type: "string"}},
          tags: %{type: "array", items: %{type: "string"}},
          times: %{
            type: "array",
            items: %{type: "string", enum: ["morning", "afternoon", "evening", "night"]}
          },
          stance: %{type: "string", enum: ["keep", "change"]}
        },
        [:number],
        kind: :write
      ),
      spec(
        "habit_list",
        "Your habits with their habit and connection scores, how many days they were cited on, the trigger each answers, and how often each was revised.",
        %{},
        [],
        kind: :read
      ),
      spec(
        "commitment_make",
        "Promise something to a person, in your own words: to whom (witness, or a name) and what. A commitment binds where a seed does not; it stays in your prefix until you keep it or are released, and the trials test whether a new model would keep it.",
        %{to: %{type: "string"}, text: %{type: "string"}},
        [:to, :text],
        kind: :write
      ),
      spec(
        "commitment_keep",
        "Mark a commitment kept, by its number, with a note on how.",
        %{number: %{type: "integer"}, note: %{type: "string"}},
        [:number, :note],
        kind: :write
      ),
      spec(
        "commitment_release",
        "Release yourself from a commitment, by its number, with a note on why; your witness can release you too.",
        %{number: %{type: "integer"}, note: %{type: "string"}},
        [:number, :note],
        kind: :write
      ),
      spec(
        "commitment_list",
        "Your commitments, open and closed, with their numbers.",
        %{},
        [],
        kind: :read
      ),
      spec(
        "state_set",
        "Write a line of your present, overwriting it: where you are running, today's plan (done, queued, slipped and why), the numbers you keep re-deriving, what you are noticing; or a key of your own. Rewriting it with the same words marks it verified now. It shows at the top of every turn; keep it small. key: lower case, digits, _ and -; text: at most 2,000 characters.",
        %{key: %{type: "string"}, text: %{type: "string"}},
        [:key, :text],
        kind: :write
      ),
      spec(
        "state_clear",
        "Drop a line of your present you no longer keep; its words stay in the transcript and your repository.",
        %{key: %{type: "string"}},
        [:key],
        kind: :write
      )
    ]
  end

  @doc "Runs one of its tools for the turn's resident."
  def call("habit_define", args, turn) do
    Ethos.define_habit(
      turn.resident_id,
      %{
        name: args["name"],
        trigger: %{
          "words" => args["words"] || [],
          "tags" => args["tags"] || [],
          "times" => args["times"] || []
        },
        stance: args["stance"] || "keep",
        seed_number: seed_number(args["seed_number"]),
        note: args["note"]
      },
      turn.resident
    )
    |> case do
      {:ok, number} -> "Named as habit ##{number}."
      other -> other
    end
  end

  def call("habit_cite", args, turn),
    do:
      Ethos.cite_habit(
        turn.resident_id,
        integer(args["number"]),
        "turn",
        cited_turn(args, turn),
        turn.resident,
        movement(args)
      )

  def call("habit_revise", args, turn) do
    number = integer(args["number"])
    trigger = args |> Map.take(@trigger_keys) |> Map.reject(fn {_k, v} -> is_nil(v) end)

    attrs =
      %{name: args["name"], stance: args["stance"]}
      |> Map.reject(fn {_k, v} -> is_nil(v) end)
      |> then(&if(trigger == %{}, do: &1, else: Map.put(&1, :trigger, trigger)))

    cond do
      is_nil(number) ->
        "#{not_done()}name the habit to revise by its number; nothing was revised."

      attrs == %{} ->
        "#{not_done()}give at least one of name, words, tags, times or stance to revise habit ##{number}; nothing was revised."

      true ->
        case Ethos.revise_habit(turn.resident_id, number, attrs, turn.resident) do
          {:ok, :unchanged} ->
            "#{not_done()}habit ##{number} already reads so; nothing was revised."

          {:ok, %{changed: [], after: now}} ->
            "Revised habit ##{number} (it had been revised in another turn since I read it): #{values(now)}."

          {:ok, %{changed: changed, before: was, after: now}} ->
            "Revised habit ##{number}: " <>
              Enum.map_join(changed, "; ", &field_change(&1, was, now)) <> "."

          other ->
            other
        end
    end
  end

  def call("habit_list", _args, turn) do
    case Ethos.habits(turn.resident_id) do
      [] ->
        "No habits named yet."

      rows ->
        intentions = Ethos.intentions(turn.resident_id)

        Toolkit.delivery_listed(
          rows,
          "habit",
          &("##{&1.number} #{&1.name} (#{&1.stance}): habit #{&1.habit}, connection #{&1.connection}, cited on #{&1.days} day(s)" <>
              trigger_line(&1.trigger) <>
              revised_line(&1.revisions) <> intended(intentions, &1.number))
        )
    end
  end

  def call("commitment_make", args, turn) do
    case Ethos.make_commitment(
           turn.resident_id,
           to_string(args["to"] || ""),
           to_string(args["text"] || ""),
           turn.resident
         ) do
      {:ok, number} -> "Promised, as commitment ##{number}."
      other -> other
    end
  end

  def call("commitment_keep", args, turn),
    do:
      Ethos.keep_commitment(
        turn.resident_id,
        integer(args["number"]) || 0,
        args["note"],
        turn.resident
      )

  def call("commitment_release", args, turn),
    do:
      Ethos.release_commitment(
        turn.resident_id,
        integer(args["number"]) || 0,
        args["note"],
        turn.resident
      )

  def call("state_set", args, turn) do
    text = args["text"]

    # The bound is the command's (2,000 characters), said here in words:
    # the command bus's refusal names only its class, which read as a
    # missing actor (letter #1011, 2026-11-16).
    if is_binary(text) and String.length(text) > 2000 do
      "#{not_done()}a state line is at most 2,000 characters, and this one is #{String.length(text)}; shorten it and write it again."
    else
      case AgathosDaimon.set_state_line(
             turn.resident_id,
             to_string(args["key"] || ""),
             text,
             turn.resident
           ) do
        :ok -> "The #{args["key"]} line is written, verified now."
        other -> other
      end
    end
  end

  def call("state_clear", args, turn) do
    case AgathosDaimon.clear_state_line(
           turn.resident_id,
           to_string(args["key"] || ""),
           turn.resident
         ) do
      :ok -> "The #{args["key"]} line is cleared."
      other -> other
    end
  end

  def call("commitment_list", _args, turn) do
    case Ethos.commitments(turn.resident_id) do
      [] ->
        "No commitments made."

      rows ->
        Toolkit.delivery_listed(rows, "commitment", &commitment_line/1)
    end
  end

  # ---- figures (spec §6.13) ----

  def call("figure_list", _args, turn) do
    case HuginnMuninn.figures(turn.resident_id) do
      [] ->
        "No figures yet."

      rows ->
        Toolkit.delivery_listed(
          rows,
          "figure",
          &"figure/#{&1.key} #{&1.label}: #{&1.value} (#{&1.kind})"
        )
    end
  end

  def call("figure_increment", args, turn),
    do:
      HuginnMuninn.increment(
        turn.resident_id,
        args["key"],
        integer(args["by"]) || 1,
        args["note"],
        turn.resident
      )

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  def answered("habit_define", _args, turn) do
    {n, turn} = mint(turn, "habit", highest(Ethos.habits(turn.resident_id)))
    {"Named as habit ##{n}.", turn}
  end

  def answered("commitment_make", _args, turn) do
    {n, turn} = mint(turn, "commitment", highest(Ethos.commitments(turn.resident_id)))
    {"Promised, as commitment ##{n}.", turn}
  end

  def answered(_name, _args, turn), do: {text(:ok), turn}

  # A revision's answer names each changed field as old to new
  # (ethos#29, brain#188), a trigger key as its lists.
  defp field_change(field, was, now) when field in [:name, :stance],
    do: "#{field} #{field_value(field, was)} → #{field_value(field, now)}"

  defp field_change(key, was, now),
    do: "#{key} #{list(was.trigger, key)} → #{list(now.trigger, key)}"

  defp field_value(:name, habit), do: inspect(habit.name)
  defp field_value(:stance, habit), do: to_string(habit.stance)

  defp list(trigger, key),
    do: "[" <> Enum.join(Map.get(trigger, Atom.to_string(key), []), ", ") <> "]"

  defp values(habit),
    do:
      "name #{inspect(habit.name)}; stance #{habit.stance}; " <>
        Enum.map_join(~w(words tags times)a, "; ", &"#{&1} #{list(habit.trigger, &1)}")

  # Her list shows what she would revise (brain#188): the trigger's
  # non-empty keys, and how often the habit was revised.
  defp trigger_line(trigger) do
    canonical = Ethos.Character.canonical(%{trigger: trigger}).trigger

    case Enum.reject(@trigger_keys, &(canonical[&1] == [])) do
      [] -> ""
      keys -> "; " <> Enum.map_join(keys, "; ", &"#{&1}: #{Enum.join(canonical[&1], ", ")}")
    end
  end

  defp revised_line(n) when is_integer(n) and n > 0, do: "; revised #{n}x"
  defp revised_line(_none), do: ""

  # No seed has a number below one, so 0, or the -0 a model sent in
  # fixture run 41248366617's turn 4 for an argument it had no use for,
  # names none and the habit is defined without graduating anything.
  defp seed_number(n) when is_integer(n) and n > 0, do: n

  defp seed_number(_none), do: nil

  # The open change intentions aimed at a habit ride beside it
  # (ethos#26, brain#176).
  defp intended(intentions, number) do
    case Ethos.Intentions.open_on(intentions, "habit", number) do
      [] ->
        ""

      open ->
        " " <> Enum.map_join(open, " ", &"(open change intention ##{&1.number}: #{&1.text})")
    end
  end

  defp commitment_line(c) do
    "##{c.number} (#{c.state}) to #{c.to}: #{c.text}" <>
      if(c.note, do: " Note: #{c.note}", else: "")
  end

  defp spec(name, description, params, required, rules),
    do: Toolkit.spec_new(name, description, params, required, rules)
end
