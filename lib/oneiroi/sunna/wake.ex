defmodule Oneiroi.Sunna.Wake do
  @moduledoc """
  The wake port (spec §6.7, §8): what the schedule calls when a check-in
  fires or free time opens, with the core's note and the purpose the
  answer is billed under. The in-core brain answers it; a brain adapter
  wired by remote trigger will answer it the same way.

  A port rather than a call, because the brain reads this system's dates
  on every turn (the countdowns, spec §6.7) and the schedule wakes the
  brain: a direct call each way is a cycle Boundary and `mix xref graph
  --format cycles` both reject. The implementation is named in
  `SUNNA_WAKE`, the same shape as the ledger's provider port, and is read
  at the call, so neither compiler sees an edge.
  """
  use Boundary,
    deps: [
      Oneiroi.Sunna.Error,
      Oneiroi.Sunna.Clock,
      Oneiroi.Sunna.Store,
      Oneiroi.Sunna.Commands,
      Oneiroi.Sunna.Schedules
    ],
    exports: []

  use Oneiroi.Subsystem, system: :sunna, slug: :wake

  alias Oneiroi.Sunna.Wake.AnswerKinds
  alias Oneiroi.Sunna.Wake.Call
  alias Oneiroi.Sunna.Wake.ClosingText
  alias Oneiroi.Sunna.Wake.Errors
  alias Oneiroi.Sunna.Wake.Log

  @doc "Wakes the resident in the session with the note; the answer is a captured turn."
  @callback wake(
              resident_id :: String.t(),
              session_key :: String.t(),
              note :: String.t(),
              purpose :: atom()
            ) :: {:ok, map()} | {:error, term()}

  @doc """
  One part of a check-in's note (sunna#28), by its catalog key, read now:
  the text to carry, or nil when the implementation has no such part. The
  dates are this system's own and never asked.
  """
  @callback checkin_part(resident_id :: String.t(), key :: String.t()) :: String.t() | nil

  @doc """
  Whether a digest is asked and not yet settled (sunna#61): a check-in
  carrying the digest part waits on it, so the note it fires with holds
  the digest, not the asking.
  """
  @callback digest_pending?(resident_id :: String.t()) :: boolean()

  @doc """
  The note for turn `n` of a night pass after the scene pass (sunna#57):
  `pass` is `people` or `behaviour`, `day` the ISO day. `{:ok, note}`, or
  `:skip` when the day gives the pass nothing to do (no names in the
  scene rows, no scenes at all). The scene rows are the library's, which
  the brain reads and this system does not.
  """
  @callback night_pass_note(
              resident_id :: String.t(),
              pass :: String.t(),
              day :: String.t(),
              n :: pos_integer()
            ) :: {:ok, String.t()} | :skip

  @doc """
  The note for turn `n` of a backfill pass (sunna#59): `pass` is
  `scenes`, `domains` or `people`, `day` the ISO day, `lists` the
  witness's (`"his"`) and her (`"hers"`) domain slugs. `{:ok, note}`, or
  `:skip` when the day gives the pass nothing (a day already closed, no
  conversations, no scenes).
  """
  @callback backfill_note(
              resident_id :: String.t(),
              pass :: String.t(),
              day :: String.t(),
              n :: pos_integer(),
              lists :: map()
            ) :: {:ok, String.t()} | :skip

  @doc """
  A wake whose answer goes past the dyad (kumbukumbu/domains#16): the same as
  `wake/4`, with the audience the answer reaches (`audience:`), carried to
  the turn for its writes, her context assembled whole (kumbukumbu/domains#16); `late:`, the caller's
  settle for an answer that outlasts the wait, and `answer_by:`, the
  window it holds (brain#166); `recall:`, the text the turn's recall reads
  in place of the note (kumbukumbu#249), a note naming none recalling
  nothing by its words. An implementation without it is woken by
  `wake/4`.
  """
  @callback wake_for(
              resident_id :: String.t(),
              session_key :: String.t(),
              note :: String.t(),
              purpose :: atom(),
              opts :: keyword()
            ) :: {:ok, map()} | {:error, term()}

  @doc """
  The backfill's labels pass over its range (kumbukumbu#101): no model,
  each record written in it labelled again from its turn and what it
  cites, the citation graph closed once over the whole range.
  """
  @callback backfill_labels(
              resident_id :: String.t(),
              from_day :: String.t(),
              to_day :: String.t()
            ) :: {:ok, non_neg_integer()} | {:error, term()}

  @doc """
  The conversations of `day` the backfill's domains pass has not yet named
  (sunna#89): the pass carries on while any is left.
  """
  @callback backfill_left(resident_id :: String.t(), day :: String.t()) :: [String.t()]

  @doc """
  Performs a mechanical house queue activity with no agent turn
  (sunna#104): a `promote-to-house` of the resident's own document, at
  the revision its review approved. `:ok` when the activity is finished;
  `{:error, reason}` leaves it hers to do in a run.
  """
  @callback promote_activity(
              resident_id :: String.t(),
              household_id :: String.t(),
              task :: pos_integer(),
              act :: String.t()
            ) :: :ok | {:error, term()}

  @doc """
  The one decision on her promote-to-house step whose document is a
  workspace's citation (sunna#214), as its holder: `:own` for her own
  document (promoted by `promote_activity/4`), `{:house_document, note}`
  for one that starts in the house (sunna#95), else `{:skip, note}`,
  `{:refresh, refresh}` or `{:block, note}`. Both of the line's doors ask
  it and do what it answers.
  """
  @callback promote_decision(
              resident_id :: String.t(),
              household_id :: String.t(),
              task :: pos_integer(),
              act :: String.t()
            ) ::
              :own
              | {:house_document, String.t()}
              | {:skip, String.t()}
              | {:refresh, map()}
              | {:block, String.t()}

  @doc """
  The refresh `promote_decision/4` answered (sunna#214): `:ok` when the
  copy holds the draft head and the step is finished; `{:block, note}`
  when the promotion landed elsewhere; `{:error, reason}` when the
  library refused it.
  """
  @callback promote_refresh(
              resident_id :: String.t(),
              household_id :: String.t(),
              task :: pos_integer(),
              act :: String.t(),
              refresh :: map()
            ) :: :ok | {:block, String.t()} | {:error, term()}

  @doc """
  The labels a letter her woken turn wrote carries (kumbukumbu#112,
  #134): the turn's domain, what the words cite and what its feedback
  used. A letter wake's automatic reply is written with them.
  """
  @callback written_labels(
              resident_id :: String.t(),
              session_key :: String.t(),
              turn_ref :: String.t(),
              text :: String.t()
            ) :: [map()]

  @doc """
  Whether a turn runs or waits in a session now (sunna#193): a work
  turn that outlasted its wait runs on, and the next waits for it. An
  implementation without it is never asked.
  """
  @callback session_working?(resident_id :: String.t(), session_key :: String.t()) :: boolean()

  @doc """
  One operation on a resident's `work/` files (seshat/kinds#2,
  sunna/queue#39, #40), for a plugin step's run: `:setup`, `:read`,
  `:put_fields`, `:pin`, `:listing` or `:slug`, as the library's
  `work_files/3` takes them. The files are the library's, which the
  brain reads and this system does not.
  """
  @callback work_files(resident_id :: String.t(), op :: atom(), args :: map()) ::
              {:ok, term()} | {:error, term()}

  @doc """
  The head a held approval is checked against as it is taken up
  (sunna/queue#7), read where the repositories are: `{:ok, sha}`;
  `:none` where no head is read for what the citation names, so the pin
  stands alone; `{:unreadable, why}` where the read failed. An
  implementation without it reads no head, and a held approval with an
  artifact is then returned rather than taken as unmoved.
  """
  @callback queue_head_read(household_id :: String.t(), citation :: String.t() | nil) ::
              {:ok, String.t()} | :none | {:unreadable, String.t()}

  @doc """
  The head an artifact's citation names now (sunna/work#4), its current
  pin, or nil when it cannot be read: a task session's brief shows it.
  """
  @callback task_artifact_head(household_id :: String.t(), citation :: String.t()) ::
              String.t() | nil

  @doc "A task's threads with posts after `since` (sunna/work#4): `[%{thread, count}]`."
  @callback task_posts_since(
              household_id :: String.t(),
              task :: pos_integer(),
              since :: DateTime.t()
            ) :: [%{thread: String.t(), count: pos_integer()}]

  @doc "Whether a member posted in a thread after `since` (seshat/turns#2): a round's turn posted or passed."
  @callback task_posted_since?(
              household_id :: String.t(),
              thread :: String.t(),
              member :: String.t(),
              since :: DateTime.t()
            ) :: boolean()

  @doc "A house document's draft now, its pin (seshat/turns#2): a round's turn in its work document thread names it; nil when it cannot be read."
  @callback task_doc_pin(household_id :: String.t(), path :: String.t()) :: String.t() | nil

  @optional_callbacks task_artifact_head: 2,
                      task_doc_pin: 2,
                      task_posts_since: 3,
                      task_posted_since?: 4,
                      work_files: 3,
                      wake_for: 5,
                      queue_head_read: 2,
                      session_working?: 2,
                      written_labels: 4,
                      promote_activity: 4,
                      promote_decision: 4,
                      promote_refresh: 5,
                      backfill_left: 2,
                      backfill_labels: 3,
                      checkin_part: 2,
                      digest_pending?: 1,
                      night_pass_note: 4,
                      backfill_note: 5

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc false
  # The settings this subsystem reads, gathered by `Oneiroi.Sunna.config/0` (apsu#93).
  def config do
    [
      {:wake, "SUNNA_WAKE",
       cast: &__MODULE__.cast_wake/1,
       default: "brain",
       usage:
         "which wake port implementation answers a check-in or free time (`Oneiroi.Sunna.Wake`): brain, the in-core agent loop, in every build so far"}
    ]
  end

  # The module as an atom rather than an alias, as `Oneiroi.Router` names
  # its application: the brain depends on this system for the dates it
  # shows, so an alias here is the cycle the port exists to avoid.
  @doc false
  def cast_wake("brain"), do: {:ok, :"Elixir.Oneiroi.Brain"}

  # oneiroi:allow error_site: a config cast's contract is Oneiroi.Config's {:error, message}
  def cast_wake(other), do: {:error, "is #{inspect(other)}, expected \"brain\""}
  # ---- the facade (apsu#93): what the other subsystems and the system call ----

  @doc "See `AnswerKinds.kind_name/1`."
  defexport(kind_name(kind), span: false, do: AnswerKinds.kind_name(kind))

  @doc "See `Call.checkin_note/2`."
  defexport(checkin_note(resident_id, checkin), do: Call.checkin_note(resident_id, checkin))

  @doc "See `Call.part_text/2`."
  defexport(part_text(resident_id, key), do: Call.part_text(resident_id, key))

  @doc "See `Call.part_texts/2`."
  defexport(part_texts(resident_id, parts), do: Call.part_texts(resident_id, parts))

  @doc "See `Call.resident/1`."
  defexport(wake_resident(resident_id), do: Call.resident(resident_id))

  @doc "See `Call.wake/4`."
  defexport(wake(resident_id, key, note, purpose),
    do: Call.wake(resident_id, key, note, purpose)
  )

  @doc "See `Call.wake/5`."
  defexport(wake(resident_id, key, note, purpose, opts),
    do: Call.wake(resident_id, key, note, purpose, opts)
  )

  @doc "See `Call.wake_main/3`."
  defexport(wake_main(resident_id, note, actor),
    do: Call.wake_main(resident_id, note, actor)
  )

  @doc "See `Call.wake_main/4`."
  defexport(wake_main(resident_id, note, actor, opts),
    do: Call.wake_main(resident_id, note, actor, opts)
  )

  @doc "See `ClosingText.settle/2`."
  defexport(closing_settle(answer, handlers),
    do: ClosingText.settle(answer, handlers)
  )

  @doc "See `Log.list/1`."
  defexport(log_list(resident_ids), do: Log.list(resident_ids))

  @doc "See `Log.list/2`."
  defexport(log_list(resident_ids, limit), do: Log.list(resident_ids, limit))

  @doc "See `Log.manifest/3`."
  defexport(log_manifest(resident_id, channel, causes),
    do: Log.manifest(resident_id, channel, causes)
  )

  @doc "See `Log.manifest/4`."
  defexport(log_manifest(resident_id, channel, causes, opts),
    do: Log.manifest(resident_id, channel, causes, opts)
  )

  @doc "See `Log.read/2`."
  defexport(log_read(resident_id, wake_id), do: Log.read(resident_id, wake_id))

  @doc "See `Log.fail/3`."
  defexport(log_fail(resident_id, wake_id, result), do: Log.fail(resident_id, wake_id, result))

  @doc "See `Log.retry?/1`."
  defexport(retry?(reason), span: false, do: Log.retry?(reason))

  @doc "See `Log.retry_seconds/1`."
  defexport(retry_seconds(failures), span: false, do: Log.retry_seconds(failures))

  @doc "See `Log.read?/2`."
  defexport(log_read?(resident_id, wake_id), do: Log.read?(resident_id, wake_id))

  @doc "See `Log.run/3`."
  defexport(log_run(resident_id, channel, causes), do: Log.run(resident_id, channel, causes))

  @doc "See `Log.run/4`."
  defexport(log_run(resident_id, channel, causes, opts),
    do: Log.run(resident_id, channel, causes, opts)
  )
end
