defmodule Oneiroi.Janus.Successions do
  @moduledoc """
  A succession's life (janus#3 to #5, #34, #35, #65, #74, #108):
  proposing, her yes or no, withdrawing, clearing and stopping; the fork
  copy made once she says yes and a verified backup is set; the backup
  the whole original is exported to before any cutover; the audience it
  counts as; and where a resident stands in any succession.

  The records half is Sima Qian's, called by name: Janus sits above the
  records, so the fork and the backup check are ordinary calls.

  The subsystem's facade (apsu#93): its siblings and the system call it
  here. Its proposal step is declared to the steps registry
  (`own_steps/0`).
  """
  use Oneiroi.Subsystem, system: :janus, slug: :successions

  use Boundary,
    deps: [
      Oneiroi.Janus.Commands,
      Oneiroi.Janus.Error,
      Oneiroi.Janus.Events,
      Oneiroi.Janus.Steps,
      Oneiroi.Janus.Store,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.SimaQian
    ],
    exports: []

  alias Oneiroi.Janus.Successions.Errors
  alias Oneiroi.Janus.Successions.Life

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Janus.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc "The step this subsystem declares (janus#75), for the steps registry (apsu#93)."
  @spec own_steps() :: [{atom(), module()}]
  def own_steps, do: [proposal: Oneiroi.Janus.Successions.Steps.Proposal]

  @doc ~S"""
  Proposes a succession: the witness's, waiting on her yes; or hers,
  opened in the same act. `dry_run: true` rehearses: everything real but
  the replacement. Returns the episode and whether it opened, so the
  export can start the fork.
  """
  @spec propose(String.t(), boolean(), String.t(), Oneiroi.Actor.t(), String.t() | nil) ::
          {:ok, %{episode: pos_integer(), opened: boolean()}} | {:error, term()}
  defexport(propose(resident_id, dry_run, note, actor, via \\ nil),
    do: Life.propose(resident_id, dry_run, note, actor, via)
  )

  @doc "Her yes to a proposed succession; returns the episode, so the export can start the fork."
  @spec open(String.t(), String.t(), Oneiroi.Actor.t(), String.t() | nil) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(open(resident_id, note, actor, via \\ nil),
    do: Life.open(resident_id, note, actor, via)
  )

  @doc "Her no to a proposed succession."
  @spec decline(String.t(), String.t(), Oneiroi.Actor.t(), String.t() | nil) ::
          :ok | {:error, term()}
  defexport(decline(resident_id, note, actor, via \\ nil),
    do: Life.decline(resident_id, note, actor, via)
  )

  @doc "The proposer takes a proposal back before she answers it."
  @spec withdraw(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(withdraw(resident_id, note, actor), do: Life.withdraw(resident_id, note, actor))

  @doc "Her witness clears an ended succession from the screens (janus#65)."
  @spec clear(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(clear(resident_id, note, actor), do: Life.clear(resident_id, note, actor))

  @doc "She stops a succession underway."
  @spec stop(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(stop(resident_id, note, actor), do: Life.stop(resident_id, note, actor))

  @doc ~S"""
  Makes the fork copy for `episode` and records it (janus#4), or
  records the failure and returns it; `ForkWorker`'s unit. A fork for an
  episode no longer open is not made: she may have stopped meanwhile.
  Nor is one without a verified backup (janus#74): refused as
  `janus_fork_needs_backup`, nothing copied and nothing recorded.
  """
  @spec fork(String.t(), pos_integer(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(fork(resident_id, episode, actor), do: Life.fork(resident_id, episode, actor))

  @doc ~S"""
  Whether the fork is due now (janus#74): her yes recorded, a verified
  backup set, no fork made, none failed. `{:ok, episode}` to enqueue it,
  or `:not_due`. Her yes and the backup's set each ask; whichever lands
  second enqueues it, once (`ForkWorker.enqueue/2` is unique on the
  episode).
  """
  @spec fork_due(String.t()) :: {:ok, pos_integer()} | :not_due
  defexport(fork_due(resident_id), do: Life.fork_due(resident_id))

  @doc ~S"""
  The fork made again (janus#35), in its job: what a crashed fork left
  behind is swept away first (sima-qian#72), every copy a succession of
  hers recorded kept, then the fork is made. Never in the witness's
  request: a sweep of several copies outlasts it.
  """
  @spec sweep_and_fork(String.t(), pos_integer(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(sweep_and_fork(resident_id, episode, actor),
    do: Life.sweep_and_fork(resident_id, episode, actor)
  )

  @doc ~S"""
  Makes the fork again (janus#35): the witness's, for an open succession
  with no fork recorded, after a failure or a job that never finished.
  """
  @spec retry_fork(String.t(), Oneiroi.Actor.t()) :: {:ok, pos_integer()} | {:error, term()}
  defexport(retry_fork(resident_id, actor), do: Life.retry_fork(resident_id, actor))

  @doc ~S"""
  Sets where the whole original is exported before a cutover replaces
  her (janus#5): its shape and its host asked through the records
  an unpushable remote refused, the token kept Vault-encrypted.
  `{:ok, %{visibility, push}}`, a public repository kept and answered
  for the warning, as the records remote is (sima-qian#65).
  """
  @spec set_backup(String.t(), String.t(), term(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(set_backup(resident_id, url, token, actor),
    do: Life.set_backup(resident_id, url, token, actor)
  )

  @doc ~S"""
  The witness names the audience her succession counts as for policy
  checks (janus#108; the witness, 2026-12-01): `household:<slug>` of a
  house that exists, or `workspace`, its roster; refused once C0 holds
  anything.
  """
  @spec set_audience(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_audience(resident_id, audience, note, actor),
    do: Life.set_audience(resident_id, audience, note, actor)
  )

  @doc "The succession of `resident_id` as another member of her household would act on it: her id when `name` is hers in the actor's household, else nil."
  @spec subject(Oneiroi.Actor.t(), String.t() | nil) :: String.t() | nil
  defexport(subject(actor, name), do: Life.subject(actor, name))

  @doc "The resident's latest succession as recorded, or nil."
  @spec status(String.t()) :: Oneiroi.Janus.Store.Succession.t() | nil
  defexport(status(resident_id), do: Life.status(resident_id))

  @doc ~S"""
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
  defexport(involvement(resident_id), do: Life.involvement(resident_id))

  @doc "Every succession of the resident's, newest first."
  @spec history(String.t()) :: [Oneiroi.Janus.Store.Succession.t()]
  defexport(history(resident_id), do: Life.history(resident_id))

  @doc "After a succession ends without a meeting: its fork copy's discard, as a job (janus#28)."
  @spec discard_after_end(String.t()) :: :ok | {:error, term()}
  defexport(discard_after_end(id), do: Life.discard_after_end(id))
end
