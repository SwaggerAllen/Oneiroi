defmodule Oneiroi.Kumbukumbu.MemoryStore.Queries do
  @moduledoc """
  The memory tables' queries behind the memory store's facade,
  `Oneiroi.Kumbukumbu.MemoryStore`.
  """

  import Ecto.Query, only: [from: 2, dynamic: 2]
  import Oneiroi.Scope, only: [tenant: 0]

  alias Oneiroi.Kumbukumbu.ConversationStore

  alias Oneiroi.Kumbukumbu.ConversationStore.{
    Message,
    Session
  }

  alias Oneiroi.Kumbukumbu.MemoryStore.{
    Bookmark,
    BookmarkProposal,
    DerivedLabel,
    HouseLetter,
    React,
    RecordProposal,
    Revision,
    Tag,
    Tagging
  }

  alias Oneiroi.Repo

  # The name the work runs share the house's letters under (kumbukumbu#137).
  @work "Work"

  @doc "The highest bookmark number she has, 0 before her first: one indexed read."
  @spec max_bookmark_number(String.t()) :: non_neg_integer()
  def max_bookmark_number(resident_id),
    do:
      Repo.one(from(b in Bookmark, where: b.resident_id == ^resident_id, select: max(b.number))) ||
        0

  # The row policy is a three-way OR and never an index condition
  # (20261201000200), so a read that names only its resident names it
  # here, or Postgres walks every resident's letters.
  @doc "Every house letter of `resident_id`, oldest first (kumbukumbu#44)."
  @spec house_letters(String.t()) :: [HouseLetter.t()]
  def house_letters(resident_id),
    do: Repo.all(from(l in HouseLetter, where: l.resident_id == ^resident_id, order_by: l.number))

  @doc "`resident_id`'s house letters among `numbers`, whole, oldest first (kumbukumbu/letters#2)."
  @spec house_letters_numbered(String.t(), [integer()]) :: [HouseLetter.t()]
  def house_letters_numbered(_resident_id, []), do: []

  def house_letters_numbered(resident_id, numbers),
    do:
      Repo.all(
        from(l in HouseLetter,
          where: l.resident_id == ^resident_id and l.number in ^numbers,
          order_by: l.number
        )
      )

  @doc """
  The letters a conversation has not read (kumbukumbu/letters#2), whole,
  oldest first, each late answer with the notice that reported it: the
  inbox's membership (kumbukumbu#44, #137, #169) as a predicate of the
  statement. `reader` is a work run's `{:work, key, title}`, her
  coder's `{:coder, key, title}`, or a conversation's name.
  """
  @spec house_letters_unread(String.t(), term()) :: [HouseLetter.t()]
  def house_letters_unread(resident_id, reader),
    do:
      Repo.all(
        from(l in HouseLetter,
          where: l.resident_id == ^resident_id,
          where: ^unread(reader),
          order_by: l.number,
          select_merge: ^%{noticed_as: noticed()}
        )
      )

  @doc "One of her letters by number, whole, with the notice that reported it (kumbukumbu#142), or nil: one statement."
  @spec house_letter_noticed(String.t(), integer()) :: HouseLetter.t() | nil
  def house_letter_noticed(resident_id, number),
    do:
      Repo.one(
        from(l in HouseLetter,
          where: l.resident_id == ^resident_id and l.number == ^number,
          select_merge: ^%{noticed_as: noticed()}
        )
      )

  @doc """
  The notice that reported a letter (kumbukumbu#142), the latest when
  there are several, as a dynamic over the letter: what the envelopes'
  fold gives every letter, read for the rows a statement returns alone.
  """
  @spec noticed() :: Ecto.Query.DynamicExpr.t()
  def noticed,
    do:
      dynamic(
        [l],
        fragment(
          "(SELECT max(n.number) FROM kumbukumbu_house_letter AS n WHERE n.resident_id = ? AND n.notice_of = ?)",
          l.resident_id,
          l.number
        )
      )

  # A work run's (kumbukumbu#137): a letter to its key, unread for that
  # key, and the house's letters as the runs share them, unread under
  # `Work`; never one it sent.
  defp unread({:work, key, _title}) do
    to_key = dynamic([l], fragment("coalesce(? = ?, false)", l.to_session, ^key))

    dynamic(
      [l],
      not fragment("coalesce(? = ?, false)", l.from_session, ^key) and
        ((^to_key and ^unread_at(key)) or
           (not (^to_key) and ^work_house() and ^unread_by_name(@work)))
    )
  end

  # Her coder's (kumbukumbu#169): a letter to `coder` by its key alone,
  # every other by the conversation's name.
  defp unread({:coder, key, title}) do
    dynamic(
      [l],
      (fragment("coalesce(? = 'coder', false)", l.to_name) and
         fragment("coalesce(? = ?, false)", l.to_session, ^key) and
         not fragment("coalesce(? = ?, false)", l.from_session, ^key) and ^unread_at(key)) or
        ^unread(title)
    )
  end

  # A conversation's (kumbukumbu#44): to its name or the house, not
  # `coder`, not sent by it (Memory's `sent_by?/2`), unread by its name.
  defp unread(name) when is_binary(name) do
    dynamic(
      [l],
      (l.to_name == ^name or l.to_name == "house") and l.to_name != "coder" and
        not fragment("coalesce(? = ?, false)", l.from_name, ^name) and ^unread_by_name(name)
    )
  end

  # A conversation with no name: the house's letters, as the filter read
  # them, from any named sender.
  defp unread(nil),
    do:
      dynamic(
        [l],
        (is_nil(l.to_name) or l.to_name == "house") and not is_nil(l.from_name)
      )

  defp unread_at(key),
    do: dynamic([l], not fragment("? = ANY(coalesce(?, '{}'))", ^key, l.read_sessions))

  defp unread_by_name(name),
    do: dynamic([l], not fragment("? = ANY(coalesce(?, '{}'))", ^name, l.read_by))

  # The house's letters as the work runs share them: to the house, or to
  # the name `Work` before runs were titled, and from no work run.
  defp work_house,
    do:
      dynamic(
        [l],
        (l.to_name == "house" or (l.to_name == @work and is_nil(l.to_session))) and
          not fragment("coalesce(? = ?, false)", l.from_name, @work) and is_nil(l.run)
      )

  @doc """
  The query of her open letters among `numbers` (kumbukumbu/retrieval#5):
  none sealed and none sent from a `locked` session, each with its
  citation, its own labels, its link and its writing turn, for recall's
  admission to label and check in the statement; nil for none. Not run
  here.
  """
  @spec house_letters_recall(String.t(), [integer()], [String.t()]) :: Ecto.Query.t() | nil
  def house_letters_recall(_resident_id, [], _locked), do: nil

  def house_letters_recall(resident_id, numbers, locked),
    do:
      from(l in HouseLetter,
        where: l.resident_id == ^resident_id and l.number in ^numbers and not l.sealed,
        where: is_nil(l.from_session) or l.from_session not in ^locked,
        select: %{
          resident_id: l.resident_id,
          citation: fragment("'letter/' || ?", l.number),
          record_id: fragment("?::text", l.number),
          own: l.labels,
          link: l.link,
          turn_ref: l.turn_ref,
          number: l.number,
          text: l.text,
          sent_at: l.sent_at
        }
      )

  @doc "The writing turn of each of `resident_id`'s letters among `numbers`: `{number, turn_ref, from_session}`."
  @spec house_letter_turns(String.t(), [integer()]) :: [
          {integer(), String.t() | nil, String.t() | nil}
        ]
  def house_letter_turns(resident_id, numbers),
    do:
      Repo.all(
        from(l in HouseLetter,
          where: l.resident_id == ^resident_id and l.number in ^numbers,
          select: {l.number, l.turn_ref, l.from_session}
        )
      )

  @doc "The house letters addressed to exactly the session `key`, oldest first (kumbukumbu#137, #143)."
  @spec house_letters_to(String.t()) :: [HouseLetter.t()]
  def house_letters_to(key),
    do:
      Repo.all(
        from(l in HouseLetter, where: ^tenant(), where: l.to_session == ^key, order_by: l.number)
      )

  @doc "One of `resident_id`'s house letters by its key (kumbukumbu/letters#2), or nil."
  @spec house_letter(String.t(), integer()) :: HouseLetter.t() | nil
  def house_letter(resident_id, number),
    do:
      Repo.one(
        from(l in HouseLetter, where: l.resident_id == ^resident_id and l.number == ^number)
      )

  @doc "The derived labels of records of `kind` among `ids` (kumbukumbu#101), as `{record_id, labels}`."
  def derived_labels(kind, ids),
    do:
      Repo.all(
        from(d in DerivedLabel,
          where: ^tenant(),
          where: d.kind == ^kind and d.record_id in ^ids,
          select: {d.record_id, d.labels}
        )
      )

  @doc "The records of `kind` she classified herself (kumbukumbu#110), `{record_id, labels}`; all of them when `ids` is nil."
  def classified_labels(kind, nil),
    do:
      Repo.all(
        from(d in DerivedLabel,
          where: ^tenant(),
          where: d.kind == ^kind and not is_nil(d.classified_at),
          select: {d.record_id, d.labels}
        )
      )

  def classified_labels(kind, ids),
    do:
      Repo.all(
        from(d in DerivedLabel,
          where: ^tenant(),
          where: d.kind == ^kind and d.record_id in ^ids and not is_nil(d.classified_at),
          select: {d.record_id, d.labels}
        )
      )

  @doc "The witness's classification proposals on her records waiting on her (kumbukumbu#135), oldest first."
  @spec record_proposals() :: [RecordProposal.t()]
  def record_proposals,
    do:
      Repo.all(
        from(p in RecordProposal,
          where: ^tenant(),
          order_by: [asc: p.proposed_at, asc: p.record_id]
        )
      )

  @doc "The newest `limit` letters' envelopes (kumbukumbu#74): who to whom, when, read by whom; never the words."
  @spec letter_envelopes(pos_integer()) :: [map()]
  def letter_envelopes(limit),
    do:
      Repo.all(
        from(l in HouseLetter,
          where: ^tenant(),
          order_by: [desc: l.number],
          limit: ^limit,
          select: %{
            number: l.number,
            from_name: l.from_name,
            to_name: l.to_name,
            in_reply_to: l.in_reply_to,
            sent_at: l.sent_at,
            read_by: l.read_by,
            read_at: l.read_at,
            sealed: l.sealed,
            parties: l.parties
          }
        )
      )

  @doc "How many bookmarks each local day holds (kumbukumbu#58): by the moment's instant, its anchor's or else its making's, in `[from, to)`."
  @spec bookmark_days(String.t(), DateTime.t(), DateTime.t()) :: [{String.t(), non_neg_integer()}]
  def bookmark_days(zone, from, to) do
    Repo.all(
      from(b in Bookmark,
        where: ^tenant(),
        where:
          coalesce(b.anchor_at, b.created_at) >= type(^from, :utc_datetime_usec) and
            coalesce(b.anchor_at, b.created_at) < type(^to, :utc_datetime_usec),
        group_by: selected_as(:day),
        select:
          {selected_as(
             fragment(
               "to_char((? AT TIME ZONE 'UTC') AT TIME ZONE ?, 'YYYY-MM-DD')",
               coalesce(b.anchor_at, b.created_at),
               ^zone
             ),
             :day
           ), count()}
      )
    )
  end

  @doc "The outputs dispatched after a captured reply, under its resident scope."
  @spec delivered_feedback_outputs(String.t(), String.t()) :: [map()]
  def delivered_feedback_outputs(key, turn_ref) do
    numbers =
      Repo.all(
        from(l in HouseLetter,
          where: ^tenant(),
          where: l.turn_ref == ^turn_ref and l.from_session == ^key,
          select: l.number
        )
      )

    letters = Enum.map(numbers, &%{"kind" => "letter", "ref" => to_string(&1)})

    case Map.get(ConversationStore.thread_replies(key, [turn_ref]), turn_ref) do
      %{thread: thread, reply: n} ->
        letters ++ [%{"kind" => "household", "ref" => "#{thread}##{n}"}]

      nil ->
        letters
    end
  end

  @doc "The resident's pinned bookmarks, newest first, each with its tags."
  @spec pinned_bookmarks() :: [Bookmark.t()]
  def pinned_numbers,
    do:
      Repo.all(
        from(b in Bookmark,
          where: ^tenant(),
          where: not is_nil(b.pinned_at),
          order_by: [desc: b.number],
          select: b.number
        )
      )

  def pinned_bookmarks do
    from(b in Bookmark,
      where: ^tenant(),
      where: not is_nil(b.pinned_at),
      order_by: [desc: b.number]
    )
    |> Repo.all()
    |> with_tags()
  end

  @doc """
  The query of her bookmarks recall may rank, draw or name as a door at
  all (kumbukumbu/retrieval#5): none pinned, since the pins are never
  ranked (kumbukumbu#45), and none made in a `locked` session
  (kumbukumbu#62), each with its citation, its anchor and session, the
  domain the index splits by (its anchor turn's, else its session's,
  `Oneiroi.Kumbukumbu.Domains.Rooms.attach/2`'s rule), the labels
  recall's admission checks (its anchor turn's, else its session's), its
  line, weight and instants. The domain and the labels are one look at
  the anchor turn a bookmark, a lateral join the planner inlines
  (kumbukumbu/retrieval#9). `numbers`, if given, keeps those alone. Not
  run here.
  """
  @spec bookmarks_recall(String.t(), [String.t()], [pos_integer()] | nil) :: Ecto.Query.t()
  def bookmarks_recall(resident_id, locked, numbers \\ nil)

  def bookmarks_recall(resident_id, locked, nil),
    do:
      from(b in Bookmark,
        left_lateral_join:
          r in fragment(
            "SELECT domain_key, labels FROM kumbukumbu_bookmark_room(?, ?, ?)",
            b.resident_id,
            b.session_key,
            b.anchor_ref
          ),
        on: true,
        where: b.resident_id == ^resident_id and is_nil(b.pinned_at),
        where: is_nil(b.session_key) or b.session_key not in ^locked,
        select: %{
          resident_id: b.resident_id,
          citation: fragment("'bookmark/' || ?", b.number),
          number: b.number,
          anchor_ref: b.anchor_ref,
          session_key: b.session_key,
          domain_key: r.domain_key,
          labels: type(r.labels, {:array, :map}),
          line: b.line,
          summary: b.summary,
          weight: b.weight,
          weighed_at: b.weighed_at,
          created_at: b.created_at
        }
      )

  def bookmarks_recall(resident_id, locked, numbers),
    do: from(b in bookmarks_recall(resident_id, locked, nil), where: b.number in ^numbers)

  @doc "Her bookmarks among `numbers`, newest first, without their tags: one statement."
  @spec bookmarks_among([pos_integer()]) :: [Bookmark.t()]
  def bookmarks_among([]), do: []

  def bookmarks_among(numbers),
    do:
      Repo.all(
        from(b in Bookmark,
          where: ^tenant(),
          where: b.number in ^numbers,
          order_by: [desc: b.number]
        )
      )

  @doc "Her bookmarks among `numbers`, newest first, each with its tags."
  @spec bookmarks_numbered([pos_integer()]) :: [Bookmark.t()]
  def bookmarks_numbered([]), do: []

  def bookmarks_numbered(numbers) do
    from(b in Bookmark,
      where: ^tenant(),
      where: b.number in ^numbers,
      order_by: [desc: b.number]
    )
    |> Repo.all()
    |> with_tags()
  end

  @doc "The resident's bookmarks, newest first, each with its tags."
  @spec bookmarks() :: [Bookmark.t()]
  def bookmarks do
    from(b in Bookmark, where: ^tenant(), order_by: [desc: b.number]) |> Repo.all() |> with_tags()
  end

  @doc """
  A page of the resident's bookmarks, newest first by number (kumbukumbu
  #57): the first `limit` below `before` (nil for the newest) whose moment,
  its anchor's instant or else its making's, falls in `[from, to)` (either
  nil for open), each with its tags, and whether more remain.
  """
  @spec bookmarks_page(
          pos_integer() | nil,
          pos_integer(),
          DateTime.t() | nil,
          DateTime.t() | nil
        ) :: {[Bookmark.t()], boolean()}
  def bookmarks_page(before, limit, from, to) do
    query = from(b in Bookmark, where: ^tenant(), order_by: [desc: b.number], limit: ^(limit + 1))
    query = if before, do: from(b in query, where: b.number < ^before), else: query

    query =
      if from,
        do:
          from(b in query,
            where: coalesce(b.anchor_at, b.created_at) >= type(^from, :utc_datetime_usec)
          ),
        else: query

    query =
      if to,
        do:
          from(b in query,
            where: coalesce(b.anchor_at, b.created_at) < type(^to, :utc_datetime_usec)
          ),
        else: query

    rows = Repo.all(query)
    {rows |> Enum.take(limit) |> with_tags(), length(rows) > limit}
  end

  @doc "The timeline's bookmarks with their anchors, for their domains (kumbukumbu/domains#14)."
  @spec timeline_anchors() :: [map()]
  def timeline_anchors,
    do:
      Repo.all(
        from(b in Bookmark,
          where: ^tenant(),
          where: not is_nil(b.pinned_at) or b.importance >= 2,
          select: %{number: b.number, session_key: b.session_key, anchor_ref: b.anchor_ref}
        )
      )

  @doc """
  The timeline's bookmarks (kumbukumbu#51), oldest first by when the
  moment was: of those since `since` pinned or weighed 2 and up, the
  latest `max`; before it, every pin and the latest `max` weighed 3 and
  up. What the timeline can show, never every bookmark it might.
  """
  def timeline_bookmarks(resident_id, since, max) do
    mine = from(b in Bookmark, where: b.resident_id == ^resident_id)

    recent =
      from(b in mine,
        where:
          (not is_nil(b.pinned_at) or b.importance >= 2) and
            coalesce(b.anchor_at, b.created_at) >= ^since,
        order_by: [desc: coalesce(b.anchor_at, b.created_at), desc: b.number],
        limit: ^max
      )

    pins =
      from(b in mine,
        where: not is_nil(b.pinned_at) and coalesce(b.anchor_at, b.created_at) < ^since
      )

    weighed =
      from(b in mine,
        where:
          is_nil(b.pinned_at) and b.importance >= 3 and
            coalesce(b.anchor_at, b.created_at) < ^since,
        order_by: [desc: coalesce(b.anchor_at, b.created_at), desc: b.number],
        limit: ^max
      )

    [recent, pins, weighed]
    |> Enum.flat_map(&Repo.all(timeline_fields(&1)))
    |> Enum.sort_by(&{DateTime.to_unix(&1.at, :microsecond), &1.number})
  end

  defp timeline_fields(query),
    do:
      from(b in query,
        select: %{
          number: b.number,
          line: b.line,
          at: coalesce(b.anchor_at, b.created_at),
          pinned: not is_nil(b.pinned_at),
          importance: b.importance,
          status: b.status,
          weighed_at: b.weighed_at
        }
      )

  @doc "The anchors of the bookmarks numbered (kumbukumbu/domains#12): `%{number, session_key, anchor_ref}`, for their domains."
  def bookmark_anchors(numbers),
    do:
      Repo.all(
        from(b in Bookmark,
          where: ^tenant(),
          where: b.number in ^numbers,
          select: %{number: b.number, session_key: b.session_key, anchor_ref: b.anchor_ref}
        )
      )

  @doc """
  What retrieval's metadata needs of the bookmarks numbered, no words or
  tags: `%{number, session_key, anchor_ref, pinned_at, weighed_at,
  created_at, turns_back}`.
  """
  def bookmark_identities(numbers),
    do:
      Repo.all(
        from(b in Bookmark,
          where: ^tenant(),
          where: b.number in ^numbers,
          select: %{
            number: b.number,
            session_key: b.session_key,
            anchor_ref: b.anchor_ref,
            pinned_at: b.pinned_at,
            weighed_at: b.weighed_at,
            created_at: b.created_at,
            turns_back: b.turns_back
          }
        )
      )

  @doc "One bookmark by number, with its tags."
  @spec bookmark(pos_integer()) :: Bookmark.t() | nil
  def bookmark(number) do
    case Repo.one(from(b in Bookmark, where: ^tenant(), where: b.number == ^number)) do
      nil -> nil
      row -> row |> List.wrap() |> with_tags() |> hd()
    end
  end

  @doc "The open bookmark proposals, oldest first."
  @spec open_proposals() :: [BookmarkProposal.t()]
  def open_proposals,
    do:
      Repo.all(
        from(p in BookmarkProposal,
          where: ^tenant(),
          where: p.state == "open",
          order_by: [asc: p.proposed_at]
        )
      )

  @doc "The bookmark proposals in `states` (open, accepted, declined), oldest first (kumbukumbu#63)."
  @spec proposals_in([String.t()]) :: [BookmarkProposal.t()]
  def proposals_in(states) when is_list(states),
    do:
      Repo.all(
        from(p in BookmarkProposal,
          where: ^tenant(),
          where: p.state in ^states,
          order_by: [asc: p.proposed_at]
        )
      )

  @doc "Bookmarks readable for citation following or witness read-back (kumbukumbu#180, #181)."
  def readable_citation_bookmarks([], _session_key), do: MapSet.new()

  def readable_citation_bookmarks(numbers, session_key) do
    numbers
    |> citation_bookmarks()
    |> citation_bookmark_door(session_key)
    |> Repo.all()
    |> MapSet.new()
  end

  defp citation_bookmarks(numbers) do
    from(b in Bookmark,
      left_join: s in Session,
      on: s.resident_id == b.resident_id and s.key == b.session_key,
      left_join: m in Message,
      on:
        m.resident_id == b.resident_id and m.session_key == b.session_key and
          m.turn_ref == b.anchor_ref and m.sealed,
      where: ^tenant(),
      where: b.number in ^numbers and is_nil(m.sequence),
      select: b.number,
      distinct: true
    )
  end

  defp citation_bookmark_door(query, nil) do
    from([_b, s] in query, where: is_nil(s.key) or s.private == false or s.shared)
  end

  defp citation_bookmark_door(query, key) do
    from([_b, s] in query,
      where: is_nil(s.key) or s.private == false or s.shared or s.key == ^key
    )
  end

  @doc "The tag set, every state, by slug."
  @spec tags() :: [Tag.t()]
  def tags, do: Repo.all(from(t in Tag, where: ^tenant(), order_by: [asc: t.slug]))

  @doc "The taggings on one target."
  @spec taggings(String.t(), String.t()) :: [Tagging.t()]
  def taggings(kind, id),
    do:
      Repo.all(
        from(t in Tagging,
          where: ^tenant(),
          where: t.target_kind == ^kind and t.target_id == ^id,
          order_by: [asc: t.tag]
        )
      )

  @doc "Everything carrying a tag: one query across every record kind (spec §6.3)."
  @spec tagged(String.t()) :: [Tagging.t()]
  def tagged(slug),
    do:
      Repo.all(
        from(t in Tagging,
          where: ^tenant(),
          where: t.tag == ^slug,
          order_by: [asc: t.target_kind, asc: t.target_id]
        )
      )

  # One query for the tags of a set of bookmarks rather than one per row.
  defp with_tags([]), do: []

  defp with_tags(rows) do
    ids = Enum.map(rows, &Integer.to_string(&1.number))

    tags =
      from(t in Tagging,
        where: ^tenant(),
        where: t.target_kind == "bookmark" and t.target_id in ^ids,
        select: {t.target_id, t.tag}
      )
      |> Repo.all()
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    Enum.map(rows, fn b ->
      %{b | tags: tags |> Map.get(Integer.to_string(b.number), []) |> Enum.sort()}
    end)
  end

  # ---- revisions ----

  @doc "Every revision, newest first."
  def revisions, do: Repo.all(from(r in Revision, where: ^tenant(), order_by: [desc: r.number]))

  @doc "The revisions on one target, applied and proposed, in order."
  def revisions_of(kind, target_id) do
    Repo.all(
      from(r in Revision,
        where: ^tenant(),
        where:
          r.target_kind == ^kind and r.target_id == ^target_id and
            r.state != "declined",
        order_by: r.number
      )
    )
  end

  @doc "The reacts, oldest first; `untold: true` for those not yet told her (kumbukumbu#56), `path:` for one document's (#61)."
  @spec reacts(keyword()) :: [React.t()]
  def reacts(opts \\ []) do
    q = from(r in React, where: ^tenant(), order_by: r.number)
    q = if opts[:untold], do: from(r in q, where: is_nil(r.told_at)), else: q

    q =
      if opts[:session_key],
        do: from(r in q, where: r.session_key == ^opts[:session_key]),
        else: q

    q = if opts[:by], do: from(r in q, where: r.by == ^opts[:by]), else: q
    q = if opts[:path], do: from(r in q, where: r.path == ^opts[:path]), else: q
    Repo.all(q)
  end

  @doc "Whether a house letter of that number exists (kumbukumbu#56)."
  @spec letter?(integer()) :: boolean()
  def letter?(number),
    do: Repo.exists?(from(l in HouseLetter, where: ^tenant(), where: l.number == ^number))
end
