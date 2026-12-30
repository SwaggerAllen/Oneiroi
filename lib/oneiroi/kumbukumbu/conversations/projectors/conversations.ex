defmodule Oneiroi.Kumbukumbu.Conversations.Projectors.Conversations do
  @moduledoc "Folds the conversation streams into sessions, messages, capture failures and context injections."
  # A scene's derived labels fold here, after the label they inherit
  # moves, in the same transaction (kumbukumbu#240).
  use Oneiroi.Projection,
    name: "kumbukumbu_conversations",
    derives: [Oneiroi.Kumbukumbu.Domains.SceneFacts]

  import Ecto.Query, only: [from: 2]

  require Logger

  alias Ecto.Multi
  alias Oneiroi.Kumbukumbu.ConversationStore
  alias Oneiroi.Kumbukumbu.Events
  alias Oneiroi.Kumbukumbu.RetrievalStore

  alias Oneiroi.Kumbukumbu.ConversationStore.{
    Attempt,
    CaptureFailure,
    ContextInjection,
    Delegation,
    Message,
    ReachEvidence,
    Session,
    Settlement,
    ThreadReply,
    ToolCall,
    Turn,
    TurnSurface
  }

  alias Oneiroi.Kumbukumbu.MemoryStore.Bookmark
  alias Oneiroi.Kumbukumbu.RetrievalStore.{RetrievalCount, RetrievalUse}

  alias Oneiroi.Kumbukumbu.Domains

  # Undeclared domains back to the common room (kumbukumbu#106): every
  # message of hers, tagged or carried, and every conversation's current
  # domain whose pair the agreement then in force did not declare.
  fold(%Events.Memory.UndeclaredDomainsCleared{} = e, _metadata, fn multi ->
    declared = MapSet.new(e.declared || [], &{&1["person"], &1["domain"]})

    Multi.run(multi, :undeclared, fn repo, _changes ->
      pairs =
        repo.all(
          from(m in Message,
            where: m.resident_id == ^e.id and not is_nil(m.domain),
            distinct: true,
            select: {m.domain_person, m.domain}
          )
        )

      current =
        repo.all(
          from(s in Session,
            where: s.resident_id == ^e.id and not is_nil(s.current_domain),
            distinct: true,
            select: {s.current_person, s.current_domain}
          )
        )

      for {person, domain} <- pairs, {person, domain} not in declared do
        repo.update_all(
          from(m in Message,
            where: m.resident_id == ^e.id and m.domain_person == ^person and m.domain == ^domain
          ),
          set: [domain_person: nil, domain: nil]
        )
      end

      for {person, domain} <- current, {person, domain} not in declared do
        repo.update_all(
          from(s in Session,
            where:
              s.resident_id == ^e.id and s.current_person == ^person and
                s.current_domain == ^domain
          ),
          set: [current_person: nil, current_domain: nil]
        )
      end

      {:ok, :cleared}
    end)
  end)

  # One undeclared domain moved whole (kumbukumbu#110): her messages in
  # it, tagged or carried, and the conversations whose current domain it
  # is, to the domain she named, or the common room.
  fold(%Events.Memory.DomainRecategorized{} = e, _metadata, fn multi ->
    multi
    |> Multi.update_all(
      :recategorized_messages,
      from(m in Message,
        where:
          m.resident_id == ^e.id and m.domain_person == ^e.from_person and
            m.domain == ^e.from_domain
      ),
      set: [domain_person: e.to_person, domain: e.to_domain]
    )
    |> Multi.update_all(
      :recategorized_sessions,
      from(s in Session,
        where:
          s.resident_id == ^e.id and s.current_person == ^e.from_person and
            s.current_domain == ^e.from_domain
      ),
      set: [current_person: e.to_person, current_domain: e.to_domain]
    )
  end)

  fold(%Events.SessionOpened{} = e, metadata, fn multi ->
    Multi.insert(
      multi,
      :session,
      %Session{
        resident_id: e.resident_id,
        key: e.session_key,
        account_id: account_party(e.participants),
        kind: e.kind,
        adapter: e.adapter,
        participants: e.participants,
        domain: Map.get(e, :domain),
        label: Map.get(e, :label),
        runtime: Map.get(e, :runtime),
        task: work_field(e, "task"),
        act: work_field(e, "act"),
        space: work_field(e, "space"),
        space_name: work_field(e, "space_name"),
        opened_at: e.at,
        lifecycle_version: Map.get(metadata, :stream_version),
        lifecycle_position: Map.get(metadata, :event_number)
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :key]
    )
  end)

  # The adapter contract's open turn (spec §8): the ref the next tool
  # calls are attributed to, cleared when a turn is captured.
  fold(%Events.TurnSurfaceOpened{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :turn_surface,
      %TurnSurface{
        resident_id: e.resident_id,
        session_key: e.session_key,
        turn_ref: e.turn_ref,
        kind: e.kind,
        opened_at: e.at,
        additions: e.additions
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :session_key, :turn_ref]
    )
  end)

  fold(%Events.TurnStarted{} = e, _metadata, fn multi ->
    multi
    |> Multi.update_all(
      :open_turn,
      from(s in Session, where: s.resident_id == ^e.resident_id and s.key == ^e.session_key),
      set: [
        open_turn_ref: e.turn_ref,
        open_turn_at: instant(e.at, e.at),
        open_turn_surface_kind: e.surface_kind
      ]
    )
    # The turn itself (kumbukumbu#169, #170): what its runtime reported,
    # who spoke and the lease's hash; a version 1 turn reads none of them.
    |> Multi.insert(
      :turn,
      %Turn{
        resident_id: e.resident_id,
        session_key: e.session_key,
        turn_ref: e.turn_ref,
        runtime_turn_id: Map.get(e, :runtime_turn_id),
        model: Map.get(e, :model),
        speaker: Map.get(e, :speaker),
        wake_id: Map.get(e, :wake_id),
        lease_id: Map.get(e, :lease_id),
        surface_kind: e.surface_kind,
        started_at: instant(e.at, e.at)
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :session_key, :turn_ref]
    )
  end)

  # How a turn ended (kumbukumbu#170, #171): its lease is stale from here.
  fold(%Events.TurnClosed{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :turn_closed_how,
      from(t in Turn,
        where:
          t.resident_id == ^e.resident_id and t.session_key == ^e.session_key and
            t.turn_ref == ^e.turn_ref and is_nil(t.closed_how)
      ),
      set: [closed_how: e.how, closed_at: instant(e.at, e.at)]
    )
  end)

  fold(%Events.SessionEnded{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :session_ended,
      from(s in Session, where: s.resident_id == ^e.resident_id and s.key == ^e.session_key),
      set: [ended_at: instant(e.at, e.at), end_reason: e.reason]
    )
  end)

  fold(%Events.SessionResumed{} = e, metadata, fn multi ->
    Multi.update_all(
      multi,
      :session_resumed,
      from(s in Session, where: s.resident_id == ^e.resident_id and s.key == ^e.session_key),
      set: [
        ended_at: nil,
        end_reason: nil,
        lifecycle_version: Map.get(metadata, :stream_version),
        lifecycle_position: Map.get(metadata, :event_number)
      ]
    )
  end)

  # A secondary run registered and ended (kumbukumbu#170).
  fold(%Events.DelegationStarted{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :delegation,
      %Delegation{
        resident_id: e.resident_id,
        delegation_id: e.delegation_id,
        session_key: e.session_key,
        turn_ref: e.turn_ref,
        lease_id: e.lease_id,
        household: e.household,
        task: e.task,
        act: e.act,
        runtime: e.runtime,
        worktree: e.worktree,
        started_at: instant(e.at, e.at)
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :delegation_id]
    )
  end)

  fold(%Events.Delegated{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :delegated,
      from(d in Delegation,
        where:
          d.resident_id == ^e.resident_id and d.delegation_id == ^e.delegation_id and
            is_nil(d.outcome)
      ),
      set: [
        recorded_end_at: instant(e.at, e.at),
        model: e.model,
        started: instant(e.started, nil),
        ended: instant(e.ended, nil),
        outcome: e.outcome,
        reason: e.reason,
        reset: instant(e.reset, nil),
        brief: e.brief,
        final_message: e.final_message,
        worker_session_id: e.worker_session_id,
        worker_turn_id: e.worker_turn_id
      ]
    )
  end)

  # The local attempt record and its settlement (kumbukumbu#171): settled
  # once the terminal and every line it counts are in, `none` until a
  # `LimitReported` says `limit`.
  fold(%Events.AttemptRecorded{} = e, _metadata, fn multi ->
    multi
    |> Multi.insert(
      :attempt,
      %Attempt{
        resident_id: e.resident_id,
        session_key: e.session_key,
        runtime_turn_id: e.runtime_turn_id,
        seq: e.seq,
        status: e.status,
        error: e.error,
        agent_id: e.agent_id,
        at: instant(e.at, e.at)
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :session_key, :runtime_turn_id, :seq]
    )
    |> settled(e)
  end)

  fold(%Events.AttemptsTerminated{} = e, _metadata, fn multi ->
    multi
    |> Multi.insert(
      :settlement,
      %Settlement{
        resident_id: e.resident_id,
        session_key: e.session_key,
        runtime_turn_id: e.runtime_turn_id,
        terminal: e.kind,
        n: e.n
      },
      on_conflict: [set: [terminal: e.kind, n: e.n]],
      conflict_target: [:resident_id, :session_key, :runtime_turn_id]
    )
    |> settled(e)
  end)

  fold(%Events.LimitReported{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :limit,
      %Settlement{
        resident_id: e.resident_id,
        session_key: e.session_key,
        runtime_turn_id: e.runtime_turn_id,
        turn_ref: e.turn_ref,
        verdict: "limit",
        reset: instant(e.reset, nil),
        settled_at: instant(e.at, e.at)
      },
      on_conflict: [
        set: [
          turn_ref: e.turn_ref,
          verdict: "limit",
          reset: instant(e.reset, nil),
          settled_at: instant(e.at, e.at)
        ]
      ],
      conflict_target: [:resident_id, :session_key, :runtime_turn_id]
    )
  end)

  fold(%Events.TurnCaptured{} = e, metadata, fn multi ->
    # The event's position in the store orders the transcript (#18): under
    # a fixed clock every `sent_at` is equal, and the role sorted after it
    # put every assistant reply ahead of every user message.
    sequence = Map.get(metadata, :event_number, 0)

    # The rows take the session's account party, read once in the same
    # transaction rather than carried on every message. A private,
    # unshared session's messages are keyed to the resident instead, so
    # the account scope's policy answers none of them (kumbukumbu#28).
    multi =
      multi
      |> Multi.run(:party, fn repo, _changes ->
        {:ok, party_of(repo, e.session_key, e.resident_id)}
      end)
      # The turn's domain as it lands (kumbukumbu#72): the session's
      # current one, named by the tag on this turn or carried forward
      # from the last; the same on a rebuild, which folds in order.
      |> Multi.run(:domain, fn repo, _changes ->
        session =
          repo.one(
            from(s in Session, where: s.resident_id == ^e.resident_id and s.key == ^e.session_key)
          )

        {:ok,
         %{
           key: Domains.rooms_of_session(session, e.resident_id),
           tagged: session != nil and session.current_turn_ref == e.turn_ref
         }}
      end)

    e.messages
    |> Enum.with_index()
    |> Enum.reduce(multi, fn {m, i}, multi ->
      Multi.insert(
        multi,
        {:message, i},
        fn %{party: party, domain: domain} ->
          %Message{
            resident_id: e.resident_id,
            session_key: e.session_key,
            sent_at: instant(field(m, :sent_at), e.at),
            hash: field(m, :hash),
            account_id: party,
            turn_ref: e.turn_ref,
            surface_kind: e.surface_kind,
            sequence: sequence,
            position: i,
            role: field(m, :role),
            actor_kind: m |> actor_field(:kind) |> to_string_or_nil(),
            actor_id: actor_field(m, :id),
            model: actor_field(m, :model),
            content: field(m, :content),
            refusal: field(m, :refusal) == true,
            instant_inferred: field(m, :instant_inferred) == true,
            domain_person: domain.key && domain.key.person,
            domain: domain.key && domain.key.domain,
            domain_tagged: domain.tagged,
            sealed: match?([_ | _], Map.get(e, :sealed))
          }
        end,
        on_conflict: :nothing,
        conflict_target: [:resident_id, :session_key, :sent_at, :hash]
      )
    end)
    |> Multi.update_all(
      :session_touched,
      from(s in Session, where: s.resident_id == ^e.resident_id and s.key == ^e.session_key),
      set: [last_turn_at: e.at],
      inc: [turns: 1]
    )
    |> Multi.update_all(
      :turn_closed,
      from(s in Session,
        where:
          s.resident_id == ^e.resident_id and s.key == ^e.session_key and
            s.open_turn_ref == ^e.turn_ref
      ),
      set: [open_turn_ref: nil, open_turn_at: nil, open_turn_surface_kind: nil]
    )
    # A coder's capture (kumbukumbu#169): how its turn ended.
    |> Multi.update_all(
      :turn_ending,
      from(t in Turn,
        where:
          t.resident_id == ^e.resident_id and t.session_key == ^e.session_key and
            t.turn_ref == ^e.turn_ref
      ),
      set: [
        ending: Map.get(e, :ending),
        reply_unavailable: Map.get(e, :reply_unavailable) == true,
        stopped: Map.get(e, :stopped),
        dropped_call: Map.get(e, :dropped_call)
      ]
    )
    |> keep_presentations(e)
    # The model the capture reported (kumbukumbu#169, version 4): taken
    # by a turn whose start recorded none, never over one it did.
    |> Multi.update_all(
      :turn_model,
      from(t in Turn,
        where:
          t.resident_id == ^e.resident_id and t.session_key == ^e.session_key and
            t.turn_ref == ^e.turn_ref and is_nil(t.model)
      ),
      set: [model: Map.get(e, :model)]
    )
    |> Multi.run(:seal_retrieval, fn repo, _ -> {:ok, seal_retrieval(repo, e)} end)
  end)

  defp keep_presentations(multi, %{presentations: entries} = e) when is_list(entries) do
    digest =
      Enum.find_value(entries, fn entry ->
        if field(entry, :role) == "opened", do: field(entry, :digest)
      end)

    Multi.update_all(
      multi,
      :presentations,
      from(s in TurnSurface,
        where:
          s.resident_id == ^e.resident_id and s.session_key == ^e.session_key and
            s.turn_ref == ^e.turn_ref
      ),
      set: [presentations: entries, surface_digest: digest, capture_model: e.model]
    )
  end

  defp keep_presentations(multi, _event), do: multi

  fold(%Events.ContextAssembled{} = e, _metadata, fn multi ->
    multi = put_inline_context(multi, e)

    multi =
      Multi.run(multi, :party, fn repo, _changes ->
        {:ok, retrieval_party(repo, e)}
      end)

    e.injections
    |> Enum.with_index()
    |> Enum.reduce(multi, fn {inj, i}, multi ->
      Multi.insert(
        multi,
        {:injection, i},
        fn %{party: party} ->
          %ContextInjection{
            resident_id: e.resident_id,
            turn_ref: e.turn_ref,
            position: i,
            account_id: party,
            session_key: e.session_key,
            label: field(inj, :label),
            retrieval_run: field(inj, :retrieval_run),
            tokens: field(inj, :tokens) || 0,
            reason_digest: field(inj, :reason_digest),
            cites: field(inj, :cites),
            verified_only:
              field(inj, :verified_only) == true or field(inj, :label) == "delegation_lease",
            chars: field(inj, :chars),
            digest: field(inj, :digest),
            at: e.at
          }
        end,
        on_conflict: :nothing,
        conflict_target: [:resident_id, :turn_ref, :position]
      )
    end)
    |> mark_indexed(e)
    |> put_reach_evidence(e)
  end)

  fold(%Events.RetrievalRecorded{} = e, _metadata, fn multi ->
    e = %{e | reports: report_map(e.reports)}

    multi =
      Multi.run(multi, :party, fn repo, _changes ->
        {:ok, retrieval_party(repo, e)}
      end)

    # The uses in one statement, and the running counts (kumbukumbu#123)
    # from the rows it inserted, so an event folded twice adds nothing.
    multi
    |> report_acts(e)
    |> Multi.insert_all(
      :uses,
      RetrievalUse,
      fn %{party: party} ->
        e.uses
        |> Enum.with_index()
        |> Enum.map(fn {use, i} ->
          %{
            resident_id: e.resident_id,
            ref: e.ref,
            position: i,
            account_id: party,
            session_key: e.session_key,
            turn_ref: e.turn_ref,
            target: Events.RetrievalRecorded.canonical(field(use, :target), field(use, :via)),
            stage: retrieval_stage(use),
            evidence: if(is_boolean(e.learning), do: field(use, :evidence) || %{}),
            via: field(use, :via),
            reports: reports(e, use),
            at: e.at
          }
        end)
      end,
      on_conflict: :nothing,
      returning: [:target, :stage, :via, :at]
    )
    |> Multi.run(:routes, fn repo, _ -> {:ok, merge_routes(repo, e)} end)
    |> Multi.run(:counts, fn repo, %{party: party, uses: {_n, inserted}} ->
      {:ok, add_counts(repo, e.resident_id, party, inserted)}
    end)
    |> record_feedback(e)
    |> put_reach_use(e)
  end)

  # A conflict suppresses the second count, never the route. Merge after
  # insert so two occurrences in one batch and later recordings agree.
  defp merge_routes(repo, %{learning: enabled} = e) when is_boolean(enabled) do
    routes =
      for u <- e.uses,
          stage = retrieval_stage(u),
          stage in ~w(read returned used considered carried) do
        %{
          target: Events.RetrievalRecorded.canonical(field(u, :target), field(u, :via)),
          stage: stage,
          route: %{via: field(u, :via), at: e.at, evidence: field(u, :evidence) || %{}}
        }
      end

    repo.query!(
      """
      WITH incoming AS (
        SELECT target,stage,jsonb_agg(DISTINCT route ORDER BY route) routes
        FROM jsonb_to_recordset($4::jsonb) AS r(target text, stage text, route jsonb)
        GROUP BY target,stage
      )
      UPDATE kumbukumbu_retrieval_use u
         SET evidence=jsonb_set(u.evidence,'{routes}',(
           SELECT jsonb_agg(DISTINCT x ORDER BY x)
           FROM jsonb_array_elements(coalesce(u.evidence->'routes',jsonb_build_array(jsonb_build_object('via',u.via,'evidence',u.evidence,'at',u.at))) || i.routes) x))
        FROM incoming i
       WHERE u.resident_id=$1 AND u.session_key=$2 AND u.turn_ref=$3
         AND u.target=i.target AND u.stage=i.stage AND u.evidence IS NOT NULL
         AND (u.ref<>$5 OR jsonb_array_length(i.routes)>1)
      """,
      [Ecto.UUID.dump!(e.resident_id), e.session_key, e.turn_ref, routes, e.ref]
    ).num_rows
  end

  defp merge_routes(_, _), do: 0

  # A failure answering a sealed letter keeps its seal (kumbukumbu#258).
  defp failure_sealed?(%{sealed: [_ | _]}), do: true
  defp failure_sealed?(_e), do: false

  # The parties a failure's row keeps (kumbukumbu/conversations#2): the
  # event's, sorted and each once, so two lists of the same parties are
  # equal. A turn's seal is set when it is queued and never changes, so
  # two failures of one turn naming different parties is a fault: it
  # fails closed to her alone, for good, and neither list is kept.
  defp failure_parties(held, e) do
    case {held, parties(e.sealed)} do
      {held, nil} ->
        held

      {nil, parties} ->
        parties

      {same, same} ->
        same

      {held, _other} ->
        alone = ["resident:" <> e.resident_id]

        if held != alone,
          do:
            Logger.warning(
              "kumbukumbu: a failed turn named two different seals; kept to her alone",
              turn_ref: e.turn_ref
            )

        alone
    end
  end

  defp parties([_ | _] = parties), do: parties |> Enum.uniq() |> Enum.sort()
  defp parties(_none), do: nil

  # Tool receipts can precede capture. Rebuild just the affected totals
  # from their original grains inside the same projection transaction.
  defp seal_retrieval(repo, %{sealed: [_ | _]} = e) do
    id = e.resident_id

    query =
      from(u in RetrievalUse,
        where:
          u.resident_id == ^id and
            u.session_key == ^e.session_key and u.turn_ref == ^e.turn_ref and u.account_id != ^id
      )

    rows = Enum.map(repo.all(query), &{&1.account_id, &1.target})
    repo.update_all(query, set: [account_id: id])
    targets = Enum.uniq(Enum.map(rows, &elem(&1, 1)))

    for party <- Enum.uniq([id | Enum.map(rows, &elem(&1, 0))]), targets != [] do
      repo.delete_all(
        from(c in RetrievalCount,
          where: c.resident_id == ^id and c.party == ^party and c.target in ^targets
        )
      )

      uses =
        repo.all(
          from(u in RetrievalUse,
            where: u.resident_id == ^id and u.account_id == ^party and u.target in ^targets
          )
        )

      add_counts(repo, id, party, uses)
    end
  end

  defp seal_retrieval(_, _), do: []

  defp retrieval_party(repo, e) do
    sealed =
      repo.exists?(
        from(m in Message,
          where:
            m.resident_id == ^e.resident_id and m.session_key == ^e.session_key and
              m.turn_ref == ^e.turn_ref and m.sealed == true
        )
      )

    if sealed, do: e.resident_id, else: party_of(repo, e.session_key, e.resident_id)
  end

  # Older events sometimes named a deliberate open as use. Preserve its
  # provable read, without treating a list of citations as an open.
  defp retrieval_stage(use) do
    if field(use, :stage) == "used" and
         field(use, :via) in ~w(bookmark_open library_read writing_get source_read repo_read),
       do: "read",
       else: field(use, :stage)
  end

  # Feedback outside the platform turn loop has no settled snapshot.
  # Keep an empty answer's marker outside the running counts.
  defp record_feedback(multi, %{feedback_record: nil, feedback: %{}, uses: []} = e) do
    Multi.insert(
      multi,
      :feedback_answer,
      fn %{party: party} ->
        %RetrievalUse{
          resident_id: e.resident_id,
          ref: e.ref,
          position: 0,
          account_id: party,
          session_key: e.session_key,
          turn_ref: e.turn_ref,
          target: "turn/" <> e.turn_ref,
          stage: "answered",
          via: "feedback",
          at: e.at
        }
      end,
      on_conflict: :nothing,
      conflict_target: [:resident_id, :ref, :position]
    )
  end

  defp record_feedback(multi, %{feedback_record: nil}), do: multi

  defp record_feedback(multi, e) do
    Multi.insert(
      multi,
      :feedback_record,
      %RetrievalStore.TurnFeedback{
        resident_id: e.resident_id,
        session_key: e.session_key,
        turn_ref: e.turn_ref,
        present: field(e.feedback_record, :present) || [],
        outputs: field(e.feedback_record, :outputs) || [],
        reading: e.feedback && field(e.feedback, :reading),
        list_used: (e.feedback && field(e.feedback, :used)) || [],
        text_used: e.outputs || [],
        returned: feedback_returns(e),
        refused: (e.feedback && field(e.feedback, :refused)) || []
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :session_key, :turn_ref]
    )
  end

  # Different routes to one canonical fact collapse in retrieval_use.
  # A later route can still be the first delivery of a particular filing.
  defp report_acts(multi, %{reports: nil}), do: multi

  defp report_acts(multi, e) do
    rows =
      for {_, records} <- e.reports,
          %{"filing" => filing, "target" => target, "how" => how} <- records,
          is_binary(target),
          how in ["returned", "shown beside", "held"] do
        %{
          resident_id: e.resident_id,
          turn_ref: e.turn_ref,
          at: e.at,
          filing: filing,
          record: %{"target" => target, "how" => how}
        }
      end

    Multi.insert_all(multi, :report_acts, RetrievalStore.ReportAct, rows, on_conflict: :nothing)
  end

  defp report_map(map) when is_map(map),
    do: Map.new(map, fn {k, v} -> {to_string(k), report_map(v)} end)

  defp report_map(list) when is_list(list), do: Enum.map(list, &report_map/1)
  defp report_map(value), do: value

  defp reports(e, use) do
    if e.reports && field(use, :stage) == "returned",
      do: e.reports[field(use, :via) <> ":" <> field(use, :target)]
  end

  defp feedback_returns(e) do
    for use <- e.uses, field(use, :stage) == "returned" do
      target = field(use, :target)
      via = field(use, :via)

      case reports(e, use) do
        [r | _] = all ->
          Map.merge(use, %{origin: "report", filing: r["filing"], paths: [], reports: all})

        nil ->
          Map.merge(use, return_provenance(via, target, e.paths))
      end
    end
  end

  defp return_provenance("explored", _target, _paths), do: %{origin: "random"}
  defp return_provenance("madeleine", _target, _paths), do: %{origin: "similar"}
  defp return_provenance("index", _target, nil), do: %{origin: "reached", paths: "missing"}

  defp return_provenance("index", target, paths) do
    case Map.fetch(paths, target) do
      {:ok, path} -> %{origin: "reached", paths: path}
      :error -> %{origin: "similar"}
    end
  end

  defp return_provenance("splat", target, paths), do: return_provenance("index", target, paths)
  defp return_provenance(via, _target, _paths), do: %{origin: via}

  defp add_counts(_repo, _resident_id, _party, []), do: 0

  defp add_counts(repo, resident_id, party, inserted) do
    rows =
      for c <- RetrievalStore.count_uses(inserted),
          do: Map.merge(c, %{resident_id: resident_id, party: party, account_id: party})

    {n, _} =
      repo.insert_all(RetrievalCount, rows,
        conflict_target: [:resident_id, :party, :target],
        on_conflict:
          from(c in RetrievalCount,
            where: c.resident_id == ^resident_id,
            update: [
              set: [
                considered: fragment("? + EXCLUDED.considered", c.considered),
                returned: fragment("? + EXCLUDED.returned", c.returned),
                carried: fragment("? + EXCLUDED.carried", c.carried),
                used: fragment("? + EXCLUDED.used", c.used),
                read: fragment("? + EXCLUDED.read", c.read),
                last_read_at: fragment("GREATEST(?, EXCLUDED.last_read_at)", c.last_read_at),
                last_returned_at:
                  fragment("GREATEST(?, EXCLUDED.last_returned_at)", c.last_returned_at),
                last_used_at: fragment("GREATEST(?, EXCLUDED.last_used_at)", c.last_used_at)
              ]
            ]
          )
      )

    n
  end

  fold(%Events.Compacted{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :compacted,
      from(s in Session, where: s.resident_id == ^e.resident_id and s.key == ^e.session_key),
      set: [summary: e.summary, compacted_through: e.through_sequence]
    )
  end)

  fold(%Events.CaptureFailed{} = e, _metadata, fn multi ->
    multi
    |> Multi.run(:party, fn repo, _changes ->
      {:ok,
       repo.one(
         from(s in Session,
           where: s.resident_id == ^e.resident_id and s.key == ^e.session_key,
           select: s.account_id
         )
       )}
    end)
    |> Multi.run(:parties, fn repo, _changes ->
      held =
        repo.one(
          from(f in CaptureFailure,
            where: f.resident_id == ^e.resident_id and f.turn_ref == ^e.turn_ref,
            select: f.sealed_parties
          )
        )

      {:ok, failure_parties(held, e)}
    end)
    |> Multi.insert(
      :failure,
      fn %{party: party, parties: parties} ->
        %CaptureFailure{
          resident_id: e.resident_id,
          turn_ref: e.turn_ref,
          account_id: party,
          session_key: e.session_key,
          reason: e.reason,
          surface_kind: e.surface_kind,
          feedback_settlement: is_map(e.retrieval),
          sealed: failure_sealed?(e),
          sealed_parties: parties,
          failed_at: e.at
        }
      end,
      # A later failure of the same turn recorded without the seal (the
      # feedback settlement's, say) never clears it (kumbukumbu#258).
      on_conflict:
        from(f in CaptureFailure,
          where: f.resident_id == ^e.resident_id and f.turn_ref == ^e.turn_ref,
          update: [
            set: [
              reason: ^e.reason,
              surface_kind: ^e.surface_kind,
              feedback_settlement: ^is_map(e.retrieval),
              failed_at: ^e.at,
              resolved_at: nil,
              how: nil,
              sealed: fragment("? OR EXCLUDED.sealed", f.sealed),
              sealed_parties: fragment("EXCLUDED.sealed_parties")
            ]
          ]
        ),
      conflict_target: [:resident_id, :turn_ref]
    )
  end)

  # A turn's call records (kumbukumbu#257): one row a call, its texts by
  # digest in the turn context's store.
  fold(%Events.ToolCallsRecorded{} = e, _metadata, fn multi ->
    rows =
      for call <- e.calls || [] do
        %{
          resident_id: e.resident_id,
          turn_ref: e.turn_ref,
          number: Map.get(call, :number) || Map.get(call, "number"),
          session_key: e.session_key,
          runtime: e.runtime,
          model: e.model,
          outcome: e.outcome,
          record: call,
          at: e.at
        }
      end

    Multi.insert_all(multi, :tool_calls, ToolCall, rows,
      on_conflict: {:replace, [:record, :runtime, :model, :outcome, :at]},
      conflict_target: [:resident_id, :turn_ref, :number]
    )
  end)

  fold(%Events.CaptureFailureResolved{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :resolved,
      from(f in CaptureFailure,
        where: f.resident_id == ^e.resident_id and f.turn_ref == ^e.turn_ref
      ),
      set: [resolved_at: e.at, how: e.how]
    )
  end)

  # Made private at its open, nothing is captured yet. Locked after its
  # open (sunna/work#3), what was captured under the account is keyed to
  # her, as a private session's turns are as they land: its messages, and
  # the context and uses each turn recorded. A later share keys the
  # messages back, as it does for a session private from its open.
  fold(%Events.SessionMadePrivate{} = e, _metadata, fn multi ->
    multi
    |> Multi.update_all(
      :private,
      from(s in Session, where: s.resident_id == ^e.resident_id and s.key == ^e.session_key),
      set: [private: true, shared: false]
    )
    |> then(fn multi ->
      Enum.reduce([Message, ContextInjection, RetrievalUse], multi, fn schema, multi ->
        Multi.update_all(
          multi,
          {:private_rekey, schema},
          from(r in schema,
            where:
              r.resident_id == ^e.resident_id and r.session_key == ^e.session_key and
                r.account_id != ^e.resident_id
          ),
          set: [account_id: e.resident_id]
        )
      end)
    end)
  end)

  # Sharing keys the messages back to the account party, so a private
  # session the resident chose to share reads like any other.
  # A turn named into a domain (kumbukumbu#72): its messages take it,
  # and so does every untagged message after it up to the next named
  # one; when none is named after it, it is the conversation's current
  # domain, which a turn not yet captured (the composer's tag arrives
  # first) takes as it lands.
  # A turn's answer that is a thread reply too (kumbukumbu#146): kept by
  # its ref, whether or not the turn is captured yet, so the witness's
  # count of her chat leaves it out either way; under its session's
  # account, as its messages are.
  fold(%Events.MessageThreaded{} = e, _metadata, fn multi ->
    Multi.run(multi, :threaded, fn repo, _changes ->
      case repo.one(
             from(s in Session,
               where: s.resident_id == ^e.resident_id and s.key == ^e.session_key,
               select: s.account_id
             )
           ) do
        nil ->
          {:ok, :no_account}

        account_id ->
          repo.insert(
            %ThreadReply{
              resident_id: e.resident_id,
              account_id: account_id,
              session_key: e.session_key,
              turn_ref: e.turn_ref,
              thread: e.thread,
              reply: e.reply,
              at: e.at
            },
            on_conflict: {:replace, [:thread, :reply, :at]},
            conflict_target: [:resident_id, :session_key, :turn_ref]
          )
      end
    end)
  end)

  fold(%Events.MessageDomainTagged{} = e, _metadata, fn multi ->
    Multi.run(multi, :domain_tagged, fn repo, _changes ->
      {:ok, tag_domain(repo, e)}
    end)
  end)

  fold(%Events.SessionShared{} = e, _metadata, fn multi ->
    multi
    |> Multi.update_all(
      :shared,
      from(s in Session, where: s.resident_id == ^e.resident_id and s.key == ^e.session_key),
      set: [shared: true]
    )
    |> Multi.run(:rekey, fn repo, _changes ->
      case repo.one(
             from(s in Session,
               where: s.resident_id == ^e.resident_id and s.key == ^e.session_key,
               select: s.account_id
             )
           ) do
        nil ->
          {:ok, :none}

        account_id ->
          {:ok,
           repo.update_all(
             from(m in Message,
               where: m.resident_id == ^e.resident_id and m.session_key == ^e.session_key
             ),
             set: [account_id: account_id]
           )}
      end
    end)
  end)

  # A revealed wall at a transfer of custody (agathos-daimon#24): every
  # account-keyed row of the resident becomes the new witness's, which is
  # what "revealing it grants read on the earlier sessions" is (spec
  # §6.3): the earlier sessions are whoever's witnessed before, not only
  # the witness handing over, and a witness who handed over no longer
  # witnesses anything here. The first version moved the handing witness's
  # rows alone, so a session from two witnesses back stayed where it was.
  # Private sessions' messages are keyed to the resident and stay where
  # they are; their locked rows move with the rest.
  fold(%Oneiroi.AgathosDaimon.Events.EarlierSessionsRevealed{} = e, _metadata, fn multi ->
    Enum.reduce([Session, Message, CaptureFailure, ContextInjection], multi, fn schema, multi ->
      Multi.update_all(
        multi,
        {:reveal, schema},
        from(r in schema,
          where:
            r.resident_id == ^e.id and r.account_id != ^e.id and
              r.account_id != ^e.to_account_id
        ),
        set: [account_id: e.to_account_id]
      )
    end)
  end)

  defp put_inline_context(multi, event) do
    legacy = Enum.filter(event.injections, &(field(&1, :legacy) == true))

    case ConversationStore.context_record_texts(legacy) do
      texts when map_size(texts) == 0 ->
        multi

      texts ->
        Multi.run(multi, :legacy_context_texts, fn repo, _changes ->
          :ok = ConversationStore.context_texts_insert(repo, event.resident_id, texts, event.at)
          {:ok, :stored}
        end)
    end
  end

  # Whether a bookmark was in the index this turn is derived from the last
  # `ContextAssembled` (spec §6.3): the index injection carries the
  # numbers it listed under `refs`, and each one's row takes the instant.
  # The index's injection alone: the character section's refs are habit
  # numbers, and until the madeleine landed every injection's refs were
  # read as bookmarks, so habit #1 marked bookmark #1 as indexed. The
  # madeleine's refs mark a recall instead (#34), so one is not repeated.
  defp mark_indexed(multi, e) do
    multi
    |> mark(e, "index", :indexed, :last_indexed_at)
    |> mark(e, "madeleine", :recalled, :last_recalled_at)
  end

  defp put_reach_evidence(multi, %{reach_evidence: evidence} = e) when is_map(evidence) do
    case field(evidence, :append) do
      action when is_map(action) ->
        append_reach(multi, e, action, field(evidence, :fallback))

      _snapshot ->
        put_reach_snapshot(multi, e, evidence)
    end
  end

  defp put_reach_evidence(multi, _event), do: multi

  defp append_reach(multi, e, action, fallback) do
    key = if field(action, :filing_number), do: "filings", else: "reaches"
    inserted = Map.put(fallback, key, [action])

    Multi.insert(
      multi,
      :reach_evidence,
      %ReachEvidence{
        resident_id: e.resident_id,
        turn_ref: e.turn_ref,
        session_key: e.session_key,
        evidence: inserted,
        at: e.at
      },
      on_conflict:
        from(r in ReachEvidence,
          where: r.resident_id == ^e.resident_id,
          update: [
            set: [
              evidence:
                fragment(
                  """
                  jsonb_set(coalesce(?, EXCLUDED.evidence), ARRAY[?],
                    CASE WHEN coalesce(?->?, '[]'::jsonb) @> (EXCLUDED.evidence->?)
                      THEN coalesce(?->?, '[]'::jsonb)
                      ELSE coalesce(?->?, '[]'::jsonb) || (EXCLUDED.evidence->?)
                    END)
                  """,
                  r.evidence,
                  ^key,
                  r.evidence,
                  ^key,
                  ^key,
                  r.evidence,
                  ^key,
                  r.evidence,
                  ^key,
                  ^key
                )
            ]
          ]
        ),
      conflict_target: [:resident_id, :turn_ref]
    )
  end

  defp put_reach_snapshot(multi, e, evidence) do
    Multi.insert(
      multi,
      :reach_evidence,
      %ReachEvidence{
        resident_id: e.resident_id,
        turn_ref: e.turn_ref,
        session_key: e.session_key,
        evidence: evidence,
        at: e.at
      },
      on_conflict: {:replace, [:evidence, :at]},
      conflict_target: [:resident_id, :turn_ref]
    )
  end

  defp put_reach_use(multi, %{outputs: outputs, feedback: feedback} = e)
       when (is_list(outputs) and outputs != []) or is_map(feedback) do
    reading = feedback && field(feedback, :reading)
    list = if reading == "list", do: field(feedback, :used) || [], else: []

    Multi.insert(
      multi,
      :reach_use,
      %ReachEvidence{
        resident_id: e.resident_id,
        turn_ref: e.turn_ref,
        session_key: e.session_key,
        reading: reading,
        list_used: list,
        text_used: outputs || [],
        at: e.at
      },
      on_conflict:
        from(r in ReachEvidence,
          where: r.resident_id == ^e.resident_id,
          update: [
            set: [
              reading: fragment("coalesce(?, EXCLUDED.reading)", r.reading),
              list_used:
                fragment(
                  "CASE WHEN ? IS NULL THEN EXCLUDED.list_used ELSE ? END",
                  r.reading,
                  r.list_used
                ),
              text_used:
                fragment("ARRAY(SELECT DISTINCT unnest(? || EXCLUDED.text_used))", r.text_used)
            ]
          ]
        ),
      conflict_target: [:resident_id, :turn_ref]
    )
  end

  defp put_reach_use(multi, _event), do: multi

  defp mark(multi, e, label, name, column) do
    refs =
      e.injections
      |> Enum.filter(&(field(&1, :label) == label))
      |> Enum.flat_map(&List.wrap(field(&1, :refs)))
      |> Enum.map(&to_integer/1)
      |> Enum.reject(&is_nil/1)

    case refs do
      [] ->
        multi

      numbers ->
        Multi.update_all(
          multi,
          name,
          from(b in Bookmark, where: b.resident_id == ^e.resident_id and b.number in ^numbers),
          set: [{column, e.at}]
        )
    end
  end

  defp to_integer(n) when is_integer(n), do: n

  defp to_integer(s) when is_binary(s) do
    case Integer.parse(s) do
      {n, ""} -> n
      _other -> nil
    end
  end

  defp to_integer(_other), do: nil

  # The first account among the participants is the party the policy
  # keys on; a session with no account party (none exist yet: solo
  # sessions carry the witness's) would be the resident's alone.
  defp account_party(participants) when is_list(participants), do: List.first(participants)
  defp account_party(_other), do: nil

  defp tag_domain(repo, e) do
    set = [domain_person: Map.get(e, :person), domain: Map.get(e, :domain)]
    at = turn_at(repo, e)
    next = at && next_named(repo, e, at)

    if at do
      repo.update_all(
        from(m in Message,
          where:
            m.resident_id == ^e.resident_id and m.session_key == ^e.session_key and
              m.turn_ref == ^e.turn_ref
        ),
        set: set ++ [domain_tagged: true]
      )

      repo.update_all(carried(e, at, next), set: set)
    end

    # The latest named domain is the current one: a tag of a turn not
    # yet captured, or of one with nothing named after it, unless a newer
    # tag waits on a turn not yet captured (the composer's, in flight).
    if is_nil(next) and !(at && pending_tag?(repo, e)), do: set_current(repo, e)

    :tagged
  end

  # Where the turn sits in its session: its last message's place, or nil
  # for a turn not yet captured.
  defp turn_at(repo, e),
    do:
      repo.one(
        from(m in Message,
          where:
            m.resident_id == ^e.resident_id and m.session_key == ^e.session_key and
              m.turn_ref == ^e.turn_ref,
          select: max(m.sequence)
        )
      )

  # The next named turn after it, where the carry stops.
  defp next_named(repo, e, at),
    do:
      repo.one(
        from(m in Message,
          where:
            m.resident_id == ^e.resident_id and m.session_key == ^e.session_key and
              m.domain_tagged and m.sequence > ^at and m.turn_ref != ^e.turn_ref,
          select: min(m.sequence)
        )
      )

  # The untagged messages after it, up to the next named turn.
  defp carried(e, at, nil),
    do:
      from(m in Message,
        where:
          m.resident_id == ^e.resident_id and m.session_key == ^e.session_key and
            m.sequence > ^at and not m.domain_tagged
      )

  defp carried(e, at, next),
    do:
      from(m in Message,
        where:
          m.resident_id == ^e.resident_id and m.session_key == ^e.session_key and
            m.sequence > ^at and m.sequence < ^next and not m.domain_tagged
      )

  defp set_current(repo, e),
    do:
      repo.update_all(
        from(s in Session, where: s.resident_id == ^e.resident_id and s.key == ^e.session_key),
        set: [
          current_person: Map.get(e, :person),
          current_domain: Map.get(e, :domain),
          current_set: true,
          current_turn_ref: e.turn_ref
        ]
      )

  defp pending_tag?(repo, e) do
    case repo.one(
           from(s in Session,
             where: s.resident_id == ^e.resident_id and s.key == ^e.session_key,
             select: s.current_turn_ref
           )
         ) do
      nil ->
        false

      ref when ref == e.turn_ref ->
        false

      ref ->
        not repo.exists?(
          from(m in Message,
            where:
              m.resident_id == ^e.resident_id and m.session_key == ^e.session_key and
                m.turn_ref == ^ref
          )
        )
    end
  end

  defp party_of(repo, session_key, resident_id) do
    case repo.one(
           from(s in Session,
             where: s.resident_id == ^resident_id and s.key == ^session_key,
             select: {s.account_id, s.private, s.shared}
           )
         ) do
      {_account, true, false} -> resident_id
      {account, _private, _shared} -> account
      nil -> nil
    end
  end

  # A message restored from the log has string keys; one built in process
  # has atoms. Both are one message.
  # A settlement whose terminal and every counted line are in is settled
  # `none`, unless a `LimitReported` already settled it `limit`.
  defp settled(multi, e) do
    Multi.run(multi, :settled, fn repo, _changes ->
      where = [
        resident_id: e.resident_id,
        session_key: e.session_key,
        runtime_turn_id: e.runtime_turn_id
      ]

      with %Settlement{n: n, settled_at: nil} = row when is_integer(n) <-
             repo.get_by(Settlement, where),
           count when count >= n <-
             repo.aggregate(
               from(a in Attempt,
                 where:
                   a.resident_id == ^e.resident_id and a.session_key == ^e.session_key and
                     a.runtime_turn_id == ^e.runtime_turn_id and a.seq <= ^n
               ),
               :count
             ) do
        repo.update_all(
          from(s in Settlement,
            where:
              s.resident_id == ^row.resident_id and s.session_key == ^row.session_key and
                s.runtime_turn_id == ^row.runtime_turn_id and is_nil(s.settled_at)
          ),
          set: [verdict: "none", settled_at: instant(e.at, e.at)]
        )
      end

      {:ok, :settled}
    end)
  end

  defp field(map, key), do: Map.get(map, key) || Map.get(map, Atom.to_string(key))

  defp actor_field(map, key) do
    case field(map, :actor) do
      %{} = actor -> field(actor, key)
      _other -> nil
    end
  end

  # Always microsecond precision: the column is `utc_datetime_usec`, and
  # an adapter that sends `2026-10-26T12:00:00Z` once crashed this
  # projector on the cast, which took the whole event-handling tree down
  # with it. A wire instant is normalised here, never trusted.
  defp instant(%DateTime{} = at, _fallback), do: usec(at)

  defp instant(iso, fallback) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, at, _offset} -> usec(at)
      _error -> fallback
    end
  end

  defp instant(_other, fallback), do: fallback

  defp usec(%DateTime{microsecond: {us, _precision}} = at), do: %{at | microsecond: {us, 6}}

  defp to_string_or_nil(nil), do: nil
  defp to_string_or_nil(atom) when is_atom(atom), do: Atom.to_string(atom)
  defp to_string_or_nil(string) when is_binary(string), do: string

  # A work run's field (kumbukumbu#136), read whichever way its map's
  # keys came: atoms as dispatched, strings as decoded from the log.
  defp work_field(e, key) do
    case Map.get(e, :work) do
      %{} = work -> Map.get(work, key) || Map.get(work, String.to_existing_atom(key))
      _none -> nil
    end
  end
end
