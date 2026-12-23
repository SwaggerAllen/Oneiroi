defmodule Oneiroi.Truss.Store do
  @moduledoc """
  The truss system's tables and their queries: registered daemons and
  their presence, the coders each reports, permission prompts as they
  stand, and what each daemon's messages caused (the replay record,
  truss#4). Callers set the scope; nothing here does.
  """
  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 1]

  alias Oneiroi.Repo

  defmodule Daemon do
    @moduledoc "A registered daemon: its token's hash, machine, pinned id and presence."
    use Ecto.Schema
    @primary_key false
    schema "truss_daemon" do
      field(:token_hash, :string, primary_key: true)
      field(:account_id, :binary_id)
      field(:machine, :string)
      field(:daemon_id, :string)
      field(:version, :string)
      field(:online, :boolean, default: false)
      field(:since, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Coder do
    @moduledoc "A primary coder a daemon reports, as of its last hello or state."
    use Ecto.Schema
    @primary_key false
    schema "truss_coder" do
      field(:account_id, :binary_id)
      field(:token_hash, :string, primary_key: true)
      field(:slug, :string, primary_key: true)
      field(:runtime, :string, primary_key: true)
      field(:session_key, :string)
      field(:idle, :boolean)
      field(:seen_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Prompt do
    @moduledoc "A permission prompt as it stands; the raw nonce only until it settles."
    use Ecto.Schema
    @primary_key false
    schema "truss_permission" do
      field(:request_id, :string, primary_key: true)
      field(:account_id, :binary_id)
      field(:resident_id, :binary_id)
      field(:token_hash, :string)
      field(:nonce, :string)
      field(:slug, :string)
      field(:runtime, :string)
      field(:tool, :string)
      field(:summary, :string)
      field(:role, :string)
      field(:session_key, :string)
      field(:turn_ref, :string)
      field(:delegation_id, :string)
      field(:household, :string)
      field(:task, :integer)
      field(:act, :string)
      # waiting | answered | settled
      field(:state, :string)
      field(:decision, :string)
      field(:answered_by, :string)
      field(:reason, :string)
      field(:answer_msg_id, :string)
      field(:answer_acked, :boolean, default: false)
      field(:outcome, :string)
      field(:requested_at, :utc_datetime_usec)
      field(:expires_at, :utc_datetime_usec)
      field(:settled_at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Received do
    @moduledoc "A daemon's message handled once, with the reply it caused, kept a day."
    use Ecto.Schema
    @primary_key false
    schema "truss_received" do
      field(:account_id, :binary_id)
      field(:token_hash, :string, primary_key: true)
      field(:msg_id, :string, primary_key: true)
      field(:reply, :string)
      field(:at, :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
  end

  defmodule Wake do
    @moduledoc "A wake sent for a held letter, until answered (truss#5)."
    use Ecto.Schema
    @primary_key false
    schema "truss_wake" do
      field(:wake_id, :string, primary_key: true)
      field(:account_id, :binary_id)
      field(:resident_id, :binary_id)
      field(:token_hash, :string)
      field(:slug, :string)
      field(:runtime, :string)
      field(:session_key, :string)
      field(:letter, :integer)
      field(:msg_id, :string)
      field(:acked, :boolean, default: false)
      field(:attempts, {:array, :string}, default: [])
      field(:reported_key, :string)
      # nil while unanswered; then a wake_result outcome
      field(:outcome, :string)
      field(:sent_at, :utc_datetime_usec)
      field(:answered_at, :utc_datetime_usec)
      # A null-key wake answered no_session: the pending steps it parked,
      # `<household>/<task>/<act>` (truss#10).
      field(:parked_steps, {:array, :string}, default: [])
    end

    @type t :: %__MODULE__{}
  end

  # Daemons

  def daemons(account_id),
    do:
      Repo.all(from(d in Daemon, where: d.account_id == ^account_id, order_by: [asc: d.machine]))

  def daemon(token_hash), do: Repo.get(Daemon, token_hash)

  def insert_daemon!(%Daemon{} = d), do: Repo.insert!(d)

  def delete_daemon(token_hash) do
    {n, _} =
      Repo.delete_all(
        from(d in Daemon, where: ^tenant(:account_id), where: d.token_hash == ^token_hash)
      )

    Repo.delete_all(
      from(c in Coder, where: ^tenant(:account_id), where: c.token_hash == ^token_hash)
    )

    n
  end

  def update_daemon(token_hash, changes) do
    {n, _} =
      Repo.update_all(
        from(d in Daemon, where: ^tenant(:account_id), where: d.token_hash == ^token_hash),
        set: changes
      )

    n
  end

  # Coders

  def coders(token_hash),
    do:
      Repo.all(from(c in Coder, where: ^tenant(:account_id), where: c.token_hash == ^token_hash))

  def coders_of_account(account_id),
    do: Repo.all(from(c in Coder, where: c.account_id == ^account_id))

  def replace_coders(account_id, token_hash, coders, at) do
    Repo.delete_all(
      from(c in Coder, where: ^tenant(:account_id), where: c.token_hash == ^token_hash)
    )

    rows =
      for c <- coders,
          do: %{
            account_id: account_id,
            token_hash: token_hash,
            slug: c.slug,
            runtime: c.runtime,
            session_key: c.session_key,
            idle: c.idle,
            seen_at: at
          }

    {n, _} = Repo.insert_all(Coder, rows)
    n
  end

  def put_coder(%Coder{} = c) do
    Repo.insert!(c,
      on_conflict: {:replace, [:session_key, :idle, :seen_at]},
      conflict_target: [:token_hash, :slug, :runtime]
    )
  end

  # Prompts

  def prompt(request_id), do: Repo.get(Prompt, request_id)

  def insert_wake!(%Wake{} = w), do: Repo.insert!(w)
  def wake(wake_id), do: Repo.get(Wake, wake_id)

  def update_wake(wake_id, changes) do
    {n, _} =
      Repo.update_all(
        from(w in Wake,
          where: ^tenant(:both),
          where: w.wake_id == ^wake_id and is_nil(w.outcome)
        ),
        set: changes
      )

    n
  end

  # Serialize the final send check with a daemon result that can park
  # the pending bindings. Both callers hold the account transaction.
  def lock_pending_wakes(resident_id) do
    Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
      "truss:pending-wake:#{resident_id}"
    ])
  end

  def pending_wake_count(resident_id, letter) do
    Repo.aggregate(
      from(w in Wake,
        where: w.resident_id == ^resident_id and is_nil(w.session_key) and w.letter == ^letter
      ),
      :count
    )
  end

  # The wakes standing for a conversation's letters: unanswered, or typed
  # or started (the turn they began reads the letter).
  def standing_wakes(resident_id, session_key),
    do:
      Repo.all(
        from(w in Wake,
          where:
            w.resident_id == ^resident_id and w.session_key == ^session_key and
              (is_nil(w.outcome) or w.outcome in ["typed", "started"])
        )
      )

  def expire_keyed_wakes(resident_id, key, before) do
    Repo.update_all(
      from(w in Wake,
        where:
          w.resident_id == ^resident_id and w.session_key == ^key and
            is_nil(w.outcome) and w.sent_at < ^before
      ),
      set: [outcome: "superseded"]
    )
  end

  # The daemon can report typed or started before the platform accepts
  # the nonce. Retire those standing wakes too, so they cannot suppress a
  # fresh wake if the same conversation takes the slot again.
  def supersede_keyed_wakes(resident_id, key) when is_binary(key) do
    Repo.update_all(
      from(w in Wake,
        where:
          w.resident_id == ^resident_id and w.session_key == ^key and
            (is_nil(w.outcome) or w.outcome in ["typed", "started"])
      ),
      set: [outcome: "superseded"]
    )

    :ok
  end

  def keyed_standing?(resident_id, key, letter, attempts) do
    standing_wakes(resident_id, key)
    |> Enum.any?(fn wake ->
      if attempts == [],
        do: wake.letter == letter,
        else: Enum.any?(wake.attempts, &(&1 in attempts))
    end)
  end

  def insert_wake(%Wake{session_key: key} = wake) when is_binary(key) do
    # A letter event, a reconnect and the periodic check can race. Keep
    # the decision and its row together under the same conversation lock.
    Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
      "truss:wake:#{wake.resident_id}:#{key}"
    ])

    if keyed_standing?(wake.resident_id, key, wake.letter, wake.attempts) do
      :standing
    else
      {:ok, _} = Repo.insert(wake)
      :ok
    end
  end

  # A wake inserted unless one with no session key already stands for
  # the resident (truss#10's one standing, held by a unique index):
  # `{:ok, wake}` or `:standing`.
  def insert_wake(%Wake{} = w) do
    {:ok, _} =
      Repo.insert(w,
        on_conflict: :nothing,
        conflict_target:
          {:unsafe_fragment, ~s|("resident_id") WHERE session_key IS NULL AND outcome IS NULL|}
      )

    if Repo.get(Wake, w.wake_id), do: :ok, else: :standing
  end

  # Her null-key wakes standing: sent and unanswered (truss#10).
  def standing_null_wakes(resident_id),
    do:
      Repo.all(
        from(w in Wake,
          where: w.resident_id == ^resident_id and is_nil(w.session_key) and is_nil(w.outcome)
        )
      )

  # Her null-key wakes parked on some steps (truss#10).
  def parked_null_wakes(resident_id),
    do:
      Repo.all(
        from(w in Wake,
          where:
            w.resident_id == ^resident_id and is_nil(w.session_key) and
              w.outcome == "no_session" and w.parked_steps != ^[],
          order_by: [desc: w.answered_at]
        )
      )

  # A lifted consideration's new wake: no earlier park holds.
  def unpark(resident_id) do
    {n, _} =
      Repo.update_all(
        from(w in Wake,
          where: w.resident_id == ^resident_id and is_nil(w.session_key) and w.parked_steps != ^[]
        ),
        set: [parked_steps: []]
      )

    n
  end

  # A null-key wake unanswered since before `before` stands no longer.
  def supersede_stale_null_wakes(resident_id, before) do
    {n, _} =
      Repo.update_all(
        from(w in Wake,
          where:
            w.resident_id == ^resident_id and is_nil(w.session_key) and is_nil(w.outcome) and
              w.sent_at < ^before
        ),
        set: [outcome: "superseded"]
      )

    n
  end

  def unacked_wakes(token_hash),
    do:
      Repo.all(
        from(w in Wake,
          where: ^tenant(:both),
          where: w.token_hash == ^token_hash and not w.acked and is_nil(w.outcome),
          order_by: [asc: w.sent_at]
        )
      )

  def mark_wake_acked(token_hash, msg_id) do
    {n, _} =
      Repo.update_all(
        from(w in Wake,
          where: ^tenant(:both),
          where:
            w.token_hash == ^token_hash and w.msg_id == ^msg_id and
              is_nil(w.outcome)
        ),
        set: [acked: true]
      )

    n
  end

  def attempt_wakes(resident_id, attempts) do
    Repo.all(
      from(w in Wake,
        where:
          w.resident_id == ^resident_id and
            fragment("? && ?", w.attempts, type(^attempts, {:array, :string})),
        order_by: [desc: w.sent_at, desc: w.wake_id]
      )
    )
  end

  def online_idle_coders do
    Repo.all(
      # oneiroi:allow tenant_predicate: the wake pass reads every account's idle coders under the platform scope
      from(c in Coder,
        join: d in Daemon,
        on: d.token_hash == c.token_hash,
        where: d.online and c.idle
      )
    )
  end

  # A conversation's latest outcome, for the wrong-target bell. A
  # superseded wake with no answer instant still has a place in this order.
  def latest_wakes(resident_id),
    do:
      Repo.all(
        from(w in Wake,
          where: w.resident_id == ^resident_id and not is_nil(w.outcome),
          order_by: [desc: w.sent_at, desc: w.wake_id]
        )
      )

  # Replay

  def received(token_hash, msg_id),
    do:
      Repo.get_by(from(x in Received, where: ^tenant(:account_id)),
        token_hash: token_hash,
        msg_id: msg_id
      )

  def record_received(%Received{} = r),
    do: Repo.insert(r, on_conflict: :nothing, conflict_target: [:token_hash, :msg_id])

  def prune_received(before) do
    {n, _} =
      Repo.delete_all(from(r in Received, where: ^tenant(:account_id), where: r.at < ^before))

    n
  end
end
