defmodule Oneiroi.Truss.Permissions do
  @moduledoc """
  The phone permission path's platform end (truss#6): a prompt a daemon
  forwards is placed (whose coder, which role, which turn and step) and
  recorded; it waits on the witness's bell with Allow and Deny; his first
  answer goes back to the daemon with the request's id and nonce; the
  daemon's report settles it. A prompt its daemon never settles expires
  here `TRUSS_PERMISSION_EXPIRY_SECONDS` after it arrived, plus a minute's
  grace, as denied. Nothing typed, written or said anywhere is an answer:
  only a matched message is.
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Notices
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Config
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Truss.Commands
  alias Oneiroi.Truss.Error
  alias Oneiroi.Truss.Router
  alias Oneiroi.Truss.Store
  alias Oneiroi.Truss.Store.Prompt
  alias Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Subject

  # A daemon that never reports gets this long past the expiry before the
  # platform settles its prompt itself (contract §11.24).
  @grace_seconds 60

  @doc "The grace past the expiry before the platform settles a prompt its daemon never reported."
  @spec grace_seconds() :: pos_integer()
  def grace_seconds, do: @grace_seconds

  @doc """
  Records a prompt the daemon forwarded. `{:ok, prompt}`, or `{:error, e}`
  when it cannot be placed (no coder of the account with that slug).
  A repeat of a recorded prompt is `{:ok, prompt}` and records nothing. A
  secondary's subject that does not resolve is `{:denied, answer}`: the
  platform's own deny, to send back as this message's reply.
  """
  def request(account_id, token_hash, %Message.PermissionRequest{} = m) do
    case Scope.account(account_id, fn -> Store.prompt(m.request_id) end) do
      %Prompt{account_id: ^account_id} = prompt ->
        {:ok, prompt}

      %Prompt{} ->
        {:error,
         Error.new(:truss_request_invalid, :truss_permission_request_taken,
           refusal: "request_taken"
         )}

      nil ->
        place(account_id, token_hash, m)
    end
  end

  defp place(account_id, token_hash, m) do
    with {:ok, resident_id} <- resident(account_id, m.slug) do
      case subject(resident_id, m.subject) do
        {:ok, placed} -> record(account_id, token_hash, resident_id, placed, m)
        {:deny, reason} -> deny(account_id, token_hash, resident_id, m, reason)
      end
    end
  end

  defp record(account_id, token_hash, resident_id, placed, m) do
    begin(account_id, token_hash, resident_id, placed, m, fn prompt ->
      ring(resident_id, prompt.request_id)
      # Rung once, content-free, when the prompt first stands.
      Gaia.notify(account_id)
      {:ok, prompt}
    end)
  end

  # The platform's own answer (truss#4): deny, only for a secondary's
  # subject that does not resolve. Recorded, never shown on the bell.
  defp deny(account_id, token_hash, resident_id, m, reason) do
    placed = %{
      role: "secondary",
      session_key: nil,
      turn_ref: nil,
      delegation_id: m.subject.delegation_id,
      household: nil,
      task: nil,
      act: nil
    }

    begin(account_id, token_hash, resident_id, placed, m, fn prompt ->
      with {:ok, _} <-
             Router.dispatch_sited(%Commands.AnswerPermission{
               actor: Actor.platform(),
               at: Clock.now(),
               id: prompt.request_id,
               decision: "deny",
               answered_by: "platform",
               reason: reason
             }) do
        # The answer is this message's reply: sent on the daemon's own
        # socket and replayed with it on a repeat (truss#4).
        {:denied, record_answer(prompt, "deny", "platform", reason)}
      end
    end)
  end

  # Records the prompt (its event, then its row), then `then` with it.
  defp begin(account_id, token_hash, resident_id, placed, m, then) do
    now = Clock.now()

    command =
      struct(
        Commands.RequestPermission,
        Map.merge(placed, %{
          actor: Actor.new(:resident, resident_id),
          at: now,
          id: m.request_id,
          account_id: account_id,
          resident_id: resident_id,
          slug: m.slug,
          runtime: m.runtime,
          tool: m.tool,
          summary: m.summary,
          nonce_hash: hash(m.nonce)
        })
      )

    with {:ok, _events} <- Router.dispatch_sited(command) do
      prompt =
        struct(
          Prompt,
          Map.merge(placed, %{
            request_id: m.request_id,
            account_id: account_id,
            resident_id: resident_id,
            token_hash: token_hash,
            nonce: m.nonce,
            slug: m.slug,
            runtime: m.runtime,
            tool: m.tool,
            summary: m.summary,
            state: "waiting",
            requested_at: now,
            expires_at: DateTime.add(now, expiry_seconds(), :second)
          })
        )

      {:ok, _} = Scope.account(account_id, fn -> Store.insert_prompt(prompt) end)
      then.(prompt)
    end
  end

  # A primary's subject names its conversation and the platform's turn
  # ref, and its step is its conversation's binding. A secondary's resolves through its run's registration
  # (kumbukumbu#170): the primary turn and step of the lease that
  # registered it, even after that turn ended; a delegation with no
  # registration, or one already ended, is denied by the platform.
  # A primary's step is the one its conversation is bound to (sunna#219),
  # or none.
  defp subject(resident_id, %Subject.Primary{session_key: key, turn_id: turn_ref}) do
    step = Sunna.coder_step(resident_id, key) || %{}

    {:ok,
     %{
       role: "primary",
       session_key: key,
       turn_ref: turn_ref,
       delegation_id: nil,
       household: step[:household_id],
       task: step[:task],
       act: step[:act]
     }}
  end

  defp subject(resident_id, %Subject.Secondary{delegation_id: id}) do
    case Kumbukumbu.delegation(resident_id, id) do
      nil ->
        {:deny, "unknown_delegation"}

      %{outcome: outcome} when not is_nil(outcome) ->
        {:deny, "delegation_ended"}

      d ->
        {:ok,
         %{
           role: "secondary",
           session_key: d.session_key,
           turn_ref: d.turn_ref,
           delegation_id: id,
           household: d.household,
           task: d.task,
           act: d.act && to_string(d.act)
         }}
    end
  end

  @doc """
  The witness's answer. `{:ok, outcome}`: `sent` when it was the first
  and went to the daemon; `superseded` after another answer; `expired`
  or `answered_at_machine` when the prompt had settled so.
  """
  def answer(account_id, request_id, decision, %Actor{} = actor) do
    with %Prompt{account_id: ^account_id} = prompt <-
           Scope.account(account_id, fn -> Store.prompt(request_id) end),
         {:ok, [event]} <-
           Router.dispatch_sited(%Commands.AnswerPermission{
             actor: actor,
             at: Clock.now(),
             id: request_id,
             decision: decision,
             answered_by: "witness",
             reason: nil
           }) do
      case event.reason do
        nil -> {:ok, send_answer(prompt, decision, "witness", nil)}
        late -> {:ok, late}
      end
    else
      {:error, _} = error ->
        error

      _absent ->
        {:error,
         Error.new(:truss_no_such_request, :truss_permissions_answer_absent,
           refusal: "no_such_request"
         )}
    end
  end

  defp send_answer(%Prompt{} = prompt, decision, answered_by, reason) do
    deliver(prompt.token_hash, record_answer(prompt, decision, answered_by, reason))
    ring(prompt.resident_id, prompt.request_id)
    "sent"
  end

  defp record_answer(%Prompt{} = prompt, decision, answered_by, reason) do
    msg_id = uuid()

    Scope.account(prompt.account_id, fn ->
      Store.update_prompt(prompt.request_id,
        state: "answered",
        decision: decision,
        answered_by: answered_by,
        reason: reason,
        answer_msg_id: msg_id,
        answer_acked: false
      )
    end)

    answer_message(%{prompt | answer_msg_id: msg_id}, decision, answered_by, reason)
  end

  @doc "The `permission_answer` an answered prompt carries, re-sent until acknowledged."
  @spec answer_message(Prompt.t(), String.t(), String.t(), String.t() | nil) ::
          Message.PermissionAnswer.t()
  def answer_message(%Prompt{} = p, decision, answered_by, reason) do
    %Message.PermissionAnswer{
      msg_id: p.answer_msg_id,
      request_id: p.request_id,
      nonce: p.nonce,
      decision: decision,
      answered_by: answered_by,
      reason: reason
    }
  end

  @doc "The answers a daemon has not acknowledged, to send again on its reconnect."
  def unacked(account_id, token_hash) do
    Scope.account(account_id, fn -> Store.unacked_answers(token_hash) end)
    |> Enum.filter(&is_binary(&1.nonce))
    |> Enum.map(&answer_message(&1, &1.decision, &1.answered_by, &1.reason))
  end

  @doc "A daemon acknowledged one of the platform's messages."
  def acked(account_id, token_hash, msg_id),
    do: Scope.account(account_id, fn -> Store.mark_answer_acked(token_hash, msg_id) end)

  @doc "The daemon's report of what came of a prompt: it settles it (truss#6)."
  def settle(account_id, token_hash, %Message.PermissionResult{request_id: id, outcome: outcome}) do
    case Scope.account(account_id, fn -> Store.prompt(id) end) do
      %Prompt{account_id: ^account_id, token_hash: ^token_hash} = prompt ->
        settled(prompt, outcome, Actor.new(:hands, "truss:" <> token_hash))

      _other ->
        {:error,
         Error.new(:truss_no_such_request, :truss_permissions_settle_absent,
           refusal: "no_such_request"
         )}
    end
  end

  defp settled(%Prompt{} = prompt, outcome, actor) do
    with {:ok, _} <-
           Router.dispatch_sited(%Commands.SettlePermission{
             actor: actor,
             at: Clock.now(),
             id: prompt.request_id,
             outcome: outcome
           }) do
      Scope.account(prompt.account_id, fn ->
        Store.update_prompt(prompt.request_id,
          state: "settled",
          outcome: outcome,
          nonce: nil,
          settled_at: Clock.now()
        )
      end)

      ring(prompt.resident_id, prompt.request_id)
      :ok
    end
  end

  @doc """
  Settles as expired every prompt its daemon left unreported past the
  expiry and the grace; returns how many.
  """
  def expire_overdue do
    before = DateTime.add(Clock.now(), -@grace_seconds, :second)
    overdue = Scope.platform(fn -> Store.overdue_prompts(before) end)

    Enum.count(overdue, fn prompt ->
      case settled(prompt, "expired", Actor.platform()) do
        :ok ->
          true

        {:error, e} ->
          Logger.warning("truss: an overdue prompt was not settled", Oneiroi.Error.metadata(e))
          false
      end
    end)
  end

  @doc "Expires every prompt still waiting of the delegations a daemon's hello no longer lists."
  def expire_delegations(account_id, ids) do
    Scope.account(account_id, fn -> Store.waiting_for_delegations(ids) end)
    |> Enum.each(&settled(&1, "expired", Actor.platform()))
  end

  @doc "The prompts waiting on the witness for a resident's coders, oldest first."
  def waiting(resident_id) do
    Scope.resident(resident_id, fn -> Store.waiting_prompts(resident_id) end)
    |> Enum.filter(&(&1.state == "waiting"))
  end

  @doc "The expiry, in seconds, as set."
  @spec expiry_seconds() :: pos_integer()
  def expiry_seconds, do: Config.fetch!(:truss, :permission_expiry_seconds)

  defp resident(account_id, slug) do
    case Enum.find(AgathosDaimon.for_witness(account_id), &(&1.slug == slug)) do
      %{id: id} ->
        {:ok, id}

      nil ->
        {:error,
         Error.new(:truss_request_invalid, :truss_permission_unknown_coder,
           refusal: "unknown_coder",
           slug: slug
         )}
    end
  end

  # The bell's open screens hear the change notice and read again.
  defp ring(resident_id, request_id) do
    PubSub.broadcast(
      :apsu,
      :notices,
      {resident_id,
       %{kind: "TrussPermission", stream: "truss", ref: request_id, position: Notices.head()}}
    )
  end

  defp deliver(token_hash, message),
    do: PubSub.broadcast(:truss, :daemons, {:send, token_hash, message})

  defp hash(raw), do: :crypto.hash(:sha256, raw) |> Base.encode16(case: :lower)

  @doc false
  def uuid, do: Ecto.UUID.generate()
end
