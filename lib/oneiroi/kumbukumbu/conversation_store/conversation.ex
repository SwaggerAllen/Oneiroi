# The conversation aggregate's rows (`conversation-<resident_id>`):
# sessions, their messages, the capture failures and the context
# injected into each turn.

defmodule Oneiroi.Kumbukumbu.ConversationStore.Session do
  @moduledoc "One session: its key, kind, adapter, parties and the shape of its transcript."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_session" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:key, :string, primary_key: true)
    field(:account_id, :binary_id)
    field(:kind, :string)
    field(:adapter, :string)
    field(:participants, {:array, :string})
    field(:domain, :string)
    field(:label, :string)
    field(:runtime, :string)
    # A work run's task, activity and queue space (kumbukumbu#136); nil
    # on every other session and on a work session opened before.
    field(:task, :integer)
    field(:act, :string)
    field(:space, :string)
    field(:space_name, :string)
    field(:shared, :boolean, default: false)
    field(:private, :boolean, default: false)
    field(:opened_at, :utc_datetime_usec)
    field(:last_turn_at, :utc_datetime_usec)
    field(:turns, :integer, default: 0)
    field(:summary, :string)
    field(:compacted_through, :integer, default: 0)
    field(:open_turn_ref, :string)
    field(:open_turn_surface_kind, :string)
    field(:open_turn_at, :utc_datetime_usec)
    # The conversation's current domain (kumbukumbu#72): the last one a
    # party named (`current_set`), which every untagged message after it
    # takes; before any, the opening `domain`.
    field(:current_person, :string)
    field(:current_domain, :string)
    field(:current_set, :boolean, default: false)
    field(:current_turn_ref, :string)
    # A coder's conversation ended by its runtime (kumbukumbu#169,
    # sunna#219), nil while open or once resumed.
    field(:lifecycle_version, :integer)
    field(:lifecycle_position, :integer)
    field(:ended_at, :utc_datetime_usec)
    field(:end_reason, :string)
  end

  @type t :: %__MODULE__{}

  @doc "When a session was last spoken in: its open turn's start, else its last captured turn, else its opening."
  @spec last_at(t()) :: DateTime.t()
  def last_at(s), do: s.open_turn_at || s.last_turn_at || s.opened_at
end

defmodule Oneiroi.Kumbukumbu.ConversationStore.Message do
  @moduledoc "One message of a turn, keyed by (session, sent_at, hash) as spec §3.2 carries from David."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_message" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:session_key, :string, primary_key: true)
    field(:sent_at, :utc_datetime_usec, primary_key: true)
    field(:hash, :string, primary_key: true)
    field(:account_id, :binary_id)
    field(:turn_ref, :string)
    field(:surface_kind, :string)
    field(:sequence, :integer)
    field(:position, :integer)
    field(:role, :string)
    field(:actor_kind, :string)
    field(:actor_id, :string)
    field(:model, :string)
    field(:content, :string)
    field(:refusal, :boolean, default: false)
    field(:instant_inferred, :boolean, default: false)
    # Its domain (kumbukumbu#72): whose life and which part of it, nil
    # for the common room; `domain_tagged` when a party named it.
    field(:domain_person, :string)
    field(:domain, :string)
    field(:domain_tagged, :boolean, default: false)
    # Its turn answers a sealed letter (kumbukumbu#95): its words are the
    # letter's parties', and a witness reads that it was said, never what.
    field(:sealed, :boolean, default: false)
    # When its passages were put (kumbukumbu#131), nil while it waits:
    # the passage worker reads the unmarked alone, never the whole
    # history against `kumbukumbu_passage`.
    field(:embedded_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.ConversationStore.ThreadReply do
  @moduledoc "A turn whose answer is also a thread reply (kumbukumbu#146): unread in its thread alone."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_thread_reply" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:session_key, :string, primary_key: true)
    field(:turn_ref, :string, primary_key: true)
    field(:account_id, :binary_id)
    field(:thread, :string)
    field(:reply, :integer)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.ConversationStore.CaptureFailure do
  @moduledoc "A turn an adapter could not deliver whole, until retried or marked lost."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_capture_failure" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:turn_ref, :string, primary_key: true)
    field(:account_id, :binary_id)
    field(:session_key, :string)
    field(:reason, :string)
    field(:surface_kind, :string)
    field(:feedback_settlement, :boolean, default: false)
    field(:sealed, :boolean, default: false)
    # The parties of that seal (`resident:<id>` each, sorted, each once),
    # nil when unsealed or recorded before they were kept.
    field(:sealed_parties, {:array, :string})
    field(:failed_at, :utc_datetime_usec)
    field(:resolved_at, :utc_datetime_usec)
    field(:how, :string)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.ConversationStore.ContextInjection do
  @moduledoc "One blob the memory agent put in front of the brain for a turn, with its reason (spec §5)."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_context_injection" do
    field(:retrieval_run, :map, load_in_query: false)
    field(:resident_id, :binary_id, primary_key: true)
    field(:turn_ref, :string, primary_key: true)
    field(:position, :integer, primary_key: true)
    field(:account_id, :binary_id)
    field(:session_key, :string)
    field(:label, :string)
    field(:tokens, :integer)
    field(:reason_digest, :string)
    field(:cites, {:array, :string})
    field(:verified_only, :boolean, default: false)
    field(:chars, :integer)
    field(:digest, :string)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.ConversationStore.ContextText do
  @moduledoc "A resident's context text, stored once under its hash (kumbukumbu#174)."
  use Ecto.Schema

  @primary_key false
  schema "kumbukumbu_context_text" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:digest, :string, primary_key: true)
    field(:text, :binary)
    field(:at, :utc_datetime_usec)
  end
