# The conversation aggregate's rows (`conversation-<resident_id>`):
# sessions, their messages, the capture failures and the context
# injected into each turn.

defmodule Oneiroi.Kumbukumbu.Store.Session do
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
    field(:open_turn_at, :utc_datetime_usec)
    # The conversation's current domain (kumbukumbu#72): the last one a
    # party named (`current_set`), which every untagged message after it
    # takes; before any, the opening `domain`.
    field(:current_person, :string)
    field(:current_domain, :string)
    field(:current_set, :boolean, default: false)
    field(:current_turn_ref, :string)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.Store.Message do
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

defmodule Oneiroi.Kumbukumbu.Store.ThreadReply do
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

defmodule Oneiroi.Kumbukumbu.Store.CaptureFailure do
  @moduledoc "A turn an adapter could not deliver whole, until retried or marked lost."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_capture_failure" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:turn_ref, :string, primary_key: true)
    field(:account_id, :binary_id)
    field(:session_key, :string)
    field(:reason, :string)
    field(:failed_at, :utc_datetime_usec)
    field(:resolved_at, :utc_datetime_usec)
    field(:how, :string)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.Store.ContextInjection do
  @moduledoc "One blob the memory agent put in front of the brain for a turn, with its reason (spec §5)."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_context_injection" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:turn_ref, :string, primary_key: true)
    field(:position, :integer, primary_key: true)
    field(:account_id, :binary_id)
    field(:session_key, :string)
    field(:label, :string)
    field(:tokens, :integer)
    field(:reason, :string)
    field(:text, :string)
    field(:chars, :integer)
    field(:digest, :string)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end
