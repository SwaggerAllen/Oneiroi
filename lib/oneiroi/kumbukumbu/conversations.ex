defmodule Oneiroi.Kumbukumbu.Conversations do
  @moduledoc """
  Memory's service functions for conversations: the command edge, where
  session keys, turn refs, instants and content hashes are made, and the
  reads the transcript screen and the brain take.

  Reads for a witness run under the account's scope, which is the
  visibility rule itself (spec §6.3): an account sees the sessions it
  was party to and nothing else, enforced by the policy on the rows.
  The brain reads under the resident's scope and sees everything.
  """
  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Brain.SafeWord,
      Oneiroi.Kumbukumbu.Domains,
      Oneiroi.Kumbukumbu.Coders,
      Oneiroi.Kumbukumbu.Conversation,
      Oneiroi.Kumbukumbu.Events,
      Oneiroi.Kumbukumbu.Letters,
      Oneiroi.Kumbukumbu.Retrieval,
      Oneiroi.Kumbukumbu.Sessions,
      Oneiroi.Kumbukumbu.ConversationStore,
      Oneiroi.Kumbukumbu.MemoryStore,
      Oneiroi.Kumbukumbu.RetrievalStore,
      Oneiroi.Kumbukumbu.Traversal,
      Oneiroi.Kumbukumbu.Error
    ]

  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :conversations

  alias Oneiroi.Kumbukumbu.Conversations.Days
  alias Oneiroi.Kumbukumbu.Conversations.Service
  alias Oneiroi.Kumbukumbu.Conversations.ToolCalls

  defexport(attribute(arg1, arg2, arg3), do: Service.attribute(arg1, arg2, arg3))

  defexport(capture(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Service.capture(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(capture(arg1, arg2, arg3, arg4, arg5, arg6, arg7),
    do: Service.capture(arg1, arg2, arg3, arg4, arg5, arg6, arg7)
  )

  defexport(check_domain(arg1, arg2, arg3, arg4),
    do: Service.check_domain(arg1, arg2, arg3, arg4)
  )

  defexport(claim_turn(arg1, arg2, arg3, arg4, arg5),
    do: Service.claim_turn(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(clear_undeclared(arg1, arg2, arg3, arg4),
    do: Service.clear_undeclared(arg1, arg2, arg3, arg4)
  )

  defexport(coder_dropped(arg1, arg2, arg3, arg4),
    do: Service.coder_dropped(arg1, arg2, arg3, arg4)
  )

  defexport(compact(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Service.compact(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(context_of(arg1, arg2), do: Service.context_of(arg1, arg2))
  defexport(counts(arg1, arg2, arg3), do: Service.counts(arg1, arg2, arg3))
  defexport(day_sessions(arg1, arg2, arg3), do: Service.day_sessions(arg1, arg2, arg3))
  defexport(day_tag_points(arg1, arg2, arg3), do: Service.day_tag_points(arg1, arg2, arg3))

  defexport(days_counts(arg1, arg2, arg3, arg4, arg5),
    do: Days.counts(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(days_range(arg1, arg2, arg3), do: Days.range(arg1, arg2, arg3))
  defexport(days_sessions(arg1, arg2, arg3, arg4), do: Days.sessions(arg1, arg2, arg3, arg4))
  defexport(drew_on(arg1, arg2), do: Service.drew_on(arg1, arg2))
  defexport(drew_on(arg1, arg2, arg3), do: Service.drew_on(arg1, arg2, arg3))

  defexport(fail_capture(arg1, arg2, arg3, arg4, arg5),
    do: Service.fail_capture(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(fail_capture(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Service.fail_capture(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(failure(arg1, arg2), do: Service.failure(arg1, arg2))
  defexport(failures(arg1), do: Service.failures(arg1))
  defexport(fingerprints(arg1, arg2), do: Service.fingerprints(arg1, arg2))
  defexport(folder_label(arg1), do: Service.folder_label(arg1))
  defexport(hash(arg1), do: Service.hash(arg1))
  defexport(injections(arg1, arg2), do: Service.injections(arg1, arg2))
  defexport(last_at(arg1), do: Service.last_at(arg1))
  defexport(latest(arg1, arg2, arg3), do: Service.latest(arg1, arg2, arg3))
  defexport(latest_messages(arg1, arg2, arg3), do: Service.latest_messages(arg1, arg2, arg3))
  defexport(main_session(arg1, arg2, arg3), do: Service.main_session(arg1, arg2, arg3))
  defexport(messages_between(arg1, arg2, arg3), do: Service.messages_between(arg1, arg2, arg3))

  defexport(open_adapter(arg1, arg2, arg3, arg4),
    do: Service.open_adapter(arg1, arg2, arg3, arg4)
  )

  defexport(open_adapter(arg1, arg2, arg3, arg4, arg5),
    do: Service.open_adapter(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(open_imported(arg1, arg2, arg3, arg4),
    do: Service.open_imported(arg1, arg2, arg3, arg4)
  )

  defexport(open_now(arg1), do: Service.open_now(arg1))

  defexport(open_session(arg1, arg2, arg3, arg4, arg5),
    do: Service.open_session(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(open_session(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Service.open_session(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(open_turn(arg1, arg2), do: Service.open_turn(arg1, arg2))

  defexport(open_turn_surface(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Service.open_turn_surface(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(public_forward?(arg1), do: Service.public_forward?(arg1))
  defexport(reach_turn_identities(arg1, arg2), do: Service.reach_turn_identities(arg1, arg2))
  defexport(recent(arg1, arg2, arg3), do: Service.recent(arg1, arg2, arg3))

  defexport(record_context(arg1, arg2, arg3, arg4, arg5),
    do: Service.record_context(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(record_context(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Service.record_context(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(record_default_runs(arg1, arg2, arg3, arg4, arg5),
    do: Service.record_default_runs(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(record_retrieval(arg1, arg2, arg3, arg4, arg5),
    do: Service.record_retrieval(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(record_retrieval(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Service.record_retrieval(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(record_retrieval(arg1, arg2, arg3, arg4, arg5, arg6, arg7),
    do: Service.record_retrieval(arg1, arg2, arg3, arg4, arg5, arg6, arg7)
  )

  defexport(record_tool_calls(arg1, arg2, arg3, arg4, arg5),
    do: Service.record_tool_calls(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(report_acts(arg1, arg2), do: Service.report_acts(arg1, arg2))

  defexport(resolve_failure(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Service.resolve_failure(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(retrieval(arg1), do: Service.retrieval(arg1))
  defexport(retrieval(arg1, arg2), do: Service.retrieval(arg1, arg2))
  defexport(runtime_attached?(arg1, arg2), do: Service.runtime_attached?(arg1, arg2))
  defexport(sealed_words, do: Service.sealed_words())
  defexport(search(arg1, arg2, arg3), do: Service.search(arg1, arg2, arg3))

  defexport(search(arg1, arg2, arg3, arg4, arg5),
    do: Service.search(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(seen(arg1, arg2), do: Service.seen(arg1, arg2))
  defexport(session_kind(arg1, arg2), do: Service.session_kind(arg1, arg2))
  defexport(session_started?(arg1, arg2), do: Service.session_started?(arg1, arg2))

  defexport(session_started_since?(arg1, arg2, arg3),
    do: Service.session_started_since?(arg1, arg2, arg3)
  )

  defexport(sessions(arg1), do: Service.sessions(arg1))

  defexport(share_session(arg1, arg2, arg3, arg4),
    do: Service.share_session(arg1, arg2, arg3, arg4)
  )

  defexport(make_private(arg1, arg2, arg3), do: Service.make_private(arg1, arg2, arg3))

  defexport(since_compaction(arg1, arg2), do: Service.since_compaction(arg1, arg2))
  defexport(start_turn(arg1, arg2, arg3, arg4), do: Service.start_turn(arg1, arg2, arg3, arg4))
  defexport(stream(arg1, arg2), do: Service.stream(arg1, arg2))

  @doc """
  Opens a conversation from the opening command's fields as they are
  given, its stream named from them: an opening as an older build
  recorded it, which no production path writes any more. The suite's
  alone (daedalus#16).
  """
  defexport open_recorded(fields), test: true do
    alias Oneiroi.Kumbukumbu.Conversation

    fields = Map.put(fields, :id, Service.stream(fields.resident_id, fields.session_key))
    Conversation.dispatch_sited(struct!(Conversation.Commands.OpenSession, fields))
  end

  defexport(tag_domain(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Service.tag_domain(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  defexport(thread_message(arg1, arg2, arg3, arg4, arg5),
    do: Service.thread_message(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(thread_replies(arg1, arg2, arg3), do: Service.thread_replies(arg1, arg2, arg3))

  defexport(tool_calls_missing(arg1, arg2, arg3),
    do: Service.tool_calls_missing(arg1, arg2, arg3)
  )

  defexport(tool_calls_turn(arg1, arg2, arg3), do: ToolCalls.turn(arg1, arg2, arg3))
  defexport(tool_uses(arg1, arg2, arg3, arg4), do: Service.tool_uses(arg1, arg2, arg3, arg4))

  defexport(tool_uses(arg1, arg2, arg3, arg4, arg5),
    do: Service.tool_uses(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(transcript(arg1, arg2), do: Service.transcript(arg1, arg2))

  defexport(transcript_after(arg1, arg2, arg3, arg4),
    do: Service.transcript_after(arg1, arg2, arg3, arg4)
  )

  defexport(transcript_after(arg1, arg2, arg3, arg4, arg5),
    do: Service.transcript_after(arg1, arg2, arg3, arg4, arg5)
  )

  defexport(transcript_around(arg1, arg2, arg3, arg4),
    do: Service.transcript_around(arg1, arg2, arg3, arg4)
  )

  defexport(transcript_page(arg1, arg2, arg3, arg4),
    do: Service.transcript_page(arg1, arg2, arg3, arg4)
  )

  defexport(transcript_range(arg1, arg2, arg3, arg4),
    do: Service.transcript_range(arg1, arg2, arg3, arg4)
  )

  defexport(turn_exists?(arg1, arg2, arg3), do: Service.turn_exists?(arg1, arg2, arg3))
  defexport(turn_of_sequence(arg1, arg2, arg3), do: Service.turn_of_sequence(arg1, arg2, arg3))
  defexport(turn_place(arg1, arg2, arg3), do: Service.turn_place(arg1, arg2, arg3))
  defexport(turn_readable?(arg1, arg2, arg3), do: Service.turn_readable?(arg1, arg2, arg3))
  defexport(turn_ref, do: Service.turn_ref())
  defexport(turn_sealed?(arg1, arg2, arg3), do: Service.turn_sealed?(arg1, arg2, arg3))
  defexport(turn_surface(arg1, arg2, arg3), do: Service.turn_surface(arg1, arg2, arg3))
  defexport(turn_withheld?(arg1, arg2, arg3), do: Service.turn_withheld?(arg1, arg2, arg3))
  defexport(turns_since(arg1, arg2, arg3), do: Service.turns_since(arg1, arg2, arg3))
  defexport(uncompacted(arg1, arg2), do: Service.uncompacted(arg1, arg2))
  defexport(visible_session(arg1, arg2), do: Service.visible_session(arg1, arg2))
  defexport(within(arg1, arg2, arg3), do: Service.within(arg1, arg2, arg3))

  # A system registry (apsu#93): its projector and its telemetry, gathered
  # by `Oneiroi.Kumbukumbu`.
  @doc false
  def children, do: [Oneiroi.Kumbukumbu.Conversations.Projectors.Conversations]

  @doc false
  def telemetry_events, do: [[:oneiroi, :kumbukumbu, :turn_attributed]]

  # A system registry (apsu#93): `session_locked` says a session was
  # made private after its open (sunna/work#3), as `{resident_id, key}`
  # and never its words, so a socket joined before the lock re-checks
  # and closes (`OneiroiWeb.SessionChannel`).
  @doc false
  def pubsub_topics, do: [:session_locked]

  # A system registry (apsu#93): the error kinds this subsystem builds
  # (conventions §8), gathered into `Oneiroi.Kumbukumbu.errors/0`.
  @doc false
  def errors do
    [
      {:kumbukumbu_session_private,
       "the session is the resident's own under its contract: listed, not opened, until the resident shares it",
       remedy: "ask the resident, or renegotiate the term"},
      {:kumbukumbu_no_such_message,
       "the session holds no message at that cursor and no turn with that ref (kumbukumbu#57)",
       remedy: "read the cursor or the turn ref off the transcript"},
      {:kumbukumbu_range_invalid,
       "a range's bounds are ISO dates or ISO instants, and a day range runs forward over at most 366 days (kumbukumbu#57, #58)",
       remedy: "give YYYY-MM-DD or a full ISO instant, from no later than to"},
      {:kumbukumbu_domain_per_message,
       "a conversation has no domain of its own: each message carries one (P23-R1, kumbukumbu#72)",
       remedy:
         "open the session without a domain, and tag its messages: the composer's chip, or the tag route on a turn"},
      {:kumbukumbu_no_such_context,
       "no turn the scope may read has that ref, so there is no context to show: none was captured, or the turn is withheld from the reader (kumbukumbu#95)",
       remedy:
         "read the turn ref off a transcript you may open; a sealed turn or an unshared private session's shows none"},
      {:kumbukumbu_failure_settled,
       "that failed turn is already settled, run again or dismissed, from the chat or the bell (brain#143)",
       remedy: "nothing to do: one failure is settled once, wherever it is shown"},
      {:kumbukumbu_no_such_session, "no session with that key is open for the resident",
       remedy: "open one, or read the key off the session list"}
    ]
  end

  # A system registry (apsu#93): the settings this subsystem reads,
  # gathered into `Oneiroi.Kumbukumbu.config/0`; read as
  # `Config.fetch!(:kumbukumbu, key)` as before.
  @doc false
  def config do
    [
      {:open_minutes, "KUMBUKUMBU_OPEN_MINUTES",
       cast: :integer,
       default: "30",
       tag: :bound,
       usage:
         "how long after its last turn a conversation still counts as open (kumbukumbu#42): a runtime that quits says nothing, so open is spoken in lately; a guess at a working session's pauses, never measured"},
      {:in_flight_hours, "KUMBUKUMBU_IN_FLIGHT_HOURS",
       cast: :integer,
       default: "6",
       tag: :bound,
       usage:
         "how long a turn started and never captured keeps its conversation open (kumbukumbu#119): a runtime killed mid-turn never says so, and its turn stayed in flight forever; longer than any real turn, a guess"},
      {:late_session_wait_ms, "KUMBUKUMBU_LATE_SESSION_WAIT_MS",
       cast: :integer,
       default: "15000",
       tag: :bound,
       usage:
         "how long opening a conversation recorded late waits for its row to be readable before the caller hears it was late (kumbukumbu/conversations#5): three times Commanded's five-second wait, a guess; free-time slots were given up at five"}
    ]
  end
end
