defmodule Oneiroi.Sunna.Rules.Gates do
  @moduledoc """
  A gate's rules, pure (sunna/queue#28 to #31): which review guards which
  activity, the shape rule read with a task's recorded drops, a drop's
  record and the activity it names, and whether an arrangement changes
  the set of reviews, which only the gate act may do.

  A review guards an activity when its artifact, its destination and the
  activity's declared action all match (sunna/queue#28): the action is
  the external action its plugin declares (`Plugins.external_action/1`),
  so a review naming a built-in's verb matches it as before; a
  `queue.promote-to-house`, guarded but declaring none, is matched by its
  type. The destination is the activity's own, else its plugin's. Where
  the activity's plugin names the review plugin that alone guards it
  (`Plugins.guarded_by/1`, xenia#29), only a review of that plugin does,
  found past reviews standing between them (`guard_layer/3`).
  """

  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Rules.Plugins

  @doc "The action a review in front of an activity must name: its plugin's external action, else its type."
  @spec action(map()) :: String.t() | nil
  def action(act) do
    case Plugins.external_action(act) do
      %{action: a} -> a
      _none -> get(act, :type)
    end
  end

  @doc "The destination a review in front of an activity must name: its own, else its plugin's."
  @spec destination(map()) :: String.t() | nil
  def destination(act) do
    case {get(act, :destination), Plugins.external_action(act)} do
      {d, _} when is_binary(d) -> d
      {_, %{destination: d}} -> d
      _none -> nil
    end
  end

  @doc """
  Whether `review` guards `act` (sunna/queue#28): a review, in front of
  a guarded activity, of its artifact, its destination and its action.
  """
  @spec guards?(map(), map()) :: boolean()
  def guards?(review, act) do
    get(review, :type) == "review" and is_map(act) and Plugins.guarded?(act) and
      get(review, :artifact) == get(act, :artifact) and
      get(review, :destination) == destination(act) and get(review, :action) == action(act) and
      guard_plugin?(review, act)
  end

  # Where the activity's plugin names the review plugin that alone guards
  # it (xenia#29), a review of any other plugin guards nothing there.
  defp guard_plugin?(review, act) do
    case Plugins.guarded_by(act) do
      nil -> true
      key -> Plugins.key(review) == key
    end
  end

  @doc """
  The index of the layer holding the review that guards the activity
  `act` at layer `i` (`layers` of specs), or nil: the layer directly
  before it; where its plugin names its guard (`Plugins.guarded_by/1`),
  the nearest earlier one past layers holding only reviews, since another
  review standing between guards nothing there (sunna/queue#28, xenia#29).
  """
  @spec guard_layer([[map()]], non_neg_integer(), map()) :: non_neg_integer() | nil
  def guard_layer(_layers, 0, _act), do: nil

  def guard_layer(layers, i, act) when is_integer(i) and i > 0 do
    named? = is_binary(Plugins.guarded_by(act))

    Enum.reduce_while((i - 1)..0//-1, nil, fn j, nil ->
      layer = Enum.at(layers, j) || []

      cond do
        Enum.any?(layer, &guards?(&1, act)) -> {:halt, j}
        named? and Enum.all?(layer, &(get(&1, :type) == "review")) -> {:cont, nil}
        true -> {:halt, nil}
      end
    end)
  end

  def guard_layer(_layers, _i, _act), do: nil

  @doc """
  The guarded activities the review at layer `i` (`layers` of specs)
  stands guard for, each `{spec, layer, index}`: those after it whose
  guard it is (`guard_layer/3`).
  """
  @spec guarded_after([[map()]], non_neg_integer(), map()) :: [
          {map(), non_neg_integer(), non_neg_integer()}
        ]
  def guarded_after(layers, i, review) do
    for {layer, k} <- layers |> Enum.with_index() |> Enum.drop(i + 1),
        {a, j} <- Enum.with_index(layer),
        guards?(review, a),
        guard_layer(layers, k, a) == i,
        do: {a, k, j}
  end

  @doc """
  The shape rule (sunna/queue#28) over layers of ids and their specs: the
  ids of the gated activities that sit neither directly after a review
  guarding them nor under a recorded drop naming them (`excused`).
  """
  @spec shape_errors([[String.t()]], map(), [String.t()]) :: [String.t()]
  def shape_errors(layers, specs, excused \\ []) do
    layers
    |> Enum.with_index()
    |> Enum.flat_map(fn {layer, i} ->
      for id <- layer,
          Plugins.gated?(specs[id]),
          id not in excused,
          not reviewed?(layers, specs, i, specs[id]),
          do: id
    end)
  end

  defp reviewed?(_layers, _specs, 0, _gated), do: false

  defp reviewed?(layers, specs, i, gated) do
    spec_layers = Enum.map(layers, fn layer -> Enum.map(layer, &specs[&1]) end)
    is_integer(guard_layer(spec_layers, i, gated))
  end

  # ---- drops (sunna/queue#30) ----

  @doc "The activities a task's standing drops name: what the shape rule excuses."
  @spec excused(map() | nil) :: [String.t()]
  def excused(drops) do
    for {_id, d} <- drops || %{}, is_nil(get(d, :ended)), g <- List.wrap(get(d, :gated)), do: g
  end

  @doc "The standing drop naming an activity, or nil."
  @spec standing(map() | nil, String.t()) :: map() | nil
  def standing(drops, act_id) do
    Enum.find_value(drops || %{}, fn {_id, d} ->
      if is_nil(get(d, :ended)) and act_id in List.wrap(get(d, :gated)), do: d
    end)
  end

  @doc """
  What names a gated activity on a template, where positions move: its
  type, its artifact slot and its destination. A task opened from it
  finds its own activities by the same.
  """
  @spec signature(map()) :: map()
  def signature(spec),
    do: %{
      "type" => get(spec, :type),
      "slot" => get(spec, :slot) || get(spec, :artifact),
      "destination" => get(spec, :destination)
    }

  @doc """
  A template's drops carried onto a task's numbered layers (sunna/queue#30):
  each names the task's activities its signature matches.
  """
  @spec carried([map()] | nil, [[map()]]) :: [map()]
  def carried(drops, layers) do
    flat = List.flatten(layers)

    for d <- List.wrap(drops), is_nil(get(d, :ended)) do
      sig = get(d, :gated_signature)

      gated =
        for a <- flat, is_map(sig), Plugins.gated?(a), signature(a) == stringify(sig), do: a.id

      %{
        "from" => get(d, :id),
        "review" => get(d, :review),
        "gated" => gated,
        "actor" => get(d, :actor),
        "note" => get(d, :note),
        "at" => get(d, :at)
      }
    end
  end

  @doc "The task activities a carried set of drops excuses, for the opening's shape check."
  @spec carried_excused([map()]) :: [String.t()]
  def carried_excused(carried), do: Enum.flat_map(carried, &List.wrap(get(&1, :gated)))

  # ---- the set of reviews (sunna/queue#29, #31) ----

  @doc """
  The reviews of an arrangement as the gate act sees them: in order, each
  its artifact, destination and action. Two arrangements whose lists
  differ have a different set of reviews.
  """
  @spec reviews([[map()]]) :: [{term(), term(), term()}]
  def reviews(layers) do
    for a <- List.flatten(List.wrap(layers)),
        is_map(a),
        get(a, :type) == "review",
        do: {blank(get(a, :artifact)), blank(get(a, :destination)), blank(get(a, :action))}
  end

  defp blank(v) when is_binary(v), do: if(String.trim(v) == "", do: nil, else: String.trim(v))
  defp blank(v), do: v

  @doc """
  The reviews compared across a template and what it was made into
  (layers given whole, or a reset's result): by destination and action,
  since a template's artifacts are slots and a task's are citations.
  """
  @spec loose_reviews([[map()]]) :: [{term(), term()}]
  def loose_reviews(layers), do: Enum.map(reviews(layers), fn {_a, d, x} -> {d, x} end)

  @doc """
  Whether layers given whole beside a template keep its reviews
  (sunna/queue#29, #31): the same reviews in order, each its artifact,
  destination and action. A template's artifact is a slot, so a given
  artifact matches it when it is the slot's name, `slot:<name>`, or the
  citation `slots` fills it with; a pin on either side is no difference.
  Nil when kept, else the first difference, named.
  """
  @spec given_review_change([[map()]], [[map()]], map()) :: String.t() | nil
  def given_review_change(template_layers, given_layers, slots) do
    slots = Map.new(slots || %{}, fn {k, v} -> {to_string(k), v} end)
    want = reviews(template_layers)
    got = reviews(given_layers)

    if length(want) != length(got),
      do: "the template has #{length(want)} reviews and the layers given #{length(got)}",
      else:
        want |> Enum.zip(got) |> Enum.with_index(1) |> Enum.find_value(&review_differs(&1, slots))
  end

  defp review_differs({{{wa, wd, wx}, {ga, gd, gx}}, k}, slots) do
    cond do
      not artifact_matches?(wa, ga, slots) -> "review #{k}'s artifact differs"
      {wd, wx} != {gd, gx} -> "review #{k}'s destination or action differs"
      true -> nil
    end
  end

  defp artifact_matches?(slot, given, slots) do
    forms =
      if is_binary(slot),
        do: [slot, "slot:" <> slot, slots[slot]] |> Enum.reject(&is_nil/1) |> Enum.map(&bare/1),
        else: [slot]

    (is_nil(slot) and is_nil(given)) or bare(given) in forms
  end

  defp bare(v) when is_binary(v), do: v |> String.split("@", parts: 2) |> hd() |> String.trim()
  defp bare(v), do: v

  @doc """
  The first change a task's new arrangement makes to its set of reviews
  (sunna/queue#31), named, or nil: a review taken out, one added, one
  whose artifact, destination or action changed, or a step made a review
  or made something else. `old` the task's activities by id.
  """
  @spec review_change(map(), [String.t()], [[map()]]) :: String.t() | nil
  def review_change(old, before_ids, layers) do
    new = for a <- List.flatten(layers), into: %{}, do: {get(a, :id), a}

    removed =
      Enum.find(before_ids, fn id ->
        old[id] && get(old[id], :type) == "review" && not Map.has_key?(new, id)
      end)

    changed = Enum.find_value(new, fn {id, a} -> changed_review(id, old[id], a) end)

    cond do
      removed -> "it takes out the review #{removed}"
      changed -> changed
      true -> nil
    end
  end

  defp changed_review(id, nil, a),
    do: if(get(a, :type) == "review", do: "it adds a review (#{id})")

  defp changed_review(id, o, a) do
    case {get(o, :type) == "review", get(a, :type) == "review"} do
      {true, false} ->
        "#{id} stops being a review"

      {false, true} ->
        "#{id} becomes a review"

      {true, true} ->
        if guarded_by(o) != guarded_by(a), do: "#{id}'s artifact, destination or action changes"

      {false, false} ->
        nil
    end
  end

  defp guarded_by(a), do: {get(a, :artifact), get(a, :destination), get(a, :action)}

  @doc "The words every path but the gate act is refused with (sunna/queue#29)."
  @spec gate_act_words(String.t()) :: String.t()
  def gate_act_words(what),
    do:
      "#{what}: a gate is added or dropped only by the gate act (Change gates… on the task or template, or queue (action: \"gate\")), never by an edit"

  @doc """
  The one line a gate act shows in the task's history, its thread and
  the bell (sunna/queue#29): `<actor> dropped gate <id>: <note>`, or added.
  """
  @spec act_words(map(), String.t(), String.t(), String.t() | nil) :: String.t()
  def act_words(actor, change, id, note) do
    who =
      case actor do
        %{kind: :witness} -> "the witness"
        %{kind: kind, id: id} -> "#{kind}:#{id}"
        _ -> "someone"
      end

    verb = if change == "drop", do: "dropped", else: "added"
    "#{who} #{verb} gate #{id}: #{note}"
  end

  # ---- the gate act on a template (sunna/queue#29, #30) ----

  @doc """
  A template's layers and drops after one gate act (sunna/queue#29): `attrs`
  its `change` ("add" or "drop"), `note`, and for a drop `review`, the
  review's position (`"2.1"`, layer 2's first); for an add `guards`, the
  position of the activity it goes in front of, or `position` (1-based,
  the layer it makes) with `spec`. `actor` and `at` are the act's.
  `{:ok, layers, drops, gate}`, or `{:refused, words}`.
  """
  @spec template_change([[map()]], [map()], map(), String.t(), term()) ::
          {:ok, [[map()]], [map()], map()} | {:refused, String.t()}
  def template_change(layers, drops, attrs, actor, at) do
    note = get(attrs, :note)

    if is_binary(note) and String.trim(note) != "",
      do:
        change_template(get(attrs, :change), layers, List.wrap(drops), attrs, {actor, at, note}),
      else: {:refused, "a gate change carries a note saying why"}
  end

  defp change_template("drop", layers, drops, attrs, {actor, at, note}) do
    with {:ok, i, j, review} <- at_position(layers, get(attrs, :review)),
         true <-
           get(review, :type) == "review" ||
             {:refused, "#{get(attrs, :review)} is not a review: only a review is a gate"} do
      gated =
        case gated_after(layers, i, review) do
          [{a, _k, _j} | _] -> a
          [] -> nil
        end

      layers =
        layers
        |> List.update_at(i, &List.delete_at(&1, j))
        |> Enum.reject(&(&1 == []))

      drop = %{
        "id" => "drop#{length(drops) + 1}",
        "review" => stringify(review),
        "gated_signature" => gated && signature(gated),
        "actor" => actor,
        "note" => String.trim(note),
        "at" => at,
        "ended" => nil
      }

      {:ok, layers, drops ++ [drop],
       %{
         "change" => "drop",
         "review" => get(attrs, :review),
         "drop" => drop["id"],
         "note" => drop["note"]
       }}
    end
  end

  defp change_template("add", layers, drops, attrs, {actor, at, note}) do
    with {:ok, position, review} <- template_add(layers, attrs) do
      gated =
        for {a, _k, _j} <-
              gated_after(List.insert_at(layers, position, [review]), position, review),
            do: a

      sigs = Enum.map(gated, &signature/1)

      ending = %{"actor" => actor, "note" => String.trim(note), "at" => at}
      {drops, ended} = Enum.map_reduce(drops, nil, &end_drop(&1, &2, sigs, ending))

      {:ok, List.insert_at(layers, position, [review]), drops,
       %{
         "change" => "add",
         "position" => position + 1,
         "ends" => ended,
         "note" => String.trim(note)
       }}
    end
  end

  defp change_template(_other, _layers, _drops, _attrs, _act),
    do: {:refused, "a gate change is add or drop"}

  defp end_drop(d, nil, sigs, ending) do
    if is_nil(get(d, :ended)) and stringify(get(d, :gated_signature) || %{}) in sigs,
      do: {Map.put(stringify(d), "ended", ending), get(d, :id)},
      else: {d, nil}
  end

  defp end_drop(d, ended, _sigs, _ending), do: {d, ended}

  defp guarding(layers, i, pos, act, spec) do
    if Plugins.guarded?(act),
      do:
        {:ok, i,
         %{
           "name" => "Review before #{get(act, :name) || pos}",
           "role" => "witness",
           "optional" => false,
           "throwback" => nil
         }
         |> Map.merge(Map.take(spec, ~w(name role assignee throwback)))
         |> Map.merge(%{
           "type" => "review",
           "artifact" => get(act, :artifact),
           "destination" => destination(act),
           "action" => action(act)
         })
         |> Map.merge(restored(layers, i, act))},
      else:
        {:refused,
         "#{pos} declares no external action, so a gate has nothing to guard in front of it; name a position instead"}
  end

  @doc "`guarded_after/3`'s gated activities alone (sunna/queue#28)."
  @spec gated_after([[map()]], non_neg_integer(), map()) :: [
          {map(), non_neg_integer(), non_neg_integer()}
        ]
  def gated_after(layers, i, review),
    do: Enum.filter(guarded_after(layers, i, review), fn {a, _k, _j} -> Plugins.gated?(a) end)

  @doc """
  What a review added in front of `act` (at layer `i` of `layers`,
  specs) carries besides its fields (xenia#29): where the activity's
  plugin names the review plugin that alone guards it and none guards
  it there now, that plugin (`%{"plugin" => ref}`), so the add restores
  its guard; else nothing, the add a plain review that guards nothing
  there when its plugin names another.
  """
  @spec restored([[map()]], non_neg_integer(), map()) :: map()
  def restored(layers, i, act) do
    with key when is_binary(key) <- Plugins.guarded_by(act),
         nil <- guard_layer(layers, i, act),
         %{} = m <- Plugins.latest(key) do
      %{"plugin" => Plugins.ref(m)}
    else
      _ -> %{}
    end
  end

  defp template_add(layers, attrs) do
    spec = stringify(get(attrs, :spec) || %{})

    case {get(attrs, :guards), get(attrs, :position)} do
      {pos, _} when is_binary(pos) ->
        with {:ok, i, _j, act} <- at_position(layers, pos),
             do: guarding(layers, i, pos, act, spec)

      {_, p} when is_integer(p) and p >= 1 and p <= length(layers) + 1 ->
        {:ok, p - 1, Map.put(spec, "type", "review")}

      _ ->
        {:refused,
         "an added gate names where it goes: guards, the step it goes in front of, or position, the layer it makes"}
    end
  end

  defp at_position(layers, pos) when is_binary(pos) do
    with [li, si] <- String.split(pos, "."),
         {i, ""} <- Integer.parse(li),
         {j, ""} <- Integer.parse(si),
         %{} = spec <- Enum.at(Enum.at(layers, i - 1) || [], j - 1) do
      {:ok, i - 1, j - 1, spec}
    else
      _ -> {:refused, "the template has no step at #{pos}"}
    end
  end

  defp at_position(_layers, _pos), do: {:refused, "name the step by its position, as 2.1"}

  @doc """
  A template's gate sheet (sunna/queue#29), as `viewer` may act on it:
  each review by position, its name, holder and layer, the gated steps it
  guards, and the action valid now, each decided by `template_change/5`,
  the check the template's gate act refuses by, with a drop the witness's
  alone; and the Dropped list, each offering the add that ends it. A
  template has no history, so every review reads pending and a drop's
  actor and note are its record's.
  """
  @spec template_sheet([[map()]], [map()], atom()) :: map()
  def template_sheet(layers, drops, viewer_kind) do
    layers = List.wrap(layers)
    drops = List.wrap(drops)
    try = fn attrs -> template_offer(layers, drops, Map.put(attrs, :note, "sheet")) end

    reviews =
      for {layer, i} <- Enum.with_index(layers),
          {a, j} <- Enum.with_index(layer),
          get(a, :type) == "review" do
        pos = "#{i + 1}.#{j + 1}"

        %{
          id: pos,
          name: get(a, :name),
          holder: get(a, :assignee) || get(a, :role),
          layer: i + 1,
          state: "pending",
          guards: guarded_positions(layers, i, a),
          # As on a task's sheet: the review's own plugin's words, else
          # those of a gated step it guards (xenia#29).
          drop_words: template_drop_words(layers, i, a),
          drop:
            if(viewer_kind == :witness,
              do: try.(%{change: "drop", review: pos}),
              else:
                {:refused,
                 "dropping a gate is the witness's alone; ask him with a queue question"}
            ),
          add: try.(%{change: "add", position: i + 1, spec: %{}})
        }
      end

    dropped =
      for d <- drops do
        gated = signed_position(layers, get(d, :gated_signature))

        add =
          cond do
            is_map(get(d, :ended)) ->
              {:refused, "ended by #{get(get(d, :ended), :actor)}"}

            gated ->
              try.(%{change: "add", guards: gated, spec: %{}})

            true ->
              {:refused, "what it named is gone"}
          end

        %{
          id: get(d, :id),
          review: get(d, :review),
          # The gated step it named, by its position now (as a task's sheet
          # names its gated steps by id).
          gated: List.wrap(gated),
          actor: get(d, :actor),
          note: get(d, :note),
          at: get(d, :at),
          ended: get(d, :ended),
          add: add
        }
      end

    %{reviews: reviews, dropped: dropped}
  end

  defp template_offer(layers, drops, attrs) do
    case template_change(layers, drops, attrs, nil, nil) do
      {:ok, _layers, _drops, _gate} -> :offered
      {:refused, words} -> {:refused, words}
    end
  end

  defp guarded_positions(layers, i, review),
    do: for({_a, k, j} <- gated_after(layers, i, review), do: "#{k + 1}.#{j + 1}")

  defp template_drop_words(layers, i, review) do
    guarded = for {a, _k, _j} <- gated_after(layers, i, review), do: a

    review_drop_words(review, guarded)
  end

  # The position of the template step a drop's signature names, or nil.
  defp signed_position(_layers, sig) when not is_map(sig), do: nil

  defp signed_position(layers, sig) do
    sig = stringify(sig)

    Enum.find_value(
      for({layer, i} <- Enum.with_index(layers), {a, j} <- Enum.with_index(layer), do: {a, i, j}),
      fn {a, i, j} ->
        if Plugins.gated?(a) and signature(a) == sig, do: "#{i + 1}.#{j + 1}"
      end
    )
  end

  # ---- plugin return rules (sunna/queue#32, #33) ----

  @doc """
  Why a done activity may not be put back to waiting (sunna/queue#32,
  #33): its plugin's return rule refuses a reopen, or it was skipped
  because it had nothing to do (sunna/queue#35). Nil when it may.
  """
  @spec reopen_refused(map()) :: String.t() | nil
  def reopen_refused(act) do
    status = get(act, :status)

    cond do
      status == "skipped" and is_binary(get(act, :nothing_to_do)) ->
        "it was skipped because it had nothing to do (#{get(act, :nothing_to_do)})"

      status in ~w(done skipped) ->
        plugin_refuses(Plugins.resolve(act), status)

      true ->
        nil
    end
  end

  # A plugin's return rule refuses a done step's reopen, and a skipped
  # one's where it names skipped too (`reopen_refused_from`): a check-in
  # reply, done or skipped, is never run again (sunna/checkins#7).
  defp plugin_refuses(%{returns: %{reopen: {:refused, words}} = returns}, status) do
    if status in Map.get(returns, :reopen_refused_from, ["done"]), do: words
  end

  defp plugin_refuses(_allowed, _status), do: nil

  @doc """
  The one check of whether a finished step may be put back to waiting
  (sunna/queue#47): nil when its plugin's return rule allows it, else the
  refusal that every path putting it back gives, in the same words — the
  task's Reopen, a scheduled step's retry and a review's return to it
  (sunna/queue#32, #33, sunna/checkins#5).
  """
  @spec reopen_refusal(map()) :: Error.t() | nil
  def reopen_refusal(act) do
    case reopen_refused(act) do
      nil ->
        nil

      why ->
        Error.new(:sunna_queue_reopen_refused, :sunna_queue_reopen_plugin_refused,
          named: "#{get(act, :id) || get(act, :act_id)} cannot be reopened: #{why}"
        )
    end
  end

  @doc "The words a plugin asks the drop sheet to show before Save (xenia#29), or nil."
  @spec drop_words(map() | nil) :: String.t() | nil
  def drop_words(nil), do: nil

  def drop_words(act) do
    case Plugins.resolve(act) do
      %{drop_words: words} when is_binary(words) -> words
      _none -> nil
    end
  end

  @doc """
  The words a review's drop sheet shows before Save, given the gated
  activities it guards: its own plugin's (xenia#29), else those of an
  activity it guards; else, for a review that is the merge (its action
  merge and nothing gated after it, sunna#118), its plugin's words for
  dropping the merge (sunna/queue#30). Nil when none has any.
  """
  @spec review_drop_words(map(), [map()]) :: String.t() | nil
  def review_drop_words(review, guarded) do
    drop_words(review) || Enum.find_value(guarded, &drop_words/1) ||
      if(guarded == [], do: merge_drop_words(review))
  end

  defp merge_drop_words(review) do
    with "merge" <- get(review, :action),
         %{merge_drop_words: words} when is_binary(words) <- Plugins.resolve(review) do
      words
    else
      _none -> nil
    end
  end

  @doc "The reviews an activity's plugin suggests after it, advice only (sunna/queue#29)."
  @spec suggested(map()) :: list()
  def suggested(act) do
    case Plugins.resolve(act) do
      %{suggested_reviews: s} -> List.wrap(s)
      _none -> []
    end
  end

  defp stringify(map), do: Map.new(map, fn {k, v} -> {to_string(k), v} end)

  # A field read with an atom or a string key, as a fresh event and a decoded one differ.
  defp get(map, key) when is_map(map), do: Map.get(map, key, Map.get(map, Atom.to_string(key)))
  defp get(_other, _key), do: nil
end
