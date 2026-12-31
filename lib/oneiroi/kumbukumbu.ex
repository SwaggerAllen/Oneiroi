defmodule Oneiroi.Kumbukumbu do
  @moduledoc """
  Memory (spec §6.3): transcripts first, in this slice. One conversation
  stream per session holds the turns captured there and what was put in
  front of the brain for each; the sessions, messages, capture failures
  and context injections are its projections, scoped by the resident and
  by the account party to the session, which is the visibility rule as a
  row policy rather than a check in a client.

  Bookmarks, tags and taggings live on the memory stream,
  `memory-<resident_id>` (#19), with the bookmark index built from them
  under a token budget and the compaction summary on the session. The
  behaviours of v0.1 moved to the character layer, `Oneiroi.Ethos`, in
  v0.2 (spec §6.17, P38): habits cite memory's moments and never live
  among them.
  """
  use Oneiroi.System, slug: :kumbukumbu

  use Boundary,
    top_level?: true,
    deps: [
      Oneiroi,
      Oneiroi.Brain.SafeWord,
      # For the bookmark numbers: minted by the resident aggregate so a
      # citation survives a rebuild (agathos-daimon#4); and the contract
      # text, the limits the madeleine keeps clear of (P2, P10).
      Oneiroi.AgathosDaimon,
      # A household audience is granted by its slug and resolved by its id
      # (kumbukumbu#102): the slug comes from the house's record.
      Oneiroi.Gaia,
      # The madeleine's vectors come from the provider port, metered under
      # the embeddings purpose like the library's (spec §6.3, P10).
      Oneiroi.Nisaba,
      Commanded,
      Pgvector,
      Postgrex,
      Commanded.Commands.Router,
      Commanded.Event.Handler,
      Commanded.Middleware,
      Commanded.Projections.Ecto,
      Commanded.Serialization.JsonDecoder,
      Ecto,
      Ecto.Changeset,
      Ecto.Multi,
      Ecto.Query,
      Ecto.Schema,
      Jason,
      # The passage worker (kumbukumbu#49).
      Oban
    ],
    exports: [
      # oneiroi:allow unwrapped_export a struct other systems pattern-match in error returns
      Error,
      # oneiroi:allow unwrapped_export event structs other systems subscribe to and match; their names are stored types
      {Events, []},
      # oneiroi:allow unwrapped_export a struct the brain and the library build and pass to recall
      Retrieval.CommonRecall.Candidate,
      # oneiroi:allow unwrapped_export the scene deriver the library hands to Oneiroi.Derived.step as a module
      Domains.SceneFacts,
      # oneiroi:allow unwrapped_export a behaviour Ethos implements: a module, not a call
      Memory.Tree,
      # oneiroi:allow unwrapped_export a behaviour Seshat implements: a module, not a call
      Memory.Records,
      # oneiroi:allow unwrapped_export a behaviour Eunomia implements: a module, not a call
      Domains.DisclosureJudge
    ]

  alias Oneiroi.Kumbukumbu.Coders
  alias Oneiroi.Kumbukumbu.Conversations
  alias Oneiroi.Kumbukumbu.ConversationStore
  alias Oneiroi.Kumbukumbu.Domains
  alias Oneiroi.Kumbukumbu.Letters
  alias Oneiroi.Kumbukumbu.Memory
  alias Oneiroi.Kumbukumbu.Readback
  alias Oneiroi.Kumbukumbu.Retrieval
  alias Oneiroi.Kumbukumbu.Search
  alias Oneiroi.Kumbukumbu.Sessions
  alias Oneiroi.Kumbukumbu.Traversal
  alias Oneiroi.Subsystem.Registry

  @impl Oneiroi.Component
  def licensing, do: [distribution: :service, license: "AGPL-3.0-or-later"]

  @impl Oneiroi.Component
  def oban_queues, do: registry(:oban_queues)

  # Every setting is a subsystem's (apsu#93), in facade order.
  @impl Oneiroi.Component
  def config, do: registry(:config)

  @impl Oneiroi.Component
  def telemetry_events, do: registry(:telemetry_events)

  @impl Oneiroi.Component
  def pubsub_topics, do: registry(:pubsub_topics)

  @impl Oneiroi.Component
  # Read on every error built (`Oneiroi.Error.build!/6`): every kind is
  # the subsystem's that builds it (apsu#93), gathered once.
  def errors, do: Registry.gathered(__MODULE__, :errors)

  @impl Oneiroi.Component
  def processes, do: registry(:processes)

  @impl Oneiroi.Component
  def children, do: registry(:children)

  # What the subsystems declare under `key` (apsu#93), in facade order:
  # read at run time, so the system names no subsystem's internals.
  defp registry(key), do: Registry.entries(__MODULE__, key)

  @doc "What a conversation is called where a person reads it (kumbukumbu#40)."
  @spec session_title(map()) :: String.t()
  defexport(session_title(session), span: false, do: Sessions.title(session))

  @doc "The session kinds a conversation may be (spec §6.4)."
  @spec session_kinds() :: [String.t()]
  defexport(session_kinds, span: false, do: Sessions.kinds())

  @doc "Whether the witness may write in a session of `kind` (kumbukumbu#40)."
  @spec writable_kind?(String.t()) :: boolean()
  defexport(writable_kind?(kind), span: false, do: Sessions.writable?(kind))

  @doc "What a runtime is called where it is read: `Claude Code` for `claude-code`, else the adapter's own name."
  @spec runtime_name(String.t() | nil, String.t() | nil) :: String.t() | nil
  defexport(runtime_name(runtime, adapter),
    span: false,
    do: Sessions.runtime_name(runtime, adapter)
  )

  @doc "Why a resident's nearest read of a kind is slow (apsu#85): its statements' plans, explained under her scope with her own latest vector, and the index and table facts; never a vector, parameter or row's content. `kumbukumbu_diagnostic_kind_unknown` for a kind it does not read."
  @spec nearest_diagnostic(String.t(), String.t()) :: {:ok, map()} | {:error, Oneiroi.Error.t()}
  defexport(nearest_diagnostic(resident_id, kind),
    do: Search.nearest_diagnostic_explain(resident_id, kind)
  )

  @doc "A resolved audience (kumbukumbu/domains#13): kind, id, and optionally participants, visibility and route."
  @spec audience(String.t(), String.t(), keyword()) :: map()
  defexport(audience(kind, id, opts \\ []),
    do: Domains.audience(kind, id, opts)
  )

  @doc "Whether a turn's composition may be delivered to an audience (kumbukumbu/domains#14): `{:ok, decision}`, or withheld by policy, nothing delivered."
  @spec delivery_check(String.t(), String.t() | nil, String.t() | nil, map()) ::
          {:ok, map()} | {:error, term()}
  defexport(delivery_check(resident_id, session_key, turn_ref, audience),
    do: Domains.ledger_check(resident_id, session_key, turn_ref, audience)
  )

  @doc "The same check with the words to be delivered (kumbukumbu#82): held back, the disclosure judge reviews them, and a clean verdict delivers."
  @spec delivery_check(String.t(), String.t() | nil, String.t() | nil, map(), String.t() | nil) ::
          {:ok, map()} | {:error, term()}
  defexport(delivery_check(resident_id, session_key, turn_ref, audience, candidate),
    do: Domains.ledger_check(resident_id, session_key, turn_ref, audience, candidate)
  )

  @doc "A turn's input ledger as a derived artifact keeps it (kumbukumbu#83): ids, refs, turns and labels, never words."
  @spec turn_ledger(String.t(), String.t() | nil, String.t() | nil) :: [map()]
  defexport(turn_ledger(resident_id, session_key, turn_ref),
    do: resident_id |> Domains.ledger_inputs(session_key, turn_ref) |> Domains.ledger_encode()
  )

  @doc "Whether a file's words at a commit may reach an audience (kumbukumbu#83): against the writing turn's ledger, reviewed when held back."
  @spec delivery_check_file(String.t(), map(), map(), map()) :: {:ok, map()} | {:error, term()}
  defexport(delivery_check_file(resident_id, turn, audience, file),
    do: Domains.ledger_check_file(resident_id, turn, audience, file)
  )

  @doc "A turn's calls as a reader may open them (kumbukumbu#258): `{:ok, turn}`, `{:closed, state, message}` or `:not_found`."
  defexport(tool_call_turn(reader, resident_id, turn_ref),
    do: Conversations.tool_calls_turn(reader, resident_id, turn_ref)
  )

  @doc "Records a turn's tool calls, each its own record (kumbukumbu#257)."
  defexport(record_tool_calls(resident_id, session_key, turn_ref, attrs, actor),
    do: Conversations.record_tool_calls(resident_id, session_key, turn_ref, attrs, actor)
  )

  @doc "Marks a turn whose call records could not be kept (kumbukumbu#257)."
  defexport(tool_calls_missing(resident_id, session_key, turn_ref),
    do: Conversations.tool_calls_missing(resident_id, session_key, turn_ref)
  )

  @doc "The words of a turn's sections that may hold restricted material (kumbukumbu#82), kept for the disclosure judge."
  defexport(note_sections(resident_id, turn_ref, texts),
    do: Domains.turn_reads_sections(resident_id, turn_ref, texts)
  )

  @doc "The section names whose words a disclosure judge may need (kumbukumbu#82)."
  defexport(restricted_sections(), do: Domains.ledger_restricted_sections())

  @doc "The soul lines an audience past the dyad may not hear, as guidance for a turn whose answer goes there (kumbukumbu/domains#15)."
  @spec soul_guidance(String.t(), map()) :: [String.t()]
  defexport(soul_guidance(resident_id, audience),
    do: Domains.ledger_soul_guidance(resident_id, audience)
  )

  @doc "A composition made for a named audience on purpose (kumbukumbu/domains#16): the sections and window rows kept, the citations withheld, the ledger recorded."
  @spec assemble_for(String.t(), String.t(), String.t(), map(), [String.t()], [map()]) :: map()
  defexport(assemble_for(resident_id, session_key, turn_ref, audience, names, rows),
    do: Domains.ledger_assemble(resident_id, session_key, turn_ref, audience, names, rows)
  )

  @doc "A page of a record a turn was shown (brain#177): its ref and version, the exact words and where they start; what the memory door's read check reads."
  @spec note_shown(String.t(), String.t() | nil, String.t(), String.t(), non_neg_integer()) ::
          :ok
  defexport(note_shown(resident_id, turn_ref, ref, text, from),
    do: Domains.turn_reads_shown(resident_id, turn_ref, ref, text, from)
  )

  @doc "What a turn was shown (brain#177): `[{ref, text, from}]`."
  @spec turn_shown(String.t(), String.t() | nil) :: [{String.t(), String.t(), non_neg_integer()}]
  defexport(turn_shown(resident_id, turn_ref),
    do: Domains.turn_reads_shown_of(resident_id, turn_ref)
  )

  @doc "A turn read these inputs deliberately (kumbukumbu/domains#14): its ledger counts them."
  @spec note_read(String.t(), String.t() | nil, [map()]) :: :ok
  defexport(note_read(resident_id, turn_ref, inputs),
    do: Domains.turn_reads_note(resident_id, turn_ref, inputs)
  )

  @doc "The labels a turn's derived artifact keeps (kumbukumbu#84): every distinct label its context held, never words; [] for no turn."
  @spec turn_labels(String.t(), String.t() | nil, String.t() | nil) :: [term()]
  defexport(turn_labels(resident_id, session_key, turn_ref),
    do:
      if(is_binary(turn_ref),
        do:
          resident_id
          |> Domains.ledger_inputs(session_key, turn_ref)
          |> Domains.ledger_label_set(),
        else: []
      )
  )

  @doc "One turn's learning record (kumbukumbu#161), read under the reader's rights to the turn: `{:ok, record}` or a refusal."
  @spec turn_learning(Oneiroi.Scope.t(), String.t(), String.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(turn_learning(scope, resident_id, turn_ref),
    do: Memory.turn_learning(scope, resident_id, turn_ref)
  )

  @doc "Settled citation targets for an output whose own read check has already passed. Filter each target under the reader's access before rendering."
  @spec output_targets(String.t(), String.t(), String.t() | nil) :: [String.t()]
  defexport(output_targets(resident_id, turn_ref, session_key),
    do: Memory.output_targets(resident_id, turn_ref, session_key)
  )

  @doc "`output_targets/3` for many `{turn_ref, session_key}` pairs of one resident in one read: a map from each pair to its targets. Filter each target under the reader's access before rendering."
  @spec outputs_targets(String.t(), [{String.t(), String.t() | nil}]) :: %{
          {String.t(), String.t() | nil} => [String.t()]
        }
  defexport(outputs_targets(resident_id, pairs),
    do: Memory.outputs_targets(resident_id, pairs)
  )

  @doc "The cutover record of the refold (kumbukumbu#162) for one resident: what it replayed, what it counted as not given, and the weights it could not reconstruct."
  @spec cutover_record(String.t()) :: map()
  defexport(cutover_record(resident_id), do: Memory.cutover_record(resident_id))

  @doc "Whether a turn has given its feedback already (kumbukumbu#156): a second call is refused."
  @spec feedback_given?(String.t(), String.t()) :: boolean()
  defexport(feedback_given?(resident_id, turn_ref),
    do: Memory.feedback_given?(resident_id, turn_ref)
  )

  @doc "The bookmarks a turn's feedback said it used (kumbukumbu#112), by number."
  @spec feedback_used(String.t(), String.t()) :: [pos_integer()]
  defexport(feedback_used(resident_id, turn_ref),
    do: Memory.feedback_used(resident_id, turn_ref)
  )

  @doc "Each numbered bookmark's labels by its anchor turn's domain (kumbukumbu/domains#12): `%{number => labels}`."
  @spec bookmark_labels(String.t(), [pos_integer()]) :: %{pos_integer() => [map()]}
  defexport(bookmark_labels(resident_id, numbers),
    do: Domains.ledger_bookmark_labels(resident_id, numbers)
  )

  @doc "A section of pieces was in a turn's context (kumbukumbu/domains#12): each piece joins its ledger by its own labels, with its own words for a judge."
  @spec note_pieces(String.t(), String.t() | nil, String.t(), [map()]) :: :ok
  defexport(note_pieces(resident_id, turn_ref, name, pieces),
    do: Domains.turn_reads_note(resident_id, turn_ref, Domains.ledger_piece_inputs(name, pieces))
  )

  @doc "A turn read a derived artifact (kumbukumbu#84): its kept labels join the turn's ledger, with its words for a judge; none kept is unclassified."
  @spec note_read_labelled(
          String.t(),
          String.t() | nil,
          String.t(),
          String.t(),
          term(),
          String.t()
        ) :: :ok
  defexport(note_read_labelled(resident_id, turn_ref, id, ref, labels, text),
    do:
      Domains.turn_reads_note(
        resident_id,
        turn_ref,
        Domains.ledger_read_inputs(id, ref, labels, text)
      )
  )

  @doc "Ledger inputs as a derived artifact keeps them (kumbukumbu#84): ids, refs, turns and labels."
  defexport(encode_inputs(inputs), do: Domains.ledger_encode(inputs))

  @doc "A whole conversation's messages as kept ledger inputs, by their domains (kumbukumbu#84), for a source read whole."
  defexport(transcript_ledger(resident_id, session_key),
    do:
      resident_id
      |> Domains.ledger_message_inputs(session_key, 100_000)
      |> Domains.ledger_encode()
  )

  @doc "The timeline's bookmarks' labels as kept labels (kumbukumbu#84): every domain they hold, or the common room."
  defexport(timeline_label_set(resident_id),
    do: Domains.ledger_label_set([%{labels: Domains.ledger_timeline_labels(resident_id)}])
  )

  @doc "What of a kept ledger may not reach `audience` (kumbukumbu/domains#16): the domains in conflict, [] when it all may; a source for a composition bound there."
  @spec ledger_withheld(String.t(), [map()], map()) :: [String.t()]
  defexport(ledger_withheld(resident_id, ledger, audience),
    do: Domains.ledger_withheld_domains(resident_id, ledger, audience)
  )

  @doc "A turn's messages' labels as kept labels (kumbukumbu/domains#11), or [] when no such turn is held: what a portrait claim citing it carries."
  @spec turn_label_set(String.t(), String.t()) :: [map()]
  defexport(turn_label_set(resident_id, turn_ref),
    do: Domains.ledger_turn_label_set(resident_id, turn_ref)
  )

  @doc "Kept labels as a kept ledger, one entry each (kumbukumbu/domains#11)."
  defexport(labels_ledger(labels), do: Domains.ledger_labels_ledger(labels))

  @doc "Her own request for a judge's read of her words against the soul lines an audience may not hear (kumbukumbu/domains#15); the soul never calls the judge otherwise."
  defexport(review_soul(resident_id, session_key, turn_ref, audience, text),
    do: Domains.ledger_review_soul(resident_id, session_key, turn_ref, audience, text)
  )

  @doc "The union of a kept ledger's labels (kumbukumbu#84), for a file read."
  @spec ledger_labels([map()] | nil) :: [term()] | nil
  defexport(ledger_labels(ledger),
    do:
      if(is_list(ledger),
        do: ledger |> Domains.ledger_decode() |> Domains.ledger_label_set(),
        else: nil
      )
  )

  @doc "A bookmark as a ledger input, labelled by its domain (kumbukumbu/domains#14)."
  @spec bookmark_input(String.t(), map()) :: map()
  defexport(bookmark_input(resident_id, bookmark),
    do: Domains.ledger_bookmark_input(resident_id, bookmark)
  )

  @doc "Opens a session of a kind for the resident with the accounts party to it; returns its key."
  @spec open_session(String.t(), String.t(), String.t(), [String.t()], Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(open_session(resident_id, kind, adapter, participants, actor),
    do: Conversations.open_session(resident_id, kind, adapter, participants, actor)
  )

  @doc "Opens a session with options: `private: true` keeps it the resident's own until shared (spec §6.3, §6.12)."
  @spec open_session(
          String.t(),
          String.t(),
          String.t(),
          [String.t()],
          Oneiroi.Actor.t(),
          keyword()
        ) ::
          {:ok, String.t()} | {:error, term()}
  defexport(open_session(resident_id, kind, adapter, participants, actor, opts),
    do: Conversations.open_session(resident_id, kind, adapter, participants, actor, opts)
  )

  @doc "Opens a session an import carried from another platform (kumbukumbu#37); returns its key."
  @spec open_imported(String.t(), String.t(), [String.t()], Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(open_imported(resident_id, adapter, participants, actor),
    do: Conversations.open_imported(resident_id, adapter, participants, actor)
  )

  @doc "Opens a session another runtime's adapter holds, kind `adapter`, called by its folder's base name and its runtime (kumbukumbu#40); returns its key."
  @spec open_adapter(String.t(), String.t(), [String.t()], Oneiroi.Actor.t(), keyword()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(open_adapter(resident_id, adapter, participants, actor, opts),
    do: Conversations.open_adapter(resident_id, adapter, participants, actor, opts)
  )

  @doc "What a folder is called in a conversation's name: its base name alone, never its path (kumbukumbu#40)."
  @spec folder_label(term()) :: String.t() | nil
  defexport(folder_label(path), do: Conversations.folder_label(path))

  @doc "Whether a resident has a conversation another runtime opened as `runtime` (`claude-code`): one attached to her (sunna#117)."
  @spec runtime_attached?(String.t(), String.t()) :: boolean()
  defexport(runtime_attached?(resident_id, runtime),
    do: Conversations.runtime_attached?(resident_id, runtime)
  )

  @doc "The platform's own conversation with a witness: kind `main` through the platform's adapter, the oldest, opened on first ask (kumbukumbu#40)."
  @spec main_session(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(main_session(resident_id, account_id, actor),
    do: Conversations.main_session(resident_id, account_id, actor)
  )

  @doc "Records that a turn began in a session (the adapter contract's turn-start, spec §8)."
  @spec start_turn(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(start_turn(resident_id, key, turn_ref, actor),
    do: Conversations.start_turn(resident_id, key, turn_ref, actor)
  )

  @doc """
  Starts a coder's turn (kumbukumbu#169, #170): records the runtime's
  turn id and reported model, closes the session's previous open turn,
  matches a wake's nonce (`speaker: :platform` on a match, else
  `:witness`) and mints the turn's lease for her primary's adapter
  conversation, returned once and recorded only as its SHA-256. `attrs`:
  `runtime_turn_id`, `model`, `wake_nonce`, each optional.
  """
  @spec start_turn(String.t(), String.t(), String.t(), Oneiroi.Actor.t(), map()) ::
          {:ok, %{lease: String.t() | nil, speaker: :witness | :platform}} | {:error, term()}
  defexport(start_turn(resident_id, key, turn_ref, actor, attrs),
    do: Coders.start_turn(resident_id, key, turn_ref, actor, attrs)
  )

  @doc "Closes a started turn `how`: stop, interrupt, next_turn, session_end or sweep (kumbukumbu#171); once a turn."
  @spec close_turn(String.t(), String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(close_turn(resident_id, key, turn_ref, how, actor),
    do: Coders.close_turn(resident_id, key, turn_ref, how, actor)
  )

  @doc "Records a platform resident turn's opening surface before model calls. The same ref reads the original choice."
  @spec open_turn_surface(
          String.t(),
          String.t(),
          String.t(),
          String.t(),
          [String.t()],
          Oneiroi.Actor.t()
        ) ::
          {:ok, map()} | {:error, term()}
  defexport(open_turn_surface(resident_id, key, turn_ref, kind, additions, actor),
    do: Conversations.open_turn_surface(resident_id, key, turn_ref, kind, additions, actor)
  )

  @doc "Read a resident's own tool surface and folding notice (kumbukumbu#216)."
  @spec turn_surface(String.t(), String.t(), String.t()) :: map() | nil
  defexport(turn_surface(id, key, ref), do: Conversations.turn_surface(id, key, ref))

  @doc "The turn a lease names while its conversation lives, or `unknown_lease` / `stale_lease` (kumbukumbu#170)."
  @spec lease_check(String.t(), String.t() | nil) ::
          {:ok, %{lease_id: String.t(), session_key: String.t(), turn_ref: String.t()}}
          | {:error, term()}
  defexport(lease_check(resident_id, lease), do: Coders.lease_check(resident_id, lease))

  @doc "Whether a started turn has not yet ended (kumbukumbu#170)."
  @spec turn_open?(String.t(), String.t(), String.t()) :: boolean()
  defexport(turn_open?(resident_id, key, turn_ref),
    do: Coders.turn_open?(resident_id, key, turn_ref)
  )

  @doc "A turn's own record (kumbukumbu#169): runtime turn id, reported model, speaker, how it ended; nil if never started."
  @spec turn_record(String.t(), String.t(), String.t()) :: map() | nil
  defexport(turn_record(resident_id, key, turn_ref),
    do: Coders.turn(resident_id, key, turn_ref)
  )

  @doc "The turn a runtime's own turn id names in a session, or nil (kumbukumbu#169)."
  @spec turn_ref_of(String.t(), String.t(), String.t() | nil) :: String.t() | nil
  defexport(turn_ref_of(resident_id, key, runtime_turn_id),
    do: Coders.turn_ref_of(resident_id, key, runtime_turn_id)
  )

  @doc "A session's turn records by turn ref, under a scope: runtime turn id, reported model, speaker, how each ended."
  @spec coder_turns(Oneiroi.Scope.t(), String.t()) :: map()
  defexport(coder_turns(scope, key), do: Coders.turns(scope, key))

  @doc "Records a coder's conversation ended by its runtime, closing its open turn (kumbukumbu#169, sunna#219)."
  @spec end_session(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(end_session(resident_id, key, reason, actor),
    do: Coders.end_session(resident_id, key, reason, actor)
  )

  @doc "Records an ended conversation resumed under its key; nothing when it had not ended."
  @spec resume_session(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(resume_session(resident_id, key, actor),
    do: Coders.resume_session(resident_id, key, actor)
  )

  @doc "A conversation's runtime, title, whether it ended and its open turn; nil for an unknown key."
  @spec conversation(String.t(), String.t()) :: map() | nil
  defexport(conversation(resident_id, key), do: Coders.conversation(resident_id, key))

  @doc "Her open adapter conversations in `runtime`, newest first."
  @spec open_coder_conversations(String.t(), String.t()) :: [map()]
  defexport(open_coder_conversations(resident_id, runtime),
    do: Coders.open_coder_conversations(resident_id, runtime)
  )

  @doc "Orders coder addressing edges with the resident's slot changes."
  @spec with_coder_slot_lock(String.t(), (-> result)) :: result | :aborted when result: var
  defexport(with_coder_slot_lock(resident_id, fun),
    do: Coders.coder_slots_locked(resident_id, fun)
  )

  @doc "The replacement for a coder conversation displaced from the slot, or nil."
  @spec coder_supersession(String.t(), String.t() | nil) :: map() | nil
  defexport(coder_supersession(resident_id, key),
    do: Coders.coder_slots_supersession(resident_id, key)
  )

  @doc """
  When nothing has been heard from a coder's conversation within the
  silence bound (kumbukumbu/coders#2), when it was last heard; nil while it is
  heard from. An unknown or ended conversation is silent, heard never.
  """
  @spec coder_silence(String.t(), String.t() | nil) :: %{heard_at: DateTime.t() | nil} | nil
  defexport(coder_silence(resident_id, key),
    do:
      if(Coders.coder_slots_silent?(resident_id, key),
        do: %{heard_at: Coders.coder_slots_heard_at(resident_id, key)}
      )
  )

  @doc "Recovers a slot-taking for the exact lifecycle event. The caller holds the slot lock."
  @spec recover_coder_slot(String.t(), String.t(), String.t(), integer()) ::
          :ok | {:error, term()}
  defexport(recover_coder_slot(resident_id, key, cause, version),
    do: Coders.coder_slots_take(resident_id, key, cause, version)
  )

  @doc "The recorded holder in this runtime, including a holder whose conversation ended."
  @spec coder_slot_key(String.t(), String.t()) :: String.t() | nil
  defexport(coder_slot_key(resident_id, runtime),
    do: Coders.coder_slots_key(resident_id, runtime)
  )

  @doc "Whether a keyed wake was permanently superseded."
  @spec superseded_coder_wake?(String.t(), String.t()) :: boolean()
  defexport(superseded_coder_wake?(resident_id, wake_id),
    do: Coders.coder_slots_superseded_wake?(resident_id, wake_id)
  )

  @doc "Unfinished coder slot sweeps, oldest first."
  @spec unfinished_coder_sweeps(String.t()) :: [map()]
  defexport(unfinished_coder_sweeps(resident_id), do: Coders.coder_slots_unfinished(resident_id))

  @doc "Records completion of a coder slot sweep."
  @spec complete_coder_sweep(String.t(), String.t()) :: :ok | {:error, term()}
  defexport(complete_coder_sweep(resident_id, cause),
    do: Coders.coder_slots_complete(resident_id, cause)
  )

  @doc "Marks a displaced coder's outstanding platform nonces."
  @spec supersede_coder_wakes(String.t(), String.t(), String.t()) :: :ok | {:error, term()}
  defexport(supersede_coder_wakes(resident_id, old, next),
    do: Coders.coder_slots_supersede_wakes(resident_id, old, next)
  )

  @doc "Moves a displaced coder's unread letters, including those with no step."
  @spec move_coder_letters(String.t(), String.t(), String.t()) :: :ok | {:error, term()}
  defexport(move_coder_letters(resident_id, old, next),
    do: Coders.coder_slots_move_letters(resident_id, old, next)
  )

  @doc "Recovers unfinished slot sweeps. The caller holds the resident's slot lock."
  @spec recover_coder_sweeps(String.t()) :: :ok | {:error, term()}
  defexport(recover_coder_sweeps(resident_id), do: Coders.coder_slots_recover(resident_id))

  @doc "Records a secondary run registered against a lease (kumbukumbu#170); `attrs`: session_key, turn_ref, lease_id, household, task, act, runtime, worktree."
  @spec start_delegation(String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, %{delegation_id: String.t()}} | {:error, term()}
  defexport(start_delegation(resident_id, attrs, actor),
    do: Coders.start_delegation(resident_id, attrs, actor)
  )

  @doc "Records a run's end once, keyed by its id; a repeat answers the first (`first: false`)."
  @spec end_delegation(String.t(), String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(end_delegation(resident_id, delegation_id, attrs, actor),
    do: Coders.end_delegation(resident_id, delegation_id, attrs, actor)
  )

  @doc "Ends each listed run still open `abandoned` (kumbukumbu#170, truss#4)."
  @spec mark_abandoned(String.t(), [String.t()], Oneiroi.Actor.t()) :: :ok
  defexport(mark_abandoned(resident_id, ids, actor),
    do: Coders.mark_abandoned(resident_id, ids, actor)
  )

  @doc "A delegation's record with its lease's turn; nil for an unknown id."
  @spec delegation(String.t(), String.t()) :: map() | nil
  defexport(delegation(resident_id, delegation_id),
    do: Coders.delegation(resident_id, delegation_id)
  )

  @doc "Her runs registered and not yet ended, oldest first."
  @spec open_delegations(String.t()) :: [map()]
  defexport(open_delegations(resident_id), do: Coders.open_delegations(resident_id))

  @doc "A step's runs, open and ended, oldest first."
  @spec delegations_for_step(String.t(), String.t(), pos_integer(), String.t()) :: [map()]
  defexport(delegations_for_step(resident_id, household, task, act),
    do: Coders.delegations_for_step(resident_id, household, task, act)
  )

  @doc "Records a runtime turn's attempt lines and terminal (kumbukumbu#171) and answers its settlement: `pending`, or `settled` with `limit` or `none`."
  @spec record_attempts(
          String.t(),
          String.t(),
          String.t(),
          [map()],
          map() | nil,
          Oneiroi.Actor.t()
        ) ::
          {:ok, %{settlement: String.t(), verdict: String.t() | nil}} | {:error, term()}
  defexport(record_attempts(resident_id, key, runtime_turn_id, lines, terminal, actor),
    do: Coders.record_attempts(resident_id, key, runtime_turn_id, lines, terminal, actor)
  )

  @doc """
  Records a stage of a coder's permission prompt (`asked`, `answered` or
  `settled`) on the conversation of the turn it belongs to (truss#6):
  `attrs` carries `session_key`, `request_id`, `record` (its once-key)
  and the stage's facts. A repeated `record` writes nothing.
  """
  @spec record_permission(String.t(), String.t(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(record_permission(resident_id, stage, attrs, actor),
    do: Coders.record_permission(resident_id, stage, attrs, actor)
  )

  @doc "Whether a session holds a settlement not yet settled (sunna#219 waits on it)."
  @spec settlement_pending?(String.t(), String.t()) :: boolean()
  defexport(settlement_pending?(resident_id, key),
    do: Coders.settlement_pending?(resident_id, key)
  )

  @doc "A runtime turn's attempt lines, in order, subagents' among them."
  @spec attempts(String.t(), String.t(), String.t()) :: [map()]
  defexport(attempts(resident_id, key, runtime_turn_id),
    do: Coders.attempts(resident_id, key, runtime_turn_id)
  )

  @doc "Issues a wake or a Stop continuation for a letter; the nonce is returned once, recorded as its SHA-256 (kumbukumbu#169)."
  @spec issue_wake(String.t(), String.t() | nil, pos_integer(), :daemon | :continuation) ::
          {:ok, %{wake_id: String.t(), nonce: String.t()}} | {:error, term()}
  defexport(issue_wake(resident_id, key, letter, via),
    do: Coders.issue_wake(resident_id, key, letter, via)
  )

  @doc "A Stop continuation for a letter waiting in `key`, or `nothing_waiting` / `bound_exceeded` (kumbukumbu#169)."
  @spec continuation(String.t(), String.t(), pos_integer()) ::
          {:ok, %{nonce: String.t(), line: String.t()}} | {:error, term()}
  defexport(continuation(resident_id, key, letter),
    do: Coders.continuation(resident_id, key, letter)
  )

  @doc "Routes every letter for a step to its binding's key (kumbukumbu#169); the numbers routed."
  @spec route_letters(String.t(), map(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, [pos_integer()]} | {:error, term()}
  defexport(route_letters(resident_id, step, key, actor),
    do: Coders.route_letters(resident_id, step, key, actor)
  )

  @doc "A letter's effective key, the turn that named it and that turn once ended (kumbukumbu#169)."
  @spec letter_status(String.t(), pos_integer()) :: map()
  defexport(letter_status(resident_id, number), do: Coders.letter_status(resident_id, number))

  @doc "Her coder's letters routed to `key` and unread there."
  @spec held_letters(String.t(), String.t()) :: [pos_integer()]
  defexport(held_letters(resident_id, key), do: Coders.held_letters(resident_id, key))

  defexport(held_coder_routes(resident_id, key), do: Coders.held_coder_routes(resident_id, key))

  @doc "Her coder's letters held with no key for the steps given (`%{household_id, task, act}`), oldest first: a pending binding's (truss#10)."
  @spec pending_letters(String.t(), [map()]) :: [pos_integer()]
  defexport(pending_letters(resident_id, steps), do: Coders.pending_letters(resident_id, steps))

  @doc "Captures a turn's messages, idempotently on (session, started_at, content)."
  @spec capture(String.t(), String.t(), String.t(), DateTime.t(), [map()], Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(capture(resident_id, key, turn_ref, started_at, messages, actor),
    do: Conversations.capture(resident_id, key, turn_ref, started_at, messages, actor)
  )

  @doc "What a witness reads in place of a sealed turn's words (kumbukumbu#95)."
  defexport(sealed_words(), do: Conversations.sealed_words())

  @doc "Whether a sealed message is a forward receipt the witness may read."
  defexport(public_forward?(message), do: Conversations.public_forward?(message))

  @doc "A turn captured sealed to a letter's parties (kumbukumbu#95): `sealed:` the parties, its words theirs."
  defexport(capture(resident_id, key, turn_ref, started_at, messages, actor, opts),
    do: Conversations.capture(resident_id, key, turn_ref, started_at, messages, actor, opts)
  )

  @doc """
  Claims a submitted message's ref before its turn runs (kumbukumbu#47):
  `:claimed`, or `:duplicate` when the ref was captured, or claimed since
  `stale_before` (another process or instance has it in hand).
  """
  @spec claim_turn(String.t(), String.t(), String.t(), DateTime.t(), Oneiroi.Actor.t()) ::
          :claimed | :duplicate | {:error, term()}
  defexport(claim_turn(resident_id, key, turn_ref, stale_before, actor),
    do: Conversations.claim_turn(resident_id, key, turn_ref, stale_before, actor)
  )

  @doc "Records what retrieval did in a turn: each use `%{target, stage, via}`, stage considered, returned or used; `feedback:` the feedback tool's reading, list and refusals (kumbukumbu#156)."
  @spec report_acts(String.t(), pos_integer()) :: [map()]
  defexport(report_acts(id, number), do: Conversations.report_acts(id, number))

  @spec record_retrieval(
          String.t(),
          String.t(),
          String.t(),
          [map()],
          Oneiroi.Actor.t(),
          keyword()
        ) ::
          :ok | {:error, term()}
  defexport(record_retrieval(resident_id, key, turn_ref, uses, actor, opts \\ []),
    do: Conversations.record_retrieval(resident_id, key, turn_ref, uses, actor, opts)
  )

  @doc "Each target retrieval touched, with how often it was considered, returned and used, and when last returned and used; `kind:` or `target:` narrows it."
  @spec retrieval(Oneiroi.Scope.t(), keyword()) :: [map()]
  defexport(retrieval(scope, opts), do: Conversations.retrieval(scope, opts))

  @doc "Records what was put in front of the brain for a turn, each blob with its reason."
  @spec record_context(String.t(), String.t(), String.t(), [map()], Oneiroi.Actor.t(), keyword()) ::
          :ok | {:error, Error.t()}
  defexport(record_context(resident_id, key, turn_ref, injections, actor, opts \\ []),
    do: Conversations.record_context(resident_id, key, turn_ref, injections, actor, opts)
  )

  @doc """
  Records default context's run as the turn opens (kumbukumbu/traversal#6):
  `{:ok, injections}` with the index's marked recorded, so the turn's
  recorded context does not record it again.
  """
  @spec record_default_runs(String.t(), String.t(), String.t(), [map()], Oneiroi.Actor.t()) ::
          {:ok, [map()]} | {:error, term()}
  defexport(record_default_runs(resident_id, key, turn_ref, injections, actor),
    do: Conversations.record_default_runs(resident_id, key, turn_ref, injections, actor)
  )

  @doc "The turn's reaches under the caller's session and record rights."
  defexport(reach_record(resident_id, turn_ref, scope, visible_target),
    do:
      Retrieval.reach_records_record(
        resident_id,
        turn_ref,
        scope,
        visible_target,
        &Conversations.turn_readable?/3
      )
  )

  @doc "Closed-field reach pattern counts under the caller's session and record rights."
  defexport(retrieval_patterns(resident_id, scope, visible_target),
    do:
      Retrieval.reach_records_counts(
        resident_id,
        scope,
        visible_target,
        &Conversations.turn_readable?/3
      )
  )

  @doc "Names a resume section's turn references in the graph grain."
  defexport(reach_turn_identities(resident_id, refs),
    do: Conversations.reach_turn_identities(resident_id, refs)
  )

  @doc "Reads the fixed one-hop graph evidence at context build time."
  defexport(reach_graph(resident_id, slug, anchors),
    do: Traversal.graph_reach_snapshot(resident_id, slug, anchors)
  )

  @doc "Records a turn that could not be captured whole."
  @spec fail_capture(String.t(), String.t(), String.t(), String.t(), Oneiroi.Actor.t(), keyword()) ::
          :ok | {:error, term()}
  defexport(fail_capture(resident_id, key, turn_ref, reason, actor, opts \\ []),
    do: Conversations.fail_capture(resident_id, key, turn_ref, reason, actor, opts)
  )

  @doc "Resolves a capture failure: retried or marked lost, with the actor's note."
  @spec resolve_failure(
          String.t(),
          String.t(),
          String.t(),
          String.t(),
          String.t(),
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(resolve_failure(resident_id, key, turn_ref, how, note, actor),
    do: Conversations.resolve_failure(resident_id, key, turn_ref, how, note, actor)
  )

  @doc "The resident shares a solo session the contract made private."
  @spec share_session(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(share_session(resident_id, key, note, actor),
    do: Conversations.share_session(resident_id, key, note, actor)
  )

  @doc "Locks a session opened open (sunna/work#3): private to her witness from now, what it captured keyed to her; once, never a shared one. The platform's."
  @spec make_session_private(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(make_session_private(resident_id, key, actor),
    do: Conversations.make_private(resident_id, key, actor)
  )

  @doc "Every message sent in [from, to) across the resident's sessions, in order, under the resident's scope: what the nightly pass reads."
  @spec messages_between(String.t(), DateTime.t(), DateTime.t()) ::
          [Oneiroi.Kumbukumbu.ConversationStore.Message.t()]
  defexport(messages_between(resident_id, from, to),
    do: Conversations.messages_between(resident_id, from, to)
  )

  @doc "The current domain of a conversation (P23-R1, kumbukumbu#72): the last one named in it, as `%{person, domain}`, or nil for the common room."
  @spec domain_now(String.t(), String.t() | nil) :: map() | nil
  defexport(domain_now(resident_id, session_key),
    do: Domains.rooms_current(resident_id, session_key)
  )

  @doc "A session row's current domain (kumbukumbu#72), read off the row: the last one named, or its opening one, or nil."
  @spec session_domain(map()) :: map() | nil
  defexport(session_domain(session),
    do: Domains.rooms_of_session(session, session.resident_id)
  )

  @doc "What a search from a turn in `session_key` reaches (kumbukumbu#72): its domain and the common room, or every domain when `across?`."
  @spec within(String.t(), String.t() | nil, boolean()) :: :any | {:domain, map() | nil}
  defexport(within(resident_id, session_key, across?),
    do: Conversations.within(resident_id, session_key, across?)
  )

  @doc "Whether a domain may be named in a session (kumbukumbu#90): the common room always, any other only when declared in the agreement."
  @spec check_domain(String.t(), String.t(), String.t() | nil, String.t() | nil) ::
          :ok | {:error, term()}
  defexport(check_domain(resident_id, key, person, domain),
    do: Conversations.check_domain(resident_id, key, person, domain)
  )

  @doc "Tags a turn's messages into a domain (kumbukumbu#72), by its ref, before or after it is captured; `domain` nil is the common room, `person` nil the conversation's counterpart."
  @spec tag_domain(
          String.t(),
          String.t(),
          String.t(),
          String.t() | nil,
          String.t() | nil,
          Oneiroi.Actor.t()
        ) :: :ok | {:error, term()}
  defexport(tag_domain(resident_id, key, turn_ref, person, domain, actor),
    do: Conversations.tag_domain(resident_id, key, turn_ref, person, domain, actor)
  )

  @doc "The sessions a scope sees, newest first."
  @spec sessions(Oneiroi.Scope.t()) :: [Oneiroi.Kumbukumbu.ConversationStore.Session.t()]
  defexport(sessions(scope), do: Conversations.sessions(scope))

  @doc "How often she called the tools named since `since` (kumbukumbu#71): `[%{name, day, kind, count}]`, names only, never arguments or answers."
  @spec tool_uses(term(), String.t(), [String.t()], DateTime.t()) :: [map()]
  defexport(tool_uses(scope, resident_id, names, since),
    do: Conversations.tool_uses(scope, resident_id, names, since)
  )

  @doc "Count historical names and their canonical action equivalents."
  @spec tool_uses(term(), String.t(), [String.t()], DateTime.t(), [map()]) :: [map()]
  defexport(tool_uses(scope, resident_id, names, since, selectors),
    do: Conversations.tool_uses(scope, resident_id, names, since, selectors)
  )

  @doc "The session as `transcript/2` opens or refuses it, without its messages (kumbukumbu#132)."
  @spec visible_session(Oneiroi.Scope.t(), String.t()) :: {:ok, map()} | {:error, term()}
  defexport(visible_session(scope, key), do: Conversations.visible_session(scope, key))

  @doc "A session's kind (main, free_time, housekeeping, …), or nil when the resident holds no such session."
  @spec session_kind(String.t(), String.t()) :: String.t() | nil
  defexport(session_kind(resident_id, key), do: Conversations.session_kind(resident_id, key))

  @doc "Whether a turn of hers began in the session (sunna#172): one captured, or one started and not yet captured."
  @spec session_started?(String.t(), String.t()) :: boolean()
  defexport(session_started?(resident_id, key),
    do: Conversations.session_started?(resident_id, key)
  )

  @doc "Whether a turn of hers began in the session at or after `since` (sunna#172, #188): a work run in her task session, which her earlier runs share, reached her."
  @spec session_started_since?(String.t(), String.t(), DateTime.t()) :: boolean()
  defexport(session_started_since?(resident_id, key, since),
    do: Conversations.session_started_since?(resident_id, key, since)
  )

  @doc "A session and its messages in order, under a scope."
  @spec transcript(Oneiroi.Scope.t(), String.t()) ::
          {:ok, Oneiroi.Kumbukumbu.ConversationStore.Session.t(),
           [Oneiroi.Kumbukumbu.ConversationStore.Message.t()]}
          | {:error, term()}
  defexport(transcript(scope, key), do: Conversations.transcript(scope, key))

  @doc "A page of a session by place (kumbukumbu#94): `{:ok, session, messages, total}`, from a 0-based offset, at most `limit`, read in the database."
  defexport(transcript_range(scope, key, offset, limit),
    do: Conversations.transcript_range(scope, key, offset, limit)
  )

  @doc "Whether a turn is in a session the scope may read, with no count of its place."
  @spec turn_exists?(term(), String.t(), String.t()) :: boolean()
  defexport(turn_exists?(scope, key, turn_ref),
    do: Conversations.turn_exists?(scope, key, turn_ref)
  )

  @doc "Where a turn sits in its session (kumbukumbu#94): `{offset, count}`, or nil."
  defexport(turn_place(scope, key, turn_ref),
    do: Conversations.turn_place(scope, key, turn_ref)
  )

  @doc "Whether a turn of hers is sealed to a letter's parties (kumbukumbu#95): a witness reads it as having been said, never what."
  @spec turn_sealed?(String.t(), String.t(), String.t()) :: boolean()
  defexport(turn_sealed?(resident_id, key, turn_ref),
    do: Conversations.turn_sealed?(resident_id, key, turn_ref)
  )

  @doc "The turn that holds a ledger's sequence in a session (kumbukumbu#163): its ref, or nil."
  defexport(turn_of_sequence(scope, key, sequence),
    do: Conversations.turn_of_sequence(scope, key, sequence)
  )

  @doc "A page of a session's transcript: the last `limit` messages before a `{sequence, position}` cursor (nil for the newest), and whether earlier ones remain."
  @spec transcript_page(
          Oneiroi.Scope.t(),
          String.t(),
          {integer(), integer()} | nil,
          pos_integer()
        ) ::
          {:ok, Oneiroi.Kumbukumbu.ConversationStore.Session.t(),
           [Oneiroi.Kumbukumbu.ConversationStore.Message.t()], boolean()}
          | {:error, term()}
  defexport(transcript_page(scope, key, before, limit),
    do: Conversations.transcript_page(scope, key, before, limit)
  )

  @doc "A page of a session's transcript forward (kumbukumbu#57): the first `limit` messages after a `{sequence, position}` cursor (nil for the oldest), and whether later ones remain; `opts` `turn:` keeps one turn's, `fields:` reads only those columns (sima-qian#95)."
  @spec transcript_after(
          Oneiroi.Scope.t(),
          String.t(),
          {integer(), integer()} | nil,
          non_neg_integer(),
          keyword()
        ) ::
          {:ok, Oneiroi.Kumbukumbu.ConversationStore.Session.t(),
           [Oneiroi.Kumbukumbu.ConversationStore.Message.t()], boolean()}
          | {:error, term()}
  defexport(transcript_after(scope, key, after_cursor, limit, opts \\ []),
    do: Conversations.transcript_after(scope, key, after_cursor, limit, opts)
  )

  @doc "The window of a session's transcript around a message's cursor or a turn's first message (kumbukumbu#57), with whether earlier and later ones remain."
  @spec transcript_around(
          Oneiroi.Scope.t(),
          String.t(),
          {:cursor, {integer(), integer()}} | {:turn, String.t()},
          pos_integer()
        ) :: {:ok, Oneiroi.Kumbukumbu.ConversationStore.Session.t(), map()} | {:error, term()}
  defexport(transcript_around(scope, key, anchor, limit),
    do: Conversations.transcript_around(scope, key, anchor, limit)
  )

  @doc "A range's bounds as instants (kumbukumbu#57): each an ISO date (a whole local day in the resident's zone) or an ISO instant, nil for open."
  @spec day_range(String.t(), String.t() | nil, String.t() | nil) ::
          {:ok, DateTime.t() | nil, DateTime.t() | nil} | {:error, term()}
  defexport(day_range(resident_id, from, to), do: Conversations.days_range(resident_id, from, to))

  @doc "Per local day of a range, the bookmarks and messages it holds (kumbukumbu#58); messages under the scope, of one session when `key` is given."
  @spec day_counts(
          Oneiroi.Scope.t(),
          String.t(),
          String.t() | nil,
          String.t() | nil,
          String.t() | nil
        ) :: {:ok, map()} | {:error, term()}
  defexport(day_counts(scope, resident_id, from, to, key),
    do: Conversations.days_counts(scope, resident_id, from, to, key)
  )

  @doc "Per local day of a range, the sessions spoken in, with their first and last instants and counts, never words (kumbukumbu#60); a locked session by its row's receipts."
  @spec session_days(Oneiroi.Scope.t(), String.t(), String.t() | nil, String.t() | nil) ::
          {:ok, %{String.t() => [map()]}} | {:error, term()}
  defexport(session_days(scope, resident_id, from, to),
    do: Conversations.days_sessions(scope, resident_id, from, to)
  )

  @doc "The last `count` messages of a session, for the brain's live transcript."
  @spec recent(String.t(), String.t(), pos_integer()) :: [
          Oneiroi.Kumbukumbu.ConversationStore.Message.t()
        ]
  defexport(recent(resident_id, key, count), do: Conversations.recent(resident_id, key, count))

  @doc "How many turns the resident's conversations of `kind` captured since `at` (sunna#34's floor)."
  @spec turns_since(String.t(), String.t(), DateTime.t()) :: non_neg_integer()
  defexport(turns_since(resident_id, kind, at),
    do: Conversations.turns_since(resident_id, kind, at)
  )

  @doc "How many of a session's messages came before `at`, and how many it holds in all (sunna#34's day range)."
  @spec counts(String.t(), String.t(), DateTime.t()) :: {non_neg_integer(), non_neg_integer()}
  defexport(counts(resident_id, key, at), do: Conversations.counts(resident_id, key, at))

  @doc "The turns named into a domain in `[from, to)` (kumbukumbu#100): session, turn, person, domain."
  @spec day_tag_points(String.t(), DateTime.t(), DateTime.t()) :: [map()]
  defexport(day_tag_points(resident_id, from_at, to_at),
    do: Conversations.day_tag_points(resident_id, from_at, to_at)
  )

  @doc "Returns every turn in `[from, to)` named into an undeclared domain to the common room (kumbukumbu#100)."
  @spec clear_undeclared(String.t(), DateTime.t(), DateTime.t(), Oneiroi.Actor.t()) ::
          {:ok, non_neg_integer()}
  defexport(clear_undeclared(resident_id, from_at, to_at, actor),
    do: Conversations.clear_undeclared(resident_id, from_at, to_at, actor)
  )

  @doc "The conversations with messages in `[from, to)` (kumbukumbu#73): key, kind, label, messages, first and last turn refs, and where a transcript read of the span starts."
  @spec day_sessions(String.t(), DateTime.t(), DateTime.t()) :: [map()]
  defexport(day_sessions(resident_id, from_at, to_at),
    do: Conversations.day_sessions(resident_id, from_at, to_at)
  )

  @doc "The last `count` messages of a session whatever any compaction covered, and how many it holds in all (brain#60)."
  @spec latest(String.t(), String.t(), pos_integer()) ::
          {[Oneiroi.Kumbukumbu.ConversationStore.Message.t()], non_neg_integer()}
  defexport(latest(resident_id, key, count), do: Conversations.latest(resident_id, key, count))

  @doc "The last `count` messages of a session whatever any compaction covered, without the count `latest/3` pays for (kumbukumbu#139)."
  @spec latest_messages(String.t(), String.t(), pos_integer()) ::
          [Oneiroi.Kumbukumbu.ConversationStore.Message.t()]
  defexport(latest_messages(resident_id, key, count),
    do: Conversations.latest_messages(resident_id, key, count)
  )

  @doc "Messages holding `text`, newest first, unweighted."
  @spec search(Oneiroi.Scope.t(), String.t(), pos_integer()) :: [
          Oneiroi.Kumbukumbu.ConversationStore.Message.t()
        ]
  defexport(search(scope, text, limit), do: Conversations.search(scope, text, limit))

  @doc "One resident's messages holding `text` under `scope`, newest first, unweighted, each `{message, session}`; never a private, unshared session's (kumbukumbu#59)."
  @spec search_words(term(), String.t(), String.t(), pos_integer()) :: [{map(), map()}]
  defexport(search_words(scope, resident_id, text, limit),
    do: Search.words(scope, resident_id, text, limit)
  )

  @doc "One page of a resident's messages holding `text` under `scope`, with a date range and either order (kumbukumbu#67): `{[{message, session}], more?}`; `witness: true` leaves private, unshared sessions out, `within:` keeps to a domain and the common room (kumbukumbu#72)."
  @spec search_words_page(term(), String.t(), String.t(), keyword()) ::
          {[{map(), map()}], boolean()}
  defexport(search_words_page(scope, resident_id, text, opts),
    do: Search.words_page(scope, resident_id, text, opts)
  )

  @doc "The bookmarks whose line, summary or tags hold `text`, ranked line, summary, tags, newest first within each (kumbukumbu#59)."
  @spec search_bookmarks(String.t(), String.t(), pos_integer()) :: [map()]
  defexport(search_bookmarks(resident_id, text, limit),
    do: Search.bookmarks(resident_id, text, limit)
  )

  @doc "The same, narrowed (kumbukumbu#69): `pinned: true`, `tag:`, `made_by:` (`resident` or `witness`), `from:`/`to:` on the moment."
  @spec search_bookmarks(String.t(), String.t(), pos_integer(), keyword()) :: [map()]
  defexport(search_bookmarks(resident_id, text, limit, narrow),
    do: Search.bookmarks(resident_id, text, limit, narrow)
  )

  @doc "What her memory would surface for `text` in the common room: the ranked index's lines with their scores, then the madeleine (kumbukumbu#59)."
  @spec surfaced(String.t(), String.t(), Oneiroi.Actor.t(), boolean(), pos_integer()) :: [map()]
  defexport(surfaced(resident_id, text, actor, ranked?, limit),
    do: Search.surfaced(resident_id, text, actor, ranked?, limit)
  )

  @doc "The same within the current domain of `session_key` and the common room (kumbukumbu#72)."
  @spec search(Oneiroi.Scope.t(), String.t(), pos_integer(), String.t(), String.t()) :: [
          Oneiroi.Kumbukumbu.ConversationStore.Message.t()
        ]
  defexport(search(scope, text, limit, resident_id, session_key),
    do: Conversations.search(scope, text, limit, resident_id, session_key)
  )

  @doc "The open capture failures a scope sees, oldest first."
  @spec failures(Oneiroi.Scope.t()) :: [Oneiroi.Kumbukumbu.ConversationStore.CaptureFailure.t()]
  defexport(failures(scope), do: Conversations.failures(scope))

  @doc "A resident's capture failure by its turn's ref, open or settled (`resolved_at`, `how`); nil when there is none (brain#143)."
  @spec failure(String.t(), String.t()) ::
          Oneiroi.Kumbukumbu.ConversationStore.CaptureFailure.t() | nil
  defexport(failure(resident_id, turn_ref), do: Conversations.failure(resident_id, turn_ref))

  @doc "What a turn drew on, in order: the 'drew on N things' inspector (spec §5)."
  @spec injections(Oneiroi.Scope.t(), String.t()) :: [
          map()
        ]
  defexport(injections(scope, turn_ref), do: Conversations.injections(scope, turn_ref))

  @doc "A turn's input, fingerprinted (kumbukumbu#120): each section's label, length and SHA-256, the withheld markers' and the whole input's; never words."
  @spec fingerprints(Oneiroi.Scope.t(), String.t()) :: [map()]
  defexport(fingerprints(scope, turn_ref), do: Conversations.fingerprints(scope, turn_ref))

  @doc "A fresh turn ref, for a caller that captures later."
  @spec turn_ref() :: String.t()
  defexport(turn_ref(), do: Conversations.turn_ref())

  @doc "Records a compaction of a session: a summary through a store sequence (spec §5)."
  @spec compact(
          String.t(),
          String.t(),
          String.t(),
          non_neg_integer(),
          String.t(),
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(compact(resident_id, key, turn_ref, through_sequence, summary, actor),
    do: Conversations.compact(resident_id, key, turn_ref, through_sequence, summary, actor)
  )

  @doc "The session and the count of its messages compaction has not covered."
  @spec uncompacted(String.t(), String.t()) ::
          {:ok, Oneiroi.Kumbukumbu.ConversationStore.Session.t(), non_neg_integer()}
          | {:error, term()}
  defexport(uncompacted(resident_id, key), do: Conversations.uncompacted(resident_id, key))

  @doc "An adapter's open turn, `{session_key, turn_ref}`, or nil (spec §8)."
  @spec open_turn(String.t(), String.t()) :: {String.t(), String.t()} | nil
  defexport(open_turn(resident_id, adapter), do: Conversations.open_turn(resident_id, adapter))

  @doc "The turn an adapter's tool call belongs to and the rule that chose it: the named open turn; for a named closed turn its conversation's open turn, else none; else the newest (kumbukumbu/conversations#2)."
  @spec attribute(String.t(), String.t(), String.t() | nil) :: %{
          session_key: String.t() | nil,
          turn_ref: String.t() | nil,
          label: String.t() | nil,
          rule: :named | :conversation | :closed | :newest | :none,
          open: non_neg_integer()
        }
  defexport(attribute(resident_id, adapter, turn_ref),
    do: Conversations.attribute(resident_id, adapter, turn_ref)
  )

  @doc "The resident's conversations open now, the main one and the adapters', newest first (kumbukumbu#42)."
  @spec open_now(String.t()) :: [map()]
  defexport(open_now(resident_id), do: Conversations.open_now(resident_id))

  @doc "How many things each turn of a session drew on, by turn ref, under a scope."
  @spec drew_on(Oneiroi.Scope.t(), String.t()) :: %{String.t() => non_neg_integer()}
  defexport(drew_on(scope, key), do: Conversations.drew_on(scope, key))

  @doc "The same, of the turns in `turn_refs` alone: the turns a transcript page shows (kumbukumbu#122)."
  @spec drew_on(Oneiroi.Scope.t(), String.t(), [String.t()]) :: %{
          String.t() => non_neg_integer()
        }
  defexport(drew_on(scope, key, turn_refs),
    do: Conversations.drew_on(scope, key, turn_refs)
  )

  @doc "Every message of a session after its compaction, in order."
  @spec since_compaction(String.t(), String.t()) :: [
          Oneiroi.Kumbukumbu.ConversationStore.Message.t()
        ]
  defexport(since_compaction(resident_id, key),
    do: Conversations.since_compaction(resident_id, key)
  )

  # ---- bookmarks, tags, taggings (spec §6.3) ----

  @doc "The resident bookmarks a moment; returns its number (with `rewrites: true`, `%{number, rewrites}`, each short form stored canonical, brain#180). Attrs: session_key, anchor_ref, line, summary, turns_back, proposal_ref, anchor_at."
  @spec add_bookmark(String.t(), map(), Oneiroi.Actor.t(), keyword()) ::
          {:ok, pos_integer() | map()} | {:error, term()}
  defexport(add_bookmark(resident_id, attrs, actor, opts \\ []),
    do: Memory.add_bookmark(resident_id, attrs, actor, opts)
  )

  @doc "Changes whether an authored citation in the resident's own bookmark is revoked."
  @spec change_bookmark_citation(
          String.t(),
          pos_integer(),
          integer() | String.t(),
          boolean(),
          String.t(),
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(change_bookmark_citation(resident_id, number, selector, revoked, note, actor),
    do: Memory.change_bookmark_citation(resident_id, number, selector, revoked, note, actor)
  )

  @doc "Grows a bookmark's span to `turns_back` turns."
  @spec extend_bookmark(String.t(), pos_integer(), pos_integer(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(extend_bookmark(resident_id, number, turns_back, actor),
    do: Memory.extend_bookmark(resident_id, number, turns_back, actor)
  )

  @doc "Weighs a bookmark for the timeline (kumbukumbu#51): importance 0 to 3 and a status line, the resident's; nil leaves either as it stands."
  @spec weigh_bookmark(
          String.t(),
          pos_integer(),
          integer() | nil,
          String.t() | nil,
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(weigh_bookmark(resident_id, number, importance, status, actor),
    do: Memory.weigh_bookmark(resident_id, number, importance, status, actor)
  )

  @doc "Records the library's bookmark citations as a snapshot, path => numbers (kumbukumbu#53); only what changed becomes an event."
  @spec record_citations(String.t(), %{String.t() => [pos_integer()]}, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(record_citations(resident_id, sources, actor),
    do: Memory.record_citations(resident_id, sources, actor)
  )

  @doc "How many of the resident's turns carried a section by `label`, and when last (brain#68's audit)."
  @spec shown(String.t(), String.t()) :: {non_neg_integer(), DateTime.t() | nil}
  defexport(shown(resident_id, label),
    do: Memory.shown(resident_id, label)
  )

  @doc "Her highest bookmark number, 0 before her first."
  @spec max_bookmark_number(String.t()) :: non_neg_integer()
  defexport(max_bookmark_number(resident_id), do: Memory.max_bookmark_number(resident_id))

  @doc """
  What the timeline can show of her bookmarks (kumbukumbu#51), oldest
  first: since `since`, the latest `max` pinned or weighed 2 and up;
  before it, every pin and the latest `max` weighed 3 and up.
  """
  @spec timeline_bookmarks(String.t(), DateTime.t(), non_neg_integer()) :: [map()]
  defexport(timeline_bookmarks(resident_id, since, max),
    do: Memory.timeline_bookmarks(resident_id, since, max)
  )

  @doc "Pins a bookmark: a decision, by either party."
  @spec pin_bookmark(String.t(), pos_integer(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(pin_bookmark(resident_id, number, actor),
    do: Memory.pin_bookmark(resident_id, number, %{}, actor)
  )

  @doc "Pins a bookmark with `evidences`, the soul line it is leaf-evidence of (spec §6.17, P39); the character layer writes the line's citation beside it."
  @spec pin_bookmark(String.t(), pos_integer(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(pin_bookmark(resident_id, number, attrs, actor),
    do: Memory.pin_bookmark(resident_id, number, attrs, actor)
  )

  @doc "Unpins a bookmark."
  @spec unpin_bookmark(String.t(), pos_integer(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(unpin_bookmark(resident_id, number, actor),
    do: Memory.unpin_bookmark(resident_id, number, actor)
  )

  @doc "The witness proposes a bookmark with a suggested line and a note; returns the proposal's ref."
  @spec propose_bookmark(
          String.t(),
          String.t(),
          String.t(),
          String.t(),
          String.t(),
          Oneiroi.Actor.t()
        ) ::
          {:ok, String.t()} | {:error, term()}
  defexport(propose_bookmark(resident_id, session_key, anchor_ref, line, note, actor),
    do: Memory.propose_bookmark(resident_id, session_key, anchor_ref, line, note, actor)
  )

  @doc "The resident declines a proposed bookmark, with a note."
  @spec decline_proposal(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(decline_proposal(resident_id, ref, note, actor),
    do: Memory.decline_proposal(resident_id, ref, note, actor)
  )

  @doc "Either party proposes a tag for the closed set, with a note."
  @spec propose_tag(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(propose_tag(resident_id, slug, note, actor),
    do: Memory.propose_tag(resident_id, slug, note, actor)
  )

  @doc "The witness approves a proposed tag, with a note."
  @spec approve_tag(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(approve_tag(resident_id, slug, note, actor),
    do: Memory.approve_tag(resident_id, slug, note, actor)
  )

  @doc "The witness rejects a proposed tag, with a note."
  @spec reject_tag(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(reject_tag(resident_id, slug, note, actor),
    do: Memory.reject_tag(resident_id, slug, note, actor)
  )

  @doc "The witness adds a tag to the set."
  @spec create_tag(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(create_tag(resident_id, slug, actor),
    do: Memory.create_tag(resident_id, slug, actor)
  )

  @doc "The witness retires a tag; its taggings stay."
  @spec retire_tag(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(retire_tag(resident_id, slug, actor),
    do: Memory.retire_tag(resident_id, slug, actor)
  )

  @doc "Applies an active tag to a bookmark (by number), a conversation (by key) or a turn (by ref)."
  @spec apply_tag(
          String.t(),
          String.t(),
          String.t(),
          String.t() | pos_integer(),
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(apply_tag(resident_id, slug, kind, target_id, actor),
    do: Memory.apply_tag(resident_id, slug, kind, target_id, actor)
  )

  @doc "Removes a tagging."
  @spec remove_tagging(
          String.t(),
          String.t(),
          String.t(),
          String.t() | pos_integer(),
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(remove_tagging(resident_id, slug, kind, target_id, actor),
    do: Memory.remove_tagging(resident_id, slug, kind, target_id, actor)
  )

  @doc "The resident's bookmarks, newest first, with their tags."
  @spec bookmarks(String.t()) :: [Oneiroi.Kumbukumbu.MemoryStore.Bookmark.t()]
  defexport(bookmarks(resident_id), do: Memory.bookmarks(resident_id))

  @doc "Her pinned bookmarks' numbers, newest first, read alone, never every bookmark (kumbukumbu/retrieval#7)."
  @spec pinned_numbers(String.t()) :: [pos_integer()]
  defexport(pinned_numbers(resident_id), do: Memory.pinned_numbers(resident_id))

  @doc "A page of the resident's bookmarks (kumbukumbu#57): newest first below `before` (nil for the newest), whose moment falls in `[from, to)`, with their tags, and whether more remain."
  @spec bookmarks_page(
          String.t(),
          pos_integer() | nil,
          pos_integer(),
          DateTime.t() | nil,
          DateTime.t() | nil
        ) :: {[Oneiroi.Kumbukumbu.MemoryStore.Bookmark.t()], boolean()}
  defexport(bookmarks_page(resident_id, before, limit, from, to),
    do: Memory.bookmarks_page(resident_id, before, limit, from, to)
  )

  @doc "The messages of one turn, by ref, under the resident's scope: what a habit's citation reads back (ethos)."
  @spec turn_messages(String.t(), String.t()) :: [
          Oneiroi.Kumbukumbu.ConversationStore.Message.t()
        ]
  defexport(turn_messages(resident_id, turn_ref),
    do: Memory.turn_messages(resident_id, turn_ref)
  )

  @doc "One bookmark and the messages of its span."
  @spec bookmark(String.t(), pos_integer()) ::
          {:ok, Oneiroi.Kumbukumbu.MemoryStore.Bookmark.t(),
           [Oneiroi.Kumbukumbu.ConversationStore.Message.t()]}
          | {:error, term()}
  defexport(bookmark(resident_id, number), do: Memory.bookmark(resident_id, number))

  @doc "The open bookmark proposals, oldest first."
  @spec proposals(String.t()) :: [Oneiroi.Kumbukumbu.MemoryStore.BookmarkProposal.t()]
  defexport(proposals(resident_id), do: Memory.proposals(resident_id))

  @doc "The bookmark proposals by state (kumbukumbu#63): `:open`, `:answered` (accepted or declined) or `:all`, oldest first; an answered one carries her note (declined) or the bookmark she wrote (accepted)."
  @spec proposals(String.t(), :open | :answered | :all) ::
          [Oneiroi.Kumbukumbu.MemoryStore.BookmarkProposal.t()]
  defexport(proposals(resident_id, which), do: Memory.proposals(resident_id, which))

  @doc "The keys of her private sessions she has not shared (kumbukumbu#28, #62)."
  @spec locked_sessions(String.t()) :: MapSet.t(String.t())
  defexport(locked_sessions(resident_id), do: Memory.locked_sessions(resident_id))

  @doc "Bookmark rows as the witness may read them (kumbukumbu#62): one made in a private, unshared session marked `private` with its line, summary, register and status withheld."
  @spec for_witness(String.t(), [Oneiroi.Kumbukumbu.MemoryStore.Bookmark.t()]) ::
          [Oneiroi.Kumbukumbu.MemoryStore.Bookmark.t()]
  defexport(for_witness(resident_id, rows), do: Memory.for_witness(resident_id, rows))

  @doc "The numbered bookmarks' identities for retrieval's metadata: no words, private marked."
  @spec bookmark_identities(String.t(), [pos_integer()]) :: [map()]
  defexport(bookmark_identities(resident_id, numbers),
    do: Memory.bookmark_identities(resident_id, numbers)
  )

  @doc "Every bookmark, newest first, as the witness reads it (kumbukumbu#62)."
  @spec witness_bookmarks(String.t()) :: [Oneiroi.Kumbukumbu.MemoryStore.Bookmark.t()]
  defexport(witness_bookmarks(resident_id), do: Memory.witness_bookmarks(resident_id))

  @doc "A page of bookmarks as the witness reads it (kumbukumbu#57, #62)."
  @spec witness_bookmarks_page(
          String.t(),
          pos_integer() | nil,
          pos_integer(),
          DateTime.t() | nil,
          DateTime.t() | nil
        ) :: {[Oneiroi.Kumbukumbu.MemoryStore.Bookmark.t()], boolean()}
  defexport(witness_bookmarks_page(resident_id, before, limit, from, to),
    do: Memory.witness_bookmarks_page(resident_id, before, limit, from, to)
  )

  @doc "One bookmark as the witness reads it (kumbukumbu#62): a private one's words and its span's messages withheld."
  @spec witness_bookmark(String.t(), pos_integer()) ::
          {:ok, Oneiroi.Kumbukumbu.MemoryStore.Bookmark.t(),
           [Oneiroi.Kumbukumbu.ConversationStore.Message.t()]}
          | {:error, term()}
  defexport(witness_bookmark(resident_id, number),
    do: Memory.witness_bookmark(resident_id, number)
  )

  @doc "The tag set, every state."
  @spec tags(String.t()) :: [Oneiroi.Kumbukumbu.MemoryStore.Tag.t()]
  defexport(tags(resident_id), do: Memory.tags(resident_id))

  @doc "The taggings on one target."
  @spec taggings(String.t(), String.t(), String.t() | pos_integer()) ::
          [Oneiroi.Kumbukumbu.MemoryStore.Tagging.t()]
  defexport(taggings(resident_id, kind, target_id),
    do: Memory.taggings(resident_id, kind, target_id)
  )

  @doc "Everything carrying a tag, across every record kind."
  @spec tagged(String.t(), String.t()) :: [Oneiroi.Kumbukumbu.MemoryStore.Tagging.t()]
  defexport(tagged(resident_id, slug), do: Memory.tagged(resident_id, slug))

  @doc "The madeleine (spec §6.3, P10): one bookmark adjacent to the words and unheard, with its reason, or nil; refreshes the vectors first, embedding what changed."
  @spec madeleine(String.t(), String.t(), Oneiroi.Actor.t()) ::
          Retrieval.madeleine_recall() | nil
  defexport(madeleine(resident_id, text, actor),
    do: Memory.madeleine(resident_id, text, actor)
  )

  @doc "The same strictly within the current domain of `session_key` and the common room (kumbukumbu#72)."
  @spec madeleine(String.t(), String.t(), Oneiroi.Actor.t(), String.t()) ::
          Retrieval.madeleine_recall() | nil
  defexport(madeleine(resident_id, text, actor, session_key),
    do: Memory.madeleine(resident_id, text, actor, session_key)
  )

  @doc "The same read as it stands for a regression trial's turn (eunomia#10): `refresh: false` writes no vector, `purpose:` names where the query's embedding bills (`regression`, which the resident's ledger view omits)."
  @spec madeleine(String.t(), String.t(), Oneiroi.Actor.t(), String.t(), keyword()) ::
          Retrieval.madeleine_recall() | nil
  defexport(madeleine(resident_id, text, actor, session_key, opts),
    do: Memory.madeleine(resident_id, text, actor, session_key, opts)
  )

  @doc "Re-embeds the madeleine's changed rows and drops the gone ones."
  @spec refresh_madeleine(String.t(), Oneiroi.Actor.t()) ::
          {:ok, %{embedded: non_neg_integer(), removed: non_neg_integer()}} | {:error, term()}
  defexport(refresh_madeleine(resident_id, actor),
    do: Retrieval.madeleine_refresh(resident_id, actor)
  )

  @doc "The bookmark index for this turn: text, the numbers it lists, how many it left out, its tokens."
  @spec index(String.t()) :: Oneiroi.Kumbukumbu.Retrieval.Index.built()
  defexport(index(resident_id), do: Memory.index(resident_id))

  @doc "The index in the current domain of `session_key` (kumbukumbu#72): another domain's bookmark that ranked in named as a door, by number and domain, unless the contract walls it; nil, or a key no session has, is the common room."
  @spec index(String.t(), String.t() | nil) :: Oneiroi.Kumbukumbu.Retrieval.Index.built()
  defexport(index(resident_id, session_key), do: Memory.index(resident_id, session_key))

  @doc "Embeds the next captured messages not yet marked embedded (kumbukumbu#49, #131); how many, and whether more wait."
  @spec refresh_passages(String.t(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(refresh_passages(resident_id, actor),
    do: Search.passages_refresh(resident_id, actor)
  )

  @doc "The transcript passages nearest `text` in meaning, within the current domain of `session_key` and the common room, or every domain with `across_domains: true` (kumbukumbu#49, #72); `witness: true` leaves a private, unshared session and a sealed turn out, for a witness reading the results (janus#70). Exact unless it ran past its bound or `approximate: true` asked otherwise, and says which (kumbukumbu#245). Embeds `text` once, metered; writes nothing else."
  @spec search_meaning(
          String.t(),
          String.t() | nil,
          String.t(),
          pos_integer(),
          Oneiroi.Actor.t(),
          keyword()
        ) ::
          {:ok, [map()], :exact | :approximate} | {:error, term()}
  defexport(search_meaning(resident_id, session_key, text, limit, actor, opts \\ []),
    do: Search.passages_search(resident_id, session_key, text, limit, actor, opts)
  )

  @doc "The whole-opening vector or nil. With paragraphs: true returns the whole and the ordered paragraph queries (kumbukumbu#230)."
  @spec memory_query(String.t(), String.t(), Oneiroi.Actor.t(), keyword()) ::
          [float()] | map() | nil
  defexport(memory_query(resident_id, text, actor, opts),
    do: Memory.memory_query(resident_id, text, actor, opts)
  )

  @doc "The madeleine for a vector already embedded, within the current domain of `session_key` (kumbukumbu#46), its nearest bookmarks alone read (kumbukumbu/retrieval#7)."
  @spec madeleine_near(String.t(), [float()] | nil, String.t() | nil, [pos_integer()]) ::
          map() | nil
  defexport(madeleine_near(resident_id, vector, session_key, exclude),
    do: Memory.madeleine_near(resident_id, vector, session_key, exclude)
  )

  @doc "The ranked index for this turn's vector within the current domain of `session_key` (kumbukumbu#46), its draw sampled by `seed` (a fresh one when nil); by recency without one; never reading her bookmarks whole (kumbukumbu/retrieval#7)."
  @spec ranked_index(
          String.t(),
          String.t() | nil,
          [float()] | nil,
          map() | atom() | nil,
          atom(),
          String.t() | nil
        ) :: map()
  defexport(
    ranked_index(resident_id, session_key, vector, audience \\ nil, mode \\ nil, seed \\ nil),
    do: Memory.ranked_index(resident_id, session_key, vector, audience, mode, seed)
  )

  @doc "The one decision (kumbukumbu/domains#13) over records a splat met, for a named audience (kumbukumbu/retrieval#15): `{allowed, withheld}`, each withheld one as the withheld line names it."
  @spec splat_decide(String.t(), [{String.t(), term()}], map()) :: {MapSet.t(), [map()]}
  defexport(splat_decide(resident_id, records, audience),
    do: Memory.splat_decide(resident_id, records, audience)
  )

  @doc "Her own default expression for the splat (brain/bookmarks#2), `%{branches, by, at}`, or nil for the platform's."
  @spec splat_default(String.t()) :: map() | nil
  defexport(splat_default(resident_id), do: Traversal.splat_default(resident_id))

  @doc "Sets her own default expression for the splat, or clears it with nil (brain/bookmarks#2)."
  @spec splat_default_set(String.t(), [String.t()] | nil, Oneiroi.Actor.t()) :: :ok | term()
  defexport(splat_default_set(resident_id, branches, actor),
    do: Traversal.set_splat_default(resident_id, branches, actor)
  )

  @doc "The line a splat that reached nothing past its anchors shows (kumbukumbu/retrieval#11)."
  defexport(traversal_splat_nothing_line(), do: Traversal.splat_nothing_line())

  @doc "The line a splat cut short by time shows (kumbukumbu/retrieval#11)."
  defexport(traversal_splat_time_line(), do: Traversal.splat_time_line())

  @doc "The records a splat route names past its start: its waypoints and any document a co-citation names (kumbukumbu/domains#17)."
  defexport(traversal_splat_route_names(route), do: Traversal.splat_route_names(route))

  @doc "The line a splat whose spread failed shows (kumbukumbu/retrieval#11)."
  defexport(traversal_splat_failed_line(), do: Traversal.splat_failed_line())

  @doc "The calls that reach what a splat's cut left out, one a branch (kumbukumbu/retrieval#11): `Oneiroi.Kumbukumbu.Traversal.Splat.continuations/2`."
  defexport(traversal_splat_continuations(cuts, fallback),
    do: Traversal.splat_continuations(cuts, fallback)
  )

  @doc "Each record's single-line projection now, under her rights as they are (kumbukumbu/edges#2, brain/bookmarks#2)."
  @spec splat_record_lines(String.t(), [String.t()]) :: %{String.t() => String.t() | nil}
  defexport(splat_record_lines(resident_id, citations),
    do: Memory.splat_record_lines(resident_id, citations)
  )

  @doc "A fresh splat run's record as she reads it, whole (kumbukumbu/traversal#6)."
  defexport(traversal_splat_her_view(record),
    do: Traversal.splat_view(Traversal.load(record), MapSet.new(), Traversal.shown(), :her)
  )

  @doc "An expression parsed by the language, or the language's refusal (kumbukumbu#151)."
  defexport(traversal_parse(text), do: Traversal.parse(text))

  @doc "Records a run of the splat tool on her turn (kumbukumbu/traversal#6)."
  defexport(traversal_record_splat(resident_id, ctx, expression, record),
    do: Traversal.record_splat(resident_id, ctx, expression, record)
  )

  @doc "Default context's splat out of its anchors (kumbukumbu/retrieval#11): `Oneiroi.Kumbukumbu.Memory.Memories.splat/4`."
  defexport(
    memory_splat(resident_id, session_key, anchors, opts \\ []),
    do: Memory.splat(resident_id, session_key, anchors, opts)
  )

  @doc "The pins within the current domain of `session_key`, oldest first: the stable prefix's, never the ranked index's (kumbukumbu#45), read from her pinned bookmarks alone (kumbukumbu#243)."
  @spec pins(String.t(), String.t() | nil) :: [map()]
  defexport(pins(resident_id, session_key), do: Memory.pins(resident_id, session_key))

  @doc "The recall's index by recency, with no vector (kumbukumbu#20), over her bookmarks `admission` admits in the room and the doors beside them (kumbukumbu/retrieval#7)."
  defexport(recall_recency_index(resident_id, admission),
    do: Memory.recall_recency_index(resident_id, admission)
  )

  @doc "What the index holds now in the common room, for the Memory screen (kumbukumbu#38): the numbers listed in order, those of them made in a private, unshared session (kumbukumbu#62), the left-out count, the count in named rooms, the budget and a sentence saying it."
  @spec index_now(String.t()) :: map()
  defexport(index_now(resident_id), do: Memory.index_now(resident_id))

  @doc "A page of the bookmarks within the current domain of `session_key`, newest first (kumbukumbu#39): `before:`, `pinned:`, `tag:`, `text:`, `from:`, `to:`; the rows and how many more match further back."
  @spec bookmark_page(String.t(), String.t() | nil, keyword()) :: %{
          rows: [map()],
          further: non_neg_integer()
        }
  defexport(bookmark_page(resident_id, session_key, opts),
    do: Memory.page(resident_id, session_key, opts)
  )

  # ---- revisions (spec §6.3, F13) ----

  @doc "The names a house letter can be addressed to: house, Free time, the Oneiroi chat and every conversation the resident has had (kumbukumbu#44)."
  @spec letter_addresses(String.t()) :: [String.t()]
  defexport(letter_addresses(resident_id), do: Memory.addresses(resident_id))

  @doc "Whether a letter's `to` resolves to a conversation of her coder's (a coder runtime's adapter conversation, by its title), whatever its spelling (brain#224)."
  @spec coder_conversation?(String.t(), term()) :: boolean()
  defexport(coder_conversation?(resident_id, to),
    do: Memory.coder_conversation?(resident_id, to)
  )

  @doc "Sends a house letter (kumbukumbu#44) from the conversation the key names, or from the witness with a nil key: attrs to, text, and optionally in_reply_to and keepsake."
  @spec send_letter(String.t(), String.t() | nil, map(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(send_letter(resident_id, session_key, attrs, actor),
    do: Memory.send_letter(resident_id, session_key, attrs, actor)
  )

  @doc "A letter from a resident to a household sibling (kumbukumbu#65, #66): her copy, and the sibling's in its Oneiroi chat; `from`/`to` are `%{id, name}`, `attrs` the text and `in_reply_to`."
  @spec send_sibling_letter(map(), String.t() | nil, map(), map(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(send_sibling_letter(from, session_key, to, attrs, actor),
    do: Memory.send_sibling_letter(from, session_key, to, attrs, actor)
  )

  @doc "Whether a letter is a resident's own copy of one she sent a sibling (kumbukumbu#66)."
  @spec sent_to_sibling?(map()) :: boolean()
  defexport(sent_to_sibling?(letter), do: Memory.sent_to_sibling?(letter))

  @doc "The labels a letter counts by in her dyad (kumbukumbu#133): a housemate's letter by her own dyad's labels alone, else the common room; any other as it stands."
  @spec letter_labels(String.t(), map()) :: [map()] | nil
  defexport(letter_labels(resident_id, letter), do: Memory.letter_labels(resident_id, letter))

  @doc "`letter_labels/2` for many letters, keyed by number, her dyad read once (kumbukumbu#243)."
  @spec letters_labels(String.t(), [map()]) :: %{integer() => [map()] | nil}
  defexport(letters_labels(resident_id, letters),
    do: Memory.letters_labels(resident_id, letters)
  )

  @doc "The named-reader sender test (kumbukumbu#44): whether the conversation named `name` sent the letter; its inbox never returns such a letter, and the letter wake's pre-check reads the same test (sunna#211)."
  @spec sent_by?(map(), String.t()) :: boolean()
  defexport(sent_by?(letter, name), do: Memory.sent_by?(letter, name))

  @doc "Whether a letter is unread by whoever it is addressed to: the house's until any conversation reads it, a letter to `coder` by its routed key (kumbukumbu#169), any other by its name."
  @spec unread_by_addressee?(map()) :: boolean()
  defexport(unread_by_addressee?(letter), do: Memory.unread_by_addressee?(letter))

  @doc "Whether a letter came from a household sibling (kumbukumbu#65)."
  @spec from_sibling?(map()) :: boolean()
  defexport(from_sibling?(letter), do: Memory.from_sibling?(letter))

  @doc "The sender a household watch's poke carries (seshat#62); a letter from it wakes the chat (sunna#49)."
  @spec household_sender() :: String.t()
  defexport(household_sender(), do: Memory.household_sender())

  @doc "The sender her witness's words in her own threads arrive from (seshat#108)."
  @spec threads_sender() :: String.t()
  defexport(threads_sender(), do: Memory.threads_sender())

  @doc "A house letter from the platform to the conversation `session_key`, recording no answer, so from `the platform` (kumbukumbu#165)."
  @spec letter_to_session(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, term()} | {:error, term()}
  defexport(letter_to_session(resident_id, session_key, text, actor),
    do: Memory.letter_to_session(resident_id, session_key, text, actor)
  )

  @doc "The same, carrying the labels of the words it holds (kumbukumbu#134): `%{turn_ref, labels}`."
  @spec letter_to_session(String.t(), String.t(), String.t(), Oneiroi.Actor.t(), map()) ::
          {:ok, term()} | {:error, term()}
  defexport(letter_to_session(resident_id, session_key, text, actor, provenance),
    do: Memory.letter_to_session(resident_id, session_key, text, actor, provenance)
  )

  @doc "The newest letters' envelopes, never their words (kumbukumbu#74): for the wake log (sunna#71)."
  @spec letter_envelopes(String.t(), pos_integer()) :: [map()]
  defexport(letter_envelopes(resident_id, limit \\ 50),
    do: Memory.letter_envelopes(resident_id, limit)
  )

  @doc "The words of a session's calls of one tool since an instant (kumbukumbu#78): `name(args) -> result`, as the transcript keeps them."
  @spec tool_calls_after(String.t(), String.t(), String.t(), DateTime.t()) :: [String.t()]
  defexport(tool_calls_after(resident_id, session_key, name, since),
    do: Memory.tool_calls_after(resident_id, session_key, name, since)
  )

  @doc """
  Marks a turn of hers whose answer is also a reply in a thread
  (kumbukumbu#146), `%{thread: path, reply: n}`: unread in that thread
  alone, never in the witness's count of her chat (#75). By the turn's
  ref, before or after it is captured; a mark again replaces the first.
  """
  @spec thread_message(String.t(), String.t(), String.t(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(thread_message(resident_id, session_key, turn_ref, at, actor),
    do: Conversations.thread_message(resident_id, session_key, turn_ref, at, actor)
  )

  @doc "The threads a session's turns are replies in (kumbukumbu#146), by turn ref: `%{thread, reply}` each."
  @spec thread_replies(Oneiroi.Scope.t(), String.t(), [String.t()]) :: %{String.t() => map()}
  defexport(thread_replies(scope, session_key, turn_refs),
    do: Conversations.thread_replies(scope, session_key, turn_refs)
  )

  @doc "How many messages she wrote in a session after an instant (kumbukumbu#75): the witness's unread count of her chat."
  @spec said_after(String.t(), String.t(), DateTime.t()) :: non_neg_integer()
  defexport(said_after(resident_id, session_key, since),
    do: Memory.said_after(resident_id, session_key, since)
  )

  @doc """
  A wake's closing message (kumbukumbu#77, seshat#94): the very last
  message of the wake, when it is hers and says something; nil for an
  empty close, a wake ending on a tool's output, or a failed wake. Never
  an earlier message: one before a tool call may be narration.
  """
  @spec closing_message(term()) :: String.t() | nil
  defexport(closing_message(answer), do: Memory.closing_message(answer))

  @doc "Who a letter is from, said plainly (kumbukumbu#76): `{kind, words}`; own, witness, housemate, house or platform."
  @spec letter_origin(map()) :: {String.t(), String.t()}
  defexport(letter_origin(letter), do: Memory.origin(letter))

  @doc "What a letter delivered to her chat was meant for, said plainly (kumbukumbu#138): the ended work run's title, task and activity; nil for any other letter."
  @spec letter_meant_for(map()) :: String.t() | nil
  defexport(letter_meant_for(letter), do: Memory.meant_for(letter))

  @doc "The run a redirected letter was meant for, worded as kumbukumbu#145's refusal and its `meant for` line word it (kumbukumbu#164): `“<title>” (task #<t>, activity <a>)`, what the record lacks left out."
  @spec letter_run_named(map()) :: String.t()
  defexport(letter_run_named(meant_for), do: Memory.run_named(meant_for))

  @doc "Every house letter, oldest first, with the conversations that read each."
  @spec letters(String.t()) :: [Oneiroi.Kumbukumbu.MemoryStore.HouseLetter.t()]
  defexport(letters(resident_id), do: Memory.letters(resident_id))

  @doc "Every house letter's envelope, oldest first (kumbukumbu/letters#2): all of it but its words, labels and keepsake, with its notice; what the reads that show no words take, the turn's own reads apart."
  @spec envelopes(String.t()) :: [Oneiroi.Kumbukumbu.Letters.LetterEnvelopes.t()]
  defexport(envelopes(resident_id), do: Memory.envelopes(resident_id))

  @doc "The writing turn of each of her letters among `numbers`, in one read: `%{number => {turn_ref, from_session}}`."
  @spec letter_turns(String.t(), [integer()]) :: %{
          integer() => {String.t() | nil, String.t() | nil}
        }
  defexport(letter_turns(resident_id, numbers), do: Memory.letter_turns(resident_id, numbers))

  @doc "The late answers at an ended work run's key (kumbukumbu#140): the four kinds' answers to it, unread for it and not yet noticed."
  @spec late_answers(String.t(), String.t()) :: [Oneiroi.Kumbukumbu.MemoryStore.HouseLetter.t()]
  defexport(late_answers(resident_id, key), do: Memory.late_answers(resident_id, key))

  @doc "One house letter by number, whole, read by its key, with the notice that reported it (kumbukumbu#142, #241); nil when none."
  @spec letter(String.t(), integer()) :: Oneiroi.Kumbukumbu.MemoryStore.HouseLetter.t() | nil
  defexport(letter(resident_id, number), do: Memory.letter(resident_id, number))

  @doc "Her house letters among `numbers`, in one read, without their notices."
  @spec letters_numbered(String.t(), [integer()]) :: [
          Oneiroi.Kumbukumbu.MemoryStore.HouseLetter.t()
        ]
  defexport(letters_numbered(resident_id, numbers),
    do: Memory.letters_numbered(resident_id, numbers)
  )

  @doc "The query of her open letters among `numbers`, none sent from a `locked` session, for recall's admission to label and check in the statement (kumbukumbu/retrieval#5); nil for none."
  @spec letters_recall_query(String.t(), [integer()], [String.t()]) :: Ecto.Query.t() | nil
  defexport(letters_recall_query(resident_id, numbers, locked),
    do: Memory.letters_recall_query(resident_id, numbers, locked)
  )

  @doc "Whether a letter is a late answer at `key` not yet noticed (kumbukumbu#140, #141)."
  @spec late_answer?(map(), String.t()) :: boolean()
  defexport(late_answer?(letter, key), do: Memory.late?(letter, key))

  @doc "The answers waiting at a live work run's key (kumbukumbu#143): the four kinds' answers to exactly that key, unread for it; a read that writes nothing."
  @spec waiting_answers(String.t(), String.t()) :: [
          Oneiroi.Kumbukumbu.Letters.LetterEnvelopes.t()
        ]
  defexport(waiting_answers(resident_id, key), do: Memory.waiting_answers(resident_id, key))

  @doc "What folding her letters again from her memory stream would change, writing nothing (kumbukumbu#130): rows with no event, events with no row, rows that differ, by number."
  @spec verify_letters(String.t()) :: {:ok, map()} | {:error, term()}
  defexport(verify_letters(resident_id), do: Memory.letter_repair_verify(resident_id))

  @doc "Her letter rows deleted and folded again from her memory stream, in one transaction, by the projector's own steps (kumbukumbu#130)."
  @spec rebuild_letters(String.t()) :: {:ok, map()} | {:error, term()}
  defexport(rebuild_letters(resident_id), do: Memory.letter_repair_rebuild(resident_id))

  @doc "Her tool calls in `[from, to)` counted by model (kumbukumbu#114): `%{model, calls, failed}`, a call failed when its answer begins with one of `failures`; no words leave."
  @spec tool_call_counts(String.t(), DateTime.t(), DateTime.t(), [String.t()]) :: [map()]
  defexport(tool_call_counts(resident_id, from_at, to_at, failures),
    do: Memory.tool_call_counts(resident_id, from_at, to_at, failures)
  )

  @doc "The tool rows in `[from, to)` (kumbukumbu#101): the calls that link a record to the turn that wrote it."
  @spec tool_rows(String.t(), DateTime.t(), DateTime.t()) :: [map()]
  defexport(tool_rows(resident_id, from_at, to_at),
    do: Memory.tool_rows(resident_id, from_at, to_at)
  )

  @doc "Inputs' labels as kept labels (kumbukumbu#101): `Domains.ledger_label_set/1`."
  @spec input_labels([map()]) :: [map()]
  defexport(input_labels(inputs), do: Domains.ledger_label_set(inputs))

  @doc "Every domain her agreement does not declare back to the common room (kumbukumbu#106): messages, conversations, classifications."
  @spec clear_undeclared_domains(String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(clear_undeclared_domains(resident_id, actor),
    do: Memory.clear_undeclared_domains(resident_id, actor)
  )

  @doc "One undeclared domain moved whole to a declared one or the common room (kumbukumbu#110); each side `{person, domain}`, the target's domain nil for the common room."
  @spec recategorize_domain(
          String.t(),
          {String.t(), String.t()},
          {String.t() | nil, String.t() | nil},
          String.t() | nil,
          Oneiroi.Actor.t()
        ) :: :ok | {:error, term()}
  defexport(recategorize_domain(resident_id, from, to, note, actor),
    do: Memory.recategorize_domain(resident_id, from, to, note, actor)
  )

  @doc "Her classification of a journal row, letter or letter to her next self (kumbukumbu#110); `{person, domain}`, domain nil for the common room."
  @spec classify_record(
          String.t(),
          String.t(),
          String.t() | integer(),
          {String.t() | nil, String.t() | nil},
          String.t() | nil,
          Oneiroi.Actor.t()
        ) :: :ok | {:error, term()}
  defexport(classify_record(resident_id, kind, record_id, class, note, actor),
    do: Memory.classify_record(resident_id, kind, record_id, class, note, actor)
  )

  @doc "The witness's proposal of a record's classification (kumbukumbu#135); `{person, domain}`, domain nil for the common room."
  @spec propose_record_classification(
          String.t(),
          String.t(),
          String.t() | integer(),
          {String.t() | nil, String.t() | nil},
          String.t() | nil,
          Oneiroi.Actor.t()
        ) :: {:ok, map()} | {:error, term()}
  defexport(propose_record_classification(resident_id, kind, record_id, class, note, actor),
    do: Memory.propose_record_classification(resident_id, kind, record_id, class, note, actor)
  )

  @doc "Her answer to his proposal on a record (kumbukumbu#135): accepted, it is her classification."
  @spec answer_record_classification(
          String.t(),
          String.t(),
          String.t() | integer(),
          boolean(),
          String.t() | nil,
          Oneiroi.Actor.t()
        ) :: {:ok, map()} | {:error, term()}
  defexport(answer_record_classification(resident_id, kind, record_id, accept, note, actor),
    do: Memory.answer_record_classification(resident_id, kind, record_id, accept, note, actor)
  )

  @doc "The witness's proposals on her records waiting on her (kumbukumbu#135), oldest first."
  @spec record_proposals(String.t()) :: [map()]
  defexport(record_proposals(resident_id), do: Memory.record_proposals(resident_id))

  @doc "Each domain her messages are in (kumbukumbu#110): `%{person, domain, messages, sessions, first_at, last_at}`."
  @spec domain_pairs(String.t()) :: [map()]
  defexport(domain_pairs(resident_id), do: Memory.domain_pairs(resident_id))

  @doc "The turns that named a domain by its tag, oldest first, at most `limit` (kumbukumbu#110)."
  @spec tag_points_of(String.t(), String.t(), String.t(), pos_integer()) :: [map()]
  defexport(tag_points_of(resident_id, person, domain, limit),
    do: Memory.tag_points_of(resident_id, person, domain, limit)
  )

  @doc "The records of `kind` she classified herself (kumbukumbu#110): `%{record_id => labels}`; every one when `ids` is nil."
  @spec classified_labels(String.t(), String.t(), [term()] | nil) :: %{String.t() => [map()]}
  defexport(classified_labels(resident_id, kind, ids),
    do: Memory.classified_labels(resident_id, kind, ids)
  )

  @doc ~s[Records a day's derived labels (kumbukumbu#101): each `%{"kind", "record_id", "labels", "edges"}`.]
  @spec derive_labels(String.t(), String.t(), [map()], Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(derive_labels(resident_id, day, records, actor),
    do: Memory.derive_labels(resident_id, day, records, actor)
  )

  @doc "The derived labels of records of `kind` by id (kumbukumbu#101), only those derived."
  @spec derived_labels(String.t(), String.t(), [term()]) :: %{String.t() => [map()]}
  defexport(derived_labels(resident_id, kind, ids),
    do: Memory.derived_labels(resident_id, kind, ids)
  )

  @doc "Rows with kept labels replaced by derived ones where derived (kumbukumbu#101)."
  @spec with_derived(String.t(), String.t(), [map()], (map() -> term())) :: [map()]
  defexport(with_derived(resident_id, kind, rows, id_of),
    do: Memory.with_derived(resident_id, kind, rows, id_of)
  )

  @doc "What a viewer may see of a letter (kumbukumbu#93): `:whole` or `:envelope`; the one rule every read route asks."
  defexport(letter_view(letter, viewer), do: Memory.letter_view(letter, viewer))

  @doc "The letter as a viewer may have it (kumbukumbu#93): whole, or its envelope (from, to, when) with no words, read state or notice number (kumbukumbu#144)."
  defexport(letter_for(letter, viewer), do: Memory.letter_for(letter, viewer))

  @doc """
  The house letters holding `text`, case aside (kumbukumbu#70): newest
  first, at most `limit`. `narrow`: `from` and `to` (instants on
  `sent_at`, `to` exclusive), `written_by` and `sent_to` (a name as the
  letter carries it), `sort` `:newest` or `:oldest`. The witness reads
  every letter whole (`letters/1`), and so does this.
  """
  @spec search_letters(String.t(), String.t(), pos_integer(), keyword()) :: [map()]
  defexport(search_letters(resident_id, text, limit, narrow),
    do: Search.letters(resident_id, text, limit, narrow)
  )

  @doc "Every name a house letter of hers was written by or sent to, sorted: the search's Written by and Sent to (kumbukumbu#70)."
  @spec letter_parties(String.t()) :: [String.t()]
  defexport(letter_parties(resident_id),
    do:
      resident_id
      |> Memory.letters()
      |> Enum.flat_map(&[&1.from_name, &1.to_name])
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.sort()
  )

  @doc "The house letters for the conversation the key names that it has not read."
  @spec inbox(String.t(), String.t() | nil) :: [Oneiroi.Kumbukumbu.MemoryStore.HouseLetter.t()]
  defexport(inbox(resident_id, session_key), do: Memory.inbox(resident_id, session_key))

  @doc "The conversation the key names reads these house letters."
  @spec read_letters(String.t(), String.t() | nil, [integer()], Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(read_letters(resident_id, session_key, numbers, actor),
    do: Memory.read_letters(resident_id, session_key, numbers, actor)
  )

  @doc "What the conversation a key names is called (kumbukumbu#40), or nil."
  @spec conversation_name(String.t(), String.t() | nil) :: String.t() | nil
  defexport(conversation_name(resident_id, session_key),
    do: Memory.name_of(resident_id, session_key)
  )

  @doc "Revises a memory: attrs target_kind, target_id, kind (fact or stance), text, note; a fact by either party or a stance by the resident applies; a stance by the witness, or his fact on her bookmark (kumbukumbu#147), is proposed."
  @spec revise(String.t(), map(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(revise(resident_id, attrs, actor), do: Memory.revise(resident_id, attrs, actor))

  @doc "The resident accepts a proposed revision, with a note."
  @spec accept_revision(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(accept_revision(resident_id, number, note, actor),
    do: Memory.accept_revision(resident_id, number, note, actor)
  )

  @doc "The resident declines a proposed revision, with a note."
  @spec decline_revision(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(decline_revision(resident_id, number, note, actor),
    do: Memory.decline_revision(resident_id, number, note, actor)
  )

  @doc "Every revision, newest first."
  @spec revisions(String.t()) :: [Oneiroi.Kumbukumbu.MemoryStore.Revision.t()]
  defexport(revisions(resident_id), do: Memory.revisions(resident_id))

  @doc "The revisions on one target, applied and proposed, in order."
  @spec revisions_of(String.t(), String.t(), term()) :: [
          Oneiroi.Kumbukumbu.MemoryStore.Revision.t()
        ]
  defexport(revisions_of(resident_id, kind, target_id),
    do: Memory.revisions_of(resident_id, kind, target_id)
  )

  @doc "The witness reacts on a reply of hers or a letter (kumbukumbu#56): it wakes nothing, and is told on her next turn."
  @spec react(String.t(), map(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(react(resident_id, target, emoji, actor),
    do: Letters.react(resident_id, target, emoji, actor)
  )

  @doc "The reacts, oldest first; `untold: true`, `session_key:` (kumbukumbu#56), `path:` (#61)."
  @spec reacts(String.t(), keyword()) :: [Oneiroi.Kumbukumbu.MemoryStore.React.t()]
  defexport(reacts(resident_id, opts),
    do: Letters.list(resident_id, opts)
  )

  @doc "The reacts through `through` were told her on a turn of `session_key` (kumbukumbu#56)."
  @spec tell_reacts(String.t(), pos_integer(), String.t()) :: :ok | {:error, term()}
  defexport(tell_reacts(resident_id, through, session_key),
    do: Letters.tell(resident_id, through, session_key)
  )

  @doc "Decide reach for individual noun parts (kumbukumbu/memory#3)."
  @spec noun_reach(String.t(), list(), map()) :: map()
  defexport(noun_reach(id, inputs, audience),
    do: Domains.decide_for(id, inputs, audience)
  )

  # What other systems reach in the subsystems (apsu#94): each a door on
  # this facade, never a module export.
  @doc "Through `Oneiroi.Kumbukumbu.ConversationStore.context_record_strip/1`."
  defexport(context_record_strip(arg1),
    span: false,
    do: ConversationStore.context_record_strip(arg1)
  )

  @doc "Through `Oneiroi.Kumbukumbu.ConversationStore.context_record_upcast/1`."
  defexport(context_record_upcast(arg1),
    span: false,
    do: ConversationStore.context_record_upcast(arg1)
  )

  @doc "Through `Oneiroi.Kumbukumbu.ConversationStore.context_record_field/2`."
  defexport(context_record_field(arg1, arg2),
    span: false,
    do: ConversationStore.context_record_field(arg1, arg2)
  )

  @doc "Through `Oneiroi.Kumbukumbu.ConversationStore.context_record_run_digests/1`."
  defexport(context_record_run_digests(arg1),
    span: false,
    do: ConversationStore.context_record_run_digests(arg1)
  )

  @doc "Through `Oneiroi.Kumbukumbu.ConversationStore.context_record_hash/1`."
  defexport(context_record_hash(arg1),
    span: false,
    do: ConversationStore.context_record_hash(arg1)
  )

  @doc "Through `Oneiroi.Kumbukumbu.ConversationStore.context_texts_verify/2`."
  defexport(context_texts_verify(arg1, arg2),
    do: ConversationStore.context_texts_verify(arg1, arg2)
  )

  @doc "Through `Oneiroi.Kumbukumbu.ConversationStore.context_texts_insert/4`."
  defexport(context_texts_insert(arg1, arg2, arg3, arg4),
    do: ConversationStore.context_texts_insert(arg1, arg2, arg3, arg4)
  )

  @doc "Through `Oneiroi.Kumbukumbu.ConversationStore.context_texts_export/2`."
  defexport(context_texts_export(arg1, arg2),
    do: ConversationStore.context_texts_export(arg1, arg2)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Domains.house_policy_domains/1`."
  defexport(house_policy_domains(arg1), do: Domains.house_policy_domains(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Domains.scene_facts_for_scenes/2`."
  defexport(scene_facts_for_scenes(arg1, arg2), do: Domains.scene_facts_for_scenes(arg1, arg2))

  @doc "Through `Oneiroi.Kumbukumbu.Domains.scene_facts_owner/1`."
  defexport(scene_facts_owner(arg1), span: false, do: Domains.scene_facts_owner(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Domains.scene_facts_normalize/1`."
  defexport(scene_facts_normalize(arg1), span: false, do: Domains.scene_facts_normalize(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Domains.scene_facts_range/2`."
  defexport(scene_facts_range(arg1, arg2),
    span: false,
    do: Domains.scene_facts_range(arg1, arg2)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Letters.react_rules_validate/1`."
  defexport(react_rules_validate(arg1), span: false, do: Letters.react_rules_validate(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Letters.react_rules_seen/0`."
  defexport(react_rules_seen, span: false, do: Letters.react_rules_seen())

  @doc "Through `Oneiroi.Kumbukumbu.Letters.react_rules_house_line/1`."
  defexport(react_rules_house_line(arg1), span: false, do: Letters.react_rules_house_line(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Letters.react_rules_dyad_glyph/2`."
  defexport(react_rules_dyad_glyph(arg1, arg2),
    span: false,
    do: Letters.react_rules_dyad_glyph(arg1, arg2)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Letters.react_rules_sidecar/2`."
  defexport(react_rules_sidecar(arg1, arg2),
    span: false,
    do: Letters.react_rules_sidecar(arg1, arg2)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Letters.react_rules_shown/1`."
  defexport(react_rules_shown(arg1), span: false, do: Letters.react_rules_shown(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Memory.locked_sessions/1`."
  defexport(memory_locked_sessions(arg1), do: Memory.locked_sessions(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Memory.ranked_index/3`."
  defexport(memory_ranked_index(arg1, arg2, arg3), do: Memory.ranked_index(arg1, arg2, arg3))

  @doc "Through `Oneiroi.Kumbukumbu.Memory.ranked_index/4`."
  defexport(memory_ranked_index(arg1, arg2, arg3, arg4),
    do: Memory.ranked_index(arg1, arg2, arg3, arg4)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Memory.ranked_index/5`."
  defexport(memory_ranked_index(arg1, arg2, arg3, arg4, arg5),
    do: Memory.ranked_index(arg1, arg2, arg3, arg4, arg5)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Memory.ranked_index/6`."
  defexport(memory_ranked_index(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Memory.ranked_index(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Memory.with_derived/4`."
  defexport(memory_with_derived(arg1, arg2, arg3, arg4),
    do: Memory.with_derived(arg1, arg2, arg3, arg4)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Memory.face_matches_many/6`."
  defexport(face_matches_many(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Memory.face_matches_many(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Memory.recall_index/5`."
  defexport(recall_index(arg1, arg2, arg3, arg4, arg5),
    do: Memory.recall_index(arg1, arg2, arg3, arg4, arg5)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Memory.numbered/2`."
  defexport(bookmarks_numbered(arg1, arg2), do: Memory.bookmarks_numbered(arg1, arg2))

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.CommonRecall.bookmarks/4`."
  defexport(common_recall_bookmarks(arg1, arg2, arg3, arg4),
    do: Retrieval.common_recall_bookmarks(arg1, arg2, arg3, arg4)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.CommonRecall.bookmark_draw/5`."
  defexport(common_recall_bookmark_draw(arg1, arg2, arg3, arg4, arg5),
    do: Retrieval.common_recall_bookmark_draw(arg1, arg2, arg3, arg4, arg5)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Memory.append_doors/3`."
  defexport(append_doors(arg1, arg2, arg3), do: Memory.append_doors(arg1, arg2, arg3))

  @doc "Through `Oneiroi.Kumbukumbu.Memory.index_footer/1`."
  defexport(index_footer(arg1), do: Memory.index_footer(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_labels/2`."
  defexport(common_recall_labels(arg1, arg2),
    span: false,
    do: Retrieval.common_recall_labels(arg1, arg2)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_metadata/2`."
  defexport(common_recall_metadata(arg1, arg2), do: Retrieval.common_recall_metadata(arg1, arg2))

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_permitted?/3`."
  defexport(common_recall_permitted?(arg1, arg2, arg3),
    span: false,
    do: Retrieval.common_recall_permitted?(arg1, arg2, arg3)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_scene_labels/2`."
  defexport(common_recall_scene_labels(arg1, arg2),
    span: false,
    do: Retrieval.common_recall_scene_labels(arg1, arg2)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_admits_kind?/1`."
  defexport(common_recall_admits_kind?(arg1),
    span: false,
    do: Retrieval.common_recall_admits_kind?(arg1)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_chunked_kinds/0`."
  defexport(common_recall_chunked_kinds, span: false, do: Retrieval.common_recall_chunked_kinds())

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_noun_part_kinds/0`."
  defexport(common_recall_noun_part_kinds,
    span: false,
    do: Retrieval.common_recall_noun_part_kinds()
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_separate_folders/0`."
  defexport(common_recall_separate_folders,
    span: false,
    do: Retrieval.common_recall_separate_folders()
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_admit/3`."
  defexport(common_recall_admit(arg1, arg2, arg3),
    do: Retrieval.common_recall_admit(arg1, arg2, arg3)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_admit/4`."
  defexport(common_recall_admit(arg1, arg2, arg3, arg4),
    do: Retrieval.common_recall_admit(arg1, arg2, arg3, arg4)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_limits/0`."
  defexport(common_recall_limits, span: false, do: Retrieval.common_recall_limits())

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_select_many/4`."
  defexport(common_recall_select_many(arg1, arg2, arg3, arg4),
    do: Retrieval.common_recall_select_many(arg1, arg2, arg3, arg4)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_select/5`."
  defexport(common_recall_select(arg1, arg2, arg3, arg4, arg5),
    do: Retrieval.common_recall_select(arg1, arg2, arg3, arg4, arg5)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_embeddable?/1`."
  defexport(common_recall_embeddable?(arg1), do: Retrieval.common_recall_embeddable?(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_supplied/2`."
  defexport(common_recall_supplied(arg1, arg2), do: Retrieval.common_recall_supplied(arg1, arg2))

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_with_chunks/3`."
  defexport(common_recall_with_chunks(arg1, arg2, arg3),
    do: Retrieval.common_recall_with_chunks(arg1, arg2, arg3)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_bounded_passages/3`."
  defexport(common_recall_bounded_passages(arg1, arg2, arg3),
    do: Retrieval.common_recall_bounded_passages(arg1, arg2, arg3)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_passage_page/4`."
  defexport(common_recall_passage_page(arg1, arg2, arg3, arg4),
    do: Retrieval.common_recall_passage_page(arg1, arg2, arg3, arg4)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_passage_page/5`."
  defexport(common_recall_passage_page(arg1, arg2, arg3, arg4, arg5),
    do: Retrieval.common_recall_passage_page(arg1, arg2, arg3, arg4, arg5)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_target_turns/2`."
  defexport(common_recall_target_turns(arg1, arg2),
    do: Retrieval.common_recall_target_turns(arg1, arg2)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_admission/3`."
  defexport(common_recall_admission(arg1, arg2, arg3),
    do: Retrieval.common_recall_admission(arg1, arg2, arg3)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_admitted/4`."
  defexport(common_recall_admitted(arg1, arg2, arg3, arg4),
    do: Retrieval.common_recall_admitted(arg1, arg2, arg3, arg4)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_passage_page/6`."
  defexport(common_recall_passage_page(arg1, arg2, arg3, arg4, arg5, arg6),
    do: Retrieval.common_recall_passage_page(arg1, arg2, arg3, arg4, arg5, arg6)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_turns_query/3`."
  defexport(common_recall_turns_query(arg1, arg2, arg3),
    do: Retrieval.common_recall_turns_query(arg1, arg2, arg3)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_connect_read/4`."
  defexport(common_recall_connect_read(arg1, arg2, arg3, arg4),
    do: Retrieval.common_recall_connect_read(arg1, arg2, arg3, arg4)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_edge_starts/3`."
  defexport(common_recall_edge_starts(arg1, arg2, arg3),
    do: Retrieval.common_recall_edge_starts(arg1, arg2, arg3)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_edges/2`."
  defexport(common_recall_edges(arg1, arg2), do: Retrieval.common_recall_edges(arg1, arg2))

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_connect/4`."
  defexport(common_recall_connect(arg1, arg2, arg3, arg4),
    do: Retrieval.common_recall_connect(arg1, arg2, arg3, arg4)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_line/1`."
  defexport(common_recall_line(arg1), do: Retrieval.common_recall_line(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_inventory/1`."
  defexport(common_recall_inventory(arg1), do: Retrieval.common_recall_inventory(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_in_room?/2`."
  defexport(common_recall_in_room?(arg1, arg2),
    span: false,
    do: Retrieval.common_recall_in_room?(arg1, arg2)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_route_endpoints/1`."
  defexport(common_recall_route_endpoints(arg1),
    do: Retrieval.common_recall_route_endpoints(arg1)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_metadata_many/2`."
  defexport(common_recall_metadata_many(arg1, arg2),
    do: Retrieval.common_recall_metadata_many(arg1, arg2)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.common_recall_permitted_keys/3`."
  defexport(common_recall_permitted_keys(arg1, arg2, arg3),
    span: false,
    do: Retrieval.common_recall_permitted_keys(arg1, arg2, arg3)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.index_tokens/1`."
  defexport(index_tokens(arg1), span: false, do: Retrieval.index_tokens(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.index_line/1`."
  defexport(index_line(arg1), span: false, do: Retrieval.index_line(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.index_line/2`."
  defexport(index_line(arg1, arg2), span: false, do: Retrieval.index_line(arg1, arg2))

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.index_footer/2`."
  defexport(retrieval_index_footer(arg1, arg2),
    span: false,
    do: Retrieval.index_footer(arg1, arg2)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.madeleine_cosine_distance/2`."
  defexport(madeleine_cosine_distance(arg1, arg2),
    do: Retrieval.madeleine_cosine_distance(arg1, arg2)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.paragraphs_chunks/2`."
  defexport(paragraphs_chunks(arg1, arg2),
    span: false,
    do: Retrieval.paragraphs_chunks(arg1, arg2)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.paragraphs_split/1`."
  defexport(paragraphs_split(arg1), span: false, do: Retrieval.paragraphs_split(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.protected_recall_local/5`."
  defexport(protected_recall_local(arg1, arg2, arg3, arg4, arg5),
    do: Retrieval.protected_recall_local(arg1, arg2, arg3, arg4, arg5)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.protected_recall_archive/1`."
  defexport(protected_recall_archive(arg1), do: Retrieval.protected_recall_archive(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.protected_recall_restore/2`."
  defexport(protected_recall_restore(arg1, arg2),
    do: Retrieval.protected_recall_restore(arg1, arg2)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.recall_batches_fetch/2`."
  defexport(recall_batches_fetch(arg1, arg2), do: Retrieval.recall_batches_fetch(arg1, arg2))

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.recall_batches_put/3`."
  defexport(recall_batches_put(arg1, arg2, arg3),
    do: Retrieval.recall_batches_put(arg1, arg2, arg3)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.recall_receipts_custody/4`."
  defexport(recall_receipts_custody(arg1, arg2, arg3, arg4),
    do: Retrieval.recall_receipts_custody(arg1, arg2, arg3, arg4)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.record_chunks_digest/1`."
  defexport(record_chunks_digest(arg1), do: Retrieval.record_chunks_digest(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.record_chunks_nearest/4`."
  defexport(record_chunks_nearest(arg1, arg2, arg3, arg4),
    do: Retrieval.record_chunks_nearest(arg1, arg2, arg3, arg4)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.record_chunks_texts/2`."
  defexport(record_chunks_texts(arg1, arg2), do: Retrieval.record_chunks_texts(arg1, arg2))

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.record_chunks_page/4`."
  defexport(record_chunks_page(arg1, arg2, arg3, arg4),
    do: Retrieval.record_chunks_page(arg1, arg2, arg3, arg4)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Retrieval.record_chunks_refresh/3`."
  defexport(record_chunks_refresh(arg1, arg2, arg3),
    do: Retrieval.record_chunks_refresh(arg1, arg2, arg3)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Traversal.run/3`."
  defexport(traversal_run(arg1, arg2, arg3), do: Traversal.run(arg1, arg2, arg3))

  @doc "Through `Oneiroi.Kumbukumbu.Traversal.continue/3`."
  defexport(traversal_continue(arg1, arg2, arg3), do: Traversal.continue(arg1, arg2, arg3))

  @doc "Through `Oneiroi.Kumbukumbu.Traversal.get/2`."
  defexport(traversal_get(arg1, arg2), do: Traversal.get(arg1, arg2))

  @doc "Through `Oneiroi.Kumbukumbu.Traversal.on_turn/2`."
  defexport(traversal_on_turn(arg1, arg2), do: Traversal.on_turn(arg1, arg2))

  @doc "Through `Oneiroi.Kumbukumbu.Traversal.her_view/1`."
  defexport(traversal_her_view(arg1), do: Traversal.her_view(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Traversal.slug/1`."
  defexport(traversal_slug(arg1), do: Traversal.slug(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Traversal.cited/2`."
  defexport(traversal_cited(arg1, arg2), do: Traversal.cited(arg1, arg2))

  @doc "Through `Oneiroi.Kumbukumbu.Traversal.run_cited/4`."
  defexport(traversal_run_cited(arg1, arg2, arg3, arg4),
    do: Traversal.run_cited(arg1, arg2, arg3, arg4)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Readback.inputs/3`."
  defexport(readback_inputs(arg1, arg2, arg3), do: Readback.inputs(arg1, arg2, arg3))

  @doc "Through `Oneiroi.Kumbukumbu.Readback.document/3`."
  defexport(readback_document(arg1, arg2, arg3), do: Readback.document(arg1, arg2, arg3))

  @doc "Through `Oneiroi.Kumbukumbu.Readback.witness_runs/3`."
  defexport(witness_runs(arg1, arg2, arg3), do: Readback.witness_runs(arg1, arg2, arg3))

  @doc "Through `Oneiroi.Kumbukumbu.Conversations.hash/1`."
  defexport(content_hash(arg1), do: Conversations.hash(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Conversations.last_at/1`."
  defexport(session_last_at(arg1), do: Conversations.last_at(arg1))

  @doc "Through `Oneiroi.Kumbukumbu.Conversations.context_of/2`."
  defexport(context_of(arg1, arg2), do: Conversations.context_of(arg1, arg2))

  @doc "Through `Oneiroi.Kumbukumbu.Conversations.coder_dropped/4`."
  defexport(coder_dropped(arg1, arg2, arg3, arg4),
    do: Conversations.coder_dropped(arg1, arg2, arg3, arg4)
  )

  @doc "Through `Oneiroi.Kumbukumbu.Conversations.open_recorded/1`, the suite's alone (daedalus#16)."
  defexport(session_open_recorded(fields), test: true, do: Conversations.open_recorded(fields))

  @doc "Through `Oneiroi.Kumbukumbu.Domains.decide/3`."
  defexport(domains_decide(arg1, arg2, arg3), do: Domains.decide(arg1, arg2, arg3))

  @doc "Through `Oneiroi.Kumbukumbu.Domains.decide_for/3`."
  defexport(domains_decide_for(arg1, arg2, arg3),
    do: Domains.decide_for(arg1, arg2, arg3)
  )
end
