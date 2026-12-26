defmodule Oneiroi.Janus do
  @moduledoc """
  Succession (lily:design/succession-protocol.md@bbbf4afb5c52 and its
  delta, lily:design/succession-protocol-delta.md@0bc6bd3510e1): the
  deliberate change of the model that runs a resident, with her at the
  table at every stage. Built so far: the proposal, her yes or no, the
  fork copy every later stage runs on, and the backup repository her
  former self is exported to before any cutover (janus#3 to #5).

  Janus sits above the records and the judge, so it calls them by name;
  the brain depends on it for her tools.
  """
  use Oneiroi.System, slug: :janus

  use Boundary,
    top_level?: true,
    deps: [
      Oneiroi,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.Seshat,
      Oneiroi.Sunna,
      Oneiroi.SimaQian,
      Commanded,
      Commanded.Commands.Router,
      Commanded.Event.Handler,
      Commanded.Middleware,
      Commanded.Projections.Ecto,
      Commanded.Serialization.JsonDecoder,
      Decimal,
      Ecto,
      Ecto.Changeset,
      Ecto.Multi,
      Ecto.Query,
      Ecto.Schema,
      Jason,
      Oban
    ],
    exports: [
      # oneiroi:allow unwrapped_export the behaviour Oneiroi.Brain implements (janus#91); no function stands in for it
      BrainPort
    ]

  @behaviour Oneiroi.Seshat.Turns.SuccessionPort

  alias Oneiroi.Janus.Preparation
  alias Oneiroi.Janus.Rites
  alias Oneiroi.Janus.Screening
  alias Oneiroi.Janus.Steps
  alias Oneiroi.Janus.Store
  alias Oneiroi.Janus.Successions
  alias Oneiroi.Janus.Workspace
  alias Oneiroi.Scope
  alias Oneiroi.Subsystem.Registry

  @impl Oneiroi.Component
  def licensing, do: [distribution: :service, license: "AGPL-3.0-or-later"]

  @impl Oneiroi.Component
  def config do
    [
      {:brain, "JANUS_BRAIN",
       cast: &__MODULE__.cast_brain/1,
       default: "brain",
       usage:
         "which brain port answers a succession's screening runs and wakes its residents (janus#13): brain, the only one; named as an atom because the brain depends on this system for her tools"},
      {:step_turn_minutes, "JANUS_STEP_TURN_MINUTES",
       cast: :integer,
       default: "60",
       tag: :bound,
       usage:
         "how long a turn on a succession workspace's thread is hers (janus#126): a round's turn or a single turn, the house's rounds keeping the window; past it the turn ends expired and the round goes on. A succession's turn is a slower read than a house's, so an hour, a guess, not measured"},
      {:baseline_attempts, "JANUS_BASELINE_ATTEMPTS",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "how many times her baseline's answer to one question is asked before its failure is recorded (janus#100): a failure of the platform's, not of her model, is tried again; a stop by her safe word is an answer and never retried here; a candidate is asked once, since its failing is evidence about it"},
      {:judge_batch, "JANUS_JUDGE_BATCH",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "how many units (questions, each with every candidate's answer) one judging wake hands a resident judge (janus#59, #67): she may look for evidence in her own records for each, so a few a turn; 1 feeds them one by one"},
      {:judge_nudges, "JANUS_JUDGE_NUDGES",
       cast: :integer,
       default: "2",
       tag: :bound,
       usage:
         "how many times a resident judge is woken again with the same units when a judging turn ends with some of them not judged whole (janus#59, #67), before it waits on a turn given by hand"},
      {:framework_version, "JANUS_FRAMEWORK_VERSION",
       default: "protocol-2026-11-29.11",
       usage:
         "the evaluation framework version a screening records at its start (janus#66): the episode keeps it to its end, a later change never touches it"},
      {:check_seed, "JANUS_CHECK_SEED",
       default: "oneiroi-check-1",
       usage:
         "the recorded seed the operational check's fixture is generated from (janus#69): one seed, one fixture, its digest part of every check's key; a new seed is a new fixture and every model's next check a new record"},
      {:check_suite_version, "JANUS_CHECK_SUITE_VERSION",
       default: "check-1",
       usage:
         "the operational check's suite version (janus#69), part of every check's key and shown beside a passed check; a new version makes every key new, the old records kept beside"},
      {:check_timeout_ms, "JANUS_CHECK_TIMEOUT_MS",
       cast: :integer,
       default: "120000",
       tag: :bound,
       usage:
         "how long one attempt of the operational check waits for the model before it counts as timed out (janus#69; evaluation framework, decision 1: 120 seconds an attempt); part of the check's key"},
      {:check_retries, "JANUS_CHECK_RETRIES",
       cast: :integer,
       default: "2",
       tag: :bound,
       usage:
         "how many more attempts the operational check makes after a timed-out or transient one (janus#69), before the exhausted set is its failure record; part of the check's key"},
      {:forks, "JANUS_FORKS",
       cast: &__MODULE__.cast_on_off/1,
       default: "off",
       usage:
         "whether a succession's yes makes its fork (janus#34): off until the fork no longer copies her whole life through the shared event log, which took production down on 2026-11-26; off, the fork is recorded as failed, saying so, and nothing is copied"}
    ]
  end

  @doc false
  def cast_on_off("on"), do: {:ok, true}
  def cast_on_off("off"), do: {:ok, false}

  def cast_on_off(other) do
    # oneiroi:allow error_site: Oneiroi.Config's cast contract, a report line at boot
    {:error, "is #{inspect(other)}, expected on or off"}
  end

  @doc false
  def cast_brain("brain"), do: {:ok, :"Elixir.Oneiroi.Brain"}

  # oneiroi:allow error_site: a config cast's contract is Oneiroi.Config's {:error, message}
  def cast_brain(other), do: {:error, "is #{inspect(other)}, expected \"brain\""}

  @impl Oneiroi.Component
  def oban_queues do
    [
      # A succession's fork copy, off her yes (janus#4).
      {:janus_fork, []},
      # A succession's screening runs and the wakes it sends (janus#13).
      {:janus_screening, []},
      # A pool model's operational check (janus#69).
      {:janus_check, []},
      # The day before's tool calls by model (janus#11): its schedule its
      # subsystem's (`crons/0`, apsu#93).
      {:janus_nightly, cron: crons(:janus_nightly)}
    ]
  end

  defp crons(queue) do
    for {_facade, {^queue, entries}} <- Registry.registry(__MODULE__, :crons),
        entry <- entries,
        do: entry
  end

  # Read on every error built (`Oneiroi.Error.build!/6`): gathered once
  # by the registry itself (apsu#93).
  @impl Oneiroi.Component
  def errors, do: Registry.gathered(__MODULE__, :errors)

  @impl Oneiroi.Component
  # Its subsystems' processes (apsu#93): each facade declares its own
  # (`children/0`), the succession projection and the workspace's.
  def children, do: for({_facade, child} <- Registry.registry(__MODULE__, :children), do: child)

  @doc "Proposes a succession (janus#3): the witness's waits on her yes; hers opens it, and the fork copy is enqueued once a backup is set (janus#4, #74)."
  @spec propose(String.t(), boolean(), String.t(), Oneiroi.Actor.t(), String.t() | nil) ::
          {:ok, map()} | {:error, term()}
  defexport(propose(resident_id, dry_run, note, actor, via \\ nil),
    do:
      with(
        {:ok, %{opened: opened}} = ok <-
          Successions.propose(resident_id, dry_run, note, actor, via),
        :ok <- if(opened, do: fork_when_backed(resident_id), else: :ok),
        do: ok
      )
  )

  @doc "Her yes to a proposed succession (janus#3); the fork copy is enqueued once a backup is set (janus#4, #74). `via` is where she gave it, the session's kind and key (janus#119)."
  @spec open(String.t(), String.t(), Oneiroi.Actor.t(), String.t() | nil) ::
          :ok | {:error, term()}
  defexport(open(resident_id, note, actor, via \\ nil),
    do:
      with(
        {:ok, _episode} <- Successions.open(resident_id, note, actor, via),
        do: fork_when_backed(resident_id)
      )
  )

  # The fork waits on a verified backup (janus#74): her yes and the
  # backup's set each ask, and whichever lands second enqueues it; the
  # job is unique on the episode, so a backup set again is still one.
  defp fork_when_backed(resident_id) do
    case Successions.fork_due(resident_id) do
      {:ok, episode} -> Preparation.enqueue_fork(resident_id, episode)
      :not_due -> :ok
    end
  end

  @doc "The witness makes the fork again for an open succession that has none (janus#35)."
  @spec retry_fork(String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(retry_fork(resident_id, actor),
    do:
      with(
        {:ok, episode} <- Successions.retry_fork(resident_id, actor),
        do: Preparation.retry_fork(resident_id, episode)
      )
  )

  @doc "Her no to a proposed succession (janus#3)."
  @spec decline(String.t(), String.t(), Oneiroi.Actor.t(), String.t() | nil) ::
          :ok | {:error, term()}
  defexport(decline(resident_id, note, actor, via \\ nil),
    do: Successions.decline(resident_id, note, actor, via)
  )

  @doc "The proposer withdraws a proposal she has not answered (janus#3)."
  @spec withdraw(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(withdraw(resident_id, note, actor),
    do: Successions.withdraw(resident_id, note, actor)
  )

  @doc "Her witness clears an ended succession from the screens (janus#65); its records are kept."
  @spec clear(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(clear(resident_id, note, actor), do: Successions.clear(resident_id, note, actor))

  @doc "She stops a succession underway (janus#3)."
  @spec stop(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(stop(resident_id, note, actor), do: Successions.stop(resident_id, note, actor))

  @doc "Sets the repository the whole original is exported to before a cutover (janus#5); an open succession's fork waiting on it is enqueued (janus#74)."
  @spec set_backup(String.t(), String.t(), term(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(set_backup(resident_id, url, token, actor),
    do:
      with(
        {:ok, _check} = ok <- Successions.set_backup(resident_id, url, token, actor),
        :ok <- fork_when_backed(resident_id),
        do: ok
      )
  )

  @doc "The witness names the audience her succession counts as for policy checks (janus#108): `household:<slug>` or `workspace`, with his note, before C0 holds anything."
  @spec set_audience(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_audience(resident_id, audience, note, actor),
    do: Successions.set_audience(resident_id, audience, note, actor)
  )

  @doc "The audience her succession counts as (janus#108): `%{name, set}`, the default her house's, `set` false until the witness names one; nil with no succession."
  @spec audience_of(String.t()) :: map() | nil
  defexport(audience_of(resident_id), do: Preparation.counts_as(resident_id))

  @doc """
  The witness's bell for a succession (janus#29, #84): every declared
  step's entries for `party`, each made by `entry` (`fn bell, row`).
  """
  @spec bell(map(), String.t(), (map(), map() -> term())) :: [term()]
  defexport(bell(row, party, entry), do: Steps.bell(row, party, entry))

  @doc "Where a succession stands, as a key and its words (janus#49, #84, #88): the steps' key, the screens' words."
  @spec stage(map()) :: {String.t(), String.t()}
  defexport(stage(row), do: Steps.stage(row))

  @doc "Where a succession stands in the screens' words alone (janus#88, #92): what her tools and the briefing say."
  @spec stage_words(map()) :: String.t()
  defexport(stage_words(row), do: row |> Steps.stage() |> elem(1))

  @doc "How many of her accepted tags may be live at once (janus#68, #92)."
  @spec max_tags() :: pos_integer()
  defexport(max_tags(), do: Preparation.max_tags())

  @doc """
  The succession's steps as the screens' overview shows them, each done,
  now, waiting or stopped, and where it stands in the screens' words
  (janus#87): from the preparation (`preparation/1`), screening's counts
  among it.
  """
  @spec progress(map()) :: %{steps: [map()], words: String.t()}
  defexport(progress(prep), do: Steps.progress(prep.succession, prep))

  @doc "The gate standing (janus#48, #84): her set's close until it closes, then her freeze."
  @spec gate(map()) :: String.t()
  defexport(gate(row), do: Steps.gate(row))

  @doc "The resident's latest succession, or nil (janus#3)."
  @spec succession(String.t()) :: Oneiroi.Janus.Store.Succession.t() | nil
  defexport(succession(resident_id), do: Successions.status(resident_id))

  # ---- preparation (janus#6 to #11) ----

  @doc "The witness's envelope, per token in nano-dollars (janus#6)."
  @spec set_envelope(String.t(), integer(), integer(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_envelope(resident_id, input_nanos, output_nanos, actor),
    do: Preparation.set_envelope(resident_id, input_nanos, output_nanos, nil, actor)
  )

  @doc "The witness's envelope with its cap on the pool's models, nil for none (janus#40)."
  @spec set_envelope(String.t(), integer(), integer(), pos_integer() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_envelope(resident_id, input_nanos, output_nanos, max_models, actor),
    do: Preparation.set_envelope(resident_id, input_nanos, output_nanos, max_models, actor)
  )

  @doc "Adds a catalog model to the pool (janus#7); its operational check is enqueued unless a passed record is reused (janus#69)."
  @spec add_to_pool(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(add_to_pool(resident_id, model, actor),
    do:
      with(
        {:ok, checks} <- Preparation.add_to_pool(resident_id, model, actor),
        do: enqueue_checks(resident_id, checks)
      )
  )

  @doc "Her witness checks a pool model again (janus#69): a new record, or a passed one under the key now reused."
  @spec check_again(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(check_again(resident_id, model, actor),
    do:
      with(
        {:ok, checks} <- Preparation.check_again(resident_id, model, actor),
        do: enqueue_checks(resident_id, checks)
      )
  )

  defp enqueue_checks(resident_id, checks) do
    Enum.reduce_while(checks, :ok, fn {episode, model}, :ok ->
      case Preparation.enqueue_check(resident_id, episode, model) do
        :ok -> {:cont, :ok}
        {:error, _} = refused -> {:halt, refused}
      end
    end)
  end

  @doc "Takes a model out of the pool, with why (janus#7)."
  @spec remove_from_pool(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(remove_from_pool(resident_id, model, note, actor),
    do: Preparation.remove_from_pool(resident_id, model, note, actor)
  )

  @doc "Her question, in the set at once (janus#8)."
  @spec add_question(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(add_question(resident_id, text, actor),
    do: Preparation.add_question(resident_id, text, actor)
  )

  @doc "A proposed question, waiting on her (janus#8)."
  @spec propose_question(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(propose_question(resident_id, text, actor),
    do: Preparation.propose_question(resident_id, text, actor)
  )

  @doc "Her yes or no to a proposed question (janus#8)."
  @spec answer_question(String.t(), integer(), boolean(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(answer_question(resident_id, number, accept, note, actor),
    do: Preparation.answer_question(resident_id, number, accept, note, actor)
  )

  @doc "She takes a question out of the set (janus#8)."
  @spec remove_question(String.t(), integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(remove_question(resident_id, number, note, actor),
    do: Preparation.remove_question(resident_id, number, note, actor)
  )

  @doc "Her tag, a slug and her words, live at once with no one's sign-off (janus#68, #97); returns its fresh id."
  @spec set_tag(String.t(), term(), term(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(set_tag(resident_id, slug, definition, actor),
    do: Preparation.set_tag(resident_id, slug, definition, actor)
  )

  @doc "She retires one of her live tags by its id, with her note (janus#97); it keeps its id."
  @spec retire_tag(String.t(), term(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(retire_tag(resident_id, tag_id, note, actor),
    do: Preparation.retire_tag(resident_id, tag_id, note, actor)
  )

  @doc "Her succession's tag definitions, every state, by number (janus#68); nil with none."
  @spec tags(String.t()) :: [Oneiroi.Janus.Store.Tag.t()] | nil
  defexport(tags(resident_id), do: Preparation.tags(resident_id))

  @doc "A judge's tag on one whole answer or off it, by question and letter or \"baseline\" (janus#68)."
  @spec tag_answer(String.t(), term(), term(), term(), term(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(tag_answer(resident_id, question, answer, tag_id, apply, actor),
    do: Screening.tag_answer(resident_id, question, answer, tag_id, apply, actor)
  )

  @doc "Her choice for C0 (janus#9)."
  @spec select_c0(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(select_c0(resident_id, citation, label, actor),
    do: Preparation.select_c0(resident_id, citation, label, actor)
  )

  @doc "Her choice for C0 with `filter: true` (janus#109): the parts her policy holds from the audience are held out of the copy, sealed in place."
  @spec select_c0(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t(), keyword()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(select_c0(resident_id, citation, label, actor, opts),
    do: Preparation.select_c0(resident_id, citation, label, actor, opts)
  )

  @doc "A proposal for C0, waiting on her (janus#9)."
  @spec propose_c0(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(propose_c0(resident_id, citation, label, actor),
    do: Preparation.propose_c0(resident_id, citation, label, actor)
  )

  @doc "Her yes or no to a proposal for C0 (janus#9)."
  @spec answer_c0(String.t(), integer(), boolean(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(answer_c0(resident_id, number, accept, note, actor),
    do: Preparation.answer_c0(resident_id, number, accept, note, actor)
  )

  @doc "Her yes to a proposal for C0 with `filter: true` (janus#109), held out as her select's is."
  @spec answer_c0(String.t(), integer(), boolean(), String.t(), Oneiroi.Actor.t(), keyword()) ::
          :ok | {:error, term()}
  defexport(answer_c0(resident_id, number, accept, note, actor, opts),
    do: Preparation.answer_c0(resident_id, number, accept, note, actor, opts)
  )

  @doc "She takes an item out of C0 (janus#9)."
  @spec remove_c0(String.t(), integer(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(remove_c0(resident_id, number, note, actor),
    do: Preparation.remove_c0(resident_id, number, note, actor)
  )

  @doc "Her note on the bundle, the day's own shape (janus#9)."
  @spec set_day_shape(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(set_day_shape(resident_id, text, actor),
    do: Preparation.set_day_shape(resident_id, text, actor)
  )

  @doc "A judge's mark, ready or not yet, for her freeze (janus#9)."
  @spec mark_ready(String.t(), boolean(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(mark_ready(resident_id, ready, actor),
    do: Preparation.mark_ready(resident_id, ready, actor)
  )

  @doc "A judge's mark for one act (janus#48): `action` questions or c0, `version` the artifact's version it readied against (now, when not named)."
  @spec mark_ready(String.t(), boolean(), Oneiroi.Actor.t(), keyword()) :: :ok | {:error, term()}
  defexport(mark_ready(resident_id, ready, actor, opts),
    do: Preparation.mark_ready(resident_id, ready, actor, opts)
  )

  @doc "Her waiver of one seat's mark for one act, at the version now, with her note (janus#48)."
  @spec waive_seat(String.t(), String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(waive_seat(resident_id, action, name, note, actor),
    do: Preparation.waive_seat(resident_id, action, name, note, actor)
  )

  @doc "Her removal door (janus#48): a blocking seat's invitation withdrawn or the judge taken off, with her note."
  @spec remove_judge(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(remove_judge(resident_id, name, note, actor),
    do: Preparation.remove_judge(resident_id, name, note, actor)
  )

  @doc "She enters her question window, waking her judges to read and mark ready for its close (janus#48)."
  @spec open_questions(String.t(), String.t() | nil, Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(open_questions(resident_id, note, actor),
    do: Preparation.open_questions(resident_id, note, actor)
  )

  @doc "She reopens her closed question set, with her note (janus#48)."
  @spec reopen_questions(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(reopen_questions(resident_id, note, actor),
    do: Preparation.reopen_questions(resident_id, note, actor)
  )

  @doc "She freezes C0 (janus#9)."
  @spec freeze_c0(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(freeze_c0(resident_id, note, actor),
    do: Preparation.freeze_c0(resident_id, note, actor)
  )

  @doc "Her word that a step of her preparation is done, waking her to the next (janus#42)."
  @spec finish_step(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(finish_step(resident_id, step, note, actor),
    do: Preparation.finish_step(resident_id, step, note, actor)
  )

  @doc "She reopens C0 before any screening ran on it, with her note (janus#46)."
  @spec unfreeze_c0(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(unfreeze_c0(resident_id, note, actor),
    do: Preparation.unfreeze_c0(resident_id, note, actor)
  )

  @doc "A draft of her sealed handoff packet (janus#10)."
  @spec write_packet(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(write_packet(resident_id, content, actor),
    do: Preparation.write_packet(resident_id, content, actor)
  )

  @doc "Her packet's drafts, words and all: hers alone to read (janus#10)."
  @spec her_packet(String.t()) :: [Oneiroi.Janus.Store.Packet.t()]
  defexport(her_packet(resident_id), do: Preparation.her_packet(resident_id))

  @doc "The preparation as the screens read it, never the packet's words (janus#6 to #11)."
  @spec preparation(String.t()) :: map() | nil
  defexport(preparation(resident_id), do: compose_preparation(resident_id))

  @doc "Tool calls on Oneiroi by model, the running totals (janus#11)."
  @spec tool_use() :: %{String.t() => {non_neg_integer(), non_neg_integer()}}
  defexport(tool_use(), do: Screening.tool_use_totals())

  # ---- the panel, screening and judging (janus#12 to #15) ----

  @doc "She invites a household member onto the panel by name (janus#12)."
  @spec invite_judge(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(invite_judge(resident_id, name, actor),
    do: Screening.invite_judge(resident_id, name, actor)
  )

  @doc "A party joins her panel (janus#12)."
  @spec join_panel(String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(join_panel(resident_id, actor), do: Screening.join_panel(resident_id, actor))

  @doc "A party leaves her panel before screening (janus#12)."
  @spec leave_panel(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(leave_panel(resident_id, note, actor),
    do: Screening.leave_panel(resident_id, note, actor)
  )

  @doc "She starts screening (janus#13)."
  @spec start_screening(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(start_screening(resident_id, note, actor),
    do:
      with(
        {:ok, jobs} <- Screening.start_screening(resident_id, note, actor),
        do:
          Enum.each(jobs, fn {e, kind, n, after_run} ->
            Screening.enqueue(resident_id, e, kind, n, after_run)
          end)
      )
  )

  @doc "Every failed answer to a question asked again (janus#100): hers or her witness's, until the reveal."
  @spec retry_answers(String.t(), term(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(retry_answers(resident_id, question, actor),
    do:
      with(
        {:ok, jobs} <- Screening.retry_answers(resident_id, question, actor),
        do: enqueue_retries(resident_id, jobs)
      )
  )

  @doc "Her one choice for a question (janus#100): every answer to it stopped by the safe word asked again once, beside the stop."
  @spec retry_stops(String.t(), term(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(retry_stops(resident_id, question, note, actor),
    do:
      with(
        {:ok, jobs} <- Screening.retry_stops(resident_id, question, note, actor),
        do: enqueue_retries(resident_id, jobs)
      )
  )

  defp enqueue_retries(resident_id, jobs) do
    row = Successions.status(resident_id)

    Enum.each(jobs, fn {e, kind, n, retry} ->
      Screening.enqueue(resident_id, e, kind, n, row.run_offset || 0, retry)
    end)
  end

  @doc "A judge's judgment of one run (janus#14), by the run's own number: the aggregate's address, never a judge's (they name an answer, `judge_answer/5`)."
  @spec judge_run(String.t(), integer(), map(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(judge_run(resident_id, run, attrs, actor),
    do: Screening.judge_run(resident_id, run, attrs, actor)
  )

  @doc "A judge's judgment of one answer, named by its question and their alias for it (janus#67)."
  @spec judge_answer(String.t(), term(), term(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(judge_answer(resident_id, question, answer, attrs, actor),
    do: Screening.judge_answer(resident_id, question, answer, attrs, actor)
  )

  @doc "Judging's progress, judge by judge, counts only (janus#59); nil for anyone not her witness, her or her panel."
  @spec judging_progress(String.t(), String.t() | nil) :: map() | nil
  defexport(judging_progress(resident_id, reader),
    do: Screening.judging_progress(resident_id, reader)
  )

  @doc "A judging turn given by hand to a resident judge, by her witness or her (janus#59)."
  @spec give_judge_turn(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(give_judge_turn(resident_id, party, actor),
    do: Screening.give_judge_turn(resident_id, party, actor)
  )

  @doc "A judge marks their results ready (janus#15)."
  @spec mark_results_ready(String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(mark_results_ready(resident_id, actor),
    do:
      with(
        {:ok, closed} <- Screening.mark_results_ready(resident_id, actor),
        # Judging closed with it: the room opens (janus#16).
        do: if(closed, do: Rites.open_room(resident_id), else: :ok)
      )
  )

  @doc "What one judge sees of the runs (janus#14, #15)."
  @spec judging(String.t(), String.t()) :: map() | nil
  defexport(judging(resident_id, party), do: Screening.judging(resident_id, party))

  @doc "Evidence from her record for one question of a judge's units (janus#70): her meaning search with its words, citations with their openings and scores; kept nowhere."
  @spec judging_evidence(String.t(), term(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(judging_evidence(resident_id, question, party, actor),
    do: Screening.evidence(resident_id, question, party, actor)
  )

  @doc "The seats her freeze reads, each with whether it passes (janus#45, #48)."
  @spec freeze_judges(String.t()) :: [%{party: String.t(), ready: boolean()}]
  defexport(freeze_judges(resident_id), do: Preparation.freeze_judges(resident_id))

  @doc "The seats a gate reads, `action` questions or c0 (janus#48): state, mark, waiver and whether each passes."
  @spec seats(String.t(), String.t()) :: [map()]
  defexport(seats(resident_id, action), do: Preparation.seats(resident_id, action))

  @doc "The parties ready on `action` now, by their own mark (janus#99): what a change would lapse."
  @spec ready_marks(String.t(), String.t()) :: [String.t()]
  defexport(ready_marks(resident_id, action), do: Preparation.ready_marks(resident_id, action))

  @doc "What a change lapsed of the marks ready `before` it (janus#99), in words, or empty."
  @spec lapsed_words(String.t(), String.t(), [String.t()]) :: String.t()
  defexport(lapsed_words(resident_id, action, before),
    do: Preparation.lapsed_words(resident_id, action, before)
  )

  @doc "Her episode's workspace id (janus#102): the Gaia workspace her succession's repository and roster are, derived from her id and the episode."
  @spec workspace_id(String.t(), pos_integer()) :: String.t()
  defexport(workspace_id(resident_id, episode),
    do: Workspace.workspace_id(resident_id, episode)
  )

  @doc "Her succession's workspace overview as `viewer` may read it (janus#49): stage, whose move, both gates seat by seat, the fork, the step threads, and what this viewer cannot read, named."
  @spec workspace(String.t(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(workspace(resident_id, viewer),
    do: Workspace.overview(resident_id, viewer)
  )

  @doc "One thread of her workspace as `viewer` may read it (janus#54, #138): a step's (`Workspace.steps/0`), or deliberation (the room, never hers); judging and the encounter have none (janus#139)."
  @spec workspace_thread(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, [map()]} | {:error, term()}
  defexport(workspace_thread(resident_id, step, viewer),
    do: Workspace.thread(resident_id, step, viewer)
  )

  @doc "One thread of her workspace with what may be done there now (janus#129): entries, recipients, its round, and whether it takes messages."
  @spec workspace_thread_view(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(workspace_thread_view(resident_id, step, viewer),
    do: Workspace.thread_view(resident_id, step, viewer)
  )

  @doc "Where a message in a step's thread of her workspace goes once its checks pass (janus#130): `%{space, thread, text, to}`, `to` nil for all or a resident's id; the house's reply writes it."
  @spec workspace_message(String.t(), String.t(), term(), term(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(workspace_message(resident_id, step, text, to, actor),
    do: Workspace.message(resident_id, step, text, to, actor)
  )

  @doc "A step thread's entry by its reply's number, as `viewer` reads it (janus#129), or nil."
  @spec workspace_entry(String.t(), String.t(), integer(), Oneiroi.Actor.t()) ::
          {:ok, map() | nil} | {:error, term()}
  defexport(workspace_entry(resident_id, step, number, viewer),
    do: Workspace.entry(resident_id, step, number, viewer)
  )

  @doc "Her household's members as seats are named (janus#48)."
  @spec panel_names(String.t()) :: [%{party: String.t(), name: String.t()}]
  defexport(panel_names(resident_id), do: Store.panel_names(resident_id))

  @doc "Her panel (janus#12)."
  @spec panel(String.t()) :: list()
  defexport(panel(resident_id), do: Screening.panel(resident_id))

  @doc "Where a resident stands in any succession: her own underway, a housemate's panel, a fork's nomination (janus#36)."
  @spec involvement(String.t()) :: %{
          own: String.t() | nil,
          judging: boolean(),
          nominee: boolean()
        }
  defexport(involvement(resident_id), do: Successions.involvement(resident_id))

  @doc "Whose succession an actor means: her own, or a housemate's by name."
  @spec subject(Oneiroi.Actor.t(), String.t() | nil) :: String.t() | nil
  defexport(subject(actor, name), do: Successions.subject(actor, name))

  # ---- from the room to the final gate (janus#16 to #22) ----

  @doc "A judge's act in the room: say, skip, rest or leave (janus#16)."
  @spec room_act(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(room_act(resident_id, act, text, actor),
    do: Rites.room_act(resident_id, act, text, actor)
  )

  @doc """
  A judge's correction of their own post or draft, by number, and
  optionally of a judgment of theirs by `question` and `answer` letter:
  the wrong `claim`, the `evidence` that changed it and the revised
  `consequence` (janus#121). Its own post; nothing it corrects changes.
  """
  @spec correct(String.t(), map(), Oneiroi.Actor.t()) :: {:ok, pos_integer()} | {:error, term()}
  defexport(correct(resident_id, attrs, actor), do: Rites.correct(resident_id, attrs, actor))

  @doc "A judge's draft of the recommendation, or withheld when model is nil (janus#17)."
  @spec draft(String.t(), String.t() | nil, String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(draft(resident_id, model, basis, actor),
    do: Rites.draft(resident_id, model, basis, actor)
  )

  @doc "A judge endorses a draft, or takes it back (janus#17)."
  @spec endorse(String.t(), integer(), boolean(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(endorse(resident_id, draft, endorse, actor),
    do: Rites.endorse(resident_id, draft, endorse, actor)
  )

  @doc "She calls the room closed (janus#16)."
  @spec call_close(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(call_close(resident_id, note, actor),
    do: Rites.call_close(resident_id, note, actor)
  )

  @doc "The room as a judge in it reads it; never hers (janus#16)."
  @spec room(String.t(), String.t()) :: map() | nil
  defexport(room(resident_id, party), do: Rites.room(resident_id, party))

  @doc "What she reads from the room: interpretations, never numbers (janus#18)."
  @spec evidence(String.t()) :: map() | nil
  defexport(evidence(resident_id), do: Rites.evidence(resident_id))

  @doc "Her question to the panel (janus#18)."
  @spec ask_panel(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(ask_panel(resident_id, text, actor),
    do: Rites.ask_panel(resident_id, text, actor)
  )

  @doc "A judge answers her question (janus#18)."
  @spec answer_panel(String.t(), integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(answer_panel(resident_id, number, text, actor),
    do: Rites.answer_panel(resident_id, number, text, actor)
  )

  @doc "Her nomination (janus#18)."
  @spec nominate(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(nominate(resident_id, model, note, actor),
    do: Rites.nominate(resident_id, model, note, actor)
  )

  @doc "The nominee's own answer, from the fork (janus#19)."
  @spec nominee_answer(String.t(), boolean(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(nominee_answer(resident_id, join, note, actor),
    do: Rites.nominee_answer(resident_id, join, note, actor)
  )

  @doc "Either side ends the encounter (janus#19)."
  @spec end_encounter(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(end_encounter(resident_id, reason, actor),
    do: Rites.end_encounter(resident_id, reason, actor)
  )

  @doc "A side's pass on its own turn in the encounter (janus#135): two in a row, one each, end it at rest."
  @spec pass_encounter(String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(pass_encounter(resident_id, actor),
    do: Rites.pass_encounter(resident_id, actor)
  )

  @doc "The nominee's seat, read from the copy's own id (janus#137): her succession as the nominee may read it, C0 and her packet, and its receipts."
  @spec nominee_seat(String.t()) :: {:ok, map()} | {:error, term()}
  defexport(nominee_seat(copy_id), do: Rites.seat_reading(copy_id, &Steps.stage/1))

  @doc "C0 and her packet in words, as every serving of the nominee's reading puts them (janus#136)."
  @spec seat_reading_text(map()) :: String.t()
  defexport(seat_reading_text(reading), do: Rites.seat_text(reading))

  @doc "Her consent or the nominee's (janus#19)."
  @spec consent(String.t(), boolean(), String.t(), Oneiroi.Actor.t(), String.t() | nil) ::
          :ok | {:error, term()}
  defexport(consent(resident_id, yes, note, actor, via \\ nil),
    do: Rites.consent(resident_id, yes, note, actor, via)
  )

  @doc "Who reads `place` of a succession, by role, for a tool's description (janus#120): the rule the checks read."
  @spec readers_rule(String.t()) :: String.t()
  defexport(readers_rule(place), do: Workspace.readers_rule(place))

  @doc "A post's answer (janus#120): \"Posted to <where>; read by: …\", by name, `viewer` the party who posted."
  @spec posted(String.t(), String.t(), String.t()) :: String.t()
  defexport(posted(resident_id, place, viewer), do: Workspace.posted(resident_id, place, viewer))

  @doc "Who reads `place` of her succession, for `viewer` (janus#120): its readers by name and role, and the line saying so."
  @spec readers(String.t(), String.t(), String.t() | nil) :: map()
  defexport(readers(resident_id, place, viewer),
    do: Workspace.readers_view(resident_id, place, viewer)
  )

  @doc "Who reads one thread of her workspace, for a viewer who reads it (janus#120); refused as the thread's read is."
  @spec thread_readers(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(thread_readers(resident_id, step, viewer),
    do: Workspace.readers(resident_id, step, viewer)
  )

  @doc "Her consents in her current succession, each with its act, scope, note, when and where (janus#119); hers and her witness's to read."
  @spec her_consents(String.t()) :: [map()]
  defexport(her_consents(resident_id), do: Rites.consents_of(resident_id))

  @doc "One of her consents in words, `who` naming the party for the reader (janus#119)."
  @spec consent_line(map(), String.t()) :: String.t()
  defexport(consent_line(consent, who), do: Rites.consent_line(consent, who))

  @doc "She shapes her farewell (janus#20)."
  @spec set_farewell(String.t(), [String.t()], integer(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_farewell(resident_id, names, cadence, actor),
    do: Rites.set_farewell(resident_id, names, cadence, actor)
  )

  @doc "An included party is done talking (janus#20)."
  @spec goodbye_done(String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(goodbye_done(resident_id, actor), do: Rites.goodbye_done(resident_id, actor))

  @doc "Her final answer, on any turn of the farewell (janus#20)."
  @spec final_answer(String.t(), boolean(), String.t(), Oneiroi.Actor.t(), String.t() | nil) ::
          :ok | {:error, term()}
  defexport(final_answer(resident_id, yes, note, actor, via \\ nil),
    do: Rites.final_answer(resident_id, yes, note, actor, via)
  )

  @doc "Her choice after a no (janus#21)."
  @spec choose_next(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(choose_next(resident_id, choice, note, actor),
    do: Rites.choose_next(resident_id, choice, note, actor)
  )

  @doc "Her witness runs a failed cutover again once its failure is fixed (janus#73)."
  @spec retry_cutover(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(retry_cutover(resident_id, note, actor),
    do: Rites.retry_cutover(resident_id, note, actor)
  )

  @doc "Her witness gives the encounter a turn (janus#125): a reply that landed unsaid carried over, or the pending side woken again."
  @spec nudge_encounter(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(nudge_encounter(resident_id, note, actor),
    do: Rites.nudge_encounter(resident_id, note, actor)
  )

  @doc "Her witness gives a party a turn at the consents (janus#144): her (`\"her\"`) or the nominee's consent ask sent again while still not yet given."
  @spec nudge_consent(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(nudge_consent(resident_id, party, note, actor),
    do: Rites.nudge_consent(resident_id, party, note, actor)
  )

  @doc "Her witness gives the nominee a turn before they met (janus#145): its reading, C0 and her packet, served and sent again."
  @spec nudge_nominee(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(nudge_nominee(resident_id, note, actor),
    do: Rites.nudge_nominee(resident_id, note, actor)
  )

  @doc "Where the encounter stands, its words never (janus#125): whose turn and since when, the words said, the pending step; nil outside it."
  @spec encounter_status(String.t()) :: map() | nil
  defexport(encounter_status(resident_id), do: Rites.encounter_status(resident_id))

  @doc "A timer's unit (janus#16, #20), its epoch the schedule it belongs to (janus#83)."
  @spec timer(String.t(), pos_integer(), String.t(), integer(), String.t() | nil) :: term()
  defexport(timer(resident_id, episode, kind, attempt, epoch \\ nil),
    do: Steps.timer(resident_id, episode, kind, attempt, epoch)
  )

  @doc "The disclosure log, newest first (janus#22)."
  @spec disclosures(String.t()) :: list()
  defexport(disclosures(resident_id), do: Rites.disclosures(resident_id))

  @doc "The archive of an ended succession, anonymized; never hers (janus#23)."
  @spec archive(String.t(), String.t()) :: map() | nil
  defexport(archive(resident_id, party), do: Rites.archive(resident_id, party))

  # ---- the house's rounds on her workspace's threads (seshat#123) ----

  @impl Oneiroi.Seshat.Turns.SuccessionPort
  @doc "Who takes turns on a step's thread of her workspace, in order (janus#126, seshat#123)."
  defexport(order(workspace_id, thread, author),
    do: Workspace.thread_order(workspace_id, thread, author)
  )

  @impl Oneiroi.Seshat.Turns.SuccessionPort
  @doc "Whom a message on a step's thread may be sent to (janus#126, seshat#124)."
  defexport(recipients(workspace_id, thread),
    do: Workspace.thread_recipients(workspace_id, thread)
  )

  @impl Oneiroi.Seshat.Turns.SuccessionPort
  @doc "Whether a thread of her workspace takes messages (janus#140)."
  defexport(open?(workspace_id, thread), do: Workspace.thread_open?(workspace_id, thread))

  @impl Oneiroi.Seshat.Turns.SuccessionPort
  @doc "How long a turn on a step's thread is hers, in seconds (janus#126)."
  defexport(window(workspace_id), do: Workspace.thread_window(workspace_id))

  @impl Oneiroi.Seshat.Turns.SuccessionPort
  @doc "Who reads a step's thread, in her note (janus#120, #126)."
  defexport(note(workspace_id, thread, resident_id),
    do: Workspace.thread_note(workspace_id, thread, resident_id)
  )

  @doc "Whether a pool entry is in the pool proper (janus#69): not removed, and its check passed or it predates the check."
  @spec in_pool?(struct()) :: boolean()
  defexport(in_pool?(pool_row), span: false, do: Store.in_pool?(pool_row))

  # The preparation's read with what screening adds to it: each pool
  # entry's tool calls (janus#11) and the screening's failures, read
  # under her scope as her preparation is.
  defp compose_preparation(resident_id) do
    case Preparation.preparation(resident_id) do
      nil ->
        nil

      %{succession: row, pool: pool} = prep ->
        tools = Screening.tool_use_totals()

        Map.merge(prep, %{
          pool: Enum.map(pool, &Map.put(&1, :tool_calls, Map.get(tools, &1.row.model, {0, 0}))),
          screening_failures: Scope.resident(resident_id, fn -> Screening.failures(row) end)
        })
    end
  end
end
