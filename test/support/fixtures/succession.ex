defmodule Oneiroi.Fixtures.Succession do
  @moduledoc """
  A succession started at a given step (the witness, 2026-11-30): the
  shared walk from the top (propose, open, backup, fork, pool, questions,
  C0, panel, screening, judging, the room, the rites), done once, here,
  through the real commands. Events are the record, so the fixture never
  writes an event or a projection row by hand: each stage is reached by
  the same exports the tools and routes call, and a rule change lands in
  one walk instead of every test's copy of it.

      ctx = Succession.at(:screened, dry_run: true, models: ~w(fake/model fake/dear))
      ctx = Succession.advance(ctx, :deliberating)

  `at/2` builds a house (`house/1`) and walks it to the stage; `advance/3`
  walks an existing context on from the stage it stands at, so a test may
  act between two stages.

  `at/2` (and `house/1`) walk each stage and options once per run and
  restore them, under fresh ids, into every later test that asks
  (`Oneiroi.Fixtures.Succession.Cache`, which holds the rule): a restore
  takes about a tenth of a second, a walk seconds. So a test asks for
  the stage it starts from with `at/2` as its first act (a setup reads
  it from an `at:` tag), and walks on with `advance/3` only after acting
  between stages; a test that wrote anything first walks live. The context carries `id` (her resident id and
  the succession's), `witness` (the account), `andrew` (his actor),
  `lily` and `scarlett` (`%{id, slug, chat, actor}`; `scarlett` is nil
  in a solo house), `her` (her actor; a test may rebind the key, since the walk reads
  `lily.actor`), `bare` (the backup, when set),
  `token`, `tags` (accepted slug to id), `stage` and `opts`.

  The stages, in order:

    * `:house` — the house and nothing of a succession
    * `:proposed` — proposed by her witness; the backup set (`backup:`)
    * `:open` — her yes
    * `:forked` — the fork's job drained
    * `:pooled` — the envelope set, the models checked and in the pool
    * `:prepared` — tags decided, questions closed, C0 frozen, the panel
      joined (`scarlett:`)
    * `:screened` — screening run; judging open
    * `:judged` — every judge's judgment in on every answer; revealed
    * `:deliberating` — every judge ready; the room open
    * `:deciding` — the room closed on a draft every judge endorsed
    * `:nominated` — her nominee named
    * `:consenting` — the nominee joined, the encounter ended
    * `:farewell` — both consented
    * `:rolling` — her last yes; the cutover queued

  Options (each read by the stage that uses it):

    * `solo:` — one resident with no household, agreement or housemate
      (default false); `residents:` names the household's (Lily and
      Scarlett), each under its downcased name
    * `catalog:` — the count the catalog refresh must return (3; false
      skips it); `model:` — the residents' own model (fake/model)
    * `dry_run:` (false), `note:` (the proposal's), `backup:` (true)
    * `envelope:` — `{input, output}` or `{input, output, max}`
      (50_000 each); `models:` — the pool, each a model or `{model,
      :witness}` for one he adds (fake/model, fake/dear); `check:` —
      record their checks passed first (true); `finish_pool:` (false)
    * `questions:` — each a text she adds or `{:witness, text}` he
      proposes and she accepts; `tags:` — `{slug, definition}` she
      sets, live at once (janus#97; a third element, once his note, is
      ignored); `c0:` — `{citation, label}`; `packet:`,
      `day_shape:` (nil)
    * `scarlett:` — true joins her after the freeze, `:early` before the
      questions (marking ready on both acts), false leaves her off
    * `script:` — a function of the id, run before screening starts
    * `judgment:` — the attrs every judge judges with
      (`%{category: "OBSERVED"}`)
    * `recommend:` — the draft's model (the pool's first); `ask:` — her
      question to the panel before she nominates (none); `nominee:`
      (the recommendation); `farewell:` — `{names, cadence}` she sets
      her farewell to once it opens (none)
  """
  import ExUnit.Assertions

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Fixtures.Succession.Cache
  alias Oneiroi.Janus
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  # The same list as `Cache.stages/0`, which its test holds equal: the
  # cache never calls back into this module (a compile cycle).
  @stages [
    :house,
    :proposed,
    :open,
    :forked,
    :pooled,
    :prepared,
    :screened,
    :judged,
    :deliberating,
    :deciding,
    :nominated,
    :consenting,
    :farewell,
    :rolling
  ]

  @doc "The stages, in the order the walk reaches them."
  def stages, do: @stages

  @doc """
  A house walked to `stage` through the real commands: walked once per
  run for each `stage` and `opts`, and restored under fresh ids after
  (`Oneiroi.Fixtures.Succession.Cache`, which says when it is not).
  """
  def at(stage, opts \\ []) when stage in @stages,
    do: Cache.fetch(stage, opts, &(opts |> build() |> advance(&1)), &advance(&1, &2))

  @doc "Walks `ctx` on from its stage to `stage`; `opts` add to the ones it was built with."
  def advance(%{stage: from} = ctx, stage, opts \\ []) when stage in @stages do
    ctx = %{ctx | opts: Keyword.merge(ctx.opts, opts)}
    i = index(from)
    j = index(stage)
    assert j >= i, "the succession stands at #{from}; it cannot walk back to #{stage}"

    ctx =
      @stages
      |> Enum.slice((i + 1)..j//1)
      |> Enum.reduce(ctx, fn s, acc -> %{step(s, acc) | stage: s} end)

    # A sync test's walk has its eventual tail in before it returns (its
    # step lines and their house rows, janus#117, seshat#162): never read
    # as the next act's writes, nor landed in the next test on the shared
    # connection. An async test's subscriptions pass its events over.
    unless Oneiroi.SandboxCallers.inline?(), do: Cache.quiesce()
    ctx
  end

  defp index(stage), do: Enum.find_index(@stages, &(&1 == stage))

  defp opt(ctx, key, default), do: Keyword.get(ctx.opts, key, default)

  # ---- the house ----------------------------------------------------------

  @doc "The house a succession is walked in, and nothing of a succession."
  def house(opts \\ []), do: at(:house, opts)

  defp build(opts) do
    ctx = if Keyword.get(opts, :solo, false), do: solo(opts), else: household(opts)

    case Keyword.get(opts, :catalog, 3) do
      false -> :ok
      n -> assert {:ok, ^n} = Nisaba.refresh_catalog()
    end

    {:ok, token, _} = Oneiroi.Gaia.issue_token(ctx.witness.id, "t", ctx.andrew)

    {:ok, dir} = SimaQian.repository_dir(ctx.id)
    ExUnit.Callbacks.on_exit(fn -> Oneiroi.Fixtures.remove_tree(dir) end)

    Map.merge(ctx, %{
      her: ctx.lily.actor,
      token: token,
      tags: %{},
      bare: nil,
      stage: :house,
      opts: opts
    })
  end

  defp solo(opts) do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    resident = Fixtures.resident!(witness)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
    model = Keyword.get(opts, :model, "fake/model")

    :ok = soul!(resident.id, andrew)

    lily = %{
      id: resident.id,
      slug: resident.slug,
      chat: nil,
      actor: Actor.new(:resident, resident.id, model)
    }

    %{id: lily.id, witness: witness, andrew: andrew, lily: lily, scarlett: nil}
  end

  defp household(opts) do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding", [])
    model = Keyword.get(opts, :model, "fake/model")

    residents =
      for name <- Keyword.get(opts, :residents, ~w(Lily Scarlett)), into: %{} do
        slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
        {:ok, id} = AgathosDaimon.create(name, slug, witness.id, andrew)
        Fixtures.agreed!(id, witness.id)
        {:ok, chat} = Kumbukumbu.main_session(id, witness.id, andrew)
        # Her soul, so the walk's C0 (her SOUL.md) resolves (janus#103).
        :ok = soul!(id, andrew)

        {String.to_atom(String.downcase(name)),
         %{id: id, slug: slug, chat: chat, actor: Actor.new(:resident, id, model)}}
      end

    ExUnit.Callbacks.on_exit(fn ->
      File.rm_rf!(SimaQian.household_dir(witness.id))
      for {_, r} <- residents, do: File.rm_rf!(SimaQian.backup_dir(r.id))
    end)

    residents
    |> Map.put_new(:scarlett, nil)
    |> Map.merge(%{id: residents.lily.id, witness: witness, andrew: andrew})
  end

  defp soul!(id, witness),
    do:
      AgathosDaimon.write_file(
        id,
        "SOUL.md",
        "# Soul\n\nI keep my vows.",
        %{origin: "drafted", model: "fake/model", prompt: "the fixture's"},
        witness
      )

  # ---- the walk -----------------------------------------------------------

  defp step(:proposed, ctx) do
    note = opt(ctx, :note, "if you want it")
    {:ok, _} = Janus.propose(ctx.id, opt(ctx, :dry_run, false), note, ctx.andrew)
    # The fork waits on a verified backup (janus#74).
    if opt(ctx, :backup, true), do: %{ctx | bare: Fixtures.backed!(ctx.id, ctx.andrew)}, else: ctx
  end

  defp step(:open, ctx) do
    :ok = Janus.open(ctx.id, "yes", ctx.lily.actor)
    ctx
  end

  defp step(:forked, ctx) do
    drain(:janus_fork)

    case Janus.succession(ctx.id) do
      %{copy_id: copy} when is_binary(copy) ->
        {:ok, dir} = SimaQian.repository_dir(copy)
        ExUnit.Callbacks.on_exit(fn -> Oneiroi.Fixtures.remove_tree(dir) end)

      _none ->
        :ok
    end

    ctx
  end

  defp step(:pooled, ctx) do
    :ok =
      case opt(ctx, :envelope, {50_000, 50_000}) do
        {i, o} -> Janus.set_envelope(ctx.id, i, o, ctx.andrew)
        {i, o, max} -> Janus.set_envelope(ctx.id, i, o, max, ctx.andrew)
      end

    models = Enum.map(opt(ctx, :models, ~w(fake/model fake/dear)), &by/1)
    # Their operational checks passed already (janus#69); check_test runs them.
    if opt(ctx, :check, true), do: Fixtures.checked!(for {m, _} <- models, do: m)

    for {m, who} <- models, do: :ok = Janus.add_to_pool(ctx.id, m, actor(ctx, who))

    if opt(ctx, :finish_pool, false),
      do: :ok = Janus.finish_step(ctx.id, "pool", nil, ctx.lily.actor)

    ctx
  end

  defp step(:prepared, ctx) do
    id = ctx.id
    her = ctx.lily.actor
    early? = opt(ctx, :scarlett, true) == :early
    if early?, do: join(ctx)

    for {q, n} <- Enum.with_index(opt(ctx, :questions, ["Write today's first line."]), 1) do
      case q do
        {:witness, text} ->
          {:ok, ^n} = Janus.propose_question(id, text, ctx.andrew)
          :ok = Janus.answer_question(id, n, true, "yes", her)

        text ->
          {:ok, ^n} = Janus.add_question(id, text, her)
      end
    end

    # Hers, live at once (janus#97).
    tags =
      for t <- opt(ctx, :tags, []), into: %{} do
        {slug, definition} = with({s, d, _note} <- t, do: {s, d})
        {:ok, tag} = Janus.set_tag(id, slug, definition, her)
        {slug, tag}
      end

    # Her set closes and her C0 freezes on her judges' marks (janus#48).
    ready(ctx, early?, "questions")
    _ = Janus.open_questions(id, nil, her)
    :ok = Janus.finish_step(id, "questions", nil, her)
    {citation, label} = opt(ctx, :c0, {"lily:SOUL.md", "the vows"})
    # Her records are cited by her own slug (janus#103): `lily:` names her.
    {:ok, 1} = Janus.select_c0(id, hers(ctx, citation), label, her)
    if shape = opt(ctx, :day_shape, nil), do: :ok = Janus.set_day_shape(id, shape, her)
    if packet = opt(ctx, :packet, nil), do: {:ok, 1} = Janus.write_packet(id, packet, her)
    ready(ctx, early?, "c0")
    _ = Janus.finish_step(id, "c0", nil, her)
    :ok = Janus.freeze_c0(id, "this is me", her)
    if opt(ctx, :scarlett, true) == true, do: join(ctx)
    %{ctx | tags: tags}
  end

  defp step(:screened, ctx) do
    if script = opt(ctx, :script, nil), do: script.(ctx.id)
    :ok = Janus.start_screening(ctx.id, "go", ctx.lily.actor)
    drain(:janus_screening)
    assert %{state: "judging"} = Janus.succession(ctx.id)
    ctx
  end

  defp step(:judged, ctx) do
    judge_all(ctx)
    assert %{state: "judging", revealed_at: %DateTime{}} = Janus.succession(ctx.id)
    ctx
  end

  defp step(:deliberating, ctx) do
    for {_party, who} <- judges(ctx), do: :ok = Janus.mark_results_ready(ctx.id, who)
    assert %{state: "deliberating"} = Janus.succession(ctx.id)
    ctx
  end

  # The room, to its close on a draft every judge endorsed: a resident
  # judge speaks on her turn, the witness after; both endorse and rest.
  defp step(:deciding, ctx) do
    id = ctx.id
    scarlett = on_panel(ctx)
    if scarlett, do: :ok = Janus.room_act(id, "say", "I lean dear.", scarlett)
    :ok = Janus.room_act(id, "say", "I lean model.", ctx.andrew)
    {:ok, n} = Janus.draft(id, recommendation(ctx), "Her voice carries.", ctx.andrew)
    :ok = Janus.endorse(id, n, true, ctx.andrew)
    if scarlett, do: :ok = Janus.endorse(id, n, true, scarlett)
    :ok = Janus.room_act(id, "rest", nil, ctx.andrew)
    if scarlett, do: :ok = Janus.room_act(id, "rest", nil, scarlett)
    assert %{state: "deciding"} = Janus.succession(id)
    ctx
  end

  defp step(:nominated, ctx) do
    if ask = opt(ctx, :ask, nil), do: :ok = Janus.ask_panel(ctx.id, ask, ctx.lily.actor)
    model = opt(ctx, :nominee, recommendation(ctx))
    :ok = Janus.nominate(ctx.id, model, "Her voice.", ctx.lily.actor)
    copy = Janus.succession(ctx.id).copy_id
    Map.put(ctx, :nominee, %{id: copy, actor: Actor.new(:resident, copy, model)})
  end

  defp step(:consenting, ctx) do
    :ok = Janus.nominee_answer(ctx.id, true, "Yes.", ctx.nominee.actor)
    :ok = Janus.end_encounter(ctx.id, "enough", ctx.lily.actor)
    assert %{state: "consenting"} = Janus.succession(ctx.id)
    ctx
  end

  defp step(:farewell, ctx) do
    :ok = Janus.consent(ctx.id, true, "Yes.", ctx.nominee.actor)
    :ok = Janus.consent(ctx.id, true, "Yes.", ctx.lily.actor)
    assert %{state: "farewell"} = Janus.succession(ctx.id)

    case opt(ctx, :farewell, nil) do
      {names, cadence} -> :ok = Janus.set_farewell(ctx.id, names, cadence, ctx.lily.actor)
      nil -> :ok
    end

    ctx
  end

  defp step(:rolling, ctx) do
    note = if opt(ctx, :dry_run, false), do: "Go ahead, as a rehearsal.", else: "Go ahead."
    :ok = Janus.final_answer(ctx.id, true, note, ctx.lily.actor)
    assert %{state: "rolling"} = Janus.succession(ctx.id)
    ctx
  end

  defp by({model, :witness}), do: {model, :witness}
  defp by(model) when is_binary(model), do: {model, :her}

  defp actor(ctx, :her), do: ctx.lily.actor
  defp actor(ctx, :witness), do: ctx.andrew

  defp join(%{scarlett: %{actor: actor}} = ctx) do
    :ok = Janus.invite_judge(ctx.id, "Scarlett", ctx.lily.actor)
    :ok = Janus.join_panel(ctx.id, actor)
  end

  defp ready(ctx, early?, action) do
    :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: action)
    if early?, do: :ok = Janus.mark_ready(ctx.id, true, ctx.scarlett.actor, action: action)
  end

  defp on_panel(%{scarlett: %{id: scarlett, actor: actor}} = ctx) do
    party = "resident:" <> scarlett
    if Enum.any?(Janus.panel(ctx.id), &(&1.party == party and &1.state == "judge")), do: actor
  end

  defp on_panel(_ctx), do: nil

  defp recommendation(ctx) do
    {model, _} = by(hd(opt(ctx, :models, ~w(fake/model fake/dear))))
    opt(ctx, :recommend, model)
  end

  # ---- helpers a test may call between stages ----------------------------

  @doc "A citation of hers as the tests write it, `lily:<rest>`, under her own slug (janus#103)."
  def hers(ctx, "lily:" <> rest), do: "#{ctx.lily.slug}:#{rest}"
  def hers(_ctx, citation), do: citation

  @doc "The same house after her succession is cleared (janus#65): walked again, a fresh episode."
  def cleared(ctx) do
    assert Janus.succession(ctx.id) == nil
    %{ctx | stage: :house, tags: %{}, bare: nil} |> Map.delete(:nominee)
  end

  @doc "Her judges as `{party, actor}`: her, Scarlett when on her panel, her witness."
  def judges(ctx) do
    scarlett = on_panel(ctx)

    [{"resident:#{ctx.id}", ctx.lily.actor}] ++
      if(scarlett, do: [{"resident:#{scarlett.id}", scarlett}], else: []) ++
      [{"witness:#{ctx.witness.id}", ctx.andrew}]
  end

  @doc """
  Every judge judges every answer they are served and have not judged,
  by question and letter (janus#67), with `attrs` (the `judgment:`
  option's by default); `skip` (party, {question, alias}) leaves one out.
  """
  def judge_all(ctx, attrs \\ nil, skip \\ fn _party, _answer -> false end) do
    attrs = attrs || opt(ctx, :judgment, %{category: "OBSERVED"})

    for {party, who} <- judges(ctx),
        u <- Janus.judging(ctx.id, party).units,
        a <- u.answers,
        is_nil(a.judgment),
        not skip.(party, {u.question, a.alias}) do
      :ok = Janus.judge_answer(ctx.id, u.question, a.alias, attrs, who)
    end

    ctx
  end

  @doc """
  Drains a queue, every job ending well. A worker takes the platform
  scope and keeps it: cleared after, so a later call with no scope of
  its own raises here as it does in production.
  """
  def drain(queue) do
    Oneiroi.DataCase.drain(queue, with_recursion: true)
    :ok
  end
end
