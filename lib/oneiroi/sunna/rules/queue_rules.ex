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
  # `each-resident` opens one step for every resident (sunna/queue#36).
  @roles ~w(author witness peer builder unknown resident each-resident)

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

  @doc "A task's head refused as malformed."
  def task_head_invalid, do: {:error, Error.new(:sunna_queue_invalid, :sunna_queue_task_invalid)}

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
      Enum.any?(numbered, &(not is_list(&1))) -> invalid_layers()
      Enum.any?(List.flatten(numbered), &is_nil/1) -> invalid_layers()
      true -> resolve_throwbacks(numbered, positions)
    end
  end

  def task_layers(_n, _layers), do: invalid_layers()

  defp number_layer(n, layer, k) when is_list(layer) and layer != [],
    do: Enum.map_reduce(layer, k, fn spec, k -> {spec_of(spec, "#{n}.#{k}"), k + 1} end)

  defp number_layer(_n, _layer, k), do: {:error, k}

  defp resolve_throwbacks(layers, positions) do
    resolved =
      Enum.map(layers, fn layer -> Enum.map(layer, &resolve_throwback(&1, positions)) end)

    if Enum.any?(List.flatten(resolved), &(&1.throwback == :bad)),
      do: invalid_layers(),
      else: {:ok, resolved}
  end

  defp resolve_throwback(%{throwback: nil} = a, _positions), do: a

  defp resolve_throwback(%{throwback: pos} = a, positions),
    do: %{a | throwback: Map.get(positions, pos, :bad)}

  defp invalid_layers, do: {:error, Error.new(:sunna_queue_invalid, :sunna_queue_task_layers)}

  @doc "An activity's spec, whole and checked, under `id`; nil when malformed."
  def spec_of(spec, id) when is_map(spec) do
    a = %{
      id: id,
      name: blank_nil(get(spec, :name)),
      slot: blank_nil(get(spec, :slot)),
      type: get(spec, :type),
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
    case Enum.find(specs, &(not builder_ok?(get(&1, :type), get(&1, :assignee), builders))) do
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

  # Resolve-conflicts is the builder's as the implement is (sunna#198).
  @built ~w(implement resolve-conflicts)

  @doc """
  Who builds (sunna#117; the witness, 2026-11-27: "implementation
  tickets should only be assignable to residents with a coding agent
  attached"): an implement is held by a resident's Claude Code, or by
  nobody yet; and a Claude Code is one its resident has attached
  (`builders`, the residents with a Claude Code conversation, read by
  the caller). Resolve-conflicts is held as the implement is (sunna#198).
  """
  def builder_ok?(type, assignee, builders) do
    case Assignee.parse(assignee) do
      {:ok, %Assignee{kind: :coder, id: id}} -> id in List.wrap(builders)
      _other -> type not in @built or is_nil(assignee) or Assignee.unknown?(assignee)
    end
  end

  # ---- templates (§7) ----

  @doc """
  A template's layers (§7): each spec a type, a role, an artifact slot,
  and its destination, action, optional and throwback; the shape rule
  checked with the slots standing in for artifacts. `{:ok, layers}`,
  `:shape` or `:error`.
  """
  def template_layers(layers, drops \\ [])

  def template_layers(layers, drops) when is_list(layers) and layers != [] do
    specs = for {layer, i} <- Enum.with_index(layers), do: template_layer(layer, i)

    flat = List.flatten(specs)

    cond do
      Enum.any?(flat, &is_nil/1) ->
        :error

      template_shape?(specs, drops) ->
        {:ok, Enum.map(specs, fn layer -> Enum.map(layer, &Map.delete(&1, :pos)) end)}

      true ->
        :shape
    end
  end

  def template_layers(_layers, _drops), do: :error

  defp template_layer(layer, i) when is_list(layer) and layer != [],
    do: layer |> Enum.with_index(1) |> Enum.map(fn {s, j} -> template_spec(s, i, j) end)

  defp template_layer(_layer, _i), do: [nil]

  defp template_spec(spec, _i, j) when is_map(spec) do
    assignee = blank_nil(get(spec, :assignee))

    t = %{
      pos: j,
      name: blank_nil(get(spec, :name)),
      type: get(spec, :type),
      # Who holds it, set in the template (sunna#93): a member, a
      # resident's Claude Code, or unknown; never who opens the task. A
      # role (author, witness, peer, builder) stays readable on a template
      # written before, resolved as it was.
      assignee: assignee,
      role: if(assignee, do: nil, else: get(spec, :role) || "unknown"),
      artifact: blank_nil(get(spec, :artifact)),
      destination: blank_nil(get(spec, :destination)),
      action: blank_nil(get(spec, :action)),
      optional: get(spec, :optional) == true,
      throwback: blank_nil(get(spec, :throwback)),
      surface_additions: surface_additions(spec),
      surface_additions_by: blank_nil(get(spec, :surface_additions_by))
    }

    # A template names every activity (sunna#90): the name every task
    # made from it shows.
    if template_spec_ok?(t), do: t, else: nil
  end

  defp template_spec(_spec, _i, _j), do: nil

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
         excused = Gates.carried_excused(Gates.carried(Map.get(c, :drops), layers)),
         :ok <- task_shape_ok(layers, c.start_layer, excused),
         :ok <- task_builders(List.flatten(layers), c.builders, c.template),
         do: {:ok, opening_holders(c, layers)}
  end

  # A step whose plugin's run is the platform's (sunna/queue#26) is held
  # by the platform from TaskOpened, even before ActivityTaken. "platform"
  # stays outside the choices a member can assign.
  defp opening_holders(_c, layers), do: Enum.map(layers, &Enum.map(&1, fn act -> held(act) end))

  defp held(act), do: if(platform_run?(act), do: Map.put(act, :assignee, "platform"), else: act)

  @doc "Whether an activity's plugin runs it as the platform, with no turn (sunna/queue#26)."
  def platform_run?(act), do: match?(%{run: %{turns_to: :platform}}, Plugins.resolve(act))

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