end

# A coder's conversation (kumbukumbu#169-#171): its turns, delegations,
# attempt lines, settlements and the wakes issued for its letters.

defmodule Oneiroi.Kumbukumbu.ConversationStore.Turn do
  @moduledoc "A started turn (kumbukumbu#169, #170): what its runtime reported, who spoke, the lease's hash, and how it ended."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_turn" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:session_key, :string, primary_key: true)
    field(:turn_ref, :string, primary_key: true)
    field(:runtime_turn_id, :string)
    field(:model, :string)
    field(:speaker, :string)
    field(:wake_id, :string)
    field(:lease_id, :string)
    field(:surface_kind, :string)
    field(:started_at, :utc_datetime_usec)
    field(:closed_how, :string)
    field(:closed_at, :utc_datetime_usec)
    field(:ending, :string)
    field(:reply_unavailable, :boolean, default: false)
    field(:stopped, :string)
    field(:dropped_call, :string)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.ConversationStore.Delegation do
  @moduledoc "A secondary run registered against a turn lease (kumbukumbu#170), and its end."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_delegation" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:delegation_id, :string, primary_key: true)
    field(:session_key, :string)
    field(:turn_ref, :string)
    field(:lease_id, :string)
    field(:household, :string)
    field(:task, :integer)
    field(:act, :string)
    field(:runtime, :string)
    field(:worktree, :string)
    field(:started_at, :utc_datetime_usec)
    field(:recorded_end_at, :utc_datetime_usec)
    field(:model, :string)
    field(:started, :utc_datetime_usec)
    field(:ended, :utc_datetime_usec)
    field(:outcome, :string)
    field(:reason, :string)
    field(:reset, :utc_datetime_usec)
    field(:brief, :string)
    field(:final_message, :string)
    field(:worker_session_id, :string)
    field(:worker_turn_id, :string)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.ConversationStore.Attempt do
  @moduledoc "One line of a turn's local attempt record (kumbukumbu#171)."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_attempt" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:session_key, :string, primary_key: true)
    field(:runtime_turn_id, :string, primary_key: true)
    field(:seq, :integer, primary_key: true)
    field(:status, :string)
    field(:error, :string)
    field(:agent_id, :string)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.ConversationStore.Settlement do
  @moduledoc "A runtime turn's settlement (kumbukumbu#171): its terminal and count, and the verdict once every counted line arrived."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_settlement" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:session_key, :string, primary_key: true)
    field(:runtime_turn_id, :string, primary_key: true)
    field(:turn_ref, :string)
    field(:terminal, :string)
    field(:n, :integer)
    field(:verdict, :string)
    field(:reset, :utc_datetime_usec)
    field(:settled_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.ConversationStore.Wake do
  @moduledoc "A wake or Stop continuation issued for a letter (kumbukumbu#169), by its nonce's hash, and the turn that answered it."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_wake" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:wake_id, :string, primary_key: true)
    field(:session_key, :string)
    field(:nonce_hash, :string)
    field(:letter, :integer)
    field(:via, :string)
    field(:issued_at, :utc_datetime_usec)
    field(:answered_turn_ref, :string)
    field(:answered_session_key, :string)
    field(:answered_at, :utc_datetime_usec)
    field(:superseded_by, :string)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.ConversationStore.TurnSurface do
  @moduledoc "A resident turn's opening kind and scheduled tool additions, fixed by its ref."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_turn_surface" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:session_key, :string, primary_key: true)
    field(:turn_ref, :string, primary_key: true)
    field(:kind, :string)
    field(:opened_at, :utc_datetime_usec)
    field(:additions, {:array, :string}, default: [])
    field(:presentations, {:array, :map})
    field(:surface_digest, :string)
    field(:capture_model, :string)
  end
end

defmodule Oneiroi.Kumbukumbu.ConversationStore.ReachEvidence do
  @moduledoc "Structured reach and build facts recorded for one captured turn."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_reach_evidence" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:turn_ref, :string, primary_key: true)
    field(:session_key, :string)
    field(:evidence, :map)
    field(:reading, :string)
    field(:list_used, {:array, :string}, default: [])
    field(:text_used, {:array, :string}, default: [])
    field(:at, :utc_datetime_usec)
  end
end
