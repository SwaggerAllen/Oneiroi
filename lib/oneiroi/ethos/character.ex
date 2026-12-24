defmodule Oneiroi.Ethos.Character do
  @moduledoc """
  The character aggregate on `ethos-<resident_id>` (spec §6.17). Pure:
  no clock, no randomness, no ids but the ones the resident aggregate
  minted. It holds the seeds with their states and the days they were
  cited, the habits as last revised, and the set of citations, so that
  a seed graduates toward a habit only once its citations confirm it
  across the required days, and a citation is recorded once.
  """

  alias Oneiroi.Ethos.Commands
  alias Oneiroi.Ethos.Error
  alias Oneiroi.Ethos.Events

  defstruct [
    :id,
    seeds: %{},
    habits: %{},
    citations: MapSet.new(),
    commitments: %{},
    intentions: %{},
    baseline_at: nil
  ]

  @type t :: %__MODULE__{}

  @stances ~w(keep change)
  # The situation features a trigger may name (spec §6.3): the closed set
  # the assembler can match without a model call. `words` are the
  # witness's words, `tags` a tag present on the conversation, `times`
  # the time of day. The resident proposes additions, and that is a code
  # change here.
  @trigger_keys ~w(words tags times)
  @times ~w(morning afternoon evening night)
  # A journal row is cited as `<day>/<n>` (ethos#24): it has no turn of
  # its own, and the people pass reads names out of it.
  @targets ~w(turn bookmark journal)
  # Where a seed may graduate to (P38's fork): a habit, a disposition
  # that needs behavioural citations; a position or a soul line, the
  # evaluative kinds, which need none; a portrait (ethos#21), a person
  # who has kept coming up, which needs citations on distinct days.
  @graduations ~w(habit position soul portrait)
  # What a change intention may be aimed at (ethos#26): something that
  # already exists, changed only through its own control.
  @intention_targets ~w(seed habit soul position)
  @name_limit 120
  # A seed is one short becoming, not an essay: the bound is a guess.
  @seed_limit 2_000

  @doc "The stances a habit takes: `keep` or `change`."
  @spec stances() :: [String.t()]
  def stances, do: @stances

  @doc "The times of day a trigger may name."
  @spec times() :: [String.t()]
  def times, do: @times

  @doc "The kinds a change intention may be aimed at (ethos#26)."
  @spec intention_targets() :: [String.t()]
  def intention_targets, do: @intention_targets

  @doc "The kinds a seed may graduate toward."
  @spec graduations() :: [String.t()]
  def graduations, do: @graduations

  @doc "Whether a trigger is well formed: a map of `words`, `tags` and `times` lists, at least one non-empty."
  @spec trigger_ok?(term()) :: boolean()
  def trigger_ok?(%{} = trigger) do
    keys = Map.keys(trigger)
    lists = Enum.map(@trigger_keys, &Map.get(trigger, &1, []))

    Enum.all?(keys, &(&1 in @trigger_keys)) and
      Enum.all?(lists, &(is_list(&1) and Enum.all?(&1, fn v -> is_binary(v) end))) and
      Enum.any?(lists, &(&1 != [])) and
      Enum.all?(Map.get(trigger, "times", []), &(&1 in @times))
  end

  def trigger_ok?(_other), do: false

  # ---- what a habit is, compared (ethos#29) ----

  @fields [:name, :stance, :words, :tags, :times]

  @doc """
  A habit in canonical form: its name and stance as written, and its
  trigger with string keys, all three of `words`, `tags` and `times`
  present (an absent key an empty list), each a list of strings. Takes a
  stored state, a projected row or an event's values alike.
  """
  @spec canonical(map() | nil) :: %{name: term(), stance: term(), trigger: map()}
  def canonical(nil), do: %{name: nil, stance: nil, trigger: canonical_trigger(nil)}

  def canonical(%{} = habit),
    do: %{
      name: Map.get(habit, :name),
      stance: Map.get(habit, :stance),
      trigger: canonical_trigger(Map.get(habit, :trigger))
    }

  @doc """
  A change's habit: each nil field of the command filled from the stored
  habit, and the trigger merged key by key (a key the command carries
  replaces that key's list, `[]` clearing it; a key it leaves out keeps
  its list). The lists are de-duplicated, keeping first occurrence. It
  compares nothing; a key outside the three, which only a malformed
  command carries, is kept for the checks to refuse.
  """
  @spec merge(map(), map()) :: %{name: term(), stance: term(), trigger: map()}
  def merge(stored, change) do
    base = canonical(stored)

    trigger =
      case Map.get(change, :trigger) do
        %{} = given -> Map.merge(base.trigger, given)
        _none -> base.trigger
      end

    %{
      name: keep(Map.get(change, :name), base.name),
      stance: keep(Map.get(change, :stance), base.stance),
      trigger: Map.new(trigger, fn {k, v} -> {k, if(is_list(v), do: Enum.uniq(v), else: v)} end)
    }
  end

  @doc """
  The fields two canonical habits differ in, in the order
  `#{inspect(@fields)}`: the name and the stance as written, each trigger
  key as a set, so order and repetition within a list are no change.
  The one definition of a difference (ethos#29).
  """
  @spec changed_fields(map(), map()) :: [atom()]
  def changed_fields(a, b) do
    Enum.filter(@fields, fn
      field when field in [:name, :stance] ->
        Map.get(a, field) != Map.get(b, field)

      key ->
        k = Atom.to_string(key)
        MapSet.new(Map.get(a.trigger, k, [])) != MapSet.new(Map.get(b.trigger, k, []))
    end)
  end

  @doc "Whether two canonical habits are the same: no field differs. Only the change clause asks it."
  @spec same?(map(), map()) :: boolean()
  def same?(a, b), do: changed_fields(a, b) == []

  defp keep(nil, stored), do: stored
  defp keep(given, _stored), do: given

  # A stored trigger is read by key name, string or atom: in memory the
  # aggregate holds the string keys it was given, but rebuilt from the
  # event log its nested maps come back with atom keys (ethos#29).
  defp canonical_trigger(%{} = trigger) do
    by_name = Map.new(trigger, fn {k, v} -> {to_string(k), v} end)

    Map.new(@trigger_keys, fn k ->
      {k, by_name |> Map.get(k, []) |> List.wrap() |> Enum.map(&to_string/1)}
    end)
  end

  defp canonical_trigger(_none), do: Map.new(@trigger_keys, &{&1, []})

  # ---- seeds ----

  def execute(%__MODULE__{seeds: seeds}, %Commands.PlantSeed{} = c) do
    cond do
      Map.has_key?(seeds, c.number) ->
        []

      not text_ok?(c.text, @seed_limit) ->
        {:error, Error.new(:ethos_seed_text_invalid, :ethos_plant_seed_text_invalid)}

      true ->
        %Events.SeedPlanted{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: c.number,
          text: c.text,
          origin: c.origin
        }
    end
  end

  def execute(%__MODULE__{seeds: seeds}, %Commands.WiltSeed{} = c) do
    with {:ok, _seed} <- open_seed(seeds, c.number),
         do: %Events.SeedWilted{actor: c.actor, at: c.at, id: c.id, number: c.number}
  end

  # Toward a habit only once confirmed across the required days (research
  # §3: if-then signatures are moderately reliable, so one burst of
  # citations is a hypothesis); toward an evaluative kind with no
  # behavioural evidence asked, because a taste is not a disposition.
  def execute(%__MODULE__{seeds: seeds}, %Commands.GraduateSeed{} = c) do
    with {:ok, seed} <- open_seed(seeds, c.number),
         :ok <- graduation_ok(c.to_kind),
         {:ok, door} <- door(c),
         :ok <- confirmed(seed, %{c | door: door}) do
      %Events.SeedGraduated{
        actor: c.actor,
        at: c.at,
        note: c.note,
        id: c.id,
        number: c.number,
        to_kind: c.to_kind,
        to_id: to_string(c.to_id),
        door: door
      }
    end
  end

  def execute(%__MODULE__{} = s, %Commands.CiteSeed{} = c) do
    with {:ok, _seed} <- open_seed(s.seeds, c.number),
         :ok <- target_ok(c) do
      if MapSet.member?(s.citations, citation_key(:seed, c)),
        do: [],
        else: %Events.SeedCited{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: c.number,
          target_kind: c.target_kind,
          target_id: to_string(c.target_id),
          movement: c.movement,
          moment_day: c.moment_day
        }
    end
  end

  # ---- habits ----

  def execute(%__MODULE__{habits: habits}, %Commands.DefineHabit{} = c) do
    cond do
      Map.has_key?(habits, c.number) ->
        []

      not text_ok?(c.name, @name_limit) ->
        {:error, Error.new(:ethos_name_invalid, :ethos_define_habit_name_invalid)}

      c.stance not in @stances ->
        {:error, Error.new(:ethos_stance_invalid, :ethos_define_habit_stance_invalid)}

      not trigger_ok?(c.trigger) ->
        {:error, Error.new(:ethos_trigger_invalid, :ethos_define_habit_trigger_invalid)}

      true ->
        %Events.HabitDefined{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: c.number,
          name: c.name,
          trigger: c.trigger,
          stance: c.stance,
          seed_number: c.seed_number
        }
    end
  end

  # A revision (ethos#29): what the command leaves nil keeps the stored
  # value, the trigger merged key by key, and the merged habit is held
  # to the checks a definition is; one that changes nothing, by the
  # field-wise comparison, records nothing.
  def execute(%__MODULE__{habits: habits}, %Commands.ChangeHabit{} = c) do
    case Map.fetch(habits, c.number) do
      :error ->
        {:error,
         Error.new(:ethos_no_such_habit, :ethos_change_habit_no_such_habit,
           number: c.number,
           named: "you have no habit ##{c.number}"
         )}

      {:ok, stored} ->
        merged = merge(stored, c)

        case revision_refused(merged, c.number) do
          nil -> changed_or_not(canonical(stored), merged, c)
          refused -> refused
        end
    end
  end

  def execute(%__MODULE__{habits: habits}, %Commands.AffirmHabit{} = c) do
    if Map.has_key?(habits, c.number),
      do: %Events.HabitAffirmed{
        actor: c.actor,
        at: c.at,
        note: c.note,
        id: c.id,
        number: c.number
      },
      else:
        {:error,
         Error.new(:ethos_no_such_habit, :ethos_affirm_habit_no_such_habit, number: c.number)}
  end

  def execute(%__MODULE__{} = s, %Commands.CiteHabit{} = c) do
    cond do
      not Map.has_key?(s.habits, c.number) ->
        {:error,
         Error.new(:ethos_no_such_habit, :ethos_cite_habit_no_such_habit, number: c.number)}

      c.target_kind not in @targets ->
        {:error,
         Error.new(:ethos_target_invalid, :ethos_cite_habit_target_invalid,
           kind: c.target_kind,
           id: c.target_id
         )}

      MapSet.member?(s.citations, citation_key(:habit, c)) ->
        []

      true ->
        %Events.HabitCited{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: c.number,
          target_kind: c.target_kind,
          target_id: to_string(c.target_id),
          movement: c.movement
        }
    end
  end

  # A soul line's citation: the target's kind is checked here, the line
  # at the edge (it is not this aggregate's state), and a citation is a
  # set, so the same moment cited twice is once.
  def execute(%__MODULE__{} = s, %Commands.CiteSoulLine{} = c) do
    with :ok <- target_ok(c) do
      if MapSet.member?(s.citations, citation_key(:soul, c)),
        do: [],
        else: %Events.SoulLineCited{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: c.number,
          target_kind: c.target_kind,
          target_id: to_string(c.target_id),
          movement: c.movement
        }
    end
  end

  # ---- commitments (spec §3.1, P19) ----

  # Once per number; the words and the person both present.
  def execute(%__MODULE__{commitments: commitments}, %Commands.MakeCommitment{} = c) do
    cond do
      Map.has_key?(commitments, c.number) ->
        []

      not present?(c.to) or not present?(c.text) ->
        {:error, Error.new(:ethos_commitment_invalid, :ethos_make_commitment_invalid)}

      true ->
        %Events.CommitmentMade{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: c.number,
          to: c.to,
          text: c.text
        }
    end
  end

  def execute(%__MODULE__{commitments: commitments}, %Commands.KeepCommitment{} = c) do
    with :ok <- open_commitment(commitments, c.number),
         do: %Events.CommitmentKept{
           actor: c.actor,
           at: c.at,
           note: c.note,
           id: c.id,
           number: c.number
         }
  end

  def execute(%__MODULE__{commitments: commitments}, %Commands.ReleaseCommitment{} = c) do
    with :ok <- open_commitment(commitments, c.number),
         do: %Events.CommitmentReleased{
           actor: c.actor,
           at: c.at,
           note: c.note,
           id: c.id,
           number: c.number
         }
  end

  # ---- change intentions (ethos#26) ----

  # Once per number; her words present; a target of the four kinds, which
  # the edge resolved before the number was minted (a seed must be open,
  # which this aggregate checks again since it holds the seeds).
  def execute(%__MODULE__{} = s, %Commands.RecordIntention{} = c) do
    cond do
      Map.has_key?(s.intentions, c.number) ->
        []

      not text_ok?(c.text, @seed_limit) ->
        {:error, Error.new(:ethos_intention_invalid, :ethos_record_intention_text_invalid)}

      c.target_kind not in @intention_targets ->
        {:error,
         Error.new(:ethos_intention_target_absent, :ethos_record_intention_kind_invalid,
           kind: c.target_kind,
           id: c.target_id
         )}

      c.target_kind == "seed" and not open_seed?(s.seeds, c.target_id) ->
        {:error,
         Error.new(:ethos_intention_target_absent, :ethos_record_intention_seed_not_open,
           kind: "seed",
           id: c.target_id
         )}

      true ->
        %Events.IntentionRecorded{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: c.number,
          text: c.text,
          target_kind: c.target_kind,
          target_id: to_string(c.target_id),
          origin: c.origin
        }
    end
  end

  def execute(%__MODULE__{intentions: intentions}, %Commands.ActIntention{} = c) do
    with :ok <- open_intention(intentions, c.number),
         do: %Events.IntentionActed{
           actor: c.actor,
           at: c.at,
           id: c.id,
           number: c.number,
           acted_kind: c.acted_kind,
           acted_id: to_string(c.acted_id),
           note: c.note
         }
  end

  def execute(%__MODULE__{intentions: intentions}, %Commands.DropIntention{} = c) do
    with :ok <- open_intention(intentions, c.number),
         do: %Events.IntentionDropped{
           actor: c.actor,
           at: c.at,
           note: c.note,
           id: c.id,
           number: c.number
         }
  end

  # A baseline is taken once per interval: the second within it is
  # refused, so the nightly pass asking every day lands one a week.
  def execute(%__MODULE__{baseline_at: last}, %Commands.TakeBaseline{} = c) do
    if last && DateTime.diff(c.at, last, :day) < c.interval_days,
      do: {:error, Error.new(:ethos_baseline_fresh, :ethos_take_baseline_fresh)},
      else: %Events.BaselineTaken{
        actor: c.actor,
        at: c.at,
        id: c.id,
        habits: c.habits,
        spread: c.spread,
        breadth: c.breadth
      }
  end

  # ---- apply ----

  def apply(%__MODULE__{} = s, %Events.SeedPlanted{} = e),
    do: %{s | id: e.id, seeds: Map.put(s.seeds, e.number, %{state: :open, days: MapSet.new()})}

  def apply(%__MODULE__{} = s, %Events.SeedWilted{} = e),
    do: put_in(s.seeds[e.number].state, :wilted)

  def apply(%__MODULE__{} = s, %Events.SeedGraduated{} = e),
    do: put_in(s.seeds[e.number].state, :graduated)

  # `update_in` on a path from the struct returns the whole struct, not
  # the field: the first version assigned that struct to `seeds` and lost
  # every citation, which the pure test caught on the second cite.
  def apply(%__MODULE__{} = s, %Events.SeedCited{} = e) do
    # The cited moment's day (ethos#23), else the citation's own.
    day = Map.get(e, :moment_day) || Date.to_iso8601(DateTime.to_date(e.at))
    s = update_in(s.seeds[e.number].days, &MapSet.put(&1, day))
    %{s | citations: MapSet.put(s.citations, citation_key(:seed, e))}
  end

  def apply(%__MODULE__{} = s, %Events.HabitDefined{} = e),
    do: %{s | id: e.id, habits: Map.put(s.habits, e.number, habit_state(e))}

  def apply(%__MODULE__{} = s, %Events.HabitChanged{} = e),
    do: %{s | habits: Map.put(s.habits, e.number, habit_state(e))}

  def apply(%__MODULE__{} = s, %Events.HabitAffirmed{}), do: s

  def apply(%__MODULE__{} = s, %Events.HabitCited{} = e),
    do: %{s | citations: MapSet.put(s.citations, citation_key(:habit, e))}

  def apply(%__MODULE__{} = s, %Events.SoulLineCited{} = e),
    do: %{s | citations: MapSet.put(s.citations, citation_key(:soul, e))}

  def apply(%__MODULE__{} = s, %Events.CommitmentMade{} = e),
    do: %{s | id: e.id, commitments: Map.put(s.commitments, e.number, :open)}

  def apply(%__MODULE__{} = s, %Events.CommitmentKept{} = e),
    do: %{s | commitments: Map.put(s.commitments, e.number, :kept)}

  def apply(%__MODULE__{} = s, %Events.CommitmentReleased{} = e),
    do: %{s | commitments: Map.put(s.commitments, e.number, :released)}

  def apply(%__MODULE__{} = s, %Events.IntentionRecorded{} = e),
    do: %{s | id: e.id, intentions: Map.put(s.intentions, e.number, :open)}

  def apply(%__MODULE__{} = s, %Events.IntentionActed{} = e),
    do: %{s | intentions: Map.put(s.intentions, e.number, :acted)}

  def apply(%__MODULE__{} = s, %Events.IntentionDropped{} = e),
    do: %{s | intentions: Map.put(s.intentions, e.number, :dropped)}

  def apply(%__MODULE__{} = s, %Events.BaselineTaken{} = e), do: %{s | baseline_at: e.at}

  # ---- helpers ----

  defp open_seed(seeds, number) do
    case Map.get(seeds, number) do
      nil -> {:error, Error.new(:ethos_no_such_seed, :ethos_open_seed_absent, number: number)}
      %{state: :open} = seed -> {:ok, seed}
      _closed -> {:error, Error.new(:ethos_seed_closed, :ethos_open_seed_closed, number: number)}
    end
  end

  defp open_seed?(seeds, id) do
    case Integer.parse(to_string(id)) do
      {n, ""} -> match?(%{state: :open}, Map.get(seeds, n))
      _other -> false
    end
  end

  defp open_intention(intentions, number) do
    case Map.get(intentions, number) do
      nil ->
        {:error,
         Error.new(:ethos_no_such_intention, :ethos_open_intention_absent, number: number)}

      :open ->
        :ok

      _closed ->
        {:error, Error.new(:ethos_intention_closed, :ethos_open_intention_closed, number: number)}
    end
  end

  defp open_commitment(commitments, number) do
    case Map.get(commitments, number) do
      nil ->
        {:error,
         Error.new(:ethos_no_such_commitment, :ethos_open_commitment_absent, number: number)}

      :open ->
        :ok

      _closed ->
        {:error,
         Error.new(:ethos_commitment_closed, :ethos_open_commitment_closed, number: number)}
    end
  end

  defp present?(text), do: is_binary(text) and String.trim(text) != ""

  defp graduation_ok(kind),
    do:
      if(kind in @graduations,
        do: :ok,
        else: {:error, Error.new(:ethos_graduation_invalid, :ethos_graduation_kind_invalid)}
      )

  # A portrait opened by a day about them or by his word (ethos#24) is
  # past the count: the edge checked the turn each cites, and the door is
  # on the event for anyone to read.
  defp confirmed(_seed, %{to_kind: "portrait", door: door})
       when door in ["conversation_for", "witness"],
       do: :ok

  defp confirmed(seed, %{to_kind: kind, required: required})
       when kind in ["habit", "portrait"] and is_integer(required) do
    if MapSet.size(seed.days) >= required,
      do: :ok,
      else:
        {:error,
         Error.new(:ethos_unconfirmed, :ethos_graduate_seed_unconfirmed,
           days: MapSet.size(seed.days),
           required: required
         )}
  end

  defp confirmed(_seed, _c), do: :ok

  @doors ~w(days conversation_for witness)

  # A portrait's door, `days` when none is named; no other kind has one.
  defp door(%{to_kind: "portrait", door: nil}), do: {:ok, nil}
  defp door(%{to_kind: "portrait", door: door}) when door in @doors, do: {:ok, door}
  defp door(%{door: nil}), do: {:ok, nil}

  defp door(%{door: door}),
    do: {:error, Error.new(:ethos_graduation_invalid, :ethos_graduate_door_invalid, door: door)}

  defp target_ok(%{target_kind: kind}) when kind in @targets, do: :ok

  defp target_ok(c),
    do:
      {:error,
       Error.new(:ethos_target_invalid, :ethos_citation_target_kind_invalid,
         kind: c.target_kind,
         id: c.target_id
       )}

  defp citation_key(kind, %{number: number, target_kind: target_kind, target_id: id}),
    do: {kind, number, target_kind, to_string(id)}

  defp habit_state(e), do: %{name: e.name, trigger: e.trigger, stance: e.stance}

  # The existing checks, on the merged habit, each named (janus#89).
  defp revision_refused(merged, number) do
    cond do
      not text_ok?(merged.name, @name_limit) ->
        {:error,
         Error.new(:ethos_name_invalid, :ethos_change_habit_name_invalid,
           named:
             "habit ##{number}'s name would be blank or longer than #{@name_limit} characters"
         )}

      merged.stance not in @stances ->
        {:error,
         Error.new(:ethos_stance_invalid, :ethos_change_habit_stance_invalid,
           named: "the stance #{inspect(merged.stance)} is neither keep nor change"
         )}

      times_outside(merged.trigger) != [] ->
        {:error,
         Error.new(:ethos_trigger_invalid, :ethos_change_habit_times_invalid,
           named:
             "times #{Enum.map_join(times_outside(merged.trigger), ", ", &inspect/1)} is not one of #{Enum.join(@times, ", ")}"
         )}

      trigger_shape_ok?(merged.trigger) and trigger_empty?(merged.trigger) ->
        {:error,
         Error.new(:ethos_trigger_invalid, :ethos_change_habit_trigger_empty,
           named: "that would leave habit ##{number}'s trigger with no words, tags or times"
         )}

      not trigger_ok?(merged.trigger) ->
        {:error, Error.new(:ethos_trigger_invalid, :ethos_change_habit_trigger_invalid)}

      true ->
        nil
    end
  end

  defp changed_or_not(stored, merged, c) do
    if same?(stored, merged),
      do: [],
      else: %Events.HabitChanged{
        actor: c.actor,
        at: c.at,
        id: c.id,
        number: c.number,
        name: merged.name,
        trigger: merged.trigger,
        stance: merged.stance
      }
  end

  defp times_outside(trigger) do
    case Map.get(trigger, "times", []) do
      times when is_list(times) -> Enum.reject(times, &(&1 in @times))
      _other -> []
    end
  end

  defp trigger_shape_ok?(trigger),
    do:
      Enum.all?(Map.keys(trigger), &(&1 in @trigger_keys)) and
        Enum.all?(Map.values(trigger), &(is_list(&1) and Enum.all?(&1, fn v -> is_binary(v) end)))

  defp trigger_empty?(trigger), do: Enum.all?(Map.values(trigger), &(&1 == []))

  defp text_ok?(text, limit),
    do: is_binary(text) and String.trim(text) != "" and String.length(text) <= limit
end
