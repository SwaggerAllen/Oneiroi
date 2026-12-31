defmodule Oneiroi.Brain.Tools.Verbs do
  @moduledoc """
  The verb grammar (brain/tools#2 to #12): the tool is the verb, the thing
  is an address, every field means one thing. Built from the mapping
  (`Oneiroi.Brain.Tools.Verbs.Mapping`) and the handlers' own specs, so
  nothing a handler does changes: a verb call is translated to the one
  handler it names and runs the same path a noun call runs
  (`Oneiroi.Brain.Tools.Runtime.execute/4`).

  - `definitions/1`: the verb tools a turn is offered, flat, nothing folded.
  - `translate/3`: a verb call to its handler and the handler's arguments.
  - `spell/2`: a handler's arguments as the verb call that makes them
    (brain/tools#9's refusal; brain/tools#10's words).
  - `noun_spell/2`: the same as the noun call.
  - `respell/1`: the platform's words, noun calls written as verb calls.
  """

  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Brain.Tools.Verbs.Address
  alias Oneiroi.Brain.Tools.Verbs.Mapping
  alias Oneiroi.Brain.Tools.Verbs.Rules
  alias Oneiroi.Ref
  alias Oneiroi.Ref.Kinds

  @cache {__MODULE__, :compiled}

  # The order the request carries the tools in, the verbs first.
  @verbs ~w(read list search traverse help write edit create post reply send ask answer accept decline close withdraw restore archive remove rename attach detach classify cite extend pass join leave mute weigh watch react fetch propose block unblock)
  @own ~w(decide vote promote publish move_step open_task edit_task change_gate label_task fill_slot set_wait ask_decision answer_mark refer_mark open_ballot open_project define_template define_route define_habit revise_habit define_kind graduate_seed record_noun write_scene report_memory report_found activate_filing reply_kept draft_message stage_presence ask_oracle list_oracle splat set_splat_default list_memory_use list_tool_use preview_batch make_batch edit_batch open_batch close_batch delete_batch set_priority list_tasks place_tasks unplace_tasks move_entry change_tasks reset_task edit_identity propose_contract renew_contract answer_custody safe report_witness propose_theme make_keepsake adopt set_free_time add_free_time set_profile set_co_use share_session turn_off mark_unread increment forward redo notify feedback propose_succession)
  @conditional ~w(list_triage convert_triage move_triage fire_session)

  # Every tool the mapping names is a verb tool, whether or not the lists
  # above name it: a mapped call no list names would be mapped and never
  # offered. The listed order stands; the rest follow, in mapping order.
  @mapped_tools Mapping.entries() |> Enum.map(& &1.tool) |> Enum.uniq()
  @unlisted @mapped_tools -- (@verbs ++ @own ++ @conditional)

  @descriptions %{
    "read" => "Read one thing by its address in target.",
    "list" => "List things of one kind.",
    "search" => "Search one kind of thing by words.",
    "traverse" => "Walk your memory's graph by an expression, or go on with a run.",
    "help" =>
      "Background on a tool or a kind; with neither, one line for each tool. Never needed to form a valid call.",
    "write" =>
      "Write a document whole, a state line or the free-time plan. For a document or a scene: If this call times out or its answer says the result isn't known, it may still have landed. Sending exactly the same call again is safe. That holds while nothing else has changed the file. If something may have, or you mean to send something different, read it first.",
    "edit" =>
      "Change parts of a document in your library by exact replacement. If this call times out or its answer says the result isn't known, it may still have landed. Sending exactly the same call again is safe. That holds while nothing else has changed the file. If something may have, or you mean to send something different, read it first.",
    "create" => "Make a new thing of one kind.",
    "post" => "Post to the house: a new thread, a document, or a document's thread.",
    "reply" => "Reply to a thread, a letter, a message from outside or a mark.",
    "send" => "Send a new letter.",
    "ask" =>
      "Ask for something: research, approval, a tool, a dispute check or a disclosure review.",
    "answer" => "Answer a question asked of you on a step.",
    "accept" => "Accept what is proposed to you.",
    "decline" => "Decline what is proposed to you.",
    "close" => "Close a thing, with how it went.",
    "withdraw" => "Take back something you gave.",
    "restore" => "Bring back something taken back.",
    "archive" => "Archive a document, a task, or GOALS.md or LINKS.md.",
    "remove" => "Remove a scratch file or a state line.",
    "rename" => "Move a document to a new path.",
    "attach" => "Attach an item to a thing.",
    "detach" => "Detach a document from a task.",
    "classify" => "Classify a thing's domain.",
    "cite" => "Cite a habit, seed or soul line as acted on.",
    "extend" => "Extend a bookmark's span or this turn's rounds.",
    "pass" => "Pass your turn on a thread, a letter or the sign-up sheet.",
    "join" => "Join a thread's rounds or the sign-up sheet.",
    "leave" => "Leave a thread's rounds.",
    "mute" => "Mute or unmute a thread or the whole house.",
    "weigh" => "Set a bookmark's importance or status.",
    "watch" => "Watch a thread for some hours.",
    "react" => "React to a house post.",
    "fetch" =>
      "Fetch from outside: commission a page, refresh a source, run a route, ask for a digest.",
    "propose" => "Propose a tag, a plugin change or a gate.",
    "block" => "Block a correspondent.",
    "unblock" => "Unblock a correspondent.",
    "feedback" => "Say what of your memory this turn used. It ends the turn."
  }

  @runtime_fields ~w(action for_action turn source_turn)

  @doc "Every verb tool's name, in the order a request carries them."
  def names, do: @verbs ++ @own ++ @conditional ++ @unlisted

  @doc "True when `name` is a verb tool."
  def tool?(name), do: name in names() or name == "help"

  @doc "The fields the runtime adds to a call and the round trip leaves out (brain/tools#7)."
  def runtime_fields, do: @runtime_fields

  # ---- compiled: entries with their handler specs ----

  @doc false
  def compiled do
    case :persistent_term.get(@cache, nil) do
      nil ->
        built = compile()
        :persistent_term.put(@cache, built)
        built

      built ->
        built
    end
  end

  @doc """
  The entries built from handler specs (the live ones by default): the
  mapping test builds them from changed specs (brain/tools#7).
  """
  def compile(spec_list \\ live_specs()) do
    specs = Map.new(spec_list, &{&1.name, &1})

    entries =
      for e <- Mapping.entries() do
        spec = Map.fetch!(specs, e.key)
        old = offered(spec)
        e = paged(e, spec, old)
        e = Map.merge(e, %{spec: spec, old: old, verb: verb_spec(e, spec, old)})
        # What the hand-kept rules are placed by (Rules reads them here).
        e =
          Map.merge(e, %{
            selector: selector(e),
            carriers: Map.new(Map.keys(old.params), &{&1, carrier(e, &1)}),
            carried: Map.new(Map.keys(old.params), &{&1, carried(e, &1)})
          })

        Map.put(e, :bounds, verb_bounds(e, spec))
      end

    %{entries: entries, by_tool: Enum.group_by(entries, & &1.tool), specs: specs}
  end

  # The hand-kept bounds the structure check holds a verb call to
  # (brain/tools#19), in the verb's names: a bound goes on the verb field
  # that carries its handler field whole, under its own name or renamed,
  # and its condition is read the same way or settled by a fixed value.
  # A bound on a field an address or a shape holds is checked once the
  # call is translated, on the handler's own definition.
  defp verb_bounds(e, spec) do
    offered = e.verb.params |> Map.keys() |> MapSet.new(&to_string/1)

    for b <- Rules.bounds(spec),
        field <- [whole_carrier(e, b.field)],
        field != nil and MapSet.member?(offered, field),
        {:ok, condition} <- [verb_condition(e, b.when)] do
      %{b | field: field, when: condition}
    end
  end

  defp whole_carrier(e, old) do
    if e.carried[old] in [:same, :renamed], do: e.carriers[old]
  end

  defp verb_condition(_e, nil), do: {:ok, nil}

  defp verb_condition(e, {param, values}) do
    cond do
      Map.has_key?(e.fixed, param) ->
        if fixed_meets?(e.fixed[param], values), do: {:ok, nil}, else: :never

      carrier = whole_carrier(e, param) ->
        {:ok, {carrier, values}}

      true ->
        :never
    end
  end

  defp fixed_meets?(v, :any), do: Toolkit.structure_given?(v)
  defp fixed_meets?(v, values), do: to_string(v) in values

  # A read the runtime pages is given a `from` (brain#139); the verb's
  # name for it is `offset`, on every entry that reaches such a read
  # (brain/tools#3's shared fields).
  defp paged(e, %Spec{kind: :read, params: params}, old) do
    if Map.has_key?(old.params, "from") and not Map.has_key?(params, :from) and
         "from" not in Map.values(e.rename),
       do: %{e | rename: Map.put(e.rename, "offset", "from")},
       else: e
  end

  defp paged(e, _spec, _old), do: e

  # The runtime by its atom: an alias would close Runtime -> Verbs ->
  # Runtime into a cycle; the runtime owns the specs, Verbs reads them.
  defp live_specs, do: runtime().specs()

  defp runtime, do: :"Elixir.Oneiroi.Brain.Tools.Runtime"

  @doc false
  def reset, do: :persistent_term.erase(@cache)

  @doc "The entries reaching a tool."
  def entries_of(tool), do: Map.get(compiled().by_tool, tool, [])

  @doc "Every entry."
  def entries, do: compiled().entries

  # The definition the handler is offered under now, its page `from` with
  # it (brain#139): the judge's source (brain/tools#7).
  defp offered(spec) do
    p = Toolkit.spec_definition(spec).function.parameters
    %{params: stringify(p.properties), required: Enum.map(p.required, &to_string/1)}
  end

  defp stringify(map), do: Map.new(map, fn {k, v} -> {to_string(k), v} end)

  @doc "The handler fields an entry fills from its address, its address-valued fields, fixed values and shapes."
  def filled(e) do
    from_at = for {_form, m} <- e.at, {old, _src} <- m, do: old
    from_addr = for {_f, forms} <- e.addr, {_form, m} <- forms, {old, _} <- m, do: old
    (from_at ++ from_addr ++ Map.keys(e.fixed) ++ shape_fills(e)) |> Enum.uniq()
  end

  defp shape_fills(%{shape: {:domains, d, w}}), do: [d, w]
  defp shape_fills(%{shape: :feedback}), do: ["used", "no_memory"]
  defp shape_fills(%{shape: :domain_list}), do: ["domains"]
  defp shape_fills(%{shape: :ballot}), do: ["ballot"]
  defp shape_fills(%{shape: :writing_slug}), do: ["slug"]
  defp shape_fills(%{shape: :report_subject}), do: ["subject"]
  defp shape_fills(%{shape: :record}), do: ["kind", "id", "path"]
  defp shape_fills(%{item: :tag}), do: ["slug"]
  defp shape_fills(_e), do: []

  # A handler several entries reach is named by its ordinary one, or by
  # each of a choice that has none (accept or decline).
  @ordinary %{
    "reply_draft" => ["reply"],
    "household_edit" => ["write"],
    "household_mute" => ["mute"],
    "household_post" => ["post"],
    "household_read" => ["read"],
    "household_reply" => ["reply"],
    "letter_list" => ["list"],
    "letter_send" => ["send"],
    "memory_report_list" => ["list"],
    "memory_use" => ["list_memory_use"],
    "queue_task_wait" => ["set_wait"],
    "identity_file_retire" => ["archive"],
    "memory_report_effect" => ["activate_filing", "withdraw", "restore"],
    "queue_task_document" => ["attach", "detach"],
    "kind_gate_answer" => ["accept", "decline"],
    "citation_migration_answer" => ["accept", "decline"],
    "classification_answer" => ["accept", "decline"],
    "memory_report_answer" => ["accept", "decline"],
    "plugin_answer" => ["accept", "decline"]
  }

  # The common room is `common-room` in the verbs (brain/tools#3's
  # shared fields); a resident's own records name it `none`, as before.
  # A house contribution takes `common-room` itself.
  @common_room_none ~w(domain_tag record_classify document_classify domain_recategorize)

  @omitted %{
    {"reply_draft", "reply"} => ~w(platform account thread),
    {"reply_draft", "draft_message"} => ~w(in_reply_to),
    {"letter_send", "send"} => ~w(in_reply_to),
    {"household_reply", "reply"} => ~w(vote kept),
    {"household_reply", "vote"} => ~w(kept to),
    {"household_reply", "reply_kept"} => ~w(to domains reason),
    {"household_post", "post"} => ~w(ballot),
    {"household_post", "open_ballot"} => ~w(owner mode path doc kind kept space resident),
    {"household_edit", "classify"} => ~w(mode from kept content),
    {"household_edit", "write"} => ~w(classification),
    {"memory_report_list", "list"} => ~w(number notice),
    {"letter_list", "list"} => ~w(number),
    {"memory_use", "list_memory_use"} => ~w(turn),
    {"memory_use", "read"} => ~w(target kind limit order patterns),
    # Neither makes, lists nor searches, so no space (brain/tools#3's shared fields).
    {"queue_batch_unplace", "unplace_tasks"} => ~w(space resident),
    {"queue_bulk", "change_tasks"} => ~w(space resident)
  }

  @doc "Fields an entry never offers: those another entry of its handler owns."
  def omitted(%{key: "household_read", tool: "read"} = e),
    do: if(has_form?(e, :changes), do: ~w(at pinned), else: ~w(changes cursor))

  def omitted(%{key: "memory_report_effect", tool: "activate_filing"}), do: []
  def omitted(%{key: "memory_report_effect"}), do: ~w(confirm)

  def omitted(%{key: "queue_task_wait", tool: "set_wait"} = e),
    do: ~w(reason note) -- if(e.given == ["clear"], do: ["note"], else: ["reason"])

  def omitted(%{key: "household_mute", at: []}), do: ~w(thread)

  def omitted(e), do: Map.get(@omitted, {e.key, e.tool}, [])

  defp has_form?(e, form), do: Keyword.has_key?(e.at, form)

  # ---- one entry's spec in the new names ----

  # The field names are the mapping's and the handlers' specs', fixed in
  # code and built once: no name a call sends becomes an atom.
  # sobelow_skip ["DOS.StringToAtom"]
  defp verb_spec(e, spec, old) do
    # An address holds the space and whose it is (brain/tools#3's shared fields).
    gone = filled(e) ++ omitted(e) ++ if(e.at != [], do: ["space", "resident"], else: [])
    back = Map.new(e.rename, fn {new, o} -> {o, new} end)

    carried =
      for {o, schema} <- old.params, o not in gone, into: %{}, do: {Map.get(back, o, o), schema}

    selector =
      %{}
      |> put_if(e.at != [], "target", %{type: "string"})
      |> put_if(e.kind != nil, "kind", %{type: "string"})
      |> Map.merge(Map.new(e.match, fn {f, v} -> {f, %{type: "string", enum: [v]}} end))
      |> Map.merge(Map.new(e.addr, fn {f, _} -> {f, %{type: "string"}} end))
      |> Map.merge(shape_params(e, old))

    params = Map.merge(carried, selector)

    required =
      (for(o <- old.required, o not in gone, do: Map.get(back, o, o)) ++
         if(e.at != [], do: ["target"], else: []) ++
         if(e.kind, do: ["kind"], else: []) ++
         Map.keys(e.match) ++
         for({f, forms} <- e.addr, addr_required?(forms, old.required), do: f) ++
         shape_required(e, old))
      |> Enum.uniq()

    # brain/tools#6: a reply to a letter may leave out `to`.
    required =
      if {e.key, e.tool} == {"letter_send", "reply"}, do: required -- ["to"], else: required

    constraints =
      for c <- spec.constraints,
          renamed = rename_constraint(c, e, back),
          renamed != nil,
          uniq: true,
          do: renamed

    coerce = Map.new(spec.coerce, fn {path, how} -> {rename_path(path, back), how} end)

    %Spec{
      name: e.tool,
      description: Map.get(@descriptions, e.tool, ""),
      params: Map.new(params, fn {k, v} -> {String.to_atom(k), v} end),
      required: Enum.map(required, &String.to_atom/1),
      kind: :write,
      constraints: constraints,
      coerce: coerce
    }
  end

  defp put_if(map, true, k, v), do: Map.put(map, k, v)
  defp put_if(map, false, _k, _v), do: map

  defp addr_required?(forms, required),
    do: Enum.any?(forms, fn {_form, m} -> Enum.any?(Map.keys(m), &(&1 in required)) end)

  defp shape_params(%{shape: {:domains, _, _}}, _old),
    do: %{"domains" => %{type: "array", items: %{type: "string"}}}

  defp shape_params(%{shape: :domain_list}, _old),
    do: %{"domains" => %{type: "array", items: %{type: "string"}}}

  defp shape_params(%{shape: :feedback}, old),
    do: %{"used" => Map.get(old.params, "used", %{type: "array", items: %{type: "string"}})}

  defp shape_params(%{shape: :ballot}, old) do
    ballot = old.params["ballot"][:properties] || %{}

    %{
      "bundle" => Map.get(ballot, :bundle, %{type: "array"}),
      "term_days" => Map.get(ballot, :term_days, %{type: "integer", minimum: 1}),
      "ballot_note" => Map.get(ballot, :note, %{type: "string"})
    }
  end

  defp shape_params(%{shape: :writing_slug, at: []}, _old), do: %{"about" => %{type: "string"}}
  defp shape_params(%{shape: :report_subject}, _old), do: %{"about" => %{type: "string"}}
  defp shape_params(%{shape: :writing_slug}, _old), do: %{"item" => %{type: "string"}}
  defp shape_params(%{item: item}, _old) when item != nil, do: %{"item" => %{type: "string"}}
  defp shape_params(_e, _old), do: %{}

  # A field a shape fills is required on the verb when the handler
  # requires what it fills (brain/tools#8).
  defp shape_required(%{shape: {:domains, d, _w}}, old),
    do: if(d in old.required, do: ["domains"], else: [])

  defp shape_required(%{shape: :domain_list}, old),
    do: if("domains" in old.required, do: ["domains"], else: [])

  defp shape_required(%{shape: :feedback}, _old), do: ["used"]
  defp shape_required(%{shape: :ballot}, _old), do: ["bundle", "term_days"]

  defp shape_required(%{shape: :writing_slug, at: []}, old),
    do: if("slug" in old.required, do: ["about"], else: [])

  defp shape_required(%{item: item}, _old) when item != nil, do: ["item"]
  defp shape_required(_e, _old), do: []

  # A handler's constraint in the verb's names (brain/tools#8): a field the
  # address, an address-valued field or a shape fills is read on the verb
  # field that carries it, a fixed field is decided already, and a field
  # the entry never offers drops out.
  defp rename_constraint(c, e, back) do
    fixed = e.fixed
    never = omitted(e) ++ if(e.at != [], do: ["space", "resident"], else: [])

    case c[:when] do
      {param, how} when is_map_key(fixed, param) ->
        if trigger_holds?(how, fixed[param]), do: rename_constraint(Map.delete(c, :when), e, back)

      {param, _} ->
        if param in never, do: nil, else: renamed_constraint(c, e, back, fixed, never)

      nil ->
        renamed_constraint(c, e, back, fixed, never)
    end
  end

  defp renamed_constraint(c, e, back, fixed, never) do
    [{kind, names}] = for {k, v} <- c, k != :when, do: {k, v}
    present = Enum.filter(names, &Map.has_key?(fixed, &1))
    names = Enum.reject(names, &(&1 in never or Map.has_key?(fixed, &1)))
    carriers = names |> Enum.map(&carrier(e, &1, back)) |> Enum.uniq()

    unless settled?(kind, carriers, present) do
      renamed = %{kind => carriers}

      case c[:when] do
        {param, how} -> Map.put(renamed, :when, {carrier(e, param, back), how})
        nil -> renamed
      end
    end
  end

  # A constraint the entry has decided already, or one left with nothing
  # to say once its fields are carried.
  defp settled?(_kind, [], _present), do: true
  defp settled?(:at_least_one, _carriers, [_ | _]), do: true
  defp settled?(kind, [_], []) when kind in [:at_most_one, :together], do: true
  defp settled?(_kind, _carriers, _present), do: false

  defp trigger_holds?(:any, value), do: value != nil
  defp trigger_holds?(values, value) when is_list(values), do: value in values

  @doc "The verb field a handler field arrives on, in one entry."
  def carrier(e, old), do: carrier(e, old, e.rename |> Map.new(fn {n, o} -> {o, n} end))

  defp carrier(e, old, back) do
    at = for {_form, m} <- e.at, {o, _} <- m, do: o
    addr = for {f, forms} <- e.addr, {_form, m} <- forms, {o, _} <- m, do: {o, f}

    cond do
      old in at -> "target"
      List.keymember?(addr, old, 0) -> addr |> List.keyfind(old, 0) |> elem(1)
      old in shape_fills(e) -> shape_carrier(e)
      true -> Map.get(back, old, old)
    end
  end

  # How a handler field reaches the verb (brain/tools#8's rule sentences
  # name it so): under its own name, renamed, as a whole address (the
  # address is the field's value), or as a part of an address or shape,
  # which a rule must say in the address's own terms.
  @whole_forms ~w(library house_path citation_house citation_own citation_source url)a

  defp carried(e, old) do
    back = e.rename |> Map.new(fn {n, o} -> {o, n} end)
    at = for {_form, m} <- e.at, {o, _} <- m, do: o
    addr = for {f, forms} <- e.addr, {_form, m} <- forms, {o, _} <- m, do: {o, f}

    cond do
      old in at ->
        whole_or_part(Keyword.keys(e.at))

      List.keymember?(addr, old, 0) ->
        e.addr
        |> Map.new()
        |> Map.fetch!(elem(List.keyfind(addr, old, 0), 1))
        |> Keyword.keys()
        |> whole_or_part()

      old in shape_fills(e) ->
        shape_carried(e)

      Map.get(back, old, old) == old ->
        :same

      true ->
        :renamed
    end
  end

  # The memory door's subject is her ordinary address, respelled whole.
  defp shape_carried(%{shape: :report_subject}), do: :renamed
  defp shape_carried(_e), do: :part

  defp whole_or_part(forms),
    do: if(Enum.all?(forms, &(&1 in @whole_forms)), do: :whole, else: :part)

  defp shape_carrier(%{shape: {:domains, _, _}}), do: "domains"
  defp shape_carrier(%{shape: :domain_list}), do: "domains"
  defp shape_carrier(%{shape: :feedback}), do: "used"
  defp shape_carrier(%{shape: :ballot}), do: "bundle"
  defp shape_carrier(%{shape: :writing_slug, at: []}), do: "about"
  defp shape_carrier(%{shape: :report_subject}), do: "about"
  defp shape_carrier(%{shape: :writing_slug}), do: "target"
  defp shape_carrier(%{shape: :record}), do: "target"
  defp shape_carrier(%{item: _}), do: "item"
  defp shape_carrier(_e), do: "target"

  defp rename_path(path, back) do
    [head | rest] = String.split(path, "[]", parts: 2)
    Enum.join([Map.get(back, head, head) | rest], "[]")
  end

  # ---- the tools offered ----

  @doc """
  The verb tools for the handlers offered: `offered` maps a handler key to
  its status as the noun surface reads it (`:offered`, a hold's words, or
  a context refusal). A tool none of whose handlers is offered is absent,
  and its hold named in the notice (brain/tools#3).
  """
  def definitions(offered, transport \\ :native) do
    by_tool = compiled().by_tool

    {defs, held} =
      names()
      |> Enum.reduce({[], []}, fn tool, {defs, held} ->
        entries = Map.get(by_tool, tool, [])
        statuses = Enum.map(entries, &Map.get(offered, &1.key))

        live =
          for {e, s} <- Enum.zip(entries, statuses),
              s not in [nil, :hidden],
              not is_binary(s),
              do: e

        cond do
          tool == "help" ->
            {[help_definition() | defs], held}

          live == [] and Enum.any?(statuses, &is_binary/1) ->
            {defs, [tool <> " — " <> Enum.find(statuses, &is_binary/1) | held]}

          live == [] ->
            {defs, held}

          true ->
            {[definition(tool, live, transport) | defs], held}
        end
      end)

    {Enum.reverse(defs), held |> Enum.reverse() |> Enum.join("\n")}
  end

  defp help_definition do
    %{
      type: "function",
      function: %{
        name: "help",
        description: @descriptions["help"],
        parameters: %{
          type: "object",
          properties: %{
            tool: %{type: "string", description: "A tool's name."},
            kind: %{type: "string", description: "A kind the tool takes."}
          },
          required: []
        }
      }
    }
  end

  @doc "One verb tool's definition from the entries offered on this turn."
  def definition(tool, entries, _transport \\ :native) do
    specs = Enum.map(entries, & &1.verb)
    fields = specs |> Enum.flat_map(&Map.keys(&1.params)) |> Enum.uniq() |> Enum.map(&to_string/1)

    required =
      specs
      |> Enum.map(&MapSet.new(&1.required, fn a -> to_string(a) end))
      |> Enum.reduce(&MapSet.intersection/2)
      |> MapSet.to_list()

    properties =
      Map.new(fields, fn f ->
        {f, field_schema(tool, f, entries, MapSet.new(required))}
      end)

    %{
      type: "function",
      function: %{
        name: tool,
        description: tool_description(tool, entries),
        parameters: %{type: "object", properties: properties, required: Enum.sort(required)}
      }
    }
  end

  defp tool_description(tool, entries) do
    base = Map.get(@descriptions, tool) || first_description(entries)

    Enum.join(
      Enum.reject([base | Map.get(Rules.lines(entries), :tool, [])], &(&1 in [nil, ""])),
      " "
    )
  end

  defp first_description([e | _]) do
    e.spec.description
    |> Toolkit.action_operational_names()
    |> respell()
    |> verb_words(e.tool)
  end

  # Where a handler's description names its fields or addresses in its
  # own spelling, the verb's (brain/tools#4).
  @verb_words %{
    "report_memory" => [
      {"in subject and a reason", "in about and a cause"},
      {"subject is the record", "about is the record"},
      {"transcript/<key>#<turn>, journal/<day>#<n>, scenes/<day>#<n>",
       "transcript/<session>/<turn>, journal/<day>/<n>, scenes/<day>/<n>"},
      {"reason is one of", "cause is one of"},
      {"when the reason is other", "when the cause is other"}
    ]
  }

  defp verb_words(text, tool) do
    Enum.reduce(Map.get(@verb_words, tool, []), text, fn {from, to}, t ->
      String.replace(t, from, to)
    end)
  end

  defp field_schema(tool, f, entries, required) do
    a = String.to_existing_atom(f)
    taking = Enum.filter(entries, &Map.has_key?(&1.verb.params, a))

    schemas =
      taking |> Enum.map(& &1.verb.params[a]) |> Enum.uniq_by(&Map.delete(&1, :description))

    base = schemas |> hd() |> Map.delete(:description)

    base =
      case f do
        "target" -> %{type: "string"}
        "kind" -> %{type: "string", enum: taking |> Enum.map(& &1.kind) |> Enum.uniq()}
        _ when length(schemas) > 1 -> merged(schemas, base)
        _ -> base
      end

    sentences =
      Enum.join(
        Enum.reject(
          [field_sentences(tool, f, taking, entries, required), own_values(f, taking, base)],
          &(&1 == "")
        ),
        " "
      )

    if sentences == "", do: base, else: Map.put(base, :description, sentences)
  end

  # brain/tools#8: a field several entries take offers what every one of
  # them accepts: a value list only when each has one (their union), and
  # a bound only when each has one (the loosest).
  defp merged(schemas, base) do
    base
    |> Map.drop([:enum, :minimum, :maximum])
    |> put_merged(:enum, schemas, &(&1 |> Enum.concat() |> Enum.uniq()))
    |> put_merged(:minimum, schemas, &Enum.min/1)
    |> put_merged(:maximum, schemas, &Enum.max/1)
  end

  defp put_merged(base, part, schemas, join) do
    values = Enum.map(schemas, &Map.get(&1, part))
    if nil in values, do: base, else: Map.put(base, part, join.(values))
  end

  # Where the entries' values or bounds differ, each entry's own, on the
  # field (a selecting value is its entry's selector, said already).
  defp own_values(f, taking, offered) do
    a = String.to_existing_atom(f)
    schemas = Enum.map(taking, & &1.verb.params[a])

    for part <- [:enum, :minimum, :maximum],
        schemas |> Enum.map(&Map.get(&1, part)) |> Enum.uniq() |> length() > 1,
        e <- taking,
        not Map.has_key?(e.match, f),
        own = Map.get(e.verb.params[a], part),
        own != nil and own != Map.get(offered, part) do
      {selector(e), own_words(part, own)}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map_join(" ", fn {who, words} -> "For #{who}: #{Enum.join(words, "; ")}." end)
  end

  defp own_words(:enum, values), do: "one of " <> Enum.join(values, ", ")
  defp own_words(:minimum, n), do: "at least #{n}"
  defp own_words(:maximum, n), do: "at most #{n}"

  # brain/tools#8: every rule a valid call needs, on the field it concerns.
  defp field_sentences(_tool, f, taking, all, required) do
    own =
      taking
      |> Enum.map(& &1.verb.params[String.to_existing_atom(f)][:description])
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.map(&(Toolkit.action_operational_names(&1) |> respell()))

    which =
      cond do
        f == "target" -> [forms_sentence(taking)]
        f == "kind" -> []
        length(taking) < length(all) -> ["For " <> selectors(taking) <> "."]
        true -> []
      end

    needed =
      if MapSet.member?(required, f) do
        []
      else
        needing = Enum.filter(taking, &(String.to_existing_atom(f) in &1.verb.required))
        if needing == [], do: [], else: ["Needed for " <> selectors(needing) <> "."]
      end

    rules =
      for e <- taking,
          c <- e.verb.constraints,
          concerns?(c, f),
          uniq: true,
          do: "For " <> selector(e) <> ": " <> Toolkit.structure_rule(c) <> "."

    code = Map.get(Rules.lines(all), f, [])
    Enum.map_join(own ++ which ++ needed ++ rules ++ code, " ", &sentence/1)
  end

  defp sentence(s) do
    s = String.trim(s)
    if String.ends_with?(s, [".", "?", "!", ")"]), do: s, else: s <> "."
  end

  defp concerns?(c, f) do
    Enum.any?(c, fn
      {:when, {param, _}} -> param == f
      {_k, names} when is_list(names) -> f in names
    end)
  end

  # Every form the target takes, each with its example (brain/tools#18),
  # an address field carried as target included.
  defp forms_sentence(entries) do
    forms =
      for e <- entries, {form, _} <- target_forms(e), uniq: true, do: form_shown(form, e)

    "One of: " <> Enum.join(forms, "; ") <> "."
  end

  defp target_forms(e), do: e.at ++ Map.get(e.addr, "target", [])

  @doc """
  An address form as it is offered (brain/tools#18): its words and one
  concrete address of it, `question/<step>/q<n> (as question/54.8/q1)`.
  """
  def form_shown(form, e \\ nil) do
    words = form_words(form, e)

    case form_example(form, e) do
      nil -> words
      ^words -> words
      example -> words <> " (as " <> example <> ")"
    end
  end

  @doc "The concrete address shown for a form, as the entry takes it; it parses back to the form."
  def form_example(:house_path, e) when e != nil do
    if thread_only?(e), do: "threads/garden", else: Address.example(:house_path)
  end

  def form_example(form, _e), do: Address.example(form)

  @doc "How an address form is written, for definitions and refusals."
  def form_words(:library), do: "a path in your library"

  def form_words(:house_path),
    do: "a house path (threads/…, tasks/…, shared/…, CONTRACT.md, SHEET.md, or house:<path>)"

  def form_words(:reply), do: "a house thread's reply, threads/<id>#<n>"
  def form_words(:question), do: "a question by its citation, question/<step>/q<n>"
  def form_words(:question_alias), do: "an old question by its old id, question/<old id>"
  def form_words(:citation_house), do: "a house's or succession's citation"
  def form_words(:citation_own), do: "a citation of yours, <your slug>:<kind>/<ref>"
  def form_words(:citation_source), do: "a web/ or doc/ citation of yours"
  def form_words(:repo), do: "repo/<path>"
  def form_words(:code), do: "code/<path>"
  def form_words(:url), do: "https://…"

  def form_words(:noun),
    do:
      "a noun or one of its parts by the id you were shown: noun/<id>, observation/<id>, alias/<id>, statement/<id> or candidate/<id>"

  def form_words(form) do
    case Address.template(form) do
      nil -> to_string(form)
      t -> Regex.replace(~r/\{([a-z_]+)(?::([a-z]+))?\*?\}/, t, &placeholder_words/3)
    end
  end

  # A question's placeholder is its citation's two parts.
  defp placeholder_words(_whole, _name, "question"), do: "<step>/q<n>"
  defp placeholder_words(_whole, name, _kind), do: "<" <> name <> ">"

  @doc "How an address form is written for one entry, as its handler takes it."
  def form_words(form, nil), do: form_words(form)

  # A house path as the entry takes it (brain/tools#4): a thread-only
  # handler takes a thread, and only a handler with a space takes one.
  def form_words(:house_path, e) do
    thread? = Enum.any?(Keyword.get_values(e.at, :house_path), &Map.has_key?(&1, "thread"))
    space? = Map.has_key?(old_params(e), "space")

    spaces = if space?, do: "mine:… for your own, succession:… for a succession's"
    paths = "threads/…, tasks/…, shared/…, CONTRACT.md, SHEET.md, or house:<path>"

    case {thread?, spaces} do
      {true, nil} -> "a house thread, threads/<id>"
      {true, s} -> "a house thread, threads/<id> (#{s})"
      {false, nil} -> "a house path (#{paths})"
      {false, s} -> "a house path (#{paths}; #{s})"
    end
  end

  # #trunk names the trunk where the handler takes a reply as text
  # (react's post); a reply number is a whole number from 1 elsewhere.
  def form_words(:reply, e) do
    if trunk?(e),
      do: "a house thread's reply, threads/<id>#<n> (#trunk for its trunk)",
      else: form_words(:reply)
  end

  def form_words(form, _e), do: form_words(form)

  defp trunk?(e), do: Enum.any?(Keyword.get_values(e.at, :reply), &Map.has_key?(&1, "post"))

  defp old_params(%{old: %{params: params}}), do: params
  defp old_params(_e), do: %{}

  @doc "What selects an entry, in words."
  def selector(%{kind: kind}) when is_binary(kind), do: "kind " <> kind

  def selector(e) do
    forms = Enum.map_join(e.at, " or ", fn {form, _} -> form_words(form, e) end)
    extra = Enum.map_join(e.match, "", fn {f, v} -> " with #{f} #{v}" end)
    if forms == "", do: e.tool <> extra, else: forms <> extra
  end

  # help's selector: each form with its example (brain/tools#18).
  defp help_selector(%{kind: kind} = e) when is_binary(kind), do: selector(e)

  defp help_selector(e) do
    forms = Enum.map_join(e.at, " or ", fn {form, _} -> form_shown(form, e) end)
    extra = Enum.map_join(e.match, "", fn {f, v} -> " with #{f} #{v}" end)
    if forms == "", do: e.tool <> extra, else: forms <> extra
  end

  defp selectors(entries), do: entries |> Enum.map(&selector/1) |> Enum.uniq() |> Enum.join("; ")

  # ---- translate a verb call ----

  @doc """
  A verb call's handler and its arguments in the handler's own names, or a
  refusal in words (with the entry, once one was chosen). Checked first against the entry's spec in the new
  names, so a refusal names what she sent.
  """
  def translate(tool, args, context \\ %{}) do
    entries = entries_of(tool)

    with {:ok, address} <- address(tool, entries, args),
         {:ok, e} <- choose(tool, entries, address, args) do
      # Once the handler is chosen, a refusal is that handler's
      # (brain/tools#11): it is counted against it.
      with {:ok, normalized} <- check(e, args, context),
           {:ok, old} <- build(e, address, normalized, context) do
        {:ok, e, old}
      else
        {:refused, words} -> {:refused, words, e}
        {:refused, words, _} -> {:refused, words, e}
      end
    end
  end

  @doc """
  Why `tool` refuses `text` as the address in `field`, in the words of
  its own refusal; nil when one of its entries takes it (brain/tools#4).
  """
  def address_refusal(tool, "target", text) do
    entries = entries_of(tool)

    # A tool whose target is an address field (stage_presence's) reads it
    # as any address field.
    if Enum.all?(entries, &(&1.at == [])),
      do: field_address_refusal(tool, "target", text),
      else: target_refusal(tool, entries, text)
  end

  def address_refusal(tool, field, text), do: field_address_refusal(tool, field, text)

  defp target_refusal(tool, entries, text) do
    address = Address.parse(text)

    case Enum.filter(entries, &Keyword.has_key?(&1.at, address.form)) do
      [] ->
        form_refusal(tool, entries, address)

      taking ->
        shadowed(tool, entries, address) || taken_refusal(taking, address)
    end
  end

  defp taken_refusal(taking, address) do
    results = Enum.map(taking, &from_address(&1, address))

    if Enum.any?(results, &match?({:ok, _}, &1)),
      do: nil,
      else: results |> hd() |> elem(1)
  end

  defp field_address_refusal(tool, field, text) do
    entries = entries_of(tool)
    taking = Enum.filter(entries, &Map.has_key?(&1.addr, field))
    results = Enum.map(taking, &addr_field(&1, field, Map.fetch!(&1.addr, field), text))
    # An entry that carries the field as written takes any text in it.
    whole? = Enum.any?(entries, &(not Map.has_key?(&1.addr, field) and has_param?(&1, field)))

    if taking == [] or whole? or Enum.any?(results, &match?({:ok, _}, &1)),
      do: nil,
      else: results |> hd() |> elem(1)
  end

  defp has_param?(e, field), do: Enum.any?(Map.keys(e.verb.params), &(to_string(&1) == field))

  defp address(tool, entries, args) do
    takes = Enum.any?(entries, &(&1.at != []))

    case args["target"] do
      t when is_binary(t) and takes ->
        {:ok, Address.parse(t)}

      nil ->
        {:ok, nil}

      t when is_binary(t) ->
        {:ok, nil}

      _other ->
        {:refused,
         Toolkit.structure_opening() <> "\ntarget is an address, written as text, in #{tool}."}
    end
  end

  defp choose(tool, entries, address, args) do
    by_form =
      if address == nil,
        do: Enum.filter(entries, &(&1.at == [])),
        else: Enum.filter(entries, &Keyword.has_key?(&1.at, address.form))

    shadow = address && shadowed(tool, entries, address)

    cond do
      address != nil and by_form == [] -> {:refused, form_refusal(tool, entries, address)}
      shadow != nil -> {:refused, shadow}
      by_form == [] -> {:refused, target_missing(tool, entries)}
      true -> by_form |> by_kind(tool, args) |> by_values(tool, args)
    end
  end

  defp target_missing(tool, entries) do
    forms =
      entries
      |> Enum.flat_map(fn e -> Enum.map(e.at, &form_shown(elem(&1, 0), e)) end)
      |> Enum.uniq()
      |> Enum.join("; ")

    Toolkit.structure_opening() <>
      "\n- target is required and was not given.\n#{tool} takes target as #{forms}."
  end

  defp by_kind(entries, tool, args) do
    cond do
      not Enum.any?(entries, & &1.kind) -> {:ok, entries}
      (some = Enum.filter(entries, &(&1.kind == args["kind"]))) != [] -> {:ok, some}
      true -> {:refused, kind_refusal(entries, tool, args)}
    end
  end

  defp kind_refusal(entries, tool, args) do
    kinds = entries |> Enum.map(& &1.kind) |> Enum.uniq() |> Enum.join(", ")

    given =
      if args["kind"],
        do: "#{inspect(args["kind"])} is no kind #{tool} takes",
        else: "kind is required and was not given"

    Toolkit.structure_opening() <> "\n- #{given}.\n#{tool} takes kind as one of: #{kinds}."
  end

  defp by_values({:refused, _} = r, _tool, _args), do: r

  defp by_values({:ok, entries}, tool, args) do
    case Enum.filter(entries, &selects?(&1, args)) do
      [one] ->
        {:ok, one}

      [] ->
        no_match(entries, tool, args)

      several ->
        {:refused,
         Toolkit.not_done() <>
           "this call could reach more than one action (#{Enum.map_join(several, ", ", & &1.key)}); nothing ran."}
    end
  end

  defp selects?(e, args) do
    Enum.all?(e.match, fn {f, v} -> args[f] == v end) and
      Enum.all?(e.given, &Toolkit.structure_given?(args[&1])) and
      not Enum.any?(e.absent, &Toolkit.structure_given?(args[&1])) and
      item_fits?(e, args)
  end

  defp no_match(entries, tool, args) do
    case for(e <- entries, {f, v} <- e.match, do: {f, v}) do
      [] ->
        {:ok, hd(entries)}

      [{f, _} | _] = values ->
        allowed = for {^f, v} <- values, uniq: true, do: v
        sent = if args[f], do: "is " <> inspect(args[f]), else: "was not given"

        {:refused,
         Toolkit.structure_opening() <>
           "\n- #{f} #{sent}; for this target #{tool} takes #{f} as one of: #{Enum.join(allowed, ", ")}."}
    end
  end

  defp item_fits?(%{item: nil}, _args), do: true
  defp item_fits?(%{item: :tag}, args), do: String.starts_with?(to_string(args["item"]), "tag/")
  defp item_fits?(%{item: :conversation}, args), do: args["item"] == "conversation/this"

  defp item_fits?(%{item: kind}, args) when kind in [:citation, :document] do
    item = to_string(args["item"])
    not String.starts_with?(item, "tag/") and item != "conversation/this"
  end

  defp form_refusal("read", _entries, %{form: :url, text: url}),
    do:
      Toolkit.not_done() <>
        "read opens what you have and fetches nothing. To commission that page: fetch(target: #{inspect(url)})."

  defp form_refusal("edit", _entries, %{form: form, text: t})
       when form in [:house_path, :citation_house],
       do:
         Toolkit.not_done() <>
           "edit changes documents in your library only. A house document is written whole: write(target: #{inspect(t)}, text: \"…\")."

  # A conversation is classified a turn at a time: the refusal gives the
  # call that works, naming the turn.
  defp form_refusal("classify", _entries, %{form: :transcript, text: t}),
    do:
      Toolkit.not_done() <>
        "classify takes one turn of a conversation, not the whole of it: classify(target: #{inspect(t <> "/<turn>")}, domains: [\"…\"]), the turn's ref as read(target: #{inspect(t)}) shows it."

  defp form_refusal("classify", _entries, %{form: :house_path, text: t}),
    do:
      Toolkit.not_done() <>
        "classify takes a house thread or document at its current revision, by the exact citation read(target: #{inspect(t)}) gives it (house/<house>:thread/<id>@<commit> or house/<house>:doc/<path>@<commit>); a plain path is refused."

  # A text one of the tool's forms takes once its prefix is written is
  # refused with that call (brain/tools#18), which never runs; any other
  # text with every form the tool takes, each with its example.
  defp form_refusal(tool, entries, address) do
    given =
      "#{inspect(address.text)} is #{form_words(address.form)}, which #{tool} does not take."

    taken = Enum.flat_map(entries, fn e -> Enum.map(e.at, &{elem(&1, 0), e}) end)

    case near_miss(taken, address.text) do
      {form, e, whole} ->
        Toolkit.not_done() <>
          given <>
          " Written as #{form_words(form, e)}, the call is #{tool}(target: #{inspect(whole)}, …)."

      nil ->
        forms = taken |> Enum.map(fn {form, e} -> form_shown(form, e) end) |> Enum.uniq()

        Toolkit.not_done() <>
          given <> " #{tool} takes target as: " <> Enum.join(forms, "; ") <> "."
    end
  end

  # A plain path the tool takes as one in her library, when one of its
  # other forms takes the same text once its prefix is written (a
  # question's citation without question/, to withdraw): never guessed
  # either way, refused with both calls.
  defp shadowed(tool, entries, %{form: :library, text: text}) do
    taken =
      for e <- entries, {form, _} <- e.at, form != :library, do: {form, e}

    with false <- String.starts_with?(text, "library:"),
         {form, e, whole} <- near_miss(taken, text) do
      Toolkit.not_done() <>
        "#{inspect(text)} could be #{form_words(form, e)} or a path in your library. Written as #{form_words(form, e)}, the call is #{tool}(target: #{inspect(whole)}, …); for the file, #{tool}(target: #{inspect("library:" <> text)}, …)."
    else
      _plain -> nil
    end
  end

  defp shadowed(_tool, _entries, _address), do: nil

  # The one form whose literal prefix, written before `text`, makes an
  # address of that form, when only a value of a fixed shape (a number,
  # a step, a question's citation, a day, a notice) follows the prefix:
  # free text after a prefix fits any form, and an old question's id is
  # a step's shape, so neither names a call. Several fits name none.
  defp near_miss(taken, text) do
    fits =
      for {form, e} <- taken,
          form != :question_alias,
          prefix = fixed_prefix(Address.template(form)),
          prefix != nil,
          not String.starts_with?(text, prefix),
          whole = prefix <> text,
          Address.parse(whole).form == form,
          uniq: true,
          do: {form, e, whole}

    case Enum.uniq_by(fits, &elem(&1, 2)) do
      [one] -> one
      _none_or_several -> nil
    end
  end

  # A template's literal head, when every placeholder after it has a
  # fixed shape.
  defp fixed_prefix(nil), do: nil

  defp fixed_prefix(template) do
    with [head | _] when head != "" <- String.split(template, "{", parts: 2),
         true <- String.contains?(template, "{"),
         kinds = Regex.scan(~r/\{[a-z_]+(?::([a-z]+))?(\*)?\}/, template),
         true <- Enum.all?(kinds, &fixed_kind?/1) do
      head
    else
      _ -> nil
    end
  end

  defp fixed_kind?([_, kind]) when kind in ~w(int step question day notice), do: true
  defp fixed_kind?(_placeholder), do: false

  defp check(e, args, context) do
    case Toolkit.structure_validate(e.verb, args, Map.put(context, :bounds, e.bounds)) do
      {:ok, normalized} ->
        {:ok, normalized}

      {:refused, words, _normalized} ->
        {:refused, words <> "\n" <> Toolkit.structure_details(e.verb)}
    end
  end

  # The handler's arguments: the address's parts, fixed values, renamed and
  # carried fields, the shapes a row needs.
  defp build(e, address, args, context) do
    with {:ok, from_address} <- from_address(e, address) do
      back = e.rename
      # kind selects the entry only where it is the selector; a handler
      # whose own field is kind keeps it.
      selectors =
        ["target" | if(e.kind, do: ["kind"], else: [])] ++ Map.keys(e.match) ++ Map.keys(e.addr)

      carried =
        for {k, v} <- args,
            k not in selectors,
            not shape_field?(e, k),
            into: %{},
            do: {Map.get(back, k, k), v}

      with {:ok, addressed} <- addr_fields(e, args),
           {:ok, shaped} <- shape(e, args, address, context) do
        old =
          from_address
          |> Map.merge(e.fixed)
          |> Map.merge(addressed)
          |> Map.merge(shaped)
          |> Map.merge(carried)

        # An address part read only to make a shape is no field of the handler's.
        old = Map.drop(old, Enum.reject(Map.keys(from_address), &Map.has_key?(e.old.params, &1)))
        {:ok, fill_to(e, old, context)}
      end
    end
  end

  defp shape_field?(%{shape: {:domains, _, _}}, "domains"), do: true
  defp shape_field?(%{shape: :domain_list}, "domains"), do: true
  defp shape_field?(%{shape: :feedback}, "used"), do: true
  defp shape_field?(%{shape: :ballot}, f), do: f in ~w(bundle term_days ballot_note)
  defp shape_field?(%{shape: :writing_slug}, f), do: f in ~w(about item)
  defp shape_field?(%{shape: :report_subject}, "about"), do: true
  defp shape_field?(%{item: :conversation}, "item"), do: true
  defp shape_field?(%{item: :tag}, "item"), do: true
  defp shape_field?(_e, _f), do: false

  defp from_address(_e, nil), do: {:ok, %{}}

  defp from_address(e, address) do
    m = Keyword.fetch!(e.at, address.form)
    fields = fill(m, address.caps)
    space = address.space
    params = e.old.params

    cond do
      space != nil and not Map.has_key?(params, "space") ->
        {:refused,
         Toolkit.not_done() <>
           "#{e.tool} takes no space: #{inspect(address.text)} names #{space_words(space)}, and #{e.tool} reaches only the house's own #{house_things(e)}. Name it without the #{space}: prefix."}

      address.form == :reply and address.caps["post"] == "trunk" and not trunk?(e) ->
        {:refused,
         Toolkit.not_done() <>
           "#{inspect(address.text)} names the thread's trunk, which #{e.tool} does not take: #{e.tool} answers a reply by its number, threads/<id>#<n>; to answer the thread itself, target threads/<id>."}

      not_a_thread?(e, address) ->
        {:refused,
         Toolkit.not_done() <>
           "#{inspect(address.text)} is no thread, which #{e.tool} does not take: #{e.tool} takes a house thread, threads/<id>."}

      true ->
        house_fields(fields, space, address)
    end
  end

  defp house_fields(fields, space, address) do
    fields = if space, do: Map.put(fields, "space", space), else: fields

    fields =
      if address.resident, do: Map.put(fields, "resident", address.resident), else: fields

    {:ok, fields}
  end

  defp space_words("mine"), do: "your own space (mine:)"
  defp space_words(_succession), do: "a succession's space (succession:)"

  defp house_things(e),
    do: if(thread_only?(e), do: "threads", else: "documents and threads")

  defp thread_only?(e),
    do: Enum.any?(Keyword.get_values(e.at, :house_path), &Map.has_key?(&1, "thread"))

  # A thread-only handler is given a house path that names no thread.
  defp not_a_thread?(e, %{form: :house_path, caps: %{"path" => path}}) do
    thread_only?(e) and
      (String.starts_with?(path, ["tasks/", "shared/"]) or path in ["CONTRACT.md", "SHEET.md"])
  end

  defp not_a_thread?(_e, _address), do: false

  defp fill(m, caps) do
    Map.new(m, fn
      {old, {:value, v}} -> {old, v}
      {old, {:task_of, part}} -> {old, task_of(caps[part])}
      {old, {:join, parts}} -> {old, Enum.map_join(parts, "/", &to_string(caps[&1]))}
      {old, part} -> {old, int_post(old, caps[part])}
    end)
  end

  # A reply's anchor: a number, or the trunk.
  defp int_post("in_reply_to", v) when is_binary(v) do
    case Integer.parse(v) do
      {n, ""} -> n
      _ -> v
    end
  end

  defp int_post(_old, v), do: v

  defp task_of(ref) when is_binary(ref),
    do: ref |> String.split(".") |> hd() |> String.to_integer()

  defp addr_fields(e, args) do
    Enum.reduce_while(e.addr, {:ok, %{}}, fn {f, forms}, {:ok, acc} ->
      case addr_field(e, f, forms, args[f]) do
        {:ok, fields} -> {:cont, {:ok, Map.merge(acc, fields)}}
        refused -> {:halt, refused}
      end
    end)
  end

  defp addr_field(_e, _f, _forms, nil), do: {:ok, %{}}

  defp addr_field(e, f, forms, text) when is_binary(text) do
    address = Address.parse(text)

    case {Keyword.fetch(forms, address.form), forms} do
      {{:ok, m}, _} ->
        {:ok, fill(m, address.caps)}

      # A raw value where the handler took one (a presence item's number).
      {:error, [{_form, m}]} when map_size(m) == 1 and f in ["replaces"] ->
        [{old, _}] = Map.to_list(m)
        {:ok, %{old => raw(text)}}

      {:error, _} ->
        {:refused, Toolkit.structure_opening() <> "\n- " <> field_refusal(e, f, forms, text)}
    end
  end

  defp addr_field(_e, f, _forms, other) do
    {:refused,
     Toolkit.structure_opening() <>
       "\n- #{f} is #{inspect(other)}; it is an address, written as text."}
  end

  # An address field's refusal: the call a near miss makes, or every
  # form the field takes with its example (brain/tools#18).
  defp field_refusal(e, f, forms, text) do
    case near_miss(Enum.map(forms, &{elem(&1, 0), e}), text) do
      {form, _e, whole} ->
        "#{f} is #{inspect(text)}; written as #{form_words(form, e)}, the call is #{e.tool}(#{f}: #{inspect(whole)}, …)."

      nil ->
        "#{f} is #{inspect(text)}; #{e.tool} takes #{f} as: #{Enum.map_join(forms, "; ", &form_shown(elem(&1, 0), e))}."
    end
  end

  defp raw(text) do
    case Integer.parse(text) do
      {n, ""} -> n
      _ -> text
    end
  end

  defp shape(%{shape: {:domains, d, w}} = e, args, _address, _ctx) do
    case args["domains"] do
      nil ->
        {:ok, %{}}

      [one] when is_binary(one) ->
        {:ok, domain_fields(e.key, one, d, w)}

      [] ->
        {:ok, %{}}

      list when is_list(list) ->
        {:refused,
         Toolkit.not_done() <>
           "#{e.tool} takes one domain at a time here, as before; #{length(list)} were given."}

      one when is_binary(one) ->
        {:ok, domain_fields(e.key, one, d, w)}
    end
  end

  # Several domains, each written as on every other classify kind
  # (`witness/<slug>`, `mine/<slug>`, a bare slug), to the handler's
  # {domain, whose} pairs.
  defp shape(%{shape: :domain_list} = e, args, _address, _ctx) do
    case args["domains"] do
      nil ->
        {:ok, %{}}

      list when is_list(list) ->
        if Enum.all?(list, &is_binary/1),
          do: {:ok, %{"domains" => Enum.map(list, &domain_pair(e.key, &1))}},
          else:
            {:refused,
             Toolkit.not_done() <>
               "#{e.tool} takes domains as a list of names (a slug, witness/<slug> or mine/<slug>)."}

      one when is_binary(one) ->
        {:ok, %{"domains" => [domain_pair(e.key, one)]}}
    end
  end

  defp shape(%{shape: :feedback}, args, _address, _ctx) do
    case args["used"] do
      ["not needed"] -> {:ok, %{"no_memory" => true}}
      used -> {:ok, %{"used" => used}}
    end
  end

  defp shape(%{shape: :ballot}, args, _address, _ctx) do
    ballot =
      %{
        "bundle" => args["bundle"],
        "term_days" => args["term_days"],
        "note" => args["ballot_note"]
      }
      |> Enum.reject(fn {_, v} -> v == nil end)
      |> Map.new()

    {:ok, %{"ballot" => ballot}}
  end

  defp shape(%{shape: :writing_slug, at: []}, args, _address, _ctx) do
    {:ok, %{"slug" => writing_slug(args["about"])}}
  end

  defp shape(%{shape: :writing_slug}, _args, address, _ctx) do
    {:ok, %{"slug" => writing_slug(address.caps["path"])} |> Map.delete(nil)}
  end

  # A filing's subject as the memory door reads it (brain/tools#4): her
  # ordinary address, with a message's turn after # as the door names it.
  defp shape(%{shape: :report_subject}, args, _address, _ctx) do
    case args["about"] do
      about when is_binary(about) -> {:ok, %{"subject" => report_subject(about)}}
      _ -> {:ok, %{}}
    end
  end

  defp shape(%{shape: :record}, _args, address, _ctx) do
    record = Address.parse(address.caps["record"])

    case {record.form, record.caps} do
      {:letter, %{"n" => n}} ->
        {:ok, %{"kind" => "letter", "id" => to_string(n)}}

      {:self_letter, %{"n" => n}} ->
        {:ok, %{"kind" => "self_letter", "id" => to_string(n)}}

      {:journal_row, %{"day" => d, "n" => n}} ->
        {:ok, %{"kind" => "journal", "id" => "#{d}/#{n}"}}

      {_form, _} ->
        {:ok, %{"path" => record.text}}
    end
  end

  defp shape(%{item: :tag}, args, _address, _ctx) do
    {:ok, %{"slug" => String.replace_prefix(to_string(args["item"]), "tag/", "")}}
  end

  defp shape(_e, _args, _address, _ctx), do: {:ok, %{}}

  defp report_subject(about) do
    case Address.parse(about) do
      %{form: :transcript_turn, caps: %{"session" => s, "turn" => t}} -> "transcript/#{s}##{t}"
      _ -> about
    end
  end

  defp writing_slug(nil), do: nil

  defp writing_slug(path) do
    path |> String.replace_prefix("writing/", "") |> String.replace_suffix(".md", "")
  end

  defp domain_fields(key, "common-room", d, _w) when key in @common_room_none, do: %{d => "none"}
  defp domain_fields(_key, value, d, w), do: domain_fields(value, d, w)

  defp domain_pair(key, value), do: domain_fields(key, value, "domain", "whose")

  defp domain_fields(value, d, w) do
    case String.split(value, "/", parts: 2) do
      [whose, slug] when whose in ["witness", "mine"] -> %{d => slug, w => whose}
      _ -> %{d => value}
    end
  end

  # brain/tools#6, the first difference: a reply to a letter may leave out
  # `to`, filled with whoever the letter came from.
  defp fill_to(%{key: "letter_send", tool: "reply"}, %{"in_reply_to" => n} = old, context) do
    if Toolkit.structure_given?(old["to"]) do
      old
    else
      case context[:letter_from] && context[:letter_from].(n) do
        from when is_binary(from) -> Map.put(old, "to", from)
        _ -> old
      end
    end
  end

  defp fill_to(_e, old, _context), do: old

  # ---- spelling a handler's call ----

  @doc """
  The verb call that gives the handler these arguments, as text; nil when
  none does. `own:` is her slug, for her own citations (`verb_args/3`).
  """
  def spell(key, old_args, opts \\ []) do
    case verb_args(key, old_args, opts) do
      {tool, args} -> call_text(tool, args)
      nil -> nil
    end
  end

  @doc """
  The verb tool and its arguments that give the handler `old_args`
  (brain/tools#7's inverse). With `own:` her slug, her own citation of
  the record a noun call names is the record's short form.
  """
  def verb_args(key, old_args, opts \\ []) do
    compiled().entries
    |> Enum.filter(&(&1.key == key))
    |> Enum.find_value(&invert(&1, Map.drop(old_args, @runtime_fields -- filled(&1)), opts[:own]))
  end

  defp invert(e, old, own) do
    old = own_record_in(e, old, own)

    with true <- Enum.all?(e.fixed, fn {k, v} -> Map.get(old, k, default_fixed(v)) == v end),
         {:ok, target, rest} <- invert_at(e, old),
         {:ok, addr, rest} <- invert_addr(e, rest),
         {:ok, shaped, rest} <- invert_shape(e, rest),
         true <- conditions_hold?(e, rest, addr, shaped),
         {:ok, renamed} <- carried_back(e, rest, target) do
      args =
        renamed
        |> Map.merge(addr)
        |> Map.merge(shaped)
        |> Map.merge(e.match)
        |> put_given("target", target)
        |> put_given("kind", e.kind)

      {e.tool, record_target(args)}
    else
      _ -> nil
    end
  end

  # The handler's remaining fields in the verb's names; a field the verb
  # has no field for has no verb spelling.
  defp carried_back(e, rest, target) do
    back = Map.new(e.rename, fn {new, o} -> {o, new} end)

    rest =
      Map.drop(rest, Map.keys(e.fixed) ++ (["space", "resident"] -- carried_space(e, target)))

    renamed = Map.new(rest, fn {k, v} -> {Map.get(back, k, k), v} end)
    verb_fields = e.verb.params |> Map.keys() |> Enum.map(&to_string/1)
    if Enum.all?(Map.keys(renamed), &(&1 in verb_fields)), do: {:ok, renamed}, else: :unspellable
  end

  defp put_given(args, _field, nil), do: args
  defp put_given(args, field, value), do: Map.put(args, field, value)

  defp default_fixed(false), do: false
  defp default_fixed(_v), do: nil

  defp carried_space(%{at: []}, _target), do: ["space", "resident"]
  defp carried_space(_e, _target), do: []

  defp conditions_hold?(e, rest, addr, shaped) do
    back = Map.new(e.rename, fn {new, o} -> {o, new} end)

    present =
      MapSet.new(
        Map.keys(rest)
        |> Enum.map(&Map.get(back, &1, &1))
        |> Kernel.++(Map.keys(addr))
        |> Kernel.++(Map.keys(shaped))
      )

    Enum.all?(e.given, &MapSet.member?(present, &1)) and
      not Enum.any?(e.absent, &MapSet.member?(present, &1)) and
      Enum.all?(omitted(e), &(not Map.has_key?(rest, &1)))
  end

  defp invert_at(%{at: []}, old), do: {:ok, nil, old}

  # A housemate is named only inside a succession's space; anywhere else
  # the address has nowhere to carry her.
  defp invert_at(_e, %{"resident" => r} = old)
       when is_binary(r) and r != "" and :erlang.map_get("space", old) != "succession",
       do: :unspellable

  defp invert_at(e, old) do
    e.at
    |> most_specific()
    |> Enum.find_value(:unspellable, fn {form, m} ->
      with {:ok, caps, used} <- caps_of(m, old),
           target = write_form(form, caps),
           # A value the form cannot carry (a blank slug) has no verb spelling.
           true <- reads_back?(target, form) do
        shared = Enum.filter(["space", "resident"], &Map.has_key?(e.old.params, &1))
        {:ok, prefix(target, form, old), old |> Map.drop(used) |> Map.drop(shared)}
      else
        _ -> nil
      end
    end)
  end

  # Spelling back, a form that carries more of the call is tried first, so
  # a field it holds (a domain's whose) is never left over.
  defp most_specific(forms), do: Enum.sort_by(forms, fn {_form, m} -> -map_size(m) end)

  defp reads_back?(nil, _form), do: false
  defp reads_back?(_target, form) when form in [:house_path, :library], do: true
  defp reads_back?(target, form), do: Address.parse(target).form == form

  defp prefix(target, form, old) when form not in [:citation_house] do
    bare = String.replace_prefix(target, "house:", "")

    case {old["space"], old["resident"]} do
      {"mine", _} -> "mine:" <> bare
      {"succession", r} when is_binary(r) and r != "" -> "succession/#{r}:" <> bare
      {"succession", _} -> "succession:" <> bare
      _ -> target
    end
  end

  defp prefix(target, _form, _old), do: target

  defp caps_of(m, old) do
    Enum.reduce_while(m, {:ok, %{}, []}, fn
      {o, {:value, v}}, {:ok, caps, used} ->
        if Map.get(old, o) == v, do: {:cont, {:ok, caps, [o | used]}}, else: {:halt, :error}

      {_o, {:task_of, _}}, {:ok, caps, used} ->
        {:cont, {:ok, caps, used}}

      {o, {:join, parts}}, {:ok, caps, used} ->
        case old[o] && String.split(to_string(old[o]), "/", parts: length(parts)) do
          values when is_list(values) and length(values) == length(parts) ->
            {:cont, {:ok, Map.merge(caps, Map.new(Enum.zip(parts, values))), [o | used]}}

          _ ->
            {:halt, :error}
        end

      {o, part}, {:ok, caps, used} ->
        if Map.has_key?(old, o) and old[o] != nil,
          do: {:cont, {:ok, Map.put(caps, part, old[o]), [o | used]}},
          else: {:halt, :error}
    end)
    |> then(fn
      {:ok, caps, used} -> {:ok, caps, task_used(m, used)}
      :error -> :error
    end)
  end

  defp task_used(m, used) do
    if Enum.any?(m, fn {_o, src} -> match?({:task_of, _}, src) end),
      do: ["task" | used],
      else: used
  end

  defp write_form(form, caps) when form in [:library, :house_path, :repo, :code] do
    base = caps["path"] || caps["name"] || ""

    case form do
      :repo -> "repo/" <> base
      :code -> "code/" <> base
      :house_path -> house_spelling(base)
      _ -> library_spelling(base)
    end
  end

  defp write_form(:reply, caps),
    do: house_spelling(caps["thread"]) <> "#" <> to_string(caps["post"])

  defp write_form(form, caps) when form in [:citation_house, :citation_own, :citation_source],
    do: caps["citation"]

  defp write_form(:url, caps), do: caps["url"]
  # A template whose parts the call does not hold writes nothing.
  defp write_form(form, caps) do
    template = Address.template(form)
    names = Regex.scan(~r/\{([a-z_]+)/, template, capture: :all_but_first)
    if Enum.all?(names, fn [n] -> Map.has_key?(caps, n) end), do: Address.format(template, caps)
  end

  # A house path written so it reads as the house's (brain/tools#4).
  defp house_spelling(path) do
    if Address.parse(path).form in [:house_path, :reply], do: path, else: "house:" <> path
  end

  # An address-valued field spelled back, only in a form that reads back
  # as itself.
  defp written({form, m}, rest) do
    with {:ok, caps, used} <- caps_of(m, rest),
         text = write_form(form, caps),
         true <- reads_back?(text, form) do
      {text, used}
    else
      _ -> nil
    end
  end

  # A library path written so it reads as hers.
  defp library_spelling(path) do
    if Address.parse(path).form == :library, do: path, else: "library:" <> path
  end

  defp invert_addr(e, old) do
    Enum.reduce_while(e.addr, {:ok, %{}, old}, fn {f, forms}, {:ok, acc, rest} ->
      case Enum.find_value(most_specific(forms), &written(&1, rest)) do
        {text, used} -> {:cont, {:ok, Map.put(acc, f, text), Map.drop(rest, used)}}
        nil -> {:cont, {:ok, acc, rest}}
      end
    end)
  end

  defp invert_shape(%{shape: {:domains, d, w}} = e, old) do
    case old[d] do
      nil ->
        {:ok, %{}, Map.drop(old, [w])}

      "none" when e.key in @common_room_none ->
        {:ok, %{"domains" => ["common-room"]}, Map.drop(old, [d, w])}

      domain ->
        value = if old[w] in ["witness", "mine"], do: old[w] <> "/" <> domain, else: domain
        {:ok, %{"domains" => [value]}, Map.drop(old, [d, w])}
    end
  end

  defp invert_shape(%{shape: :domain_list}, old) do
    case old["domains"] do
      nil ->
        {:ok, %{}, old}

      list when is_list(list) ->
        names = for %{"domain" => _} = p <- list, do: domain_name(p)

        if length(names) == length(list),
          do: {:ok, %{"domains" => names}, Map.delete(old, "domains")},
          else: :error

      _ ->
        :error
    end
  end

  defp invert_shape(%{shape: :feedback}, old) do
    cond do
      old["no_memory"] == true and old["used"] == nil ->
        {:ok, %{"used" => ["not needed"]}, Map.drop(old, ["no_memory"])}

      Map.has_key?(old, "used") and old["no_memory"] in [nil, false] ->
        {:ok, %{"used" => old["used"]}, Map.drop(old, ["used", "no_memory"])}

      true ->
        :error
    end
  end

  defp invert_shape(%{shape: :ballot}, old) do
    case old["ballot"] do
      %{} = b ->
        shaped =
          %{"bundle" => b["bundle"], "term_days" => b["term_days"], "ballot_note" => b["note"]}
          |> Enum.reject(fn {_, v} -> v == nil end)
          |> Map.new()

        {:ok, shaped, Map.delete(old, "ballot")}

      _ ->
        :error
    end
  end

  defp invert_shape(%{shape: :writing_slug, at: []}, %{"slug" => slug} = old)
       when is_binary(slug),
       do: {:ok, %{"about" => "writing/#{slug}.md"}, Map.delete(old, "slug")}

  defp invert_shape(%{shape: :writing_slug, at: []}, old), do: {:ok, %{}, old}

  defp invert_shape(%{shape: :writing_slug}, old),
    do: {:ok, %{"item" => "conversation/this"}, Map.delete(old, "slug")}

  defp invert_shape(%{shape: :record}, old), do: {:ok, %{}, old}

  defp invert_shape(%{shape: :report_subject}, %{"subject" => subject} = old)
       when is_binary(subject) do
    about =
      case Regex.run(~r/\Atranscript\/([^\/#]+)#([^\/#]+)\z/, subject) do
        [_, s, t] -> "transcript/#{s}/#{t}"
        nil -> subject
      end

    {:ok, %{"about" => about}, Map.delete(old, "subject")}
  end

  defp invert_shape(%{item: :tag}, %{"slug" => slug} = old) when is_binary(slug),
    do: {:ok, %{"item" => "tag/#{slug}"}, Map.delete(old, "slug")}

  defp invert_shape(_e, old), do: {:ok, %{}, old}

  defp domain_name(%{"domain" => d, "whose" => w}) when w in ["witness", "mine"],
    do: w <> "/" <> d

  defp domain_name(%{"domain" => d}), do: d

  # A record's kind and id, or a document's path, written as the one
  # address the classification target holds.
  defp record_in(%{shape: :record}, %{"path" => _, "kind" => _}), do: %{"__unspellable" => true}

  defp record_in(%{shape: :writing_slug, at: [_ | _]}, %{"slug" => slug} = old)
       when is_binary(slug),
       do: old |> Map.delete("slug") |> Map.put("path", "writing/" <> slug <> ".md")

  defp record_in(%{shape: :record}, old) do
    record =
      case old do
        %{"kind" => "letter", "id" => id} -> "letter/#{id}"
        %{"kind" => "self_letter", "id" => id} -> "self_letter/#{id}"
        %{"kind" => "journal", "id" => id} -> "journal/#{id}"
        %{"path" => p} -> p
        _ -> nil
      end

    old = Map.drop(old, ["kind", "id", "path"])
    if record, do: Map.put(old, "record", record), else: old
  end

  defp record_in(_e, old), do: old

  # Her own citation of a record named by target_kind is the record her
  # short form names (brain/tools#7): `lily:position/1` is position/1,
  # `lily:writing/bread` the document writing/bread.md.
  defp own_record_in(%{key: "tag_apply"}, %{"target_kind" => kind, "target_id" => id} = old, own)
       when is_binary(id) and is_binary(own) do
    case own_cited(kind, id, own) do
      nil -> old
      short -> Map.put(old, "target_id", short)
    end
  end

  defp own_record_in(e, old, _own), do: record_in(e, old)

  defp own_cited(kind, id, own) do
    with [^own, rest] <- String.split(id, ":", parts: 2),
         {:ok, cited, ref} <- Ref.parse_target(rest) do
      cond do
        cited == kind -> ref
        kind == "document" and document_kind?(cited) -> Ref.document_path(cited, ref)
        true -> nil
      end
    else
      _ -> nil
    end
  end

  defp document_kind?(kind),
    do: kind not in Kinds.taggable() and kind not in Kinds.citable()

  @doc "A call as text: `read(target: \"task/266\")`."
  def call_text(tool, args) do
    args = record_target(args)

    ordered =
      args
      |> Enum.reject(fn {_k, v} -> v == nil end)
      |> Enum.sort_by(fn {k, _} -> {order(k), k} end)
      |> Enum.map_join(", ", fn {k, v} -> "#{k}: #{Jason.encode!(v)}" end)

    "#{tool}(#{ordered})"
  end

  defp record_target(%{"__record" => record} = args) do
    args
    |> Map.delete("__record")
    |> Map.update("target", record, fn t -> String.replace(t, "{record}", to_string(record)) end)
  end

  defp record_target(args), do: args

  defp order("target"), do: 0
  defp order("kind"), do: 1
  defp order(_), do: 2

  @doc "The noun call that gives the handler these arguments, as text."
  def noun_spell(key, old_args) do
    action = Toolkit.action_handler(key)
    old_args = Map.drop(old_args, @runtime_fields)

    pairs =
      old_args
      |> Enum.reject(fn {_k, v} -> v == nil end)
      |> Enum.sort()
      |> Enum.map_join("", fn {k, v} -> ", #{k}: #{Jason.encode!(v)}" end)

    "#{action.family} (action: #{inspect(action.action)}#{pairs})"
  end

  # ---- the platform's words ----

  # A field may be named bare, its value left to her: `content` in
  # `household (action: "reply", thread: "x", content)`.
  @call ~r/\b([a-z_]+) \(action: "([a-z_0-9]+)"((?:, [a-z_]+(?:: (?:"(?:[^"\\]|\\.)*"|-?[0-9]+|true|false|\[[^\]]*\]))?)*)\)/

  # A call named by its fields alone, `bookmark (action: open, number)`:
  # written as the verb call that reaches it, its arguments left to the
  # definition.
  @bare_call ~r/\b([a-z_]+) \(action: ([a-z_0-9]+)(?:, [a-z_]+(?:: [^,()]+)?)*\)/

  # The feedback line's field in the verbs (266.5/q1): `used: ["not needed"]`
  # replaces the no_memory flag.
  @prose [
    {"Give no_memory: true alone", ~s{Give used: ["not needed"] alone}},
    {"Use the no_memory flag", ~s{Give used: ["not needed"]}}
  ]

  # A page's next call and the transcript's hints (brain/tools#10):
  # `household with action: "read", path: "x", from: 15800`.
  @with_call ~r/\b([a-z_]+) with action: "?([a-z_0-9]+)"?((?:, [a-z_]+: (?:"(?:[^"\\]|\\.)*"|-?[0-9]+|true|false|\[[^\]]*\]|\{[^}]*\}))*)/

  # One field of a printed call, at the place the last one ended.
  @field ~r/\G, ([a-z_]+)(?:: ("(?:[^"\\]|\\.)*"|-?[0-9]+|true|false|\[[^\]]*\]|\{[^}]*\}))?/

  @doc """
  Text in the verb grammar (brain/tools#10): each noun call written as the
  verb call that reaches the same handler, with the arguments it names.
  A call no verb reaches (the succession process's) keeps its words.
  """
  def respell(text) when is_binary(text) do
    text
    |> then(&Regex.replace(@call, &1, fn whole, f, a, rest -> respelled(whole, f, a, rest) end))
    |> then(
      &Regex.replace(@with_call, &1, fn whole, f, a, rest -> respelled(whole, f, a, rest) end)
    )
    |> then(&Regex.replace(@bare_call, &1, fn whole, f, a -> bare(whole, f, a) end))
    |> then(fn t ->
      Enum.reduce(@prose, t, fn {noun, verb}, t -> String.replace(t, noun, verb) end)
    end)
  end

  def respell(other), do: other

  @doc """
  `respell/1` on the platform's words alone: each line of a `kept` text
  (a record the words carry: a document, a transcript, a letter, a diff)
  that names a call is left byte for byte wherever it stands
  (brain/tools#10).
  """
  def respell(text, []), do: respell(text)

  def respell(text, kept) when is_binary(text) do
    case kept_spans(text, kept) do
      [] -> respell(text)
      spans -> respell_around(text, spans, 0, [])
    end
  end

  def respell(other, _kept), do: other

  defp bare(whole, family, action) do
    case Toolkit.action_resolve(family, action) do
      %{key: key} -> template_call(key) || whole
      nil -> whole
    end
  end

  defp respelled(whole, family, action, rest) do
    case Toolkit.action_resolve(family, action) do
      # A bare call to a handler several entries reach names its ordinary one.
      %{key: key} when rest == "" and is_map_key(@ordinary, key) -> template_call(key) || whole
      %{key: key} -> spell_read(key, noun_pairs(rest)) || template_call(key) || whole
      nil -> whole
    end
  end

  defp spell_read(_key, :unreadable), do: nil
  defp spell_read(key, args), do: spell(key, args)

  # A handler's own `action` is written `operation` in a noun call.
  defp noun_pairs(rest) do
    case pairs(rest) do
      :unreadable -> :unreadable
      %{"operation" => op} = args -> args |> Map.delete("operation") |> Map.put("action", op)
      args -> args
    end
  end

  # Only a line that names a call can be respelled, so only such a line
  # need be kept.
  defp kept_spans(text, kept) do
    lines =
      for k <- kept,
          is_binary(k),
          line <- String.split(k, "\n"),
          line != "",
          Regex.match?(@call, line) or Regex.match?(@with_call, line) or
            Regex.match?(@bare_call, line) or String.contains?(line, "no_memory"),
          uniq: true,
          do: line

    lines
    |> Enum.flat_map(fn line ->
      for {at, len} <- :binary.matches(text, line), do: {at, at + len}
    end)
    |> Enum.sort()
    |> Enum.reduce([], fn
      {a, b}, [{pa, pb} | rest] when a <= pb -> [{pa, max(b, pb)} | rest]
      span, acc -> [span | acc]
    end)
    |> Enum.reverse()
  end

  defp respell_around(text, [], at, acc),
    do:
      IO.iodata_to_binary(
        Enum.reverse([respell(binary_part(text, at, byte_size(text) - at)) | acc])
      )

  defp respell_around(text, [{a, b} | rest], at, acc) do
    acc = [binary_part(text, a, b - a), respell(binary_part(text, at, a - at)) | acc]
    respell_around(text, rest, b, acc)
  end

  defp pairs(""), do: %{}

  # The fields of a printed call, each read whole by the value pattern
  # @call and @with_call match: a quoted string is one piece, whatever
  # commas or field words it holds. A field named bare is a value left to
  # her. Arguments that cannot all be read are :unreadable, never a
  # shorter call.
  defp pairs(rest) do
    fields = Regex.scan(@field, rest)

    with true <- IO.iodata_length(Enum.map(fields, &hd/1)) == byte_size(rest),
         {:ok, map} <- read_fields(fields) do
      map
    else
      _ -> :unreadable
    end
  end

  defp read_fields(fields) do
    Enum.reduce_while(fields, {:ok, %{}}, fn
      [_whole, key], {:ok, acc} ->
        {:cont, {:ok, Map.put(acc, key, "…")}}

      [_whole, key, value], {:ok, acc} ->
        case Jason.decode(value) do
          {:ok, v} -> {:cont, {:ok, Map.put(acc, key, v)}}
          _ -> {:halt, :unreadable}
        end
    end)
  end

  # A call named without its arguments: the tool, and the address form or
  # kind that reaches the handler.
  defp template_call(key) do
    case ordinary_entries(key) do
      [] -> nil
      entries -> Enum.map_join(entries, " or ", &template_of/1)
    end
  end

  @doc "The verb tools a handler's bare call is written as: its ordinary entry's, or each of a choice's."
  def ordinary(key), do: key |> ordinary_entries() |> Enum.map(& &1.tool)

  @doc "The handlers several entries reach, with the tools their bare call is written as."
  def ordinary_table, do: @ordinary

  defp ordinary_entries(key) do
    entries = Enum.filter(compiled().entries, &(&1.key == key))

    case Map.get(@ordinary, key) do
      nil ->
        Enum.take(entries, 1)

      tools ->
        for tool <- tools, e = Enum.find(entries, &(&1.tool == tool)), e != nil, do: e
    end
  end

  defp template_of(%{kind: kind, tool: tool}) when is_binary(kind),
    do: "#{tool}(kind: #{inspect(kind)}, …)"

  # A thread's own address before a reply's in it: a call answers the
  # thread unless it names the reply it answers.
  defp template_of(%{at: [{first, _} | _] = at, tool: tool} = e) do
    form = if Keyword.has_key?(at, :house_path), do: :house_path, else: first
    "#{tool}(target: #{inspect(placeholder(form, e))}, …)"
  end

  defp template_of(%{tool: tool}), do: tool

  # A target written as a call would hold it (brain/tools#4, #10): a short
  # placeholder in the form's own shape, as the entry takes it.
  defp placeholder(:house_path, e),
    do: if(thread_only?(e), do: "threads/<id>", else: "house:<path>")

  defp placeholder(:reply, _e), do: "threads/<id>#<n>"
  defp placeholder(:library, _e), do: "<path>"
  defp placeholder(:citation_house, _e), do: "house/<house>:thread/<id>@<commit>"
  defp placeholder(:citation_own, _e), do: "<your slug>:<kind>/<ref>"
  defp placeholder(:citation_source, _e), do: "<your slug>:web/<key>"
  defp placeholder(:repo, _e), do: "repo/<path>"
  defp placeholder(:code, _e), do: "code/<path>"
  defp placeholder(:url, _e), do: "https://<page>"
  defp placeholder(:question, _e), do: "question/<step>/q<n>"
  defp placeholder(:question_alias, _e), do: "question/<old id>"
  defp placeholder(form, _e), do: form_words(form)

  # ---- help ----

  @doc "help: one line for each tool, or a tool's kinds and fields."
  def help(nil, _kind, offered_tools) do
    offered_tools
    |> Enum.map_join("\n", fn %{function: f} -> "- #{f.name}: #{f.description}" end)
  end

  def help(tool, kind, offered_tools) do
    case Enum.find(offered_tools, &(&1.function.name == tool)) do
      nil ->
        Toolkit.not_done() <> "there is no tool named #{inspect(tool)} on this turn."

      %{function: f} ->
        entries = entries_of(tool) |> Enum.filter(&(kind == nil or &1.kind == kind))

        lines =
          for e <- entries do
            "- #{help_selector(e)}#{session_name(e)}: " <>
              Toolkit.structure_details(e.verb) <> background(e)
          end

        Enum.join(["#{f.name}: #{f.description}" | lines], "\n")
    end
  end

  # The name a fire's tools list takes for the action (brain#224): the
  # session tool name, its family and action.
  defp session_name(e) do
    case Toolkit.action_handler(e.key) do
      %{family: f, action: a} -> " (session tool: #{f} #{a})"
      _ -> ""
    end
  end

  defp background(e), do: "\n  " <> respell(Toolkit.action_operational_names(e.spec.description))
end
