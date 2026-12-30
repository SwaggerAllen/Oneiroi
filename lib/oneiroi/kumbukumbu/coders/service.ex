defmodule Oneiroi.Kumbukumbu.Coders.Service do
  @moduledoc """
  The coders subsystem's service behind its facade,
  `Oneiroi.Kumbukumbu.Coders`: a coder's runs, slots and sweeps.
  """

  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kumbukumbu.Coders.CoderSlots
  alias Oneiroi.Kumbukumbu.Conversation.Commands
  alias Oneiroi.Kumbukumbu.Error
  alias Oneiroi.Kumbukumbu.MemoryStream.Commands, as: MemoryCommands

  alias Oneiroi.Kumbukumbu.ConversationStore.{
    Attempt,
    Delegation,
    Session,
    Settlement,
    Turn,
    Wake
  }

  alias Oneiroi.Kumbukumbu.MemoryStore.HouseLetter

  alias Oneiroi.Kumbukumbu.Conversation
  alias Oneiroi.Kumbukumbu.MemoryStream
  alias Oneiroi.Kumbukumbu.Sessions
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @hex32 ~r/\A[0-9a-f]{32}\z/
  # The letter watch's bound (kumbukumbu#48), which a Stop continuation
  # shares so both runtimes are woken at the same rate.
  @wakes_per_hour 20
  @text_limit 200_000
  @cut_marker "\n[cut at 200,000 characters]"

  # ---- the turn start (kumbukumbu#169, #170) ----

  @doc """
  Starts a turn of `key` (kumbukumbu#169, #170). Closes the session's
  previous turn if still open (`next_turn`), matches a wake's nonce
  (the platform's words only on a match; a mismatch is his words, never
  an error), and mints a lease when the conversation is an adapter's in
  her primary coder's runtime. The lease is returned once and only its
  SHA-256 is recorded.
  """
  @spec start_turn(String.t(), String.t(), String.t(), Actor.t(), map()) ::
          {:ok, %{lease: String.t() | nil, speaker: :witness | :platform}} | {:error, term()}
  def start_turn(resident_id, key, turn_ref, %Actor{} = actor, attrs) when is_map(attrs) do
    CoderSlots.locked(resident_id, fn ->
      start_locked(resident_id, key, turn_ref, actor, attrs)
    end)
  end

  defp start_locked(resident_id, key, turn_ref, actor, attrs) do
    runtime = AgathosDaimon.coders(resident_id).primary

    with :ok <- reclaim(resident_id, key, runtime, actor) do
      started(resident_id, key, turn_ref, actor, attrs, runtime)
    end
  end

  # A displaced conversation that works while the slot's holder has gone
  # silent takes the slot back by the deliberate resume's path
  # (kumbukumbu/coders#3): its sweep moves the holder's bindings and unread
  # letters here, so the conversation doing the work is the one they
  # reach. Two conversations both working never trade it.
  defp reclaim(resident_id, key, runtime, actor) do
    if CoderSlots.reclaimable?(resident_id, session(resident_id, key), runtime),
      do: resume_locked(resident_id, key, actor),
      else: :ok
  end

  defp started(resident_id, key, turn_ref, actor, attrs, runtime) do
    session = session(resident_id, key)
    slot = CoderSlots.latest(resident_id, runtime)

    if match?(%{session_key: ^key}, slot), do: CoderSlots.recover(resident_id)

    with {:ok, wake} <- wake_for_turn(resident_id, key, attrs[:wake_nonce]) do
      lease = if lease_due?(session, runtime, slot), do: hex32()
      record_turn(resident_id, key, turn_ref, actor, attrs, wake, lease)
    end
  end

  defp record_turn(resident_id, key, turn_ref, actor, attrs, wake, lease) do
    command = %Commands.StartTurn{
      actor: actor,
      at: Clock.now(),
      id: Sessions.stream(resident_id, key),
      resident_id: resident_id,
      session_key: key,
      turn_ref: turn_ref,
      runtime_turn_id: bounded(attrs[:runtime_turn_id]),
      model: reported(attrs[:model]),
      speaker: if(wake, do: "platform", else: "witness"),
      wake_id: wake && wake.wake_id,
      lease_id: lease && sha(lease),
      surface_kind: attrs[:surface_kind]
    }

    with {:ok, _} <- Conversation.dispatch_sited(command),
         :ok <- answer_wake(resident_id, key, wake, turn_ref, actor) do
      {:ok, %{lease: lease, speaker: if(wake, do: :platform, else: :witness)}}
    end
  end

  defp lease_due?(%Session{key: key} = session, runtime, slot) do
    CoderSlots.eligible?(session, runtime) and (is_nil(slot) or slot.session_key == key)
  end

  defp lease_due?(nil, _runtime, _slot), do: false

  defp wake_for_turn(resident_id, key, nonce) do
    replacement = CoderSlots.supersession(resident_id, key)

    case wake_for(resident_id, key, nonce) do
      %Wake{superseded_by: bumped_to} = wake when is_binary(bumped_to) ->
        refused_wake(wake.letter, replacement || CoderSlots.target(resident_id, bumped_to))

      %Wake{session_key: ^key} = wake when not is_nil(replacement) ->
        refused_wake(wake.letter, replacement)

      %Wake{session_key: nil} when not is_nil(replacement) ->
        {:ok, nil}

      wake ->
        {:ok, wake}
    end
  end

  defp refused_wake(letter, %{session_key: key, title: title}) do
    line =
      "Oneiroi: letter ##{letter} went to #{title}; this conversation no longer receives letters."

    {:error,
     Error.new(:kumbukumbu_superseded_wake, :kumbukumbu_coders_superseded_wake,
       shown: %{
         refusal: "superseded_wake",
         session_key: key,
         title: title,
         letter: letter,
         line: line
       }
     )}
  end

  defp reported(model) when is_binary(model) do
    case String.trim(model) do
      "" -> nil
      m -> String.slice(m, 0, 128)
    end
  end

  defp reported(_none), do: nil

  defp bounded(id) when is_binary(id) and id != "", do: String.slice(id, 0, 128)
  defp bounded(_none), do: nil

  # The wake a nonce answers (kumbukumbu#169): issued for this resident,
  # by the nonce's hash, unanswered, and for this session or for none (a
  # pending binding's, whose conversation the daemon started).
  defp wake_for(resident_id, key, nonce) when is_binary(nonce) do
    if Regex.match?(@hex32, nonce) do
      hash = sha(nonce)

      Scope.resident(resident_id, fn ->
        Repo.one(
          from(w in Wake,
            where:
              w.resident_id == ^resident_id and w.nonce_hash == ^hash and
                is_nil(w.answered_at) and (is_nil(w.session_key) or w.session_key == ^key),
            limit: 1
          )
        )
      end)
    end
  end

  defp wake_for(_resident_id, _key, _nonce), do: nil

  defp answer_wake(_resident_id, _key, nil, _turn_ref, _actor), do: :ok

  defp answer_wake(resident_id, key, %Wake{wake_id: wake_id}, turn_ref, actor) do
    command = %MemoryCommands.AnswerWake{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      session_key: key,
      wake_id: wake_id,
      turn_ref: turn_ref
    }

    with {:ok, _} <- MemoryStream.dispatch_sited(command), do: :ok
  end

  # ---- the lease (kumbukumbu#170) ----

  @doc """
  The turn a lease was minted for, while that turn's conversation lives,
  or `unknown_lease` / `stale_lease` (kumbukumbu#170). The lease
  outlives its turn: it is stale only once its conversation has ended
  (its end recorded and not resumed, or superseded by a slot-taking),
  never because a later turn of the same conversation opened.
  """
  @spec lease_check(String.t(), String.t() | nil) ::
          {:ok, %{lease_id: String.t(), session_key: String.t(), turn_ref: String.t()}}
          | {:error, Error.t()}
  def lease_check(resident_id, lease) when is_binary(resident_id) and is_binary(lease) do
    if Regex.match?(@hex32, lease) do
      lease_id = sha(lease)

      turn =
        Scope.resident(resident_id, fn ->
          Repo.one(
            from(t in Turn, where: t.resident_id == ^resident_id and t.lease_id == ^lease_id)
          )
        end)

      check_lease_on_turn(resident_id, turn, lease_id)
    else
      unknown_lease()
    end
  end

  def lease_check(_resident_id, _lease), do: unknown_lease()

  defp check_lease_on_turn(_resident_id, nil, _lease_id), do: unknown_lease()

  defp check_lease_on_turn(resident_id, %Turn{} = turn, lease_id) do
    cond do
      CoderSlots.supersession(resident_id, turn.session_key) ->
        stale_lease(turn, "session_end")

      conversation_ended?(session(resident_id, turn.session_key)) ->
        stale_lease(turn, "session_end")

      # Her safe word stopped the minting turn (brain#98): its lease goes
      # with it, a brake no later turn of the conversation lifts.
      is_binary(turn.stopped) ->
        stale_lease(turn, turn.closed_how || "stop")

      true ->
        {:ok, %{lease_id: lease_id, session_key: turn.session_key, turn_ref: turn.turn_ref}}
    end
  end

  # The conversation's end (kumbukumbu#169, sunna#219): recorded and not
  # resumed since. A turn's own terminal is no end of its lease.
  defp conversation_ended?(%Session{ended_at: nil}), do: false
  defp conversation_ended?(_ended_or_gone), do: true

  defp stale_lease(turn, closed) do
    {:error,
     Error.new(:kumbukumbu_lease_stale, :kumbukumbu_coders_lease_stale,
       refusal: "stale_lease",
       turn_ref: turn.turn_ref,
       closed: closed,
       shown: %{refusal: "stale_lease", turn_ref: turn.turn_ref}
     )}
  end

  defp unknown_lease,
    do:
      {:error,
       Error.new(:kumbukumbu_lease_unknown, :kumbukumbu_coders_lease_unknown,
         refusal: "unknown_lease",
         shown: %{refusal: "unknown_lease"}
       )}

  @doc "Whether a started turn has no `TurnClosed` yet."
  @spec turn_open?(String.t(), String.t(), String.t()) :: boolean()
  def turn_open?(resident_id, key, turn_ref) do
    Scope.resident(resident_id, fn ->
      Repo.exists?(
        from(t in Turn,
          where:
            t.resident_id == ^resident_id and t.session_key == ^key and t.turn_ref == ^turn_ref and
              is_nil(t.closed_how)
        )
      )
    end)
  end

  @doc "Closes a started turn `how` (kumbukumbu#171's terminals); once a turn."
  @spec close_turn(String.t(), String.t(), String.t(), String.t(), Actor.t()) ::
          :ok | {:error, term()}
  def close_turn(resident_id, key, turn_ref, how, %Actor{} = actor) do
    command = %Commands.CloseTurn{
      actor: actor,
      at: Clock.now(),
      id: Sessions.stream(resident_id, key),
      resident_id: resident_id,
      session_key: key,
      turn_ref: turn_ref,
      how: how
    }

    with {:ok, _} <- Conversation.dispatch_sited(command), do: :ok
  end

  @doc "A turn's record (kumbukumbu#169): runtime's turn id, reported model, speaker, how it ended."
  @spec turn(String.t(), String.t(), String.t()) :: Turn.t() | nil
  def turn(resident_id, key, turn_ref) do
    Scope.resident(resident_id, fn ->
      Repo.one(
        from(t in Turn,
          where:
            t.resident_id == ^resident_id and t.session_key == ^key and t.turn_ref == ^turn_ref
        )
      )
    end)
  end

  @doc "The turn records of a session, by turn ref, under a scope (the transcript's turn facts)."
  @spec turns(Scope.t(), String.t()) :: %{String.t() => Turn.t()}
  def turns(scope, key) do
    Scope.run(scope, fn ->
      from(t in Turn, where: ^tenant(), where: t.session_key == ^key)
      |> Repo.all()
      |> Map.new(&{&1.turn_ref, &1})
    end)
  end

  @doc "The turn the runtime's own turn id names in a session, or nil."
  @spec turn_ref_of(String.t(), String.t(), String.t() | nil) :: String.t() | nil
  def turn_ref_of(resident_id, key, runtime_turn_id) when is_binary(runtime_turn_id) do
    Scope.resident(resident_id, fn ->
      Repo.one(
        from(t in Turn,
          where:
            t.resident_id == ^resident_id and t.session_key == ^key and
              t.runtime_turn_id == ^runtime_turn_id,
          select: t.turn_ref,
          limit: 1
        )
      )
    end)
  end

  def turn_ref_of(_resident_id, _key, _runtime_turn_id), do: nil

  # ---- the conversation's end and resume (kumbukumbu#169, sunna#219) ----

  @doc "Records a coder's conversation ended, closing its open turn `session_end`; once."
  @spec end_session(String.t(), String.t(), String.t() | nil, Actor.t()) ::
          :ok | {:error, term()}
  def end_session(resident_id, key, reason, %Actor{} = actor) do
    command = %Commands.EndSession{
      actor: actor,
      at: Clock.now(),
      id: Sessions.stream(resident_id, key),
      resident_id: resident_id,
      session_key: key,
      reason: if(is_binary(reason), do: String.slice(reason, 0, 200))
    }

    with {:ok, _} <- Conversation.dispatch_sited(command),
         do: clear_stops(resident_id, key)
  end

  @doc "Records an ended conversation resumed under its key; nothing when it never ended."
  @spec resume_session(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def resume_session(resident_id, key, %Actor{} = actor),
    do: CoderSlots.locked(resident_id, fn -> resume_locked(resident_id, key, actor) end)

  defp resume_locked(resident_id, key, actor) do
    command = %Commands.ResumeSession{
      actor: actor,
      at: Clock.now(),
      id: Sessions.stream(resident_id, key),
      resident_id: resident_id,
      session_key: key,
      coder_slot: true
    }

    with :ok <- recover_before_resume(resident_id, key),
         {:ok, events} <- Conversation.dispatch_sited(command) do
      claim_resumed_slot(resident_id, key, events)
    end
  end

  defp claim_resumed_slot(_resident_id, _key, []), do: :ok

  defp claim_resumed_slot(resident_id, key, _events) do
    with :ok <- CoderSlots.take(resident_id, key, "resumed") do
      CoderSlots.recover_holder(resident_id, key)
    end
  end

  # A prior sweep must end an old key before its deliberate resume can
  # take it back. Otherwise retrying the prior end would undo the resume.
  defp recover_before_resume(resident_id, key) do
    if CoderSlots.supersession(resident_id, key), do: CoderSlots.recover(resident_id), else: :ok
  end

  @doc "A conversation's runtime, the adapter that opened it, title, whether it ended and its open turn; nil for an unknown key."
  @spec conversation(String.t(), String.t()) ::
          %{
            runtime: String.t() | nil,
            adapter: String.t() | nil,
            title: String.t(),
            ended: boolean(),
            open_turn: String.t() | nil
          }
          | nil
  def conversation(resident_id, key) do
    case session(resident_id, key) do
      nil ->
        nil

      s ->
        %{
          runtime: s.runtime,
          adapter: s.adapter,
          title: Sessions.title(s),
          ended: not is_nil(s.ended_at),
          open_turn: open_turn_of(resident_id, key)
        }
    end
  end

  defp open_turn_of(resident_id, key) do
    Scope.resident(resident_id, fn ->
      Repo.one(
        from(t in Turn,
          where: t.resident_id == ^resident_id and t.session_key == ^key and is_nil(t.closed_how),
          order_by: [desc: t.started_at],
          select: t.turn_ref,
          limit: 1
        )
      )
    end)
  end

  @doc "Her open conversations in `runtime`: kind `adapter`, not ended, newest first."
  @spec open_coder_conversations(String.t(), String.t()) :: [map()]
  def open_coder_conversations(resident_id, runtime) do
    slot = CoderSlots.latest(resident_id, runtime)

    resident_id
    |> CoderSlots.eligible_sessions(runtime)
    |> Enum.filter(&(is_nil(slot) or &1.key == slot.session_key))
    |> Enum.map(fn s ->
      %{
        session_key: s.key,
        title: Sessions.title(s),
        label: s.label,
        last_at: Session.last_at(s)
      }
    end)
    |> Enum.sort_by(&DateTime.to_unix(&1.last_at, :microsecond), :desc)
  end

  # ---- delegations (kumbukumbu#170) ----

  @doc """
  Records a secondary run's start on the primary conversation's stream,
  with its own fresh id; the session and turn are the lease's, never the
  turn open now.
  """
  @spec start_delegation(String.t(), map(), Actor.t()) ::
          {:ok, %{delegation_id: String.t()}} | {:error, term()}
  def start_delegation(resident_id, attrs, %Actor{} = actor) when is_map(attrs) do
    id = Ecto.UUID.generate()

    command = %Commands.StartDelegation{
      actor: actor,
      at: Clock.now(),
      id: Sessions.stream(resident_id, attrs.session_key),
      resident_id: resident_id,
      session_key: attrs.session_key,
      delegation_id: id,
      turn_ref: attrs.turn_ref,
      lease_id: attrs.lease_id,
      household: attrs[:household],
      task: attrs[:task],
      act: attrs[:act],
      runtime: attrs[:runtime],
      worktree: attrs[:worktree]
    }

    with {:ok, _} <- Conversation.dispatch_sited(command), do: {:ok, %{delegation_id: id}}
  end

  @doc """
  Records a secondary run's end (kumbukumbu#170), keyed by its id and
  written once: a repeat answers the first end. `brief` and
  `final_message` are cut past 200,000 characters with a marker.
  """
  @spec end_delegation(String.t(), String.t(), map(), Actor.t()) ::
          {:ok, map()} | {:error, term()}
  def end_delegation(resident_id, delegation_id, attrs, %Actor{} = actor) when is_map(attrs) do
    case delegation(resident_id, delegation_id) do
      nil ->
        {:error,
         Error.new(:kumbukumbu_no_such_delegation, :kumbukumbu_coders_delegation_absent,
           delegation_id: delegation_id
         )}

      %{outcome: outcome} = d when is_binary(outcome) ->
        {:ok, Map.put(d, :first, false)}

      d ->
        command = %Commands.EndDelegation{
          actor: actor,
          at: Clock.now(),
          id: Sessions.stream(resident_id, d.session_key),
          resident_id: resident_id,
          session_key: d.session_key,
          delegation_id: delegation_id,
          model: reported(attrs[:model]),
          started: attrs[:started],
          ended: attrs[:ended],
          outcome: attrs[:outcome],
          reason: attrs[:reason],
          reset: attrs[:reset],
          brief: cut(attrs[:brief]),
          final_message: cut(attrs[:final_message]),
          worker_session_id: bounded(attrs[:worker_session_id]),
          worker_turn_id: bounded(attrs[:worker_turn_id])
        }

        with {:ok, _} <- Conversation.dispatch_sited(command),
             %{} = ended <- delegation(resident_id, delegation_id) do
          {:ok, Map.put(ended, :first, true)}
        end
    end
  end

  defp cut(text) when is_binary(text) do
    if String.length(text) > @text_limit,
      do: String.slice(text, 0, @text_limit) <> @cut_marker,
      else: text
  end

  defp cut(_none), do: nil

  @doc "Ends each listed run that is still open `abandoned` (kumbukumbu#170, truss#4)."
  @spec mark_abandoned(String.t(), [String.t()], Actor.t()) :: :ok
  def mark_abandoned(resident_id, ids, %Actor{} = actor) when is_list(ids) do
    now = Clock.now()

    for id <- ids, %{outcome: nil} <- [delegation(resident_id, id)] do
      end_delegation(resident_id, id, %{outcome: "abandoned", ended: now}, actor)
    end

    :ok
  end

  @doc "A delegation's record, its start and (once ended) its end; nil for an unknown id."
  @spec delegation(String.t(), String.t()) :: map() | nil
  def delegation(resident_id, delegation_id) when is_binary(delegation_id) do
    Scope.resident(resident_id, fn ->
      Repo.one(
        from(d in Delegation,
          where: d.resident_id == ^resident_id and d.delegation_id == ^delegation_id
        )
      )
    end)
    |> delegation_map()
  end

  def delegation(_resident_id, _id), do: nil

  @doc "Her runs registered and not yet ended, oldest first."
  @spec open_delegations(String.t()) :: [map()]
  def open_delegations(resident_id) do
    Scope.resident(resident_id, fn ->
      Repo.all(
        from(d in Delegation,
          where: d.resident_id == ^resident_id and is_nil(d.outcome),
          order_by: [asc: d.started_at]
        )
      )
    end)
    |> Enum.map(&delegation_map/1)
  end

  @doc "A step's runs, open and ended, oldest first."
  @spec delegations_for_step(String.t(), String.t(), pos_integer(), String.t()) :: [map()]
  def delegations_for_step(resident_id, household, task, act) do
    Scope.resident(resident_id, fn ->
      Repo.all(
        from(d in Delegation,
          where:
            d.resident_id == ^resident_id and d.household == ^household and d.task == ^task and
              d.act == ^act,
          order_by: [asc: d.started_at]
        )
      )
    end)
    |> Enum.map(&delegation_map/1)
  end

  defp delegation_map(nil), do: nil

  defp delegation_map(%Delegation{} = d) do
    d
    |> Map.from_struct()
    |> Map.drop([:__meta__, :resident_id])
  end

  # ---- a coder's permission prompts (truss#6) ----

  @permission_fields ~w(request_id record turn_ref household task act role delegation_id runtime tool summary decision answered_by reason outcome)a

  @doc """
  Records a stage of a coder's permission prompt on the conversation its
  turn is in (truss#6, kumbukumbu#170), once per `record` key.
  """
  @spec record_permission(String.t(), String.t(), map(), Actor.t()) :: :ok | {:error, term()}
  def record_permission(resident_id, stage, attrs, %Actor{} = actor) when is_map(attrs) do
    command =
      struct(
        Commands.RecordPermission,
        Map.merge(Map.take(attrs, @permission_fields), %{
          actor: actor,
          at: Clock.now(),
          id: Sessions.stream(resident_id, attrs.session_key),
          resident_id: resident_id,
          session_key: attrs.session_key,
          stage: stage
        })
      )

    with {:ok, _} <- Conversation.dispatch_sited(command), do: :ok
  end

  # ---- the attempt record and its settlement (kumbukumbu#171) ----

  @doc """
  Records attempt lines and a terminal for one runtime turn, each once,
  and answers how its settlement stands: `pending` until the terminal and
  every line it counts are in, then `settled` with `limit` or `none`.
  """
  @spec record_attempts(String.t(), String.t(), String.t(), [map()], map() | nil, Actor.t()) ::
          {:ok, %{settlement: String.t(), verdict: String.t() | nil}} | {:error, term()}
  def record_attempts(resident_id, key, runtime_turn_id, lines, terminal, %Actor{} = actor) do
    runtime =
      case session(resident_id, key) do
        %Session{runtime: runtime} -> runtime
        nil -> nil
      end

    command = %Commands.RecordAttempts{
      actor: actor,
      at: Clock.now(),
      id: Sessions.stream(resident_id, key),
      resident_id: resident_id,
      session_key: key,
      runtime_turn_id: runtime_turn_id,
      lines: lines,
      terminal: terminal,
      patterns: Conversation.limit_matcher_patterns(runtime)
    }

    with {:ok, _} <- Conversation.dispatch_sited(command),
         do: {:ok, settlement(resident_id, key, runtime_turn_id)}
  end

  @doc "How a runtime turn's settlement stands: `pending`, or `settled` with its verdict."
  @spec settlement(String.t(), String.t(), String.t()) :: %{
          settlement: String.t(),
          verdict: String.t() | nil
        }
  def settlement(resident_id, key, runtime_turn_id) do
    row =
      Scope.resident(resident_id, fn ->
        Repo.one(
          from(s in Settlement,
            where:
              s.resident_id == ^resident_id and s.session_key == ^key and
                s.runtime_turn_id == ^runtime_turn_id
          )
        )
      end)

    case row do
      %Settlement{settled_at: %DateTime{}, verdict: verdict} ->
        %{settlement: "settled", verdict: verdict}

      _pending ->
        %{settlement: "pending", verdict: nil}
    end
  end

  @doc """
  Whether a session has a settlement not yet settled: a runtime turn with
  attempt lines or a terminal whose settlement is not complete. The
  queue's `SessionEnded` handler waits on it (sunna#219).
  """
  @spec settlement_pending?(String.t(), String.t()) :: boolean()
  def settlement_pending?(resident_id, key) do
    Scope.resident(resident_id, fn ->
      settled =
        from(s in Settlement,
          where:
            s.resident_id == ^resident_id and s.session_key == ^key and not is_nil(s.settled_at),
          select: s.runtime_turn_id
        )

      Repo.exists?(
        from(s in Settlement,
          where: s.resident_id == ^resident_id and s.session_key == ^key and is_nil(s.settled_at)
        )
      ) or
        Repo.exists?(
          from(a in Attempt,
            where:
              a.resident_id == ^resident_id and a.session_key == ^key and
                a.runtime_turn_id not in subquery(settled)
          )
        )
    end)
  end

  @doc "A runtime turn's attempt lines, in order (shown on the turn, subagents' among them)."
  @spec attempts(String.t(), String.t(), String.t()) :: [Attempt.t()]
  def attempts(resident_id, key, runtime_turn_id) do
    Scope.resident(resident_id, fn ->
      Repo.all(
        from(a in Attempt,
          where:
            a.resident_id == ^resident_id and a.session_key == ^key and
              a.runtime_turn_id == ^runtime_turn_id,
          order_by: [asc: a.seq]
        )
      )
    end)
  end

  # ---- wakes and continuations (kumbukumbu#169) ----

  @doc """
  Issues a wake (`:daemon`) or a Stop continuation (`:continuation`) for
  a letter, to `session_key` or, for a pending binding, none. The nonce
  is returned once; only its SHA-256 is recorded.
  """
  @spec issue_wake(String.t(), String.t() | nil, pos_integer(), :daemon | :continuation) ::
          {:ok, %{wake_id: String.t(), nonce: String.t()}} | {:error, term()}
  def issue_wake(resident_id, key, letter, via) when via in [:daemon, :continuation] do
    CoderSlots.locked(resident_id, fn ->
      if CoderSlots.supersession(resident_id, key) do
        refused_continuation("nothing_waiting", letter: letter)
      else
        record_wake(resident_id, key, letter, via)
      end
    end)
  end

  defp record_wake(resident_id, key, letter, via) do
    nonce = hex32()
    wake_id = Ecto.UUID.generate()

    command = %MemoryCommands.IssueWake{
      actor: Actor.new(:platform),
      at: Clock.now(),
      id: resident_id,
      session_key: key,
      wake_id: wake_id,
      nonce_hash: sha(nonce),
      letter: letter,
      via: Atom.to_string(via)
    }

    with {:ok, _} <- MemoryStream.dispatch_sited(command),
         do: {:ok, %{wake_id: wake_id, nonce: nonce}}
  end

  @doc """
  A Stop continuation for `letter` in `key` (kumbukumbu#169): issued only
  when that letter is routed to this conversation and unread there
  (`nothing_waiting` otherwise), and no more often an hour than the
  letter watch's bound (`bound_exceeded`).
  """
  @spec continuation(String.t(), String.t(), pos_integer()) ::
          {:ok, %{nonce: String.t(), line: String.t()}} | {:error, Error.t()}
  def continuation(resident_id, key, letter) do
    cond do
      not waiting?(resident_id, key, letter) ->
        refused_continuation("nothing_waiting", letter: letter)

      continuations_this_hour(resident_id, key) >= @wakes_per_hour ->
        refused_continuation("bound_exceeded", bound: @wakes_per_hour)

      true ->
        with {:ok, %{nonce: nonce}} <- issue_wake(resident_id, key, letter, :continuation),
             do: {:ok, %{nonce: nonce, line: wake_line(letter)}}
    end
  end

  @doc "The platform's fixed line naming a letter: what a wake types and a continuation gives as its reason."
  @spec wake_line(pos_integer()) :: String.t()
  def wake_line(letter), do: "Oneiroi: letter ##{letter} waits for this conversation."

  defp refused_continuation(word, details),
    do:
      {:error,
       Error.new(
         :kumbukumbu_continuation_refused,
         :kumbukumbu_coders_continuation_refused,
         [refusal: word, shown: Map.new([{:refusal, word} | details])] ++ details
       )}

  defp waiting?(resident_id, key, letter) when is_integer(letter),
    do: letter in held_letters(resident_id, key)

  defp waiting?(_resident_id, _key, _letter), do: false

  defp continuations_this_hour(resident_id, key) do
    since = DateTime.add(Clock.now(), -3600, :second)

    Scope.resident(resident_id, fn ->
      Repo.aggregate(
        from(w in Wake,
          where:
            w.resident_id == ^resident_id and w.session_key == ^key and w.via == "continuation" and
              w.issued_at >= ^since
        ),
        :count
      )
    end)
  end

  # ---- letters for a step (kumbukumbu#169) ----

  @doc """
  Routes every letter for `step` whose effective key is not `key` to it
  (a letter written before the hand-off, or routed to an earlier
  binding); returns the numbers routed.
  """
  @spec route_letters(String.t(), map(), String.t(), Actor.t()) ::
          {:ok, [pos_integer()]} | {:error, term()}
  def route_letters(resident_id, step, key, %Actor{} = actor) when is_map(step) do
    step = step_map(step)

    numbers =
      Scope.resident(resident_id, fn ->
        Repo.all(
          from(l in HouseLetter,
            where:
              l.resident_id == ^resident_id and
                (is_nil(l.to_session) or l.to_session != ^key),
            select: {l.number, l.step}
          )
        )
      end)
      |> Enum.filter(fn {_n, s} -> step_map(s) == step end)
      |> Enum.map(&elem(&1, 0))
      |> Enum.sort()

    command = %MemoryCommands.RouteLetters{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      numbers: numbers,
      to_session: key,
      step: step
    }

    if numbers == [],
      do: {:ok, []},
      else: with({:ok, _} <- MemoryStream.dispatch_sited(command), do: {:ok, numbers})
  end

  @doc """
  A letter's delivery (kumbukumbu#169): its effective key, the turn whose
  context named it, that turn once it has a `TurnClosed` (read), and
  since when it has been at that key.
  """
  @spec letter_status(String.t(), pos_integer()) :: %{
          to_session: String.t() | nil,
          named_in: String.t() | nil,
          read_in: String.t() | nil,
          since: DateTime.t() | nil
        }
  def letter_status(resident_id, number) do
    Scope.resident(resident_id, fn ->
      case Repo.one(
             from(l in HouseLetter,
               where: l.resident_id == ^resident_id and l.number == ^number
             )
           ) do
        nil ->
          %{to_session: nil, named_in: nil, read_in: nil, since: nil}

        l ->
          named = named_in(resident_id, l)

          %{
            to_session: l.to_session,
            named_in: named,
            read_in: read_in(resident_id, l, named),
            since: l.routed_at || l.sent_at
          }
      end
    end)
  end

  # The first turn of the letter's conversation whose context carried a
  # letters section after it arrived there: the section counts every
  # unread letter for the conversation, this one among them (#44).
  defp named_in(_resident_id, %HouseLetter{to_session: nil}), do: nil

  defp named_in(resident_id, %HouseLetter{to_session: key} = l) do
    since = l.routed_at || l.sent_at

    Repo.one(
      from(i in Oneiroi.Kumbukumbu.ConversationStore.ContextInjection,
        where:
          i.resident_id == ^resident_id and i.session_key == ^key and i.label == "letters" and
            i.at >= ^since,
        order_by: [asc: i.at],
        select: i.turn_ref,
        limit: 1
      )
    )
  end

  defp read_in(_resident_id, _letter, nil), do: nil

  defp read_in(resident_id, %HouseLetter{to_session: key}, turn_ref) do
    closed? =
      Repo.exists?(
        from(t in Turn,
          where:
            t.resident_id == ^resident_id and t.session_key == ^key and t.turn_ref == ^turn_ref and
              not is_nil(t.closed_how)
        )
      )

    if closed?, do: turn_ref
  end

  @doc "The letters for her coder routed to `key` and unread there, by number."
  @spec held_letters(String.t(), String.t()) :: [pos_integer()]
  def held_letters(resident_id, key),
    do: Enum.map(held_coder_routes(resident_id, key), &elem(&1, 0))

  @doc "Unread coder letter numbers and their queue addresses, without their text."
  def held_coder_routes(resident_id, key) do
    if CoderSlots.supersession(resident_id, key), do: [], else: held_routes(resident_id, key)
  end

  defp held_routes(resident_id, key) do
    Scope.resident(resident_id, fn ->
      Repo.all(
        from(l in HouseLetter,
          where:
            l.resident_id == ^resident_id and l.to_session == ^key and l.to_name == "coder" and
              ^key not in l.read_sessions and
              (is_nil(l.from_session) or l.from_session != ^key),
          order_by: [asc: l.number],
          select: {l.number, l.step}
        )
      )
    end)
  end

  @doc """
  Her coder's letters held with no key for the steps given, by number:
  the letters of steps bound pending (sunna#219), which wait for the
  conversation the wake with no session key starts (truss#10).
  """
  @spec pending_letters(String.t(), [map()]) :: [pos_integer()]
  def pending_letters(_resident_id, []), do: []

  def pending_letters(resident_id, steps) do
    wanted =
      MapSet.new(steps, fn s ->
        step_map(%{
          "household" => s[:household_id] || s["household_id"] || s[:household] || s["household"],
          "task" => s[:task] || s["task"],
          "act" => s[:act] || s["act"]
        })
      end)

    Scope.resident(resident_id, fn ->
      Repo.all(
        from(l in HouseLetter,
          where:
            l.resident_id == ^resident_id and is_nil(l.to_session) and l.to_name == "coder" and
              not is_nil(l.step),
          order_by: [asc: l.number],
          select: {l.number, l.step}
        )
      )
    end)
    |> Enum.filter(fn {_n, step} -> MapSet.member?(wanted, step_map(step)) end)
    |> Enum.map(&elem(&1, 0))
  end

  @doc ~s(A step as letters and routing carry it: `%{"household", "task", "act"}`, or nil.)
  @spec step_map(term()) :: map() | nil
  def step_map(%{} = step) do
    household = Map.get(step, "household") || Map.get(step, :household)
    task = Map.get(step, "task") || Map.get(step, :task)
    act = Map.get(step, "act") || Map.get(step, :act)

    if is_binary(household) and is_integer(task) and is_binary(act),
      do: %{"household" => household, "task" => task, "act" => act}
  end

  def step_map(_other), do: nil

  # ---- the edge's own ----

  defp session(resident_id, key) when is_binary(key) do
    Scope.resident(resident_id, fn ->
      Repo.one(from(s in Session, where: s.resident_id == ^resident_id and s.key == ^key))
    end)
  end

  defp session(_resident_id, _key), do: nil

  defp hex32, do: 16 |> :crypto.strong_rand_bytes() |> Base.encode16(case: :lower)

  @doc "The lowercase hex SHA-256 a lease or a nonce is recorded by."
  @spec sha(String.t()) :: String.t()
  def sha(value), do: :crypto.hash(:sha256, value) |> Base.encode16(case: :lower)

  # A coder's latched stop lines (kumbukumbu#202) go when its conversation ends.
  defp clear_stops(id, key) do
    :ets.match_delete(:kumbukumbu_coder_stops, {{id, key, :_}, :_})
    :ok
  end
end
