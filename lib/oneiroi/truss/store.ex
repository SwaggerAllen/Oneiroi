defmodule Oneiroi.Truss.Store do
  @moduledoc """
  The truss system's tables and their queries: registered daemons and
  their presence, the coders each reports, permission prompts as they
  stand, and what each daemon's messages caused (the replay record,
  truss#4). Callers set the scope; nothing here does.
  """
  import Ecto.Query, only: [from: 2]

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
      field(:act, :integer)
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

  # Daemons

  def daemons(account_id),
    do:
      Repo.all(from(d in Daemon, where: d.account_id == ^account_id, order_by: [asc: d.machine]))

  def daemon(token_hash), do: Repo.get(Daemon, token_hash)

  def insert_daemon!(%Daemon{} = d), do: Repo.insert!(d)

  def delete_daemon(token_hash) do
    {n, _} = Repo.delete_all(from(d in Daemon, where: d.token_hash == ^token_hash))
    Repo.delete_all(from(c in Coder, where: c.token_hash == ^token_hash))
    n
  end

  def update_daemon(token_hash, changes) do
    {n, _} = Repo.update_all(from(d in Daemon, where: d.token_hash == ^token_hash), set: changes)
    n
  end

  # Coders

  def coders(token_hash),
    do: Repo.all(from(c in Coder, where: c.token_hash == ^token_hash))

  def coders_of_account(account_id),
    do: Repo.all(from(c in Coder, where: c.account_id == ^account_id))

  def replace_coders(account_id, token_hash, coders, at) do
    Repo.delete_all(from(c in Coder, where: c.token_hash == ^token_hash))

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

  def insert_prompt(%Prompt{} = p),
    do: Repo.insert(p, on_conflict: :nothing, conflict_target: [:request_id])

  def update_prompt(request_id, changes) do
    {n, _} =
      Repo.update_all(from(p in Prompt, where: p.request_id == ^request_id), set: changes)

    n
  end

  def waiting_prompts(resident_id),
    do:
      Repo.all(
        from(p in Prompt,
          where: p.resident_id == ^resident_id and p.state in ["waiting", "answered"],
          order_by: [asc: p.requested_at]
        )
      )

  def unacked_answers(token_hash),
    do:
      Repo.all(
        from(p in Prompt,
          where:
            p.token_hash == ^token_hash and p.state == "answered" and
              not p.answer_acked and not is_nil(p.answer_msg_id),
          order_by: [asc: p.requested_at]
        )
      )

  def mark_answer_acked(token_hash, msg_id) do
    {n, _} =
      Repo.update_all(
        from(p in Prompt, where: p.token_hash == ^token_hash and p.answer_msg_id == ^msg_id),
        set: [answer_acked: true]
      )

    n
  end

  def overdue_prompts(before),
    do:
      Repo.all(
        from(p in Prompt,
          where: p.state in ["waiting", "answered"] and p.expires_at < ^before
        )
      )

  # Replay

  def received(token_hash, msg_id),
    do: Repo.get_by(Received, token_hash: token_hash, msg_id: msg_id)

  def record_received(%Received{} = r),
    do: Repo.insert(r, on_conflict: :nothing, conflict_target: [:token_hash, :msg_id])

  def set_reply(token_hash, msg_id, reply) do
    {n, _} =
      Repo.update_all(
        from(r in Received, where: r.token_hash == ^token_hash and r.msg_id == ^msg_id),
        set: [reply: reply]
      )

    n
  end

  def prune_received(before) do
    {n, _} = Repo.delete_all(from(r in Received, where: r.at < ^before))
    n
  end
end
