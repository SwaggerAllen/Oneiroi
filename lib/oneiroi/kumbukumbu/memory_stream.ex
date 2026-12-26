defmodule Oneiroi.Kumbukumbu.MemoryStream do
  @moduledoc """
  The memory aggregate on `memory-<resident_id>` (spec §3.1, §6.3). Pure
  (conventions §6): the bookmark's number, the instant and every ref
  arrive on the command.

  What it holds is what its rules need and nothing the projections do:
  the numbers of the bookmarks and each one's span and pin, the tag set
  with each tag's state, the taggings as a set, and the open bookmark
  proposals. A command whose effect is already in the state produces no
  event, so a tool call the model repeats or a request a client retries
  is harmless.
  """
  use Boundary,
    deps: [
      Oneiroi.Kumbukumbu.Edges,
      Oneiroi.Kumbukumbu.Error,
      Oneiroi.Kumbukumbu.Events
    ],
    exports: [
      # oneiroi:allow unwrapped_export command structs its siblings build and dispatch
      {Commands, []}
    ]

  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :memory_stream

  alias Oneiroi.Kumbukumbu.Edges
  alias Oneiroi.Kumbukumbu.Error
  alias Oneiroi.Kumbukumbu.Events.Memory, as: Events
  alias Oneiroi.Kumbukumbu.MemoryStream.Commands, as: Commands
  alias Oneiroi.Kumbukumbu.MemoryStream.Router
  alias Oneiroi.Ref.Kinds

  # The records her classification reaches (kumbukumbu#110), from the
  # kind table (`Oneiroi.Ref.Kinds`, kumbukumbu#127); a file is
  # classified in the library (seshat#102).

  defstruct [
    :id,
    bookmarks: %{},
    tags: %{},
    taggings: MapSet.new(),
    proposals: %{},
    revisions: %{},
    revision_count: 0,
    letters: %{},
    letter_reads: MapSet.new(),
    # The late answers a notice has reported, by letter number
    # (kumbukumbu#141): one notice an answer, whatever asks again.
    noticed: MapSet.new(),
    # The witness's classification proposals waiting on her, by
    # `{kind, record_id}` (kumbukumbu#135).
    record_proposals: %{},
    # The library's bookmark citations by source (kumbukumbu#53).
    citations: %{},
    # Wakes and Stop continuations issued, by id, true once answered
    # (kumbukumbu#169).
    wakes: %{},
    coder_holders: %{},
    coder_sweeps: %{},
    superseded_coders: %{}
  ]

  # A house letter's bounds (kumbukumbu#44): a name is a conversation's
  # title or `house`, and a letter is a working note, whole up to here.
  @name_limit 120
  @letter_limit 20_000
  # The one name every work run reads the house's letters under
  # (kumbukumbu#137), as every work conversation was called before runs
  # were titled for their tasks.
  @work "Work"

  @revision_kinds ~w(fact stance)
  @revision_limit 2_000

  # A tag is a slug (spec §3.2): the bounds are this codebase's guess,
  # long enough for "small-practical-suggestions" and short enough to
  # fit an index line.
  @slug ~r/\A[a-z0-9][a-z0-9-]{0,39}\z/
  @line_limit 120
  # What a tagging or a revision may target is the kind table's taggable
  # list (`Oneiroi.Ref.Kinds`, kumbukumbu#127): memory's own rows and
  # other systems' (spec §6.3's list, §6.17's habits and seeds), checked
  # here for the kind alone; the service edge asks whether the row exists.

  @doc "The slug a tag must match."
  @spec slug_pattern() :: Regex.t()
  def slug_pattern, do: @slug

  @doc "A bookmark's line is at most this many characters (spec §3.2's 120-char line)."
  @spec line_limit() :: pos_integer()
  def line_limit, do: @line_limit

  @doc "What a tagging may target in this slice."
  @spec target_kinds() :: [String.t()]
  def target_kinds, do: Kinds.taggable()

  # ---- bookmarks ----

  # A system registry (apsu#93): the error kinds this subsystem builds
  # (conventions §8), gathered into `Oneiroi.Kumbukumbu.errors/0`.
  @doc false
  def errors do
    [
      {:kumbukumbu_line_invalid, "a bookmark's line is at most 120 characters and not blank",
       remedy: "say it in a line; the summary holds the rest"},
      {:kumbukumbu_weight_invalid,
       "a bookmark's importance is 0 to 3 and its status one line of at most 160 characters",
       remedy: "give 0 (none), 1, 2 or 3 (a milestone), and a short line of where it stands"},
      {:kumbukumbu_span_not_grown, "a span is at least one turn and only ever grows",
       remedy: "extend with more turns back than the bookmark has"},
      {:kumbukumbu_revision_kind_invalid, "a revision corrects a fact or a stance",
       remedy: "say which"},
      {:kumbukumbu_revision_text_invalid,
       "a revision is one text of at most 2,000 characters, not blank",
       remedy: "say what is right"},
      {:kumbukumbu_record_kind_invalid,
       "a record classified here is a journal row (`<day>/<n>`), a letter or a letter to her next self (its number), and one she has (kumbukumbu#110)",
       remedy:
         "name journal, letter or self_letter and its id; a file is classified with document (action: \"classify\"), a turn's messages with memory (action: \"domain_tag\")"},
      {:kumbukumbu_record_proposal_invalid,
       "a record's classification is hers (kumbukumbu#110): the witness proposes one, she answers (kumbukumbu#135)",
       remedy: "propose from the witness's side; answer from her own turn"},
      {:kumbukumbu_no_record_proposal,
       "no classification proposal is waiting on that record (kumbukumbu#135)",
       remedy: "list what waits with memory (action: \"classifications\")"},
      {:kumbukumbu_letter_invalid,
       "a house letter is a text of up to 20,000 characters, to a conversation's name or `house`",
       remedy: "address it to the Oneiroi chat, a Claude Code conversation by its name, or house"},
      {:kumbukumbu_no_such_revision, "no proposed revision has that number",
       remedy: "read the revisions; an applied or declined one is decided"},
      {:kumbukumbu_no_such_proposal, "no open proposal has that ref",
       remedy: "one accepted or declined is decided; read the open proposals"},
      {:kumbukumbu_slug_invalid,
       "a tag is a slug: lowercase letters, digits and hyphens, 40 at most",
       remedy: "spell it as a slug"},
      {:kumbukumbu_tag_exists, "the tag is already in the set, or already proposed",
       remedy: "apply it, or wait for the decision on the proposal"},
      {:kumbukumbu_tag_not_active,
       "only an active tag applies; this one is proposed, retired or unknown",
       remedy: "read the tag set; propose the tag if it is missing"},
      {:kumbukumbu_no_such_tag, "no active tag has that slug", remedy: "read the tag set"},
      {:kumbukumbu_evidence_invalid, "a pin's evidence is a soul line's number",
       remedy: "give the number of the soul line the moment evidences, or none"},
      {:kumbukumbu_register_invalid,
       "a bookmark's register is correction, praise, instruction or play, or none (spec §6.13, P8)",
       remedy: "say which register the moment was in, or leave it"},
      {:kumbukumbu_no_such_bookmark, "no bookmark has that number", remedy: "read the index"},
      {:kumbukumbu_no_such_letter, "no house letter has that number",
       remedy: "list the letters; a reply answers one that was sent"}
    ]
  end

  # The stream's facade (apsu#93): what its siblings dispatch through.
  defexport(dispatch_sited(arg1), do: Router.dispatch_sited(arg1))

  def execute(%__MODULE__{} = m, %Commands.AddBookmark{} = c) do
    cond do
      Map.has_key?(m.bookmarks, c.number) ->
        []

      not line_ok?(c.line) ->
        {:error,
         Error.new(:kumbukumbu_line_invalid, :kumbukumbu_memory_add_line_invalid,
           limit: @line_limit
         )}

      not span_ok?(c.turns_back) ->
        {:error,
         Error.new(:kumbukumbu_span_not_grown, :kumbukumbu_memory_add_span_invalid,
           turns_back: c.turns_back
         )}

      not Oneiroi.Register.ok?(c.register) ->
        {:error,
         Error.new(:kumbukumbu_register_invalid, :kumbukumbu_memory_add_register_invalid,
           registers: Oneiroi.Register.all()
         )}

      true ->
        with_proposal(m, c)
    end
  end

  def execute(%__MODULE__{bookmarks: bookmarks}, %Commands.ChangeBookmarkCitation{} = c) do
    bookmark = Map.get(bookmarks, c.number)
    occurrences = (bookmark && Map.get(bookmark, :authored_citations)) || []

    if Edges.bookmark_citations_selectable?(occurrences, c.selector) do
      case Edges.bookmark_citations_change(occurrences, c.selector, c.revoked, c.at, c.note) do
        {_occurrences, false} ->
          []

        {updated, true} ->
          %Events.BookmarkCitationsChanged{
            actor: c.actor,
            at: c.at,
            id: c.id,
            number: c.number,
            selector: c.selector,
            revoked: c.revoked,
            note: c.note,
            authored_citations: updated
          }
      end
    else
      {:error,
       Error.new(:kumbukumbu_citation_control_refused, :kumbukumbu_memory_citation_ineligible)}
    end
  end

  def execute(%__MODULE__{bookmarks: bookmarks}, %Commands.ExtendBookmark{} = c) do
    case Map.fetch(bookmarks, c.number) do
      :error ->
        {:error,
         Error.new(:kumbukumbu_no_such_bookmark, :kumbukumbu_memory_extend_bookmark_absent,
           number: c.number
         )}

      {:ok, %{turns_back: current}}
      when not is_integer(c.turns_back) or c.turns_back <= current ->
        {:error,
         Error.new(:kumbukumbu_span_not_grown, :kumbukumbu_memory_extend_span_not_grown,
           turns_back: c.turns_back
         )}

      {:ok, _} ->
        %Events.BookmarkExtended{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: c.number,
          turns_back: c.turns_back
        }
    end
  end

  # A pin already standing is no event, unless it now names a different
  # soul line: the pin's tag changed, so the pin is recorded again.
  def execute(%__MODULE__{bookmarks: bookmarks}, %Commands.PinBookmark{} = c) do
    bookmark = Map.get(bookmarks, c.number)

    cond do
      is_nil(bookmark) ->
        {:error,
         Error.new(:kumbukumbu_no_such_bookmark, :kumbukumbu_memory_pin_bookmark_absent,
           number: c.number
         )}

      not evidence_ok?(c.evidences) ->
        {:error,
         Error.new(:kumbukumbu_evidence_invalid, :kumbukumbu_memory_pin_evidence_invalid,
           number: c.number
         )}

      bookmark.pinned and Map.get(bookmark, :evidences) == c.evidences ->
        []

      true ->
        %Events.BookmarkPinned{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: c.number,
          evidences: c.evidences
        }
    end
  end

  # The library's citations (kumbukumbu#53): only a source whose set
  # changed is recorded, and one the snapshot no longer has goes to [].
  def execute(%__MODULE__{citations: citations}, %Commands.RecordCitations{} = c) do
    now =
      Map.new(c.sources || %{}, fn {source, numbers} ->
        {to_string(source),
         numbers |> List.wrap() |> Enum.filter(&is_integer/1) |> Enum.uniq() |> Enum.sort()}
      end)

    (Map.keys(citations) ++ Map.keys(now))
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.flat_map(fn source ->
      numbers = Map.get(now, source, [])

      if numbers == Map.get(citations, source, []),
        do: [],
        else: [
          %Events.CitationsRecorded{
            actor: c.actor,
            at: c.at,
            id: c.id,
            source: source,
            numbers: numbers
          }
        ]
    end)
  end

  # The weight is the resident's (kumbukumbu#51): her bookmarks, her
  # timeline. A nil field keeps what stands; nothing changed is no event.
  def execute(%__MODULE__{bookmarks: bookmarks}, %Commands.WeighBookmark{} = c) do
    bookmark = Map.get(bookmarks, c.number)

    cond do
      c.actor.kind != :resident ->
        {:error,
         Error.new(:kumbukumbu_not_the_resident, :kumbukumbu_memory_weigh_actor,
           actor: c.actor.kind
         )}

      is_nil(bookmark) ->
        {:error,
         Error.new(:kumbukumbu_no_such_bookmark, :kumbukumbu_memory_weigh_bookmark_absent,
           number: c.number
         )}

      not weight_ok?(c) ->
        {:error,
         Error.new(:kumbukumbu_weight_invalid, :kumbukumbu_memory_weigh_invalid, number: c.number)}

      true ->
        weighed(bookmark, c)
    end
  end

  def execute(%__MODULE__{bookmarks: bookmarks}, %Commands.UnpinBookmark{} = c) do
    case Map.fetch(bookmarks, c.number) do
      :error ->
        {:error,
         Error.new(:kumbukumbu_no_such_bookmark, :kumbukumbu_memory_unpin_bookmark_absent,
           number: c.number
         )}

      {:ok, %{pinned: false}} ->
        []

      {:ok, _} ->
        %Events.BookmarkUnpinned{actor: c.actor, at: c.at, id: c.id, number: c.number}
    end
  end

  def execute(%__MODULE__{proposals: proposals}, %Commands.ProposeBookmark{} = c) do
    cond do
      Map.has_key?(proposals, c.ref) ->
        []

      not line_ok?(c.line) ->
        {:error,
         Error.new(:kumbukumbu_line_invalid, :kumbukumbu_memory_propose_line_invalid,
           limit: @line_limit
         )}

      true ->
        %Events.BookmarkProposed{
          actor: c.actor,
          at: c.at,
          note: c.note,
          id: c.id,
          ref: c.ref,
          session_key: c.session_key,
          anchor_ref: c.anchor_ref,
          line: c.line
        }
    end
  end

  def execute(%__MODULE__{proposals: proposals}, %Commands.DeclineBookmarkProposal{} = c) do
    case Map.get(proposals, c.ref) do
      %{state: :open} ->
        %Events.BookmarkProposalDeclined{
          actor: c.actor,
          at: c.at,
          note: c.note,
          id: c.id,
          ref: c.ref
        }

      _other ->
        {:error,
         Error.new(:kumbukumbu_no_such_proposal, :kumbukumbu_memory_decline_proposal_absent,
           ref: c.ref
         )}
    end
  end

  # ---- tags ----

  def execute(%__MODULE__{tags: tags}, %Commands.ProposeTag{} = c) do
    cond do
      not slug_ok?(c.slug) ->
        {:error,
         Error.new(:kumbukumbu_slug_invalid, :kumbukumbu_memory_propose_tag_slug_invalid,
           slug: c.slug
         )}

      Map.get(tags, c.slug) == :proposed ->
        []

      Map.get(tags, c.slug) == :active ->
        {:error,
         Error.new(:kumbukumbu_tag_exists, :kumbukumbu_memory_propose_tag_exists, slug: c.slug)}

      true ->
        %Events.TagProposed{actor: c.actor, at: c.at, note: c.note, id: c.id, slug: c.slug}
    end
  end

  def execute(%__MODULE__{tags: tags}, %Commands.ApproveTag{} = c) do
    if Map.get(tags, c.slug) == :proposed,
      do: %Events.TagApproved{actor: c.actor, at: c.at, note: c.note, id: c.id, slug: c.slug},
      else:
        {:error,
         Error.new(:kumbukumbu_no_such_proposal, :kumbukumbu_memory_approve_tag_proposal_absent,
           ref: c.slug
         )}
  end

  def execute(%__MODULE__{tags: tags}, %Commands.RejectTag{} = c) do
    if Map.get(tags, c.slug) == :proposed,
      do: %Events.TagRejected{actor: c.actor, at: c.at, note: c.note, id: c.id, slug: c.slug},
      else:
        {:error,
         Error.new(:kumbukumbu_no_such_proposal, :kumbukumbu_memory_reject_tag_proposal_absent,
           ref: c.slug
         )}
  end

  def execute(%__MODULE__{tags: tags}, %Commands.CreateTag{} = c) do
    cond do
      not slug_ok?(c.slug) ->
        {:error,
         Error.new(:kumbukumbu_slug_invalid, :kumbukumbu_memory_create_tag_slug_invalid,
           slug: c.slug
         )}

      Map.get(tags, c.slug) == :active ->
        []

      Map.get(tags, c.slug) == :proposed ->
        {:error,
         Error.new(:kumbukumbu_tag_exists, :kumbukumbu_memory_create_tag_proposed,
           slug: c.slug,
           state: "proposed"
         )}

      true ->
        %Events.TagCreated{actor: c.actor, at: c.at, id: c.id, slug: c.slug}
    end
  end

  def execute(%__MODULE__{tags: tags}, %Commands.RetireTag{} = c) do
    if Map.get(tags, c.slug) == :active,
      do: %Events.TagRetired{actor: c.actor, at: c.at, id: c.id, slug: c.slug},
      else:
        {:error,
         Error.new(:kumbukumbu_no_such_tag, :kumbukumbu_memory_retire_tag_absent, slug: c.slug)}
  end

  def execute(%__MODULE__{} = m, %Commands.ApplyTag{} = c) do
    cond do
      Map.get(m.tags, c.slug) != :active ->
        {:error,
         Error.new(:kumbukumbu_tag_not_active, :kumbukumbu_memory_apply_tag_not_active,
           slug: c.slug
         )}

      c.target_kind not in Kinds.taggable() ->
        {:error,
         Error.new(:kumbukumbu_target_invalid, :kumbukumbu_memory_apply_target_kind_invalid,
           kind: c.target_kind,
           id: c.target_id
         )}

      c.target_kind == "bookmark" and not Map.has_key?(m.bookmarks, number(c.target_id)) ->
        {:error,
         Error.new(:kumbukumbu_target_invalid, :kumbukumbu_memory_apply_target_bookmark_absent,
           kind: c.target_kind,
           id: c.target_id
         )}

      MapSet.member?(m.taggings, tagging_key(c)) ->
        []

      true ->
        %Events.TagApplied{
          actor: c.actor,
          at: c.at,
          id: c.id,
          slug: c.slug,
          target_kind: c.target_kind,
          target_id: c.target_id
        }
    end
  end

  def execute(%__MODULE__{taggings: taggings}, %Commands.RemoveTagging{} = c) do
    if MapSet.member?(taggings, tagging_key(c)),
      do: %Events.TaggingRemoved{
        actor: c.actor,
        at: c.at,
        id: c.id,
        slug: c.slug,
        target_kind: c.target_kind,
        target_id: c.target_id
      },
      else: []
  end

  # ---- revisions (F13) ----

  # A fact is corrected by either party and a stance by the resident;
  # the witness's revision of a stance is a proposal (spec §6.3), and so
  # is his revision of a fact on her bookmark (kumbukumbu#147).
  def execute(%__MODULE__{} = m, %Commands.Revise{} = c) do
    cond do
      c.kind not in @revision_kinds ->
        {:error,
         Error.new(:kumbukumbu_revision_kind_invalid, :kumbukumbu_memory_revise_kind_invalid,
           kinds: @revision_kinds
         )}

      not revision_text_ok?(c.text) ->
        {:error,
         Error.new(:kumbukumbu_revision_text_invalid, :kumbukumbu_memory_revise_text_invalid,
           limit: @revision_limit
         )}

      c.target_kind not in Kinds.taggable() ->
        {:error,
         Error.new(:kumbukumbu_target_invalid, :kumbukumbu_memory_revise_target_kind_invalid,
           kind: c.target_kind,
           id: c.target_id
         )}

      c.target_kind == "bookmark" and not Map.has_key?(m.bookmarks, number(c.target_id)) ->
        {:error,
         Error.new(:kumbukumbu_target_invalid, :kumbukumbu_memory_revise_target_bookmark_absent,
           kind: c.target_kind,
           id: c.target_id
         )}

      # A fact the witness revises on her bookmark is proposed too, and
      # lands on her acceptance (kumbukumbu#147, seshat#137).
      proposed?(c) ->
        revision_event(Events.RevisionProposed, c, m.revision_count + 1)

      true ->
        revision_event(Events.RevisionApplied, c, m.revision_count + 1)
    end
  end

  # A late answer's notice (kumbukumbu#141): one an answer. A second,
  # from the other trigger, a retry, a replay or a restart, is nothing.
  def execute(%__MODULE__{noticed: noticed} = m, %Commands.SendHouseLetter{notice_of: n} = c)
      when is_integer(n),
      do: if(MapSet.member?(noticed, n), do: [], else: letter_sent(m, c))

  def execute(%__MODULE__{} = m, %Commands.SendHouseLetter{} = c), do: letter_sent(m, c)

  # Letters for a step routed to its binding's key (kumbukumbu#169): each
  # whose effective key is not already that key, once.
  def execute(%__MODULE__{} = m, %Commands.RouteLetters{} = c) do
    c.numbers
    |> List.wrap()
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.filter(fn n ->
      case Map.get(m.letters, n) do
        %{} = l -> l.to_session != c.to_session
        nil -> false
      end
    end)
    |> Enum.map(fn n ->
      %Events.LetterRouted{
        actor: c.actor,
        at: c.at,
        id: c.id,
        number: n,
        to_session: c.to_session,
        step: c.step
      }
    end)
  end

  def execute(%__MODULE__{} = m, %Commands.TakeCoderSlot{} = c) do
    if Map.has_key?(m.coder_sweeps, c.cause_id) do
      []
    else
      %Events.CoderSlotTaken{
        id: c.id,
        actor: c.actor,
        at: c.at,
        resident_id: c.id,
        runtime: c.runtime,
        session_key: c.session_key,
        superseded_keys: c.superseded_keys,
        cause: c.cause,
        cause_id: c.cause_id
      }
    end
  end

  def execute(%__MODULE__{} = m, %Commands.CompleteCoderSweep{} = c) do
    if Map.get(m.coder_sweeps, c.cause_id) == :pending do
      %Events.CoderSweepCompleted{id: c.id, actor: c.actor, at: c.at, cause_id: c.cause_id}
    else
      []
    end
  end

  def execute(%__MODULE__{} = m, %Commands.SupersedeCoderWakes{} = c) do
    for {id, %{session_key: key, outcome: :unanswered}} <- Enum.sort(m.wakes),
        key == c.session_key do
      %Events.WakeSuperseded{
        id: c.id,
        actor: c.actor,
        at: c.at,
        wake_id: id,
        replacement: c.replacement
      }
    end
  end

  def execute(%__MODULE__{} = m, %Commands.MoveCoderLetters{} = c) do
    for {number, %{to: "coder", to_session: key} = letter} <- Enum.sort(m.letters),
        key == c.from_session,
        letter.from_session != key,
        not MapSet.member?(m.letter_reads, {number, {:session, key}}) do
      %Events.LetterRouted{
        id: c.id,
        actor: c.actor,
        at: c.at,
        number: number,
        to_session: c.to_session,
        step: Map.get(letter, :step)
      }
    end
  end

  def execute(%__MODULE__{wakes: wakes} = m, %Commands.IssueWake{} = c) do
    cond do
      Map.has_key?(wakes, c.wake_id) ->
        []

      not Map.has_key?(m.letters, c.letter) ->
        {:error,
         Error.new(:kumbukumbu_no_such_letter, :kumbukumbu_memory_wake_letter_absent,
           number: c.letter
         )}

      true ->
        %Events.WakeIssued{
          actor: c.actor,
          at: c.at,
          id: c.id,
          resident_id: c.id,
          session_key: c.session_key,
          wake_id: c.wake_id,
          nonce_hash: c.nonce_hash,
          letter: c.letter,
          via: c.via
        }
    end
  end

  # A wake is answered once, by the first turn that carried its nonce.
  def execute(%__MODULE__{wakes: wakes}, %Commands.AnswerWake{} = c) do
    if match?(%{outcome: :unanswered}, Map.get(wakes, c.wake_id)),
      do: %Events.WakeAnswered{
        actor: c.actor,
        at: c.at,
        id: c.id,
        resident_id: c.id,
        session_key: c.session_key,
        wake_id: c.wake_id,
        turn_ref: c.turn_ref
      },
      else: []
  end

  # Her coder's conversation (kumbukumbu#169): the letters to `coder`
  # whose effective key is its own, read by that key; every other letter
  # by its name, as #44 reads them.
  def execute(%__MODULE__{} = m, %Commands.ReadHouseLetters{session: key, keyed: true} = c)
      when is_binary(key) do
    wanted = c.numbers |> List.wrap() |> Enum.uniq() |> Enum.sort()

    keyed =
      if active_coder_key(m, key) == key do
        unread(m, wanted, key, {:session, key}, &(&1.to == "coder" and &1.to_session == key))
      else
        []
      end

    named =
      Enum.reject(wanted, fn n -> match?(%{to: "coder"}, Map.get(m.letters, n)) end)

    by_name =
      case execute(m, %{c | session: nil, keyed: nil, numbers: named}) do
        %Events.HouseLettersRead{} = e -> [e]
        _none -> []
      end

    if keyed == [],
      do: by_name,
      else:
        by_name ++
          [
            %Events.HouseLettersRead{
              actor: c.actor,
              at: c.at,
              id: c.id,
              numbers: keyed,
              by: c.by,
              session: key
            }
          ]
  end

  # A work run reads by its key (kumbukumbu#137): the letters addressed
  # to its key, marked read for that key alone, and the house's (and any
  # addressed to the name `Work` before runs were titled), marked under
  # the one name `Work` that every run shares. Neither one it sent.
  def execute(%__MODULE__{} = m, %Commands.ReadHouseLetters{session: key} = c)
      when is_binary(key) do
    wanted = c.numbers |> List.wrap() |> Enum.uniq() |> Enum.sort()

    keyed = unread(m, wanted, key, {:session, key}, &(Map.get(&1, :to_session) == key))

    house =
      unread(
        m,
        wanted,
        key,
        @work,
        &(&1.to == "house" or (&1.to == @work and is_nil(Map.get(&1, :to_session))))
      )

    [{house, @work, nil}, {keyed, c.by, key}]
    |> Enum.reject(fn {numbers, _by, _session} -> numbers == [] end)
    |> Enum.map(fn {numbers, by, session} ->
      %Events.HouseLettersRead{
        actor: c.actor,
        at: c.at,
        id: c.id,
        numbers: numbers,
        by: by,
        session: session
      }
    end)
  end

  # A conversation reads the letters addressed to it or to the house that
  # it did not send; reading one again, or one meant for another, is no
  # event, so a repeated inbox call costs nothing.
  def execute(%__MODULE__{} = m, %Commands.ReadHouseLetters{} = c) do
    numbers =
      c.numbers
      |> List.wrap()
      |> Enum.uniq()
      |> Enum.filter(fn n ->
        case Map.get(m.letters, n) do
          %{to: to, from: from} ->
            (to == c.by or to == "house") and from != c.by and
              not MapSet.member?(m.letter_reads, {n, c.by})

          nil ->
            false
        end
      end)
      |> Enum.sort()

    if numbers == [],
      do: [],
      else: %Events.HouseLettersRead{
        actor: c.actor,
        at: c.at,
        id: c.id,
        numbers: numbers,
        by: c.by
      }
  end

  def execute(%__MODULE__{}, %Commands.ClearUndeclaredDomains{} = c),
    do: %Events.UndeclaredDomainsCleared{
      actor: c.actor,
      at: c.at,
      id: c.id,
      declared: c.declared,
      note: c.note
    }

  # A derivation is recorded as given (kumbukumbu#101): the backfill
  # sends only the records whose labels changed.
  def execute(%__MODULE__{}, %Commands.DeriveLabels{records: []}), do: []

  def execute(%__MODULE__{}, %Commands.DeriveLabels{} = c),
    do: %Events.LabelsDerived{
      actor: c.actor,
      at: c.at,
      id: c.id,
      day: c.day,
      records: c.records,
      note: c.note
    }

  # One undeclared domain moved whole (kumbukumbu#110); the service has
  # already asked the agreement which pairs it declares.
  def execute(%__MODULE__{}, %Commands.RecategorizeDomain{} = c) do
    cond do
      not pair_ok?(c.from_person, c.from_domain) or not target_ok?(c.to_person, c.to_domain) ->
        {:error,
         Error.new(:kumbukumbu_domain_invalid, :kumbukumbu_memory_recategorize_invalid,
           from: c.from_domain,
           to: c.to_domain
         )}

      {c.from_person, c.from_domain} == {c.to_person, c.to_domain} ->
        []

      true ->
        %Events.DomainRecategorized{
          actor: c.actor,
          at: c.at,
          id: c.id,
          from_person: c.from_person,
          from_domain: c.from_domain,
          to_person: c.to_domain && c.to_person,
          to_domain: c.to_domain,
          note: c.note
        }
    end
  end

  # Her classification of a record that keeps labels (kumbukumbu#110).
  def execute(%__MODULE__{}, %Commands.ClassifyRecord{} = c) do
    cond do
      c.kind not in Kinds.classifiable() or not is_binary(c.record_id) or c.record_id == "" ->
        {:error,
         Error.new(:kumbukumbu_record_kind_invalid, :kumbukumbu_memory_classify_kind,
           kind: c.kind
         )}

      not target_ok?(c.person, c.domain) ->
        {:error,
         Error.new(:kumbukumbu_domain_invalid, :kumbukumbu_memory_classify_domain,
           domain: c.domain
         )}

      true ->
        %Events.RecordClassified{
          actor: c.actor,
          at: c.at,
          id: c.id,
          kind: c.kind,
          record_id: c.record_id,
          person: c.domain && c.person,
          domain: c.domain,
          note: c.note
        }
    end
  end

  # His proposal of a record's classification (kumbukumbu#135): the
  # witness's alone; the service edge asks whether the record exists.
  def execute(%__MODULE__{}, %Commands.ProposeRecordClassification{} = c) do
    cond do
      c.actor.kind != :witness ->
        {:error,
         Error.new(:kumbukumbu_record_proposal_invalid, :kumbukumbu_memory_propose_not_witness,
           kind: c.kind
         )}

      c.kind not in Kinds.classifiable() or not is_binary(c.record_id) or c.record_id == "" ->
        {:error,
         Error.new(:kumbukumbu_record_kind_invalid, :kumbukumbu_memory_propose_kind, kind: c.kind)}

      not target_ok?(c.person, c.domain) ->
        {:error,
         Error.new(:kumbukumbu_domain_invalid, :kumbukumbu_memory_propose_domain,
           domain: c.domain
         )}

      true ->
        %Events.RecordClassificationProposed{
          actor: c.actor,
          at: c.at,
          id: c.id,
          kind: c.kind,
          record_id: c.record_id,
          person: c.domain && c.person,
          domain: c.domain,
          note: c.note
        }
    end
  end

  # Her answer (kumbukumbu#135): accepting is her classification, her act.
  def execute(
        %__MODULE__{record_proposals: proposals},
        %Commands.AnswerRecordClassification{} = c
      ) do
    case {c.actor.kind, Map.get(proposals, {c.kind, c.record_id})} do
      {kind, _proposal} when kind != :resident ->
        {:error,
         Error.new(:kumbukumbu_record_proposal_invalid, :kumbukumbu_memory_answer_not_resident,
           kind: c.kind
         )}

      {_kind, nil} ->
        {:error,
         Error.new(:kumbukumbu_no_record_proposal, :kumbukumbu_memory_answer_none,
           kind: c.kind,
           record_id: c.record_id
         )}

      {_kind, proposal} ->
        answered = %Events.RecordClassificationAnswered{
          actor: c.actor,
          at: c.at,
          id: c.id,
          kind: c.kind,
          record_id: c.record_id,
          accepted: c.accept == true,
          note: c.note
        }

        if c.accept == true,
          do: [
            answered,
            %Events.RecordClassified{
              actor: c.actor,
              at: c.at,
              id: c.id,
              kind: c.kind,
              record_id: c.record_id,
              person: proposal.person,
              domain: proposal.domain,
              note: c.note
            }
          ],
          else: answered
    end
  end

  def execute(%__MODULE__{revisions: revisions}, %Commands.AcceptRevision{} = c) do
    case Map.get(revisions, c.number) do
      %{state: :proposed} = r ->
        %Events.RevisionApplied{
          actor: c.actor,
          at: c.at,
          note: c.note,
          id: c.id,
          number: c.number,
          target_kind: r.target_kind,
          target_id: r.target_id,
          kind: r.kind,
          text: r.text
        }

      _other ->
        {:error,
         Error.new(:kumbukumbu_no_such_revision, :kumbukumbu_memory_accept_revision_absent,
           number: c.number
         )}
    end
  end

  def execute(%__MODULE__{revisions: revisions}, %Commands.DeclineRevision{} = c) do
    case Map.get(revisions, c.number) do
      %{state: :proposed} ->
        %Events.RevisionDeclined{
          actor: c.actor,
          at: c.at,
          note: c.note,
          id: c.id,
          number: c.number
        }

      _other ->
        {:error,
         Error.new(:kumbukumbu_no_such_revision, :kumbukumbu_memory_decline_revision_absent,
           number: c.number
         )}
    end
  end

  # A letter's event (kumbukumbu#44), once the notice's key is passed.
  defp letter_sent(%__MODULE__{letters: letters} = m, %Commands.SendHouseLetter{} = c) do
    cond do
      not name_ok?(c.from) or not name_ok?(c.to) ->
        {:error, Error.new(:kumbukumbu_letter_invalid, :kumbukumbu_memory_send_letter_name)}

      not (is_binary(c.text) and String.trim(c.text) != "" and
               String.length(c.text) <= @letter_limit) ->
        {:error,
         Error.new(:kumbukumbu_letter_invalid, :kumbukumbu_memory_send_letter_text,
           limit: @letter_limit
         )}

      c.in_reply_to != nil and not Map.has_key?(letters, c.in_reply_to) ->
        {:error,
         Error.new(:kumbukumbu_no_such_letter, :kumbukumbu_memory_send_letter_reply_absent,
           number: c.in_reply_to
         )}

      true ->
        %Events.HouseLetterSent{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: map_size(letters) + 1,
          from: String.trim(c.from),
          from_session: c.from_session,
          to: String.trim(c.to),
          to_session: route_coder_letter(m, String.trim(c.to), c.to_session),
          in_reply_to: c.in_reply_to,
          text: c.text,
          keepsake: c.keepsake,
          link: c.link,
          turn_ref: c.turn_ref,
          labels: letter_labels(c),
          sealed: sealed?(c),
          parties: parties(c),
          quiet: c.quiet == true,
          run: c.run,
          meant_for: c.meant_for,
          answer: c.answer,
          notice_of: c.notice_of,
          step: c.step
        }
    end
  end

  # ---- apply ----

  def apply(%__MODULE__{} = m, %Events.BookmarkAdded{} = e) do
    %{
      m
      | id: e.id,
        bookmarks:
          Map.put(m.bookmarks, e.number, %{
            turns_back: e.turns_back,
            pinned: false,
            authored_citations: Edges.bookmark_citations_normalize(e.authored_citations)
          }),
        proposals: accept(m.proposals, e.proposal_ref)
    }
  end

  def apply(%__MODULE__{} = m, %Events.BookmarkCitationsChanged{} = e),
    do:
      put_in(
        m.bookmarks[e.number].authored_citations,
        Edges.bookmark_citations_normalize(e.authored_citations)
      )

  def apply(%__MODULE__{} = m, %Events.BookmarkExtended{} = e),
    do: put_in(m.bookmarks[e.number].turns_back, e.turns_back)

  def apply(%__MODULE__{} = m, %Events.BookmarkPinned{} = e),
    do: update_in(m.bookmarks[e.number], &Map.merge(&1, %{pinned: true, evidences: e.evidences}))

  def apply(%__MODULE__{} = m, %Events.CitationsRecorded{numbers: []} = e),
    do: %{m | id: e.id, citations: Map.delete(m.citations, e.source)}

  def apply(%__MODULE__{} = m, %Events.CitationsRecorded{} = e),
    do: %{m | id: e.id, citations: Map.put(m.citations, e.source, e.numbers)}

  def apply(%__MODULE__{} = m, %Events.BookmarkWeighed{} = e),
    do:
      update_in(
        m.bookmarks[e.number],
        &Map.merge(&1, %{importance: e.importance, status: e.status})
      )

  def apply(%__MODULE__{} = m, %Events.BookmarkUnpinned{} = e),
    do: update_in(m.bookmarks[e.number], &Map.merge(&1, %{pinned: false, evidences: nil}))

  def apply(%__MODULE__{} = m, %Events.BookmarkProposed{} = e) do
    proposal = %{state: :open, by: actor_map(e.actor)}
    %{m | id: e.id, proposals: Map.put(m.proposals, e.ref, proposal)}
  end

  def apply(%__MODULE__{} = m, %Events.BookmarkProposalDeclined{} = e),
    do: put_in(m.proposals[e.ref].state, :declined)

  def apply(%__MODULE__{} = m, %Events.RevisionProposed{} = e),
    do: put_revision(m, e, :proposed)

  def apply(%__MODULE__{} = m, %Events.RevisionApplied{} = e),
    do: put_revision(m, e, :applied)

  def apply(%__MODULE__{} = m, %Events.HouseLetterSent{} = e),
    do: %{
      m
      | id: e.id,
        letters:
          Map.put(m.letters, e.number, %{
            to: e.to,
            from: e.from,
            step: e.step,
            to_session: Map.get(e, :to_session),
            from_session: Map.get(e, :from_session)
          }),
        noticed:
          case Map.get(e, :notice_of) do
            n when is_integer(n) -> MapSet.put(m.noticed, n)
            _none -> m.noticed
          end
    }

  def apply(%__MODULE__{} = m, %Events.LetterRouted{} = e),
    do: %{
      m
      | letters:
          Map.update(
            m.letters,
            e.number,
            %{to_session: e.to_session},
            &%{&1 | to_session: e.to_session}
          )
    }

  def apply(%__MODULE__{} = m, %Events.CoderSlotTaken{} = e) do
    superseded =
      Enum.reduce(e.superseded_keys, m.superseded_coders, &Map.put(&2, &1, e.runtime))

    %{
      m
      | id: e.id,
        coder_holders: Map.put(m.coder_holders, e.runtime, e),
        coder_sweeps: Map.put(m.coder_sweeps, e.cause_id, :pending),
        superseded_coders: superseded
    }
  end

  def apply(%__MODULE__{} = m, %Events.CoderSweepCompleted{} = e),
    do: %{m | coder_sweeps: Map.put(m.coder_sweeps, e.cause_id, :complete)}

  def apply(%__MODULE__{} = m, %Events.WakeIssued{} = e),
    do: %{
      m
      | id: e.id,
        wakes: Map.put(m.wakes, e.wake_id, %{session_key: e.session_key, outcome: :unanswered})
    }

  def apply(%__MODULE__{} = m, %Events.WakeAnswered{} = e),
    do: %{m | wakes: Map.update!(m.wakes, e.wake_id, &%{&1 | outcome: :answered})}

  def apply(%__MODULE__{} = m, %Events.WakeSuperseded{} = e),
    do: %{m | wakes: Map.update!(m.wakes, e.wake_id, &%{&1 | outcome: :superseded})}

  def apply(%__MODULE__{} = m, %Events.HouseLettersRead{} = e),
    do: %{
      m
      | letter_reads: Enum.reduce(e.numbers, m.letter_reads, &MapSet.put(&2, {&1, read_mark(e)}))
    }

  def apply(%__MODULE__{} = m, %Events.LabelsDerived{} = e), do: %{m | id: e.id}
  def apply(%__MODULE__{} = m, %Events.UndeclaredDomainsCleared{} = e), do: %{m | id: e.id}
  def apply(%__MODULE__{} = m, %Events.DomainRecategorized{} = e), do: %{m | id: e.id}
  def apply(%__MODULE__{} = m, %Events.RecordClassified{} = e), do: %{m | id: e.id}

  def apply(%__MODULE__{} = m, %Events.RecordClassificationProposed{} = e),
    do: %{
      m
      | id: e.id,
        record_proposals:
          Map.put(m.record_proposals, {e.kind, e.record_id}, %{person: e.person, domain: e.domain})
    }

  def apply(%__MODULE__{} = m, %Events.RecordClassificationAnswered{} = e),
    do: %{m | record_proposals: Map.delete(m.record_proposals, {e.kind, e.record_id})}

  def apply(%__MODULE__{} = m, %Events.RevisionDeclined{} = e),
    do: %{m | revisions: Map.update!(m.revisions, e.number, &%{&1 | state: :declined})}

  def apply(%__MODULE__{} = m, %Events.TagProposed{} = e),
    do: %{m | id: e.id, tags: Map.put(m.tags, e.slug, :proposed)}

  def apply(%__MODULE__{} = m, %Events.TagApproved{} = e),
    do: %{m | tags: Map.put(m.tags, e.slug, :active)}

  def apply(%__MODULE__{} = m, %Events.TagRejected{} = e),
    do: %{m | tags: Map.delete(m.tags, e.slug)}

  def apply(%__MODULE__{} = m, %Events.TagCreated{} = e),
    do: %{m | id: e.id, tags: Map.put(m.tags, e.slug, :active)}

  def apply(%__MODULE__{} = m, %Events.TagRetired{} = e),
    do: %{m | tags: Map.put(m.tags, e.slug, :retired)}

  def apply(%__MODULE__{} = m, %Events.TagApplied{} = e),
    do: %{m | taggings: MapSet.put(m.taggings, tagging_key(e))}

  def apply(%__MODULE__{} = m, %Events.TaggingRemoved{} = e),
    do: %{m | taggings: MapSet.delete(m.taggings, tagging_key(e))}

  # ---- helpers ----

  defp bookmark_added(c, proposal) do
    %Events.BookmarkAdded{
      actor: c.actor,
      at: c.at,
      id: c.id,
      number: c.number,
      session_key: c.session_key,
      anchor_ref: c.anchor_ref,
      anchor_at: c.anchor_at,
      turns_back: c.turns_back,
      line: c.line,
      summary: c.summary,
      proposal_ref: c.proposal_ref,
      proposed_by: proposal && proposal.by,
      register: c.register,
      authored_citations: c.authored_citations
    }
  end

  # A bookmark naming a proposal accepts it, and only an open one.
  defp with_proposal(_m, %{proposal_ref: nil} = c), do: bookmark_added(c, nil)

  defp with_proposal(m, c) do
    case Map.get(m.proposals, c.proposal_ref) do
      %{state: :open} = proposal ->
        bookmark_added(c, proposal)

      _other ->
        {:error,
         Error.new(:kumbukumbu_no_such_proposal, :kumbukumbu_memory_add_proposal_absent,
           ref: c.proposal_ref
         )}
    end
  end

  defp accept(proposals, nil), do: proposals
  defp accept(proposals, ref), do: put_in(proposals[ref].state, :accepted)

  defp line_ok?(line),
    do: is_binary(line) and String.trim(line) != "" and String.length(line) <= @line_limit

  defp span_ok?(turns_back), do: is_integer(turns_back) and turns_back >= 1

  defp slug_ok?(slug), do: is_binary(slug) and Regex.match?(@slug, slug)

  defp tagging_key(%{slug: slug, target_kind: kind, target_id: id}),
    do: {slug, kind, to_string(id)}

  # A bookmark target arrives as the number or its string: the wire
  # carries strings and the aggregate keys on integers.
  # His stance, and his fact on her bookmark, wait on her (kumbukumbu#147).
  defp proposed?(%{actor: %{kind: :witness}, kind: "stance"}), do: true
  defp proposed?(%{actor: %{kind: :witness}, target_kind: "bookmark"}), do: true
  defp proposed?(_revision), do: false

  defp revision_event(module, c, number) do
    struct!(module, %{
      actor: c.actor,
      at: c.at,
      note: c.note,
      id: c.id,
      number: number,
      target_kind: c.target_kind,
      target_id: to_string(c.target_id),
      kind: c.kind,
      text: String.trim(c.text)
    })
  end

  defp put_revision(m, e, state) do
    revision = %{
      state: state,
      target_kind: e.target_kind,
      target_id: e.target_id,
      kind: e.kind,
      text: e.text
    }

    %{
      m
      | id: e.id,
        revisions: Map.put(m.revisions, e.number, revision),
        revision_count: max(m.revision_count, e.number)
    }
  end

  defp revision_text_ok?(text),
    do: is_binary(text) and String.trim(text) != "" and String.length(text) <= @revision_limit

  defp number(n) when is_integer(n), do: n

  defp number(s) when is_binary(s) do
    case Integer.parse(s) do
      {n, ""} -> n
      _other -> nil
    end
  end

  defp number(_other), do: nil

  # An actor replayed from the log has string keys; one on a fresh
  # command is the struct. Both are one actor.
  defp actor_map(%{} = actor) do
    read = fn key -> Map.get(actor, key) || Map.get(actor, Atom.to_string(key)) end

    case read.(:kind) do
      nil -> nil
      kind -> %{kind: to_string(kind), id: read.(:id), model: read.(:model)}
    end
  end

  defp actor_map(_other), do: nil

  defp evidence_ok?(nil), do: true
  defp evidence_ok?(n) when is_integer(n) and n > 0, do: true
  defp evidence_ok?(_other), do: false

  defp name_ok?(name),
    do: is_binary(name) and String.trim(name) != "" and String.length(name) <= @name_limit

  # ---- the timeline's weight (kumbukumbu#51) ----

  @status_limit 160

  defp weight_ok?(c) do
    (is_nil(c.importance) or c.importance in 0..3) and
      (is_nil(c.status) or
         (is_binary(c.status) and String.length(c.status) <= @status_limit and
            not String.contains?(c.status, "\n")))
  end

  defp weighed(bookmark, c) do
    importance =
      if is_nil(c.importance), do: Map.get(bookmark, :importance, 0), else: c.importance

    status =
      case c.status do
        nil -> Map.get(bookmark, :status)
        s -> if String.trim(s) == "", do: nil, else: String.trim(s)
      end

    if importance == Map.get(bookmark, :importance, 0) and status == Map.get(bookmark, :status),
      do: [],
      else: %Events.BookmarkWeighed{
        actor: c.actor,
        at: c.at,
        id: c.id,
        number: c.number,
        importance: importance,
        status: status
      }
  end

  # A letter no turn of hers wrote (the witness's, the platform's) is the
  # common room, as an unnamed message is (his answer 3); hers carries
  # her turn's labels, and one without them is unclassified when read.
  # Between residents, sealed unless sent open; the dyad's otherwise
  # (kumbukumbu#93).
  defp sealed?(%{link: %{"resident_id" => _}, open: open}), do: open != true
  defp sealed?(_c), do: false

  defp parties(%{link: %{"resident_id" => other}, id: id}),
    do: Enum.sort(["resident:" <> id, "resident:" <> other])

  defp parties(_c), do: nil

  defp letter_labels(%{labels: labels}) when is_list(labels), do: labels
  defp letter_labels(%{actor: actor}), do: platform_labels(actor)

  defp platform_labels(%{kind: :resident}), do: nil
  defp platform_labels(_witness_or_platform), do: [%{"kind" => "common_room"}]

  # A domain pair as the classifications take it: a slug of an account's
  # or a resident's life.
  defp pair_ok?(person, domain),
    do:
      is_binary(domain) and Regex.match?(~r/\A[a-z][a-z0-9-]{1,31}\z/, domain) and
        is_binary(person) and Regex.match?(~r/\A(account|resident):/, person)

  # A target: a pair, or nil for the common room.
  defp target_ok?(_person, nil), do: true
  defp target_ok?(person, domain), do: pair_ok?(person, domain)

  # Of `numbers`, the letters `read?` takes that the run `key` did not
  # send and that are not yet read under `mark`.
  defp route_coder_letter(m, "coder", key), do: active_coder_key(m, key)
  defp route_coder_letter(_m, _to, key), do: key

  defp active_coder_key(m, key) do
    case Map.get(m.superseded_coders, key) do
      nil -> key
      runtime -> Map.fetch!(m.coder_holders, runtime).session_key
    end
  end

  defp unread(m, numbers, key, mark, read?) do
    Enum.filter(numbers, fn n ->
      l = Map.get(m.letters, n)

      is_map(l) and read?.(l) and Map.get(l, :from_session) != key and
        not MapSet.member?(m.letter_reads, {n, mark})
    end)
  end

  # A read by a work run's key is its key's alone (kumbukumbu#137); any
  # other read is by name.
  defp read_mark(%{session: key}) when is_binary(key), do: {:session, key}
  defp read_mark(e), do: e.by
end
