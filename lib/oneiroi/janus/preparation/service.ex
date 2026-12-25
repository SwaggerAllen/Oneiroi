defmodule Oneiroi.Janus.Preparation.Service do
  @moduledoc """
  The preparation's command edge and reads (janus#6 to #11, #42 to #48,
  #68, #69, #97, #99, #103): the envelope, the pool and its operational
  checks, her questions and tags, C0 and its freeze, the ready marks and
  her doors, the packet, and the preparation as the screens read it.
  Each command is dispatched with the judges whose marks it lapsed asked
  again; what a call brings with it once it succeeds is the steps'.
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Janus.BrainPort
  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Preparation.C0
  alias Oneiroi.Janus.Preparation.Check
  alias Oneiroi.Janus.Preparation.Promotion
  alias Oneiroi.Janus.Preparation.Readiness
  alias Oneiroi.Janus.Preparation.Rules
  alias Oneiroi.Janus.Steps
  alias Oneiroi.Janus.Store
  alias Oneiroi.Nisaba
  alias Oneiroi.Scope
  alias Oneiroi.Seshat

  @actor Actor.new(:job, "janus")

  # ---- preparation (janus#6 to #10) ----

  @doc "The witness's envelope, per token in nano-dollars ($5 a million is 5,000)."
  @spec set_envelope(String.t(), integer(), integer(), pos_integer() | nil, Actor.t()) ::
          :ok | {:error, term()}
  def set_envelope(resident_id, input_nanos, output_nanos, max_models, actor) do
    with :ok <-
           done(%Commands.SetEnvelope{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             input_nanos: input_nanos,
             output_nanos: output_nanos,
             max_models: max_models
           }) do
      # Stated or restated with the fork made, it wakes her to pick
      # inside it; stated first, the fork's record does (janus#37).
      _ = wake(resident_id, :pick)
      :ok
    end
  end

  @doc """
  Adds a model of the catalog to the pool, priced as the catalog lists
  it, with its operational check (janus#69): a passed record under the
  key now is reused and the model is in at once; otherwise the add
  records the check as running. Returns the checks to run,
  `{episode, model}` each, for the export to enqueue
  (`CheckWorker` calls this module, so enqueuing here would be a cycle).
  """
  @spec add_to_pool(String.t(), String.t(), Actor.t()) ::
          {:ok, [{pos_integer(), String.t()}]} | {:error, term()}
  def add_to_pool(resident_id, model, actor) do
    model = to_string(model)
    listed = Nisaba.catalog_model(model)
    {key, suite, passed} = check_now(model)

    with {:ok, events} <-
           dispatch(%Commands.AddToPool{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             model: model,
             input_nanos: listed && listed.input_nanos,
             output_nanos: listed && listed.output_nanos,
             tools: listed && listed.tools,
             check_key: key,
             check_suite: suite,
             check_passed: passed
           }),
         do: {:ok, requested(events)}
  end

  @doc """
  Her witness checks a pool model again (janus#69): a fresh record,
  unless a passed one stands under the key now, which is reused. Returns
  the checks to run, as `add_to_pool/3` does.
  """
  @spec check_again(String.t(), String.t(), Actor.t()) ::
          {:ok, [{pos_integer(), String.t()}]} | {:error, term()}
  def check_again(resident_id, model, actor) do
    model = to_string(model)
    {key, suite, passed} = check_now(model)

    with {:ok, events} <-
           dispatch(%Commands.RequestCheck{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             model: model,
             check_key: key,
             check_suite: suite,
             check_passed: passed
           }),
         do: {:ok, requested(events)}
  end

  @doc """
  Runs one requested check (`CheckWorker`'s unit, janus#69) and records
  it on the pool entry that asked. A passed record under the key is
  reused and calls no model. An entry no longer checking (removed, or
  answered by a job before), or a succession gone on, records nothing
  on the stream; the cache keeps the check. A failed check takes the
  model out of the pool (janus#72) and wakes her, once, to say which
  and why, and that she may add another in its place.
  """
  @spec run_check(String.t(), pos_integer(), String.t()) :: :ok | {:error, term()}
  def run_check(resident_id, episode, model) do
    with {:ok, record} <- Check.run(resident_id, model),
         {:ok, events} <-
           dispatch(%Commands.RecordCheck{
             actor: @actor,
             at: Clock.now(),
             id: resident_id,
             episode: episode,
             model: model,
             check_key: record.key_sha256,
             check_suite: record.suite_version,
             result: record.result,
             failure_class: record.failure_class,
             attempts: record.attempts,
             checked_at: record.at
           }),
         do: failed_out(resident_id, events)
  end

  defp failed_out(resident_id, events) do
    case for(%Events.CheckRecorded{result: "failed"} = e <- events, do: e) do
      [e | _] -> wake(resident_id, :check_failed, %{model: e.model, class: e.failure_class})
      [] -> :ok
    end
  end

  # The key under the conditions now, its suite, and a passed record's
  # instant under it, or nil.
  defp check_now(model) do
    conditions = Check.conditions()
    %{sha256: key} = Check.key(model, conditions)
    passed = Check.passed(key)
    {key, conditions.suite_version, passed && passed.at}
  end

  defp requested(events),
    do: for(%Events.CheckRequested{} = e <- events, do: {e.episode, e.model})

  @doc "Takes a model out of the pool, with why."
  @spec remove_from_pool(String.t(), String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def remove_from_pool(resident_id, model, note, actor),
    do:
      done(%Commands.RemoveFromPool{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        model: to_string(model),
        note: note
      })

  @doc "Her question, in the set at once; returns its number."
  @spec add_question(String.t(), String.t(), Actor.t()) :: {:ok, pos_integer()} | {:error, term()}
  def add_question(resident_id, text, actor),
    do:
      numbered(%Commands.AddQuestion{actor: actor, at: Clock.now(), id: resident_id, text: text})

  @doc "A proposed question, waiting on her; returns its number."
  @spec propose_question(String.t(), String.t(), Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  def propose_question(resident_id, text, actor),
    do:
      numbered(%Commands.ProposeQuestion{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        text: text
      })

  @doc "Her yes or no to a proposed question, with why."
  @spec answer_question(String.t(), integer(), boolean(), String.t(), Actor.t()) ::
          :ok | {:error, term()}
  def answer_question(resident_id, number, accept, note, actor),
    do:
      done(%Commands.AnswerQuestion{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        number: number,
        accept: accept == true,
        note: note
      })

  @doc "She takes a question out of the set, with why."
  @spec remove_question(String.t(), integer(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def remove_question(resident_id, number, note, actor),
    do:
      done(%Commands.RemoveQuestion{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        number: number,
        note: note
      })

  # ---- tags, not scales (janus#68) ----

  @doc """
  Her tag, a slug and her words, live at once with no one's sign-off
  (janus#97): its durable id is fresh here (the aggregate stays pure),
  and returned.
  """
  @spec set_tag(String.t(), term(), term(), Actor.t()) :: {:ok, String.t()} | {:error, term()}
  def set_tag(resident_id, slug, definition, actor) do
    tag_id = Ecto.UUID.generate()

    with {:ok, _events} <-
           dispatch(%Commands.SetTag{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             slug: slug,
             definition: definition,
             tag_id: tag_id
           }),
         do: {:ok, tag_id}
  end

  @doc "She retires one of her live tags by its id, with her note (janus#97); it keeps its id."
  @spec retire_tag(String.t(), term(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def retire_tag(resident_id, tag_id, note, actor),
    do:
      done(%Commands.RetireTag{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        tag_id: tag_id,
        note: note
      })

  @doc "An episode's tag definitions, every state, by number (janus#68); nil with no succession."
  @spec tags(String.t()) :: [Store.Tag.t()] | nil
  def tags(resident_id) do
    case status(resident_id) do
      nil -> nil
      row -> Scope.resident(resident_id, fn -> Store.tags(row.episode) end)
    end
  end

  @doc """
  Her choice for C0, in it at once; returns its number. Promoted into
  her succession's workspace as her act (janus#103): a citation that
  resolves for nobody, a record that is no whole file, one her
  repository holds no words of, or one her policy keeps from the roster
  is refused now, by name, and nothing is copied. Copied only once the
  select would land, so a refused select leaves nothing in the
  workspace, and nothing is written there before the fork (janus#39).
  """
  @spec select_c0(String.t(), String.t(), String.t() | nil, Actor.t(), keyword()) ::
          {:ok, pos_integer()} | {:error, term()}
  def select_c0(resident_id, citation, label, actor, opts \\ []) do
    command = %Commands.SelectC0{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      citation: citation,
      label: label
    }

    with :ok <- would(resident_id, command),
         {:ok, copy} <- promote(resident_id, citation, opts),
         do: numbered(%{command | copy: copy})
  end

  @doc "A proposal for C0, waiting on her; returns its number. Refused now when it resolves for nobody (janus#103); promoted when she accepts it."
  @spec propose_c0(String.t(), String.t(), String.t() | nil, Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  def propose_c0(resident_id, citation, label, actor) do
    command = %Commands.ProposeC0{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      citation: citation,
      label: label
    }

    with :ok <- would(resident_id, command),
         :ok <- resolves(resident_id, citation),
         do: numbered(command)
  end

  # Whether the act would land on the succession as it stands: the
  # aggregate's own rules, asked of its state, nothing dispatched.
  defp would(resident_id, command) do
    state =
      Commanded.aggregate_state(
        Oneiroi.Commanded,
        :"Elixir.Oneiroi.Janus.Succession",
        "succession-" <> resident_id
      )

    case would_execute(state, command) do
      {:error, _} = refused -> refused
      _events -> :ok
    end
  end

  # The aggregate's own rules for a preparation command (janus#93), asked
  # of its slice: with no succession, refused as the aggregate refuses it.
  defp would_execute(%{current: nil}, %{__struct__: command}),
    do: {:error, Error.new(:janus_no_succession, :janus_would_none, command: inspect(command))}

  defp would_execute(%{current: current}, command), do: Rules.execute(current, command)

  defp promote(resident_id, citation, opts) do
    case status(resident_id) do
      %{episode: episode} -> Promotion.promote(resident_id, episode, citation, opts)
      nil -> {:error, no_succession()}
    end
  end

  defp resolves(resident_id, citation) do
    case status(resident_id) do
      %{episode: episode} -> Promotion.check(resident_id, episode, citation)
      nil -> :ok
    end
  end

  @doc "Her yes or no to a proposal for C0, with why. Her yes promotes it into her workspace as her act (janus#103), refused as her select would be."
  @spec answer_c0(String.t(), integer(), boolean(), String.t(), Actor.t(), keyword()) ::
          :ok | {:error, term()}
  def answer_c0(resident_id, number, accept, note, actor, opts \\ []) do
    command = %Commands.AnswerC0{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      number: number,
      accept: accept == true,
      note: note
    }

    with :ok <- would(resident_id, command),
         {:ok, copy} <- accepted_copy(resident_id, command, opts),
         do: done(%{command | copy: copy})
  end

  defp accepted_copy(_resident_id, %{accept: false}, _opts), do: {:ok, nil}

  defp accepted_copy(resident_id, %{number: number}, opts) do
    with %{episode: episode} <- status(resident_id),
         %{citation: citation} <-
           resident_id
           |> Scope.resident(fn -> Store.items(episode) end)
           |> Enum.find(&(&1.number == number)) do
      Promotion.promote(resident_id, episode, citation, opts)
    else
      _none -> {:ok, nil}
    end
  end

  @doc "She takes an item out of C0, with why."
  @spec remove_c0(String.t(), integer(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def remove_c0(resident_id, number, note, actor),
    do:
      done(%Commands.RemoveC0{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        number: number,
        note: note
      })

  @doc "Her note on the bundle: the day's own shape."
  @spec set_day_shape(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def set_day_shape(resident_id, text, actor),
    do: done(%Commands.SetDayShape{actor: actor, at: Clock.now(), id: resident_id, text: text})

  @doc """
  A judge's own mark (janus#48): ready, or false for not yet, for one act,
  `action` "questions" (her set's close) or "c0" (her freeze, the
  default), against `version` (the artifact's version now when not
  named). The last seat ready wakes her: the act stays hers.
  """
  @spec mark_ready(String.t(), boolean(), Actor.t(), keyword()) :: :ok | {:error, term()}
  def mark_ready(resident_id, ready, actor, opts \\ []) do
    action = Keyword.get(opts, :action) || "c0"
    was = Readiness.all_ready?(resident_id, action)

    with :ok <-
           done(%Commands.MarkReady{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             ready: ready == true,
             action: action,
             version: Keyword.get(opts, :version)
           }) do
      _ = if ready == true, do: wake_if_all_ready(resident_id, action, was)
      :ok
    end
  end

  @doc "Her waiver of one seat's mark for one act, at the version now, with her note (janus#48); the seat is named as the house names it."
  @spec waive_seat(String.t(), String.t(), String.t(), String.t(), Actor.t()) ::
          :ok | {:error, term()}
  def waive_seat(resident_id, action, name, note, actor) do
    was = Readiness.all_ready?(resident_id, action)

    with :ok <- noted(note),
         {:ok, party} <- seat_named(resident_id, name),
         {:ok, witness} <- witness_party(resident_id),
         :ok <-
           done(%Commands.WaiveSeat{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             action: action,
             party: party,
             witness: witness,
             note: note
           }) do
      _ = wake_if_all_ready(resident_id, action, was)
      :ok
    end
  end

  @doc """
  Her removal door (janus#48): a seat that blocks the gate standing open,
  by the name the house uses, its invitation withdrawn or the judge taken
  off her panel, with her note.
  """
  @spec remove_judge(String.t(), String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def remove_judge(resident_id, name, note, actor) do
    gate = Steps.gate(status(resident_id))
    was = Readiness.all_ready?(resident_id, gate)

    with :ok <- noted(note),
         {:ok, party} <- seat_named(resident_id, name),
         {:ok, witness} <- witness_party(resident_id),
         :ok <-
           done(%Commands.RemoveJudge{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             party: party,
             witness: witness,
             note: note
           }) do
      _ = wake_if_all_ready(resident_id, gate, was)
      :ok
    end
  end

  @doc "She enters her question window (janus#48): the set as it stands, every judge on her panel woken to read it and mark ready for its close."
  @spec open_questions(String.t(), String.t() | nil, Actor.t()) :: :ok | {:error, term()}
  def open_questions(resident_id, note, actor) do
    with :ok <-
           done(%Commands.OpenQuestions{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             note: note
           }) do
      ask_ready(resident_id, "questions")
    end
  end

  @doc "She reopens her closed question set (janus#48), with her note: its marks and waivers lapse, and her judges are asked again."
  @spec reopen_questions(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def reopen_questions(resident_id, note, actor) do
    with :ok <- noted(note),
         :ok <-
           done(%Commands.ReopenQuestions{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             note: note
           }) do
      ask_again(resident_id, "questions", note)
    end
  end

  # Her judges in the house asked to read and mark ready for one act
  # (janus#45, #48): her set's close when she opens it; her freeze once
  # her choices for C0 are made.
  defp ask_ready(resident_id, action) do
    judges = Readiness.resident_judges(resident_id, action)
    wake(resident_id, :ask_ready, %{judges: judges, action: action})
  end

  # Asked again once she reopens her set or C0 (janus#46, #48).
  defp ask_again(resident_id, action, note) do
    judges = Readiness.resident_judges(resident_id, action)
    wake(resident_id, :ask_again, %{judges: judges, action: action, note: note})
  end

  @doc "The seats a gate reads (janus#48): `Readiness.seats/2`."
  @spec seats(String.t(), String.t()) :: [map()]
  def seats(resident_id, action), do: Readiness.seats(resident_id, action)

  @doc """
  The parties whose seat passes `action`'s gate now, by their own ready
  mark (janus#99): what a change to her set or C0 would lapse.
  """
  @spec ready_marks(String.t(), String.t()) :: [String.t()]
  def ready_marks(resident_id, action),
    do: for(%{mark: true, party: p} <- seats(resident_id, action), do: p)

  @doc """
  What a change lapsed (janus#99), said after it: of `before`, the
  parties ready on `action` before the change, those whose mark went,
  counted and named, and that each now needs to mark ready again; empty
  when none went.
  """
  @spec lapsed_words(String.t(), String.t(), [String.t()]) :: String.t()
  def lapsed_words(resident_id, action, before) do
    case before -- ready_marks(resident_id, action) do
      [] ->
        ""

      gone ->
        names = Map.new(Store.panel_names(resident_id), &{&1.party, &1.name})
        who = Enum.map(gone, &(Map.get(names, &1) || party_word(&1)))
        what = if action == "questions", do: "your question set", else: "C0"
        n = length(gone)

        " It changed #{what}, so it lapsed #{n} ready #{if n == 1, do: "mark", else: "marks"}: #{listed(who)} now #{if n == 1, do: "needs", else: "need"} to mark ready again, and #{if n == 1, do: "is", else: "are"} asked to."
    end
  end

  defp party_word("witness:" <> _), do: "your witness"
  defp party_word(party), do: party

  defp listed([one]), do: one
  defp listed(names), do: Enum.join(Enum.drop(names, -1), ", ") <> " and " <> List.last(names)

  @doc "The seats her freeze reads (janus#45, #48): each with whether it passes, by its own mark or her waiver."
  @spec freeze_judges(String.t()) :: [%{party: String.t(), ready: boolean()}]
  def freeze_judges(resident_id),
    do:
      for(
        s <- seats(resident_id, "c0"),
        do: Map.take(s, [:party, :ready, :state, :mark, :waived])
      )

  # Her doors carry her note (janus#48), said before anything is asked.
  defp noted(note) do
    if is_binary(note) and String.trim(note) != "",
      do: :ok,
      else: {:error, Error.new(:janus_text_invalid, :janus_door_note)}
  end

  # A seat by the name the house uses, or its party as given.
  defp seat_named(resident_id, name) do
    cond do
      is_binary(name) and String.match?(name, ~r/\A(resident|witness):/) -> {:ok, name}
      member = member_named(resident_id, name) -> {:ok, "#{member.kind}:#{member.id}"}
      true -> {:error, Error.new(:janus_not_a_member, :janus_seat_unnamed)}
    end
  end

  # The last seat ready wakes her, once (janus#56): only when the gate
  # turns all ready, never again on a mark that leaves it so.
  defp wake_if_all_ready(resident_id, action, was) do
    if not was and Readiness.all_ready?(resident_id, action),
      do: wake(resident_id, :all_ready, %{action: action}),
      else: :ok
  end

  @doc "She freezes C0, with her note."
  @spec freeze_c0(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def freeze_c0(resident_id, note, actor) do
    {bundle, digest} =
      case status(resident_id) do
        nil ->
          {nil, nil}

        row ->
          items = Scope.resident(resident_id, fn -> Store.items(row.episode) end)
          C0.render(resident_id, Enum.filter(items, &(&1.state == "in")), row.day_shape)
      end

    with {:ok, witness} <- witness_party(resident_id),
         :ok <-
           done(%Commands.FreezeC0{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             bundle: bundle,
             digest: digest,
             witness: witness,
             note: note
           }) do
      # C0 as frozen, written into her succession's workspace as her
      # act (janus#103): what the roster reads beside the copies. A
      # failure there is logged; the freeze stands on its own record.
      _ = c0_file(resident_id, bundle, digest)
      # Her freeze opens her packet's sealed turn (janus#44), once: a
      # freeze after an unfreeze (janus#46) opens no second thread.
      _ = wake(resident_id, :c0_frozen)
      _ = wake(resident_id, :prepared)
      :ok
    end
  end

  defp c0_file(resident_id, bundle, digest) when is_binary(bundle) do
    with %{episode: episode} <- status(resident_id),
         ws = Promotion.workspace_id(resident_id, episode),
         %{state: "open"} <- Gaia.workspace(ws),
         {:ok, _} <-
           Seshat.succession_write_c0(Actor.new(:resident, resident_id), ws, bundle, digest) do
      :ok
    else
      {:error, reason} ->
        Logger.warning("janus: C0 not written to the workspace: #{inspect(reason)}")
        :ok

      _no_workspace ->
        :ok
    end
  end

  defp c0_file(_resident_id, _bundle, _digest), do: :ok

  @doc """
  She reopens C0 before any screening ran on it (janus#46), with her
  note: the bundle and the judges' ready marks go, the items stay, and
  her judges in the house are asked to look again.
  """
  @spec unfreeze_c0(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def unfreeze_c0(resident_id, note, actor) do
    with :ok <-
           done(%Commands.UnfreezeC0{actor: actor, at: Clock.now(), id: resident_id, note: note}) do
      ask_again(resident_id, "c0", note)
    end
  end

  @doc "A draft of her sealed handoff packet; returns the draft's number."
  @spec write_packet(String.t(), String.t(), Actor.t()) :: {:ok, pos_integer()} | {:error, term()}
  def write_packet(resident_id, content, actor) do
    command = %Commands.WritePacket{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      content: content
    }

    with {:ok, [%{draft: draft}]} <- dispatch(command), do: {:ok, draft}
  end

  @doc """
  Her word that a step of her preparation is done for now (janus#42):
  `"pool"` wakes her to write her questions, `"questions"` to choose C0.
  Once a step an episode; a second says so and wakes nobody.
  """
  @spec finish_step(String.t(), String.t(), String.t() | nil, Actor.t()) ::
          :ok | {:error, term()}
  def finish_step(resident_id, step, note, actor) do
    command = %Commands.FinishStep{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      step: step,
      note: note,
      witness: elem(witness_party(resident_id), 1)
    }

    case dispatch(command) do
      {:ok, []} ->
        {:error, Error.new(:janus_already_answered, :janus_step_again, step: step)}

      {:ok, _events} ->
        _ = wake(resident_id, :step_finished, %{step: step})
        _ = if step == "pool", do: wake(resident_id, :prepared)
        if step == "c0", do: ask_ready(resident_id, "c0"), else: :ok

      {:error, _} = refused ->
        refused
    end
  end

  @doc """
  The preparation as the screens read it: the envelope, her pace, the
  pool with each model's monthly estimate and its tool calls on
  Oneiroi, the questions, C0's items, the ready marks, and the packet's
  drafts by number and date. Never the packet's words.
  """
  @spec preparation(String.t()) :: map() | nil
  def preparation(resident_id) do
    case status(resident_id) do
      nil ->
        nil

      row ->
        pace = Nisaba.pace(resident_id)
        current = current_model(resident_id, pace)

        Scope.resident(resident_id, fn ->
          %{
            succession: row,
            pace: pace,
            current: current,
            pool:
              Enum.map(Store.pool(row.episode), fn p ->
                %{row: p, monthly_nanos: Nisaba.monthly(pace, p)}
              end),
            questions: Store.questions(row.episode),
            items: Store.items(row.episode),
            marks: Store.marks(row.episode),
            screening: Store.screening_counts(row.episode),
            drafts: Enum.map(Store.packets(row.episode), &%{draft: &1.draft, at: &1.at}),
            tags: Store.tags(row.episode),
            consents: Store.consents(row.episode),
            goodbyes: Store.goodbyes(row.episode)
          }
        end)
    end
  end

  # Her model now, as the catalog prices it, and a month of her pace on
  # it (janus#38): the line the envelope is set against.
  defp current_model(resident_id, pace) do
    with model when is_binary(model) <- brain().succession_model(resident_id),
         %{} = listed <- Nisaba.catalog_model(model) do
      %{
        model: model,
        input_nanos: listed.input_nanos,
        output_nanos: listed.output_nanos,
        monthly_nanos: Nisaba.monthly(pace, listed)
      }
    else
      nil ->
        nil

      model when is_binary(model) ->
        %{model: model, input_nanos: nil, output_nanos: nil, monthly_nanos: nil}
    end
  end

  @doc "Her packet's drafts, newest first, words and all: hers to read, and nobody else's until the nominee's."
  @spec her_packet(String.t()) :: [Store.Packet.t()]
  def her_packet(resident_id) do
    case status(resident_id) do
      nil -> []
      row -> Scope.resident(resident_id, fn -> Store.packets(row.episode) end)
    end
  end

  # The number the command's own event gave; a lapse may ride with it
  # (janus#48).
  defp numbered(command) do
    with {:ok, [%{number: number} | _lapsed]} <- dispatch(command), do: {:ok, number}
  end

  # A member of her household by the name the house uses, or nil.
  defp member_named(resident_id, name) when is_binary(name) do
    case Gaia.resident_household(resident_id) do
      %{id: household} ->
        Enum.find(Gaia.household_members(household), &(&1.name == String.trim(name)))

      _none ->
        nil
    end
  end

  defp member_named(_resident_id, _name), do: nil

  defp witness_party(resident_id), do: Readiness.witness_party(resident_id)

  defp no_succession, do: Error.new(:janus_no_succession, :janus_preparation_none)

  defp brain, do: BrainPort.impl()

  # ---- helpers ----

  defp status(resident_id), do: Store.succession_of(resident_id)

  defp done(command), do: with({:ok, _} <- dispatch(command), do: :ok)

  # A service call's dispatch: the judges whose marks it lapsed asked
  # again (janus#48), by the steps' transport.
  defp dispatch(command), do: Steps.dispatch(command)

  # What a call brings with it once it succeeds (janus#76): the wakes the
  # steps declare after `hook`.
  defp wake(resident_id, hook, extra \\ %{}), do: Steps.after_act(resident_id, hook, extra)
end
