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

  alias Oneiroi.Kumbukumbu.Commands
  alias Oneiroi.Kumbukumbu.Error
  alias Oneiroi.Kumbukumbu.Events
  alias Oneiroi.Kumbukumbu.Kinds

  defstruct [
    :id,
    :session_key,
    :kind,
    state: :absent,
    turns: MapSet.new(),
    started: MapSet.new(),
    failures: %{},
    compacted_through: 0,
    # Submitted refs (kumbukumbu#47): claimed, ref => instant, until
    # captured; captured refs are held so a late retry stays a duplicate.
    claims: %{},
    captured: MapSet.new()
  ]

  # `encounter`: a succession's encounter, each side's own thread
  # (janus#19), private as to its words as free time is. `packet`: her
  # turn to write her sealed handoff packet (janus#44), private too.
  # `judging`: a judge's turns to judge a succession's runs (janus#59),
  # sealed as the packet's are.
  @kinds ~w(main free_time round work housekeeping hands adapter encounter packet judging)
  # The kind of an adapter's session (kumbukumbu#40), by the rule in
  # `Kinds`, which the upcaster reads too.
  @adapter "adapter"
  # A session carried from another platform by an import (kumbukumbu
  # #37): accepted here, opened only through `open_imported/4`, never by
  # a client, and read by no nightly pass, because it was judged where
  # it was said.
  @imported "imported"
  # A domain is a slug a party names (P23-R1, kumbukumbu#72): a part of
  # someone's life, the common room when nil. Its person is whose life:
  # an account or a resident, by id.
  @domain ~r/\A[a-z][a-z0-9-]{1,31}\z/
  @person ~r/\A(account|resident):[0-9a-fA-F-]{36}\z/

  @doc "The session kinds a conversation may be; regression sessions are never captured (spec §6.4)."
  @spec kinds() :: [String.t()]
  def kinds, do: @kinds

  @doc "The kind of a session an import carried from another platform."
  @spec imported() :: String.t()
  def imported, do: @imported

  @doc "The kind of a session another runtime's adapter opened (kumbukumbu#40)."
  @spec adapter() :: String.t()
  def adapter, do: @adapter

  @doc "The adapter name the platform's own loop opens its sessions under."
  @spec platform() :: String.t()
  defdelegate platform, to: Kinds

  # What a runtime is called where a person reads it; a runtime not
  # named here is called by its adapter's name.
  @runtime_names %{"claude-code" => "Claude Code", "openclaw" => "OpenClaw"}

  @doc "What a runtime is called where it is read: `Claude Code` for `claude-code`, else the adapter's own name."
  @spec runtime_name(String.t() | nil, String.t() | nil) :: String.t() | nil
  def runtime_name(runtime, adapter), do: Map.get(@runtime_names, runtime) || adapter

  @doc """
  What a conversation is called where a person, or another conversation,
  reads it (kumbukumbu#40): `Oneiroi chat` for the main session, an
  adapter's by its runtime and folder (`Claude Code · Oneiroi`). One rule
  for the conversation list and for addressing a house letter (#44).
  """
  @spec title(map()) :: String.t()
  def title(%{kind: "main"}), do: "Oneiroi chat"
  def title(%{kind: "free_time"}), do: "Free time"
  def title(%{kind: "round"}), do: "A round"
  # A work run's conversation is titled for its task (kumbukumbu#136),
  # and a succession workspace's task carries its space, so a house #27
  # and two workspaces' #27 are three titles. One opened before runs
  # named their task is `Work`, as it always was.
  def title(%{kind: "work", task: task} = s) when is_integer(task) do
    case Map.get(s, :space_name) do
      name when is_binary(name) and name != "" -> "Work · #{name} · ##{task}"
      _house -> "Work · ##{task}"
    end
  end

  def title(%{kind: "work"}), do: "Work"
  def title(%{kind: "housekeeping"}), do: "Housekeeping"
  def title(%{kind: "hands"}), do: "Hands"
  def title(%{kind: "encounter"}), do: "The encounter"
  def title(%{kind: "packet"}), do: "The handoff packet"
  def title(%{kind: "judging"}), do: "Judging a succession"
  def title(%{kind: "imported", adapter: adapter}), do: "Imported from #{adapter}"

  def title(%{kind: "adapter"} = s) do
    runtime = runtime_name(s.runtime, s.adapter)
    if s.label, do: "#{runtime} · #{s.label}", else: runtime
  end

  def title(%{kind: kind}), do: kind

  @doc """
  Whether the witness may write in a session of `kind` (kumbukumbu
  #40): not in an adapter's, whose runtime holds the conversation and
  where the witness replies, nor in an import's, which was said
  elsewhere and is kept as it was.
  """
  @spec writable?(String.t()) :: boolean()
  def writable?(kind), do: kind not in [@adapter, @imported]

  @doc "The kind a session opened as `kind` through `adapter` is (kumbukumbu#40): `Kinds.kind_for/2`."
  @spec kind_for(String.t() | nil, String.t() | nil) :: String.t() | nil
  defdelegate kind_for(kind, adapter), to: Kinds

  # ---- execute ----

  def execute(%__MODULE__{state: :absent}, %Commands.OpenSession{} = c) do
    c = %{c | kind: kind_for(c.kind, c.adapter)}

    cond do
      c.kind not in [@imported | @kinds] ->
        {:error,
         Error.new(:kumbukumbu_kind_invalid, :kumbukumbu_conversation_open_kind_invalid,
           kind: c.kind,
           kinds: @kinds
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

  def execute(%__MODULE__{started: started}, %Commands.StartTurn{} = c) do
    if MapSet.member?(started, c.turn_ref),
      do: [],
      else: %Events.TurnStarted{
        actor: c.actor,
        at: c.at,
        id: c.id,
        resident_id: c.resident_id,
        session_key: c.session_key,
        turn_ref: c.turn_ref
      }
  end

  def execute(%__MODULE__{turns: turns}, %Commands.CaptureTurn{} = c) do
    cond do
      c.messages == [] ->
        {:error,
         Error.new(:kumbukumbu_empty_turn, :kumbukumbu_conversation_capture_empty,
           turn_ref: c.turn_ref
         )}

      MapSet.member?(turns, turn_key(c.started_at, c.messages)) ->
        []

      true ->
        %Events.TurnCaptured{
          actor: c.actor,
          at: c.at,
          id: c.id,
          resident_id: c.resident_id,
          session_key: c.session_key,
          turn_ref: c.turn_ref,
          started_at: c.started_at,
          messages: c.messages,
          sealed: c.sealed
        }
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

  def execute(%__MODULE__{}, %Commands.RecordContext{} = c) do
    %Events.ContextAssembled{
      actor: c.actor,
      at: c.at,
      id: c.id,
      resident_id: c.resident_id,
      session_key: c.session_key,
      turn_ref: c.turn_ref,
      injections: c.injections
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

  def execute(%__MODULE__{}, %Commands.RecordRetrieval{uses: []}), do: []

  def execute(%__MODULE__{}, %Commands.RecordRetrieval{} = c) do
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
      outputs: c.outputs || [],
      feedback: c.feedback
    }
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
      reason: c.reason
    }
  end

  def execute(%__MODULE__{failures: failures}, %Commands.ResolveCaptureFailure{} = c) do
    cond do
      not Map.has_key?(failures, c.turn_ref) ->
        {:error,
         Error.new(:kumbukumbu_no_such_failure, :kumbukumbu_conversation_resolve_failure_absent,
           turn_ref: c.turn_ref
         )}

      c.how not in ["retried", "marked_lost"] ->
        {:error,
         Error.new(:kumbukumbu_how_invalid, :kumbukumbu_conversation_resolve_how_invalid,
           turn_ref: c.turn_ref
         )}

      true ->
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

  def apply(%__MODULE__{} = s, %Events.SessionOpened{} = e),
    do: %{s | id: e.id, session_key: e.session_key, kind: e.kind, state: :open}

  def apply(%__MODULE__{} = s, %Events.TurnStarted{} = e),
    do: %{s | started: MapSet.put(s.started, e.turn_ref)}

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
  def apply(%__MODULE__{} = s, %Events.RetrievalRecorded{}), do: s

  def apply(%__MODULE__{} = s, %Events.Compacted{} = e),
    do: %{s | compacted_through: e.through_sequence}

  def apply(%__MODULE__{} = s, %Events.CaptureFailed{} = e),
    do: %{s | failures: Map.put(s.failures, e.turn_ref, e.reason)}

  def apply(%__MODULE__{} = s, %Events.CaptureFailureResolved{} = e),
    do: %{s | failures: Map.delete(s.failures, e.turn_ref)}

  def apply(%__MODULE__{} = s, %Events.SessionShared{}), do: s
  def apply(%__MODULE__{} = s, %Events.MessageDomainTagged{}), do: s
  def apply(%__MODULE__{} = s, %Events.MessageThreaded{}), do: s
  def apply(%__MODULE__{} = s, %Events.SessionMadePrivate{}), do: s

  @doc "The idempotency key of a turn: when it started and the hash of its messages' hashes, in order."
  @spec turn_key(DateTime.t(), [map()]) :: {String.t(), String.t()}
  def turn_key(%DateTime{} = started_at, messages) do
    joined = Enum.map_join(messages, "\n", &(Map.get(&1, :hash) || Map.get(&1, "hash") || ""))

    {DateTime.to_iso8601(started_at),
     :crypto.hash(:sha256, joined) |> Base.encode16(case: :lower)}
  end
end
