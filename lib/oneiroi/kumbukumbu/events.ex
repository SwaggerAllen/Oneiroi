defmodule Oneiroi.Kumbukumbu.Events do
  @moduledoc """
  The conversation stream's events, version 1 (spec §3.1): one stream
  per session, `conversation-<resident_id>-<session_key>`, holding the
  turns of that session and what was put in front of the brain for each.

  A message on the wire is a map with `role`, `content`, `sent_at` (an
  ISO-8601 string: the codec restores `at` and the fields `instants:`
  names, and a list of maps is restored by the projector, which is the
  one reader), `hash` (the sha256 of the content), `actor` (kind, id,
  model), `refusal` (true when the brain's reply was one, spec §5) and,
  optional and absent before kumbukumbu#50, `instant_inferred` (true when
  the source carried no instant and `sent_at` only keeps the order).
  """
  # Every event struct, both streams': what other systems subscribe to
  # and match, and what the names of the stored types are (apsu#94).
  # oneiroi:allow unwrapped_export event structs others match; no function stands in for one
  use Boundary,
    deps: [Oneiroi.Kumbukumbu.Sessions, Oneiroi.Kumbukumbu.ConversationStore],
    exports: :all

  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :events

  defmodule SessionOpened do
    # `participants` are the account ids party to the session (spec
    # §6.3's visibility rule); a solo session carries the witness's, since
    # solo sessions are the witness's to read by default. Version 2 adds
    # `domain` (P23): the room, a slug or nil for the common room; the
    # store restarts for v0.2, so the upcaster is identity. Version 3
    # adds `label` and `runtime` (kumbukumbu#40): what an adapter's
    # conversation is called, the base name of the folder the runtime
    # ran in and never its path, and which runtime it is (`claude-code`),
    # each nil when not given; an earlier version reads as nil for both,
    # which is the truth about it. The kind `adapter` arrived with it, a
    # value and not a shape: the upcaster gives a session an adapter
    # opened as `main` before it the kind one opened now gets, by the
    # one rule in `Sessions.kind_for/2`. Version 4 adds `work`
    # (kumbukumbu#136): on a work run's conversation, its task, activity
    # and queue space (`task`, `act`, `space`, and `space_name`, the
    # succession workspace's name for a title, nil for the house), so its
    # title names its task; nil on every other session and on earlier
    # versions, whose work sessions keep the title `Work`. Version 5
    # identifies openings whose lost slot command can be recovered.
    use Oneiroi.Event,
      version: 5,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :kind,
        :adapter,
        :participants,
        :domain,
        :label,
        :runtime,
        :coder_slot,
        :work
      ]
  end

  defimpl Commanded.Event.Upcaster, for: SessionOpened do
    alias Oneiroi.Kumbukumbu.Sessions

    def upcast(event, _metadata) do
      event
      |> Map.put(:kind, Sessions.kind_for(event.kind, event.adapter))
      |> Map.put_new(:coder_slot, nil)
    end
  end

  defmodule SessionMadePrivate do
    # Opened under a contract that keeps solo sessions private (spec
    # §6.3, §6.12): the witness sees the row as locked and reads the
    # messages only once the resident shares the session (kumbukumbu#28).
    use Oneiroi.Event, version: 1, fields: [:id, :resident_id, :session_key]
  end

  defmodule TurnStarted do
    # The adapter contract's `turn-start` (spec §8): the session the next
    # tool calls are attributed to, and the id the capture will carry.
    # Version 2 adds, for a coder's turn (kumbukumbu#169, #170):
    # `runtime_turn_id`, the runtime's own id for the turn (Codex's
    # `turn_id`; nil under Claude Code, whose hook carries none); `model`,
    # the model the runtime reported at the turn's start, as reported and
    # never verified, nil until a capture reports one (TurnCaptured
    # version 4), else read as `model unreported`; `speaker`,
    # `"witness"` or `"platform"`, the platform's only when the turn-start
    # hook found a wake's pending nonce and it matched the wake sent;
    # `wake_id`, that wake; `lease_id`, the SHA-256 of the turn lease
    # minted for her primary coder's turn, the lease itself never stored.
    # Nil on every other turn and on version 1, which is the truth about it.
    use Oneiroi.Event,
      version: 3,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :turn_ref,
        :runtime_turn_id,
        :model,
        :speaker,
        :wake_id,
        :lease_id,
        :surface_kind
      ],
      added: [:runtime_turn_id, :model, :speaker, :wake_id, :lease_id, :surface_kind]
  end

  defmodule TurnSurfaceOpened do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :resident_id, :session_key, :turn_ref, :kind, :additions]
  end

  defmodule TurnClosed do
    # How a started turn ended (kumbukumbu#170, #171): `how` one of
    # `stop` (a Stop that did not continue the turn), `interrupt`,
    # `next_turn` (closed when the session's next turn started),
    # `session_end` and `sweep` (the launcher's next start, after the
    # runtime was killed). The lease minted at its start is stale from
    # here; written once a turn.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :resident_id, :session_key, :turn_ref, :how]
  end

  defmodule SessionEnded do
    # A coder's conversation ended (kumbukumbu#169, sunna#219): its
    # runtime's session-end hook, with the runtime's reason. Its open turn
    # is closed `session_end` beside it.
    use Oneiroi.Event, version: 1, fields: [:id, :resident_id, :session_key, :reason]
  end

  defmodule SessionResumed do
    # An ended coder's conversation resumed under the same key (sunna#219,
    # D8.8): only after a `SessionEnded`. Version 2 identifies a resume
    # whose lost slot command can be recovered.
    use Oneiroi.Event,
      version: 2,
      fields: [:id, :resident_id, :session_key, :coder_slot],
      added: [:coder_slot]
  end

  defmodule DelegationStarted do
    # A secondary run registered against a turn lease (kumbukumbu#170),
    # on the primary conversation's stream: its own `delegation_id`, the
    # step (`household`, `task`, `act`), the primary's `session_key` and
    # `turn_ref` taken from the lease and never from whichever turn is
    # open, the `lease_id` (the lease's SHA-256), the secondary's
    # `runtime` and the `worktree` it runs in.
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :delegation_id,
        :turn_ref,
        :lease_id,
        :household,
        :task,
        :act,
        :runtime,
        :worktree
      ]
  end

  defmodule CoderPermissionAsked do
    # A coder's permission prompt (truss#6) on the conversation of the turn
    # it belongs to: its request id, that turn and its step (`household`,
    # `task`, `act`, nil when the conversation is bound to none), the role
    # that asked, a secondary's delegation, the runtime, the tool and the
    # runtime's own words for the action. A secondary's turn and step are
    # its registration's (kumbukumbu#170). `record` keys it once.
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :request_id,
        :record,
        :turn_ref,
        :household,
        :task,
        :act,
        :role,
        :delegation_id,
        :runtime,
        :tool,
        :summary
      ]
  end

  defmodule CoderPermissionAnswered do
    # An answer to a coder's permission prompt (truss#6): the decision, who
    # gave it (`answered_by`, the witness or the platform, and the event's
    # actor), and the reason; a late answer's reason says why it acted on
    # nothing. `turn_ref` and the step repeat the prompt's.
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :request_id,
        :record,
        :turn_ref,
        :household,
        :task,
        :act,
        :decision,
        :answered_by,
        :reason
      ]
  end

  defmodule CoderPermissionSettled do
    # What came of a coder's permission prompt (truss#6): `applied`,
    # `expired`, `answered_at_machine`, `abandoned`, … as the truss stream
    # settled it. `turn_ref` and the step repeat the prompt's.
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :request_id,
        :record,
        :turn_ref,
        :household,
        :task,
        :act,
        :outcome
      ]
  end

  defmodule Delegated do
    # A secondary run's end (kumbukumbu#170), keyed by its id and written
    # once: the model it reported, when it started and ended, its outcome
    # (`done`, `failed`, `limited`, or `abandoned` when the daemon on
    # reconnect no longer listed it), the reason, the reset a limit
    # carried, the brief and the final message, and the secondary's own
    # session and turn ids as local facts, never a conversation's key.
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :delegation_id,
        :model,
        :started,
        :ended,
        :outcome,
        :reason,
        :reset,
        :brief,
        :final_message,
        :worker_session_id,
        :worker_turn_id
      ],
      instants: [:started, :ended, :reset]
  end

  defmodule AttemptRecorded do
    # One line of the local attempt record (kumbukumbu#171): the runtime's
    # turn, a local sequence number, the attempt's status (`completed`,
    # `failed`, `cancelled`), its error and the subagent's id when the
    # attempt was a subagent's. Once per (session, runtime turn, seq).
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :runtime_turn_id,
        :seq,
        :status,
        :error,
        :agent_id
      ]
  end

  defmodule AttemptsTerminated do
    # A turn's attempts reached their terminal (kumbukumbu#171): its kind
    # (`stop`, `interrupt`, `next_turn`, `session_end`, `sweep`) and `n`,
    # the number of attempt lines the spool held then. The settlement
    # waits until all `n` have arrived. Once per (session, runtime turn).
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :resident_id, :session_key, :runtime_turn_id, :kind, :n]
  end

  defmodule LimitReported do
    # A turn settled `limit` (kumbukumbu#171): its last root attempt
    # failed with an error the runtime's recorded fixture matches. The
    # reset when the error carried one, nil otherwise. At most once per
    # (session, runtime turn); what it blocks is sunna#219's.
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :turn_ref,
        :runtime_turn_id,
        :runtime,
        :reset,
        :error
      ],
      instants: [:reset]
  end

  defmodule TurnCaptured do
    # Idempotent on (session, timestamp, hash): the aggregate drops a
    # turn whose key it already holds, so a turn sent twice is stored
    # once (spec §8). `messages` is the turn's messages in order.
    # Version 2 adds `sealed` (kumbukumbu#95): the parties of the sealed
    # letter a turn answers (`resident:<id>` each), so its words are theirs
    # and its witness reads that it happened, never what it said; nil on
    # every other turn and on version 1.
    # Version 3 adds, for a coder's capture (kumbukumbu#169):
    # `runtime_turn_id`, the runtime's own turn id; `ending`, `stop`,
    # `interrupted` (his words alone) or `ended_without_stop` (settled by
    # a later terminal, his words alone); `reply_unavailable`, true when
    # no last assistant message came; and `stopped`, `ouroboros` when the
    # reply was cut at the safe word in capitals. Nil on earlier versions
    # and on every other capture, read as an ordinary stop.
    # Version 4 adds `model`, a coder's: the model its runtime reported
    # with the capture (Claude Code's Stop carries one, its prompt hook
    # none), as reported and never verified; it fills the turn's model
    # only where its start recorded none. Nil on earlier versions and on
    # every capture that reported none.
    # Version 6 adds the first dropped call on a coder stop (kumbukumbu#202).
    # Version 7 adds the tool lists by digest (kumbukumbu#216).
    use Oneiroi.Event,
      version: 7,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :turn_ref,
        :started_at,
        :messages,
        :sealed,
        :runtime_turn_id,
        :ending,
        :reply_unavailable,
        :stopped,
        :model,
        :surface_kind,
        :dropped_call,
        :presentations
      ],
      added: [
        :sealed,
        :runtime_turn_id,
        :ending,
        :reply_unavailable,
        :stopped,
        :model,
        :surface_kind,
        :dropped_call,
        :presentations
      ],
      instants: [:started_at]
  end

  defmodule MessageDomainTagged do
    # A turn's messages named into a domain (P23-R1, kumbukumbu#72): the
    # incoming message and her reply to it, by the turn's ref, as
    # `(person, domain)`, `person` "account:<id>" or "resident:<id>",
    # whose life it is; `domain` a slug, or nil for the common room. The
    # latest named domain is the conversation's current one, carried to
    # every untagged message after it. Either party, any time, before or
    # after the turn is captured; a tag is never a boundary (the contract
    # sets those, agathos-daimon#45).
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :resident_id, :session_key, :turn_ref, :person, :domain]
  end

  defmodule MessageThreaded do
    # A turn whose answer is also a reply in a thread (kumbukumbu#146), a
    # house thread or a task's under Work: `thread` its path, `reply` its
    # number there. Unread in the thread alone: the witness's count of
    # her chat (#75) leaves the turn's messages out.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :resident_id, :session_key, :turn_ref, :thread, :reply]
  end

  defmodule ContextAssembled do
    # What was put in front of the model, by citation and digest
    # (kumbukumbu#174). Inline legacy words survive only while folding
    # an old event or preparing its export. Version 4 keeps the index's
    # retrieval run by reference, its body and paragraph words stored
    # beside the sections' (kumbukumbu#250); a version 3 run inline reads
    # as it was.
    use Oneiroi.Event,
      version: 4,
      fields: [:id, :resident_id, :session_key, :turn_ref, :injections, :reach_evidence],
      added: [:reach_evidence]

    alias Oneiroi.Kumbukumbu.ConversationStore
    @doc false
    def prepare_append(event) do
      case ConversationStore.context_record_texts(event.injections) do
        texts when map_size(texts) == 0 ->
          {%{
             event
             | injections: Enum.map(event.injections, &ConversationStore.context_record_strip/1)
           }, nil}

        texts ->
          {%{
             event
             | injections: Enum.map(event.injections, &ConversationStore.context_record_strip/1)
           },
           fn conn ->
             ConversationStore.context_texts_write_before_append(
               conn,
               event.resident_id,
               texts,
               event.at
             )
           end}
      end
    end

    defimpl Commanded.Event.Upcaster do
      def upcast(%{injections: injections} = event, _metadata) when is_list(injections),
        do: %{
          event
          | injections: Enum.map(injections, &ConversationStore.context_record_upcast/1)
        }

      def upcast(event, _metadata), do: event
    end
  end

  defmodule TurnClaimed do
    # A submitted message's ref, claimed on the conversation's stream
    # before its turn runs (kumbukumbu#47): the claim is what makes a
    # retry a duplicate across processes and instances, since the stream's
    # version check lets one claim win. Machinery, not her life: not
    # exported.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :resident_id, :session_key, :turn_ref],
      export: false
  end

  defmodule RetrievalRecorded do
    # What retrieval did with each target in a turn (the resident's work
    # order, 2026-11-02; spec §6.3's F11 needs it): every use is
    # `%{target, stage, via}`, the target in citation form without the
    # slug (`bookmark/42`, `writing/the-bake-off`, `transcript/<key>`),
    # the stage `considered` (the memory agent ranked it), `returned`
    # (put in front of the brain, injected or handed back by a tool) or
    # `used` (the brain opened, read or cited it), and `via` the section
    # or tool. `ref` names the recording, since a turn on the adapter
    # contract records once per tool call. Measurement only: nothing is
    # reweighted from it until the resident has seen the numbers.
    #
    # Version 2 adds `embedding_model` (kumbukumbu#46, the resident's
    # letter #12): the model the ranked index's vectors came from, on a
    # recording whose index was ranked (it carries a `seed`), so "the
    # ranking is deterministic given its embeddings" holds across an
    # export and a move. Nil on every other recording, and on a version 1
    # event, which predates the ranking.
    #
    # Version 3 adds two fields learning from use reads (kumbukumbu#156,
    # #160, #162). `outputs`: the targets the turn's own outputs cite on
    # this recording (its reply, a letter, a document it writes), always a
    # list on a version 3 event, so a recording from before it (nil) is
    # never read for citations. `feedback`: on the feedback tool's
    # recording alone, `%{reading, used, refused}`: the reading `list` or
    # `flag`, the targets the list named, and each name refused with its
    # reason; nil elsewhere, and on an older event, whose feedback uses
    # replay as a list from before feedback every turn. `paths` (kumbukumbu
    # #159): on a recording carrying the index's returns, a map of each
    # return some connection brought to the paths it came along, each a
    # list of hops `%{from, to, type, label}`, or `"missing"` when its
    # caller did not know them; a return it does not name came by
    # similarity, with an empty path; nil on every other
    # recording, and on an older event, whose index returns are reached
    # with their path missing. `turn` (kumbukumbu#163): the turn's
    # citation without the slug, `transcript/<session>/<turn>`, when the
    # conversation knows the turn; nil when it does not, and on an older
    # event.
    @doc "Numeric historical feedback is always a bookmark, never another kind with the same number."
    def canonical(n, "feedback") when is_integer(n) and n > 0, do: "bookmark/#{n}"

    def canonical(name, "feedback") when is_binary(name) do
      case Integer.parse(name) do
        {n, ""} when n > 0 -> "bookmark/#{n}"
        _ -> name
      end
    end

    def canonical(target, _), do: target

    # Version 4 adds the typed final feedback record. Version 5 adds
    # authored citation routes alongside each return's original path.
    # A key in `citation_paths` adds citation as an origin. Version 6
    # stamps learning consent and canonical evidence. Nil on older events
    # preserves their original bookmark-only learning fold. Version 7 adds
    # report origins separately from learned paths (kumbukumbu#228).
    use Oneiroi.Event,
      version: 7,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :turn_ref,
        :ref,
        :uses,
        :learning,
        :embedding_model,
        :outputs,
        :feedback,
        :paths,
        :turn,
        :feedback_record,
        :citation_paths,
        :reports
      ],
      added: [
        :embedding_model,
        :outputs,
        :feedback,
        :paths,
        :turn,
        :feedback_record,
        :citation_paths,
        :learning,
        :reports
      ]
  end

  defmodule Compacted do
    # Compaction is ours (spec §5): a summary that never deletes history,
    # covering the session's messages through store sequence
    # `through_sequence`; the live transcript is what follows it.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :resident_id, :session_key, :turn_ref, :through_sequence, :summary]
  end

  defmodule CaptureFailed do
    # Loud on failure (spec §6.3): the turn the adapter could not deliver
    # whole, with the reason and nothing of the transcript. A turn
    # already delivered can also owe settlement; its pending retrieval
    # inputs stay in this stream so retry never needs to rerun the turn.
    # Version 4 adds `sealed` (kumbukumbu#258): the parties of the sealed
    # letter the failed turn answered, as `TurnCaptured` carries them, so
    # a failed sealed turn stays sealed with no message of its own; nil
    # on every other failure and on every earlier version.
    use Oneiroi.Event,
      version: 4,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :turn_ref,
        :reason,
        :surface_kind,
        :retrieval,
        :sealed
      ],
      added: [:surface_kind, :retrieval, :sealed]
  end

  defmodule CaptureFailureResolved do
    # `how` is `retried` or `marked_lost`, each with its actor.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :resident_id, :session_key, :turn_ref, :how]
  end

  defmodule SessionShared do
    # The resident sharing a solo session the contract made private
    # (spec §6.3); a decision event, so it carries the resident's note.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :resident_id, :session_key]
  end

  defmodule Reacted do
    # The witness's react on a message or a letter of hers (kumbukumbu#56):
    # numbered by the stream; it wakes nothing, and is told on her next
    # turn, wherever that is.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :target, :emoji]
  end

  defmodule DisclosureJudged do
    # The judge's verdict on a candidate held back by the ledger
    # (kumbukumbu#82): whether it discloses what its turn held that the
    # audience may not hear. Dyad-local and never the restricted words:
    # the decision it reviewed, the policy version, the audience, the
    # verdict and its reasons, the candidate's SHA-256, the fragments'
    # refs and the judge's model. `verdict` is clean, discloses or
    # failed (a call that did not answer in the form asked, fail-closed).
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :turn_ref,
        :decision,
        :policy_version,
        :audience,
        :verdict,
        :reasons,
        :candidate_sha,
        :fragment_refs,
        :model
      ]
  end

  defmodule ToolCallsRecorded do
    # A turn's tool calls, each its own record (kumbukumbu#257, brain#227):
    # in order, each with its round, tool, action, call id, the digest of
    # the tool list its request carried, and its texts by digest: the
    # arguments as emitted (the pieces as streamed, or a runner's raw
    # input), as received, the result as returned to her and what she was
    # shown back when it differs. The texts are stored in the turn
    # context's store (#174), written in the append's own transaction, and
    # travel with the export beside the context texts. `runtime` is
    # platform or runner; `outcome` how the turn ended (captured, stopped
    # or failed). The transcript line beside each call does not change.
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :turn_ref,
        :runtime,
        :model,
        :outcome,
        :calls
      ]

    alias Oneiroi.Kumbukumbu.ConversationStore

    @doc false
    def prepare_append(event) do
      texts =
        Enum.reduce(event.calls, %{}, fn call, acc ->
          Map.merge(acc, Map.get(call, :texts) || Map.get(call, "texts") || %{})
        end)

      calls = Enum.map(event.calls, &Map.drop(&1, [:texts, "texts"]))

      if map_size(texts) == 0,
        do: {%{event | calls: calls}, nil},
        else:
          {%{event | calls: calls},
           fn conn ->
             ConversationStore.context_texts_write_before_append(
               conn,
               event.resident_id,
               texts,
               event.at
             )
           end}
    end
  end

  defmodule ReactsTold do
    # The reacts through `through` were told her, on a turn of `session_key`.
    use Oneiroi.Event, version: 1, fields: [:id, :through, :session_key]
  end

  defmodule TraversalRecorded do
    # A traversal's run (kumbukumbu#151, #155): numbered by the stream,
    # `traversal-<resident_id>`. `origin` is `tool` (one she wrote) or
    # `default_context` (the index's edge pull, kumbukumbu#154); its turn
    # is `session_key` and `turn_ref`, both nil for a run with no open
    # turn. `refused` is the reason for an expression refused before it
    # ran, then `record` is nil: the diagnostic is the expression, the
    # reason, the actor and the instant, and nothing else. `continues` is
    # the number of the run a continuation picks up. `record` is what the
    # run gathered, kept, held back and filtered, from which every
    # reader's view is computed (`Oneiroi.Kumbukumbu.Traversal.View`).
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :number,
        :session_key,
        :turn_ref,
        :origin,
        :expression,
        :refused,
        :continues,
        :record
      ]
  end

  defmodule SplatDefaultSet do
    # Her own default expression for the splat (brain/bookmarks#2,
    # kumbukumbu/retrieval#11), on `traversal-<resident_id>`: the
    # branches it runs from the anchors, each the hops after the start,
    # or nil when she clears it back to the platform's. Who set it is the
    # actor, and when, the instant.
    use Oneiroi.Event, version: 1, fields: [:id, :branches]
  end
end
