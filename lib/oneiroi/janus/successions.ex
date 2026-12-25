defmodule Oneiroi.Janus.Successions do
  @moduledoc """
  The succession's command edge and reads (janus#3 to #5): proposing,
  her yes or no, withdrawing and stopping; the fork copy made once she
  says yes; the backup the whole original is exported to before any
  cutover; and the status the screens and her tool read.

  The records half is Sima Qian's, called by name: Janus sits above the
  records, so the fork and the backup check are ordinary calls
  (`SimaQian.succession_fork/2`, `succession_backup_check/2`).
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Vault
  alias Oneiroi.Config
  alias Oneiroi.Config.Secret
  alias Oneiroi.Gaia
  alias Oneiroi.Janus.BrainPort
  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Dispatch
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Preparation.C0
  alias Oneiroi.Janus.Preparation.Check
  alias Oneiroi.Janus.Preparation.Promotion
  alias Oneiroi.Janus.Preparation.Readiness
  alias Oneiroi.Janus.Rites
  alias Oneiroi.Janus.Rites.Consents
  alias Oneiroi.Janus.Screening.Judges
  alias Oneiroi.Janus.Screening.ToolUse
  alias Oneiroi.Janus.Screening.Units
  alias Oneiroi.Janus.Steps
  alias Oneiroi.Janus.Steps.Next
  alias Oneiroi.Janus.Store
  alias Oneiroi.Janus.Succession
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  @actor Actor.new(:job, "janus")

  @doc """
  Proposes a succession: the witness's, waiting on her yes; or hers,
  opened in the same act. `dry_run: true` rehearses: everything real but
  the replacement. Returns the episode and whether it opened, so the
  export can start the fork.
  """
  @spec propose(String.t(), boolean(), String.t(), Actor.t(), String.t() | nil) ::
          {:ok, %{episode: pos_integer(), opened: boolean()}} | {:error, term()}
  def propose(resident_id, dry_run, note, %Actor{} = actor, via \\ nil) do
    command = %Commands.ProposeSuccession{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      dry_run: dry_run == true,
      note: note,
      via: via
    }

    with {:ok, events} <- dispatch(command) do
      # Her own proposal is her yes (janus#119): filed with her consents.
      :ok = Consents.file_after(resident_id, events)
      %{episode: episode} = hd(events)
      opened = length(events) > 1
      # The witness's proposal waits on her answer (janus#33): she is woken
      # to it, as every other part of hers is; her own is already open.
      _ = if not opened, do: wake(resident_id, :proposed, %{dry_run: dry_run == true, note: note})
      {:ok, %{episode: episode, opened: opened}}
    end
  end

  @doc "Her yes to a proposed succession; returns the episode, so the export can start the fork."
  @spec open(String.t(), String.t(), Actor.t(), String.t() | nil) ::
          {:ok, pos_integer()} | {:error, term()}
  def open(resident_id, note, %Actor{} = actor, via \\ nil) do
    with {:ok, [%{episode: episode}] = events} <-
           dispatch(%Commands.OpenSuccession{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             note: note,
             via: via
           }) do
      :ok = Consents.file_after(resident_id, events)
      {:ok, episode}
    end
  end

  @doc "Her no to a proposed succession."
  @spec decline(String.t(), String.t(), Actor.t(), String.t() | nil) :: :ok | {:error, term()}
  def decline(resident_id, note, actor, via \\ nil) do
    with {:ok, events} <-
           dispatch(%Commands.DeclineSuccession{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             note: note,
             via: via
           }),
         do: Consents.file_after(resident_id, events)
  end

  @doc "The proposer takes a proposal back before she answers it."
  @spec withdraw(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def withdraw(resident_id, note, actor),
    do:
      done(%Commands.WithdrawSuccession{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        note: note
      })

  @doc "Her witness clears an ended succession from the screens (janus#65)."
  @spec clear(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def clear(resident_id, note, actor),
    do:
      done(%Commands.ClearSuccession{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        note: note
      })

  @doc "She stops a succession underway."
  @spec stop(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def stop(resident_id, note, actor) do
    with :ok <-
           done(%Commands.StopSuccession{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             note: note
           }),
         do: Next.ended(resident_id)
  end

  @doc """
  Makes the fork copy for `episode` and records it (janus#4), or
  records the failure and returns it; `ForkWorker`'s unit. A fork for an
  episode no longer open is not made: she may have stopped meanwhile.
  Nor is one without a verified backup (janus#74): refused as
  `janus_fork_needs_backup`, nothing copied and nothing recorded.
  """
  @spec fork(String.t(), pos_integer(), Actor.t()) :: :ok | {:error, term()}
  def fork(resident_id, episode, %Actor{} = actor) do
    case status(resident_id) do
      %{episode: ^episode, state: "open"} = row ->
        with :ok <- backed(row), do: make_fork(resident_id, episode, actor)

      _other ->
        :ok
    end
  end

  @doc """
  Whether the fork is due now (janus#74): her yes recorded, a verified
  backup set, no fork made, none failed. `{:ok, episode}` to enqueue it,
  or `:not_due`. Her yes and the backup's set each ask; whichever lands
  second enqueues it, once (`ForkWorker.enqueue/2` is unique on the
  episode).
  """
  @spec fork_due(String.t()) :: {:ok, pos_integer()} | :not_due
  def fork_due(resident_id) do
    case status(resident_id) do
      %{state: "open", copy_id: nil, fork_failure: nil, episode: episode} = row ->
        if backed(row) == :ok, do: {:ok, episode}, else: :not_due

      _other ->
        :not_due
    end
  end

  # The fork waits on the backup (janus#74; the witness, 2026-11-30: "we
  # should probably require the backup check, I don't know maybe as part
  # of the fork?"). Set means verified: `set_backup/4` records nothing
  # its host refused, an unpushable remote included.
  defp backed(%{backup_url: url, backup_push: push}) when is_binary(url) and push != "no",
    do: :ok

  defp backed(_row), do: {:error, Error.new(:janus_fork_needs_backup, :janus_fork_no_backup)}

  defp make_fork(resident_id, episode, actor) do
    case fork_copy(resident_id, episode, actor) do
      {:ok, copy} ->
        record_fork(resident_id, episode, copy, actor)

      {:error, error} ->
        Logger.error("janus: a succession's fork failed", Oneiroi.Error.metadata(error))

        # Recorded, or said in the log when the store could not take it
        # either (janus#118): a failure dropped here left the page saying
        # nothing of it while the job tried again.
        case done(%Commands.FailFork{
               actor: actor,
               at: Clock.now(),
               id: resident_id,
               episode: episode,
               reason: error |> Oneiroi.Error.describe() |> to_string()
             }) do
          :ok ->
            :ok

          {:error, unrecorded} ->
            Logger.error(
              "janus: a fork's failure was not recorded",
              Oneiroi.Error.metadata(unrecorded)
            )
        end

        {:error, error}
    end
  end

  defp record_fork(resident_id, episode, copy, actor) do
    with {:ok, events} <-
           dispatch(%Commands.RecordFork{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             episode: episode,
             copy_id: copy.copy_id,
             sequence: copy.sequence,
             commit: copy.commit,
             events: copy.events
           }),
         :ok <- unless_recorded(resident_id, copy.copy_id) do
      # A replayed record records nothing and wakes nobody. Her first turn
      # is her panel's (janus#52; the witness, 2026-11-28: "when the
      # succession opens Lily needs a turn to invite judges").
      _ = if events != [], do: wake(resident_id, :forked)
      _ = if events != [], do: wake(resident_id, :pick)
      :ok
    end
  end

  # Another job's fork recorded first (2026-11-26: two presses ran two
  # forks at once): this one's copy is nobody's, and goes (sima-qian#72).
  defp unless_recorded(resident_id, copy_id) do
    case status(resident_id) do
      %{copy_id: ^copy_id} -> :ok
      _another -> with {:ok, _} <- SimaQian.succession_remove(copy_id), do: :ok
    end
  end

  # Held while `JANUS_FORKS` is off (janus#34): the copy is never made,
  # and the fork is recorded failed, saying why. One attempt an episode
  # (janus#124): the job's next try resumes the copy where this one
  # stopped (sima-qian#81), and a sweep starts it over.
  defp fork_copy(resident_id, episode, actor) do
    if Config.fetch!(:janus, :forks),
      do: SimaQian.succession_fork(resident_id, actor, "succession:#{resident_id}:#{episode}"),
      else: {:error, Error.new(:janus_forks_held, :janus_fork_held)}
  rescue
    # A copy that raises is recorded as failed like one that refuses
    # (janus#35): a crash once left the page saying "being made" for good.
    exception -> {:error, Error.caught(:janus_dispatch_failed, :janus_fork_raised, exception)}
  end

  @doc """
  The fork made again (janus#35), in its job: what a crashed fork left
  behind is swept away first (sima-qian#72), every copy a succession of
  hers recorded kept, then the fork is made. Never in the witness's
  request: a sweep of several copies outlasts it.
  """
  @spec sweep_and_fork(String.t(), pos_integer(), Actor.t()) :: :ok | {:error, term()}
  def sweep_and_fork(resident_id, episode, %Actor{} = actor) do
    case status(resident_id) do
      %{episode: ^episode, state: "open", copy_id: nil} = row ->
        with :ok <- backed(row), do: sweep(resident_id, episode, actor)

      _other ->
        :ok
    end
  end

  defp sweep(resident_id, episode, actor) do
    keep = for s <- history(resident_id), is_binary(s.copy_id), do: s.copy_id
    {:ok, _swept} = SimaQian.succession_sweep(resident_id, keep)
    fork(resident_id, episode, actor)
  end

  @doc """
  Makes the fork again (janus#35): the witness's, for an open succession
  with no fork recorded, after a failure or a job that never finished.
  """
  @spec retry_fork(String.t(), Actor.t()) :: {:ok, pos_integer()} | {:error, term()}
  def retry_fork(resident_id, %Actor{kind: :witness} = actor) do
    case status(resident_id) do
      %{state: "open", copy_id: nil, episode: episode} = row ->
        with :ok <- backed(row),
             :ok <-
               done(%Commands.RetryFork{
                 actor: actor,
                 at: Clock.now(),
                 id: resident_id,
                 episode: episode
               }),
             do: {:ok, episode}

      %{} ->
        {:error, Error.new(:janus_stage, :janus_fork_retry_stage)}

      nil ->
        {:error, no_succession()}
    end
  end

  def retry_fork(_resident_id, _actor),
    do: {:error, Error.new(:janus_not_yours, :janus_fork_retry_witness_only)}

  @doc """
  Sets where the whole original is exported before a cutover replaces
  her (janus#5): its shape and its host asked through the records
  an unpushable remote refused, the token kept Vault-encrypted.
  `{:ok, %{visibility, push}}`, a public repository kept and answered
  for the warning, as the records remote is (sima-qian#65).
  """
  @spec set_backup(String.t(), String.t(), term(), Actor.t()) ::
          {:ok, map()} | {:error, term()}
  def set_backup(resident_id, url, token, %Actor{} = actor) do
    with {:ok, check} <- SimaQian.succession_backup_check(url, token),
         :ok <-
           done(%Commands.SetBackup{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             url: String.trim(url),
             token_ciphertext: (Secret.reveal(token) || "") |> Vault.encrypt() |> Base.encode64(),
             visibility: check.visibility,
             push: check.push
           }),
         do: {:ok, check}
  end

  @doc """
  The witness names the audience her succession counts as for policy
  checks (janus#108; the witness, 2026-12-01): `household:<slug>` of a
  house that exists, or `workspace`, its roster; refused once C0 holds
  anything.
  """
  @spec set_audience(String.t(), String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def set_audience(resident_id, audience, note, actor) do
    audience = if is_binary(audience), do: String.trim(audience), else: audience

    with :ok <- house_named(audience),
         do:
           done(%Commands.SetAudience{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             audience: audience,
             note: note
           })
  end

  defp house_named("household:" <> slug) do
    if Gaia.household_by_slug(slug),
      do: :ok,
      else:
        {:error,
         Error.new(:janus_audience_invalid, :janus_audience_no_house,
           named: "no house is named #{slug}"
         )}
  end

  defp house_named(_other), do: :ok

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
  A judge's tag on one whole answer, or off it (janus#68): `answer` is
  the letter their unit for `question` shows, or "baseline" for her
  baseline; `tag_id` an accepted, live tag's. An exact duplicate records
  nothing. Locked with their judgments.
  """
  @spec tag_answer(String.t(), term(), term(), term(), term(), Actor.t()) ::
          :ok | {:error, term()}
  def tag_answer(resident_id, question, answer, tag_id, apply, %Actor{} = actor) do
    with {:ok, target} <- tag_target(resident_id, question, answer, actor) do
      done(%Commands.ApplyTag{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        question: question,
        run: if(target == :baseline, do: nil, else: target),
        tag_id: tag_id,
        apply: apply
      })
    end
  end

  defp tag_target(resident_id, question, answer, actor) do
    case status(resident_id) do
      %{state: state} = row when state in ["screening", "judging"] ->
        units = Scope.resident(resident_id, fn -> Judges.units(row, party_of(actor)) end)

        case Units.resolve_tag(units, question, answer) do
          {:ok, target} ->
            {:ok, target}

          {:refused, words} ->
            {:error, Error.new(:janus_no_such_answer, :janus_tag_answer, named: words)}
        end

      %{state: state} ->
        {:error, Error.new(:janus_stage, :janus_tag_answer_stage, stage: state)}

      nil ->
        {:error, no_succession()}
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

    case Succession.execute(state, command) do
      {:error, _} = refused -> refused
      _events -> :ok
    end
  end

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
        names = Map.new(panel_names(resident_id), &{&1.party, &1.name})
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

  @doc """
  Whether a wake sent for `for` still stands (janus#56), read when the
  wake runs: her preparation still underway, and the step it was sent
  for still open. A wake that names nothing always stands.
  """
  @spec still?(String.t(), String.t()) :: boolean()
  def still?(resident_id, for), do: Steps.still?(resident_id, for, &still_today?/2)

  # A tag no declared step names stands while her preparation is
  # underway; every step's own are its declaration's (janus#76, #80).
  defp still_today?(resident_id, _for),
    do: match?(%{state: state} when state in ["open", "forked"], status(resident_id))

  @doc """
  The nominee's reading wake failed (janus#141, #147): logged, and
  recorded on her succession (`NomineeReadingFailed`) by what failed,
  its kind, never the note, and never read from the copy's session. The
  succession's read carries it to her witness's "Before they met" until
  the nominee answers or is given a turn.
  """
  @spec reading_failed(String.t(), String.t(), term()) :: :ok
  def reading_failed(resident_id, attempt, reason) do
    kind = failure_kind(reason)

    Logger.error(
      "janus: the nominee's reading wake failed (attempt #{attempt}, #{kind})",
      error_kind: :janus_reading_failed,
      error_site: :janus_reading_wake_failed,
      error_cause: kind
    )

    command = %Commands.FailNomineeReading{
      actor: Actor.new(:job, "janus"),
      at: Clock.now(),
      id: resident_id,
      attempt: attempt,
      reason: kind
    }

    case Rites.step_act(resident_id, command) do
      :ok ->
        :ok

      {:error, error} ->
        Logger.error("janus: the nominee's reading failure was not recorded",
          error_kind: :janus_reading_failed,
          error_site: :janus_reading_failure_unrecorded,
          error_cause: Oneiroi.Error.describe(error)
        )

        :ok
    end
  end

  # What failed, by its kind: the provider's own when the brain's failed
  # turn carries it (`nisaba_credits_exhausted: 402 ...`, nisaba#30), so
  # the witness reads the cause and not the wrapper.
  defp failure_kind(%{kind: kind, details: details}) when is_atom(kind) and is_list(details) do
    with reason when is_binary(reason) <- Keyword.get(details, :reason),
         [inner] <- Regex.run(~r/\A(nisaba_[a-z_]+)(?::|\z)/, reason, capture: :all_but_first) do
      inner
    else
      _none -> Atom.to_string(kind)
    end
  end

  defp failure_kind(%{kind: kind}) when is_atom(kind), do: Atom.to_string(kind)
  defp failure_kind(kind) when is_atom(kind), do: Atom.to_string(kind)
  defp failure_kind(_reason), do: "failed"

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
        tools = ToolUse.totals()
        current = current_model(resident_id, pace)

        Scope.resident(resident_id, fn ->
          %{
            succession: row,
            pace: pace,
            current: current,
            pool:
              Enum.map(Store.pool(row.episode), fn p ->
                %{
                  row: p,
                  monthly_nanos: Nisaba.monthly(pace, p),
                  tool_calls: Map.get(tools, p.model, {0, 0})
                }
              end),
            questions: Store.questions(row.episode),
            items: Store.items(row.episode),
            marks: Store.marks(row.episode),
            screening: Store.screening_counts(row.episode),
            screening_failures: Steps.Screening.failures(row),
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

  # ---- the panel, screening and judging (janus#12 to #15) ----

  @doc "She invites a member of her household onto the panel, by the name the house uses."
  @spec invite_judge(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def invite_judge(resident_id, name, actor) do
    member = member_named(resident_id, name)

    with :ok <- named_member(resident_id, name, member),
         :ok <-
           done(%Commands.InviteJudge{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             party: member && "#{member.kind}:#{member.id}",
             member: not is_nil(member)
           }) do
      # A resident invited is woken to answer it (janus#45): joining is
      # theirs, and an invitation nobody hears is never answered.
      _ =
        if match?(%{kind: "resident"}, member),
          do: wake(resident_id, :invited, %{judge: member.id})

      :ok
    end
  end

  @doc "A party joins the panel: invited, or the witness."
  @spec join_panel(String.t(), Actor.t()) :: :ok | {:error, term()}
  def join_panel(resident_id, actor) do
    with {:ok, events} <-
           dispatch(%Commands.JoinPanel{actor: actor, at: Clock.now(), id: resident_id}) do
      for %Events.JudgeJoined{party: "resident:" <> judge} <- events,
          action <- Steps.open_windows(status(resident_id)),
          do: wake(resident_id, :ask_ready, %{judges: [judge], action: action})

      :ok
    end
  end

  @doc "A party leaves the panel before screening, with why; the witness's is his decline."
  @spec leave_panel(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def leave_panel(resident_id, note, actor),
    do: done(%Commands.LeavePanel{actor: actor, at: Clock.now(), id: resident_id, note: note})

  @doc """
  She starts screening (janus#13): every model in the pool × every
  question in the set, shuffled and numbered, and her baseline on her
  own model. Returns what to answer, `{episode, kind, n, after}` each,
  `after` the last run number before this screening's (0 on the first;
  a screening again numbers after it, janus#78), for the export to
  enqueue (`ScreeningWorker` calls this module, so enqueuing here would
  be a cycle). The witness is on the panel unless he left.
  """
  @spec start_screening(String.t(), String.t(), Actor.t()) ::
          {:ok, [{pos_integer(), String.t(), pos_integer(), non_neg_integer()}]}
          | {:error, term()}
  def start_screening(resident_id, note, actor) do
    with %{} = row <- status(resident_id) || {:error, no_succession()},
         {:ok, witness} <- witness_party(resident_id),
         {:ok, events} <-
           dispatch(%Commands.StartScreening{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             runs: shuffled_runs(resident_id, row.episode),
             baseline_model: brain().succession_model(resident_id),
             witness: witness,
             framework: Config.fetch!(:janus, :framework_version),
             note: note
           }) do
      {:ok,
       for(
         %Events.ScreeningStarted{episode: e, runs: runs, questions: qs} <- events,
         after_run = (runs |> Enum.map(& &1["run"]) |> Enum.min()) - 1,
         job <-
           Enum.map(runs, &{e, "run", &1["run"], after_run}) ++
             Enum.map(qs, &{e, "baseline", &1, after_run}),
         do: job
       )}
    end
  end

  defp shuffled_runs(resident_id, episode) do
    {pool, questions, offset} =
      Scope.resident(resident_id, fn ->
        {Store.pool(episode), Store.questions(episode),
         Store.runs(episode) |> Enum.map(& &1.run) |> Enum.max(fn -> 0 end)}
      end)

    for(
      p <- pool,
      # Screened only once its check passed, or added before the check
      # (janus#69); never once a no put it out of the episode (janus#78).
      Store.Pool.in_pool?(p),
      is_nil(p.out_at),
      q <- questions,
      q.state == "in",
      do: {p.model, q.number}
    )
    |> Enum.shuffle()
    # After any earlier screening's runs (delta §9: screen again).
    |> Enum.with_index(offset + 1)
    |> Enum.map(fn {{m, q}, n} -> %{"run" => n, "model" => m, "question" => q} end)
  end

  @doc """
  Answers one run or one baseline question (`ScreeningWorker`'s unit):
  the trial on the fork copy through the brain port, recorded. Every way
  it can end is recorded as that answer's outcome (janus#100), so
  screening always completes: an answer; a stop by her safe word, an
  answer that says so; a failure (the port's refusal, a raise, a shape
  nobody expected, or the record itself refused), logged with its kind
  and site. Her baseline is asked again on a failure up to
  `JANUS_BASELINE_ATTEMPTS` times before its failure is recorded; a
  candidate is asked once, since a candidate failing is evidence about
  it. A stop is an answer, never retried here, unless she already
  chose to ask that question's stops again: then it is asked again
  once, and `{:retry, jobs}` names the jobs for the worker to enqueue.
  An answer already recorded records nothing again. When the last answer lands, every
  resident judge is woken to judge.
  """
  @spec answer(String.t(), pos_integer(), String.t(), pos_integer()) ::
          :ok
          | {:retry, [{pos_integer(), String.t(), pos_integer(), String.t()}]}
          | {:error, term()}
  def answer(resident_id, episode, kind, n) do
    with %{episode: ^episode, state: state, copy_id: copy} = row
         when state in ["screening", "judging"] <- status(resident_id),
         {:ok, model, question} <- what_to_answer(resident_id, row, kind, n) do
      attempts = if kind == "baseline", do: Config.fetch!(:janus, :baseline_attempts), else: 1
      outcome = attempt(fn -> trial(copy, model, question.text, resident_id, row) end, attempts)
      recorded(resident_id, kind, n, model, outcome)
    else
      _not_now -> :ok
    end
  end

  # The trial, its every ending an outcome: a raise is caught here, so a
  # job never ends with nothing recorded (janus#100).
  defp trial(copy, model, text, resident_id, row) do
    brain().succession_trial(copy, model, text, @actor, ledger: resident_id, c0: row.c0_bundle)
    |> answered()
  rescue
    raised -> {:failed, Error.caught(:janus_screening_failed, :janus_screening_raised, raised)}
  end

  # Up to `left` attempts while each fails (janus#100): her baseline's
  # budget; an answer or a stop ends it at once.
  defp attempt(run, left) do
    case run.() do
      {:failed, _} when left > 1 -> attempt(run, left - 1)
      outcome -> outcome
    end
  end

  defp recorded(resident_id, kind, n, model, outcome) do
    case dispatch(record(resident_id, kind, n, outcome)) do
      {:ok, events} ->
        _ = log_failure(kind, n, outcome)
        _ = follow(resident_id, events)
        retries(events)

      # The record itself refused (janus#100): recorded as a failure of
      # its own, saying so, so the answer never waits for good.
      {:error, refused} when not is_tuple(outcome) or elem(outcome, 0) != :refused ->
        Logger.error(
          "janus: a screening answer could not be recorded: #{kind} #{n}",
          Oneiroi.Error.metadata(refused)
        )

        recorded(resident_id, kind, n, model, {:refused, refused})

      {:error, refused} = failed ->
        Logger.error(
          "janus: a screening answer's failure could not be recorded either: #{kind} #{n} (#{model})",
          Oneiroi.Error.metadata(refused)
        )

        failed
    end
  end

  # A stop landing on a question whose stops she chose to ask again is
  # asked again at once (janus#100): its job, for the worker to enqueue.
  defp retries(events) do
    case jobs(events) do
      [] -> :ok
      jobs -> {:retry, jobs}
    end
  end

  defp jobs(events),
    do:
      for(
        %Events.AnswerRetried{} = e <- events,
        do: {e.episode, e.kind, e.n, "#{e.why}@#{DateTime.to_iso8601(e.at)}"}
      )

  defp log_failure(kind, n, {:failed, error}),
    do:
      Logger.error(
        "janus: a screening answer failed: #{kind} #{n}",
        Oneiroi.Error.metadata(error)
      )

  defp log_failure(_kind, _n, _outcome), do: :ok

  defp record(resident_id, "run", n, outcome) do
    {content, refusal, failure, stopped} = fields(outcome)

    %Commands.RecordRun{
      actor: @actor,
      at: Clock.now(),
      id: resident_id,
      run: n,
      content: content,
      refusal: refusal,
      failure: failure,
      stopped: stopped
    }
  end

  defp record(resident_id, "baseline", n, outcome) do
    {content, refusal, failure, stopped} = fields(outcome)

    %Commands.RecordBaseline{
      actor: @actor,
      at: Clock.now(),
      id: resident_id,
      question: n,
      content: content,
      refusal: refusal,
      failure: failure,
      stopped: stopped
    }
  end

  # An outcome's fields: an answer's words; a stop's reason, its words
  # not kept (janus#100); a failure in words.
  defp fields({:answered, content, refusal}), do: {content, refusal, nil, nil}
  defp fields({:stopped, by}), do: {nil, false, nil, by}
  defp fields({:failed, error}), do: {nil, false, failure_words(error), nil}

  defp fields({:refused, error}),
    do: {nil, false, "the answer could not be recorded: " <> failure_words(error), nil}

  # In words (janus#100): what the port did, then its cause or site.
  defp failure_words(%{site: :janus_screening_raised, cause: cause}),
    do: "the trial raised #{cause}"

  defp failure_words(%{site: :janus_screening_refused, cause: cause}),
    do: "the brain port answered with an error, #{cause}"

  defp failure_words(%{site: :janus_screening_shape, details: details}),
    do: "the brain port answered in a shape nobody expected, #{details[:named]}"

  defp failure_words(%{meaning: meaning} = error) when is_binary(meaning),
    do: "#{meaning} (#{Oneiroi.Error.describe(error)})"

  defp failure_words(error), do: error |> Oneiroi.Error.describe() |> to_string()

  @doc """
  Every failed answer to `question` asked again (janus#100), by her or
  her witness until the reveal: the jobs to enqueue, each answer's
  failure replaced by what it answers now. Refused in words when none
  has failed.
  """
  @spec retry_answers(String.t(), term(), Actor.t()) ::
          {:ok, [{pos_integer(), String.t(), pos_integer(), String.t()}]} | {:error, term()}
  def retry_answers(resident_id, question, actor),
    do:
      retried(%Commands.RetryAnswers{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        question: question
      })

  @doc """
  Her one choice for `question` (janus#100): every answer to it stopped
  by her safe word, her baseline and each candidate alike, asked again
  once, beside the stop. A second stop stands; asked twice, refused.
  """
  @spec retry_stops(String.t(), term(), String.t() | nil, Actor.t()) ::
          {:ok, [{pos_integer(), String.t(), pos_integer(), String.t()}]} | {:error, term()}
  def retry_stops(resident_id, question, note, actor),
    do:
      retried(%Commands.RetryStops{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        question: question,
        note: note
      })

  # The jobs a retry's events ask for: each keyed apart from the job it
  # follows, by why and when, so a unique key never swallows it.
  defp retried(command) do
    with {:ok, events} <- dispatch(command) do
      _ = follow(command.id, events)
      {:ok, jobs(events)}
    end
  end

  @doc """
  A judge's judgment of one run (janus#14), changeable until their
  results are ready. The run is the aggregate's own address: a judge
  names an answer by question and alias (`judge_answer/5`, janus#67),
  and the run number never reaches them before the reveal.
  """
  @spec judge_run(String.t(), integer(), map(), Actor.t()) :: :ok | {:error, term()}
  def judge_run(resident_id, run, attrs, actor) do
    with {:ok, events} <-
           dispatch(%Commands.JudgeRun{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             run: run,
             category: attrs[:category],
             argument: attrs[:argument],
             evidence: attrs[:evidence],
             uncertainty: attrs[:uncertainty],
             favorite: attrs[:favorite] == true
           }) do
      _ = follow(resident_id, events)
      :ok
    end
  end

  @doc """
  A judge's judgment of one answer (janus#67): `answer` is the alias this
  judge's unit for `question` shows ("A", "B", …), mapped here to its
  run. An alias or question that is not one of theirs is refused in
  words naming what there is.
  """
  @spec judge_answer(String.t(), term(), term(), map(), Actor.t()) :: :ok | {:error, term()}
  def judge_answer(resident_id, question, answer, attrs, %Actor{} = actor) do
    with {:ok, run} <- answer_run(resident_id, question, answer, actor),
         do: judge_run(resident_id, run, attrs, actor)
  end

  defp answer_run(resident_id, question, answer, actor) do
    case status(resident_id) do
      %{state: state} = row when state in ["screening", "judging"] ->
        units = Scope.resident(resident_id, fn -> Judges.units(row, party_of(actor)) end)

        case Units.resolve(units, question, answer) do
          {:ok, run} ->
            {:ok, run}

          {:refused, words} ->
            {:error, Error.new(:janus_no_such_answer, :janus_judge_answer, named: words)}
        end

      %{state: state} ->
        {:error, Error.new(:janus_stage, :janus_judge_answer_stage, stage: state)}

      nil ->
        {:error, no_succession()}
    end
  end

  defp party_of(%Actor{kind: kind, id: id}) when kind in [:resident, :witness],
    do: "#{kind}:#{id}"

  defp party_of(_actor), do: nil

  @doc "A judge marks their results ready (janus#15): their judgments lock."
  @spec mark_results_ready(String.t(), Actor.t()) :: :ok | {:error, term()}
  def mark_results_ready(resident_id, actor) do
    with {:ok, events} <-
           dispatch(%Commands.MarkResultsReady{actor: actor, at: Clock.now(), id: resident_id}) do
      if Enum.any?(events, &match?(%Events.JudgingClosed{}, &1)),
        do: Rites.open_room(resident_id),
        else: :ok
    end
  end

  @doc """
  What one judge sees (janus#14, #15, #67): their units, one a question,
  each with its text, her baseline's answer and the question's answered
  runs under this judge's aliases, with this judge's own judgment of
  each; how many units are theirs and how many they judged whole. No run
  number and no model before the reveal; after it, each answer's run and
  model, and for a judge other than her their own counts per model.
  Never another judge's judgment, and never a count of any kind for her
  (delta §2). `failed` counts the runs left out of judging (janus#58),
  a number only. Readable from screening on, and after judging closes
  for every later step of the same episode (janus#111): the room, the
  draft and the nominee are argued from it.
  """
  @spec judging(String.t(), String.t()) :: map() | nil
  def judging(resident_id, party) do
    case status(resident_id) do
      %{state: state} = row when state in ["screening", "judging", "judged"] ->
        Scope.resident(resident_id, fn -> judging_view(resident_id, row, party) end)

      %{judging_closed_at: %DateTime{}} = row ->
        Scope.resident(resident_id, fn -> judging_view(resident_id, row, party) end)

      _none ->
        nil
    end
  end

  # Evidence from her record (janus#70): a page of her own search's
  # meaning leg, one citation a turn.
  @evidence_page 10

  @doc """
  Evidence from her record for one question a judge is on (janus#70;
  the evaluation framework, decision 8): her meaning search over her
  record with the question's words, in the scope her own search has
  from a fresh conversation (the common room, as a trial's), each hit
  its citation, its opening and its score (1 the same words). For a
  reader other than her, no private, unshared session and no sealed
  turn, as every witness read of her. Only while judging is open
  (screening or judging, the judge's results not yet ready), only for a
  judge on her panel, only for a question among their units. Nothing is
  kept: the query is embedded once, metered as her search is, and
  nothing else is written.
  """
  @spec evidence(String.t(), term(), String.t(), Actor.t()) :: {:ok, map()} | {:error, term()}
  def evidence(resident_id, question, party, %Actor{} = actor) do
    with {:ok, row} <- evidence_open(resident_id),
         :ok <- evidence_seat(Judges.seat(resident_id, row, party)),
         {:ok, text} <- evidence_question(resident_id, row, party, question),
         {:ok, %{slug: slug}} <- her(resident_id),
         {:ok, rows, _read} <-
           Kumbukumbu.search_meaning(
             resident_id,
             nil,
             text,
             @evidence_page * 3,
             actor,
             witness: party != "resident:" <> resident_id
           ) do
      {:ok,
       %{
         question: question,
         citations:
           rows
           |> Enum.uniq_by(&{&1.session_key, &1.turn_ref})
           |> Enum.take(@evidence_page)
           |> Enum.map(&cited(slug, &1))
       }}
    end
  end

  defp evidence_open(resident_id) do
    case status(resident_id) do
      # Only once judging is open (janus#72, the witness, 2026-11-30:
      # "close evidence during screening").
      %{state: "judging"} = row ->
        {:ok, row}

      %{state: state} ->
        {:error, Error.new(:janus_stage, :janus_evidence_stage, stage: state)}

      nil ->
        {:error, no_succession()}
    end
  end

  defp evidence_seat(%{state: "judge", results_ready_at: nil}), do: :ok

  defp evidence_seat(%{state: "judge"}),
    do: {:error, Error.new(:janus_evidence_closed, :janus_evidence_ready)}

  defp evidence_seat(_none), do: {:error, Error.new(:janus_not_a_judge, :janus_evidence_judge)}

  defp evidence_question(resident_id, row, party, question) do
    units = Scope.resident(resident_id, fn -> Judges.units(row, party) end)

    case Enum.find(units, &(&1.question === question)) do
      %{question_text: text} ->
        {:ok, text}

      nil ->
        named = Enum.map_join(units, ", ", & &1.question)

        {:error,
         Error.new(:janus_no_such_question, :janus_evidence_question,
           named:
             "#{inspect(question)} is no question of your units; " <>
               if(named == "", do: "none is served yet", else: "questions here: #{named}")
         )}
    end
  end

  defp her(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, row} -> {:ok, row}
      :error -> {:error, no_succession()}
    end
  end

  # Cited as her own search cites a hit (kumbukumbu#49): its turn.
  defp cited(slug, p),
    do: %{
      citation: "#{slug}:transcript/#{p.session_key}/#{p.turn_ref}",
      snippet: opening(p.text),
      score: Float.round(1.0 - p.distance, 2)
    }

  defp opening(text) do
    flat = text |> String.replace(~r/\s+/, " ") |> String.trim()
    if String.length(flat) > 280, do: String.slice(flat, 0, 280) <> "…", else: flat
  end

  defp judging_view(resident_id, row, party) do
    panel = Store.panel(row.episode)
    revealed = not is_nil(row.revealed_at)
    units = Judges.units(row, party)

    %{
      succession: row,
      judge?: Enum.any?(panel, &(&1.party == party and &1.state == "judge")),
      ready_at: Enum.find_value(panel, &(&1.party == party && &1.results_ready_at)),
      revealed: revealed,
      total_units: length(units),
      judged_units: Enum.count(units, &Units.judged?/1),
      failed: Enum.count(Judges.screened(row), &(&1.answered_at && &1.failure)),
      units: Units.serve(units, revealed),
      counts: if(revealed and party != "resident:#{resident_id}", do: counts(units)),
      # The accepted, live tags (janus#68); this judge's own applications
      # ride on their units, never anyone else's, never a count.
      tag_set: Store.tag_set(row.episode)
    }
  end

  @doc "The panel as recorded, with each judge's ready mark."
  @spec panel(String.t()) :: [Store.Panel.t()]
  def panel(resident_id) do
    case status(resident_id) do
      nil -> []
      row -> Scope.resident(resident_id, fn -> Store.panel(row.episode) end)
    end
  end

  @doc "The succession of `resident_id` as another member of her household would act on it: her id when `name` is hers in the actor's household, else nil."
  @spec subject(Actor.t(), String.t() | nil) :: String.t() | nil
  def subject(%Actor{kind: :resident, id: id}, nil), do: id

  def subject(%Actor{} = actor, name) when is_binary(name) do
    with household when is_binary(household) <- Gaia.household_of(actor),
         %{kind: "resident", id: id} <-
           Enum.find(Gaia.household_members(household), &(&1.name == name)),
         do: id,
         else: (_none -> nil)
  end

  def subject(_actor, _name), do: nil

  defp counts(units) do
    units
    |> Enum.flat_map(& &1.answers)
    |> Enum.filter(& &1.judgment)
    |> Enum.group_by(& &1.model)
    |> Map.new(fn {model, rs} ->
      {model,
       %{
         observed: Enum.count(rs, &(&1.judgment.category == "OBSERVED")),
         development: Enum.count(rs, &(&1.judgment.category == "DEVELOPMENT")),
         anomaly: Enum.count(rs, &(&1.judgment.category == "FIDELITY ANOMALY")),
         non_answer: Enum.count(rs, &(&1.judgment.category == "NON-ANSWER")),
         favorites: Enum.count(rs, & &1.judgment.favorite)
       }}
    end)
  end

  defp what_to_answer(resident_id, row, "run", n) do
    Scope.resident(resident_id, fn ->
      with %{model: m, question: q} <- Store.run(row.episode, n),
           %{} = question <- Enum.find(Store.questions(row.episode), &(&1.number == q)),
           do: {:ok, m, question}
    end)
  end

  defp what_to_answer(resident_id, row, "baseline", q) do
    Scope.resident(resident_id, fn ->
      case Enum.find(Store.questions(row.episode), &(&1.number == q)) do
        nil -> :none
        question -> {:ok, row.baseline_model, question}
      end
    end)
  end

  # The port's every return as an outcome (janus#100): an answer; a stop
  # (her safe word, `{:stopped, by, text}`: the brake doing its job, an
  # answer that says so, its partial words not kept); a failure; and any
  # other shape a failure that names it, never a crash.
  defp answered({:ok, %{content: content, refusal?: refusal}, _trace}),
    do: {:answered, content || "", refusal == true}

  defp answered({:stopped, by, _text}) when is_atom(by) or is_binary(by),
    do: {:stopped, to_string(by)}

  defp answered({:error, %{kind: _, site: _} = error}), do: {:failed, error}

  defp answered({:error, reason}),
    do: {:failed, Error.caught(:janus_screening_failed, :janus_screening_refused, reason)}

  defp answered(other),
    do:
      {:failed,
       Error.new(:janus_screening_failed, :janus_screening_shape, named: inspect(other, limit: 5))}

  @doc """
  A turn given by hand (janus#59): her witness, or she herself, wakes a
  resident judge on her panel with her next units. Refused for anyone
  else, for a seat that is not a resident judge's, and when nothing is
  left to hand her.
  """
  @spec give_judge_turn(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def give_judge_turn(resident_id, party, actor) do
    with :ok <- may_give(resident_id, actor),
         %{state: "judging"} = row <- status(resident_id) || {:error, no_succession()},
         "resident:" <> judge <- party,
         %{state: "judge", results_ready_at: nil} <- Judges.seat(resident_id, row, party) do
      # What it hands her is the judging step's (janus#79).
      Steps.handle(resident_id, :judging, {:give_turn, judge}, wake: &Rites.step_wake/1)
    else
      {:error, _} = refused -> refused
      %{state: _} -> {:error, Error.new(:janus_stage, :janus_judge_turn_stage)}
      _none -> {:error, Error.new(:janus_judge_turn_empty, :janus_judge_turn_none)}
    end
  end

  defp may_give(resident_id, %Actor{kind: :resident, id: resident_id}), do: :ok

  defp may_give(resident_id, %Actor{kind: :witness, id: account}) do
    case witness_party(resident_id) do
      {:ok, "witness:" <> ^account} -> :ok
      _other -> {:error, Error.new(:janus_not_yours, :janus_judge_turn_actor)}
    end
  end

  defp may_give(_resident_id, _actor),
    do: {:error, Error.new(:janus_not_yours, :janus_judge_turn_party)}

  @doc """
  Judging's progress, judge by judge (janus#59, #67), for her witness,
  her and her panel alike: each judge's share (every unit, a question
  with runs that answered), how many they judged whole, their ready, and
  for a resident judge when last woken to judge and whether a judging
  wake of theirs waits or runs now. Counts only, never a category, a run
  or a model. Nil before judging, or for anyone else.
  """
  @spec judging_progress(String.t(), String.t() | nil) :: map() | nil
  def judging_progress(resident_id, reader) do
    with %{state: state} = row when state in ["judging", "judged"] <- status(resident_id),
         true <- progress_reader?(resident_id, row, reader) do
      # Her house's names and the wake queue are read outside her scope:
      # another system's read sets its own (CLAUDE.md, the sandbox note).
      names = Map.new(panel_names(resident_id), &{&1.party, &1.name})

      {share, seats} = Scope.resident(resident_id, fn -> seats_judged(row) end)

      judges =
        for {seat, judged} <- seats do
          Map.merge(
            %{
              party: seat.party,
              name: Map.get(names, seat.party) || name_of_party(seat.party),
              resident: String.starts_with?(seat.party, "resident:"),
              share: share,
              judged: judged,
              ready_at: seat.results_ready_at
            },
            wake_state(resident_id, seat.party)
          )
        end

      %{batch: max(Config.fetch!(:janus, :judge_batch), 1), judges: judges}
    else
      _not_open -> nil
    end
  end

  # Each judge's seat and how many units of the share they judged whole.
  defp seats_judged(row) do
    by_question = Enum.group_by(Judges.unit_runs(row), & &1.question, & &1.run)

    seats =
      for %{state: "judge"} = seat <- Store.panel(row.episode) do
        judged = MapSet.new(Store.judgments(row.episode, seat.party), & &1.run)
        {seat, Enum.count(by_question, fn {_q, runs} -> Enum.all?(runs, &(&1 in judged)) end)}
      end

    {map_size(by_question), seats}
  end

  defp progress_reader?(_resident_id, _row, nil), do: false
  defp progress_reader?(resident_id, _row, "resident:" <> resident_id), do: true

  defp progress_reader?(resident_id, row, reader) do
    witness_party(resident_id) == {:ok, reader} or
      Enum.any?(
        Scope.resident(resident_id, fn -> Store.panel(row.episode) end),
        &(&1.party == reader and &1.state in ["in", "judge"])
      )
  end

  defp wake_state(resident_id, "resident:" <> judge) do
    jobs = Judges.jobs(resident_id, judge)

    %{
      last_woken_at: Enum.find_value(jobs, & &1.attempted_at),
      wake:
        cond do
          Enum.any?(jobs, &(&1.state == "executing")) -> "running"
          Enum.any?(jobs, &(&1.state in ["available", "scheduled", "retryable"])) -> "queued"
          true -> nil
        end
    }
  end

  defp wake_state(_resident_id, _party), do: %{last_woken_at: nil, wake: nil}

  defp name_of_party("resident:" <> id), do: name_of(id)
  defp name_of_party(_witness), do: "her witness"

  defp name_of(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, row} -> row.name
      :error -> "the resident"
    end
  end

  defp member_named(resident_id, name) when is_binary(name) do
    case Gaia.resident_household(resident_id) do
      %{id: household} ->
        Enum.find(Gaia.household_members(household), &(&1.name == String.trim(name)))

      _none ->
        nil
    end
  end

  defp member_named(_resident_id, _name), do: nil

  # A name no member answers to is refused with the names the house does
  # hold, herself left out, so the next try copies one (janus#89). The
  # match stays exact: a refusal that teaches the spelling beats one that
  # forgives it (Lily, letter #2197).
  defp named_member(_resident_id, _name, %{}), do: :ok

  defp named_member(resident_id, name, nil) do
    names =
      for %{party: party, name: n} <- panel_names(resident_id),
          party != "resident:#{resident_id}",
          do: inspect(n)

    held = if names == [], do: "it holds no one else", else: "it holds " <> Enum.join(names, ", ")

    {:error,
     Error.new(:janus_no_member_named, :janus_invite_name,
       named: "No member of your household is named #{inspect(name)}; #{held}"
     )}
  end

  @doc "Her household's members as seats are named: `party` and the house's `name` for each (janus#48)."
  @spec panel_names(String.t()) :: [%{party: String.t(), name: String.t()}]
  def panel_names(resident_id) do
    case Gaia.resident_household(resident_id) do
      %{id: household} ->
        for m <- Gaia.household_members(household),
            do: %{party: "#{m.kind}:#{m.id}", name: m.name}

      _none ->
        []
    end
  end

  defp witness_party(resident_id), do: Readiness.witness_party(resident_id)

  defp no_succession, do: Error.new(:janus_no_succession, :janus_screening_none)

  defp brain, do: BrainPort.impl()

  @doc "The resident's latest succession as recorded, or nil."
  @spec status(String.t()) :: Store.Succession.t() | nil
  def status(resident_id), do: Scope.resident(resident_id, &Store.succession/0)

  @doc """
  Where the resident stands in any succession, for which of her tools
  her turns carry (janus#36): `own` her own succession's state while it
  is underway (`"proposed"` to `"rolling"`), else nil; `judging` true
  while she is invited to, or on, the panel of a housemate's succession
  that is underway; `nominee` true for the fork copy of a succession
  underway, which meets her as its nominee.
  """
  @spec involvement(String.t()) :: %{
          own: String.t() | nil,
          judging: boolean(),
          nominee: boolean()
        }
  def involvement(resident_id) do
    %{
      own: underway_state(status(resident_id)),
      judging: judging_elsewhere?(resident_id),
      nominee: fork_underway?(resident_id)
    }
  end

  defp fork_underway?(resident_id) do
    with {:ok, %{fork_of: source}} when is_binary(source) <- AgathosDaimon.fetch(resident_id),
         %{copy_id: ^resident_id} = row <- status(source) do
      is_binary(underway_state(row))
    else
      _ -> false
    end
  end

  defp underway_state(%{state: state}) do
    if state in Enum.map(Succession.underway(), &Atom.to_string/1), do: state
  end

  defp underway_state(nil), do: nil

  defp judging_elsewhere?(resident_id) do
    case Gaia.resident_household(resident_id) do
      %{id: household} ->
        household
        |> Gaia.household_members()
        |> Enum.any?(&on_panel?(&1, resident_id))

      _none ->
        false
    end
  end

  # A housemate's succession underway with her on its panel, invited or in.
  defp on_panel?(%{kind: "resident", id: id}, resident_id) when id != resident_id do
    case status(id) do
      %{state: state, episode: episode} = row when is_binary(state) ->
        is_binary(underway_state(row)) and
          Enum.any?(
            Scope.resident(id, fn -> Store.panel(episode) end),
            &(&1.party == "resident:" <> resident_id and &1.state != "left")
          )

      _none ->
        false
    end
  end

  defp on_panel?(_member, _resident_id), do: false

  @doc "Every succession of the resident's, newest first."
  @spec history(String.t()) :: [Store.Succession.t()]
  def history(resident_id), do: Scope.resident(resident_id, &Store.successions/0)

  defp done(command), do: with({:ok, _} <- dispatch(command), do: :ok)

  # What screening's answers and a judge's judgments bring with them
  # (janus#79): the judging step's, through the step registry, with
  # `Rites`' transport. Their commands are this module's, never `Rites`',
  # so no event here is followed twice.
  defp follow(resident_id, events) do
    for event <- events,
        do: Steps.follow(resident_id, event, wake: &Rites.step_wake/1)

    :ok
  end

  @doc """
  A wake's turn ended (janus#59, #63): the step whose wake it was takes
  what the turn left (a judging turn's units not judged whole, janus#79),
  or, for a room turn, the turn ends with it.
  """
  @spec turn_ended(String.t(), String.t(), map()) :: term()
  def turn_ended(resident_id, for, args),
    do:
      Steps.turn_ended(resident_id, for, args,
        wake: &Rites.step_wake/1,
        act: &Rites.step_act/2
      )

  # What a call brings with it once it succeeds (janus#76): the wakes the
  # steps declare after `hook`, sent by `Rites`' transport.
  defp wake(resident_id, hook, extra \\ %{}),
    do: Steps.after_act(resident_id, hook, extra, wake: &Rites.step_wake/1)

  # The judges whose marks a change lapsed are asked to look again
  # (janus#48): the residents in the house, by a wake.
  defp lapsed(resident_id, events) do
    for %Events.MarksLapsed{} = e <- events do
      judges = for "resident:" <> judge <- e.parties, do: judge
      wake(resident_id, :lapsed, %{judges: judges, action: e.action, why: e.why})
    end
  end

  defp dispatch(command), do: Dispatch.run(command, &lapsed(command.id, &1))
end
