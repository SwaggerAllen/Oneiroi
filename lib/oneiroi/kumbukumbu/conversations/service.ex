defmodule Oneiroi.Kumbukumbu.Conversations.Service do
  @moduledoc """
  The conversations subsystem's service behind its facade,
  `Oneiroi.Kumbukumbu.Conversations`: sessions, turns and what each was
  given, read and written.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Brain.SafeWord
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Coders
  alias Oneiroi.Kumbukumbu.Conversation
  alias Oneiroi.Kumbukumbu.Conversation.Commands
  alias Oneiroi.Kumbukumbu.ConversationStore
  alias Oneiroi.Kumbukumbu.ConversationStore.TurnSurface
  alias Oneiroi.Kumbukumbu.Domains
  alias Oneiroi.Kumbukumbu.Error
  alias Oneiroi.Kumbukumbu.Letters
  alias Oneiroi.Kumbukumbu.MemoryStore
  alias Oneiroi.Kumbukumbu.Retrieval
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Kumbukumbu.Sessions
  alias Oneiroi.Kumbukumbu.Traversal
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  require Logger

  @doc "Opens a session of `kind` for the resident with the accounts party to it (`private: true` under a contract that keeps solo sessions private; `work:` a work run's `%{task, act, space, space_name}`, kumbukumbu#136); returns its key. A `domain:` is refused: domains are per message (P23-R1, kumbukumbu#72)."
  def open_session(resident_id, kind, adapter, participants, %Actor{} = actor, opts \\ [])
      when is_list(participants) do
    key = 16 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
    private? = Keyword.get(opts, :private, false) == true

    # The imported kind is the import's alone (kumbukumbu#37): a client
    # naming it would open a session the nightly pass never reads. The
    # adapter kind is `open_adapter/5`'s alone (#40), so a session of it
    # always carries what the witness's list names it by.
    cond do
      kind in [Sessions.imported(), Sessions.adapter()] ->
        {:error,
         Error.new(:kumbukumbu_kind_invalid, :kumbukumbu_conversations_open_kind_reserved,
           kind: kind,
           kinds: Sessions.kinds()
         )}

      # A conversation has no domain (P23-R1): its messages each carry
      # one, and a session-level domain was the mistake it corrects.
      Keyword.get(opts, :domain) not in [nil, ""] ->
        {:error,
         Error.new(:kumbukumbu_domain_per_message, :kumbukumbu_conversations_open_domain_refused)}

      true ->
        # A label names what the session is for (sunna#109: a work run's
        # task and activity), shown beside its title.
        label = opts |> Keyword.get(:label) |> session_label()

        case dispatch_open(resident_id, key, kind, adapter, participants, actor,
               private: private?,
               label: label,
               work: work(kind, Keyword.get(opts, :work))
             ) do
          :ok -> {:ok, key}
          {:error, %{cause: :consistency_timeout} = late} -> readable(resident_id, key, late, 0)
          {:error, _} = failed -> failed
        end
    end
  end

  # Recorded, its read copy late (kumbukumbu/conversations#5): the
  # session is the caller's, so it goes on with the key once the row can
  # be read. Not before: the turn reads the row (its kind, its privacy,
  # its audience), and a row not there yet would read as no session. Still
  # unreadable after the wait, the late error stands, carrying the key, so
  # the caller can say the session was opened rather than that it failed.
  @late_poll_ms 100
  defp readable(resident_id, key, late, waited) do
    cond do
      session_kind(resident_id, key) != nil ->
        {:ok, key}

      waited >= Config.fetch!(:kumbukumbu, :late_session_wait_ms) ->
        {:error, %{late | details: Keyword.put(late.details || [], :key, key)}}

      true ->
        Process.sleep(@late_poll_ms)
        readable(resident_id, key, late, waited + @late_poll_ms)
    end
  end

  @doc """
  Opens a session carried from another platform by an import (kumbukumbu
  #37): kind `imported`, in the common room, with `adapter` naming the
  platform it came from. Its turns are captured with `capture/6` as any
  other's, their instants the originals; returns its key.
  """
  def open_imported(resident_id, adapter, participants, %Actor{} = actor)
      when is_binary(adapter) and is_list(participants) do
    key = 16 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
    kind = Sessions.imported()

    with :ok <- dispatch_open(resident_id, key, kind, adapter, participants, actor),
         do: {:ok, key}
  end

  @doc """
  Opens a session another runtime's adapter holds (kumbukumbu#40): kind
  `adapter`, in the common room, with the witness as its party, called
  by `label` (the folder the runtime ran in, by its base name alone,
  `folder_label/1`) and `runtime` (a slug such as `claude-code`, or nil).
  Each call opens a new one: a runtime's conversation is its own, and
  never the platform's main session with the witness. Returns its key,
  also when the open was recorded with its read copy late
  (kumbukumbu/conversations#6).
  """
  def open_adapter(resident_id, adapter, participants, %Actor{} = actor, opts \\ [])
      when is_binary(adapter) and is_list(participants) do
    key = 16 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

    command = %Commands.OpenSession{
      actor: actor,
      at: Clock.now(),
      id: stream(resident_id, key),
      resident_id: resident_id,
      session_key: key,
      kind: Sessions.adapter(),
      adapter: adapter,
      coder_slot: true,
      participants: participants,
      private: false,
      domain: nil,
      label: opts |> Keyword.get(:label) |> folder_label(),
      runtime: opts |> Keyword.get(:runtime) |> runtime()
    }

    Coders.coder_slots_locked(resident_id, fn ->
      with :ok <- recorded(Conversation.dispatch_sited(command)) do
        slot_taken(resident_id, key)
        {:ok, key}
      end
    end)
  end

  # Recorded is opened (kumbukumbu/conversations#6): a wait that timed
  # out was appended (nisaba#29), and the key is the open's own. An open
  # answered as failed was opened again by the kit's next hook, each one
  # moving her coder's bindings and letters, until the load made every
  # open late (2026-12-31).
  defp recorded({:ok, _events}), do: :ok
  defp recorded({:error, %{cause: :consistency_timeout}}), do: :ok
  defp recorded({:error, _} = failed), do: failed

  # Taken now when the row reads; otherwise, or when the taking fails
  # after the open was recorded, the opening's reaction takes it
  # (`Oneiroi.Sunna.Coder.Reactions`, kumbukumbu#178), so it never fails
  # the open.
  defp slot_taken(resident_id, key) do
    case Coders.coder_slots_take(resident_id, key, "opened") do
      :ok ->
        Coders.coder_slots_recover_holder(resident_id, key)

      {:error, reason} ->
        Logger.warning(
          "kumbukumbu: an adapter open was recorded and its slot taking is left to its reaction (#{kind_of(reason)})"
        )
    end

    :ok
  end

  defp kind_of(%{kind: kind}), do: kind
  defp kind_of(other), do: inspect(other)

  @doc "Whether a resident has a session another runtime opened as `runtime` (sunna#117)."
  @spec runtime_attached?(String.t(), String.t()) :: boolean()
  def runtime_attached?(resident_id, runtime)
      when is_binary(resident_id) and is_binary(runtime) do
    Scope.resident(resident_id, fn ->
      ConversationStore.runtime_attached?(resident_id, runtime)
    end)
  end

  def runtime_attached?(_resident_id, _runtime), do: false

  @label_chars 64
  @runtime ~r/\A[a-z][a-z0-9-]{1,31}\z/

  @doc """
  What a folder is called in a conversation's name (kumbukumbu#40): the
  last segment of whatever path is given, either separator, trimmed and
  cut at #{@label_chars} characters, or nil when nothing is left. A
  folder's full path names the witness's machine, the account on it and
  everything above the project, and none of that is the resident's to
  hold or the witness's list's to show, so the server keeps the base
  name even when an adapter sends more.
  """
  @spec folder_label(term()) :: String.t() | nil
  def folder_label(path) when is_binary(path) do
    label =
      path
      |> String.split(["/", "\\"], trim: true)
      |> List.last("")
      |> String.replace(~r/[[:cntrl:]]/u, "")
      |> String.trim()
      |> String.slice(0, @label_chars)

    if label in ["", ".", ".."], do: nil, else: label
  end

  def folder_label(_other), do: nil

  defp runtime(name) when is_binary(name),
    do: if(Regex.match?(@runtime, name), do: name, else: nil)

  defp runtime(_other), do: nil

  @doc """
  What a search from a turn in `session_key` reaches (P23-R1 §2,
  kumbukumbu#72): its conversation's current domain and the common room
  (`{:domain, current}`), or, with `across?`, her deliberate cross,
  every domain (`:any`). A key no session has is the common room.
  """
  @spec within(String.t(), String.t() | nil, boolean()) ::
          :any | {:domain, %{person: String.t(), domain: String.t()} | nil}
  def within(_resident_id, _session_key, true), do: :any

  def within(resident_id, session_key, _across?),
    do: {:domain, Domains.rooms_current(resident_id, session_key)}

  @doc """
  Whether `domain` may be named in session `key` (kumbukumbu#90): the
  common room always; any other only when the agreement declares it for
  `person`, or the conversation's counterpart when nil.
  """
  def check_domain(resident_id, key, person, domain) do
    person = whose(resident_id, key, person)
    domain = blank_nil(domain)

    # A malformed slug or person is the aggregate's to refuse, by its
    # own kind; only a well-formed one is asked whether it is declared.
    if not well_formed?(person, domain) or
         AgathosDaimon.domain_declared?(resident_id, person, domain),
       do: :ok,
       else:
         {:error,
          Error.new(:kumbukumbu_domain_undeclared, :kumbukumbu_conversations_tag_undeclared,
            domain: domain,
            declared: Enum.map(AgathosDaimon.declared_domains(resident_id), & &1.domain)
          )}
  end

  defp well_formed?(person, domain),
    do:
      is_binary(domain) and Regex.match?(~r/\A[a-z][a-z0-9-]{1,31}\z/, domain) and
        is_binary(person) and Regex.match?(~r/\A(account|resident):/, person)

  defp whose(resident_id, key, person) do
    person ||
      Scope.resident(resident_id, fn ->
        case ConversationStore.session(key) do
          nil -> nil
          session -> Domains.rooms_counterpart(session, resident_id)
        end
      end) || "resident:" <> resident_id
  end

  @doc """
  Tags a turn's messages into a domain (P23-R1, kumbukumbu#72), by its
  ref, before or after it is captured; `domain` nil is the common room.
  `person` is whose life (`"account:<id>"` or `"resident:<id>"`); nil
  takes the conversation's counterpart, the witness's in a conversation
  with him and hers in her own. Only a declared domain (kumbukumbu#90).
  """
  def tag_domain(resident_id, key, turn_ref, person, domain, %Actor{} = actor) do
    person = whose(resident_id, key, person)
    domain = blank_nil(domain)

    # Only a domain the agreement declares is named (agathos-daimon#57,
    # kumbukumbu#90): none exists without its rule.
    with :ok <- check_domain(resident_id, key, person, domain) do
      Conversation.dispatch_sited(%Commands.TagDomain{
        actor: actor,
        at: Clock.now(),
        id: stream(resident_id, key),
        resident_id: resident_id,
        session_key: key,
        turn_ref: turn_ref,
        person: person,
        domain: domain
      })
      |> case do
        {:ok, _} -> :ok
        error -> error
      end
    end
  end

  @doc """
  Marks a turn of hers whose answer is also a reply in a thread
  (kumbukumbu#146): a house thread, or a task's under Work. Unread in
  that thread alone; the witness's count of her chat leaves it out. By
  its ref, before or after the turn is captured.
  """
  def thread_message(resident_id, key, turn_ref, %{thread: thread} = at, %Actor{} = actor) do
    Conversation.dispatch_sited(%Commands.ThreadMessage{
      actor: actor,
      at: Clock.now(),
      id: stream(resident_id, key),
      resident_id: resident_id,
      session_key: key,
      turn_ref: turn_ref,
      thread: thread,
      reply: Map.get(at, :reply)
    })
    |> case do
      {:ok, _} -> :ok
      error -> error
    end
  end

  @doc "The threads a session's turns are replies in (kumbukumbu#146), by turn ref, under a scope."
  def thread_replies(scope, key, turn_refs),
    do: Scope.run(scope, fn -> ConversationStore.thread_replies(key, turn_refs) end)

  defp blank_nil(d) when is_binary(d), do: if(String.trim(d) == "", do: nil, else: String.trim(d))
  defp blank_nil(_d), do: nil

  @doc """
  The main session between a resident and its witness, opened on first
  ask (kumbukumbu#40): the platform's own conversation, the oldest of
  kind `main` by its opening and then its key, so the answer never turns
  on the order rows come back in. Kind `main` is the platform adapter's
  alone, by `Sessions.kind_for/2` at the open and in the upcaster,
  so a session another runtime opened is never it; a filter on the
  adapter here as well was probed and found inert, and is not kept.
  """
  def main_session(resident_id, account_id, %Actor{} = actor) do
    existing =
      Scope.account(account_id, fn -> ConversationStore.first_main(resident_id) end)

    case existing do
      %{key: key} -> {:ok, key}
      nil -> open_session(resident_id, "main", Sessions.platform(), [account_id], actor)
    end
  end

  def start_turn(resident_id, key, turn_ref, %Actor{} = actor) do
    command = %Commands.StartTurn{
      actor: actor,
      at: Clock.now(),
      id: stream(resident_id, key),
      resident_id: resident_id,
      session_key: key,
      turn_ref: turn_ref
    }

    with {:ok, _} <- Conversation.dispatch_sited(command), do: :ok
  end

  def open_turn_surface(resident_id, key, turn_ref, kind, additions, %Actor{} = actor) do
    command = %Commands.OpenTurnSurface{
      actor: actor,
      at: Clock.now(),
      id: stream(resident_id, key),
      resident_id: resident_id,
      session_key: key,
      turn_ref: turn_ref,
      kind: kind,
      additions: additions
    }

    case Conversation.dispatch_sited(command) do
      {:ok, _events} ->
        {:ok,
         Scope.resident(resident_id, fn ->
           Repo.get_by!(TurnSurface,
             resident_id: resident_id,
             session_key: key,
             turn_ref: turn_ref
           )
         end)}

      # Recorded, its read copy behind (conventions §8): the surface is
      # what the command carried, which is what its event records, so the
      # turn goes on rather than dying on a row not folded yet.
      {:error, %{cause: :consistency_timeout}} ->
        {:ok, %{kind: kind, additions: additions, opened_at: command.at}}

      {:error, _} = failed ->
        failed
    end
  end

  @doc """
  Captures a turn: its messages, each a map with `role`, `content`,
  `sent_at` and `actor`, hashed here so the key the aggregate
  deduplicates on is the content's. `turn_ref` is the id the brain or
  the adapter gave the turn; `started_at` is when it began.
  """
  def capture(resident_id, key, turn_ref, started_at, messages, actor, opts \\ [])

  def capture(
        resident_id,
        key,
        turn_ref,
        %DateTime{} = started_at,
        messages,
        %Actor{} = actor,
        opts
      )
      when is_list(messages) do
    # Her inline reacts lifted out as a live turn of hers is kept, in any
    # runtime (kumbukumbu#56); an import's transcript is kept as it was.
    {messages, lifted} =
      if actor.kind == :resident,
        do: Letters.lift(messages, key, turn_ref),
        else: {messages, []}

    # A coder's reply cut at the safe word in capitals (kumbukumbu#169,
    # brain#61): the platform's at capture, never the kit's.
    dropped = opts[:dropped_call]

    {messages, stopped} =
      if opts[:coder], do: coder_stop(messages, dropped), else: {messages, nil}

    command = %Commands.CaptureTurn{
      actor: actor,
      at: Clock.now(),
      id: stream(resident_id, key),
      resident_id: resident_id,
      session_key: key,
      turn_ref: turn_ref,
      started_at: started_at,
      messages: Enum.map(messages, &wire_message/1),
      # The sealed letter's parties, when the turn answers one (kumbukumbu#95).
      sealed: Keyword.get(opts, :sealed),
      runtime_turn_id: Keyword.get(opts, :runtime_turn_id),
      ending: Keyword.get(opts, :ending),
      reply_unavailable: Keyword.get(opts, :reply_unavailable),
      stopped: stopped,
      dropped_call: dropped,
      coder: opts[:coder],
      presentations: opts[:presentations],
      # The model the capture reports (kumbukumbu#169): a turn whose start
      # recorded none takes it; as reported, never verified.
      model: reported_model(Keyword.get(opts, :model)),
      surface_kind: Keyword.get(opts, :surface_kind)
    }

    # Recorded with its read copy behind counts as captured (conventions
    # §8): the turn's capture is in the log, and what follows it goes on.
    with :ok <- captured(Conversation.dispatch_sited(command)) do
      if opts[:coder], do: :ets.delete(:kumbukumbu_coder_stops, {resident_id, key, turn_ref})
      Letters.record_lifted(resident_id, lifted)
    end
  end

  defp captured({:ok, _events}), do: :ok
  defp captured({:error, %{cause: :consistency_timeout}}), do: :ok
  defp captured({:error, _} = failed), do: failed

  defp reported_model(model) when is_binary(model) do
    case String.trim(model) do
      "" -> nil
      m -> String.slice(m, 0, 128)
    end
  end

  defp reported_model(_none), do: nil

  @doc "Latch the first dropped call, or read the latch (kumbukumbu#202)."
  def coder_dropped(id, key, ref, label) do
    turn = {id, key, ref}

    if is_binary(label) and is_binary(ref) do
      :ets.insert_new(:kumbukumbu_coder_stops, {turn, label})
    end

    :ets.lookup_element(:kumbukumbu_coder_stops, turn, 2, label)
  end

  defp coder_stop(messages, dropped) do
    {messages, stopped} = Enum.map_reduce(messages, is_binary(dropped), &cut_reply/2)

    if stopped and messages != [] do
      note = %{
        role: :system,
        actor: Actor.platform(),
        content: SafeWord.line(:safe_word, %{dropped_call: dropped})
      }

      {messages ++ [note], "ouroboros"}
    else
      {messages, nil}
    end
  end

  defp cut_reply(%{role: :assistant, content: content} = m, stopped) when is_binary(content) do
    if SafeWord.in?({:text, content}),
      do: {%{m | content: SafeWord.cut(content)}, true},
      else: {m, stopped}
  end

  defp cut_reply(m, stopped), do: {m, stopped}

  def record_context(resident_id, key, turn_ref, injections, %Actor{} = actor, opts \\ [])
      when is_list(injections) do
    command = %Commands.RecordContext{
      actor: actor,
      at: Clock.now(),
      id: stream(resident_id, key),
      resident_id: resident_id,
      session_key: key,
      turn_ref: turn_ref,
      injections: Enum.map(injections, &ConversationStore.context_record_injection/1),
      reach_evidence: opts[:reach_evidence]
    }

    with {:ok, _} <- Conversation.dispatch_sited(command),
         :ok <- record_default_run(resident_id, key, turn_ref, injections, actor) do
      case Enum.find_value(injections, &Map.get(&1, :citation_run)) do
        nil -> :ok
        run -> Traversal.record_citation_arrivals(resident_id, key, turn_ref, run, actor)
      end
    end
  end

  @doc """
  Records default context's run as the turn opens, before the model
  runs, so a call inside the turn continues it (`continue: 0`,
  kumbukumbu/traversal#6) and a turn that fails or is stopped keeps it:
  `{:ok, injections}`, the index's injection marked recorded, so the
  context recorded at the turn's end records the run no second time. A
  run not recorded leaves the injection as it was, for the end to try.
  """
  @spec record_default_runs(String.t(), String.t(), String.t(), [map()], Actor.t()) ::
          {:ok, [map()]} | {:error, term()}
  def record_default_runs(resident_id, key, turn_ref, injections, %Actor{} = actor) do
    case record_default_run(resident_id, key, turn_ref, injections, actor) do
      :ok -> {:ok, Enum.map(injections, &run_recorded/1)}
      error -> error
    end
  end

  defp run_recorded(%{label: "index", traversal: [_ | _]} = injection),
    do: Map.put(injection, :run_recorded, true)

  defp run_recorded(injection), do: injection

  # Default context's run, recorded on the turn beside the index's
  # injection (kumbukumbu#154, #155; brain#178): the index's text, reason
  # and uses are as before, and the run is its own record, once: an
  # injection marked recorded as the turn opened is passed over.
  defp record_default_run(resident_id, key, turn_ref, injections, actor) do
    runs =
      for %{label: "index", traversal: runs} = i <- injections,
          not Map.get(i, :run_recorded, false),
          run <- List.wrap(runs),
          do: run

    Enum.reduce_while(runs, :ok, fn run, :ok ->
      case Traversal.record_default(resident_id, key, turn_ref, run, actor) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  @doc """
  Records a turn's calls (kumbukumbu#257): each its own record, its texts
  by digest in the turn context's store, written with the event.
  """
  def record_tool_calls(resident_id, key, turn_ref, attrs, %Actor{} = actor) do
    calls =
      case attrs.calls do
        [first | rest] -> [Map.put(first, :texts, Map.get(attrs, :texts, %{})) | rest]
        [] -> []
      end

    command = %Commands.RecordToolCalls{
      actor: actor,
      at: Clock.now(),
      id: stream(resident_id, key),
      resident_id: resident_id,
      session_key: key,
      turn_ref: turn_ref,
      runtime: attrs.runtime,
      model: attrs[:model],
      outcome: attrs.outcome,
      calls: calls
    }

    with {:ok, _} <- Conversation.dispatch_sited(command), do: :ok
  end

  @doc "Marks a turn whose call records could not be kept (kumbukumbu#257): the view says they are missing, never that it ran none."
  def tool_calls_missing(resident_id, key, turn_ref) do
    Scope.resident(resident_id, fn ->
      Repo.insert_all(
        ConversationStore.ToolCallMissing,
        [%{resident_id: resident_id, session_key: key, turn_ref: turn_ref, at: Clock.now()}],
        on_conflict: :nothing
      )
    end)

    :ok
  end

  @doc """
  Records what retrieval did in a turn: each use `%{target, stage, via}`
  (`Events.RetrievalRecorded`). Nothing is recorded for a turn that
  retrieved nothing. The recording names what the turn's own outputs
  cite in it (kumbukumbu#156), and `feedback:` carries the feedback
  tool's reading, list and refusals on its own recording.
  """
  def record_retrieval(
        resident_id,
        key,
        turn_ref,
        uses,
        %Actor{} = actor,
        opts \\ [],
        dispatch \\ &Conversation.dispatch_sited/1
      )
      when is_list(uses) do
    # A deliberate search can deliver a face in her own dyad even when
    # the source lacks the classification required for a canonical fact.
    # Keep the act private and never feed it back as a use (seshat#187).
    {holds, uses} = Enum.split_with(uses, &(&1.stage == "held"))

    delivered =
      (Enum.map(holds, &%{&1 | stage: "returned"}) ++
         Enum.filter(uses, &(&1.via in ["library_search", "transcript_search"])))
      |> reports()

    uses = Retrieval.common_recall_prepare(resident_id, key, turn_ref, uses)

    command = %Commands.RecordRetrieval{
      actor: actor,
      at: Clock.now(),
      id: stream(resident_id, key),
      resident_id: resident_id,
      session_key: key,
      turn_ref: turn_ref,
      ref: 12 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false),
      learning: AgathosDaimon.switch_on?(resident_id, "memory_learning"),
      uses: Enum.map(uses, &Map.take(&1, [:target, :stage, :via, :evidence])),
      embedding_model: ranked_with(uses),
      outputs: outputs(uses),
      feedback: opts |> Keyword.get(:feedback) |> without_evidence() |> admitted_feedback(uses),
      feedback_record: Keyword.get(opts, :feedback_record),
      paths: paths(uses),
      citation_paths: citation_paths(uses),
      reports: report_keys(delivered, reports(uses))
    }

    case dispatch.(command) do
      {:ok, _} -> :ok
      {:error, reason} -> remember_retrieval_failure(command, {:error, retrieval_failed(reason)})
    end
  end

  # The dispatch is injected, so a failure it answers is passed on when
  # sited and wrapped here, once, when it is not (daedalus#11).
  defp retrieval_failed(reason) do
    if Oneiroi.Error.sited?(reason),
      do: reason,
      else:
        Error.caught(
          :kumbukumbu_dispatch_failed,
          :kumbukumbu_conversations_retrieval_dispatch,
          reason
        )
  end

  defp remember_retrieval_failure(%{feedback_record: nil}, failure), do: failure

  defp remember_retrieval_failure(command, failure) do
    payload =
      Map.take(command, [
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
      ])

    with :ok <-
           fail_capture(
             command.resident_id,
             command.session_key,
             command.turn_ref,
             "The turn was captured, but memory feedback could not be settled.",
             command.actor,
             retrieval: payload
           ) do
      failure
    end
  end

  # Feed the learner the very same admitted canonical identities as the
  # durable receipts, even if a document moved during the turn.
  defp admitted_feedback(%{used: [_ | _]} = feedback, uses) do
    targets = for %{via: "feedback", stage: "used", target: t} <- uses, uniq: true, do: t
    %{feedback | used: targets}
  end

  defp admitted_feedback(feedback, _), do: feedback

  # The feedback's per-target evidence rides on its use facts alone.
  defp without_evidence(%{} = feedback), do: Map.delete(feedback, :evidence)
  defp without_evidence(feedback), do: feedback

  # The vias through which a turn's own outputs cite (kumbukumbu#156):
  # its reply, a document it writes and a letter it sends. What they
  # cite is used, whatever retrieval returned.
  @output_vias ["reply", "document_write", "letter_send", "output"]

  defp outputs(uses) do
    for %{stage: "used", via: via, target: target} <- uses,
        via in @output_vias,
        uniq: true,
        do: target
  end

  # The paths of the index's returns (kumbukumbu#159): a recording that
  # carries the index's returns names each one some connection brought,
  # with the paths it came along, and each whose paths its caller did not
  # know as `"missing"`, path missing; one it does not name came by similarity,
  # its path empty. Nil on a recording with no index returns.
  # The splat tool's returns carry theirs the same way (kumbukumbu/edges#3);
  # a target both brought keeps every path either recorded.
  defp paths(uses) do
    index = for %{stage: "returned", via: via} = u <- uses, via in ["index", "splat"], do: u

    if index == [] do
      nil
    else
      Enum.reduce(index, %{}, &put_path/2)
    end
  end

  defp put_path(u, acc) do
    case Map.get(u, :paths, :missing) do
      [] -> acc
      :missing -> Map.update(acc, u.target, "missing", &merge_paths(&1, "missing"))
      path -> Map.update(acc, u.target, path, &merge_paths(&1, path))
    end
  end

  defp merge_paths(a, b) when is_list(a) and is_list(b), do: Enum.uniq(a ++ b)
  defp merge_paths(a, _b) when is_list(a), do: a
  defp merge_paths(_a, b), do: b

  defp report_keys(nil, admitted), do: admitted

  defp report_keys(delivered, admitted) do
    # A document can have acquired its lineage key during preparation.
    admitted = admitted || %{}
    recorded = MapSet.new(Map.values(admitted))

    delivered
    |> Map.reject(fn {_, records} -> MapSet.member?(recorded, records) end)
    |> Map.merge(admitted)
  end

  defp reports(uses) do
    by_return =
      for %{stage: "returned", target: t, via: via, reports: reports} <- uses, reduce: %{} do
        acc -> Map.update(acc, via <> ":" <> t, reports, &Enum.uniq(&1 ++ reports))
      end

    if map_size(by_return) > 0, do: by_return
  end

  def report_acts(id, n), do: Scope.resident(id, fn -> RetrievalStore.report_acts(id, n) end)

  defp citation_paths(uses) do
    paths = Map.new(for %{target: target, citation_paths: paths} <- uses, do: {target, paths})
    if map_size(paths) > 0, do: paths
  end

  # A recording whose index was ranked carries its seed; it is stamped
  # with the embedding model the ranking's vectors came from (kumbukumbu
  # #46), which is the model configured now, the one the turn just read.
  defp ranked_with(uses) do
    if Enum.any?(uses, &(Map.get(&1, :stage) == "seed")),
      do: Config.fetch!(:kumbukumbu, :embedding_model),
      else: nil
  end

  @doc "Claims a submitted ref before its turn runs: `:claimed` or `:duplicate` (kumbukumbu#47)."
  def claim_turn(resident_id, key, turn_ref, stale_before, %Actor{} = actor) do
    command = %Commands.ClaimTurn{
      actor: actor,
      at: Clock.now(),
      id: stream(resident_id, key),
      resident_id: resident_id,
      session_key: key,
      turn_ref: turn_ref,
      stale_before: stale_before
    }

    case Conversation.dispatch_sited(command) do
      {:ok, [_claimed]} -> :claimed
      {:ok, []} -> :duplicate
      other -> other
    end
  end

  @doc "Each target retrieval touched, with its counts by stage, under the scope (`RetrievalStore.retrieval_counts/1`)."
  def retrieval(scope, opts \\ []) do
    if scope == :platform do
      Scope.platform(fn -> RetrievalStore.retrieval_counts(opts) end)
    else
      resident_counts(scope, opts)
    end
  end

  defp resident_counts(scope, opts) do
    ids =
      case {scope, opts[:resident_id]} do
        {{:resident, id}, nil} -> [id]
        {_, nil} -> Scope.run(scope, &RetrievalStore.retrieval_residents/0)
        {_, id} -> [id]
      end

    for id <- ids, row <- scoped_counts(scope, id, opts), do: row
  end

  defp scoped_counts(scope, id, opts) do
    query = opts |> Keyword.drop([:target, :kind]) |> Keyword.put(:resident_id, id)
    rows = Scope.run(scope, fn -> RetrievalStore.retrieval_counts(query) end)
    rows = Retrieval.recall_history_counts(scope, id, rows, opts)

    for row <- Retrieval.common_recall_visible(scope, id, rows),
        target = Retrieval.common_recall_display(id, row.target),
        is_nil(opts[:target]) or opts[:target] == target,
        is_nil(opts[:kind]) or String.starts_with?(target, opts[:kind] <> "/"),
        do: %{row | target: target}
  end

  @doc "Records a compaction: the summary covering the session's messages through a store sequence (spec §5)."
  def compact(resident_id, key, turn_ref, through_sequence, summary, %Actor{} = actor) do
    command = %Commands.CompactSession{
      actor: actor,
      at: Clock.now(),
      id: stream(resident_id, key),
      resident_id: resident_id,
      session_key: key,
      turn_ref: turn_ref,
      through_sequence: through_sequence,
      summary: summary
    }

    with {:ok, _} <- Conversation.dispatch_sited(command), do: :ok
  end

  def fail_capture(resident_id, key, turn_ref, reason, %Actor{} = actor, opts \\ [])
      when is_binary(reason) do
    command = %Commands.FailCapture{
      actor: actor,
      at: Clock.now(),
      id: stream(resident_id, key),
      resident_id: resident_id,
      session_key: key,
      turn_ref: turn_ref,
      reason: reason,
      surface_kind: Keyword.get(opts, :surface_kind),
      retrieval: Keyword.get(opts, :retrieval),
      # The sealed letter's parties, when the failed turn answered one
      # (kumbukumbu#258): the failure keeps the seal its messages would.
      sealed: Keyword.get(opts, :sealed)
    }

    with {:ok, _} <- Conversation.dispatch_sited(command), do: :ok
  end

  def resolve_failure(resident_id, key, turn_ref, how, note, %Actor{} = actor) do
    command = %Commands.ResolveCaptureFailure{
      actor: actor,
      at: Clock.now(),
      note: note,
      id: stream(resident_id, key),
      resident_id: resident_id,
      session_key: key,
      turn_ref: turn_ref,
      how: how
    }

    # One failure, settled once wherever it is shown (brain#143): one
    # already settled is named so, with how; a wait that timed out was
    # written (Commanded appends before it waits, nisaba#29).
    case Conversation.dispatch_sited(command) do
      {:ok, _} ->
        :ok

      {:error, %{cause: :consistency_timeout}} ->
        :ok

      {:error, %{kind: :kumbukumbu_no_such_failure} = absent} ->
        case failure(resident_id, turn_ref) do
          %{resolved_at: %DateTime{}, how: settled} ->
            {:error,
             Error.new(:kumbukumbu_failure_settled, :kumbukumbu_conversations_failure_settled,
               turn_ref: turn_ref,
               how: settled
             )}

          _absent_or_open ->
            {:error, absent}
        end

      {:error, _} = failed ->
        failed
    end
  end

  @doc "A resident's capture failure by its turn's ref, open or settled; nil when there is none."
  def failure(resident_id, turn_ref),
    do: Scope.resident(resident_id, fn -> ConversationStore.failure(resident_id, turn_ref) end)

  def share_session(resident_id, key, note, %Actor{} = actor) do
    command = %Commands.ShareSession{
      actor: actor,
      at: Clock.now(),
      note: note,
      id: stream(resident_id, key),
      resident_id: resident_id,
      session_key: key
    }

    with {:ok, _} <- Conversation.dispatch_sited(command), do: :ok
  end

  @doc """
  Locks a session opened open (sunna/work#3): private to her witness from
  now, what it captured keyed to her. Once: nothing when it is private
  already or she has shared it. The platform's, never the witness's.
  """
  def make_private(resident_id, key, %Actor{} = actor) do
    command = %Commands.MakeSessionPrivate{
      actor: actor,
      at: Clock.now(),
      id: stream(resident_id, key),
      resident_id: resident_id,
      session_key: key
    }

    # Said once the lock has folded (the projection is strong), so a
    # socket joined before it re-checks its read and closes: a live
    # subscription never outlasts the lock (sunna/work#3).
    with {:ok, _} <- Conversation.dispatch_sited(command),
         do: PubSub.broadcast(:kumbukumbu, :session_locked, {resident_id, key})
  end

  # ---- reads ----

  @doc "The sessions a scope sees: `{:account, id}` for a witness, `{:resident, id}` for the brain."
  def sessions(scope), do: Scope.run(scope, fn -> ConversationStore.sessions() end)

  # A private, unshared session is a locked row to the account party:
  # listed, never opened (spec §6.3). The messages are keyed away from
  # the account by the projector too (kumbukumbu#28), so the policy and
  # this refusal say the same thing.
  def transcript(scope, key) do
    with {:ok, session, _} <- visible(scope, key),
         do:
           {:ok, session,
            seen(scope, Scope.run(scope, fn -> ConversationStore.messages(key) end))}
  end

  @sealed_words "[sealed: her answer to a letter between residents; its words are the letter's parties' alone (kumbukumbu#95)]"

  @doc "What a witness reads in place of a sealed turn's words (kumbukumbu#95)."
  def sealed_words, do: @sealed_words

  @doc """
  The messages as `scope` may read them (kumbukumbu#95): a witness's
  account reads a sealed turn's messages as having been said, never
  what; the resident reads her own whole.
  """
  def seen({:account, _id}, messages), do: Enum.map(messages, &witnessed/1)
  def seen(_scope, messages), do: messages

  # Her forward out of a sealed wake is her deliberate word to him
  # (kumbukumbu#98): the one line of a sealed turn he reads.
  defp witnessed(%{sealed: true} = m) do
    if public_forward?(m), do: m, else: %{m | content: @sealed_words}
  end

  defp witnessed(m), do: m

  # Match the recorded call envelope without reading a delimiter inside
  # a JSON string as the start of the tool result.
  @forward_receipt ~r/
    \A (letter|mail_forward)
    \( ((?:[^")]++|"[^"\\]*(?:\\.[^"\\]*)*")*+) \) \x20->\x20
    (?:
      Forwarded:\ once\ this\ turn\ ends,\ .+\ has\ a\ quiet\ receipt\ of\ what\ you\ said;
      \ your\ witness\ sees\ this\ line\.
      |
      Done:\ nothing\ forwarded\.\ .+\ has\ a\ quiet\ receipt;\ your\ witness\ sees\ this\ line,
      \ and\ knows\ the\ exchange\ is\ over\.
    )
    \z
  /sx

  @doc "Whether a sealed message is the successful forward receipt the witness may read."
  def public_forward?(%{role: role, content: content})
      when role in [:tool, "tool"] and is_binary(content) do
    case Regex.run(@forward_receipt, content, capture: :all_but_first) do
      ["letter", arguments] ->
        match?({:ok, %{"action" => "forward"}}, forward_arguments(arguments))

      ["mail_forward", arguments] ->
        String.trim(arguments) in ["", "null"] or match?({:ok, %{}}, forward_arguments(arguments))

      _ ->
        false
    end
  end

  def public_forward?(_message), do: false

  defp forward_arguments(arguments) do
    # The call decoder also accepts an exact repetition of one object.
    arguments = String.trim(arguments)
    size = div(byte_size(arguments), 2)

    case arguments do
      <<half::binary-size(size), half::binary-size(size)>> -> Jason.decode(half)
      _ -> Jason.decode(arguments)
    end
  end

  defp seen_window({:ok, session, window}, scope),
    do: {:ok, session, %{window | messages: seen(scope, window.messages)}}

  defp seen_window(other, _scope), do: other

  @doc """
  A page of a conversation by place (kumbukumbu#94): `{:ok, session,
  messages, total}`, the messages from `offset` (0-based), at most
  `limit`, read in the database; refused as `transcript/2` refuses.
  """
  def transcript_range(scope, key, offset, limit) do
    with {:ok, session, _} <- visible(scope, key) do
      Scope.run(scope, fn ->
        {:ok, session, seen(scope, ConversationStore.messages_range(key, offset, limit)),
         ConversationStore.message_count(key)}
      end)
    end
  end

  @doc "The resident's recorded tool presentations and verified notice for a single turn."
  def turn_surface(id, key, ref) do
    Scope.resident(id, fn ->
      case Repo.get_by(TurnSurface, resident_id: id, session_key: key, turn_ref: ref) do
        nil ->
          nil

        surface ->
          Map.put(Map.from_struct(surface), :notice, surface_notice(key, ref))
      end
    end)
  end

  # Only infer that nothing was folded when the context fingerprint exists.
  defp surface_notice(key, ref) do
    rows = ConversationStore.surface_injections(key, ref)

    case Enum.find(rows, &(&1.label == "tool_surface")) do
      nil when rows == [] -> "notice unavailable"
      nil -> "none folded"
      row -> hd(context_sections([row])).text || "notice unavailable"
    end
  end

  @doc "Where a turn sits in its conversation (kumbukumbu#94): `{offset, count}` or nil."
  def turn_place(scope, key, turn_ref) do
    with {:ok, _session, _} <- visible(scope, key),
         do: Scope.run(scope, fn -> ConversationStore.turn_place(key, turn_ref) end)
  end

  @doc """
  Whether a turn is in a conversation the scope may read: `turn_place/3`
  answering, without counting the messages before the turn.
  """
  def turn_exists?(scope, key, turn_ref) do
    case visible(scope, key) do
      {:ok, _session, _} ->
        Scope.run(scope, fn -> ConversationStore.turn_exists?(key, turn_ref) end)

      _ ->
        false
    end
  end

  @doc "Whether a scope may read a turn: neither withheld from it (`turn_withheld?/3`) nor absent from a conversation it may read (`turn_exists?/3`)."
  @spec turn_readable?(Scope.t(), String.t() | nil, String.t()) :: boolean()
  def turn_readable?(scope, key, turn_ref),
    do: not turn_withheld?(scope, key, turn_ref) and turn_exists?(scope, key, turn_ref)

  @doc "Whether a turn of hers is sealed to a letter's parties (kumbukumbu#95), read under her own scope."
  def turn_sealed?(resident_id, key, turn_ref),
    do: Scope.resident(resident_id, fn -> ConversationStore.turn_sealed?(key, turn_ref) end)

  @doc "The turn that holds a ledger's sequence (kumbukumbu#163): its ref, or nil; refused as `transcript/2` refuses."
  def turn_of_sequence(scope, key, sequence) when is_integer(sequence) do
    with {:ok, _session, _} <- visible(scope, key),
         do: Scope.run(scope, fn -> ConversationStore.turn_of_sequence(key, sequence) end)
  end

  @doc "A page of a session's transcript under a scope: the session, the last `limit` messages before the `{sequence, position}` cursor (nil for the newest), and whether earlier ones remain."
  def transcript_page(scope, key, before, limit) do
    with {:ok, session, _} <- visible(scope, key) do
      {messages, more} =
        Scope.run(scope, fn -> ConversationStore.messages_page(key, before, limit) end)

      {:ok, session, seen(scope, messages), more}
    end
  end

  @doc "A page of a session's transcript forward (kumbukumbu#57): the first `limit` messages after the cursor (nil for the oldest), and whether later ones remain."
  def transcript_after(scope, key, after_cursor, limit, opts \\ []) do
    with {:ok, session, _} <- visible(scope, key) do
      {messages, more} =
        Scope.run(scope, fn ->
          ConversationStore.messages_after(key, after_cursor, limit, opts)
        end)

      {:ok, session, seen(scope, messages), more}
    end
  end

  @doc """
  The window of a session's transcript around an anchor (kumbukumbu#57):
  a message's cursor (`{:cursor, {sequence, position}}`) or a turn's ref
  (`{:turn, ref}`, its first message). About half of `limit` before the
  anchor, the anchor, and the rest after it, in order, with whether
  earlier and later ones remain.
  """
  def transcript_around(scope, key, anchor, limit) do
    with {:ok, session, _} <- visible(scope, key) do
      scope |> Scope.run(fn -> around(session, key, anchor, limit) end) |> seen_window(scope)
    end
  end

  defp around(session, key, anchor, limit) do
    case ConversationStore.anchor_message(key, anchor) do
      nil ->
        {:error,
         Error.new(:kumbukumbu_no_such_message, :kumbukumbu_transcript_anchor_absent, key: key)}

      at ->
        {:ok, session, window(key, at, limit)}
    end
  end

  # About half each side; a side that runs out gives its room to the
  # other, so the window is `limit` long while the session holds that many.
  defp window(key, at, limit) do
    cursor = {at.sequence, at.position}
    {earlier, more_before} = ConversationStore.messages_page(key, cursor, div(limit, 2))
    room = max(limit - 1 - length(earlier), 0)
    {later, more_after} = ConversationStore.messages_after(key, cursor, room)

    {earlier, more_before} =
      if more_before and length(later) < room,
        do: ConversationStore.messages_page(key, cursor, max(limit - 1 - length(later), 0)),
        else: {earlier, more_before}

    %{
      messages: earlier ++ [at] ++ later,
      anchor: at,
      more_before: more_before,
      more_after: more_after
    }
  end

  # The session as `transcript/2` lets a scope see it, without its messages.
  @doc """
  The session alone, as `transcript/2` would refuse or open it, without
  its messages (kumbukumbu#132): a check that needs the session's kind or
  owner never reads a conversation's whole history to learn it.
  """
  def visible_session(scope, key) do
    with {:ok, session, _} <- visible(scope, key), do: {:ok, session}
  end

  defp visible(scope, key) do
    Scope.run(scope, fn ->
      case {scope, ConversationStore.session(key)} do
        {_scope, nil} ->
          {:error,
           Error.new(:kumbukumbu_no_such_session, :kumbukumbu_transcript_session_absent, key: key)}

        {{:account, _}, %{private: true, shared: false}} ->
          {:error,
           Error.new(:kumbukumbu_session_private, :kumbukumbu_transcript_session_private,
             key: key
           )}

        {_scope, session} ->
          {:ok, session, nil}
      end
    end)
  end

  @doc "Every message sent in [from, to) across the resident's sessions: the nightly pass's read."
  def messages_between(resident_id, from, to),
    do: Scope.resident(resident_id, fn -> ConversationStore.messages_between(from, to) end)

  @doc "The live transcript: the last `count` messages since the session's compaction."
  def recent(resident_id, key, count),
    do: Scope.resident(resident_id, fn -> ConversationStore.recent_messages(key, count) end)

  @doc "How many turns the resident's conversations of `kind` captured since `at`."
  def turns_since(resident_id, kind, at),
    do: Scope.resident(resident_id, fn -> ConversationStore.turns_since(kind, at) end)

  @doc "The conversations with messages in `[from, to)` (kumbukumbu#73)."
  def day_sessions(resident_id, from_at, to_at),
    do: Scope.resident(resident_id, fn -> ConversationStore.day_sessions(from_at, to_at) end)

  @doc "The turns named into a domain in `[from, to)` (kumbukumbu#100)."
  def day_tag_points(resident_id, from_at, to_at),
    do: Scope.resident(resident_id, fn -> ConversationStore.day_tag_points(from_at, to_at) end)

  @doc """
  Returns to the common room every turn in `[from, to)` named into a
  domain the agreement in force does not declare (kumbukumbu#100; the
  witness, 2026-11-21: the backfill "should retag using only declared
  domains"). The tags of 11-14..16 named domains nobody declared; a tag
  carries forward until the next, so each stale point is renamed, not
  left to bleed past the new ones. `{:ok, cleared}`.
  """
  def clear_undeclared(resident_id, from_at, to_at, %Actor{} = actor) do
    stale =
      for p <- day_tag_points(resident_id, from_at, to_at),
          p.domain != nil,
          not AgathosDaimon.domain_declared?(resident_id, p.person, p.domain),
          do: p

    Enum.each(stale, fn p ->
      :ok = tag_domain(resident_id, p.session_key, p.turn_ref, p.person, nil, actor)
    end)

    {:ok, length(stale)}
  end

  @doc "How many of a session's messages came before `at`, and how many it holds in all."
  def counts(resident_id, key, at),
    do:
      Scope.resident(resident_id, fn ->
        {ConversationStore.count_before(key, at), ConversationStore.message_count(key)}
      end)

  @doc "The last `count` messages of a session whatever any compaction covered, and how many it holds in all (brain#60, truncation)."
  def latest(resident_id, key, count),
    do:
      Scope.resident(resident_id, fn ->
        {ConversationStore.latest_messages(key, count), ConversationStore.message_count(key)}
      end)

  @doc "The last `count` messages of a session whatever any compaction covered, without counting the session (kumbukumbu#139)."
  def latest_messages(resident_id, key, count),
    do: Scope.resident(resident_id, fn -> ConversationStore.latest_messages(key, count) end)

  @doc "The session and what compaction has not covered: the count of messages after it, and those messages."
  def uncompacted(resident_id, key) do
    Scope.resident(resident_id, fn ->
      case ConversationStore.session(key) do
        nil ->
          {:error,
           Error.new(:kumbukumbu_no_such_session, :kumbukumbu_uncompacted_session_absent,
             key: key
           )}

        s ->
          count = ConversationStore.messages_after(key, s.compacted_through)
          {:ok, s, count}
      end
    end)
  end

  @doc "The adapter's open turn: `{session_key, turn_ref}` of its latest started, uncaptured turn, or nil."
  def open_turn(resident_id, adapter) do
    Scope.resident(resident_id, fn ->
      case ConversationStore.open_turn(adapter) do
        nil -> nil
        s -> {s.key, s.open_turn_ref}
      end
    end)
  end

  @doc """
  The turn a tool call of `adapter` belongs to (kumbukumbu#41), and the
  rule that chose it. The runtime's model is told each turn's ref and
  passes it back as `turn`: a named ref that is an open turn of this
  adapter's, for this resident, is that turn (`:named`). Anything else,
  no ref, a captured turn's, another adapter's or a made-up one, falls
  back to the newest open turn of the adapter (`:newest`), which is the
  only rule there was before two conversations could be open at once;
  with no open turn at all, none (`:none`). `open` is how many turns of
  the adapter's were open, so a caller can tell a fallback that had one
  answer from one that chose among several. Each attribution is a
  `[:oneiroi, :kumbukumbu, :turn_attributed]` event with its rule.
  """
  @spec attribute(String.t(), String.t(), String.t() | nil) :: %{
          session_key: String.t() | nil,
          turn_ref: String.t() | nil,
          label: String.t() | nil,
          rule: :named | :newest | :none,
          open: non_neg_integer()
        }
  def attribute(resident_id, adapter, named) do
    open = Scope.resident(resident_id, fn -> ConversationStore.open_turns(adapter) end)

    attribution =
      case {Enum.find(open, &(is_binary(named) and &1.open_turn_ref == named)), open} do
        {%{} = s, _open} -> attributed(s, :named, length(open))
        {nil, [newest | _]} -> attributed(newest, :newest, length(open))
        {nil, []} -> %{session_key: nil, turn_ref: nil, label: nil, rule: :none, open: 0}
      end

    :telemetry.execute([:oneiroi, :kumbukumbu, :turn_attributed], %{count: 1}, %{
      rule: attribution.rule,
      open: attribution.open
    })

    attribution
  end

  defp attributed(s, rule, open),
    do: %{
      session_key: s.key,
      turn_ref: s.open_turn_ref,
      label: s.label,
      rule: rule,
      open: open,
      surface_kind: s.open_turn_surface_kind
    }

  @doc """
  The conversations of the resident open now (kumbukumbu#42): the main
  session and every adapter's, each with a turn in flight or a turn or
  an opening within `KUMBUKUMBU_OPEN_MINUTES`, newest first. A
  conversation has no close in this protocol (a runtime that quits says
  nothing), so "open" is "spoken in lately", and says so where it is
  shown.
  """
  def open_now(resident_id) do
    now = Clock.now()
    since = DateTime.add(now, -Config.fetch!(:kumbukumbu, :open_minutes) * 60, :second)

    # A turn in flight keeps its conversation open only so long
    # (kumbukumbu#119): a runtime killed mid-turn never captures it.
    flight_since =
      DateTime.add(now, -Config.fetch!(:kumbukumbu, :in_flight_hours) * 3600, :second)

    kinds = ["main", Sessions.adapter()]

    Scope.resident(resident_id, fn ->
      kinds
      |> ConversationStore.open_since(since, flight_since)
      |> Enum.sort_by(&{DateTime.to_unix(last_at(&1), :microsecond), &1.key}, :desc)
      |> Enum.map(fn s ->
        %{
          key: s.key,
          kind: s.kind,
          adapter: s.adapter,
          runtime: s.runtime,
          label: s.label,
          last_at: last_at(s),
          in_flight:
            not is_nil(s.open_turn_ref) and DateTime.compare(s.open_turn_at, flight_since) != :lt
        }
      end)
    end)
  end

  @doc "When a session was last spoken in: its open turn's start, else its last captured turn, else its opening."
  @spec last_at(ConversationStore.Session.t()) :: DateTime.t()
  defdelegate last_at(s), to: ConversationStore.Session

  @doc "How many things each turn of a session drew on, by turn ref, under a scope: the inspector's counts; of the turns in `turn_refs` when given (kumbukumbu#122)."
  def drew_on(scope, key, turn_refs \\ :all),
    do: Scope.run(scope, fn -> ConversationStore.drew_on(key, turn_refs) end)

  @doc "Every message after the compaction, in order."
  def since_compaction(resident_id, key) do
    Scope.resident(resident_id, fn ->
      case ConversationStore.session(key) do
        nil ->
          []

        s ->
          key |> ConversationStore.messages() |> Enum.filter(&(&1.sequence > s.compacted_through))
      end
    end)
  end

  @doc "How often she called the tools named since `since`, by day and conversation kind, under a scope (kumbukumbu#71)."
  def tool_uses(scope, resident_id, names, since),
    do: Scope.run(scope, fn -> ConversationStore.tool_uses(resident_id, names, since) end)

  def tool_uses(scope, resident_id, names, since, selectors) do
    Scope.run(scope, fn ->
      historical = ConversationStore.tool_uses(resident_id, names, since)
      canonical = ConversationStore.canonical_tool_uses(resident_id, selectors, since)

      (historical ++ canonical)
      |> Enum.group_by(&Map.take(&1, [:name, :day, :kind]), & &1.count)
      |> Enum.map(fn {identity, counts} -> Map.put(identity, :count, Enum.sum(counts)) end)
      |> Enum.sort_by(&{&1.day, &1.name, &1.kind})
    end)
  end

  @doc "A session's kind, or nil when the resident holds no such session."
  def session_started?(resident_id, key) do
    Scope.resident(resident_id, fn ->
      case ConversationStore.session(key) do
        %{turns: turns} when is_integer(turns) and turns > 0 -> true
        %{open_turn_ref: ref} when is_binary(ref) -> true
        %{last_turn_at: %DateTime{}} -> true
        _none -> false
      end
    end)
  end

  def session_started_since?(resident_id, key, %DateTime{} = since) do
    Scope.resident(resident_id, fn ->
      case ConversationStore.session(key) do
        %{} = session ->
          since?(session.open_turn_at, since) or since?(session.last_turn_at, since)

        nil ->
          false
      end
    end)
  end

  defp since?(%DateTime{} = at, since), do: DateTime.compare(at, since) != :lt
  defp since?(_none, _since), do: false

  def session_kind(resident_id, key) do
    Scope.resident(resident_id, fn ->
      case ConversationStore.session(key) do
        %{kind: kind} -> kind
        nil -> nil
      end
    end)
  end

  # A witness's search never matches a sealed turn (kumbukumbu#95).
  def search({:account, _} = scope, text, limit),
    do: Scope.run(scope, fn -> ConversationStore.search_unsealed(text, limit) end)

  def search(scope, text, limit),
    do: Scope.run(scope, fn -> ConversationStore.search(text, limit) end)

  @doc "Messages holding `text` within the current domain of `session_key` and the common room (kumbukumbu#72)."
  def search(scope, text, limit, resident_id, session_key) do
    within = within(resident_id, session_key, false)
    Scope.run(scope, fn -> ConversationStore.search(text, limit, within) end)
  end

  def failures(scope), do: Scope.run(scope, fn -> ConversationStore.open_failures() end)

  # The context inspector, as a witness reads it (kumbukumbu#95; the
  # witness, 2026-11-21: "we'll need to censor the context inspector"):
  # each section's label, tokens and reason, but no words for a turn of a
  # private session of hers or a sealed turn. Before, it answered every
  # section's text whatever the session.
  def injections(scope, turn_ref) do
    case context_of(scope, turn_ref) do
      {:ok, sections} -> sections
      {:error, %{kind: :kumbukumbu_no_such_context}} -> []
    end
  end

  @doc "Verifies the stored words and reason of each readable turn-context section."
  def context_of(scope, turn_ref) do
    Scope.run(scope, fn ->
      rows = ConversationStore.injections(turn_ref)

      key =
        if rows == [], do: ConversationStore.context_session(turn_ref), else: hd(rows).session_key

      case {key, scope} do
        {nil, _} -> context_not_found()
        {key, {:account, _}} -> account_context(scope, key, turn_ref, rows)
        {_key, _} -> {:ok, context_sections(rows)}
      end
    end)
  end

  defp account_context(scope, key, turn_ref, rows) do
    if turn_withheld?(scope, key, turn_ref) do
      context_not_found()
    else
      {visible, held} = Enum.split_with(rows, &context_account_visible?(&1, key))
      shown = Scope.platform(fn -> context_sections(visible) end)
      shown = Enum.flat_map(shown, &account_citation_section(&1, turn_ref))
      held = Enum.map(held, &withheld_context/1)

      projected =
        (shown ++ held)
        |> Enum.sort_by(& &1.position)
        |> Enum.with_index()
        |> Enum.map(fn {row, position} -> %{row | position: position} end)

      {:ok, projected}
    end
  end

  defp account_citation_section(%{label: "cited_memories", status: :stored} = row, turn_ref) do
    run =
      row.resident_id
      |> Traversal.on_turn(turn_ref)
      |> Enum.find(&(&1.origin == "citation_arrivals"))

    with %{record: record} <- run,
         numbers = Traversal.citation_arrivals_numbers(record),
         visible <-
           Scope.resident(row.resident_id, fn ->
             MemoryStore.readable_citation_bookmarks(numbers, nil)
           end),
         %{text: text, cites: cites} when text != "" <-
           Traversal.citation_arrivals_project_text(record, row.text, visible) do
      [
        %{
          row
          | text: text,
            cites: cites,
            tokens: Retrieval.index_tokens(text),
            chars: String.length(text),
            digest: nil,
            reason_digest: nil
        }
      ]
    else
      _absent -> []
    end
  end

  defp account_citation_section(%{label: "cited_memories"}, _turn_ref), do: []
  defp account_citation_section(row, _turn_ref), do: [row]

  # kumbukumbu#176 makes the two refusals deliberately indistinguishable.
  defp context_not_found,
    do: {:error, Error.new(:kumbukumbu_no_such_context, :kumbukumbu_conversations_context_absent)}

  # A later turn can receive a sealed turn again through its history. The
  # account can read the later turn, but those older words remain sealed.
  defp context_account_visible?(%{label: "transcript", cites: cites}, key) do
    refs =
      for citation <- cites || [],
          [_, ref] <- [String.split(citation, ":transcript/#{key}#", parts: 2)],
          do: ref

    refs == [] or ConversationStore.sealed_context_refs(key, refs) == []
  end

  defp context_account_visible?(_row, _key), do: true

  defp withheld_context(row),
    do:
      Map.merge(Map.from_struct(row), %{
        text: nil,
        reason: nil,
        reason_missing: nil,
        status: :withheld,
        cites: [],
        digest: nil,
        reason_digest: nil
      })

  defp context_sections(rows) do
    rows
    |> Enum.group_by(& &1.resident_id)
    |> Enum.flat_map(fn {resident_id, sections} ->
      digests =
        sections |> Enum.flat_map(&[&1.digest, &1.reason_digest]) |> Enum.reject(&is_nil/1)

      texts = ConversationStore.context_texts_fetch(Repo, resident_id, Enum.uniq(digests))
      Enum.map(sections, &context_section(&1, texts))
    end)
    |> Enum.sort_by(& &1.position)
  end

  defp context_section(row, texts) do
    {status, text} =
      if row.verified_only,
        do: {:verified_only, nil},
        else: ConversationStore.context_texts_verify(texts, row.digest)

    {_status, reason} = ConversationStore.context_texts_verify(texts, row.reason_digest)

    row
    |> Map.from_struct()
    |> Map.merge(%{
      status: status,
      text: text,
      reason: reason,
      reason_missing: if(is_nil(reason), do: row.reason_digest),
      cites: row.cites || []
    })
  end

  @doc "Recorded conversational identities named by built resume sections."
  def reach_turn_identities(_resident_id, []), do: []

  def reach_turn_identities(resident_id, refs) do
    Scope.resident(resident_id, fn -> ConversationStore.reach_turn_identities(refs) end)
  end

  @doc "A turn's input, fingerprinted (kumbukumbu#120): labels, lengths and SHA-256s, never words."
  def fingerprints({:account, _} = scope, ref) do
    Scope.run(scope, fn ->
      key =
        ConversationStore.context_session(ref) ||
          Map.get(List.first(ConversationStore.injections(ref), %{}), :session_key)

      if turn_withheld?(scope, key, ref), do: [], else: ConversationStore.fingerprints(ref)
    end)
  end

  def fingerprints(scope, turn_ref),
    do: Scope.run(scope, fn -> ConversationStore.fingerprints(turn_ref) end)

  @doc """
  Whether a turn is closed to a scope's read rights (kumbukumbu#95): a
  turn of a session it cannot open (another's, or a private one not
  shared) or a sealed turn. A turn with no session named is closed.
  """
  @spec turn_withheld?(Scope.t(), String.t() | nil, String.t()) :: boolean()
  def turn_withheld?(_scope, nil, _turn_ref), do: true

  def turn_withheld?(scope, key, turn_ref) do
    case visible(scope, key) do
      {:ok, session, _} ->
        Scope.run(scope, fn -> ConversationStore.turn_sealed?(turn_ref) end) or
          revoked_context?(scope, session.resident_id, turn_ref)

      _ ->
        true
    end
  end

  # A stored section and its traversal may mix sources without byte
  # boundaries. Withhold the snapshot if any recorded source lost access.
  defp revoked_context?({:account, _} = scope, id, ref) do
    raw = Scope.run(scope, fn -> RetrievalStore.retrieval_evidence(id, ref) end)
    facts = Retrieval.recall_history_facts(id, raw)
    length(raw) != length(facts) or Retrieval.common_recall_visible(scope, id, facts) != facts
  end

  defp revoked_context?(_, _, _), do: false

  @doc "The sha256 of a message's content, hex: the key a message is stored under."
  @spec hash(String.t()) :: String.t()
  def hash(content) when is_binary(content),
    do: :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)

  @doc "A fresh turn ref."
  @spec turn_ref() :: String.t()
  def turn_ref, do: 12 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  @doc "The aggregate id of a session's stream: `<resident_id>-<session_key>` under the `conversation-` prefix."
  @spec stream(String.t(), String.t()) :: String.t()
  defdelegate stream(resident_id, key), to: Sessions

  defp session_label(label) when is_binary(label) do
    case label |> String.trim() |> String.slice(0, @label_chars) do
      "" -> nil
      cut -> cut
    end
  end

  defp session_label(_none), do: nil

  # A work run's task, activity and queue space (kumbukumbu#136): the
  # work loop's, given when it opens the run's conversation.
  defp work("work", %{task: task} = w) when is_integer(task),
    do: %{
      "task" => task,
      "act" => Map.get(w, :act),
      "space" => Map.get(w, :space),
      "space_name" => Map.get(w, :space_name)
    }

  defp work(_kind, _none), do: nil

  # `fields`: `private`, `label` and `work`, each absent when not given.
  defp dispatch_open(resident_id, key, kind, adapter, participants, actor, fields \\ []) do
    command = %Commands.OpenSession{
      actor: actor,
      at: Clock.now(),
      id: stream(resident_id, key),
      resident_id: resident_id,
      session_key: key,
      kind: kind,
      adapter: adapter,
      participants: participants,
      private: Keyword.get(fields, :private, false),
      domain: nil,
      label: Keyword.get(fields, :label),
      work: Keyword.get(fields, :work)
    }

    with {:ok, _} <- Conversation.dispatch_sited(command), do: :ok
  end

  defp wire_message(%{role: role, content: content} = m) when is_binary(content) do
    actor = Map.get(m, :actor) || Actor.platform()
    sent_at = Map.get(m, :sent_at) || Clock.now()

    %{
      role: Atom.to_string(role),
      content: content,
      sent_at: DateTime.to_iso8601(sent_at),
      hash: hash(content),
      actor: %{kind: Atom.to_string(actor.kind), id: actor.id, model: actor.model},
      refusal: Map.get(m, :refusal, false) == true,
      # An instant the source did not carry, placed after the one before
      # it so the order holds (kumbukumbu#50): shown as unknown, never as
      # a clock reading.
      instant_inferred: Map.get(m, :instant_inferred, false) == true
    }
  end
end
