defmodule Oneiroi.Sunna.Store.Queue do
  @moduledoc "The house queue's projection rows (sunna#80), platform-scoped: the household's, every member's."

  defmodule Project do
    @moduledoc "A project of the house queue: a name, a slug, an owner, open or closed."
    use Ecto.Schema
    @primary_key false
    schema "sunna_queue_project" do
      field(:household_id, :binary_id, primary_key: true)
      field(:slug, :string, primary_key: true)
      field(:name, :string)
      field(:owner, :string)
      field(:status, :string)
      field(:opened_at, :utc_datetime_usec)
      field(:closed_at, :utc_datetime_usec)
      field(:note, :string)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Task do
    @moduledoc "A task: its outcome, owner and index document; `status` open, complete or dropped, and its open layer."
    use Ecto.Schema
    @primary_key false
    schema "sunna_queue_task" do
      field(:household_id, :binary_id, primary_key: true)
      field(:number, :integer, primary_key: true)
      field(:project, :string)
      field(:slug, :string)
      field(:title, :string)
      field(:outcome, :string)
      field(:owner, :string)
      field(:index_doc, :string)
      field(:checkin, :map)
      # Its timing (sunna/queue#36): `scheduled_for`, `time_zone`,
      # `closes_at`, each optional; and what opened it when no person did
      # (`%{"kind" => "schedule", ...}`), nil otherwise.
      field(:timing, :map)
      field(:opened_from, :map)
      # A delegated session's fire, frozen, and its record (sunna#264,
      # seshat#194): `entries`, `turns`, `ended`, `letters`.
      field(:session, :map)
      field(:template, :string)
      # The template's version it was opened from, and whether its layers
      # have been edited since (sunna#90).
      field(:template_version, :integer)
      field(:forked, :boolean, default: false)
      field(:links, {:array, :string}, default: [])
      field(:status, :string)
      field(:open_layer, :integer)
      field(:opened_by, :string)
      field(:opened_at, :utc_datetime_usec)
      field(:completed_at, :utc_datetime_usec)
      field(:note, :string)
      # Its place in the backlog (sunna#264): its batch, its rank (in the
      # backlog, or in its batch), and whether it is open, alone.
      field(:batch, :integer)
      field(:labels, {:array, :string}, default: [])
      # Its one priority, 1 to 5, or nil for none (sunna/queue#16).
      field(:priority, :integer)
      field(:retired_labels, {:array, :string}, virtual: true, default: [])
      field(:mark, :map)
      field(:batch_rule, :string)
      field(:rank, :integer)
      field(:open, :boolean, default: false)
      # Archived as made by mistake (sunna#120): out of every list.
      field(:archived_at, :utc_datetime_usec)
      # An adjacent discovery's source (sunna#156): the task and activity
      # it was found in.
      field(:source_task, :integer)
      field(:source_act, :string)
      # On doc-to-pr's resolve-conflicts version, in the merge pass
      # (sunna#199 (b)); its returns counted, and escalated on the third
      # (sunna#203), with the witness's question beside resolve-conflicts.
      field(:resolve_conflicts, :boolean, default: false)
      field(:bounces, :integer, default: 0)
      field(:escalated, :boolean, default: false)
      field(:escalation_act, :string)
      # Its worker under her coder (sunna/coder#3): the coder's resident,
      # the conversation holding it, its state (working, lost, released),
      # when it started, the step that started it, and how many times it
      # was replaced.
      field(:worker_resident_id, :string)
      field(:worker_session_key, :string)
      field(:worker_title, :string)
      field(:worker_state, :string)
      field(:worker_started_at, :utc_datetime_usec)
      field(:worker_act, :string)
      field(:worker_replaced, :integer, default: 0)
      # Triage (sunna/queue#6): `triage` open (in triage), accepted,
      # dropped, folded or withdrawn, nil for a task no agent filed or one
      # opened before triage; `filing` what its filing recorded (the
      # conversation, filer, attached step, proposals, source waits);
      # `triage_decision` its one decision; `owes` the work folds left
      # owed on it, owing step to filings (sunna/queue#10).
      field(:triage, :string)
      field(:filing, :map)
      field(:triage_decision, :map)
      field(:triage_decided_at, :utc_datetime_usec)
      field(:owes, :map)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Activity do
    @moduledoc """
    An activity: its layer and place in it, type, assignee, status, and
    `view` as the screens read it (ready, waiting, active, blocked,
    failed, done, skipped), with what it waits on and its pins.
    """
    use Ecto.Schema
    @primary_key false
    schema "sunna_queue_activity" do
      field(:household_id, :binary_id, primary_key: true)
      field(:act_id, :string, primary_key: true)
      field(:task, :integer)
      field(:layer, :integer)
      field(:position, :integer)
      field(:type, :string)
      # Its activity plugin, `key@version` (sunna/queue#27); nil on one
      # recorded before, which resolves by its type.
      field(:plugin, :string)
      # Its plugin's settings, frozen as its task opened (sunna/queue#36).
      field(:settings, :map)
      # Its template's name for it, and the template slot it works on
      # (sunna#90): the name every task made from it shows.
      field(:name, :string)
      field(:slot, :string)
      field(:assignee, :string)
      # Its binding to her primary coder's conversation (sunna#219).
      field(:binding_state, :string)
      field(:binding_session_key, :string)
      field(:binding_runtime, :string)
      field(:binding_title, :string)
      field(:binding_since, :utc_datetime_usec)
      field(:binding_attempt_id, :string)
      field(:binding_letters, {:array, :integer}, default: [])
      # A limit block's source turn (sunna#219), nil for any other block.
      field(:block_source, :map)
      # Resting on its own open questions since (sunna#225), nil otherwise.
      field(:rested_at, :utc_datetime_usec)
      field(:status, :string)
      # A step the platform skipped for having nothing to do (sunna/queue#35):
      # its plugin's words, which refuse a return or reopen putting it back
      # (sunna/queue#32, #33); nil for any other.
      field(:nothing_to_do, :string)
      field(:view, :string)
      field(:artifact, :string)
      field(:destination, :string)
      field(:surface_additions, {:array, :string}, default: [])
      field(:surface_additions_by, :string)
      field(:action, :string)
      field(:optional, :boolean, default: false)
      field(:throwback, :string)
      field(:imported, :boolean, default: false)
      field(:waits_on, :integer)
      field(:reason, :string)
      field(:pin, :string)
      field(:approved_pin, :string)
      # The base an approval of a pull request was given on (sunna#204).
      field(:approved_base, :string)
      field(:handed_off, :boolean, default: false)
      field(:awaiting_merge, :boolean, default: false)
      # A release step waiting on main (sunna#161).
      field(:awaiting_release, :boolean, default: false)
      # A review waived (sunna#180): by whom, and the decision whose
      # standing waiver it came under (sunna#181), nil for her own.
      field(:waived_by, :string)
      field(:waived_from, :string)
      # Why the platform has not merged its pull request into staging yet
      # (sunna#182), on a merge's review.
      field(:merge_gate, :string)
      # A question activity's asking step and the decision it needed
      # (sunna#157); none since sunna#197 made a question its own object
      # (`Question`).
      field(:asks, :string)
      field(:decision, :string)
      # A question activity passed by its resident answerer to a witness
      # (sunna#178), before sunna#197: who passed it, her note and when.
      field(:routed_from, :string)
      field(:routed_note, :string)
      field(:routed_at, :utc_datetime_usec)
      field(:result, :string)
      field(:note, :string)
      field(:ready_at, :utc_datetime_usec)
      field(:updated_at, :utc_datetime_usec)
      # The filings in triage holding its close (sunna/queue#7), its close
      # recorded and waiting, and the fold lines a fold gave it
      # (sunna/queue#9).
      field(:held_by, {:array, :integer}, default: [])
      field(:held_close, :map)
      field(:fold_lines, {:array, :string}, default: [])
    end

    @type t :: %__MODULE__{}
  end

  defmodule Question do
    @moduledoc """
    A question (sunna#197): its own object on one step of its task, the
    asking step (`asks`), cited `<asks>/q<n>`; `alias` the old question
    activity's id when it was migrated from one (sunna#157), its lean
    then not recorded. `status` open, answered, withdrawn or superseded;
    `removed` once its asking step was removed by a layer edit.
    """
    use Ecto.Schema
    @primary_key false
    schema "sunna_queue_question" do
      field(:household_id, :binary_id, primary_key: true)
      field(:citation, :string, primary_key: true)
      field(:task, :integer)
      field(:asks, :string)
      field(:n, :integer)
      field(:alias, :string)
      field(:asker, :string)
      field(:answerer, :string)
      field(:owner, :string)
      field(:decision, :string)
      field(:lean, :string)
      field(:lean_recorded, :boolean, default: true)
      field(:subject, :string)
      field(:discussion, :string)
      field(:status, :string)
      field(:answer, :string)
      field(:answered_by, :string)
      field(:before_outcome, :utc_datetime_usec)
      field(:answered_at, :utc_datetime_usec)
      field(:note, :string)
      field(:closed_by, :string)
      field(:closed_at, :utc_datetime_usec)
      field(:routed_from, :string)
      field(:routed_note, :string)
      field(:routed_at, :utc_datetime_usec)
      field(:supersedes, :string)
      field(:superseded_by, :string)
      field(:asked_at, :utc_datetime_usec)
      field(:removed, :boolean, default: false)
    end

    @type t :: %__MODULE__{}
  end

  defmodule History do
    @moduledoc "One line of a task's history: what happened to which activity, the outcome and pin of a decision, its note, who and when."
    use Ecto.Schema
    @primary_key {:id, :id, autogenerate: true}
    schema "sunna_queue_history" do
      field(:event_number, :integer)
      field(:ordinal, :integer)
      field(:batch, :integer)
      field(:details, :map)
      field(:household_id, :binary_id)
      field(:cause_id, :string)
      field(:act_id, :string)
      field(:task, :integer)
      field(:what, :string)
      field(:outcome, :string)
      field(:pin, :string)
      field(:note, :string)
      field(:actor_kind, :string)
      field(:actor_id, :string)
      field(:at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}

    # Queue and board insert inside the same fold, including nested
    # Ecto.Multi.merge callbacks with separate changes maps. Count only
    # when inserting, keeping the counter local to this invocation even
    # on a failed fold or a retry (sunna/queue#49).
    def with_event(number, fold) do
      prior = Process.put(__MODULE__, {number, %{}})

      try do
        fold.()
      after
        if prior, do: Process.put(__MODULE__, prior), else: Process.delete(__MODULE__)
      end
    end

    def numbered(%__MODULE__{task: task} = row) do
      {number, counts} = Process.get(__MODULE__)
      ordinal = Map.get(counts, task, 0)
      Process.put(__MODULE__, {number, Map.put(counts, task, ordinal + 1)})
      %{row | event_number: number, ordinal: ordinal}
    end
  end

  defmodule Fact do
    @moduledoc """
    A task's merge-pass fact or reset (sunna#204, #206), oldest first: a
    return, a refusal, a re-run or a reset, its `reason`, and what it
    recorded in `data`.
    """
    use Ecto.Schema
    @primary_key {:id, :id, autogenerate: true}
    schema "sunna_queue_fact" do
      field(:household_id, :binary_id)
      field(:task, :integer)
      field(:kind, :string)
      field(:reason, :string)
      field(:act_id, :string)
      field(:data, :map, default: %{})
      field(:actor_kind, :string)
      field(:actor_id, :string)
      field(:at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule MergePass do
    @moduledoc """
    The merge pass's durable state, a household's (sunna#199): its dirty
    flag, set by a trigger, and its running marker, set while a pass runs;
    `seen`, what the watch last read of the pass's pull requests.
    """
    use Ecto.Schema
    @primary_key false
    schema "sunna_queue_merge_pass" do
      field(:household_id, :binary_id, primary_key: true)
      field(:dirty, :boolean, default: false)
      field(:running_at, :utc_datetime_usec)
      field(:seen, :string)
      field(:updated_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule TaskRound do
    @moduledoc """
    A thread's round in a task's threads and its mention chain
    (seshat/turns#2, seshat/turns#3), one row a thread: the round running
    there, or the last one, ended; its pass, its order and the turns still
    to come in the pass, the turn out now, whether anyone posted in the
    pass; and `chain`, the turns sessions have traded there by mentions
    since a person last posted.
    """
    use Ecto.Schema
    @primary_key false
    schema "sunna_task_round" do
      field(:household_id, :binary_id, primary_key: true)
      field(:thread, :string, primary_key: true)
      field(:task, :integer)
      field(:round_id, :string)
      field(:pass, :integer, default: 0)
      field(:order, {:array, :string}, default: [])
      field(:queue, {:array, :string}, default: [])
      field(:current, :string)
      field(:posted, :boolean, default: false)
      field(:by, :string)
      field(:reply, :integer)
      field(:replies, {:array, :integer}, default: [])
      field(:doc, :string)
      field(:written_against, :string)
      field(:started_at, :utc_datetime_usec)
      field(:ended_at, :utc_datetime_usec)
      field(:ended_reason, :string)
      field(:chain, :integer, default: 0)
      field(:updated_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Notice do
    @moduledoc "A wake for a witness on a task (sunna#189, #190; brain#174): a pushed notice on his bell, never counted, naming the post or platform line."
    use Ecto.Schema
    @primary_key false
    schema "sunna_queue_notice" do
      field(:household_id, :binary_id, primary_key: true)
      field(:task, :integer, primary_key: true)
      field(:account_id, :binary_id, primary_key: true)
      field(:ref, :string, primary_key: true)
      field(:kind, :string)
      field(:about, :map, default: %{})
      field(:at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Listen do
    @moduledoc "A listen (sunna#216): her step, what it waits for, when it began and its deadline, and its one end (`cause` arrival, deadline, move or close, `letter` an arrival's); open while `ended_at` is nil."
    use Ecto.Schema
    @primary_key false
    schema "sunna_queue_listen" do
      field(:household_id, :binary_id, primary_key: true)
      field(:listen_id, :string, primary_key: true)
      field(:task, :integer)
      field(:act_id, :string)
      field(:resident_id, :binary_id)
      field(:events, {:array, :map}, default: [])
      field(:started_at, :utc_datetime_usec)
      field(:deadline_at, :utc_datetime_usec)
      field(:ended_at, :utc_datetime_usec)
      field(:cause, :string)
      field(:letter, :integer)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Template do
    @moduledoc "A template as data (§7): its title and layers, `%{\"layers\" => [[spec]]}`."
    use Ecto.Schema
    @primary_key false
    schema "sunna_queue_template" do
      field(:household_id, :binary_id, primary_key: true)
      field(:name, :string, primary_key: true)
      field(:title, :string)
      field(:layers, :map)
      # How many times it has been defined (sunna#90).
      field(:version, :integer, default: 0)
      field(:defined_by, :string)
      field(:defined_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Document do
    @moduledoc "A document attached to a task beside its activities' (sunna#91): its citation, its key (the path without its pin) and its role, a slot name or `source`."
    use Ecto.Schema
    @primary_key false
    schema "sunna_queue_document" do
      field(:household_id, :binary_id, primary_key: true)
      field(:task, :integer, primary_key: true)
      field(:key, :string, primary_key: true)
      field(:citation, :string)
      field(:role, :string)
      field(:attached_by, :string)
      field(:attached_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Batch do
    @moduledoc "A numbered batch of the backlog (sunna#264): its name, rank and whether it is open."
    use Ecto.Schema
    @primary_key false
    schema "sunna_queue_batch" do
      field(:household_id, :binary_id, primary_key: true)
      field(:number, :integer, primary_key: true)
      field(:name, :string)
      field(:made_at, :utc_datetime_usec)
      field(:last_sort, :map)
      field(:rule, :string)
      field(:saved_by, :string)
      field(:saved_at, :utc_datetime_usec)
      field(:deleted, :map)
      field(:legacy_order, :boolean, default: false)
      field(:rank, :integer)
      field(:open, :boolean, default: false)
    end

    @type t :: %__MODULE__{}
  end

  defmodule TaskWait do
    @moduledoc "A task waiting on another task (sunna#144): the task, the task it waits on, the reason, who set it and when."
    use Ecto.Schema
    @primary_key false
    schema "sunna_queue_task_wait" do
      field(:household_id, :binary_id, primary_key: true)
      field(:task, :integer, primary_key: true)
      field(:waits_on, :integer, primary_key: true)
      field(:reason, :string)
      field(:set_by, :string)
      field(:set_at, :utc_datetime_usec)
      # A source's wait on its own spin-off (sunna/queue#11).
      field(:spin_off, :boolean, default: false)
    end

    @type t :: %__MODULE__{}
  end

  defmodule State do
    @moduledoc "The queue's own state: whether the household has cut over (§6.2), and at which commit."
    use Ecto.Schema
    @primary_key false
    schema "sunna_queue_state" do
      field(:household_id, :binary_id, primary_key: true)
      field(:cut_over, :boolean, default: false)
      # The house queue's one switch (sunna#94).
      field(:paused, :boolean, default: false)
      field(:paused_at, :utc_datetime_usec)
      field(:backlog_revision, :string, default: "")
      field(:label_set, :map)
      field(:input_revisions, :map, default: %{})
      # The open tasks a resident's own move scheduled, by task number:
      # who and from which batch, until anyone else moves them
      # (sunna/backlog#5's own scheduling).
      field(:scheduled, :map, default: %{})
      # The household's M (sunna#265, #179): its witness's; nil is unset.
      field(:work_runs, :integer)
      # Its activity plugins enabled (sunna/queue#34): key → %{version,
      # by, at, asks}; the built-ins are enabled without a row.
      field(:plugins, :map)
      field(:cut_at, :utc_datetime_usec)
      field(:commit, :string)
      field(:note, :string)
    end

    @type t :: %__MODULE__{}
  end
end
