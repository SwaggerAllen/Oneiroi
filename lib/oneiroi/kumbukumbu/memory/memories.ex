defmodule Oneiroi.Kumbukumbu.Memory.Memories do
  @moduledoc """
  Memory's service functions for bookmarks, tags and taggings (spec
  §6.3): the command edge, where numbers are minted, refs made and the
  parties' roles held, and the reads the Memory screen and the brain
  take.

  Who may do what is held here, not in a client. A bookmark's words are
  the resident's: only the resident's actor adds or extends one, or
  declines a proposal. The tag set is the witness's: only the witness's
  actor creates, approves, rejects or retires a tag. Either party pins,
  proposes a tag and applies an active one.

  Reads run under the resident's scope: a bookmark is the resident's row
  and the witness reads it as the resident's witness, which the route
  checks at the edge (`witnessed`), not a party to a conversation.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Nearest
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Coders
  alias Oneiroi.Kumbukumbu.Conversations
  alias Oneiroi.Kumbukumbu.ConversationStore
  alias Oneiroi.Kumbukumbu.Domains
  alias Oneiroi.Kumbukumbu.Edges
  alias Oneiroi.Kumbukumbu.Error

  require Logger
  alias Oneiroi.Kumbukumbu.Events.Memory, as: Events
  alias Oneiroi.Kumbukumbu.Letters
  alias Oneiroi.Kumbukumbu.MemoryStore
  alias Oneiroi.Kumbukumbu.MemoryStream
  alias Oneiroi.Kumbukumbu.MemoryStream.Commands, as: Commands
  alias Oneiroi.Kumbukumbu.Retrieval
  alias Oneiroi.Kumbukumbu.Retrieval.Index
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Kumbukumbu.Sessions
  alias Oneiroi.Kumbukumbu.Traversal
  alias Oneiroi.Ref
  alias Oneiroi.Ref.Kinds
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  # The four kinds of platform answer a late answer can be
  # (kumbukumbu#140): an allowlist, each recorded by its sender at write.
  @answer_kinds ~w(research oracle external digest)

  # Who answered, by the kind the answer records (kumbukumbu#165); every
  # other letter the platform writes from no conversation of its own is
  # from the platform. Distinct from every sender a read matches on (the
  # household's, her threads') and lowercase with the article, so no
  # conversation's title reads as one by accident.
  @answer_senders %{
    "oracle" => "the oracle",
    "research" => "the research reader",
    "external" => "the external reader",
    "digest" => "the digest"
  }
  @platform_sender "the platform"

  # ---- bookmarks ----

  @doc """
  The resident bookmarks a moment: `attrs` carry `session_key`,
  `anchor_ref` (the turn it was in), `line`, `summary`, `turns_back`
  (default 1) and, for a witness's proposal accepted, `proposal_ref`.
  `anchor_at` may be given for a turn still in flight; otherwise it is
  the captured turn's first instant. Returns the bookmark's number, or
  with `rewrites: true` `%{number, rewrites}`: each short form the line
  and summary stored canonical (brain#180).
  """
  @spec add_bookmark(String.t(), map(), Actor.t(), keyword()) ::
          {:ok, pos_integer() | map()} | {:error, term()}
  def add_bookmark(resident_id, attrs, %Actor{} = actor, opts \\ []) when is_map(attrs) do
    # Each citation new in the line or summary resolves for its writer,
    # or nothing is written (seshat#148, through the records port).
    with :ok <- resident_only(actor),
         {:ok, attrs, rewrites} <- citations(actor, attrs, [:line, :summary]),
         {:ok, anchor_at} <- anchor_at(resident_id, attrs),
         {:ok, number} <- Oneiroi.AgathosDaimon.mint_id(resident_id, "bookmark", actor) do
      command = %Commands.AddBookmark{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        number: number,
        session_key: attrs[:session_key],
        anchor_ref: attrs[:anchor_ref],
        anchor_at: anchor_at,
        turns_back: attrs[:turns_back] || 1,
        line: attrs[:line],
        summary: attrs[:summary],
        proposal_ref: attrs[:proposal_ref],
        register: attrs[:register],
        authored_citations: authored_citations(resident_id, attrs, opts)
      }

      with {:ok, _} <- MemoryStream.dispatch_sited(command) do
        # The bookmark holds its citations as a record nobody edits
        # (seshat#145), bound at its writing.
        :ok =
          records().record_citations(
            resident_id,
            "bookmark",
            to_string(number),
            Enum.join(Enum.filter([attrs[:line], attrs[:summary]], &is_binary/1), "\n"),
            command.at
          )

        added(number, rewrites, opts)
      end
    end
  end

  # Her occurrences bound for following where she could open each target
  # in the writing context (seshat#173): a bookmark through its own door,
  # any other record common recall admits by recall's own admission in
  # that context's room (kumbukumbu#180), which needs the record to exist.
  defp authored_citations(resident_id, attrs, opts) do
    key = Keyword.get(opts, :writer_session_key, attrs[:session_key])

    Edges.bookmark_citations_authored(resident_id, attrs, key, fn targets ->
      admitted = Enum.filter(targets, &admitted_record?/1)

      metas =
        for {target, meta} <- Retrieval.common_recall_metadata_many(resident_id, admitted),
            is_map(meta),
            into: %{},
            do: {target, meta}

      Retrieval.common_recall_permitted_keys(
        resident_id,
        metas,
        Domains.rooms_current(resident_id, key)
      )
    end)
  end

  defp admitted_record?(target) do
    case String.split(target, "/", parts: 2) do
      [kind, id] when id != "" -> Retrieval.common_recall_admits_kind?(kind)
      _other -> false
    end
  end

  # The answer: the number, or with `rewrites: true` the number and each
  # short form stored canonical (brain#180).
  defp added(number, rewrites, opts),
    do:
      if(opts[:rewrites] == true,
        do: {:ok, %{number: number, rewrites: rewrites}},
        else: {:ok, number}
      )

  @doc "Revokes or restores an authored occurrence in the resident's own bookmark."
  def change_bookmark_citation(id, number, selector, revoked, note, %Actor{} = actor) do
    with %Actor{kind: :resident, id: ^id} <- actor,
         true <- is_integer(number) and number > 0,
         {:ok, selection} <- Edges.bookmark_citations_selector(id, selector),
         true <- valid_citation_note?(revoked, note) do
      command = %Commands.ChangeBookmarkCitation{
        actor: actor,
        at: Clock.now(),
        id: id,
        number: number,
        selector: selection,
        revoked: revoked,
        note: if(is_binary(note), do: String.trim(note))
      }

      with {:ok, _} <- MemoryStream.dispatch_sited(command), do: :ok
    else
      _ ->
        {:error,
         Error.new(:kumbukumbu_citation_control_refused, :kumbukumbu_memories_citation_control)}
    end
  end

  defp valid_citation_note?(false, nil), do: true

  defp valid_citation_note?(revoked, note) when is_boolean(revoked) and is_binary(note),
    do: String.trim(note) != ""

  defp valid_citation_note?(_revoked, _note), do: false

  def extend_bookmark(resident_id, number, turns_back, %Actor{} = actor) do
    with :ok <- resident_only(actor) do
      command = %Commands.ExtendBookmark{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        number: number,
        turns_back: turns_back
      }

      with {:ok, _} <- MemoryStream.dispatch_sited(command), do: :ok
    end
  end

  def pin_bookmark(resident_id, number, attrs, %Actor{} = actor) when is_map(attrs) do
    command = %Commands.PinBookmark{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      number: number,
      evidences: Map.get(attrs, :evidences)
    }

    with {:ok, _} <- MemoryStream.dispatch_sited(command), do: :ok
  end

  def weigh_bookmark(resident_id, number, importance, status, %Actor{} = actor) do
    command = %Commands.WeighBookmark{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      number: number,
      importance: importance,
      status: status
    }

    with {:ok, _} <- MemoryStream.dispatch_sited(command), do: :ok
  end

  def record_citations(resident_id, sources, %Actor{} = actor) when is_map(sources) do
    command = %Commands.RecordCitations{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      sources: sources
    }

    with {:ok, _} <- MemoryStream.dispatch_sited(command), do: :ok
  end

  def shown(resident_id, label),
    do: Scope.resident(resident_id, fn -> ConversationStore.shown(label) end)

  def max_bookmark_number(resident_id),
    do: Scope.resident(resident_id, fn -> MemoryStore.max_bookmark_number(resident_id) end)

  def timeline_bookmarks(resident_id, since, max),
    do:
      Scope.resident(resident_id, fn ->
        MemoryStore.timeline_bookmarks(resident_id, since, max)
      end)

  def unpin_bookmark(resident_id, number, %Actor{} = actor) do
    command = %Commands.UnpinBookmark{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      number: number
    }

    with {:ok, _} <- MemoryStream.dispatch_sited(command), do: :ok
  end

  @doc "The witness proposes a bookmark with a suggested line and a note; returns the proposal's ref."
  def propose_bookmark(resident_id, session_key, anchor_ref, line, note, %Actor{} = actor) do
    with :ok <- witness_only(actor),
         {:ok, _at} <- anchor_at(resident_id, %{session_key: session_key, anchor_ref: anchor_ref}) do
      ref = 9 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

      command = %Commands.ProposeBookmark{
        actor: actor,
        at: Clock.now(),
        note: note,
        id: resident_id,
        ref: ref,
        session_key: session_key,
        anchor_ref: anchor_ref,
        line: line
      }

      with {:ok, _} <- MemoryStream.dispatch_sited(command), do: {:ok, ref}
    end
  end

  def decline_proposal(resident_id, ref, note, %Actor{} = actor) do
    with :ok <- resident_only(actor) do
      command = %Commands.DeclineBookmarkProposal{
        actor: actor,
        at: Clock.now(),
        note: note,
        id: resident_id,
        ref: ref
      }

      with {:ok, _} <- MemoryStream.dispatch_sited(command), do: :ok
    end
  end

  # ---- revisions (F13) ----

  @doc "Revises a memory: a fact by either party applies, a stance by the resident applies; a stance by the witness, or his fact on her bookmark (kumbukumbu#147), is proposed; returns the number and whether it holds."
  def revise(resident_id, attrs, %Actor{} = actor) when is_map(attrs) do
    command = %Commands.Revise{
      actor: actor,
      at: Clock.now(),
      note: attrs[:note],
      id: resident_id,
      target_kind: attrs[:target_kind],
      target_id: attrs[:target_id],
      kind: attrs[:kind],
      text: attrs[:text]
    }

    case MemoryStream.dispatch_sited(command) do
      {:ok, [%Events.RevisionApplied{number: n}]} -> {:ok, %{number: n, state: "applied"}}
      {:ok, [%Events.RevisionProposed{number: n}]} -> {:ok, %{number: n, state: "proposed"}}
      other -> other
    end
  end

  @doc "The resident accepts a proposed revision, with a note; it holds."
  def accept_revision(resident_id, number, note, %Actor{} = actor) do
    with :ok <- resident_only(actor) do
      command = %Commands.AcceptRevision{
        actor: actor,
        at: Clock.now(),
        note: note,
        id: resident_id,
        number: number
      }

      with {:ok, _} <- MemoryStream.dispatch_sited(command), do: :ok
    end
  end

  @doc "The resident declines a proposed revision, with a note."
  def decline_revision(resident_id, number, note, %Actor{} = actor) do
    with :ok <- resident_only(actor) do
      command = %Commands.DeclineRevision{
        actor: actor,
        at: Clock.now(),
        note: note,
        id: resident_id,
        number: number
      }

      with {:ok, _} <- MemoryStream.dispatch_sited(command), do: :ok
    end
  end

  @doc "Every revision, newest first."
  def revisions(resident_id), do: Scope.resident(resident_id, fn -> MemoryStore.revisions() end)

  @doc "The revisions on one target, applied and proposed, in order."
  def revisions_of(resident_id, kind, target_id),
    do:
      Scope.resident(resident_id, fn -> MemoryStore.revisions_of(kind, to_string(target_id)) end)

  # ---- tags ----

  def propose_tag(resident_id, slug, note, %Actor{} = actor) do
    command = %Commands.ProposeTag{
      actor: actor,
      at: Clock.now(),
      note: note,
      id: resident_id,
      slug: slug
    }

    with {:ok, _} <- MemoryStream.dispatch_sited(command), do: :ok
  end

  def approve_tag(resident_id, slug, note, %Actor{} = actor),
    do: decide_tag(Commands.ApproveTag, [note: note], resident_id, slug, actor)

  def reject_tag(resident_id, slug, note, %Actor{} = actor),
    do: decide_tag(Commands.RejectTag, [note: note], resident_id, slug, actor)

  def create_tag(resident_id, slug, %Actor{} = actor),
    do: decide_tag(Commands.CreateTag, [], resident_id, slug, actor)

  def retire_tag(resident_id, slug, %Actor{} = actor),
    do: decide_tag(Commands.RetireTag, [], resident_id, slug, actor)

  @doc "Applies an active tag to a target: a bookmark's number, a session key or a turn ref."
  def apply_tag(resident_id, slug, kind, target_id, %Actor{} = actor) do
    with :ok <- target_ok(resident_id, kind, target_id) do
      command = %Commands.ApplyTag{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        slug: slug,
        target_kind: kind,
        target_id: to_string(target_id)
      }

      with {:ok, _} <- MemoryStream.dispatch_sited(command), do: :ok
    end
  end

  def remove_tagging(resident_id, slug, kind, target_id, %Actor{} = actor) do
    command = %Commands.RemoveTagging{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      slug: slug,
      target_kind: kind,
      target_id: to_string(target_id)
    }

    with {:ok, _} <- MemoryStream.dispatch_sited(command), do: :ok
  end

  # ---- reads ----

  @doc "The resident's bookmarks, newest first, each with its closed-set tags and then the tree's (spec §6.17, P39), through the tree port."
  def bookmarks(resident_id),
    do: tree_tags(resident_id, Scope.resident(resident_id, fn -> MemoryStore.bookmarks() end))

  @doc "A page of the resident's bookmarks (kumbukumbu#57): newest first below `before`, in `[from, to)`, with their tags, and whether more remain."
  def bookmarks_page(resident_id, before, limit, from, to) do
    {rows, more} =
      Scope.resident(resident_id, fn -> MemoryStore.bookmarks_page(before, limit, from, to) end)

    {tree_tags(resident_id, rows), more}
  end

  @doc "One bookmark with the messages of its span: the anchor turn and the `turns_back - 1` before it."
  @spec bookmark(String.t(), pos_integer()) :: {:ok, map(), [map()]} | {:error, Error.t()}
  def bookmark(resident_id, number) do
    read =
      Scope.resident(resident_id, fn ->
        case MemoryStore.bookmark(number) do
          nil ->
            {:error,
             Error.new(:kumbukumbu_no_such_bookmark, :kumbukumbu_memories_bookmark_absent,
               number: number
             )}

          b ->
            {:ok, b, span(b)}
        end
      end)

    with {:ok, b, span} <- read, do: {:ok, hd(tree_tags(resident_id, [b])), span}
  end

  # The tree's tags (`soul/3`, `habit/2`, `seed/1`) after the closed
  # set's, through the port, so the resident's own tree is a vocabulary
  # beside the witness's labels (spec §6.17, P39). Outside the store's
  # scope: the port's implementation takes its own.
  defp tree_tags(_resident_id, []), do: []

  defp tree_tags(resident_id, rows) do
    ids = Enum.map(rows, &Integer.to_string(&1.number))
    tree = Config.fetch!(:kumbukumbu, :tree).tags_of(resident_id, "bookmark", ids)
    Enum.map(rows, &%{&1 | tags: &1.tags ++ Map.get(tree, Integer.to_string(&1.number), [])})
  end

  def proposals(resident_id),
    do: Scope.resident(resident_id, fn -> MemoryStore.open_proposals() end)

  # Which proposals a read asks for (kumbukumbu#63): the open ones, the
  # ones she has answered, or both.
  @proposal_states %{
    open: ~w(open),
    answered: ~w(accepted declined),
    all: ~w(open accepted declined)
  }

  @doc "The bookmark proposals `which` names (`:open`, `:answered`, `:all`), oldest first (kumbukumbu#63)."
  def proposals(resident_id, which) when is_map_key(@proposal_states, which),
    do: Scope.resident(resident_id, fn -> MemoryStore.proposals_in(@proposal_states[which]) end)

  # ---- the witness's reads of her bookmarks (kumbukumbu#62) ----

  @doc """
  The keys of her private sessions she has not shared (kumbukumbu#28):
  a bookmark made in one is that session's words too, so every read of
  a bookmark the witness takes withholds its words while the session is
  locked.
  """
  @spec locked_sessions(String.t()) :: MapSet.t(String.t())
  def locked_sessions(resident_id),
    do: Scope.resident(resident_id, fn -> MapSet.new(ConversationStore.locked_keys()) end)

  @doc """
  Bookmark rows as the witness may read them (kumbukumbu#62): one made in
  a locked session is marked `private: true` and its words withheld (the
  line, the summary, the register and the timeline status, nil); its
  number, moment, span length, pin, weight, tags and the
  session and turn it links to stay.
  """
  @spec for_witness(String.t(), [MemoryStore.Bookmark.t()]) :: [MemoryStore.Bookmark.t()]
  def for_witness(_resident_id, []), do: []

  def for_witness(resident_id, rows) do
    locked = locked_sessions(resident_id)
    Enum.map(rows, &censor(&1, locked))
  end

  defp censor(b, locked) do
    if MapSet.member?(locked, b.session_key),
      do: %{b | private: true, line: nil, summary: nil, register: nil, status: nil},
      else: b
  end

  @doc """
  The numbered bookmarks' identities for retrieval's metadata, in one
  scope: no words or tags, and `private: true` for one made in a locked
  session (kumbukumbu#62).
  """
  def bookmark_identities(_resident_id, []), do: []

  def bookmark_identities(resident_id, numbers) do
    Scope.resident(resident_id, fn ->
      locked = MapSet.new(ConversationStore.locked_keys())

      for b <- MemoryStore.bookmark_identities(Enum.uniq(numbers)),
          do: Map.put(b, :private, MapSet.member?(locked, b.session_key))
    end)
  end

  @doc "Every bookmark as the witness reads it (kumbukumbu#62)."
  def witness_bookmarks(resident_id), do: for_witness(resident_id, bookmarks(resident_id))

  @doc "A page of bookmarks as the witness reads it (kumbukumbu#57, #62)."
  def witness_bookmarks_page(resident_id, before, limit, from, to) do
    {rows, more} = bookmarks_page(resident_id, before, limit, from, to)
    {for_witness(resident_id, rows), more}
  end

  @doc "One bookmark as the witness reads it (kumbukumbu#62): a private one's span is withheld whole, an empty list."
  def witness_bookmark(resident_id, number) do
    with {:ok, b, span} <- bookmark(resident_id, number) do
      case for_witness(resident_id, [b]) do
        [%{private: true} = censored] -> {:ok, censored, []}
        # A sealed turn in the span is read as said, never what (kumbukumbu#95).
        [open] -> {:ok, open, Conversations.seen({:account, nil}, span)}
      end
    end
  end

  def tags(resident_id), do: Scope.resident(resident_id, fn -> MemoryStore.tags() end)

  def taggings(resident_id, kind, target_id),
    do: Scope.resident(resident_id, fn -> MemoryStore.taggings(kind, to_string(target_id)) end)

  def tagged(resident_id, slug),
    do: Scope.resident(resident_id, fn -> MemoryStore.tagged(slug) end)

  @doc """
  The madeleine for a turn's words: the vectors refreshed (embedding what
  changed), then one adjacent, unheard bookmark or nil; strictly within
  the current domain of `session_key` when given (P23-R1 §2: the most
  uninvited surface never crosses a line). `refresh: false` reads the
  vectors as they stand and `purpose:` bills the query elsewhere than
  `embeddings`: a regression trial's turn passes both (eunomia#10).
  """
  def madeleine(resident_id, text, %Actor{} = actor, session_key \\ nil, opts \\ []) do
    if Keyword.get(opts, :refresh, true), do: _ = Retrieval.madeleine_refresh(resident_id, actor)

    Retrieval.madeleine_recall(
      resident_id,
      text,
      actor,
      in_domain(resident_id, session_key),
      Keyword.get(opts, :purpose, :embeddings)
    )
  end

  @doc "The turn's words embedded once, after refreshing the bookmarks' vectors (kumbukumbu#46)."
  def memory_query(resident_id, text, %Actor{} = actor, opts \\ []) do
    if Keyword.get(opts, :refresh, true), do: _ = Retrieval.madeleine_refresh(resident_id, actor)

    purpose = Keyword.get(opts, :purpose, :embeddings)
    ledger = Keyword.get(opts, :ledger) || resident_id

    if opts[:paragraphs] do
      Retrieval.madeleine_opening(resident_id, text, actor, purpose, ledger)
    else
      Retrieval.madeleine_query(
        resident_id,
        text,
        actor,
        purpose,
        ledger,
        Keyword.get(opts, :additional, false)
      )
    end
  end

  @doc "The madeleine for a vector already embedded, within the current domain of `session_key`, past what the index returned."
  def madeleine_near(resident_id, vector, session_key, exclude \\ [])

  def madeleine_near(_resident_id, nil, _session_key, _exclude), do: nil

  def madeleine_near(resident_id, vector, session_key, exclude),
    do:
      Retrieval.madeleine_recall_near(
        resident_id,
        vector,
        in_domain(resident_id, session_key),
        exclude
      )

  # Which of the bookmarks the madeleine read a turn in the current domain
  # of `session_key` may be put in front of (kumbukumbu#72), each's domain
  # read for those alone (kumbukumbu/retrieval#7); nil, with no session,
  # for every one.
  defp in_domain(_resident_id, nil), do: nil

  defp in_domain(resident_id, session_key) do
    current = Domains.rooms_current(resident_id, session_key)

    fn rows ->
      resident_id
      |> Domains.rooms_attach(rows)
      |> Enum.filter(&Domains.rooms_in_domain?(&1.domain_key, current))
    end
  end

  @doc """
  Every bookmark with its domain (`Domains.rooms_attach/2`): the one its anchor
  turn carries. No turn reads it (kumbukumbu/retrieval#7); the Memory
  screen's count does.
  """
  @spec with_domains(String.t()) :: [map()]
  def with_domains(resident_id), do: Domains.rooms_attach(resident_id, bookmarks(resident_id))

  @doc "Her pinned bookmarks' numbers, newest first, read alone (kumbukumbu/retrieval#7)."
  def pinned_numbers(resident_id),
    do: Scope.resident(resident_id, fn -> MemoryStore.pinned_numbers() end)

  # The pinned bookmarks alone, as `with_domains/1` gives each: with no
  # turn's rows to hand (the context's prefix), every bookmark's tags and
  # anchor domain were read to keep the few pinned (kumbukumbu#243).
  defp pinned_with_domains(resident_id) do
    rows =
      tree_tags(
        resident_id,
        Scope.resident(resident_id, fn -> MemoryStore.pinned_bookmarks() end)
      )

    Domains.rooms_attach(resident_id, rows)
  end

  # The current domain of `session_key` and the bookmarks split by it:
  # those that may be put in front of a turn there, and the others.
  defp split(resident_id, session_key, bookmarks) do
    current = Domains.rooms_current(resident_id, session_key)

    {in_domain, other} =
      Enum.split_with(bookmarks, &Domains.rooms_in_domain?(&1.domain_key, current))

    {current, in_domain, other}
  end

  # The doors (P23-R1 §2): another domain's bookmarks that ranked in,
  # named by number and domain and never shown (walls, which closed some,
  # are retired: agathos-daimon#58). The near-miss row records the door
  # for the audit; the index text tells her.
  defp doors(_resident_id, _current, ranked_in), do: ranked_in

  defp door_misses(doors),
    do:
      Enum.map(doors, fn b ->
        door = Domains.rooms_door("bookmark", b.number, b.domain_key)
        %{number: b.number, line: door, reason: door}
      end)

  # The doors' line under the index (P23-R1 §2): numbers and domains,
  # never words; nothing when there is none.
  def append_doors(built, rows, numbers) do
    by_number = Map.new(rows, &{&1.number, &1})
    with_doors(built, Enum.map(numbers, &Map.fetch!(by_number, &1)))
  end

  defp with_doors(built, []), do: Map.put(built, :doors, [])

  defp with_doors(built, doors) do
    line =
      "Nearby in another domain: " <>
        Enum.map_join(doors, ", ", &"##{&1.number} (#{Domains.rooms_name(&1.domain_key)})") <>
        ". bookmark (action: open, number) opens one if you want it."

    text = if built.text == "", do: line, else: built.text <> "\n" <> line

    %{
      built
      | text: text,
        tokens: Retrieval.index_tokens(text),
        near_misses:
          if(Map.has_key?(built, :common),
            do: built.near_misses,
            else: built.near_misses ++ door_misses(doors)
          )
    }
    |> Map.put(:doors, Enum.map(doors, & &1.number))
  end

  @doc "The index the brain is shown this turn, under `KUMBUKUMBU_INDEX_TOKENS`, over every bookmark."
  @spec index(String.t()) :: Index.built()
  def index(resident_id) do
    budget = Config.fetch!(:kumbukumbu, :index_tokens)

    resident_id
    |> bookmarks()
    |> Retrieval.index_build(budget, AgathosDaimon.local_zone(resident_id))
  end

  @doc """
  The index in the current domain of `session_key` (P23-R1, kumbukumbu
  #72): built over the bookmarks of that domain and the common room's,
  and a bookmark of another domain that would have ranked in is named
  as a door, by its number and domain, under the index and among the
  near-misses. A `session_key` no session has, nil included, is the
  common room. Read as `recency_index/3` reads it (kumbukumbu/retrieval#7).
  """
  @spec index(String.t(), String.t() | nil) :: Index.built()
  def index(resident_id, session_key) do
    # The pins are in the stable prefix (`pins/2`, kumbukumbu#45): they
    # are decisions, not measurements, and are never ranked here.
    current = Domains.rooms_current(resident_id, session_key)
    base = MemoryStore.bookmarks_recall(resident_id, [])

    recency_index(
      resident_id,
      RetrievalStore.bookmarks_of_room(base, current),
      RetrievalStore.bookmarks_beside_room(base, current)
    )
  end

  @doc """
  The index by weight and recency (kumbukumbu#20) over the bookmarks
  `ranked` answers, with the doors among those `beside` answers
  (`held`, another domain's), each a query the caller admits
  (kumbukumbu/retrieval#7): the first `KUMBUKUMBU_RECENCY_CONSIDERED`
  of each by weight, then newest, are read and the index is built from
  them, the room's count read apart, so it says how many it left out and
  its near-misses are the considered it did not take.
  """
  def recency_index(resident_id, ranked, beside) do
    budget = Config.fetch!(:kumbukumbu, :index_tokens)
    considered = Config.fetch!(:kumbukumbu, :recency_considered)
    zone = AgathosDaimon.local_zone(resident_id)

    # Bounded (kumbukumbu/retrieval#9): past the timeout the index is
    # built from nothing and the turn goes on.
    {count, top, around} =
      Scope.resident(resident_id, fn ->
        RetrievalStore.recall_bounded(
          fn ->
            {RetrievalStore.recall_count(ranked), RetrievalStore.recall_top(ranked, considered),
             RetrievalStore.recall_top(beside, considered)}
          end,
          {0, [], []},
          "the index by recency's bookmark read"
        )
      end)

    held = for %{number: n, held: true} <- around, do: n
    open = Enum.map(top ++ around, & &1.number) -- held

    books =
      (rows(resident_id, Enum.uniq(open)) ++ numbered(resident_id, held))
      |> Map.new(&{&1.number, &1})

    built = Retrieval.index_build(Enum.map(top, &books[&1.number]), budget, zone, total: count)

    would =
      around
      |> Enum.map(&books[&1.number])
      |> Retrieval.index_build(budget, zone)
      |> Map.fetch!(:included)

    with_doors(built, for(n <- would, n in held, do: books[n]))
  end

  @doc """
  The index by recency of a recall turn with no vector (kumbukumbu#20),
  over her bookmarks `admission` admits in its room, and the doors
  beside them, admitted in the queries that read them
  (kumbukumbu/retrieval#5, #7).
  """
  def recall_recency_index(resident_id, admission) do
    base = MemoryStore.bookmarks_recall(resident_id, admission.locked)

    resident_id
    |> recency_index(
      RetrievalStore.recall_bookmarks_in_room(base, admission, admission.room),
      RetrievalStore.recall_bookmark_doors(base, admission, admission.room)
    )
    |> unranked()
  end

  # An index by recency as the ranked index answers it: nothing seeded,
  # considered, drawn or scored.
  defp unranked(index),
    do:
      Map.merge(index, %{
        seeds: [],
        explored: [],
        considered: nil,
        exploration: "",
        scores: %{},
        paths: %{}
      })

  @doc """
  The ranked index (kumbukumbu#46): the bookmarks nearest `vector` in
  the current domain, ranked with the learned edges out of the seed, a fifth of
  the lines drawn at random from outside the ranked set, sampled in the
  query by `seed` (a fresh one when nil); or, with no vector (blank
  words, nothing embedded, the provider down, a preview), the index by
  recency as before. The built index carries `seeds` and `explored`
  beside the usual fields, so the turn records what it considered,
  returned and drew. Its bookmarks are never read whole
  (kumbukumbu/retrieval#7).
  """
  @spec ranked_index(
          String.t(),
          String.t() | nil,
          [float()] | nil,
          map() | atom() | nil,
          atom(),
          String.t() | nil
        ) :: map()
  def ranked_index(resident_id, session_key, vector, audience \\ nil, mode \\ nil, seed \\ nil)

  def ranked_index(resident_id, session_key, nil, _audience, _mode, _seed),
    do: resident_id |> index(session_key) |> unranked()

  def ranked_index(id, key, vector, audience, mode, seed),
    do:
      common_index(
        id,
        key,
        vector,
        {audience, mode},
        seed || Base.encode16(:crypto.strong_rand_bytes(8))
      )

  def face_matches(id, room, vector, audience, mode, numbers) do
    floor = Config.fetch!(:kumbukumbu, :report_face_similarity)

    if vector && own_context?(audience) && is_number(floor),
      do: records().bookmark_faces(id, room, vector, floor, mode, numbers),
      else: []
  end

  @doc """
  `face_matches/6` for each of a turn's paragraph vectors, the filings
  read once for all of them where the owner reads them so.
  """
  def face_matches_many(id, room, vectors, audience, mode, numbers) do
    floor = Config.fetch!(:kumbukumbu, :report_face_similarity)
    owner = records()

    cond do
      not (own_context?(audience) and is_number(floor)) ->
        Enum.map(vectors, fn _ -> [] end)

      Code.ensure_loaded?(owner) and function_exported?(owner, :bookmark_faces_many, 6) ->
        owner.bookmark_faces_many(id, room, vectors, floor, mode, numbers)

      true ->
        Enum.map(vectors, &face_matches(id, room, &1, audience, mode, numbers))
    end
  end

  # The standalone ranked index (kumbukumbu#46), its bookmarks read as
  # the room's by their domain in the queries that read them, never whole
  # (kumbukumbu/retrieval#7); recall's is `recall_index/5`.
  defp common_index(resident_id, session_key, vector, {audience, mode}, seed) do
    current = Domains.rooms_current(resident_id, session_key)
    base = MemoryStore.bookmarks_recall(resident_id, [])
    ranked_set = RetrievalStore.bookmarks_of_room(base, current)
    doors_set = RetrievalStore.bookmarks_beside_room(base, current)
    model = Config.fetch!(:kumbukumbu, :embedding_model)
    considered = Config.fetch!(:kumbukumbu, :index_considered)
    lines = Config.fetch!(:kumbukumbu, :index_lines)
    explore = Config.fetch!(:kumbukumbu, :explore_lines)
    faces = face_matches(resident_id, current, vector, audience, mode, nil)

    {in_room, near, approached, admitted_faces, drawn} =
      Scope.resident(resident_id, fn ->
        in_room = room_count(ranked_set)

        near =
          Nearest.bounded(
            fn ->
              RetrievalStore.bookmark_vectors_in(vector, ranked_set, model, considered, in_room)
            end,
            [],
            "the ranked index's bookmark read"
          )
          |> Enum.take(considered)

        # Another domain's bookmark that would have ranked in is a door
        # (P23-R1 §2): named, never shown.
        approached =
          Nearest.bounded(
            fn -> RetrievalStore.bookmark_vectors_in(vector, doors_set, model, lines, nil) end,
            [],
            "the ranked index's door read"
          )
          |> Enum.take(lines)
          |> Enum.filter(& &1.held)
          |> Enum.map(& &1.number)

        named = faces |> Enum.map(& &1.number) |> Enum.uniq()

        # The exploration's draw, sampled in the query by the turn's seed
        # (kumbukumbu/retrieval#7); what it returned is recorded on the
        # turn, so nothing replays it.
        drawn = drawn(ranked_set, seed, draws(lines, explore))

        {in_room, near, approached, faces_in(ranked_set, named), drawn}
      end)

    # A face may rank a return, never choose either end of the traversal.
    nearest_numbers = Enum.map(near, & &1.number)
    seeds = Enum.take(nearest_numbers, Config.fetch!(:kumbukumbu, :index_seeds))

    books =
      (rows(resident_id, Enum.uniq(nearest_numbers ++ admitted_faces ++ drawn) -- approached) ++
         numbered(resident_id, approached))
      |> Map.new(&{&1.number, &1})

    by_number = Map.take(books, nearest_numbers ++ admitted_faces)
    candidates = near |> face_candidates(faces, by_number) |> Enum.take(considered)

    # The edge pull out of the seeds, run as a traversal and recorded with
    # the turn's context (kumbukumbu#154): `<seeds> | {citation=all,
    # memory=all} [<candidates>]`, uncapped. The index reads today's
    # arithmetic off what the hop gathered, and nothing else of it.
    run = Traversal.default_context(resident_id, seeds, nearest_numbers)

    pull = if run, do: Retrieval.ranking_pull(run.gathered, seeds, run.slug), else: %{}

    ranking =
      Retrieval.ranking_rank(candidates, pull,
        lambda: Config.fetch!(:kumbukumbu, :edge_lambda_percent) / 100,
        lines: lines,
        explore: explore,
        seeds: seeds,
        min_score: Config.fetch!(:kumbukumbu, :index_min_similarity_percent) / 100,
        budget: Config.fetch!(:kumbukumbu, :index_tokens),
        explore_budget: Config.fetch!(:kumbukumbu, :explore_tokens),
        draw: for(n <- drawn, b = books[n], do: b)
      )

    scored = ranking.ranked ++ ranking.rejected
    reports = report_origins(candidates, ranking.ranked)

    ranking
    |> ranked_index_built(in_room, AgathosDaimon.local_zone(resident_id))
    |> with_doors(doors(resident_id, current, for(n <- approached, b = books[n], do: b)))
    |> Map.put(:similarities, Map.new(candidates, &{&1.bookmark.number, 1 - &1.distance}))
    |> Map.put(:traversal, run && Map.take(run, [:expression, :record]))
    |> Map.put(
      :rank_scores,
      Map.new(scored, &{&1.bookmark.number, &1.score})
    )
    |> Map.put(:paths, Map.drop(return_paths(run, seeds, candidates), Map.keys(reports)))
    |> Map.put(:reports, reports)
  end

  # The room's count and the faces among its set, each bounded
  # (kumbukumbu/retrieval#9): past the timeout the index counts none and
  # keeps no face, and the turn goes on.
  defp room_count(set),
    do:
      RetrievalStore.recall_bounded(
        fn -> RetrievalStore.recall_count(set) end,
        0,
        "the room's bookmark count"
      )

  defp drawn(set, seed, n) do
    RetrievalStore.recall_bounded(
      fn -> Enum.map(RetrievalStore.recall_sample(set, seed, n), & &1.number) end,
      [],
      "the ranked index's draw"
    )
  end

  defp faces_in(_set, []), do: []

  defp faces_in(set, named),
    do:
      RetrievalStore.recall_bounded(
        fn -> RetrievalStore.recall_numbers_in(set, named) end,
        [],
        "the faces' bookmark read"
      )

  # How many the draw samples: enough that the ranked lines it may hold
  # never leave the explored short.
  defp draws(lines, explore), do: explore * 3 + lines

  @doc """
  The ranked index of a recall turn (kumbukumbu#46, kumbukumbu/retrieval#5):
  `common_index/6`'s, its bookmarks admitted in the queries that read
  them by `admission` (`Oneiroi.Kumbukumbu.Retrieval.CommonRecall.admission/3`),
  never read whole. Her nearest bookmarks of the room, the doors among
  her nearest of the room and of other domains, and how many the room
  has are each a statement over the admitted set; the rows read are the
  ones those name and the faces' (`matches`, the turn's own, for
  `{room, faces}`); the edge pull runs from the seeds to the admitted
  bookmarks one hop from them, the only ones it can reach.
  """
  def recall_index(resident_id, _session_key, vector, admission, matches) do
    base = MemoryStore.bookmarks_recall(resident_id, admission.locked)
    current = admission.room
    ranked_set = RetrievalStore.recall_bookmarks_in_room(base, admission, current)
    doors_set = RetrievalStore.recall_bookmark_doors(base, admission, current)
    model = Config.fetch!(:kumbukumbu, :embedding_model)
    considered = Config.fetch!(:kumbukumbu, :index_considered)
    lines = Config.fetch!(:kumbukumbu, :index_lines)
    explore = Config.fetch!(:kumbukumbu, :explore_lines)
    faces = recall_faces(matches, current)

    {in_room, near, approached, admitted_faces} =
      Scope.resident(resident_id, fn ->
        in_room = room_count(ranked_set)

        # A paragraph with no vector (kumbukumbu/retrieval#13) reads no
        # nearest bookmark and no door: only what its words cite anchors.
        near =
          vector
          |> nearest_in(
            ranked_set,
            model,
            considered,
            in_room,
            "the ranked index's bookmark read"
          )
          |> Enum.take(considered)

        # Another domain's bookmark that would have ranked in is a door
        # (P23-R1 §2): named, never shown.
        approached =
          vector
          |> nearest_in(doors_set, model, lines, nil, "the ranked index's door read")
          |> Enum.take(lines)
          |> Enum.filter(& &1.held)
          |> Enum.map(& &1.number)

        named = faces |> Enum.map(& &1.number) |> Enum.uniq()
        {in_room, near, approached, faces_in(ranked_set, named)}
      end)

    nearest_numbers = Enum.map(near, & &1.number)
    seeds = Enum.take(nearest_numbers, Config.fetch!(:kumbukumbu, :index_seeds))

    # Learned connections no longer move an anchor's place
    # (kumbukumbu/retrieval#12): no edge pull is read here; the splat
    # follows them from the anchors (kumbukumbu/retrieval#11).

    # The doors' rows with their domains, which name them; the rest for
    # their lines alone.
    books =
      (rows(resident_id, Enum.uniq(nearest_numbers ++ admitted_faces) -- approached) ++
         numbered(resident_id, approached))
      |> Map.new(&{&1.number, &1})

    by_number = Map.take(books, nearest_numbers ++ admitted_faces)
    candidates = near |> face_candidates(faces, by_number) |> Enum.take(considered)

    ranking =
      Retrieval.ranking_rank(candidates, %{},
        lambda: Config.fetch!(:kumbukumbu, :edge_lambda_percent) / 100,
        lines: lines,
        explore: explore,
        seeds: seeds,
        min_score: Config.fetch!(:kumbukumbu, :index_min_similarity_percent) / 100,
        budget: Config.fetch!(:kumbukumbu, :index_tokens),
        explore_budget: Config.fetch!(:kumbukumbu, :explore_tokens),
        draw: []
      )

    scored = ranking.ranked ++ ranking.rejected
    reports = report_origins(candidates, scored)

    ranking
    |> ranked_index_built(in_room, AgathosDaimon.local_zone(resident_id))
    |> with_doors(doors(resident_id, current, Enum.map(approached, &books[&1])))
    |> Map.put(:similarities, Map.new(candidates, &{&1.bookmark.number, 1 - &1.distance}))
    |> Map.put(:traversal, nil)
    |> Map.put(:rank_scores, Map.new(scored, &{&1.bookmark.number, &1.score}))
    |> Map.put(:paths, %{})
    |> Map.put(:reports, reports)
  end

  # The turn's own faces, for the room it was read in.
  defp recall_faces({room, matches}, room), do: matches
  defp recall_faces(_, _), do: []

  defp rows(_resident_id, []), do: []

  defp rows(resident_id, numbers),
    do:
      tree_tags(
        resident_id,
        Scope.resident(resident_id, fn -> MemoryStore.bookmarks_numbered(numbers) end)
      )

  defp nearest_in(nil, _set, _model, _limit, _count, _site), do: []

  defp nearest_in(vector, set, model, limit, count, site),
    do:
      Nearest.bounded(
        fn -> RetrievalStore.bookmark_vectors_in(vector, set, model, limit, count) end,
        [],
        site
      )

  @doc """
  Her bookmarks among `numbers`, each with its tags and its domain
  (`with_domains/1`'s rows), read for those alone (kumbukumbu/retrieval#7).
  """
  def numbered(_resident_id, []), do: []

  def numbered(resident_id, numbers),
    do: Domains.rooms_attach(resident_id, rows(resident_id, numbers))

  defp report_origins(candidates, scored) do
    numbers = MapSet.new(scored, & &1.bookmark.number)

    for %{bookmark: b, filing: n} <- candidates,
        MapSet.member?(numbers, b.number),
        into: %{},
        do: {Ref.target("bookmark", b.number), n}
  end

  # Her own context: every turn of hers but a composition made for a
  # named audience on purpose (kumbukumbu/domains#16), whose audience the
  # caller passes.
  defp own_context?(nil), do: true
  defp own_context?(_audience), do: false

  defp face_candidates(near, [], books),
    do: Enum.map(near, &%{bookmark: books[&1.number], distance: &1.distance})

  defp face_candidates(near, faces, books) do
    own = Map.new(near, &{&1.number, &1.distance})

    winners =
      for f <- faces,
          books[f.number],
          f.distance < Map.get(own, f.number, 3),
          do: %{bookmark: books[f.number], distance: f.distance, filing: f.filing}

    (face_candidates(near, [], books) ++ winners)
    |> Enum.sort_by(& &1.distance)
    |> Enum.uniq_by(& &1.bookmark.number)
  end

  @doc """
  Default context's splat (kumbukumbu/retrieval#11): the spread out of
  `anchors` (`Oneiroi.Kumbukumbu.Traversal.Splat.spread/2`'s anchors, in
  placement order) over her graph as the room of `session_key` admits it
  before anything expands and at every hop (kumbukumbu/retrieval#14): a
  bookmark another domain holds, one sealed or of a private session she
  has not shared, and a turn the room keeps out are absent, never
  filtered afterwards. Options: `room` (the room to admit by in place
  of the conversation's, `:all` for every domain of hers, as the splat
  tool reads, kumbukumbu/retrieval#14), `draws` and `carried` (citations),
  `audience` (a composition made for a named audience on purpose,
  kumbukumbu/domains#16, whose decision admits only what it allows),
  `branches` and `whose` (her own expression), `limits`, and `graph`
  (a test's). The reached bookmarks are read for their lines alone, and
  the anchors' own words for their citations' word order, never every
  bookmark (kumbukumbu/retrieval#7).
  """
  @spec splat(String.t(), String.t() | nil, [map()], keyword()) :: map()
  def splat(resident_id, session_key, anchors, opts \\ []) do
    slug = Traversal.slug(resident_id)
    zone = AgathosDaimon.local_zone(resident_id)
    # What one splat has read, each record once however many hops and
    # branches reach it (conventions §9): the run's own, gone with it.
    {:ok, memo} = Agent.start_link(fn -> %{} end)

    try do
      current =
        Keyword.get_lazy(opts, :room, fn -> Domains.rooms_current(resident_id, session_key) end)

      audience = Keyword.get(opts, :audience)
      admit = splat_admit(memo, {resident_id, session_key, slug, current}, audience)
      # The anchors the recall withheld for the audience before they could
      # anchor (kumbukumbu/retrieval#15) open the withheld line.
      Agent.update(memo, &Map.put(&1, :withheld, Keyword.get(opts, :withheld, [])))
      # A continuation's anchors and draws are its run's own, each checked
      # again under her rights now: one she can no longer open in the
      # run's room is dropped, never replaced, and one its audience may
      # no longer hear joins the withheld line besides (kumbukumbu/traversal#6).
      {anchors, opts} = rechecked(anchors, opts, admit)

      graph =
        Keyword.get_lazy(opts, :graph, fn ->
          resident_id
          |> Traversal.graph_for_resident(slug,
            admit: admit,
            # The default follows no connection scored 0 (kumbukumbu/retrieval#11):
            # they are left unread; an expression of her own may follow them.
            scored_zero: Keyword.has_key?(opts, :branches)
          )
          |> bound_citations(memo, resident_id, slug)
        end)

      # The share's word order is the graph's own (each authored
      # citation's place in its source's words, kumbukumbu/edges#2), read
      # inside the guarded spread with everything else.
      anchors
      |> Traversal.splat_spread(
        [
          slug: slug,
          graph: graph,
          lines: &splat_lines(memo, resident_id, slug, zone, &1)
        ] ++ Keyword.take(opts, [:draws, :carried, :branches, :whose]) ++ splat_limits(opts)
      )
      |> splat_withheld(Agent.get(memo, &Map.get(&1, :withheld, [])), opts)
      |> splat_scope(current, opts)
    rescue
      # A turn never fails for a splat (kumbukumbu/retrieval#11): a read
      # around the spread that fails leaves the anchors standing.
      error ->
        splat_failed(
          anchors,
          opts,
          Error.caught(:kumbukumbu_splat_failed, :kumbukumbu_splat_spread, error)
        )
    catch
      :exit, reason ->
        splat_failed(
          anchors,
          opts,
          Error.caught(:kumbukumbu_splat_failed, :kumbukumbu_splat_spread_exit, reason)
        )
    after
      Agent.stop(memo)
    end
  end

  defp splat_failed(anchors, opts, failure) do
    Logger.warning(
      "kumbukumbu: the splat's spread failed; the anchors stand (kumbukumbu/retrieval#11)",
      Oneiroi.Error.metadata(failure)
    )

    splat_failed(anchors, opts)
  end

  defp splat_failed(anchors, opts),
    do:
      anchors
      |> Traversal.splat_failed(Keyword.take(opts, [:draws, :branches, :whose]))
      |> splat_withheld([], opts)
      |> splat_scope(Keyword.get(opts, :room, :conversation), opts)

  defp rechecked(anchors, opts, admit) do
    if Keyword.get(opts, :recheck, false) do
      draws = Keyword.get(opts, :draws, [])
      open = admit.(Enum.uniq(Enum.map(anchors, & &1.citation) ++ draws))

      {Enum.filter(anchors, &MapSet.member?(open, &1.citation)),
       Keyword.put(opts, :draws, Enum.filter(draws, &MapSet.member?(open, &1)))}
    else
      {anchors, opts}
    end
  end

  # What a continuation takes up from the run's record
  # (kumbukumbu/traversal#6): the room it was admitted in, what it carried
  # and the audience it was decided for.
  defp splat_scope(result, room, opts) do
    scope = %{
      "room" => wire_room(room),
      "carried" => Keyword.get(opts, :carried, []),
      "audience_for" => wire_audience(Keyword.get(opts, :audience))
    }

    %{result | record: update_in(result.record, ["splat"], &Map.merge(&1, scope))}
  end

  defp wire_room(:all), do: "all"
  defp wire_room(:conversation), do: nil
  defp wire_room(nil), do: %{"common" => true}
  defp wire_room(%{person: p, domain: d}), do: %{"person" => p, "domain" => d}

  defp wire_audience(%{kind: kind, id: id}), do: %{"kind" => kind, "id" => id}
  defp wire_audience(_none), do: nil

  @doc """
  Each record's single-line projection now, under her rights as they are
  (kumbukumbu/edges#2, brain/bookmarks#2): its kind, its whole citation
  and its identifying line (a bookmark's index line, any other kind's as
  its owner reads it for her); a bookmark she can no longer open has
  none. For a splat's answer and its readback.
  """
  @spec splat_record_lines(String.t(), [String.t()]) :: %{String.t() => String.t() | nil}
  def splat_record_lines(_resident_id, []), do: %{}

  def splat_record_lines(resident_id, citations) do
    slug = Traversal.slug(resident_id)
    zone = AgathosDaimon.local_zone(resident_id)
    {:ok, memo} = Agent.start_link(fn -> %{} end)

    try do
      memo
      |> splat_lines(resident_id, slug, zone, Enum.uniq(citations))
      |> Map.new(fn {c, line} -> {c, own_line(slug, c, line)} end)
    after
      Agent.stop(memo)
    end
  end

  # In her answer every record is named by its whole citation, which she
  # can follow; a bookmark's index line names it by number alone.
  defp own_line(_slug, _c, nil), do: nil

  defp own_line(slug, c, line) do
    case Traversal.graph_parse(slug, c) do
      {:bookmark, _n} -> record_line("bookmark", c, String.replace(line, ~r/\A#\d+ /, ""))
      _other -> line
    end
  end

  # The room's limits, the tool's own where she names them within the
  # house maximum (brain/bookmarks#2), the rest the settings'.
  defp splat_limits(opts) do
    case Keyword.get(opts, :limits) do
      nil -> []
      limits -> [limits: Map.merge(Traversal.splat_limits(), limits)]
    end
  end

  # The withheld line (kumbukumbu/retrieval#15): each record the splat
  # met that the audience's decision withheld, once, by citation, with
  # the domains in conflict and the decision's id, never its words or a
  # route; on the run's record, marked as withheld, with the audience
  # asked for (kumbukumbu/traversal#6).
  defp splat_withheld(result, withheld, opts) do
    withheld = Enum.uniq_by(withheld, & &1["citation"])

    record =
      result.record
      |> put_in(["splat", "withheld"], withheld)
      |> put_in(["splat", "audience"], Keyword.get(opts, :audience_name))

    Map.merge(result, %{record: record, withheld: withheld})
  end

  @doc """
  The one decision (kumbukumbu/domains#13) for `audience` over records
  met by a splat (kumbukumbu/retrieval#15): `records` is `[{citation,
  input}]`, each input's labels its owner's (`[%{person, domain}]`,
  `:common_room` or `:unclassified`), or `{citation, labels}` with
  the labels as recall keeps them (`%{"kind"}` or `%{"person",
  "domain"}` maps). Answers the allowed citations and each withheld one
  as the withheld line names it: `%{"citation", "domains", "decision"}`.
  An unclassified record is withheld.
  """
  @spec splat_decide(String.t(), [{String.t(), term()}], map()) ::
          {MapSet.t(), [map()]}
  def splat_decide(_resident_id, [], _audience), do: {MapSet.new(), []}

  def splat_decide(resident_id, records, audience) do
    inputs =
      Enum.flat_map(records, fn
        {c, %{labels: _} = input} ->
          [Map.merge(input, %{id: c, ref: c})]

        {c, labels} when is_list(labels) or is_nil(labels) ->
          Domains.ledger_read_inputs(c, c, labels || [], nil)
      end)

    decision = Domains.decide_for(resident_id, inputs, audience)
    out = Enum.group_by(decision.withheld, &(&1.ref || &1.id))

    withheld =
      for {c, _} <- records,
          ws = out[c],
          ws != nil,
          uniq: true,
          do: %{
            "citation" => c,
            "domains" => withheld_domains(ws),
            "decision" => decision.id
          }

    allowed =
      for {c, _} <- records, not Map.has_key?(out, c), into: MapSet.new(), do: c

    {allowed, withheld}
  end

  defp withheld_domains(ws) do
    case ws |> Enum.flat_map(& &1.conflicts) |> Enum.map(&Map.get(&1, :domain)) |> Enum.uniq() do
      [] -> ws |> Enum.map(&to_string(&1.reason)) |> Enum.uniq()
      domains -> Enum.reject(domains, &is_nil/1)
    end
  end

  # The values of `keys` in one of the run's spaces, reading only the
  # keys not read before: `read` takes the missing keys and returns a map
  # (a key it leaves out reads as nil).
  defp memoized(memo, space, keys, read) do
    keys = Enum.uniq(keys)
    have = Agent.get(memo, &Map.get(&1, space, %{}))
    missing = Enum.reject(keys, &Map.has_key?(have, &1))
    got = if missing == [], do: %{}, else: read.(missing)
    fresh = Map.new(missing, &{&1, Map.get(got, &1)})
    Agent.update(memo, &Map.update(&1, space, fresh, fn m -> Map.merge(m, fresh) end))
    Map.take(Map.merge(have, fresh), keys)
  end

  defp splat_books(memo, resident_id, numbers) do
    memoized(memo, :books, numbers, fn ns ->
      resident_id |> numbered(ns) |> Map.new(&{&1.number, &1})
    end)
    |> Map.reject(fn {_n, b} -> is_nil(b) end)
  end

  # The room's admission as a set function over citations: her bookmarks
  # readable here (no sealed anchor, no unshared private session) and in
  # this conversation's domain; her turns by the recall's own policy
  # (sealed and private absent); with an audience, only what its one
  # decision allows.
  defp splat_admit(memo, room, audience) do
    fn citations ->
      admitted = memoized(memo, :admit, citations, &admit_missing(memo, room, audience, &1))
      for {c, true} <- admitted, into: MapSet.new(), do: c
    end
  end

  # One transaction for the hop's admission reads.
  defp admit_missing(memo, room, audience, missing) do
    admitted =
      Scope.resident(elem(room, 0), fn -> splat_admitted(memo, room, audience, missing) end)

    Map.new(missing, &{&1, MapSet.member?(admitted, &1)})
  end

  defp splat_admitted(memo, {resident_id, session_key, slug, current}, audience, citations) do
    prefix = slug <> ":"
    numbers = for c <- citations, {:bookmark, n} <- [Traversal.graph_parse(slug, c)], do: n
    books = splat_books(memo, resident_id, numbers)

    readable =
      Scope.resident(resident_id, fn ->
        MemoryStore.readable_citation_bookmarks(numbers, session_key)
      end)
      |> MapSet.intersection(splat_audience(memo, resident_id, audience, books, numbers))

    bookmarks =
      for n <- readable,
          b = books[n],
          b != nil and Domains.rooms_in_domain?(b.domain_key, current),
          do: Traversal.graph_bookmark(slug, n)

    others =
      for c <- citations, not match?({:bookmark, _}, Traversal.graph_parse(slug, c)), do: c

    allowed_others = splat_others(memo, resident_id, prefix, current, audience, others)
    MapSet.union(MapSet.new(bookmarks), MapSet.new(allowed_others))
  end

  defp splat_others(_memo, _resident_id, _prefix, _current, _audience, []), do: MapSet.new()

  defp splat_others(memo, resident_id, prefix, current, audience, others) do
    keys = Enum.map(others, &String.replace_prefix(&1, prefix, ""))
    {houses, own} = Enum.split_with(keys, &String.starts_with?(&1, "house/"))
    # A house unit is read by name, never the house whole (kumbukumbu/retrieval#7).
    metas =
      Map.merge(
        if(own == [], do: %{}, else: Retrieval.common_recall_metadata_many(resident_id, own)),
        house_metadata(resident_id, houses)
      )

    permitted = Retrieval.common_recall_permitted_keys(resident_id, metas, current)
    # A house unit is named by its house citation whole (kumbukumbu/retrieval#14).
    kept = for k <- permitted, do: if(String.starts_with?(k, "house/"), do: k, else: prefix <> k)

    case audience do
      %{kind: _} ->
        records = for c <- kept, do: {c, get_in(metas, [unprefix(c, prefix), :labels])}
        {allowed, withheld} = splat_decide(resident_id, records, audience)
        # A noun is decided part by part (kumbukumbu/memory#3,
        # kumbukumbu/retrieval#14): it is there for the audience where any
        # of its names reaches it, whatever its first part's labels; its
        # observations are decided each on its own, as the graph's links.
        {allowed, withheld} = nouns_for(resident_id, prefix, kept, audience, {allowed, withheld})
        note_withheld(memo, withheld)
        allowed

      _none ->
        kept
    end
  end

  defp house_metadata(_resident_id, []), do: %{}

  defp house_metadata(resident_id, houses),
    do: Config.fetch!(:kumbukumbu, :records).house_metadata_named(resident_id, houses)

  defp nouns_for(resident_id, prefix, kept, audience, {allowed, withheld}) do
    nouns = for c <- kept, "noun/" <> _ = t <- [unprefix(c, prefix)], do: t
    owner = Config.fetch!(:kumbukumbu, :records)

    if nouns != [] and Code.ensure_loaded?(owner) and
         function_exported?(owner, :nouns_reaching, 3) do
      reaching = MapSet.new(owner.nouns_reaching(resident_id, nouns, audience), &(prefix <> &1))
      named = MapSet.new(nouns, &(prefix <> &1))
      allowed = allowed |> MapSet.difference(named) |> MapSet.union(reaching)
      {allowed, Enum.reject(withheld, &MapSet.member?(reaching, &1["citation"]))}
    else
      {allowed, withheld}
    end
  end

  # An authored citation is followed only where its occurrence is bound
  # for following (kumbukumbu/edges#2, seshat#173): one its writer could
  # not open when it was written keeps its score and is never a route.
  # The citing bookmarks are read for their occurrences alone.
  defp bound_citations(graph, memo, resident_id, slug) do
    %{
      graph
      | conns: fn sources, dir ->
          conns = graph.conns.(sources, dir)

          authored =
            for c <- conns, c.type == "citation", c.label in ["cites", "cited by"], do: c

          case authored do
            [] ->
              conns

            _ ->
              pairs = unbound_pairs(memo, resident_id, slug, authored)
              Enum.reject(conns, &unbound?(&1, pairs))
          end
        end
    }
  end

  defp unbound_pairs(memo, resident_id, slug, conns) do
    numbers =
      for c <- conns,
          citing = if(c.label == "cites", do: c.from, else: c.to),
          {:bookmark, n} <- [Traversal.graph_parse(slug, citing)],
          uniq: true,
          do: n

    memo
    |> memoized(:occurrences, numbers, fn ns ->
      Scope.resident(resident_id, fn -> MemoryStore.bookmarks_among(ns) end)
      |> Map.new(&{&1.number, Map.get(&1, :authored_citations) || []})
    end)
    |> Enum.flat_map(fn {number, occurrences} ->
      for o <- occurrences || [],
          o["bound"] == false,
          is_integer(o["target"]),
          do:
            {Traversal.graph_bookmark(slug, number), Traversal.graph_bookmark(slug, o["target"])}
    end)
    |> MapSet.new()
  end

  defp unbound?(%{type: "citation", label: "cites"} = c, pairs),
    do: MapSet.member?(pairs, {c.from, c.to})

  defp unbound?(%{type: "citation", label: "cited by"} = c, pairs),
    do: MapSet.member?(pairs, {c.to, c.from})

  defp unbound?(_conn, _pairs), do: false

  # Only a composition made for a named audience on purpose is cut here
  # (kumbukumbu/domains#16); an ordinary turn passes none.
  # With an audience, what its one decision withholds is noted for the
  # withheld line (kumbukumbu/retrieval#15).
  defp splat_audience(memo, resident_id, %{kind: _} = audience, books, numbers) do
    slug = Traversal.slug(resident_id)

    records =
      for number <- Enum.uniq(numbers),
          book = books[number],
          do:
            {Traversal.graph_bookmark(slug, number),
             %{labels: if(book.domain_key, do: [book.domain_key], else: :common_room)}}

    {allowed, withheld} = splat_decide(resident_id, records, audience)
    note_withheld(memo, withheld)

    for {:bookmark, n} <- Enum.map(allowed, &Traversal.graph_parse(slug, &1)),
        into: MapSet.new(),
        do: n
  end

  defp splat_audience(_memo, _resident_id, _audience, _books, numbers), do: MapSet.new(numbers)

  defp note_withheld(_memo, []), do: :ok

  defp note_withheld(memo, withheld),
    do: Agent.update(memo, &Map.update(&1, :withheld, withheld, fn w -> w ++ withheld end))

  defp unprefix(citation, prefix), do: String.replace_prefix(citation, prefix, "")

  # Each reached record's single-line projection (kumbukumbu/edges#2): a
  # bookmark's index line; another kind its kind, its citation and its
  # identifying line as its owner reads it for her, or its kind and
  # citation alone where the owner gives none.
  defp splat_lines(memo, resident_id, slug, zone, citations) do
    numbers = for c <- citations, {:bookmark, n} <- [Traversal.graph_parse(slug, c)], do: n
    books = splat_books(memo, resident_id, numbers)
    others = for c <- citations, not match?({:bookmark, _}, Traversal.graph_parse(slug, c)), do: c
    words = record_words(resident_id, others)

    Map.new(citations, fn c ->
      case Traversal.graph_parse(slug, c) do
        {:bookmark, n} ->
          {c,
           books[n] &&
             books[n] |> Retrieval.index_line(zone) |> String.replace(~r/[\r\n]+/, " ")}

        parsed ->
          {c, record_line(kind_word(parsed), c, words[c])}
      end
    end)
  end

  defp kind_word({:record, kind, _target}), do: kind
  defp kind_word(parsed), do: parsed |> elem(0) |> to_string()

  defp record_line(kind, c, words) when is_binary(words) and words != "",
    do: "#{kind} #{c} — #{words}"

  defp record_line(kind, c, _none), do: "#{kind} #{c}"

  defp record_words(_resident_id, []), do: %{}

  defp record_words(resident_id, citations) do
    owner = Config.fetch!(:kumbukumbu, :records)

    if Code.ensure_loaded?(owner) and function_exported?(owner, :record_lines, 2),
      do: owner.record_lines(resident_id, citations),
      else: %{}
  end

  # The path each ranked return came along (kumbukumbu#159): every
  # connection default context's hop followed into it out of a seed, a
  # one-hop path each, with its kind and identity, in citation form
  # without the slug. A return none brought came by similarity: its path
  # is empty and it is not named.
  defp return_paths(nil, _seeds, _ranked), do: %{}

  defp return_paths(run, seeds, ranked) do
    seeds = MapSet.new(seeds, &Traversal.graph_bookmark(run.slug, &1))
    prefix = run.slug <> ":"

    by_target =
      run.gathered
      |> Enum.filter(&(MapSet.member?(seeds, &1.from) and &1.from != &1.to))
      |> Enum.group_by(& &1.to)

    for r <- ranked,
        conns = Map.get(by_target, Traversal.graph_bookmark(run.slug, r.bookmark.number), []),
        conns != [],
        into: %{} do
      {Ref.target("bookmark", r.bookmark.number),
       conns
       |> Enum.sort_by(&{&1.from, &1.type, &1.label, &1.via || ""})
       |> Enum.map(fn c ->
         [
           %{
             "from" => String.replace_prefix(c.from, prefix, ""),
             "to" => String.replace_prefix(c.to, prefix, ""),
             "type" => c.type,
             "label" => c.label
           }
         ]
       end)}
    end
  end

  @doc """
  The index's closing lines: how many in-room bookmarks it left out, the
  reads that reach them, and the feedback the turn owes, under every
  index, the common recall's included.
  """
  def index_footer(left_out) do
    "#{left_out} more not shown; bookmark (action: open, number) reads any, bookmark (action: list) pages back through the rest, and transcript (action: search) reaches past the index. " <>
      "When you reply, memory (action: feedback, used: [numbers]) says which of these the turn used. Give no_memory: true alone if the turn called for none."
  end

  defp ranked_index_built(ranking, in_room, zone) do
    ranked_lines = Enum.map(ranking.ranked, &Retrieval.index_line(&1.bookmark, zone))
    explored_lines = Enum.map(ranking.explored, &Retrieval.index_line(&1.bookmark, zone))
    shown = length(ranked_lines) + length(explored_lines)

    # The exploration's draws are a slot of their own (brain#68), listed
    # under their own line apart from the index.
    exploration =
      if explored_lines == [],
        do: "",
        else:
          Enum.join(
            ["Drawn at random, for what you might not think to look for:" | explored_lines],
            "\n"
          )

    footer = index_footer(max(in_room - shown, 0))
    text = Enum.join(ranked_lines ++ ["", footer], "\n")

    near_misses =
      Enum.map(ranking.rejected, fn r ->
        %{
          number: r.bookmark.number,
          line: Retrieval.index_line(r.bookmark, zone),
          reason:
            "ranked #{round3(r.score)} (similarity #{round3(r.similarity)}, edges #{round3(r.edge)}), #{r.why}"
        }
      end)

    %{
      text: text,
      included: Enum.map(ranking.ranked ++ ranking.explored, & &1.bookmark.number),
      left_out: max(in_room - shown, 0),
      near_misses: near_misses,
      tokens: Retrieval.index_tokens(text),
      seeds: ranking.seeds,
      explored: Enum.map(ranking.explored, & &1.bookmark.number),
      exploration: exploration,
      considered: length(ranking.ranked) + length(ranking.rejected),
      # Each ranked line's score, by number (the one search reads them,
      # kumbukumbu#59); the explored were drawn, not scored.
      scores: Map.new(ranking.ranked, &{&1.bookmark.number, &1.score})
    }
  end

  defp round3(x) when is_float(x), do: Float.round(x, 3)
  defp round3(x), do: x

  @doc """
  The pins in the current domain of `session_key` and the common room's, oldest first (kumbukumbu
  #46): the resident's decisions, kept in the stable prefix rather than
  the ranked index, so they are cached with the identity files and never
  crowd the index or are measured against it.
  """
  @spec pins(String.t(), String.t() | nil) :: [map()]
  def pins(resident_id, session_key) do
    pinned = Enum.filter(pinned_with_domains(resident_id), & &1.pinned_at)
    {_current, in_domain, _other} = split(resident_id, session_key, pinned)

    Enum.sort_by(in_domain, & &1.number)
  end

  @doc """
  What the index holds now in the common room, for the witness's Memory
  screen (kumbukumbu#38): the same `index/2` the next turn of the main
  session is built from (the main session is the common room), never
  inferred from `last_indexed_at`, which only says when a turn last
  listed a bookmark. The numbers listed in the index's order, how many
  of the room's it left out, how many sit in a named room and are
  listed only in that room's sessions, the budget, and a sentence that
  says all of it, so a client renders the rule and never restates it.
  """
  @spec index_now(String.t()) :: %{
          listed: [pos_integer()],
          private: [pos_integer()],
          left_out: non_neg_integer(),
          elsewhere: non_neg_integer(),
          budget: pos_integer(),
          description: String.t()
        }
  def index_now(resident_id) do
    budget = Config.fetch!(:kumbukumbu, :index_tokens)
    pins = pins(resident_id, nil)
    locked = locked_sessions(resident_id)
    all = with_domains(resident_id)
    ranked = Enum.count(all, &(is_nil(&1.pinned_at) and is_nil(&1.domain_key)))
    elsewhere = length(all) - length(pins) - ranked
    lines = Config.fetch!(:kumbukumbu, :index_lines)

    # Ranked against each turn's words (kumbukumbu#46), the index has no
    # "now" to show: what is in front of her every turn is the pins.
    %{
      listed: Enum.map(pins, & &1.number),
      private: for(p <- pins, MapSet.member?(locked, p.session_key), do: p.number),
      left_out: ranked,
      elsewhere: elsewhere,
      budget: budget,
      description:
        "#{count(length(pins), "pin")} in front of every turn, in the stable prefix. " <>
          "The other #{ranked} are ranked against each turn's words: up to #{lines} a turn under a budget of #{budget} tokens (a bound), a fifth of them drawn at random." <>
          if(elsewhere > 0,
            do:
              " #{count(elsewhere, "bookmark")} in a named domain #{if elsewhere == 1, do: "is", else: "are"} ranked only where the conversation is in that domain, and named as a door elsewhere.",
            else: ""
          )
    }
  end

  defp count(1, word), do: "1 #{word}"
  defp count(n, word), do: "#{n} #{word}s"

  @doc """
  One page of the bookmarks within the room of `session_key`, newest
  first, for the brain's `bookmark_list` (kumbukumbu#39): the index
  lists what fits its budget, and this pages back through the rest.
  `before:` a number to page back from, `pinned: true` the pins alone
  (every one, the ones the index's half could not fit included), `tag:`
  a tag the bookmark carries, `text:` a phrase in its line, `from:` and
  `to:` days its anchor falls between, all combined; at most `KUMBUKUMBU_PAGE_BOOKMARKS` rows, and
  `further`, how many more match beyond the page. Within the current
  domain and the common room, as `index/2` reads them, unless
  `across_domains: true`, her deliberate cross (P23-R1 §2).
  """
  @spec page(String.t(), String.t() | nil, keyword()) :: %{
          rows: [map()],
          further: non_neg_integer()
        }
  def page(resident_id, session_key, opts \\ []) do
    size = Config.fetch!(:kumbukumbu, :page_bookmarks)
    current = Domains.rooms_current(resident_id, session_key)
    across? = Keyword.get(opts, :across_domains) == true

    matching =
      resident_id
      |> with_domains()
      |> Enum.filter(
        &((across? or Domains.rooms_in_domain?(&1.domain_key, current)) and
            page_match?(&1, opts))
      )
      |> Enum.sort_by(& &1.number, :desc)

    {rows, rest} = Enum.split(matching, size)
    %{rows: rows, further: length(rest)}
  end

  defp page_match?(b, opts) do
    Enum.all?(opts, fn
      {:authorized, numbers} -> MapSet.member?(numbers, b.number)
      {:before, n} when is_integer(n) -> b.number < n
      {:pinned, true} -> b.pinned_at != nil
      {:tag, tag} when is_binary(tag) and tag != "" -> tag in b.tags
      {:text, text} when is_binary(text) and text != "" -> contains?(b.line, text)
      {:from, %Date{} = day} -> Date.compare(DateTime.to_date(b.anchor_at), day) != :lt
      {:to, %Date{} = day} -> Date.compare(DateTime.to_date(b.anchor_at), day) != :gt
      {:across_domains, _any} -> true
      {_unset, _value} -> true
    end)
  end

  defp contains?(line, text),
    do: String.contains?(String.downcase(line), String.downcase(String.trim(text)))

  # ---- helpers ----

  # The span is turns, not instants: the anchor turn's messages and
  # those of the `turns_back - 1` turns captured before it in the
  # session, in transcript order.
  defp span(b) do
    messages = ConversationStore.messages(b.session_key)

    turns =
      messages
      |> Enum.chunk_by(& &1.turn_ref)
      |> Enum.take_while(fn [first | _] -> first.turn_ref != b.anchor_ref end)

    anchor = Enum.filter(messages, &(&1.turn_ref == b.anchor_ref))
    before = turns |> Enum.take(-(b.turns_back - 1)) |> List.flatten()
    if b.turns_back > 1, do: before ++ anchor, else: anchor
  end

  defp anchor_at(_resident_id, %{anchor_at: %DateTime{} = at}), do: {:ok, at}

  defp anchor_at(resident_id, %{session_key: key, anchor_ref: ref})
       when is_binary(key) and is_binary(ref) do
    Scope.resident(resident_id, fn ->
      with %{} <- ConversationStore.session(key) || :no_such_session,
           [first | _] <- ConversationStore.turn_messages(ref) do
        {:ok, first.sent_at}
      else
        [] ->
          {:error,
           Error.new(:kumbukumbu_no_such_turn, :kumbukumbu_memories_anchor_turn_absent,
             turn_ref: ref
           )}

        :no_such_session ->
          {:error,
           Error.new(:kumbukumbu_no_such_session, :kumbukumbu_memories_anchor_session_absent,
             key: key
           )}
      end
    end)
  end

  defp anchor_at(_resident_id, _attrs),
    do: {:error, Error.new(:kumbukumbu_target_invalid, :kumbukumbu_memories_anchor_unnamed)}

  defp target_ok(_resident_id, "bookmark", _id), do: :ok

  defp target_ok(resident_id, "conversation", key) do
    Scope.resident(resident_id, fn ->
      if ConversationStore.session(to_string(key)),
        do: :ok,
        else:
          {:error,
           Error.new(:kumbukumbu_target_invalid, :kumbukumbu_memories_target_session_absent,
             kind: "conversation",
             id: key
           )}
    end)
  end

  defp target_ok(resident_id, "turn", ref) do
    Scope.resident(resident_id, fn ->
      if ConversationStore.turn_messages(to_string(ref)) != [],
        do: :ok,
        else:
          {:error,
           Error.new(:kumbukumbu_target_invalid, :kumbukumbu_memories_target_turn_absent,
             kind: "turn",
             id: ref
           )}
    end)
  end

  # Every other taggable kind is another system's row (the kind table,
  # kumbukumbu#127), asked of its owner through the records port.
  defp target_ok(resident_id, kind, id) do
    cond do
      kind not in Kinds.taggable() ->
        {:error,
         Error.new(:kumbukumbu_target_invalid, :kumbukumbu_memories_target_kind_unknown,
           kind: kind,
           id: id
         )}

      Config.fetch!(:kumbukumbu, :records).exists(resident_id, kind, to_string(id)) == :ok ->
        :ok

      true ->
        {:error,
         Error.new(:kumbukumbu_target_invalid, :kumbukumbu_memories_target_record_absent,
           kind: kind,
           id: id
         )}
    end
  end

  defp decide_tag(module, extra, resident_id, slug, actor) do
    with :ok <- witness_only(actor) do
      fields = [actor: actor, at: Clock.now(), id: resident_id, slug: slug] ++ extra
      with {:ok, _} <- MemoryStream.dispatch_sited(struct!(module, fields)), do: :ok
    end
  end

  # ---- house letters (kumbukumbu#44) ----

  @doc """
  Sends a house letter from the conversation `session_key` names (its
  title is the sender, the server's name for it) or, with `session_key`
  nil, from the witness; to a conversation's name or `house`. `attrs`
  carry `to`, `text`, and optionally `in_reply_to` and `keepsake`.
  """
  def send_letter(resident_id, session_key, attrs, %Actor{} = actor) when is_map(attrs) do
    attrs = recorded(attrs, actor)

    # A letter's citations resolve for its writer, or it is not sent
    # (seshat#148); the platform's own letters pass.
    with {:ok, attrs, rewrites} <- citations(actor, attrs, [:text]),
         {:ok, from} <- sender(resident_id, session_key, actor, attrs),
         attrs = routed(resident_id, attrs, actor),
         :ok <- not_back_to_sender(session_key, from, attrs),
         :ok <- addressed(resident_id, attrs[:to], attrs[:step]) do
      command = %Commands.SendHouseLetter{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        from: from,
        from_session: session_key,
        to: attrs[:to],
        to_session: attrs[:to_session],
        in_reply_to: attrs[:in_reply_to],
        text: attrs[:text],
        keepsake: attrs[:keepsake],
        turn_ref: attrs[:turn_ref],
        labels: written_labels(resident_id, session_key, attrs, actor),
        run: from_run(resident_id, session_key),
        meant_for: attrs[:meant_for],
        answer: platform(actor, attrs[:answer]),
        notice_of: platform(actor, attrs[:notice_of]),
        # The step a letter for her coder is for (kumbukumbu#169).
        step: Coders.step_map(attrs[:step]),
        # A reply refused because its run had ended comes back quiet
        # (sunna#185): the platform's choice alone, never a sender's.
        quiet: platform(actor, attrs[:quiet])
      }

      # What was recorded rides back with the number (kumbukumbu#164): the
      # address the letter was written to and, when #138 redirected it,
      # the run it was meant for, from the event itself, never read back.
      case MemoryStream.dispatch_sited(command) do
        {:ok, [%Events.HouseLetterSent{number: n, from: from} = sent]} ->
          :ok = letter_citations(resident_id, n, attrs[:text], command.at, actor)

          {:ok,
           %{number: n, from: from, to: sent.to, meant_for: sent.meant_for, rewrites: rewrites}}

        other ->
          other
      end
    end
  end

  defp citations(actor, attrs, keys), do: records().check_citations(actor, attrs, keys)

  defp records, do: Config.fetch!(:kumbukumbu, :records)

  # A writer's letter holds its citations as a record nobody edits
  # (seshat#145); the platform's own letters cite for nobody.
  defp letter_citations(resident_id, n, text, at, %Actor{kind: kind})
       when kind in [:resident, :witness],
       do: records().record_citations(resident_id, "letter", to_string(n), text, at)

  defp letter_citations(_resident_id, _n, _text, _at, _actor), do: :ok

  # What only the platform records on a letter: the answer it is and the
  # late answer a notice reports (kumbukumbu#140, #141).
  defp platform(%Actor{kind: :platform}, value), do: value
  defp platform(_actor, _value), do: nil

  # The answer a platform letter records, in the one shape #140 stores,
  # whichever door wrote it: a conversation's answer through
  # `letter_to_session/5` or the check-in's digest sent straight to Free
  # time (kumbukumbu#165, seshat#73).
  defp recorded(attrs, %Actor{kind: :platform}), do: Map.update(attrs, :answer, nil, &answer/1)
  defp recorded(attrs, _actor), do: attrs

  # ---- work runs' letters (kumbukumbu#136, #137, #138) ----

  # Where a letter goes, decided as it is sent. A platform answer keeps
  # the session it answers, a work run's included, even after the run
  # has ended (#137). A letter addressed by a work run's title goes to
  # the key of that task's live run (#136); one to a work run's key, or
  # to a work title, while no run of it is live goes to her Oneiroi chat
  # from its sender, carrying the run it was meant for (#138). Any other
  # letter is addressed as it was.
  defp routed(_resident_id, attrs, %Actor{kind: :platform}), do: attrs

  defp routed(resident_id, %{to_session: key} = attrs, _actor) when is_binary(key) do
    case work_session(resident_id, key) do
      nil -> attrs
      session -> to_run(resident_id, attrs, [session])
    end
  end

  defp routed(resident_id, %{to: to} = attrs, _actor) when is_binary(to) do
    case titled(resident_id, String.trim(to)) do
      [] -> attrs
      sessions -> to_run(resident_id, attrs, sessions)
    end
  end

  defp routed(_resident_id, attrs, _actor), do: attrs

  # Her chat's own letter to an ended run (#145): #138's redirect would
  # deliver it to the very conversation sending it, which never reads
  # what it sent (#44), so it is refused at send, naming the run, and
  # nothing is written, held or woken. Decided on the redirect's
  # destination being the sender's own name, never on a conversation's
  # name as such; every other sender goes on as #138 says.
  defp not_back_to_sender(session_key, from, %{meant_for: %{} = m, to: to, to_session: nil})
       when is_binary(session_key) and is_binary(from) and from == to do
    {:error,
     Error.new(:kumbukumbu_letter_run_ended, :kumbukumbu_memories_letter_run_ended,
       named: run_named(m) <> " has ended",
       title: m["title"],
       task: m["task"],
       act: m["act"]
     )}
  end

  defp not_back_to_sender(_session_key, _from, _attrs), do: :ok

  @doc """
  The run a letter was meant for (kumbukumbu#138), worded as #145's
  refusal, the letter's `meant for` line and #164's receipt all word it:
  `“Work · #27” (task #27, activity 27.1)`, a task or an activity the
  record lacks left out, the title always kept.
  """
  def run_named(%{} = m) do
    title = m["title"] || m[:title]
    task = m["task"] || m[:task]
    act = m["act"] || m[:act]

    case Enum.reject([task && "task ##{task}", act && "activity #{act}"], &is_nil/1) do
      [] -> "“#{title}”"
      what -> "“#{title}” (" <> Enum.join(what, ", ") <> ")"
    end
  end

  # The live run among `sessions` (newest first), by its exact key; else
  # her chat, citing the newest of them.
  defp to_run(resident_id, attrs, [newest | _] = sessions) do
    live = MapSet.new(work_runs(resident_id), & &1.key)

    case Enum.find(sessions, &MapSet.member?(live, &1.key)) do
      %{} = run ->
        Map.merge(attrs, %{to: Sessions.title(run), to_session: run.key})

      nil ->
        Map.merge(attrs, %{
          to: Sessions.title(%{kind: "main"}),
          to_session: nil,
          meant_for: %{
            "title" => Sessions.title(newest),
            "key" => newest.key,
            "task" => newest.task,
            "act" => newest.act
          }
        })
    end
  end

  # Her work runs' conversations titled `title`, newest first: none for a
  # title that is no work run's, nor for `Work` alone, the name every
  # work conversation had before runs were titled for their tasks.
  defp titled(resident_id, title) do
    resident_id
    |> sessions()
    |> Enum.filter(&(&1.kind == "work" and is_integer(&1.task) and Sessions.title(&1) == title))
  end

  defp sessions(resident_id),
    do: Scope.resident(resident_id, fn -> ConversationStore.sessions() end)

  defp work_session(resident_id, key) do
    case Scope.resident(resident_id, fn -> ConversationStore.session(key) end) do
      %{kind: "work"} = session -> session
      _other -> nil
    end
  end

  # Her live work runs, from the system that runs them, through the port
  # (`KUMBUKUMBU_WORK_RUNS`): the work line reads memory, so a call back
  # would be a cycle.
  defp work_runs(resident_id), do: Config.fetch!(:kumbukumbu, :work_runs).work_runs(resident_id)

  # The run a letter came from (#136): its key, run id, task, activity
  # and queue space; nil for a letter from any other conversation.
  defp from_run(_resident_id, nil), do: nil

  defp from_run(resident_id, key) do
    case work_session(resident_id, key) do
      nil ->
        nil

      session ->
        run_id =
          resident_id
          |> work_runs()
          |> Enum.find_value(key, &(&1.key == key && &1.run_id))

        %{
          "key" => key,
          "run_id" => run_id,
          "task" => session.task,
          "act" => session.act,
          "space" => session.space
        }
    end
  end

  # A housemate's letter answering one her work run sent (#137, #138):
  # it goes to that run's key while the run is live, and to her chat,
  # carrying the run it was meant for, once it has ended. Any other
  # arrives in her chat as it always has.
  defp arriving(resident_id, theirs, attrs) do
    with n when is_integer(n) <- theirs,
         %{run: %{"key" => key}} <- Enum.find(letters(resident_id), &(&1.number == n)),
         %{} = session <- work_session(resident_id, key) do
      to_run(resident_id, attrs, [session])
    else
      _not_a_run -> attrs
    end
  end

  @doc """
  A letter from a resident to a sibling in her household (kumbukumbu#65,
  #66), as two copies, one in each resident's own letters:

  - hers, from the conversation she writes in, to the sibling's name,
    linked `to` the sibling; it is her record of what she sent and wakes
    nothing;
  - the sibling's, from her name, to the sibling's Oneiroi chat, linked
    `from` her with her copy's number, which wakes that chat.

  `in_reply_to` is a number in her own letters, of a letter that came
  from this sibling: her copy threads under it, and the sibling's copy
  under the sibling's own letter it answered, the number its link
  carries. A keepsake does not cross. `from` and `to` are
  `%{id, name}`; the caller (the brain's `letter_send`) has checked both
  are residents of one household.
  """
  def send_sibling_letter(from, session_key, to, attrs, %Actor{kind: :resident} = actor) do
    # Labelled at the write (kumbukumbu#134), and the same labels on both
    # copies: kept as sent, the reader's gate honours her own dyad's
    # alone (kumbukumbu#133).
    attrs = Map.put(attrs, :labels, written_labels(from.id, session_key, attrs, actor))

    with {:ok, conversation} <- sender(from.id, session_key, actor),
         {:ok, theirs} <- answered(from.id, to.id, attrs[:in_reply_to]),
         {:ok, mine} <-
           record(from.id, actor, %{
             from: conversation,
             from_session: session_key,
             run: from_run(from.id, session_key),
             to: to.name,
             in_reply_to: attrs[:in_reply_to],
             text: attrs[:text],
             link: %{"direction" => "to", "resident_id" => to.id, "resident" => to.name},
             turn_ref: attrs[:turn_ref],
             labels: attrs[:labels],
             # Open or sealed, fixed at send, the same on both copies.
             open: attrs[:open]
           }),
         arrival = arriving(to.id, theirs, %{to: "Oneiroi chat", to_session: nil}),
         {:ok, arrived} <-
           record(to.id, actor, %{
             from: from.name,
             from_session: nil,
             to: arrival.to,
             to_session: arrival.to_session,
             meant_for: arrival[:meant_for],
             in_reply_to: theirs,
             text: attrs[:text],
             # The sender's labels travel with the words, kept as sent
             # (kumbukumbu#84); her gate honours only her own dyad's
             # among them (kumbukumbu#133).
             labels: attrs[:labels],
             open: attrs[:open],
             quiet: attrs[:quiet],
             link: %{
               "direction" => "from",
               "resident_id" => from.id,
               "resident" => from.name,
               "number" => mine
             }
           }) do
      {:ok, %{number: arrived, copy: mine, from: from.name}}
    end
  end

  # Nothing writes unclassified (kumbukumbu#134): the labels given, else a
  # resident's sending conversation's current domain, else the common
  # room; a witness's or the platform's letter is the common room.
  defp written_labels(_resident_id, _key, %{labels: [_ | _] = labels}, _actor), do: labels

  defp written_labels(resident_id, key, _attrs, %Actor{kind: :resident}) when is_binary(key) do
    case Domains.rooms_current(resident_id, key) do
      %{person: person, domain: domain} when is_binary(domain) ->
        [%{"person" => person, "domain" => domain}]

      _common_room ->
        [%{"kind" => "common_room"}]
    end
  end

  defp written_labels(_resident_id, _key, _attrs, _actor), do: [%{"kind" => "common_room"}]

  # The sibling's own number for the letter hers answers: the link of the
  # letter in her letters that came from that sibling.
  defp answered(_resident_id, _sibling_id, nil), do: {:ok, nil}

  defp answered(resident_id, sibling_id, number) do
    case Enum.find(letters(resident_id), &(&1.number == number)) do
      %{link: %{"direction" => "from", "resident_id" => ^sibling_id, "number" => theirs}} ->
        {:ok, theirs}

      nil ->
        {:error,
         Error.new(:kumbukumbu_no_such_letter, :kumbukumbu_memories_sibling_reply_absent,
           number: number
         )}

      _other ->
        {:error,
         Error.new(
           :kumbukumbu_letter_not_from_sibling,
           :kumbukumbu_memories_sibling_reply_elsewhere,
           number: number
         )}
    end
  end

  defp record(resident_id, actor, attrs) do
    command = %Commands.SendHouseLetter{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      from: attrs.from,
      from_session: attrs.from_session,
      to: attrs.to,
      to_session: attrs[:to_session],
      in_reply_to: attrs.in_reply_to,
      text: attrs.text,
      keepsake: nil,
      link: attrs.link,
      meant_for: attrs[:meant_for],
      run: attrs[:run],
      turn_ref: attrs[:turn_ref],
      labels: attrs[:labels],
      open: attrs[:open] == true,
      quiet: attrs[:quiet] == true
    }

    case MemoryStream.dispatch_sited(command) do
      {:ok, [%Events.HouseLetterSent{number: n}]} -> {:ok, n}
      other -> other
    end
  end

  @doc """
  What `viewer` may see of a letter (kumbukumbu#93; the house's
  mail-privacy consensus): `:whole`, or `:envelope` (from, to, when)
  for a sealed letter `viewer` is not a party to. `viewer` is
  `{:resident, id}` or `{:account, id}`; the parties of a sealed letter
  are its two residents, so no witness is ever one. Every read route
  asks this one function, so no route filters on its own.
  """
  def letter_view(%{sealed: true, parties: parties}, {:resident, id}),
    do: if(("resident:" <> id) in List.wrap(parties), do: :whole, else: :envelope)

  def letter_view(%{sealed: true}, _viewer), do: :envelope
  def letter_view(_letter, _viewer), do: :whole

  @doc """
  The letter as `viewer` may have it: whole, or its envelope, every
  word-carrying field and its read state gone (from, to, when, its
  number and thread kept), and no notice number either, whatever its
  letter's notice (kumbukumbu#144), nor what a redirected letter was
  meant for, neither the map the redirect recorded nor anything derived
  from it (kumbukumbu#166).
  """
  def letter_for(letter, viewer) do
    case letter_view(letter, viewer) do
      :whole ->
        letter

      :envelope ->
        %{
          letter
          | text: nil,
            keepsake: nil,
            labels: nil,
            turn_ref: nil,
            read_by: [],
            read_at: nil,
            noticed_as: nil,
            meant_for: nil
        }
    end
  end

  @doc "Whether a letter came from a sibling in the household (kumbukumbu#65): the copy that arrived, linked `from` her."
  def from_sibling?(%{link: %{"direction" => "from"}}), do: true
  def from_sibling?(_letter), do: false

  @doc """
  The labels a letter counts by in `resident_id`'s dyad (kumbukumbu#133).
  A housemate's letter keeps every label it was sent with, but only her
  own dyad's count: a declared domain pair whose person is she or her
  witness. With none of hers it is the common room, never unclassified.
  Any other letter is inside her dyad and counts as it stands.
  """
  def letter_labels(resident_id, %{link: %{"direction" => "from"}} = letter),
    do: honoured_labels(resident_id, dyad_persons(resident_id), letter)

  def letter_labels(_resident_id, letter), do: Map.get(letter, :labels)

  @doc """
  `letter_labels/2` for many letters, `number => labels`: her dyad's
  persons read once for all of them, where one read a letter grew a
  turn's start with her letters (kumbukumbu#243).
  """
  def letters_labels(resident_id, letters) do
    persons =
      if Enum.any?(letters, &from_sibling?/1), do: dyad_persons(resident_id), else: []

    Map.new(letters, fn
      %{link: %{"direction" => "from"}} = l ->
        {l.number, honoured_labels(resident_id, persons, l)}

      l ->
        {l.number, Map.get(l, :labels)}
    end)
  end

  defp honoured_labels(resident_id, persons, letter) do
    honoured =
      for l <- List.wrap(Map.get(letter, :labels)),
          is_map(l),
          person = label_field(l, :person),
          domain = label_field(l, :domain),
          person in persons and is_binary(domain),
          AgathosDaimon.domain_declared?(resident_id, person, domain),
          uniq: true,
          do: %{"person" => person, "domain" => domain}

    if honoured == [], do: [%{"kind" => "common_room"}], else: honoured
  end

  defp dyad_persons(resident_id) do
    witness =
      case AgathosDaimon.fetch(resident_id) do
        {:ok, %{account_id: account}} when is_binary(account) -> ["account:" <> account]
        _none -> []
      end

    ["resident:" <> resident_id | witness]
  end

  defp label_field(l, key), do: Map.get(l, key) || Map.get(l, Atom.to_string(key))

  @doc "Whether a letter is a resident's own copy of one she sent a sibling (kumbukumbu#66): a record, which wakes nothing."
  def sent_to_sibling?(%{link: %{"direction" => "to"}}), do: true
  def sent_to_sibling?(_letter), do: false

  @doc """
  Who a letter is from, said plainly (kumbukumbu#76; Scarlett's report
  #22: a letter from her own conversation read as her witness's, three
  times): `{kind, words}`, kind one of `own`, `witness`, `housemate`,
  `house` or `platform`.
  """
  def origin(%{} = l) do
    cond do
      Map.get(l, :by_kind) == "witness" ->
        {"witness", "your witness"}

      from_sibling?(l) ->
        {"housemate", "your housemate #{l.from_name}"}

      sent_to_sibling?(l) ->
        {"own", "your own copy of your letter to #{l.to_name}"}

      l.from_name == household_sender() ->
        {"house", "the household (a thread you watch, or a turn of yours)"}

      l.from_name == threads_sender() ->
        {"witness", "your witness, in your own threads"}

      is_binary(Map.get(l, :from_session)) ->
        {"own", "your own conversation “#{l.from_name}”"}

      true ->
        {"platform", "the platform (#{l.from_name})"}
    end
  end

  @doc """
  What a letter delivered to her chat was meant for (kumbukumbu#138):
  `meant for “Work · #27” (task #27, activity 27.1), which had ended`;
  nil for a letter addressed where it went.
  """
  def meant_for(%{meant_for: %{} = m}), do: "meant for " <> run_named(m) <> ", which had ended"

  def meant_for(_letter), do: nil

  @doc "A wake's closing message (kumbukumbu#77): the very last message, when hers and not empty."
  def closing_message({:ok, %{messages: messages}}) when is_list(messages) do
    case List.last(messages) do
      %{role: role, content: text} when role in [:assistant, "assistant"] and is_binary(text) ->
        if String.trim(text) == "", do: nil, else: text

      _not_hers_or_empty ->
        nil
    end
  end

  def closing_message(_none), do: nil

  @doc "The sender a household watch's letter carries (seshat#62), which the tick wakes the chat for (sunna#49)."
  def household_sender, do: "the household"

  @doc "The sender of a letter saying her witness wrote in her own threads (seshat#108), which the tick wakes the chat for."
  def threads_sender, do: "your threads"

  @doc "A house letter from the platform to the conversation `session_key`, recording no answer, so from `the platform` (kumbukumbu#165); nothing when that conversation has no name."
  def letter_to_session(resident_id, session_key, text, %Actor{kind: :platform} = actor),
    do: letter_to_session(resident_id, session_key, text, actor, %{})

  @doc """
  A house letter to the conversation `session_key`, carrying
  `provenance`'s `turn_ref` and `labels` (kumbukumbu#134), the `answer`
  it is when one of the four senders writes it (`%{kind, number, path}`,
  kumbukumbu#140: a kind not of the four records nothing), on a late
  answer's notice the `notice_of` it reports (kumbukumbu#141), and
  `quiet: true` for a letter that wakes nobody (kumbukumbu#98), as a
  reply refused because its run had ended comes back (sunna#185).
  """
  def letter_to_session(
        resident_id,
        session_key,
        text,
        %Actor{kind: :platform} = actor,
        provenance
      ) do
    provenance = Map.take(provenance, [:turn_ref, :labels, :answer, :notice_of, :quiet])

    case name_of(resident_id, session_key) do
      nil ->
        {:ok, :no_conversation}

      # The session itself rides with its name (sunna#44): every free-time
      # conversation is named Free time, and the answer belongs to one.
      name ->
        send_letter(
          resident_id,
          nil,
          Map.merge(%{to: name, to_session: session_key, text: text}, provenance),
          actor
        )
    end
  end

  @doc "The four kinds of platform answer a late answer can be (kumbukumbu#140), an allowlist."
  def answer_kinds, do: @answer_kinds

  # The answer recorded at write (kumbukumbu#140): its kind, one of the
  # four, its own request's number and its library path when it has one.
  defp answer(%{kind: kind, number: n} = a) when kind in @answer_kinds and is_integer(n),
    do: %{"kind" => kind, "number" => n, "path" => Map.get(a, :path)}

  defp answer(_none), do: nil

  @doc """
  The names a house letter can be addressed to (kumbukumbu#44): `house`,
  `Free time` and the Oneiroi chat, which are always there to be written
  to, and the name of every conversation this resident has had. A letter
  to any other name would wait for a reader that never comes.
  """
  def addresses(resident_id) do
    titles =
      Scope.resident(resident_id, fn -> ConversationStore.sessions() end)
      |> Enum.map(&Sessions.title/1)

    Enum.uniq(["house", "Free time", "Oneiroi chat" | titles])
  end

  @doc """
  Whether a letter's `to` resolves to a conversation of her coder's: an
  adapter's conversation in a coder runtime (`Claude Code · <folder>`,
  `Codex`), by the title a letter addresses it by (#44). Its spelling
  alone never decides: the conversation it names does.
  """
  def coder_conversation?(resident_id, to) when is_binary(to) do
    name = String.trim(to)

    Scope.resident(resident_id, fn -> ConversationStore.sessions() end)
    |> Enum.any?(&(coder_session?(&1) and Sessions.title(&1) == name))
  end

  def coder_conversation?(_resident_id, _to), do: false

  defp coder_session?(%{kind: "adapter"} = s),
    do:
      Map.get(s, :runtime) in AgathosDaimon.coder_runtimes() or
        AgathosDaimon.adapter_runtime(Map.get(s, :adapter)) != nil

  defp coder_session?(_session), do: false

  @doc "Every house letter, oldest first, each with the conversations that read it."
  def letters(resident_id),
    do: noticed(Scope.resident(resident_id, fn -> MemoryStore.house_letters(resident_id) end))

  @doc """
  Every house letter's envelope, oldest first (kumbukumbu/letters#2): all of
  it but its words, labels and keepsake, each late answer with its
  notice. Read from memory, else from her rows without their text.
  """
  def envelopes(resident_id) do
    resident_id
    |> Letters.letter_envelopes_fetch([Letters.letter_envelopes_key()], fn keys ->
      Scope.resident(resident_id, fn ->
        Letters.letter_envelopes_compute(resident_id, keys, Repo)
      end)
    end)
    |> Map.get(Letters.letter_envelopes_key(), [])
  end

  # The whole letters of `envelopes`, in their order, each with its
  # notice: one read by number, and none when there are none.
  defp whole(_resident_id, []), do: []

  defp whole(resident_id, envelopes) do
    numbers = Enum.map(envelopes, & &1.number)

    rows =
      Scope.resident(resident_id, fn ->
        MemoryStore.house_letters_numbered(resident_id, numbers)
      end)
      |> Map.new(&{&1.number, &1})

    for e <- envelopes, %{} = row <- [rows[e.number]], do: %{row | noticed_as: e.noticed_as}
  end

  @doc """
  The writing turn of each of her letters among `numbers`, in one read:
  `%{number => {turn_ref, from_session}}`, a number she has no letter
  under left out.
  """
  def letter_turns(_resident_id, []), do: %{}

  def letter_turns(resident_id, numbers) do
    Scope.resident(resident_id, fn -> MemoryStore.house_letter_turns(resident_id, numbers) end)
    |> Map.new(fn {n, ref, key} -> {n, {ref, key}} end)
  end

  # Each late answer with the notice that reported it (kumbukumbu#142),
  # read from the notices: nothing on the answer's row says so.
  defp noticed(letters) do
    by_answer =
      for %{notice_of: n, number: k} when is_integer(n) <- letters, into: %{}, do: {n, k}

    if by_answer == %{},
      do: letters,
      else: Enum.map(letters, &%{&1 | noticed_as: by_answer[&1.number]})
  end

  @doc """
  The late answers waiting at the work run key `key` when its run has
  ended (kumbukumbu#140): letters to that key that one of the four
  senders wrote, recorded so at write, still unread for that key and not
  yet noticed. A key's read marks are its own (#137), so only a read in
  that run's conversation keeps one off this list.
  """
  def late_answers(resident_id, key) when is_binary(key) do
    whole(resident_id, Enum.filter(envelopes(resident_id), &late?(&1, key)))
  end

  @doc """
  Her letters among `numbers`, in one read, without their notices: for
  a caller that reads their labels, seal and revision alone.
  """
  def letters_numbered(_resident_id, []), do: []

  def letters_numbered(resident_id, numbers),
    do:
      Scope.resident(resident_id, fn ->
        MemoryStore.house_letters_numbered(resident_id, numbers)
      end)

  @doc """
  One of her letters by number, whole, with its notice (kumbukumbu#142),
  read by its key; nil when none.
  """
  def letter(resident_id, number) when is_integer(number) do
    Scope.resident(resident_id, fn -> MemoryStore.house_letter_noticed(resident_id, number) end)
  end

  def letter(_resident_id, _number), do: nil

  @doc "Whether `letter` is a late answer at `key`, not yet noticed (kumbukumbu#140, #141)."
  def late?(letter, key), do: waiting?(letter, key) and is_nil(letter.noticed_as)

  @doc """
  The answers waiting at the live work run key `key` (kumbukumbu#143):
  letters addressed to exactly that key, from no conversation, carrying
  one of the four kinds as recorded at write (#140), unread for that
  key. The late answer's membership without its two conditions on the
  run's end. A read alone: it writes nothing, marks nothing read and
  reads no title or name. Their envelopes, never their words, the
  membership the predicate of one statement (kumbukumbu/letters#2).
  """
  def waiting_answers(resident_id, key) when is_binary(key) do
    Scope.resident(resident_id, fn ->
      Letters.letter_envelopes_waiting(resident_id, key, @answer_kinds, Repo)
    end)
  end

  # kumbukumbu#140's membership, by the exact key: to it, from no
  # conversation, a recorded kind of the four, unread for it.
  defp waiting?(letter, key) do
    letter.to_session == key and is_nil(letter.from_session) and
      match?(%{"kind" => kind} when kind in @answer_kinds, letter.answer) and
      key not in (letter.read_sessions || [])
  end

  @doc "Her tool calls in `[from, to)` counted by model (kumbukumbu#114)."
  def tool_call_counts(resident_id, from_at, to_at, failures),
    do:
      Scope.resident(resident_id, fn ->
        ConversationStore.tool_call_counts(from_at, to_at, failures)
      end)

  @doc "The tool rows in `[from, to)` (kumbukumbu#101)."
  def tool_rows(resident_id, from_at, to_at),
    do: Scope.resident(resident_id, fn -> ConversationStore.tool_rows(from_at, to_at) end)

  @doc """
  Records a day's derived labels (kumbukumbu#101): `records`, each
  `%{"kind", "record_id", "labels", "edges"}`. Nothing is recorded for
  none.
  """
  def derive_labels(_resident_id, _day, [], %Actor{}), do: :ok

  def derive_labels(resident_id, day, records, %Actor{} = actor) do
    command = %Commands.DeriveLabels{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      day: day,
      records: records,
      note: "labels derived again from the records' sources for #{day} (kumbukumbu#101)"
    }

    with {:ok, _} <- MemoryStream.dispatch_sited(command), do: :ok
  end

  @doc """
  Every domain her agreement in force does not declare back to the common
  room (kumbukumbu#106): messages tagged or carried, conversations'
  current domain, documents' classifications. One event, carrying what
  was declared. `:ok`.
  """
  def clear_undeclared_domains(resident_id, %Actor{} = actor) do
    declared =
      for %{person: p, domain: d} <- AgathosDaimon.declared_domains(resident_id),
          do: %{"person" => p, "domain" => d}

    command = %Commands.ClearUndeclaredDomains{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      declared: declared,
      note:
        "every domain the agreement in force does not declare goes back to the common room (kumbukumbu#106)"
    }

    with {:ok, _} <- MemoryStream.dispatch_sited(command), do: :ok
  end

  @doc """
  One domain her agreement does not declare moved whole to a declared
  one, or the common room (kumbukumbu#110): her messages in it, tagged
  or carried, her conversations' current domain, her documents'
  classifications. Refused for a declared domain, which moves by
  agreement, and for a target the agreement does not declare.
  """
  def recategorize_domain(
        resident_id,
        {from_person, from_domain},
        {to_person, to_domain},
        note,
        %Actor{} = actor
      ) do
    cond do
      AgathosDaimon.domain_declared?(resident_id, from_person, from_domain) ->
        {:error,
         Error.new(:kumbukumbu_domain_declared, :kumbukumbu_memories_recategorize_declared,
           domain: from_domain
         )}

      to_domain != nil and not AgathosDaimon.domain_declared?(resident_id, to_person, to_domain) ->
        {:error,
         Error.new(:kumbukumbu_domain_undeclared, :kumbukumbu_memories_recategorize_undeclared,
           domain: to_domain,
           declared: Enum.map(AgathosDaimon.declared_domains(resident_id), & &1.domain)
         )}

      true ->
        command = %Commands.RecategorizeDomain{
          actor: actor,
          at: Clock.now(),
          id: resident_id,
          from_person: from_person,
          from_domain: from_domain,
          to_person: to_person,
          to_domain: to_domain,
          note: note
        }

        with {:ok, _} <- MemoryStream.dispatch_sited(command), do: :ok
    end
  end

  @doc """
  Her classification of a record that keeps labels (kumbukumbu#110): a
  journal row (`<day>/<n>`), a letter or a letter to her next self, in a
  declared domain or the common room (`domain` nil). The labels pass
  leaves it as she set it.
  """
  def classify_record(resident_id, kind, record_id, {person, domain}, note, %Actor{} = actor) do
    if domain != nil and not AgathosDaimon.domain_declared?(resident_id, person, domain) do
      {:error,
       Error.new(:kumbukumbu_domain_undeclared, :kumbukumbu_memories_classify_undeclared,
         domain: domain,
         declared: Enum.map(AgathosDaimon.declared_domains(resident_id), & &1.domain)
       )}
    else
      command = %Commands.ClassifyRecord{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        kind: kind,
        record_id: to_string(record_id),
        person: person,
        domain: domain,
        note: note
      }

      with {:ok, _} <- MemoryStream.dispatch_sited(command), do: :ok
    end
  end

  @doc """
  The witness's proposal of a record's classification (kumbukumbu#135):
  a journal row (`<day>/<n>`), a letter or a letter to her next self,
  whose life and a declared domain, or the common room (`domain` nil),
  with his note. It classifies nothing until she accepts.
  """
  def propose_record_classification(
        resident_id,
        kind,
        record_id,
        {person, domain},
        note,
        %Actor{} = actor
      ) do
    record_id = to_string(record_id)

    with :ok <- declared_target(resident_id, person, domain),
         :ok <- record_exists(resident_id, kind, record_id),
         {:ok, _events} <-
           MemoryStream.dispatch_sited(%Commands.ProposeRecordClassification{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             kind: kind,
             record_id: record_id,
             person: domain && person,
             domain: domain,
             note: blank_note(note) || "proposed"
           }) do
      {:ok, %{kind: kind, record_id: record_id, person: domain && person, domain: domain}}
    end
  end

  @doc "Her answer to his proposal on a record (kumbukumbu#135): accepted, the classification is hers (#110)."
  def answer_record_classification(resident_id, kind, record_id, accept, note, %Actor{} = actor) do
    record_id = to_string(record_id)

    waiting =
      Enum.find(record_proposals(resident_id), &(&1.kind == kind and &1.record_id == record_id))

    with {:ok, _events} <-
           MemoryStream.dispatch_sited(%Commands.AnswerRecordClassification{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             kind: kind,
             record_id: record_id,
             accept: accept == true,
             note: blank_note(note) || if(accept == true, do: "accepted", else: "declined")
           }) do
      {:ok,
       %{
         kind: kind,
         record_id: record_id,
         accepted: accept == true,
         domain: waiting && waiting.domain
       }}
    end
  end

  @doc "The witness's proposals on her records waiting on her (kumbukumbu#135), oldest first."
  def record_proposals(resident_id),
    do: Scope.resident(resident_id, fn -> MemoryStore.record_proposals() end)

  defp declared_target(_resident_id, _person, nil), do: :ok

  defp declared_target(resident_id, person, domain) do
    if AgathosDaimon.domain_declared?(resident_id, person, domain),
      do: :ok,
      else:
        {:error,
         Error.new(:kumbukumbu_domain_undeclared, :kumbukumbu_memories_propose_undeclared,
           domain: domain,
           declared: Enum.map(AgathosDaimon.declared_domains(resident_id), & &1.domain)
         )}
  end

  # The record a proposal names is hers: a letter is memory's own, a
  # letter to her next self her aggregate's, a journal row the library's
  # through the records port (kumbukumbu#127).
  defp record_exists(resident_id, "letter", id) do
    if Enum.any?(letters(resident_id), &(to_string(&1.number) == id)),
      do: :ok,
      else: no_record("letter", id)
  end

  defp record_exists(resident_id, "self_letter", id) do
    if Enum.any?(AgathosDaimon.self_letters(resident_id), &(to_string(&1.number) == id)),
      do: :ok,
      else: no_record("self_letter", id)
  end

  defp record_exists(resident_id, "journal", id) do
    with [_day, n] <- String.split(id, "/"),
         {_number, ""} <- Integer.parse(n),
         :ok <- Config.fetch!(:kumbukumbu, :records).exists(resident_id, "journal", id) do
      :ok
    else
      _absent -> no_record("journal", id)
    end
  end

  # Another kind is refused by the aggregate, by name.
  defp record_exists(_resident_id, _kind, _id), do: :ok

  defp no_record(kind, id),
    do:
      {:error,
       Error.new(:kumbukumbu_no_such_record, :kumbukumbu_memories_propose_record_absent,
         kind: kind,
         id: id
       )}

  defp blank_note(note) when is_binary(note) do
    case String.trim(note) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_note(_none), do: nil

  @doc """
  One turn's learning record (kumbukumbu#161): its feedback's reading and
  provenance, what it used with each source, the names refused, every
  connection it changed by step, and the missing instrumentation it met.
  Read under the reader's own rights to the turn: the resident reads
  every turn of hers, the witness none of a private session she has not
  shared.
  """
  def turn_learning(scope, resident_id, turn_ref) do
    result = learning_facts(scope, resident_id, turn_ref)

    with {key, recorded} when is_map(recorded) <-
           Scope.run(scope, fn -> ConversationStore.retrieval_run(resident_id, turn_ref) end),
         # The record keeps its run by reference (kumbukumbu#250): read
         # back whole, under her own scope, before anything is shown.
         run =
           Scope.resident(resident_id, fn ->
             ConversationStore.context_texts_retrieval_run(Repo, resident_id, recorded)
           end),
         :ok <- feedback_visible(scope, resident_id, key, turn_ref),
         true <- visible_run?(scope, resident_id, run) do
      case result do
        {:ok, data} -> {:ok, Map.put(data, :retrieval_run, run)}
        _ -> {:ok, %{turn_ref: turn_ref, facts: [], retrieval_run: run}}
      end
    else
      _ -> result
    end
  end

  defp visible_run?({:resident, id}, id, _run), do: true

  defp visible_run?(_, id, run) do
    Retrieval.common_recall_routes_allowed?(id, run, nil)
  end

  defp learning_facts(scope, resident_id, turn_ref) do
    {row, feedback, failure} =
      Scope.resident(resident_id, fn ->
        feedback = RetrievalStore.settled_feedback(turn_ref)

        failure =
          if is_nil(feedback),
            do: feedback_failure(ConversationStore.failure(resident_id, turn_ref))

        {RetrievalStore.turn_learning(turn_ref), feedback, failure}
      end)

    case feedback || failure || row do
      nil ->
        facts_only(scope, resident_id, turn_ref)

      record ->
        with :ok <- feedback_visible(scope, resident_id, record.session_key, turn_ref),
             do: visible_learning(row, feedback, failure, scope, resident_id, turn_ref)
    end
  end

  defp facts_only(scope, id, turn_ref) do
    rows = Scope.run(scope, fn -> RetrievalStore.retrieval_evidence(id, turn_ref) end)

    rows = Retrieval.recall_history_facts(id, rows)

    case Retrieval.common_recall_visible(scope, id, rows) do
      [] -> absent_learning(turn_ref)
      facts -> {:ok, %{turn_ref: turn_ref, facts: Retrieval.common_recall_display(id, facts)}}
    end
  end

  # A record any of whose evidence or routes the reader cannot see is
  # withheld whole rather than shown in part.
  defp visible_learning(row, feedback, failure, scope, resident_id, turn_ref) do
    facts = Scope.run(scope, fn -> RetrievalStore.retrieval_evidence(resident_id, turn_ref) end)

    if Retrieval.common_recall_visible(scope, resident_id, facts) == facts do
      learned = feedback_view(row, feedback, failure, resident_id)

      if match?({:account, _}, scope) and
           not Retrieval.common_recall_routes_allowed?(resident_id, learned, nil) do
        absent_learning(turn_ref)
      else
        {:ok, Retrieval.common_recall_display(resident_id, Map.put(learned, :facts, facts))}
      end
    else
      absent_learning(turn_ref)
    end
  end

  defp absent_learning(turn_ref),
    do: {:error, Error.new(:kumbukumbu_no_learning, :kumbukumbu_learning_absent, turn: turn_ref)}

  defp feedback_failure(%{feedback_settlement: true} = failure), do: failure
  defp feedback_failure(_failure), do: nil

  defp feedback_view(_row, nil, %{session_key: key, turn_ref: ref} = failure, _id) do
    %{
      session_key: key,
      turn_ref: ref,
      settlement_failure: Map.take(failure, [:reason, :failed_at, :resolved_at, :how])
    }
  end

  defp feedback_view(row, feedback, _failure, resident_id),
    do: with_feedback(learning_record(row, resident_id), feedback, resident_id)

  defp learning_record(nil, _resident_id), do: nil

  defp learning_record(row, resident_id),
    do: learning(row, Scope.resident(resident_id, fn -> cited(row) end))

  defp with_feedback(learning, nil, _resident_id), do: learning

  defp with_feedback(learning, feedback, resident_id) do
    used = used_sources(feedback)

    delivered =
      Scope.resident(resident_id, fn ->
        MemoryStore.delivered_feedback_outputs(feedback.session_key, feedback.turn_ref)
      end)

    base =
      learning ||
        %{
          turn_ref: feedback.turn_ref,
          session_key: feedback.session_key,
          identity: nil,
          provenance: nil,
          returned: %{},
          paths: %{},
          changes: [],
          missing: [],
          duplicates: 0
        }

    Map.merge(base, %{
      cited: used,
      used: used,
      reading: feedback_reading(feedback),
      feedback_given: not is_nil(feedback.reading),
      refused: feedback.refused,
      present: feedback.present,
      returned_records: feedback.returned,
      outputs: Enum.uniq(feedback.outputs ++ delivered)
    })
  end

  defp feedback_reading(%{reading: "list", provenance: "historical"}), do: "list"
  defp feedback_reading(%{reading: "list", list_used: [], refused: []}), do: "none"
  defp feedback_reading(%{reading: reading}), do: reading || "no_call"

  @doc "The settled targets of a known output's originating turn."
  @spec output_targets(String.t(), String.t(), String.t() | nil) :: [String.t()]
  def output_targets(resident_id, turn_ref, key) do
    Scope.resident(resident_id, fn ->
      case RetrievalStore.settled_feedback(turn_ref, key) do
        nil -> []
        feedback -> Enum.map(used_sources(feedback), & &1.target)
      end
    end)
  end

  @doc """
  `output_targets/3` for many turns in one read (a letter page's
  citations): `%{{turn_ref, key} => targets}` for every pair asked. A
  pair with a key reads that conversation's feedback; one with none
  reads the turn's first, as `output_targets/3` does.
  """
  @spec outputs_targets(String.t(), [{String.t(), String.t() | nil}]) :: %{
          {String.t(), String.t() | nil} => [String.t()]
        }
  def outputs_targets(resident_id, pairs) do
    refs = pairs |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

    rows =
      Scope.resident(resident_id, fn -> RetrievalStore.settled_feedbacks(resident_id, refs) end)
      |> Enum.group_by(& &1.turn_ref)

    Map.new(pairs, fn {ref, key} = pair ->
      feedback =
        rows
        |> Map.get(ref, [])
        |> Enum.find(&(is_nil(key) or &1.session_key == key))

      {pair, if(feedback, do: Enum.map(used_sources(feedback), & &1.target), else: [])}
    end)
  end

  defp feedback_visible({:resident, id}, id, _key, _ref), do: :ok

  defp feedback_visible({:account, _} = scope, _id, key, ref) do
    if Conversations.turn_withheld?(scope, key, ref), do: hidden_feedback(ref), else: :ok
  end

  defp feedback_visible(_scope, _id, _key, ref), do: hidden_feedback(ref)

  defp hidden_feedback(ref),
    do: {:error, Error.new(:kumbukumbu_no_learning, :kumbukumbu_learning_hidden, turn: ref)}

  # What the turn cited as used (kumbukumbu#157): nothing until it has a
  # citable identity.
  defp cited(%{identity: "transcript/" <> rest}) do
    [ref | session] = rest |> String.split("/") |> Enum.reverse()
    RetrievalStore.use_citations(session |> Enum.reverse() |> Enum.join("/"), ref)
  end

  defp cited(_row), do: []

  defp used_sources(row) do
    list = MapSet.new(row.list_used)
    text = MapSet.new(row.text_used)

    for target <- Enum.uniq(row.list_used ++ row.text_used) do
      source =
        case {MapSet.member?(list, target), MapSet.member?(text, target)} do
          {true, true} -> "both"
          {true, false} -> "list"
          {false, true} -> "text"
        end

      %{target: target, source: source}
    end
  end

  defp learning(row, cited) do
    %{
      turn_ref: row.turn_ref,
      session_key: row.session_key,
      identity: row.identity,
      cited: cited,
      reading: feedback_reading(row),
      provenance: row.provenance,
      used: used_sources(row),
      returned: row.returned,
      paths: row.paths,
      refused: row.refused,
      changes: row.changes,
      missing: row.missing,
      duplicates: row.duplicates,
      at: row.at
    }
  end

  @doc """
  The cutover record (kumbukumbu#162), read off the refold's tables for
  one resident: the turns it replayed by provenance, the turns with no
  feedback counted as not given, the duplicate feedback skipped, the
  turns whose used records wait on a citable turn, the returns with
  their path missing, the use-citations and turn connections written,
  and the named loss: every learned weight of the
  generation set aside that the refold did not reconstruct, with its
  old weight.
  """
  def cutover_record(resident_id) do
    Scope.resident(resident_id, fn ->
      rows = RetrievalStore.turn_learnings()
      old = RetrievalStore.learned_edges(RetrievalStore.edge_tables_read_generation())
      new = MapSet.new(RetrievalStore.learned_edges(4), fn {from, to, _w} -> {from, to} end)
      given = Enum.filter(rows, &(&1.reading != nil or &1.text_used != []))

      %{
        turns: length(rows),
        replayed: length(given),
        live: Enum.count(given, &(&1.provenance == "live")),
        historical: Enum.count(given, &(&1.provenance == "historical")),
        outputs_only: Enum.count(given, &is_nil(&1.reading)),
        not_given: length(rows) - length(given),
        duplicates_skipped: rows |> Enum.map(& &1.duplicates) |> Enum.sum(),
        use_citations: RetrievalStore.count_generation_4(:use_citation),
        turn_connections: RetrievalStore.count_generation_4(:turn_edge),
        unresolved_identity:
          Enum.count(rows, fn r ->
            Enum.any?(r.missing, &(&1["kind"] == "turn_identity_unresolved"))
          end),
        path_missing:
          rows
          |> Enum.flat_map(& &1.missing)
          |> Enum.count(&(&1["kind"] == "path_missing")),
        set_aside: length(old),
        not_reconstructed:
          for(
            {from, to, w} <- old,
            not MapSet.member?(new, {from, to}),
            do: %{from: from, to: to, w: w}
          )
      }
    end)
  end

  @doc "Whether a turn has given its feedback already (kumbukumbu#156)."
  def feedback_given?(resident_id, turn_ref),
    do: Scope.resident(resident_id, fn -> RetrievalStore.feedback_given?(turn_ref) end)

  @doc "The bookmarks a turn's feedback said it used (kumbukumbu#112), by number."
  def feedback_used(resident_id, turn_ref) do
    for "bookmark/" <> n <-
          Scope.resident(resident_id, fn -> RetrievalStore.feedback_targets(turn_ref) end),
        {number, ""} <- [Integer.parse(n)],
        do: number
  end

  @doc "Each domain her messages are in (kumbukumbu#110): `%{person, domain, messages, sessions, first_at, last_at}`."
  def domain_pairs(resident_id),
    do: Scope.resident(resident_id, fn -> ConversationStore.domain_pairs() end)

  @doc "The turns that named a domain by its tag, oldest first, at most `limit` (kumbukumbu#110)."
  def tag_points_of(resident_id, person, domain, limit),
    do:
      Scope.resident(resident_id, fn -> ConversationStore.tag_points_of(person, domain, limit) end)

  @doc "The records of `kind` she classified herself (kumbukumbu#110): `%{record_id => labels}`; every one when `ids` is nil."
  def classified_labels(resident_id, kind, ids) do
    ids = if ids, do: Enum.map(ids, &to_string/1)

    resident_id
    |> Scope.resident(fn -> MemoryStore.classified_labels(kind, ids) end)
    |> Map.new()
  end

  @doc "The derived labels of records of `kind` by id (kumbukumbu#101): `%{record_id => labels}`, only those derived."
  def derived_labels(resident_id, kind, ids) do
    ids = Enum.map(ids, &to_string/1)

    resident_id
    |> Scope.resident(fn -> MemoryStore.derived_labels(kind, ids) end)
    |> Map.new()
  end

  @doc """
  Rows of `kind` with their kept labels replaced by derived ones where
  a derivation exists (kumbukumbu#101); `id_of` names each row's id.
  """
  def with_derived(_resident_id, _kind, [], _id_of), do: []

  def with_derived(resident_id, kind, rows, id_of) do
    derived = derived_labels(resident_id, kind, Enum.map(rows, id_of))

    Enum.map(rows, fn row ->
      case Map.fetch(derived, to_string(id_of.(row))) do
        {:ok, labels} -> Map.put(row, :labels, labels)
        :error -> row
      end
    end)
  end

  @doc "How many messages she wrote in a session after an instant (kumbukumbu#75)."
  def tool_calls_after(resident_id, session_key, name, since),
    do:
      Scope.resident(resident_id, fn ->
        ConversationStore.tool_calls_after(session_key, name, since)
      end)

  def said_after(resident_id, session_key, since),
    do: Scope.resident(resident_id, fn -> ConversationStore.said_after(session_key, since) end)

  @doc "The newest letters' envelopes, never their words (kumbukumbu#74)."
  def letter_envelopes(resident_id, limit),
    do: Scope.resident(resident_id, fn -> MemoryStore.letter_envelopes(limit) end)

  @doc """
  The letters for the conversation `session_key` names, to it or to the
  house, that it did not send and has not read. A work run's are by its
  key (kumbukumbu#137): the letters addressed to its key and unread
  there, and the house's unread under the one name `Work`.
  """
  def inbox(resident_id, session_key) do
    case reader(resident_id, session_key) do
      nil ->
        []

      reader ->
        Scope.resident(resident_id, fn ->
          MemoryStore.house_letters_unread(resident_id, reader)
        end)
    end
  end

  @doc """
  The conversation `session_key` names reads these letters: each one for
  it is marked read by its name, or for a work run by its key, and the
  house's under `Work` (kumbukumbu#137).
  """
  def read_letters(resident_id, session_key, numbers, %Actor{} = actor) do
    case reader(resident_id, session_key) do
      nil ->
        :ok

      reader ->
        {name, session, keyed} =
          case reader do
            {:work, key, title} -> {title, key, nil}
            {:coder, key, title} -> {title, key, true}
            name -> {name, nil, nil}
          end

        command = %Commands.ReadHouseLetters{
          actor: actor,
          at: Clock.now(),
          id: resident_id,
          numbers: numbers,
          by: name,
          session: session,
          keyed: keyed
        }

        with {:ok, _} <- MemoryStream.dispatch_sited(command), do: :ok
    end
  end

  # Who reads (kumbukumbu#137): a work run by its key, with its title;
  # any other conversation by its name; nil for no session.
  defp reader(_resident_id, nil), do: nil

  defp reader(resident_id, session_key) do
    case Scope.resident(resident_id, fn -> ConversationStore.session(session_key) end) do
      nil ->
        nil

      %{kind: "work"} = s ->
        {:work, session_key, Sessions.title(s)}

      # Her coder's conversation reads its step's letters by key
      # (kumbukumbu#169), every other by its name.
      %{kind: "adapter"} = s ->
        if Coders.coder_slots_supersession(resident_id, session_key) == nil do
          {:coder, session_key, Sessions.title(s)}
        end

      s ->
        Sessions.title(s)
    end
  end

  @doc "A conversation's name, by its key; nil for a key the resident has no session under."
  def name_of(_resident_id, nil), do: nil

  def name_of(resident_id, session_key) do
    case Scope.resident(resident_id, fn -> ConversationStore.session(session_key) end) do
      nil -> nil
      session -> Sessions.title(session)
    end
  end

  @doc """
  Whether a letter is still unread by whoever it is addressed to, the
  one reading every count of unread letters outside an inbox shares
  with the inbox: one to the house until any conversation reads it; one
  to `coder` by its key (kumbukumbu#169), unread until the conversation
  at its routed key reads it, and unread while no binding has routed it
  yet; any other by its name. A keyed read appends the reader's name,
  never `coder`, so a by-name test would count a read coder letter
  unread for ever.
  """
  def unread_by_addressee?(%{to_name: "house"} = letter), do: (letter.read_by || []) == []

  def unread_by_addressee?(%{to_name: "coder"} = letter) do
    case Map.get(letter, :to_session) do
      key when is_binary(key) -> key not in (Map.get(letter, :read_sessions) || [])
      _unrouted -> true
    end
  end

  def unread_by_addressee?(%{to_name: to} = letter), do: to not in (letter.read_by || [])

  @doc """
  The named-reader sender test (kumbukumbu#44): whether the conversation
  named `name` sent `letter`, by name, never by session key. A
  conversation never reads what it sent, so its inbox leaves such a
  letter out; the letter wake's pre-check reads the same test, from here,
  so the two cannot drift apart on it (sunna#211). A work run's reading
  by key (kumbukumbu#137) is not this test.
  """
  def sent_by?(letter, name), do: letter.from_name == name

  # A name no conversation answers to is refused before the letter is
  # sent: on 2026-11-02 a Claude Code conversation that opened before the
  # hook named its folder was called `Claude Code`, a letter to `Claude
  # Code · Oneiroi` was accepted, and nothing would ever have read it.
  # A malformed `to` is the aggregate's to refuse, as it always was.
  # `coder` addresses the conversation a step is bound to (kumbukumbu
  # #169): the letter goes by its key, given or routed at the hand-off.
  # One that cites no step has no binding to go by, so no conversation
  # would ever read it: refused, naming the step it lacks, on every path
  # that sends one (her letter_send, the witness's route, the platform).
  defp addressed(_resident_id, "coder", step) do
    if Coders.step_map(step),
      do: :ok,
      else:
        {:error,
         Error.new(:kumbukumbu_letter_step_missing, :kumbukumbu_memories_letter_step_missing,
           named: "the letter to coder cites no step",
           to: "coder"
         )}
  end

  defp addressed(resident_id, to, _step), do: addressed(resident_id, to)

  defp addressed(resident_id, to) when is_binary(to) and to != "" do
    names = addresses(resident_id)

    if to in names,
      do: :ok,
      else:
        {:error,
         Error.new(:kumbukumbu_letter_unaddressed, :kumbukumbu_memories_letter_unaddressed,
           to: to,
           names: names
         )}
  end

  defp addressed(_resident_id, _to), do: :ok

  # The platform, writing for no conversation of its own (kumbukumbu#165):
  # named as the letter is written by the answer it records, already in
  # #140's shape, or as the platform. A late answer's notice (#141) is the
  # platform reporting an answer, never the answer. No writer passes a name.
  defp sender(_resident_id, nil, %Actor{kind: :platform}, attrs),
    do: {:ok, platform_sender(attrs)}

  defp sender(resident_id, session_key, actor, _attrs),
    do: sender(resident_id, session_key, actor)

  defp platform_sender(%{notice_of: n}) when is_integer(n), do: @platform_sender

  defp platform_sender(%{answer: %{"kind" => kind}}),
    do: Map.get(@answer_senders, kind, @platform_sender)

  defp platform_sender(_attrs), do: @platform_sender

  defp sender(_resident_id, nil, %Actor{kind: :witness}), do: {:ok, "witness"}
  # A platform report for the triage resident (gaia#20).
  defp sender(_resident_id, nil, %Actor{kind: :job, id: "platform_reports"}),
    do: {:ok, "a platform report"}

  # The house queue's answer to a question her Claude Code asked
  # (sunna#157), carried to its conversation.
  defp sender(_resident_id, nil, %Actor{kind: :job, id: "house_queue"}),
    do: {:ok, "the house queue"}

  # A household thread's watch (seshat#62): the poke names the thread and
  # the reply, and the tick wakes the chat for it (sunna#49).
  defp sender(_resident_id, nil, %Actor{kind: :job, id: "household_watch"}),
    do: {:ok, household_sender()}

  # A round-robin turn whose answer could not be posted for her (seshat#94):
  # the house tells her so, and the tick wakes the chat for it.
  defp sender(_resident_id, nil, %Actor{kind: :job, id: "household_rounds"}),
    do: {:ok, household_sender()}

  # The retired witness-reads setting found `own` at a start
  # (seshat#170): the house tells her its witnesses now read it whole.
  defp sender(_resident_id, nil, %Actor{kind: :job, id: "household_reads"}),
    do: {:ok, household_sender()}

  # Her witness wrote in her own threads (seshat#108): the poke names the
  # thread and the reply, and the tick wakes the chat for it.
  defp sender(_resident_id, nil, %Actor{kind: :job, id: "resident_threads"}),
    do: {:ok, threads_sender()}

  defp sender(resident_id, session_key, %Actor{}) do
    case name_of(resident_id, session_key) do
      nil ->
        {:error,
         Error.new(:kumbukumbu_no_such_session, :kumbukumbu_memories_letter_session_absent,
           key: session_key
         )}

      name ->
        {:ok, name}
    end
  end

  defp resident_only(%Actor{kind: :resident}), do: :ok

  defp resident_only(%Actor{}),
    do: {:error, Error.new(:kumbukumbu_not_the_resident, :kumbukumbu_memories_resident_only)}

  defp witness_only(%Actor{kind: :witness}), do: :ok

  defp witness_only(%Actor{}),
    do: {:error, Error.new(:kumbukumbu_not_the_witness, :kumbukumbu_memories_witness_only)}

  @doc "The messages of one turn, by ref, under the resident's scope: what a habit's citation reads back (ethos)."
  def turn_messages(resident_id, turn_ref),
    do: Scope.resident(resident_id, fn -> ConversationStore.turn_messages(turn_ref) end)
end
