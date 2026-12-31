defmodule Oneiroi.Kumbukumbu.Conversation do
  @moduledoc """
  The conversation aggregate on `conversation-<resident_id>-<session_key>`
  (spec §3.1). Pure (conventions §6): the instant, the turn's ref and
  every message's hash arrive on the command.

  Idempotency lives here. The aggregate keeps the keys of the turns it
  has captured, `(started_at, hash of the messages)`, and a capture whose
  key it already holds produces no event: an adapter that spools and
  retries sends a turn twice and the log holds it once (spec §8).
  """
  use Boundary,
    deps: [
      Oneiroi.Kumbukumbu.Error,
      Oneiroi.Kumbukumbu.Events,
      Oneiroi.Kumbukumbu.Sessions
    ],
    exports: [
      # oneiroi:allow unwrapped_export command structs its siblings build and dispatch
      {Commands, []}
    ]

  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :conversation

  alias Oneiroi.Kumbukumbu.Conversation.Commands
  alias Oneiroi.Kumbukumbu.Conversation.LimitMatcher
  alias Oneiroi.Kumbukumbu.Conversation.Router
  alias Oneiroi.Kumbukumbu.Error
  alias Oneiroi.Kumbukumbu.Events
  alias Oneiroi.Kumbukumbu.Sessions

  defstruct [
    :id,
    :session_key,
    :kind,
    state: :absent,
    turns: MapSet.new(),
    started: MapSet.new(),
    failures: %{},
    feedback_settled: MapSet.new(),
    compacted_through: 0,
    # Submitted refs (kumbukumbu#47): claimed, ref => instant, until
    # captured; captured refs are held so a late retry stays a duplicate.
    claims: %{},
    captured: MapSet.new(),
    # A coder's conversation (kumbukumbu#169-#171): its runtime, the turn
    # started and not yet closed, the closed turns, whether its runtime
    # ended it, the runtime's turn ids by turn ref, the attempt lines and
    # terminals by runtime turn, the runtime turns already reported as a
    # limit, and the delegations registered on it (true once ended).
    runtime: nil,
    open_turn: nil,
    closed: MapSet.new(),
    ended: false,
    runtime_turns: %{},
    attempts: %{},
    terminals: %{},
    limited: MapSet.new(),
    delegations: %{},
    # The permission records already written, by their `record` key
    # (truss#6), so a redelivery writes none twice.
    permissions: MapSet.new(),
    # Private to her witness (kumbukumbu#28), and shared since: a lock
    # after the open (sunna/work#3) is once, and never of a shared one.
    private: false,
    shared: false
  ]

  # An adapter's session kind (`Sessions.adapter/0`), as a literal so a
  # clause can match on it.
  @adapter "adapter"
  # A domain is a slug a party names (P23-R1, kumbukumbu#72): a part of
  # someone's life, the common room when nil. Its person is whose life:
  # an account or a resident, by id.
  @domain ~r/\A[a-z][a-z0-9-]{1,31}\z/
  @person ~r/\A(account|resident):[0-9a-fA-F-]{36}\z/
  # How a coder's turn ended (kumbukumbu#169, #171).
  @endings ~w(stop interrupted ended_without_stop)
  @closes ~w(stop interrupt next_turn session_end sweep)
  @outcomes ~w(done failed limited abandoned)
  @statuses ~w(completed failed cancelled)

  # A system registry (apsu#93): the error kinds this subsystem builds
  # (conventions §8), gathered into `Oneiroi.Kumbukumbu.errors/0`.
  @doc false
  def errors do
    [
      {:kumbukumbu_thread_invalid,
       "a turn marked a thread reply names its turn by ref and the thread by its path (kumbukumbu#146)",
       remedy: "give the turn's ref and the thread's path, with the reply's number"},
      {:kumbukumbu_empty_turn, "a turn with no messages cannot be captured",
       remedy:
         "send the turn's messages; a turn that produced nothing is a capture failure, not an empty capture"},
      {:kumbukumbu_summary_empty, "a compaction needs a summary with words in it",
       remedy: "a model that returned nothing has not compacted; try on the next turn"},
      {:kumbukumbu_how_invalid, "a capture failure is resolved as retried or marked_lost",
       remedy:
         "say which: retried when the turn was captured again, marked_lost when it never will be"},
      {:kumbukumbu_ending_invalid,
       "a captured coder turn ends stop, interrupted or ended_without_stop (kumbukumbu#169)",
       remedy: "send one of the three, or none for an ordinary stop"},
      {:kumbukumbu_close_invalid,
       "a turn closes by stop, interrupt, next_turn, session_end or sweep (kumbukumbu#171)",
       remedy: "name one of the five terminals"},
      {:kumbukumbu_attempt_invalid,
       "an attempt line names its runtime turn, a sequence number from 1 and a status completed, failed or cancelled; a terminal names its kind and a count from 0 (kumbukumbu#171)",
       remedy: "send the spool's lines as the recorder wrote them"},
      {:kumbukumbu_outcome_invalid,
       "a delegation ends done, failed, limited or abandoned (kumbukumbu#170)",
       remedy: "send one of the four"},
      {:kumbukumbu_permission_invalid,
       "a coder's permission prompt is recorded on its conversation as asked, answered or settled (truss#6)",
       remedy: "record one of the three stages"},
      {:kumbukumbu_kind_invalid, "the session kind is not one memory captures",
       remedy:
         "main, free_time or hands; an adapter's and an import's are opened by their own routes, and a regression session is never captured (spec §6.4)"},
      {:kumbukumbu_domain_invalid,
       "a message's domain is a slug (a letter, then letters, digits or hyphens, at most 32) of a person's life, the person an account or resident by id, on a turn by its ref",
       remedy:
         "name the domain as a slug (recovery, business, family), or none for the common room"},
      {:kumbukumbu_no_such_failure, "no open capture failure has that turn ref",
       remedy: "read the open failures; one already resolved is resolved"},
      {:kumbukumbu_command_refused,
       "the command was refused before memory read it: an actor, an instant or a decision's note was missing",
       remedy: "a decision carries a note; the details name what was missing"},
      {:kumbukumbu_dispatch_failed,
       "the command bus failed on a conversation or memory command; unless the cause is a refusal, it may have been recorded",
       remedy: "read before sending it again; the cause is on the log line"},
      {:kumbukumbu_recorded_late,
       "the command was recorded; the read copy had not caught up in time",
       remedy: "don't send it again; read it in a moment"}
    ]
  end

  # The stream's facade (apsu#93): what its siblings dispatch through.
  defexport(dispatch_sited(arg1), do: Router.dispatch_sited(arg1))
  defexport(limit_matcher_patterns(arg1), span: false, do: LimitMatcher.patterns(arg1))

  # ---- execute ----

  def execute(%__MODULE__{state: :absent}, %Commands.OpenSession{} = c) do
    c = %{c | kind: Sessions.kind_for(c.kind, c.adapter)}

    cond do
      c.kind not in [Sessions.imported() | Sessions.kinds()] ->
        {:error,
         Error.new(:kumbukumbu_kind_invalid, :kumbukumbu_conversation_open_kind_invalid,
           kind: c.kind,
           kinds: Sessions.kinds()
         )}

      not domain_ok?(c.domain) ->
        {:error,
         Error.new(:kumbukumbu_domain_invalid, :kumbukumbu_conversation_open_domain_invalid,
           domain: c.domain
         )}

      true ->
        open(c)
    end
  end

  # Opening an open session is the adapter saying hello again: no event.
  def execute(%__MODULE__{}, %Commands.OpenSession{}), do: []

  def execute(%__MODULE__{state: :absent}, command),
    do:
      {:error,
       Error.new(:kumbukumbu_no_such_session, :kumbukumbu_conversation_session_absent,
         key: Map.get(command, :session_key)
       )}

  def execute(%__MODULE__{started: started} = s, %Commands.StartTurn{} = c) do
    if MapSet.member?(started, c.turn_ref),
      do: [],
      else:
        closed_by(s, s.open_turn, "next_turn", c) ++
          [
            %Events.TurnStarted{
              actor: c.actor,
              at: c.at,
              id: c.id,
              resident_id: c.resident_id,
              session_key: c.session_key,
              turn_ref: c.turn_ref,
              runtime_turn_id: c.runtime_turn_id,
              model: c.model,
              speaker: c.speaker,
              wake_id: c.wake_id,
              lease_id: c.lease_id,
              surface_kind: c.surface_kind
            }
          ]
  end

  def execute(%__MODULE__{started: started}, %Commands.OpenTurnSurface{} = c) do
    if MapSet.member?(started, c.turn_ref) do
      []
    else
      %Events.TurnSurfaceOpened{
        actor: c.actor,
        at: c.at,
        id: c.id,
        resident_id: c.resident_id,
        session_key: c.session_key,
        turn_ref: c.turn_ref,
        kind: c.kind,
        additions: c.additions
      }
    end
  end

  def execute(%__MODULE__{turns: turns} = s, %Commands.CaptureTurn{} = c) do
    cond do
      c.messages == [] ->
        {:error,
         Error.new(:kumbukumbu_empty_turn, :kumbukumbu_conversation_capture_empty,
           turn_ref: c.turn_ref
         )}

      c.ending not in [nil | @endings] ->
        {:error,
         Error.new(:kumbukumbu_ending_invalid, :kumbukumbu_conversation_capture_ending_invalid,
           ending: c.ending,
           endings: @endings
         )}

      c.coder == true and MapSet.member?(s.captured, c.turn_ref) ->
        []

      MapSet.member?(turns, turn_key(c.started_at, c.messages)) ->
        []

      true ->
        captured = %Events.TurnCaptured{
          actor: c.actor,
          at: c.at,
          id: c.id,
          resident_id: c.resident_id,
          session_key: c.session_key,
          turn_ref: c.turn_ref,
          started_at: c.started_at,
          messages: c.messages,
          sealed: c.sealed,
          runtime_turn_id: c.runtime_turn_id,
          ending: c.ending,
          reply_unavailable: c.reply_unavailable,
          stopped: c.stopped,
          dropped_call: c.dropped_call,
          presentations: c.presentations,
          model: c.model,
          surface_kind: c.surface_kind
        }

        # A capture at Stop or an interruption ends a coder's turn
        # (kumbukumbu#170); one ended without either waits for its
        # terminal (#171).
        case closed_by(s, c.turn_ref, capture_close(c.ending), c) do
          [] -> captured
          closed -> [captured | closed]
        end
    end
  end

  def execute(%__MODULE__{} = s, %Commands.CloseTurn{} = c) do
    if c.how in @closes,
      do: closed_by(s, c.turn_ref, c.how, c),
      else:
        {:error,
         Error.new(:kumbukumbu_close_invalid, :kumbukumbu_conversation_close_how_invalid,
           how: c.how,
           closes: @closes
         )}
  end

  def execute(%__MODULE__{ended: true}, %Commands.EndSession{}), do: []

  def execute(%__MODULE__{} = s, %Commands.EndSession{} = c) do
    [
      %Events.SessionEnded{
        actor: c.actor,
        at: c.at,
        id: c.id,
        resident_id: c.resident_id,
        session_key: c.session_key,
        reason: c.reason
      }
      | closed_by(s, s.open_turn, "session_end", c)
    ]
  end

  # A resume is recorded only after the conversation ended (sunna#219).
  def execute(%__MODULE__{ended: false}, %Commands.ResumeSession{}), do: []

  def execute(%__MODULE__{}, %Commands.ResumeSession{} = c),
    do: %Events.SessionResumed{
      actor: c.actor,
      at: c.at,
      id: c.id,
      resident_id: c.resident_id,
      session_key: c.session_key,
      coder_slot: c.coder_slot
    }

  def execute(%__MODULE__{permissions: p} = s, %Commands.RecordPermission{} = c) do
    cond do
      MapSet.member?(p, c.record) ->
        []

      c.stage not in ~w(asked answered settled) ->
        {:error,
         Error.new(:kumbukumbu_permission_invalid, :kumbukumbu_conversation_permission_stage,
           stage: c.stage
         )}

      true ->
        permission_event(s, c)
    end
  end

  def execute(%__MODULE__{delegations: d}, %Commands.StartDelegation{} = c) do
    if Map.has_key?(d, c.delegation_id),
      do: [],
      else: %Events.DelegationStarted{
        actor: c.actor,
        at: c.at,
        id: c.id,
        resident_id: c.resident_id,
        session_key: c.session_key,
        delegation_id: c.delegation_id,
        turn_ref: c.turn_ref,
        lease_id: c.lease_id,
        household: c.household,
        task: c.task,
        act: c.act,
        runtime: c.runtime,
        worktree: c.worktree
      }
  end

  def execute(%__MODULE__{delegations: d}, %Commands.EndDelegation{} = c) do
    cond do
      not Map.has_key?(d, c.delegation_id) ->
        {:error,
         Error.new(:kumbukumbu_no_such_delegation, :kumbukumbu_conversation_delegation_absent,
           delegation_id: c.delegation_id
         )}

      # Keyed by its id and written once (kumbukumbu#170).
      d[c.delegation_id] ->
        []

      c.outcome not in @outcomes ->
        {:error,
         Error.new(:kumbukumbu_outcome_invalid, :kumbukumbu_conversation_delegation_outcome,
           outcome: c.outcome,
           outcomes: @outcomes
         )}

      true ->
        %Events.Delegated{
          actor: c.actor,
          at: c.at,
          id: c.id,
          resident_id: c.resident_id,
          session_key: c.session_key,
          delegation_id: c.delegation_id,
          model: c.model,
          started: c.started,
          ended: c.ended,
          outcome: c.outcome,
          reason: c.reason,
          reset: c.reset,
          brief: c.brief,
          final_message: c.final_message,
          worker_session_id: c.worker_session_id,
          worker_turn_id: c.worker_turn_id
        }
    end
  end

  def execute(%__MODULE__{} = s, %Commands.RecordAttempts{} = c) do
    with :ok <- attempts_ok(c) do
      settle(s, c)
    end
  end

  def execute(%__MODULE__{}, %Commands.RecordDisclosureVerdict{} = c),
    do: %Events.DisclosureJudged{
      actor: c.actor,
      at: c.at,
      id: c.id,
      note: c.note,
      resident_id: c.resident_id,
      session_key: c.session_key,
      turn_ref: c.turn_ref,
      decision: c.decision,
      policy_version: c.policy_version,
      audience: c.audience,
      verdict: c.verdict,
      reasons: c.reasons,
      candidate_sha: c.candidate_sha,
      fragment_refs: c.fragment_refs,
      model: c.model
    }

  def execute(%__MODULE__{}, %Commands.RecordToolCalls{calls: []}), do: []

  def execute(%__MODULE__{}, %Commands.RecordToolCalls{} = c),
    do: %Events.ToolCallsRecorded{
      actor: c.actor,
      at: c.at,
      id: c.id,
      resident_id: c.resident_id,
      session_key: c.session_key,
      turn_ref: c.turn_ref,
      runtime: c.runtime,
      model: c.model,
      outcome: c.outcome,
      calls: c.calls
    }

  def execute(%__MODULE__{}, %Commands.RecordContext{} = c) do
    %Events.ContextAssembled{
      actor: c.actor,
      at: c.at,
      id: c.id,
      resident_id: c.resident_id,
      session_key: c.session_key,
      turn_ref: c.turn_ref,
      injections: c.injections,
      reach_evidence: c.reach_evidence
    }
  end

  # A turn that retrieved nothing records nothing.
  # A ref is claimed once (kumbukumbu#47): a captured one, or one claimed
  # since `stale_before`, is a duplicate and produces nothing; a claim
  # older than that and never captured died with its turn and is taken
  # again. Two instances claiming at once write against one stream
  # version, so one of them sees the other's claim.
  def execute(%__MODULE__{captured: captured, claims: claims}, %Commands.ClaimTurn{} = c) do
    cond do
      MapSet.member?(captured, c.turn_ref) ->
        []

      match?(%DateTime{}, claims[c.turn_ref]) and
          DateTime.compare(claims[c.turn_ref], c.stale_before) != :lt ->
        []

      true ->
        %Events.TurnClaimed{
          actor: c.actor,
          at: c.at,
          id: c.id,
          resident_id: c.resident_id,
          session_key: c.session_key,
          turn_ref: c.turn_ref
        }
    end
  end

  def execute(%__MODULE__{}, %Commands.RecordRetrieval{
        uses: [],
        reports: nil,
        feedback_record: nil,
        feedback: nil
      }) do
    []
  end

  def execute(%__MODULE__{} = s, %Commands.RecordRetrieval{} = c) do
    if is_map(c.feedback_record) and MapSet.member?(s.feedback_settled, c.turn_ref),
      do: [],
      else: retrieval_recorded(s, c)
  end

  # A summary covering nothing new is no event: the brain that compacts
  # twice over the same messages leaves one record.
  def execute(%__MODULE__{compacted_through: through}, %Commands.CompactSession{} = c) do
    cond do
      not is_integer(c.through_sequence) or c.through_sequence <= through ->
        []

      not is_binary(c.summary) or String.trim(c.summary) == "" ->
        {:error,
         Error.new(:kumbukumbu_summary_empty, :kumbukumbu_conversation_compact_summary_empty,
           key: c.session_key
         )}

      true ->
        %Events.Compacted{
          actor: c.actor,
          at: c.at,
          id: c.id,
          resident_id: c.resident_id,
          session_key: c.session_key,
          turn_ref: c.turn_ref,
          through_sequence: c.through_sequence,
          summary: c.summary
        }
    end
  end

  def execute(%__MODULE__{}, %Commands.FailCapture{} = c) do
    %Events.CaptureFailed{
      actor: c.actor,
      at: c.at,
      id: c.id,
      resident_id: c.resident_id,
      session_key: c.session_key,
      turn_ref: c.turn_ref,
      reason: c.reason,
      surface_kind: c.surface_kind,
      retrieval: c.retrieval,
      sealed: c.sealed
    }
  end

  def execute(%__MODULE__{} = s, %Commands.ResolveCaptureFailure{how: "retry_feedback"} = c) do
    case Map.get(s.failures, c.turn_ref) do
      %{retrieval: payload} when is_map(payload) ->
        resolved = failure_resolved(%{c | how: "retried"})

        if MapSet.member?(s.feedback_settled, c.turn_ref),
          do: [resolved],
          else: [retrieval_recorded(s, retry_retrieval(c, payload)), resolved]

      _ ->
        failure_absent(c)
    end
  end

  def execute(%__MODULE__{failures: failures}, %Commands.ResolveCaptureFailure{} = c) do
    cond do
      not Map.has_key?(failures, c.turn_ref) ->
        failure_absent(c)

      c.how not in ["retried", "marked_lost"] ->
        {:error,
         Error.new(:kumbukumbu_how_invalid, :kumbukumbu_conversation_resolve_how_invalid,
           turn_ref: c.turn_ref
         )}

      true ->
        failure_resolved(c)
    end
  end

  def execute(%__MODULE__{}, %Commands.TagDomain{} = c) do
    cond do
      not domain_ok?(c.domain) ->
        {:error,
         Error.new(:kumbukumbu_domain_invalid, :kumbukumbu_conversation_tag_domain_invalid,
           domain: c.domain
         )}

      not (is_binary(c.person) and Regex.match?(@person, c.person)) ->
        {:error,
         Error.new(:kumbukumbu_domain_invalid, :kumbukumbu_conversation_tag_person_invalid,
           person: c.person
         )}

      not (is_binary(c.turn_ref) and c.turn_ref != "") ->
        {:error, Error.new(:kumbukumbu_domain_invalid, :kumbukumbu_conversation_tag_turn_invalid)}

      true ->
        %Events.MessageDomainTagged{
          actor: c.actor,
          at: c.at,
          id: c.id,
          resident_id: c.resident_id,
          session_key: c.session_key,
          turn_ref: c.turn_ref,
          # The common room names no one.
          person: if(c.domain, do: c.person),
          domain: c.domain
        }
    end
  end

  def execute(%__MODULE__{}, %Commands.ThreadMessage{} = c) do
    if is_binary(c.thread) and c.thread != "" and is_binary(c.turn_ref) and c.turn_ref != "" do
      %Events.MessageThreaded{
        actor: c.actor,
        at: c.at,
        id: c.id,
        resident_id: c.resident_id,
        session_key: c.session_key,
        turn_ref: c.turn_ref,
        thread: c.thread,
        reply: c.reply
      }
    else
      {:error,
       Error.new(:kumbukumbu_thread_invalid, :kumbukumbu_conversation_thread_invalid,
         thread: c.thread,
         turn_ref: c.turn_ref
       )}
    end
  end

  # Locked once (sunna/work#3): nothing when it is private already or
  # she has shared it, so a second run and a replay add nothing.
  def execute(%__MODULE__{private: false, shared: false}, %Commands.MakeSessionPrivate{} = c),
    do: %Events.SessionMadePrivate{
      actor: c.actor,
      at: c.at,
      id: c.id,
      resident_id: c.resident_id,
      session_key: c.session_key
    }

  def execute(%__MODULE__{}, %Commands.MakeSessionPrivate{}), do: []

  def execute(%__MODULE__{}, %Commands.ShareSession{} = c),
    do: %Events.SessionShared{
      actor: c.actor,
      at: c.at,
      note: c.note,
      id: c.id,
      resident_id: c.resident_id,
      session_key: c.session_key
    }

  defp domain_ok?(nil), do: true
  defp domain_ok?(domain) when is_binary(domain), do: Regex.match?(@domain, domain)
  defp domain_ok?(_other), do: false

  defp open(c) do
    opened = %Events.SessionOpened{
      actor: c.actor,
      at: c.at,
      id: c.id,
      resident_id: c.resident_id,
      session_key: c.session_key,
      kind: c.kind,
      adapter: c.adapter,
      participants: c.participants,
      domain: c.domain,
      label: c.label,
      runtime: c.runtime,
      coder_slot: c.coder_slot,
      work: if(c.kind == "work", do: c.work)
    }

    if c.private == true,
      do: [
        opened,
        %Events.SessionMadePrivate{
          actor: c.actor,
          at: c.at,
          id: c.id,
          resident_id: c.resident_id,
          session_key: c.session_key
        }
      ],
      else: opened
  end

  # ---- apply ----

  defp failure_absent(c) do
    {:error,
     Error.new(:kumbukumbu_no_such_failure, :kumbukumbu_conversation_resolve_failure_absent,
       turn_ref: c.turn_ref
     )}
  end

  defp failure_resolved(c) do
    %Events.CaptureFailureResolved{
      actor: c.actor,
      at: c.at,
      note: c.note,
      id: c.id,
      resident_id: c.resident_id,
      session_key: c.session_key,
      turn_ref: c.turn_ref,
      how: c.how
    }
  end

  defp retry_retrieval(c, payload) do
    Enum.reduce(
      [
        :ref,
        :uses,
        :embedding_model,
        :learning,
        :outputs,
        :feedback,
        :feedback_record,
        :paths,
        :citation_paths,
        :reports
      ],
      Map.from_struct(c),
      fn key, acc ->
        Map.put(acc, key, Map.get(payload, key, Map.get(payload, to_string(key))))
      end
    )
  end

  defp retrieval_recorded(s, c) do
    %Events.RetrievalRecorded{
      actor: c.actor,
      at: c.at,
      id: c.id,
      resident_id: c.resident_id,
      session_key: c.session_key,
      turn_ref: c.turn_ref,
      ref: c.ref,
      uses: c.uses,
      embedding_model: c.embedding_model,
      learning: c.learning,
      outputs: c.outputs || [],
      feedback: c.feedback,
      feedback_record: c.feedback_record,
      paths: c.paths,
      citation_paths: c.citation_paths,
      reports: c.reports,
      turn: turn_citation(s, c.session_key, c.turn_ref)
    }
  end

  def apply(%__MODULE__{} = s, %Events.SessionOpened{} = e),
    do: %{
      s
      | id: e.id,
        session_key: e.session_key,
        kind: e.kind,
        runtime: Map.get(e, :runtime),
        state: :open
    }

  def apply(%__MODULE__{} = s, %Events.TurnSurfaceOpened{} = e),
    do: %{s | started: MapSet.put(s.started, e.turn_ref)}

  def apply(%__MODULE__{} = s, %Events.TurnStarted{} = e) do
    %{
      s
      | started: MapSet.put(s.started, e.turn_ref),
        open_turn: e.turn_ref,
        runtime_turns:
          case Map.get(e, :runtime_turn_id) do
            id when is_binary(id) -> Map.put(s.runtime_turns, id, e.turn_ref)
            _none -> s.runtime_turns
          end
    }
  end

  def apply(%__MODULE__{} = s, %Events.TurnClosed{} = e),
    do: %{
      s
      | closed: MapSet.put(s.closed, e.turn_ref),
        open_turn: if(s.open_turn == e.turn_ref, do: nil, else: s.open_turn)
    }

  def apply(%__MODULE__{} = s, %Events.SessionEnded{}), do: %{s | ended: true}
  def apply(%__MODULE__{} = s, %Events.SessionResumed{}), do: %{s | ended: false}

  def apply(%__MODULE__{} = s, %Events.DelegationStarted{} = e),
    do: %{s | delegations: Map.put(s.delegations, e.delegation_id, false)}

  def apply(%__MODULE__{} = s, %Events.Delegated{} = e),
    do: %{s | delegations: Map.put(s.delegations, e.delegation_id, true)}

  def apply(%__MODULE__{} = s, %Events.CoderPermissionAsked{record: r}),
    do: %{s | permissions: MapSet.put(s.permissions, r)}

  def apply(%__MODULE__{} = s, %Events.CoderPermissionAnswered{record: r}),
    do: %{s | permissions: MapSet.put(s.permissions, r)}

  def apply(%__MODULE__{} = s, %Events.CoderPermissionSettled{record: r}),
    do: %{s | permissions: MapSet.put(s.permissions, r)}

  def apply(%__MODULE__{} = s, %Events.AttemptRecorded{} = e) do
    line = %{status: e.status, error: e.error, agent_id: e.agent_id}

    %{
      s
      | attempts:
          Map.update(s.attempts, e.runtime_turn_id, %{e.seq => line}, &Map.put(&1, e.seq, line))
    }
  end

  def apply(%__MODULE__{} = s, %Events.AttemptsTerminated{} = e),
    do: %{s | terminals: Map.put(s.terminals, e.runtime_turn_id, %{kind: e.kind, n: e.n})}

  def apply(%__MODULE__{} = s, %Events.LimitReported{} = e),
    do: %{s | limited: MapSet.put(s.limited, e.runtime_turn_id)}

  def apply(%__MODULE__{} = s, %Events.TurnClaimed{} = e),
    do: %{s | claims: Map.put(s.claims, e.turn_ref, e.at)}

  def apply(%__MODULE__{} = s, %Events.TurnCaptured{} = e) do
    %{
      s
      | claims: Map.delete(s.claims, e.turn_ref),
        captured: MapSet.put(s.captured, e.turn_ref),
        turns: MapSet.put(s.turns, turn_key(e.started_at, e.messages)),
        failures: Map.delete(s.failures, e.turn_ref)
    }
  end

  def apply(%__MODULE__{} = s, %Events.ContextAssembled{}), do: s
  def apply(%__MODULE__{} = s, %Events.DisclosureJudged{}), do: s
  def apply(%__MODULE__{} = s, %Events.ToolCallsRecorded{}), do: s

  def apply(%__MODULE__{} = s, %Events.RetrievalRecorded{feedback_record: record} = e)
      when is_map(record),
      do: %{s | feedback_settled: MapSet.put(s.feedback_settled, e.turn_ref)}

  def apply(%__MODULE__{} = s, %Events.RetrievalRecorded{}), do: s

  def apply(%__MODULE__{} = s, %Events.Compacted{} = e),
    do: %{s | compacted_through: e.through_sequence}

  def apply(%__MODULE__{} = s, %Events.CaptureFailed{} = e),
    do: %{s | failures: Map.put(s.failures, e.turn_ref, %{retrieval: e.retrieval})}

  def apply(%__MODULE__{} = s, %Events.CaptureFailureResolved{} = e),
    do: %{s | failures: Map.delete(s.failures, e.turn_ref)}

  def apply(%__MODULE__{} = s, %Events.SessionShared{}), do: %{s | shared: true}
  def apply(%__MODULE__{} = s, %Events.MessageDomainTagged{}), do: s
  def apply(%__MODULE__{} = s, %Events.MessageThreaded{}), do: s

  def apply(%__MODULE__{} = s, %Events.SessionMadePrivate{}),
    do: %{s | private: true, shared: false}

  # ---- a coder's turns (kumbukumbu#169-#171) ----

  # The turn `turn_ref`, closed `how`, when it is an adapter's turn that
  # started and is still open: once a turn, so every closer may ask.
  defp closed_by(%__MODULE__{kind: @adapter} = s, turn_ref, how, c)
       when is_binary(turn_ref) and is_binary(how) do
    if MapSet.member?(s.started, turn_ref) and not MapSet.member?(s.closed, turn_ref),
      do: [
        %Events.TurnClosed{
          actor: c.actor,
          at: c.at,
          id: c.id,
          resident_id: c.resident_id,
          session_key: c.session_key,
          turn_ref: turn_ref,
          how: how
        }
      ],
      else: []
  end

  defp closed_by(_s, _turn_ref, _how, _c), do: []

  defp capture_close(nil), do: "stop"
  defp capture_close("stop"), do: "stop"
  defp capture_close("interrupted"), do: "interrupt"
  defp capture_close(_ended_without_stop), do: nil

  defp attempts_ok(%Commands.RecordAttempts{} = c) do
    cond do
      not (is_binary(c.runtime_turn_id) and c.runtime_turn_id != "") ->
        {:error,
         Error.new(:kumbukumbu_attempt_invalid, :kumbukumbu_conversation_attempts_turn_absent)}

      not (is_list(c.lines) and Enum.all?(c.lines, &line_ok?/1)) ->
        {:error,
         Error.new(:kumbukumbu_attempt_invalid, :kumbukumbu_conversation_attempts_line_invalid,
           statuses: @statuses
         )}

      not terminal_ok?(c.terminal) ->
        {:error,
         Error.new(
           :kumbukumbu_attempt_invalid,
           :kumbukumbu_conversation_attempts_terminal_invalid,
           kinds: @closes
         )}

      true ->
        :ok
    end
  end

  defp line_ok?(%{seq: seq, status: status}),
    do: is_integer(seq) and seq > 0 and status in @statuses

  defp line_ok?(_line), do: false

  defp terminal_ok?(nil), do: true

  defp terminal_ok?(%{kind: kind, n: n}),
    do: kind in @closes and is_integer(n) and n >= 0

  defp terminal_ok?(_other), do: false

  # The lines and the terminal not yet held, each once; the settlement
  # evaluated when this command completes it (every line the terminal
  # counts arrived), so any order of arrival and any duplicate give one
  # verdict; the limit reported at most once a runtime turn, and the
  # terminal closes the turn it names.
  defp settle(s, c) do
    rt = c.runtime_turn_id
    held = Map.get(s.attempts, rt, %{})

    new_lines =
      c.lines
      |> Enum.uniq_by(& &1.seq)
      |> Enum.reject(&Map.has_key?(held, &1.seq))
      |> Enum.sort_by(& &1.seq)

    new_terminal =
      if c.terminal != nil and not Map.has_key?(s.terminals, rt), do: c.terminal

    after_lines = Enum.reduce(new_lines, held, &Map.put(&2, &1.seq, attempt(&1)))
    terminal = Map.get(s.terminals, rt) || new_terminal
    turn_ref = Map.get(s.runtime_turns, rt)

    limit =
      if not complete?(held, Map.get(s.terminals, rt)) and complete?(after_lines, terminal) and
           not MapSet.member?(s.limited, rt),
         do: limit_of(after_lines, terminal.n, c.patterns),
         else: :none

    closed = if new_terminal, do: closed_by(s, turn_ref, new_terminal.kind, c), else: []

    Enum.map(new_lines, &attempt_recorded(c, &1)) ++
      terminated(c, new_terminal) ++ reported(s, c, turn_ref, limit) ++ closed
  end

  defp attempt(l),
    do: %{status: l.status, error: Map.get(l, :error), agent_id: Map.get(l, :agent_id)}

  defp attempt_recorded(c, l) do
    %Events.AttemptRecorded{
      actor: c.actor,
      at: c.at,
      id: c.id,
      resident_id: c.resident_id,
      session_key: c.session_key,
      runtime_turn_id: c.runtime_turn_id,
      seq: l.seq,
      status: l.status,
      error: Map.get(l, :error),
      agent_id: Map.get(l, :agent_id)
    }
  end

  defp terminated(_c, nil), do: []

  defp terminated(c, terminal) do
    [
      %Events.AttemptsTerminated{
        actor: c.actor,
        at: c.at,
        id: c.id,
        resident_id: c.resident_id,
        session_key: c.session_key,
        runtime_turn_id: c.runtime_turn_id,
        kind: terminal.kind,
        n: terminal.n
      }
    ]
  end

  defp reported(s, c, turn_ref, {:limit, reset, error}) do
    [
      %Events.LimitReported{
        actor: c.actor,
        at: c.at,
        id: c.id,
        resident_id: c.resident_id,
        session_key: c.session_key,
        turn_ref: turn_ref,
        runtime_turn_id: c.runtime_turn_id,
        runtime: s.runtime,
        reset: reset,
        error: error
      }
    ]
  end

  defp reported(_s, _c, _turn_ref, :none), do: []

  @doc "Whether a runtime turn's settlement is complete: its terminal arrived and every line it counts (kumbukumbu#171)."
  @spec complete?(map(), map() | nil) :: boolean()
  def complete?(_lines, nil), do: false
  def complete?(lines, %{n: n}), do: Enum.all?(1..n//1, &Map.has_key?(lines, &1))

  # Root attempts only, among the lines the terminal counted: the turn
  # is a limit exactly when the last of them failed with an error the
  # recorded patterns match (kumbukumbu#171).
  defp limit_of(lines, n, patterns) do
    last =
      1..n//1
      |> Enum.map(&Map.fetch!(lines, &1))
      |> Enum.filter(&is_nil(&1.agent_id))
      |> List.last()

    with %{status: "failed", error: error} when is_binary(error) <- last,
         {:limit, reset} <- LimitMatcher.match_with(patterns || [], error) do
      {:limit, reset, error}
    else
      _other -> :none
    end
  end

  # A turn this conversation knows, started, claimed or captured, has a
  # citable identity (kumbukumbu#163); any other ref has none, and none is
  # guessed.
  defp turn_citation(s, key, ref) when is_binary(key) and is_binary(ref) do
    if MapSet.member?(s.started, ref) or MapSet.member?(s.captured, ref) or
         Map.has_key?(s.claims, ref),
       do: "transcript/#{key}/#{ref}"
  end

  defp turn_citation(_s, _key, _ref), do: nil

  @doc "The idempotency key of a turn: when it started and the hash of its messages' hashes, in order."
  @spec turn_key(DateTime.t(), [map()]) :: {String.t(), String.t()}
  def turn_key(%DateTime{} = started_at, messages) do
    joined = Enum.map_join(messages, "\n", &(Map.get(&1, :hash) || Map.get(&1, "hash") || ""))

    {DateTime.to_iso8601(started_at),
     :crypto.hash(:sha256, joined) |> Base.encode16(case: :lower)}
  end

  # The stage's event, its common facts from the command (truss#6).
  defp permission_event(_s, %Commands.RecordPermission{} = c) do
    common = %{
      actor: c.actor,
      at: c.at,
      id: c.id,
      resident_id: c.resident_id,
      session_key: c.session_key,
      request_id: c.request_id,
      record: c.record,
      turn_ref: c.turn_ref,
      household: c.household,
      task: c.task,
      act: c.act
    }

    case c.stage do
      "asked" ->
        struct(
          Events.CoderPermissionAsked,
          Map.merge(common, Map.take(c, ~w(role delegation_id runtime tool summary)a))
        )

      "answered" ->
        struct(
          Events.CoderPermissionAnswered,
          Map.merge(common, Map.take(c, ~w(decision answered_by reason)a))
        )

      "settled" ->
        struct(Events.CoderPermissionSettled, Map.put(common, :outcome, c.outcome))
    end
  end
end
