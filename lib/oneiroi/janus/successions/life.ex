defmodule Oneiroi.Janus.Successions.Life do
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
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Apsu.Vault
  alias Oneiroi.Config
  alias Oneiroi.Config.Secret
  alias Oneiroi.Gaia
  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Steps
  alias Oneiroi.Janus.Store
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian

  @discard :"Elixir.Oneiroi.Janus.Cutover.DiscardWorker"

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
      :ok = Steps.followers(resident_id, events)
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
      :ok = Steps.followers(resident_id, events)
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
         do: Steps.followers(resident_id, events)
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
         do: discard_after_end(resident_id)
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

  @doc "The resident's latest succession as recorded, or nil."
  @spec status(String.t()) :: Store.Succession.t() | nil
  def status(resident_id), do: Store.succession_of(resident_id)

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
    if state in Enum.map(Store.underway(), &Atom.to_string/1), do: state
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
  def history(resident_id), do: Store.history_of(resident_id)

  @doc "After a succession ends without a meeting: its fork copy's discard, as a job (janus#28)."
  @spec discard_after_end(String.t()) :: :ok | {:error, term()}
  def discard_after_end(id) do
    # Cleared or not (janus#65): a fork owed its discard is discarded
    # whether her witness has cleared the screens or not.
    case Scope.resident(id, &Store.latest/0) do
      %{met_at: nil, copy_id: copy, fork_discarded_at: nil, episode: e} when is_binary(copy) ->
        case Jobs.enqueue(@discard, %{"resident_id" => id, "episode" => e}) do
          {:ok, _} -> :ok
          {:error, _} = failed -> failed
        end

      _keep ->
        :ok
    end
  end

  defp no_succession, do: Error.new(:janus_no_succession, :janus_life_none)

  # ---- helpers ----

  defp done(command), do: with({:ok, _} <- dispatch(command), do: :ok)

  # A service call's dispatch: the judges whose marks it lapsed asked
  # again (janus#48), by the steps' transport.
  defp dispatch(command), do: Steps.dispatch(command)

  # What a call brings with it once it succeeds (janus#76): the wakes the
  # steps declare after `hook`.
  defp wake(resident_id, hook, extra \\ %{}), do: Steps.after_act(resident_id, hook, extra)
end
