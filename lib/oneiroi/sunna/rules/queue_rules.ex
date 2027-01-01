defmodule Oneiroi.Sunna.Rules.QueueRules do
  @moduledoc """
  The house queue's checks that both of its aggregates make (sunna#124):
  the household (`Oneiroi.Sunna.Queue.Household`) checks a task's layers before it
  gives the task a number, so a task it numbers always opens, and the
  task (`Oneiroi.Sunna.Queue.Task`) checks them again as it opens; a
  template's layers; who builds (sunna#117, #121). Pure, and each
  refusal is built here once, so its site is one line wherever it is
  asked.
  """

  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Rules.Assignee
  alias Oneiroi.Sunna.Rules.Gates
  alias Oneiroi.Sunna.Rules.Graph, as: G
  alias Oneiroi.Sunna.Rules.Plugins

  @name 80
  @words 4_000
  @verb 40
  # `resident` is an open role the opener or the schedule fills;
  # `each-resident` opens one step for every resident as the task opens
  # (sunna/queue#36).
  @roles ~w(author witness peer builder unknown resident each-resident)

  # A step's faults, in words (sunna#130).
  @no_layers "layers is a list of layers, each a non-empty list of steps"
  @step_object "a step is an object: its name, type and holder"
  @holder_words "assignee is a member (resident:<id>, witness:<id>), a resident's Claude Code (claude-code:<id>) or unknown"

  @doc "The longest note or outcome, in characters."
  def words, do: @words

  @doc "A nested field read with an atom or a string key, as a fresh event and a decoded one differ."
  def get(map, key) when is_map(map), do: Map.get(map, key, Map.get(map, Atom.to_string(key)))
  def get(_other, _key), do: nil

  @doc "Whether a slug is one: lower-case letters, digits and dashes, at most 64."
  def slug?(s), do: is_binary(s) and Regex.match?(~r/\A[a-z0-9][a-z0-9-]{0,63}\z/, s)

  @doc "Whether text is present and at most `max` characters."
  def words?(text, max),
    do: is_binary(text) and String.trim(text) != "" and String.length(text) <= max

  @doc """
  How text fails `words?/2`, so a refusal can say which (sunna#130): nil
  when it passes, `:blank` when it is absent, not text or blank, and
  `{:long, n}` when it is longer than `max`, `n` its length counted as
  `words?/2` counts it.
  """
  def words_fault(text, max) do
    cond do
      not is_binary(text) or String.trim(text) == "" -> :blank
      String.length(text) > max -> {:long, String.length(text)}
      true -> nil
    end
  end

  @doc """
  A text past its bound, in words: `<what> is <n> characters; at most
  <max>: <remedy>`, the numbers written with thousands separated.
  """
  def too_long_words(
        what,
        n,
        max,
        remedy \\ "shorten it, or put the detail in a document and cite it"
      ),
      do: "#{what} is #{thousands(n)} characters; at most #{thousands(max)}: #{remedy}"

  defp thousands(n) when is_integer(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.graphemes()
    |> Enum.chunk_every(3)
    |> Enum.map_join(",", &Enum.join/1)
    |> String.reverse()
  end

  @doc "Whether text is absent or at most `max` characters."
  def short?(nil, _max), do: true
  def short?(text, max), do: is_binary(text) and String.length(text) <= max

  @doc "Text trimmed, or nil when blank."
  def blank_nil(v) when is_binary(v), do: if(String.trim(v) == "", do: nil, else: String.trim(v))
  def blank_nil(v), do: v

  @doc """
  Whether a citation names a pull request, in a form the merge watch reads
  (sunna#139, #212): `github/<owner>/<repo>:pr/<n>`, the pull request's
  address, or the legacy `github:pr/<n>`, read through the grammar
  (apsu#63).
  """
  def pr_citation?(citation), do: Oneiroi.Ref.pull_request?(citation)

  @out_of_runs "out of runs"

  @doc """
  The words the work line opens an out-of-runs block's reason with
  (sunna/work#7): `out_of_runs?/1` reads them back.
  """
  def out_of_runs, do: @out_of_runs

  @doc """
  Whether a block's reason is the work line's for an activity out of runs
  (sunna/work#7): the one reading the give-back, its reopen's refusal and
  the run count's renewal share.
  """
  def out_of_runs?(reason) when is_binary(reason), do: String.starts_with?(reason, @out_of_runs)
  def out_of_runs?(_reason), do: false

  @listen_kinds %{
    "research" => "research",
    "oracle" => "oracle question",
    "external" => "external source",
    "reply" => "a reply to letter"
  }

  @doc """
  What a listen waits for, in words (sunna#216): `research #12 or a
  reply to letter #40`. Read off its events as recorded.
  """
  def listen_words(events) do
    events
    |> List.wrap()
    |> Enum.map_join(" or ", fn e ->
      kind = get(e, :kind)
      "#{Map.get(@listen_kinds, kind, kind)} ##{get(e, :number)}"
    end)
  end

  # ---- a task's head and layers ----

  @doc "Whether a task's slug, title, outcome and owner are well formed."
  def task_head_valid?(c) do
    slug?(c.slug) and words?(c.title, 200) and words?(c.outcome, @words) and
      Assignee.member?(c.owner)
  end

  @doc """
  A task's head refused as malformed, naming the part that is (sunna#130):
  a blank title or outcome and one too long are told apart.
  """
  def task_head_invalid(c) do
    details = if named = task_head_fault(c), do: [named: named], else: []
    {:error, Error.new(:sunna_queue_invalid, :sunna_queue_task_invalid, details)}
  end

  defp task_head_fault(c) do
    cond do
      not slug?(c.slug) ->
        "the slug is lower-case letters, digits and dashes, at most 64"

      fault = head_words_fault(c.title, 200, "title", "the task's name") ->
        fault

      fault = head_words_fault(c.outcome, @words, "outcome", "what done looks like") ->
        fault

      not Assignee.member?(c.owner) ->
        "the owner is a member of the house, as its members list gives them"

      true ->
        nil
    end
  end

  defp head_words_fault(text, max, part, what) do
    case words_fault(text, max) do
      nil -> nil
      :blank -> "the #{part} is required: #{what}"
      {:long, n} -> too_long_words("the #{part}", n, max)
    end
  end

  @doc """
  A task's layers as given, each activity numbered `<task>.<k>`, a
  throwback named by position ("2.1": layer 2's first) made an id.
  """
  def task_layers(n, layers) when is_list(layers) and layers != [] do
    numbered =
      layers
      |> Enum.with_index()
      |> Enum.map_reduce(1, fn {layer, _i}, k -> number_layer(n, layer, k) end)
      |> elem(0)

    positions =
      for {layer, i} <- Enum.with_index(numbered),
          is_list(layer),
          {a, j} <- Enum.with_index(layer, 1),
          into: %{},
          do: {"#{i + 1}.#{j}", a && a.id}

    cond do
      Enum.any?(numbered, &(not is_list(&1))) ->
        invalid_layers(layers_fault(layers, &step_fault/1))

      Enum.any?(List.flatten(numbered), &is_nil/1) ->
        invalid_layers(layers_fault(layers, &step_fault/1))

      true ->
        resolve_throwbacks(numbered, positions)
    end
  end

  def task_layers(_n, _layers), do: invalid_layers(@no_layers)

  defp number_layer(n, layer, k) when is_list(layer) and layer != [],
    do: Enum.map_reduce(layer, k, fn spec, k -> {spec_of(spec, "#{n}.#{k}"), k + 1} end)

  defp number_layer(_n, _layer, k), do: {:error, k}

  defp resolve_throwbacks(layers, positions) do
    resolved =
      Enum.map(layers, fn layer -> Enum.map(layer, &resolve_throwback(&1, positions)) end)

    case throwback_fault(layers, resolved) do
      nil -> {:ok, resolved}
      named -> invalid_layers(named)
    end
  end

  defp throwback_fault(layers, resolved) do
    for {layer, i} <- Enum.with_index(resolved, 1),
        {%{throwback: :bad}, j} <- Enum.with_index(layer, 1) do
      given = layers |> Enum.at(i - 1) |> Enum.at(j - 1) |> get(:throwback)

      "step #{i}.#{j}: throwback #{inspect(given)} names no step; it is a step's position, layer.index (\"1.2\": layer 1's second)"
    end
    |> List.first()
  end

  defp resolve_throwback(%{throwback: nil} = a, _positions), do: a

  defp resolve_throwback(%{throwback: pos} = a, positions),
    do: %{a | throwback: Map.get(positions, pos, :bad)}

  defp invalid_layers(named),
    do: {:error, Error.new(:sunna_queue_invalid, :sunna_queue_task_layers, named: named)}

  # The first step at fault in layers as given, by its position
  # (layer.index, both from 1), the field at fault and what it takes
  # (sunna#130): `fault` names a step's own fault, nil when it is fine.
  defp layers_fault(layers, fault) do
    layers
    |> Enum.with_index(1)
    |> Enum.find_value(@no_layers, fn {layer, i} -> layer_fault(layer, i, fault) end)
  end

  defp layer_fault(layer, i, fault) when is_list(layer) and layer != [] do
    for {spec, j} <- Enum.with_index(layer, 1), why <- [fault.(spec)], why != nil do
      "step #{i}.#{j}: #{why}"
    end
    |> List.first()
  end

  defp layer_fault(_layer, i, _fault), do: "layer #{i} is a non-empty list of steps"

  # Why a task's step fails `spec_of/2`, naming the field; nil when it passes.
  defp step_fault(spec) when is_map(spec) do
    type = get(spec, :type)
    assignee = get(spec, :assignee) || Assignee.print(Assignee.unknown())

    first_fault([
      fn -> text_fault(type, @verb, "type", "the step's verb, as draft or review") end,
      fn -> unless Assignee.valid?(assignee), do: @holder_words end,
      fn -> short_fault(blank_nil(get(spec, :name)), @name, "name") end,
      fn -> short_fault(blank_nil(get(spec, :artifact)), 300, "artifact") end,
      fn -> short_fault(blank_nil(get(spec, :destination)), 120, "destination") end,
      fn -> short_fault(blank_nil(get(spec, :action)), @verb, "action") end,
      fn -> short_fault(blank_nil(get(spec, :slot)), 64, "slot") end,
      fn -> labels_fault(surface_additions(spec)) end
    ])
  end

  defp step_fault(_spec), do: @step_object

  defp first_fault(checks), do: Enum.find_value(checks, & &1.())

  defp text_fault(text, max, field, what) do
    case words_fault(text, max) do
      nil -> nil
      :blank -> "#{field} is required: #{what}"
      {:long, n} -> too_long_words(field, n, max, "shorten it")
    end
  end

  defp short_fault(nil, _max, _field), do: nil

  defp short_fault(text, max, field) when is_binary(text) do
    if String.length(text) <= max,
      do: nil,
      else: too_long_words(field, String.length(text), max, "shorten it")
  end

  defp short_fault(_text, max, field), do: "#{field} is text, at most #{max} characters"

  defp labels_fault(names) do
    unless surface_labels?(names), do: "surface_additions is a list of labels, none blank"
  end

  @doc "An activity's spec, whole and checked, under `id`; nil when malformed."
  def spec_of(spec, id) when is_map(spec) do
    type = get(spec, :type)

    a = %{
      id: id,
      name: blank_nil(get(spec, :name)),
      slot: blank_nil(get(spec, :slot)),
      type: type,
      # The plugin it is dispatched by (sunna/queue#27): the one named, at
      # its current version, else the one its type opens with.
      plugin: Plugins.current_ref(blank_nil(get(spec, :plugin)), type),
      assignee: get(spec, :assignee) || Assignee.print(Assignee.unknown()),
      artifact: blank_nil(get(spec, :artifact)),
      destination: blank_nil(get(spec, :destination)),
      action: blank_nil(get(spec, :action)),
      optional: get(spec, :optional) == true,
      throwback: blank_nil(get(spec, :throwback)),
      surface_additions: surface_additions(spec),
      surface_additions_by: blank_nil(get(spec, :surface_additions_by))
    }

    if words?(a.type, @verb) and Assignee.valid?(a.assignee) and short?(a.artifact, 300) and
         short?(a.destination, 120) and short?(a.action, @verb) and short?(a.name, @name) and
         valid_surface_spec?(a),
       do: a,
       else: nil
  end

  def spec_of(_spec, _id), do: nil

  defp surface_additions(spec), do: get(spec, :surface_additions) || []

  defp valid_surface_spec?(a), do: short?(a.slot, 64) and surface_labels?(a.surface_additions)

  defp surface_labels?(names) when is_list(names),
    do: Enum.all?(names, &(is_binary(&1) and String.trim(&1) != ""))

  defp surface_labels?(_names), do: false

  @doc "Whether a task's numbered layers and start hold the shape rule (§6.1) and Scarlett's third guard."
  def task_shape_ok(layers, start, excused \\ []) do
    start = start || 0

    cond do
      not start_ok?(start, layers) ->
        {:error, Error.new(:sunna_queue_invalid, :sunna_queue_task_start)}

      fault = shape_fault(layers, excused) ->
        task_shape_refusal(fault)

      import_gated?(layers, start) ->
        {:error, Error.new(:sunna_queue_import_gated, :sunna_queue_task_import_gated)}

      true ->
        :ok
    end
  end

  defp start_ok?(start, layers),
    do: is_integer(start) and start >= 0 and start < length(layers)

  @doc """
  The first activity that breaks the shape, named (sunna#121; the
  witness, 2026-11-29: a refusal that led with the review rule sent
  Lily reordering layers when her promote only lacked its artifact):
  nil when the shape holds. `excused`, the gated activities a recorded
  drop names (sunna/queue#30).
  """
  def shape_fault(layers, excused \\ []) do
    specs = for layer <- layers, a <- layer, into: %{}, do: {a.id, a}
    ids = Enum.map(layers, fn layer -> Enum.map(layer, & &1.id) end)
    flat = List.flatten(layers)

    case Enum.find(flat, &(Plugins.guarded?(&1) and is_nil(&1.artifact))) do
      %{} = a ->
        {:artifact, "#{step(a)} names no artifact"}

      nil ->
        case G.shape_errors(ids, specs, excused) do
          [id | _] ->
            {:review,
             "#{step(specs[id])} has no review of the same artifact, destination and action in the layer directly before it, and no recorded drop names it"}

          [] ->
            nil
        end
    end
  end

  defp task_shape_refusal({:artifact, named}),
    do:
      {:error,
       Error.new(:sunna_queue_artifact_required, :sunna_queue_task_artifact, named: named)}

  defp task_shape_refusal({:review, named}),
    do: {:error, Error.new(:sunna_queue_shape, :sunna_queue_task_shape, named: named)}

  @doc "A step named as a refusal names it: its id, its name, its type."
  def step(a) do
    name = get(a, :name)
    "#{get(a, :id) || "a step"}#{if name, do: " \"#{name}\"", else: ""} (#{get(a, :type)})"
  end

  # Scarlett's third guard: an import carries no approvals, so a task
  # cannot start where a gated activity's review would be imported.
  defp import_gated?(layers, start),
    do: start > 0 and Enum.any?(Enum.at(layers, start), &Plugins.gated?/1)

  # ---- who builds (sunna#117, #121) ----

  @doc """
  The first step held against #117, named (sunna#121): which step, who
  holds it, and, for a task opened from a template, that the template is
  where it is changed. Nil when every step is fine.
  """
  def builder_fault(specs, builders, template) do
    case Enum.find(specs, &(not builder_ok?(&1, get(&1, :assignee), builders))) do
      nil ->
        nil

      bad ->
        from =
          if template,
            do:
              "; it comes from the template #{template}, so change that step's holder in the template (to a resident's Claude Code, claude-code:<her id>, or unknown) and open again",
            else: ""

        "#{step(bad)} is held by #{get(bad, :assignee)}#{from}"
    end
  end

  @doc "A task's steps held to who builds, refused by the first that is not."
  def task_builders(specs, builders, template) do
    case builder_fault(specs, builders, template) do
      nil ->
        :ok

      named ->
        {:error,
         Error.new(:sunna_queue_builder_required, :sunna_queue_task_builder, named: named)}
    end
  end

  @doc """
  Who builds (sunna#117; the witness, 2026-11-27: "implementation
  tickets should only be assignable to residents with a coding agent
  attached"): an implement is held by a resident's Claude Code, or by
  nobody yet; and a Claude Code is one its resident has attached
  (`builders`, the residents with a Claude Code conversation, read by
  the caller). Resolve-conflicts is held as the implement is (sunna#198).
  """
  def builder_ok?(type, assignee, builders) when is_binary(type) or is_nil(type),
    do: builder_ok?(%{type: type}, assignee, builders)

  def builder_ok?(act, assignee, builders) do
    case Assignee.parse(assignee) do
      {:ok, %Assignee{kind: :coder, id: id}} -> id in List.wrap(builders)
      _other -> not Plugins.coder_only?(act) or is_nil(assignee) or Assignee.unknown?(assignee)
    end
  end

  @doc """
  The first step held by someone its plugin's manifest does not name
  among its eligible holders, named with who may hold it
  (sunna/queue#43, #27); nil when every step is fine. A coder-only step
  is who-builds' (`builder_fault/3`), and a holder no kind names is the
  assignee check's.
  """
  def holder_fault(specs) do
    Enum.find_value(specs, fn spec ->
      with {:ok, %Assignee{kind: kind}} <- Assignee.parse(get(spec, :assignee)),
           false <- Plugins.coder_only?(spec),
           false <- Plugins.holder_kind_ok?(spec, kind) do
        "#{step(spec)} is held by #{get(spec, :assignee)}, and #{Plugins.holder_words(spec)}"
      else
        _fine -> nil
      end
    end)
  end

  @doc """
  The first step a resident holds whose plugin's unit binds its tasks to
  another resident (xenia#26): `bound`, unit → the resident its enable
  names. Named with who is bound; nil when every step is fine. Nobody
  yet is fine: the holder it is given later is checked then.
  """
  def bound_fault(_specs, bound) when bound in [nil, %{}], do: nil

  def bound_fault(specs, bound) do
    Enum.find_value(specs, fn spec ->
      with %{plugin: unit, holders: holders} <- Plugins.resolve(spec),
           who when is_binary(who) <- bound[unit],
           true <- :resident in holders,
           assignee = get(spec, :assignee),
           {:ok, %Assignee{kind: :resident}} <- Assignee.parse(assignee),
           false <- assignee == who do
        "#{step(spec)} is held by #{assignee}, and every #{unit} task is bound to #{who}, the resident its enable names (xenia#26)"
      else
        _fine -> nil
      end
    end)
  end

  @doc """
  The first step naming a plugin no manifest has, or one that does not
  serve its type (sunna/queue#27), named; nil when none does.
  """
  def plugin_fault(specs) do
    Enum.find_value(specs, fn spec ->
      case Plugins.ref_fault(get(spec, :plugin), get(spec, :type)) do
        nil -> nil
        why -> "#{step(spec)}: #{why}"
      end
    end)
  end

  @doc """
  The first step whose plugin is of an enable unit not among `units`,
  the ones enabled in the household (sunna/queue#34), named; nil when
  none is. A step with no plugin opens its verb's own, a built-in.
  """
  def enabled_fault(specs, units) do
    Enum.find_value(specs, fn spec ->
      with ref when is_binary(ref) <- get(spec, :plugin),
           unit when is_binary(unit) <- Plugins.unit(ref),
           false <- unit in List.wrap(units) do
        "#{step(spec)}: #{ref} is not enabled in this household; a witness enables #{unit} on the app first"
      else
        _fine -> nil
      end
    end)
  end

  # ---- templates (§7) ----

  @doc """
  A template's layers (§7): each spec a type, a role, an artifact slot,
  and its destination, action, optional and throwback; the shape rule
  checked with the slots standing in for artifacts. `{:ok, layers}`,
  `:shape`, or `{:malformed, named}`: the first step at fault by its
  position (layer.index), the field at fault and what it takes.
  """
  def template_layers(layers, drops \\ [])

  def template_layers(layers, drops) when is_list(layers) and layers != [] do
    specs = for {layer, i} <- Enum.with_index(layers), do: template_layer(layer, i)

    flat = List.flatten(specs)

    cond do
      Enum.any?(flat, &is_nil/1) ->
        {:malformed, layers_fault(layers, &template_step_fault/1)}

      template_shape?(specs, drops) ->
        {:ok, Enum.map(specs, fn layer -> Enum.map(layer, &Map.delete(&1, :pos)) end)}

      true ->
        :shape
    end
  end

  def template_layers(_layers, _drops), do: {:malformed, @no_layers}

  defp template_layer(layer, i) when is_list(layer) and layer != [],
    do: layer |> Enum.with_index(1) |> Enum.map(fn {s, j} -> template_spec(s, i, j) end)

  defp template_layer(_layer, _i), do: [nil]

  defp template_spec(spec, _i, j) when is_map(spec) do
    t = spec |> template_spec_fields() |> Map.put(:pos, j)

    # A template names every activity (sunna#90): the name every task
    # made from it shows.
    if template_spec_ok?(t), do: t, else: nil
  end

  defp template_spec(_spec, _i, _j), do: nil

  defp template_spec_fields(spec) do
    assignee = blank_nil(get(spec, :assignee))

    type = get(spec, :type)

    %{
      name: blank_nil(get(spec, :name)),
      type: type,
      # The plugin it opens as (sunna/queue#27), recorded on the template.
      plugin: Plugins.current_ref(blank_nil(get(spec, :plugin)), type),
      # Who holds it, set in the template (sunna#93): a member, a
      # resident's Claude Code, or unknown; never who opens the task. A
      # role (author, witness, peer, builder) stays readable on a template
      # written before, resolved as it was.
      assignee: assignee,
      role: if(assignee, do: nil, else: get(spec, :role) || "unknown"),
      # Its plugin's settings as the template gives them (sunna/queue#36).
      settings: get(spec, :settings),
      artifact: blank_nil(get(spec, :artifact)),
      destination: blank_nil(get(spec, :destination)),
      action: blank_nil(get(spec, :action)),
      optional: get(spec, :optional) == true,
      throwback: blank_nil(get(spec, :throwback)),
      surface_additions: surface_additions(spec),
      surface_additions_by: blank_nil(get(spec, :surface_additions_by))
    }
  end

  # Why a template's step fails `template_spec_ok?/1`, naming the field;
  # nil when it passes.
  defp template_step_fault(spec) when is_map(spec) do
    t = template_spec_fields(spec)

    first_fault([
      fn -> text_fault(t.name, @name, "name", "every template step names itself") end,
      fn -> text_fault(t.type, @verb, "type", "the step's verb, as draft or review") end,
      fn -> template_holder_fault(t) end,
      fn -> short_fault(t.artifact, 64, "artifact") end,
      fn -> short_fault(t.destination, 120, "destination") end,
      fn -> short_fault(t.action, @verb, "action") end,
      fn -> short_fault(t.throwback, 16, "throwback") end
    ])
  end

  defp template_step_fault(_spec), do: @step_object

  defp template_holder_fault(%{assignee: a}) when is_binary(a),
    do: unless(Assignee.valid?(a), do: @holder_words)

  defp template_holder_fault(%{role: role}) do
    unless role in @roles,
      do: "role is one of #{Enum.join(@roles, ", ")}, or give an assignee instead"
  end

  defp template_spec_ok?(t) do
    words?(t.name, @name) and words?(t.type, @verb) and holder_ok?(t) and
      short?(t.artifact, 64) and short?(t.destination, 120) and short?(t.action, @verb) and
      short?(t.throwback, 16)
  end

  defp holder_ok?(%{assignee: a}) when is_binary(a), do: Assignee.valid?(a)
  defp holder_ok?(%{role: role}), do: role in @roles

  defp template_shape?(specs, drops) do
    keyed =
      for {layer, i} <- Enum.with_index(specs), t <- layer, into: %{} do
        {"#{i + 1}.#{t.pos}", t}
      end

    ids = for {layer, i} <- Enum.with_index(specs), do: Enum.map(layer, &"#{i + 1}.#{&1.pos}")

    # A template's drops name its gated activities by what they are, so
    # its positions may move (sunna/queue#30).
    excused =
      Gates.carried_excused(
        Gates.carried(drops, [Enum.map(keyed, fn {k, t} -> Map.put(t, :id, k) end)])
      )

    G.shape_errors(ids, keyed, excused) == [] and
      Enum.all?(keyed, fn {_k, t} ->
        not Plugins.guarded?(t) or not is_nil(t.artifact)
      end) and
      Enum.all?(keyed, fn {k, t} -> throwback_earlier?(k, t.throwback, keyed) end)
  end

  # A template's throwback names an activity, by position, in an earlier layer.
  defp throwback_earlier?(_at, nil, _keyed), do: true

  defp throwback_earlier?(at, back, keyed) do
    layer = fn pos -> pos |> String.split(".") |> hd() |> Integer.parse() end
    Map.has_key?(keyed, back) and elem(layer.(back), 0) < elem(layer.(at), 0)
  end

  @doc """
  A template's steps as their holders stand: a role is no holder yet (it
  resolves when a task opens), so only a fixed assignee is checked.
  """
  def template_holders(layers) do
    for {layer, i} <- Enum.with_index(layers, 1), {t, j} <- Enum.with_index(layer, 1) do
      t |> Map.put(:id, "step #{i}.#{j}")
    end
  end

  @doc """
  The checks a task's layers pass before it opens, the same in the
  household that numbers it and in the task that opens: its numbered
  layers, their shape from its start, and who builds. `{:ok, layers}`
  numbered for task `n`.
  """
  def opening(c, n) do
    with {:ok, layers} <- task_layers(n, c.layers),
         :ok <- no_questions(layers),
         :ok <-
           fault_ok(
             plugin_fault(List.flatten(layers)),
             &Error.new(:sunna_queue_plugin_refused, :sunna_queue_task_plugin, named: &1)
           ),
         excused = Gates.carried_excused(Gates.carried(Map.get(c, :drops), layers)),
         :ok <- task_shape_ok(layers, c.start_layer, excused),
         :ok <- task_builders(List.flatten(layers), c.builders, c.template),
         :ok <-
           fault_ok(
             holder_fault(List.flatten(layers)),
             &Error.new(:sunna_queue_holder_refused, :sunna_queue_task_holder, named: &1)
           ),
         do: {:ok, opening_holders(c, layers)}
  end

  # A step whose plugin's run is the platform's (sunna/queue#43) is held
  # by the platform from TaskOpened, even before ActivityTaken. "platform"
  # stays outside the choices a member can assign.
  defp opening_holders(_c, layers), do: Enum.map(layers, &Enum.map(&1, fn act -> held(act) end))

  defp held(act), do: if(platform_run?(act), do: Map.put(act, :assignee, "platform"), else: act)

  @doc "Whether an activity's plugin runs it as the platform, with no turn (sunna/queue#43)."
  def platform_run?(act), do: match?(%{run: %{turns_to: :platform}}, Plugins.resolve(act))

  # ---- what a task hands its steps (sunna/queue#36) ----

  @doc """
  The first setting given that its step's plugin does not let `source`
  give it, named (sunna/queue#36): one its manifest does not declare, one
  out of its bound, or one it gives only to the witness from anyone else.
  `source` is `:template`, `:opener` or `:schedule`; `witness?` whether
  the one giving it is a witness, who may give any. Nil when every
  setting is fine. Each spec's `settings` is name → value, or, on a step
  held by each resident, may carry `each`: assignee → name → value.
  """
  def settings_fault(specs, source, witness?) do
    Enum.find_value(specs, fn spec ->
      given = get(spec, :settings) || %{}

      per =
        [Map.drop(given, [:each, "each"])] ++
          Map.values(get(given, :each) || %{})

      Enum.find_value(per, &setting_fault(spec, &1, source, witness?))
    end)
  end

  defp setting_fault(_spec, given, _source, _witness?) when given == %{}, do: nil

  defp setting_fault(spec, given, source, witness?) when is_map(given) do
    declared = Map.new(Plugins.settings(spec), &{to_string(&1.name), &1})

    Enum.find_value(given, fn {name, value} ->
      one_setting_fault(spec, declared, name, value, source, witness?)
    end)
  end

  defp setting_fault(spec, _given, _source, _witness?),
    do: "#{step(spec)}: its settings are a map of name to value"

  defp one_setting_fault(spec, declared, name, value, source, witness?) do
    d = declared[to_string(name)]

    cond do
      is_nil(d) ->
        "#{step(spec)} has no setting #{name}#{settings_words(declared)}"

      not (witness? or (source in d.set_by and d.set_by != [:witness])) ->
        "#{step(spec)}: #{name} is the witness's to set"

      not setting_value_ok?(d, value) ->
        "#{step(spec)}: #{name} is #{d.kind}#{bound_words(d)}"

      true ->
        nil
    end
  end

  defp bound_words(%{bound: b}) when not is_nil(b), do: ", at most #{b}"
  defp bound_words(_d), do: ""

  defp settings_words(declared) when declared == %{}, do: ": its plugin declares none"

  defp settings_words(declared),
    do: ": its plugin's are #{declared |> Map.keys() |> Enum.join(", ")}"

  defp setting_value_ok?(%{kind: kind} = d, v) when kind in [:text, :string],
    do: is_binary(v) and (is_nil(d[:bound]) or String.length(v) <= d.bound)

  defp setting_value_ok?(%{kind: :integer} = d, v),
    do: is_integer(v) and (is_nil(d[:bound]) or v <= d.bound)

  defp setting_value_ok?(%{kind: :boolean}, v), do: is_boolean(v)
  defp setting_value_ok?(_d, v), do: not is_nil(v)

  @doc """
  `:ok` when a check found no fault (`nil`), else the error `refuse`
  builds from the fault it named: each caller writes its own site.
  """
  def fault_ok(nil, _refuse), do: :ok
  def fault_ok(named, refuse), do: {:error, refuse.(named)}

  @doc """
  A step's settings as a viewer reads them (sunna/queue#36): the values
  for its holder (her coder's step hers too) and the witnesses; for any
  other member each name, `"set"`; nil when it has none.
  """
  def settings_seen(nil, _holder, _viewer), do: nil
  def settings_seen(settings, _holder, _viewer) when settings == %{}, do: nil

  def settings_seen(settings, holder, viewer) do
    who =
      case Assignee.parse(viewer) do
        {:ok, a} -> a
        :error -> nil
      end

    mine = Assignee.resident_id(holder)

    reads? =
      match?(%Assignee{kind: :witness}, who) or viewer == holder or
        (match?(%Assignee{kind: :resident}, who) and not is_nil(mine) and who.id == mine)

    if reads?, do: settings, else: Map.new(settings, fn {name, _v} -> {name, "set"} end)
  end

  @timing ~w(scheduled_for time_zone closes_at)
  @timing_keys [:scheduled_for, :time_zone, :closes_at]

  @doc """
  One step's settings out of a task's `settings` (activity id → its
  settings), string-keyed whichever way the log decoded them; nil when it
  has none.
  """
  def step_settings(settings, id) when is_map(settings) do
    case Enum.find(settings, fn {k, v} -> to_string(k) == to_string(id) and is_map(v) end) do
      {_k, v} -> Map.new(v, fn {name, value} -> {to_string(name), value} end)
      nil -> nil
    end
  end

  def step_settings(_none, _id), do: nil

  @doc """
  Whether a task has a backlog place (sunna/queue#36, sunna/work#9):
  every task does but one a schedule opened. The queue reads this alone,
  never what kind of thing opened it otherwise.
  """
  def backlog_place?(task) when is_map(task) do
    opener = get(task, :opened_from) || (Map.has_key?(task, :timing) && get(task, :opened_by))
    not (is_map(opener) and get(opener, :kind) == "schedule")
  end

  @doc """
  A task's timing (sunna/queue#36): `%{scheduled_for, time_zone,
  closes_at}`, each a plain string or nil; nil for a task with none.
  """
  def task_timing(task) when is_map(task) do
    case get(task, :timing) do
      %{} = t -> Map.new(@timing_keys, &{&1, get(t, &1)})
      _none -> nil
    end
  end

  @doc """
  A task's timing as given, checked, or the check that refuses it, named
  (sunna/queue#36): nil or a map of the three, `scheduled_for` and
  `closes_at` instants in ISO 8601, `time_zone` a zone's name. `{:ok,
  timing}` with blanks dropped (nil when none is left) or `{:error,
  words}`.
  """
  def timing(nil), do: {:ok, nil}

  def timing(given) do
    case timing_fault(given) do
      nil ->
        t = Map.new(@timing_keys, &{Atom.to_string(&1), blank_nil(get(given, &1))})
        t = Map.reject(t, fn {_k, v} -> is_nil(v) end)
        {:ok, if(t == %{}, do: nil, else: t)}

      why ->
        {:error, Error.new(:sunna_queue_invalid, :sunna_queue_task_timing, named: why)}
    end
  end

  defp timing_fault(given) when is_map(given) do
    unknown = Enum.map(Map.keys(given), &to_string/1) -- @timing

    if unknown != [] do
      "timing has no #{Enum.join(unknown, ", ")}: only #{Enum.join(@timing, ", ")}"
    else
      instant_fault(blank_nil(get(given, :scheduled_for)), "scheduled_for") ||
        instant_fault(blank_nil(get(given, :closes_at)), "closes_at") ||
        zone_fault(blank_nil(get(given, :time_zone)))
    end
  end

  defp timing_fault(_other), do: "timing is a map of #{Enum.join(@timing, ", ")}"

  defp instant_fault(nil, _name), do: nil

  defp instant_fault(v, name) do
    case is_binary(v) and DateTime.from_iso8601(v) do
      {:ok, _dt, _offset} -> nil
      _ -> "#{name} is an instant in ISO 8601, with its offset"
    end
  end

  defp zone_fault(nil), do: nil
  defp zone_fault(v) when is_binary(v) and byte_size(v) <= 64, do: nil
  defp zone_fault(_v), do: "time_zone is a zone's name, at most 64 characters"

  @doc """
  The first step that is a question, named; nil when none is. A question
  is added beside the step that asks it by its own move (sunna#157),
  never opened with a task or written into a template.
  """
  def question_fault(specs) do
    case Enum.find(List.flatten(specs), &(get(&1, :type) == "question")) do
      nil ->
        nil

      q ->
        "#{step(q)} is a question: a question is added beside the step that asks it, once the task is open"
    end
  end

  defp no_questions(layers) do
    case question_fault(layers) do
      nil ->
        :ok

      named ->
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_task_question, named: named)}
    end
  end
end
