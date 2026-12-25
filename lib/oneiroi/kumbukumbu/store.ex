defmodule Oneiroi.Kumbukumbu.Store do
  @moduledoc """
  Memory's projections and the queries over them (conventions §6): the
  sessions, the messages, the capture failures and the context
  injections. Sessions and messages are scoped both ways (spec §6.3):
  `resident_id` is the resident's and `account_id` the account party to
  the session, which for a solo session is the witness's, so the resident
  reads everything and an account reads what it was party to. After a
  custody transfer the new witness is party to nothing that came before,
  which is the export wall (spec §6.12).
  """

  # The rows that fingerprint a turn's input rather than name something
  # it drew on (kumbukumbu#120).
  @fingerprints ["withheld", "context"]
  import Ecto.Query, only: [from: 2, dynamic: 1, dynamic: 2, subquery: 1]
  import Oneiroi.Scope, only: [tenant: 0, tenant: 1]
  import Pgvector.Ecto.Query, only: [cosine_distance: 2]

  alias Oneiroi.Apsu.Nearest
  alias Oneiroi.Apsu.Nearest.Order
  require Order

  alias Oneiroi.Kumbukumbu.Conversation
  alias Oneiroi.Kumbukumbu.Edges.EdgeTables
  alias Oneiroi.Kumbukumbu.Error

  # The schemas, one file an aggregate under `store/` (the no-impact
  # brief's E5); the queries over them stay here.
  alias Oneiroi.Kumbukumbu.Store.{
    Bookmark,
    BookmarkProposal,
    CaptureFailure,
    CitationEdge,
    ContextInjection,
    DerivedLabel,
    Edge,
    HouseLetter,
    Message,
    Passage,
    React,
    RecordChunk,
    RecordProposal,
    RetrievalCount,
    RetrievalUse,
    Revision,
    Session,
    Tag,
    Tagging,
    ThreadReply,
    Turn,
    Vector
  }

  alias Oneiroi.Repo

  @doc "One session by key, under whatever scope the caller holds."
  @spec session(String.t()) :: Session.t() | nil
  def session(key), do: Repo.one(from(s in Session, where: ^tenant(:both), where: s.key == ^key))

  @doc "The session of `adapter` with a turn started and not yet captured, newest first."
  @spec open_turn(String.t()) :: Session.t() | nil
  def open_turn(adapter),
    do:
      Repo.one(
        from(s in Session,
          where: ^tenant(:both),
          where: s.adapter == ^adapter and not is_nil(s.open_turn_ref),
          order_by: [desc: s.last_turn_at, desc: s.opened_at],
          limit: 1
        )
      )

  @doc "Every session of `adapter` with a turn started and not yet captured, newest first (kumbukumbu#41)."
  @spec open_turns(String.t()) :: [Session.t()]
  def open_turns(adapter),
    do:
      Repo.all(
        from(s in Session,
          where: ^tenant(:both),
          where: s.adapter == ^adapter and not is_nil(s.open_turn_ref),
          order_by: [desc: s.open_turn_at, desc: s.opened_at, asc: s.key]
        )
      )

  @doc """
  The sessions of `kinds` with a turn open or spoken in since `since`,
  in any order (kumbukumbu#42). Filtered here rather than over every
  session the resident ever had, because every turn reads it and the
  sessions only accumulate.
  """
  @spec open_since([String.t()], DateTime.t(), DateTime.t()) :: [Session.t()]
  def open_since(kinds, since, flight_since) do
    Repo.all(
      from(s in Session,
        where: ^tenant(:both),
        where:
          s.kind in ^kinds and
            ((not is_nil(s.open_turn_ref) and s.open_turn_at >= ^flight_since) or
               s.last_turn_at >= ^since or
               (is_nil(s.last_turn_at) and s.opened_at >= ^since))
      )
    )
  end

  @doc """
  How many injections each turn of a session recorded, by turn ref: the
  inspector's counts. Given `turn_refs`, only those turns' (the turns on
  the page read): kumbukumbu#122, every page once counted the whole
  session's injections, a scan of the table.
  """
  @spec drew_on(String.t(), [String.t()] | :all) :: %{String.t() => non_neg_integer()}
  def drew_on(key, turn_refs \\ :all)

  def drew_on(_key, []), do: %{}

  def drew_on(key, turn_refs) do
    # The input's fingerprints (kumbukumbu#120) are not things it drew on.
    from(i in ContextInjection,
      where: ^tenant(:both),
      where: i.session_key == ^key and i.label not in ^@fingerprints,
      group_by: i.turn_ref,
      select: {i.turn_ref, count(i.position)}
    )
    |> of_turns(turn_refs)
    |> Repo.all()
    |> Map.new()
  end

  defp of_turns(query, :all), do: query
  defp of_turns(query, refs), do: from(i in query, where: i.turn_ref in ^refs)

  @doc "The sessions the scope sees, newest first."
  @spec sessions() :: [Session.t()]
  def sessions,
    do: Repo.all(from(s in Session, where: ^tenant(:both), order_by: [desc: s.opened_at]))

  @doc """
  A resident's first main conversation the scope sees, the earliest
  opened (its key breaking a tie), or nil: the one row, read in the
  database, never every session to pick it from.
  """
  @spec first_main(String.t()) :: Session.t() | nil
  def first_main(resident_id),
    do:
      Repo.one(
        from(s in Session,
          where: s.resident_id == ^resident_id and s.kind == "main",
          # Bytewise, as Elixir compares the keys.
          order_by: [asc: s.opened_at, asc: fragment("? COLLATE \"C\"", s.key)],
          limit: 1
        )
      )

  @doc "The messages of a session in order."
  @spec messages(String.t()) :: [Message.t()]
  def messages(key) do
    Repo.all(
      from(m in Message,
        where: ^tenant(:both),
        where: m.session_key == ^key,
        order_by: [asc: m.sequence, asc: m.position]
      )
    )
  end

  @doc """
  A conversation's messages from `offset` (0-based, in order), at most
  `limit` of them (kumbukumbu#94): a page read in the database, so a long
  conversation is never held whole to show part of it.
  """
  @spec messages_range(String.t(), non_neg_integer(), pos_integer()) :: [Message.t()]
  def messages_range(key, offset, limit),
    do:
      Repo.all(
        from(m in Message,
          where: ^tenant(:both),
          where: m.session_key == ^key,
          order_by: [asc: m.sequence, asc: m.position],
          offset: ^offset,
          limit: ^limit
        )
      )

  @doc "The turn ref of the message at a ledger's sequence in a session (kumbukumbu#163), or nil."
  @spec turn_of_sequence(String.t(), integer()) :: String.t() | nil
  def turn_of_sequence(key, sequence),
    do:
      Repo.one(
        from(m in Message,
          where: ^tenant(:both),
          where:
            m.session_key == ^key and m.sequence == ^sequence and
              not is_nil(m.turn_ref),
          order_by: [asc: m.position],
          limit: 1,
          select: m.turn_ref
        )
      )

  @doc "Whether any message of a turn is sealed to a letter's parties (kumbukumbu#95)."
  @spec turn_sealed?(String.t(), String.t()) :: boolean()
  def turn_sealed?(key, turn_ref) do
    Repo.exists?(
      from(m in Message,
        where: ^tenant(:both),
        where:
          m.session_key == ^key and m.turn_ref == ^turn_ref and
            m.sealed == true
      )
    )
  end

  @doc "The highest bookmark number she has, 0 before her first: one indexed read."
  @spec max_bookmark_number(String.t()) :: non_neg_integer()
  def max_bookmark_number(resident_id),
    do:
      Repo.one(from(b in Bookmark, where: b.resident_id == ^resident_id, select: max(b.number))) ||
        0

  @doc "Whether a conversation holds a turn: one indexed probe, never a count of what comes before it."
  @spec turn_exists?(String.t(), String.t()) :: boolean()
  def turn_exists?(key, turn_ref),
    do:
      Repo.exists?(
        from(m in Message,
          where: ^tenant(:both),
          where: m.session_key == ^key and m.turn_ref == ^turn_ref
        )
      )

  @doc "The 0-based place of a turn's first message in its conversation, and how many it has; nil when absent."
  @spec turn_place(String.t(), String.t()) :: {non_neg_integer(), pos_integer()} | nil
  def turn_place(key, turn_ref) do
    case Repo.one(
           from(m in Message,
             where: ^tenant(:both),
             where: m.session_key == ^key and m.turn_ref == ^turn_ref,
             order_by: [asc: m.sequence, asc: m.position],
             limit: 1
           )
         ) do
      nil ->
        nil

      first ->
        before =
          Repo.one(
            from(m in Message,
              where: ^tenant(:both),
              where:
                m.session_key == ^key and
                  (m.sequence < ^first.sequence or
                     (m.sequence == ^first.sequence and m.position < ^first.position)),
              select: count()
            )
          )

        n =
          Repo.one(
            from(m in Message,
              where: ^tenant(:both),
              where: m.session_key == ^key and m.turn_ref == ^turn_ref,
              select: count()
            )
          )

        {before, n}
    end
  end

  @doc "The turns that actually returned a filing's record, newest first (seshat#187)."
  def report_acts(id, number) do
    rows =
      Repo.all(
        from(u in __MODULE__.ReportAct,
          where: u.resident_id == ^id and u.filing == ^number,
          order_by: [desc: u.at, desc: u.turn_ref],
          select: {u.turn_ref, u.record}
        )
      )

    for {ref, r} <- rows do
      record = %{
        target: r["target"],
        how: r["how"],
        origin: "report",
        filing: number,
        paths: []
      }

      %{turn_ref: ref, records: [record]}
    end
  end

  @doc """
  Each target retrieval has touched, with how many times it was
  considered, returned and used, and when it was last returned and last
  used; `kind` narrows to targets of one kind (`bookmark`), `target` to
  one. Counted across sessions under the scope, so the resident's read is
  everything and a witness's is the sessions they are party to. Read
  from the running counts (kumbukumbu#123), a row per resident, party
  and target, summed by target as the uses were counted.
  """
  @carried ~w(promised)

  @spec retrieval_counts(keyword()) :: [map()]
  def retrieval_counts(opts \\ []) do
    query =
      from(c in RetrievalCount,
        where: ^tenant(:both),
        group_by: c.target,
        select: %{
          target: c.target,
          considered: type(sum(c.considered), :integer),
          returned: type(sum(c.returned), :integer),
          carried: type(sum(c.carried), :integer),
          used: type(sum(c.used), :integer),
          read: type(sum(c.read), :integer),
          last_read_at: max(c.last_read_at),
          last_returned_at: max(c.last_returned_at),
          last_used_at: max(c.last_used_at)
        }
      )

    query =
      case opts[:resident_id] do
        nil -> query
        id -> from(c in query, where: c.resident_id == ^id)
      end

    query =
      case opts[:kind] do
        nil -> query
        kind -> from(c in query, where: like(c.target, ^"#{kind}/%"))
      end

    query =
      case opts[:target] do
        nil -> query
        target -> from(c in query, where: c.target == ^target)
      end

    rows = Repo.all(query)
    if opts[:last_turn], do: last_turn(rows, opts[:resident_id]), else: rows
  end

  defp last_turn(rows, id) do
    names = Enum.map(rows, & &1.target)

    query =
      from(u in RetrievalUse,
        where: ^tenant(:both),
        where: u.target in ^names and u.stage != "feedback",
        distinct: u.target,
        order_by: [asc: u.target, desc: u.at, desc: u.turn_ref],
        select: {u.target, u.turn_ref}
      )

    scoped = if id, do: from(u in query, where: u.resident_id == ^id), else: query
    latest = Map.new(Repo.all(scoped))
    Enum.map(rows, &Map.put(&1, :last_turn_ref, latest[&1.target]))
  end

  @doc """
  The counts a set of new uses adds, one entry per target (kumbukumbu#123):
  what the fold adds to `kumbukumbu_retrieval_count`. A section loaded
  whole on every turn (`promised`, every open commitment) was never
  chosen, so it is carried, not considered or returned (kumbukumbu#52).
  The backfill migration (`20261201000300`) is this in SQL.
  """
  @spec count_uses([%{target: String.t(), stage: String.t(), via: String.t(), at: DateTime.t()}]) ::
          [map()]
  def count_uses(uses) do
    uses
    |> Enum.reject(&(&1.stage == "feedback"))
    |> Enum.group_by(& &1.target)
    |> Enum.map(fn {target, rows} ->
      %{
        target: target,
        considered: Enum.count(rows, &(&1.stage == "considered" and &1.via not in @carried)),
        returned: Enum.count(rows, &(&1.stage == "returned" and &1.via not in @carried)),
        carried:
          Enum.count(
            rows,
            &(&1.stage == "carried" or (&1.stage == "returned" and &1.via in @carried))
          ),
        used: Enum.count(rows, &(&1.stage == "used")),
        read: Enum.count(rows, &(&1.stage == "read")),
        last_read_at: latest(rows, "read"),
        last_returned_at: latest(rows, "returned"),
        last_used_at: latest(rows, "used")
      }
    end)
  end

  defp latest(rows, stage) do
    case for(r <- rows, r.stage == stage, do: r.at) do
      [] -> nil
      ats -> Enum.max(ats, DateTime)
    end
  end

  @doc "How many messages the resident wrote in a session after an instant (kumbukumbu#75): the witness's unread count, a thread reply's left out (kumbukumbu#146)."
  @spec said_after(String.t(), DateTime.t()) :: non_neg_integer()
  def said_after(session_key, %DateTime{} = since),
    do:
      Repo.one(
        from(m in Message,
          left_join: t in ThreadReply,
          on:
            t.resident_id == m.resident_id and t.session_key == m.session_key and
              t.turn_ref == m.turn_ref,
          where: ^tenant(:both),
          where:
            m.session_key == ^session_key and m.role == "assistant" and
              m.sent_at > ^since and
              is_nil(t.turn_ref),
          select: count()
        )
      )

  @doc "The thread each of a session's turns is a reply in (kumbukumbu#146), by turn ref: those of `turn_refs` that are."
  @spec thread_replies(String.t(), [String.t()]) :: %{String.t() => map()}
  def thread_replies(_key, []), do: %{}

  def thread_replies(key, turn_refs),
    do:
      Repo.all(
        from(t in ThreadReply,
          where: ^tenant(:both),
          where: t.session_key == ^key and t.turn_ref in ^turn_refs,
          select: {t.turn_ref, %{thread: t.thread, reply: t.reply}}
        )
      )
      |> Map.new()

  @doc "The words of a session's calls of one tool at or after an instant, oldest first (kumbukumbu#78)."
  @spec tool_calls_after(String.t(), String.t(), DateTime.t()) :: [String.t()]
  def tool_calls_after(session_key, name, %DateTime{} = since) do
    prefix = name <> "("

    Repo.all(
      from(m in Message,
        where: ^tenant(:both),
        where:
          m.session_key == ^session_key and m.role == "tool" and
            m.sent_at >= ^since and
            like(m.content, ^(prefix <> "%")),
        order_by: [m.sequence, m.position],
        select: m.content
      )
    )
  end

  @doc """
  Tool calls in `[from, to)` counted by the model that made them
  (kumbukumbu#114): a row's words are `name(arguments) -> answer`, and a
  call failed when its answer begins with one of `failures` (the brain's
  own replies to a malformed or unknown call). Counted in the database,
  so no words leave it.
  """
  @spec tool_call_counts(DateTime.t(), DateTime.t(), [String.t()]) :: [map()]
  def tool_call_counts(from_at, to_at, failures) do
    patterns = Enum.map(failures, &("%) -> " <> &1 <> "%"))

    from(m in Message,
      where: ^tenant(:both),
      where:
        m.role == "tool" and m.sent_at >= ^from_at and m.sent_at < ^to_at and
          not is_nil(m.model),
      group_by: m.model,
      select: %{
        model: m.model,
        calls: count(),
        failed: fragment("count(*) FILTER (WHERE ? LIKE ANY(?))", m.content, ^patterns)
      }
    )
    |> Repo.all()
  end

  @doc "The tool rows in `[from, to)`, oldest first (kumbukumbu#101): each its session, turn, words and instant."
  def tool_rows(from_at, to_at),
    do:
      Repo.all(
        from(m in Message,
          where: ^tenant(:both),
          where: m.role == "tool" and m.sent_at >= ^from_at and m.sent_at < ^to_at,
          order_by: [asc: m.sent_at, asc: m.sequence, asc: m.position],
          select: %{
            session_key: m.session_key,
            turn_ref: m.turn_ref,
            content: m.content,
            sent_at: m.sent_at
          }
        )
      )

  # The row policy is a three-way OR and never an index condition
  # (20261201000200), so a read that names only its resident names it
  # here, or Postgres walks every resident's letters.
  @doc "Every house letter of `resident_id`, oldest first (kumbukumbu#44)."
  @spec house_letters(String.t()) :: [HouseLetter.t()]
  def house_letters(resident_id),
    do: Repo.all(from(l in HouseLetter, where: l.resident_id == ^resident_id, order_by: l.number))

  @doc "`resident_id`'s house letters among `numbers`, whole, oldest first (kumbukumbu#241)."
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

  @doc "One of `resident_id`'s house letters by its key (kumbukumbu#241), or nil."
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

  @doc """
  A page of a session's messages, in order: the last `limit` before the
  `{sequence, position}` cursor, or the last `limit` of all when the
  cursor is nil, and whether earlier ones remain. The chat reads the
  newest page first and pages back as the reader scrolls up, so a long
  conversation is never read whole to show its last screen.
  """
  @spec messages_page(String.t(), {integer(), integer()} | nil, pos_integer()) ::
          {[Message.t()], boolean()}
  def messages_page(key, before, limit) do
    rows =
      from(m in Message,
        where: ^tenant(:both),
        where: m.session_key == ^key,
        order_by: [desc: m.sequence, desc: m.position],
        limit: ^(limit + 1)
      )
      |> before_cursor(before)
      |> Repo.all()

    {rows |> Enum.take(limit) |> Enum.reverse(), length(rows) > limit}
  end

  @doc """
  A page of a session's messages forward (kumbukumbu#57): the first
  `limit` after the `{sequence, position}` cursor, or the first `limit`
  of all when it is nil, in order, and whether later ones remain.
  `opts`: `turn:` keeps one turn's messages, `fields:` reads only those
  columns besides the cursor's and the turn ref (sima-qian#95).
  """
  @spec messages_after(String.t(), {integer(), integer()} | nil, non_neg_integer(), keyword()) ::
          {[Message.t()], boolean()}
  def messages_after(key, after_cursor, limit, opts \\ []) do
    rows =
      from(m in Message,
        where: ^tenant(:both),
        where: m.session_key == ^key,
        order_by: [asc: m.sequence, asc: m.position],
        limit: ^(limit + 1)
      )
      |> after_cursor(after_cursor)
      |> of_turn(Keyword.get(opts, :turn))
      |> only(Keyword.get(opts, :fields))
      |> Repo.all()

    {Enum.take(rows, limit), length(rows) > limit}
  end

  # One turn's messages alone, when `turn:` names it.
  defp of_turn(query, nil), do: query
  defp of_turn(query, ref), do: from(m in query, where: m.turn_ref == ^ref)

  # Only the columns a reader renders, when `fields:` names them (the
  # cursor's and the turn's always), so words it never shows are never
  # read (sima-qian#95).
  defp only(query, nil), do: query

  defp only(query, fields),
    do:
      from(m in query, select: struct(m, ^Enum.uniq([:sequence, :position, :turn_ref | fields])))

  defp after_cursor(query, nil), do: query

  defp after_cursor(query, {sequence, position}),
    do:
      from(m in query,
        where: m.sequence > ^sequence or (m.sequence == ^sequence and m.position > ^position)
      )

  @doc """
  The message an anchor read centres on (kumbukumbu#57): the one at a
  `{sequence, position}` cursor, the first message of a turn by its
  ref, or the message nearest an instant (kumbukumbu#68); nil when the
  session holds none.
  """
  @spec anchor_message(
          String.t(),
          {:cursor, {integer(), integer()}} | {:turn, String.t()} | {:at, DateTime.t()}
        ) ::
          Message.t() | nil
  def anchor_message(key, {:cursor, {sequence, position}}),
    do:
      Repo.one(
        from(m in Message,
          where: ^tenant(:both),
          where:
            m.session_key == ^key and m.sequence == ^sequence and
              m.position == ^position,
          limit: 1
        )
      )

  # An instant (kumbukumbu#68): the first message sent at or after it,
  # else the last before it, so a time past the session's end lands on
  # its newest message.
  def anchor_message(key, {:at, %DateTime{} = at}) do
    Repo.one(
      from(m in Message,
        where: ^tenant(:both),
        where: m.session_key == ^key and m.sent_at >= ^at,
        order_by: [asc: m.sent_at, asc: m.sequence, asc: m.position],
        limit: 1
      )
    ) ||
      Repo.one(
        from(m in Message,
          where: ^tenant(:both),
          where: m.session_key == ^key and m.sent_at < ^at,
          order_by: [desc: m.sent_at, desc: m.sequence, desc: m.position],
          limit: 1
        )
      )
  end

  def anchor_message(key, {:turn, ref}),
    do:
      Repo.one(
        from(m in Message,
          where: ^tenant(:both),
          where: m.session_key == ^key and m.turn_ref == ^ref,
          order_by: [asc: m.sequence, asc: m.position],
          limit: 1
        )
      )

  @doc """
  How many messages each local day holds (kumbukumbu#58): `{day, count}`
  for the resident's messages sent in `[from, to)`, the day the ISO date
  of the instant in `zone`, of one session when `key` is given. The
  scope decides which sessions are seen; the resident is named too, as an
  account's scope sees every resident it is party to.
  """
  @spec message_days(String.t(), String.t(), DateTime.t(), DateTime.t(), String.t() | nil) ::
          [{String.t(), non_neg_integer()}]
  def message_days(resident_id, zone, from, to, key) do
    query =
      from(m in Message,
        where: m.resident_id == ^resident_id and m.sent_at >= ^from and m.sent_at < ^to,
        group_by: selected_as(:day),
        select:
          {selected_as(
             fragment(
               "to_char((? AT TIME ZONE 'UTC') AT TIME ZONE ?, 'YYYY-MM-DD')",
               m.sent_at,
               ^zone
             ),
             :day
           ), count()}
      )

    query = if key, do: from(m in query, where: m.session_key == ^key), else: query
    Repo.all(query)
  end

  @doc "Per session and local day in `[from, to)`, its first and last message and how many (kumbukumbu#60): `{key, day, first, last, count}`, under the caller's scope."
  @spec session_days(String.t(), String.t(), DateTime.t(), DateTime.t()) :: [
          {String.t(), String.t(), DateTime.t(), DateTime.t(), non_neg_integer()}
        ]
  def session_days(resident_id, zone, from, to) do
    Repo.all(
      from(m in Message,
        where: m.resident_id == ^resident_id and m.sent_at >= ^from and m.sent_at < ^to,
        group_by: [m.session_key, selected_as(:day)],
        select:
          {m.session_key,
           selected_as(
             fragment(
               "to_char((? AT TIME ZONE 'UTC') AT TIME ZONE ?, 'YYYY-MM-DD')",
               m.sent_at,
               ^zone
             ),
             :day
           ), min(m.sent_at), max(m.sent_at), count()}
      )
    )
  end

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

  defp before_cursor(query, nil), do: query

  defp before_cursor(query, {sequence, position}),
    do:
      from(m in query,
        where: m.sequence < ^sequence or (m.sequence == ^sequence and m.position < ^position)
      )

  @doc """
  The last `count` messages of a session since its compaction, in order:
  the live transcript the brain is shown. One statement, joined on the
  session's watermark, because the capture-cost test budgets this read
  and a second query for the watermark would spend it on a constant.
  """
  @spec recent_messages(String.t(), pos_integer()) :: [Message.t()]
  def recent_messages(key, count) do
    from(m in Message,
      join: s in Session,
      on: s.resident_id == m.resident_id and s.key == m.session_key,
      where: ^tenant(:both),
      where: m.session_key == ^key and m.sequence > s.compacted_through,
      order_by: [desc: m.sequence, desc: m.position],
      limit: ^count
    )
    |> Repo.all()
    |> Enum.reverse()
  end

  @doc "The last `count` messages of a session, in order, whatever any compaction covered (brain#60)."
  @spec latest_messages(String.t(), pos_integer()) :: [Message.t()]
  def latest_messages(key, count) do
    from(m in Message,
      where: ^tenant(:both),
      where: m.session_key == ^key,
      order_by: [desc: m.sequence, desc: m.position],
      limit: ^count
    )
    |> Repo.all()
    |> Enum.reverse()
  end

  @doc "Each domain her messages are in (kumbukumbu#110), with how many messages and conversations, and the first and last instant."
  def domain_pairs do
    Repo.all(
      from(m in Message,
        where: ^tenant(:both),
        where: not is_nil(m.domain) and m.role != "tool",
        group_by: [m.domain_person, m.domain],
        order_by: [asc: min(m.sent_at)],
        select: %{
          person: m.domain_person,
          domain: m.domain,
          messages: count(m.hash),
          sessions: count(m.session_key, :distinct),
          first_at: min(m.sent_at),
          last_at: max(m.sent_at)
        }
      )
    )
  end

  @doc "The turns that named a domain by its tag (kumbukumbu#110), oldest first, at most `limit`: where a domain begins in each conversation."
  def tag_points_of(person, domain, limit) do
    Repo.all(
      from(m in Message,
        where: ^tenant(:both),
        where:
          m.domain_tagged and m.domain_person == ^person and
            m.domain == ^domain and
            m.role != "tool",
        group_by: [m.session_key, m.turn_ref],
        order_by: [asc: min(m.sent_at)],
        limit: ^limit,
        select: %{session_key: m.session_key, turn_ref: m.turn_ref, at: min(m.sent_at)}
      )
    )
  end

  @doc """
  The turns named into a domain in `[from, to)` (kumbukumbu#100, the
  backfill's domains pass): each tag point's session, turn, whose life
  and domain (nil for a named common room), oldest first.
  """
  def day_tag_points(from_at, to_at) do
    Repo.all(
      from(m in Message,
        where: ^tenant(:both),
        where:
          m.domain_tagged and m.sent_at >= ^from_at and m.sent_at < ^to_at and
            m.role != "tool",
        group_by: [m.session_key, m.turn_ref, m.domain_person, m.domain],
        order_by: [asc: min(m.sent_at)],
        select: %{
          session_key: m.session_key,
          turn_ref: m.turn_ref,
          person: m.domain_person,
          domain: m.domain
        }
      )
    )
  end

  @doc """
  The conversations with messages in `[from, to)` (kumbukumbu#73, the
  backfill's day): each session's key, kind and label, how many messages
  it had then, the first and last turn refs, and how many came before
  (the `from` a transcript read starts at). Tool lines are not counted.
  """
  def day_sessions(from_at, to_at) do
    rows =
      Repo.all(
        from(m in Message,
          join: s in Session,
          on: s.resident_id == m.resident_id and s.key == m.session_key,
          where: ^tenant(:both),
          where: m.sent_at >= ^from_at and m.sent_at < ^to_at and m.role != "tool",
          group_by: [m.session_key, s.kind, s.label],
          order_by: [asc: min(m.sent_at)],
          select: %{
            key: m.session_key,
            kind: s.kind,
            label: s.label,
            messages: count(m.hash),
            first_at: min(m.sent_at)
          }
        )
      )

    for r <- rows do
      refs =
        Repo.all(
          from(m in Message,
            where: ^tenant(:both),
            where:
              m.session_key == ^r.key and m.sent_at >= ^from_at and
                m.sent_at < ^to_at,
            order_by: [asc: m.sequence, asc: m.position],
            select: m.turn_ref
          )
        )

      Map.merge(r, %{
        first_turn: List.first(refs),
        last_turn: List.last(refs),
        from: count_before(r.key, from_at)
      })
    end
  end

  @doc "How many of a session's messages were said before `at`: where a day begins, as transcript_read's `from`."
  @spec count_before(String.t(), DateTime.t()) :: non_neg_integer()
  def count_before(key, at),
    do:
      Repo.one(
        from(m in Message,
          where: ^tenant(:both),
          where: m.session_key == ^key and m.sent_at < ^at,
          select: count(m.sequence)
        )
      )

  @doc "How many turns the resident's conversations of `kind` captured since `at` (sunna#34's floor)."
  @spec turns_since(String.t(), DateTime.t()) :: non_neg_integer()
  def turns_since(kind, at),
    do:
      Repo.one(
        from(m in Message,
          join: s in Session,
          on: s.resident_id == m.resident_id and s.key == m.session_key,
          where: ^tenant(:both),
          where: s.kind == ^kind and m.sent_at >= ^at,
          select: count(m.turn_ref, :distinct)
        )
      )

  @doc "How many messages a session holds, read off the session count index alone (kumbukumbu#139)."
  @spec message_count(String.t()) :: non_neg_integer()
  def message_count(key),
    do:
      Repo.one(
        from(m in Message, where: ^tenant(:both), where: m.session_key == ^key, select: count())
      )

  @doc "Every message sent in [from, to) across the resident's sessions but the imported ones, in order: the nightly pass's read."
  @spec messages_between(DateTime.t(), DateTime.t()) :: [Message.t()]
  # An imported session's messages are left out (kumbukumbu#37): they
  # carry their original instants, so a day the other platform already
  # judged would otherwise be judged again here, on its whole history.
  def messages_between(from, to) do
    imported = Conversation.imported()

    Repo.all(
      from(m in Message,
        join: s in Session,
        on: s.resident_id == m.resident_id and s.key == m.session_key,
        where: ^tenant(:both),
        where: m.sent_at >= ^from and m.sent_at < ^to and s.kind != ^imported,
        order_by: [asc: m.sent_at, asc: m.sequence, asc: m.position]
      )
    )
  end

  @doc "How many messages of a session follow store sequence `after_sequence`: what compaction has not covered."
  @spec messages_after(String.t(), non_neg_integer()) :: non_neg_integer()
  def messages_after(key, after_sequence) do
    Repo.one(
      from(m in Message,
        where: ^tenant(:both),
        where: m.session_key == ^key and m.sequence > ^after_sequence,
        select: count()
      )
    )
  end

  @doc "The messages of a turn, in order."
  @spec turn_messages(String.t()) :: [Message.t()]
  def turn_messages(turn_ref),
    do:
      Repo.all(
        from(m in Message,
          where: ^tenant(:both),
          where: m.turn_ref == ^turn_ref,
          order_by: [asc: m.sequence, asc: m.position]
        )
      )

  @doc "Messages whose content holds `text`, newest first; unweighted, as spec §6.3 asks."
  @spec search(String.t(), pos_integer()) :: [Message.t()]
  def search(text, limit) do
    Repo.all(
      from(m in Message,
        where: ^tenant(:both),
        where: ilike(m.content, ^search_pattern(text)) and m.role != "tool",
        order_by: [desc: m.sequence, desc: m.position],
        limit: ^limit
      )
    )
  end

  @doc "The same for a witness: no sealed turn matched (kumbukumbu#95)."
  @spec search_unsealed(String.t(), pos_integer()) :: [Message.t()]
  def search_unsealed(text, limit) do
    Repo.all(
      from(m in Message,
        where: ^tenant(:both),
        where:
          ilike(m.content, ^search_pattern(text)) and m.role != "tool" and
            m.sealed == false,
        order_by: [desc: m.sequence, desc: m.position],
        limit: ^limit
      )
    )
  end

  @doc "The same, within a domain and the common room (`{:domain, current}`, kumbukumbu#72), or across every one (`:any`)."
  @spec search(String.t(), pos_integer(), :any | {:domain, map() | nil}) :: [Message.t()]
  def search(text, limit, within) do
    from(m in Message,
      where: ^tenant(:both),
      where: ilike(m.content, ^search_pattern(text)) and m.role != "tool",
      order_by: [desc: m.sequence, desc: m.position],
      limit: ^limit
    )
    |> within(within)
    |> Repo.all()
  end

  @doc """
  A query over messages kept to a domain and the common room
  (`{:domain, current}`, P23-R1 §2), or left whole (`:any`, her
  deliberate cross). The message is the query's first binding.
  """
  def within(query, :any), do: query

  def within(query, {:domain, nil}), do: from([m, ...] in query, where: is_nil(m.domain))

  def within(query, {:domain, %{person: person, domain: domain}}),
    do:
      from([m, ...] in query,
        where: is_nil(m.domain) or (m.domain_person == ^person and m.domain == ^domain)
      )

  @doc """
  One resident's messages holding `text`, newest first and unweighted
  (spec §6.3), each with its session: the one search's words
  (kumbukumbu#59). A private, unshared session's messages are left out
  here as well as by the policy, which keys them away from the account
  (#28), so a scope that reads them still never lists them.
  """
  @spec search_words(String.t(), String.t(), pos_integer()) :: [{Message.t(), Session.t()}]
  def search_words(resident_id, text, limit) do
    Repo.all(
      from(m in Message,
        join: s in Session,
        on: s.resident_id == m.resident_id and s.key == m.session_key,
        where:
          m.resident_id == ^resident_id and ilike(m.content, ^search_pattern(text)) and
            m.role != "tool" and (s.private == false or s.shared == true) and
            m.sealed == false,
        order_by: [desc: m.sequence, desc: m.position],
        limit: ^limit,
        select: {m, s}
      )
    )
  end

  # The conversations the witness takes part in, for Sent to (kumbukumbu#70).
  @with_witness ~w(main adapter imported)

  @doc """
  One page of a resident's messages holding `text`, for the paged
  search (kumbukumbu#67): `{[{message, session}], more?}`. `opts`:
  `:limit` and `:offset` (the page), `:sort` `:newest` (the default) or
  `:oldest`, `:from` and `:to` instants bounding `sent_at` (from
  inclusive, to exclusive), `:within` to keep to a domain and the
  common room (`within/2`, kumbukumbu#72), and `:witness` true to leave a private, unshared session's
  messages out as `search_words/3` does; `:who`, an actor kind
  (`resident`, `witness`, `platform`), keeps to who said it, and
  `:conversations`, session kinds, to those kinds of conversation
  (kumbukumbu#69); `:sent_to`, `witness` or `resident`, keeps to what
  went to him (her words where he takes part) or to her (everyone
  else's), kumbukumbu#70. Tool calls are never searched.
  """
  @spec search_page(String.t(), String.t(), keyword()) ::
          {[{Message.t(), Session.t()}], boolean()}
  def search_page(resident_id, text, opts) do
    limit = Keyword.fetch!(opts, :limit)
    order = if opts[:sort] == :oldest, do: :asc, else: :desc

    matches = phrase_matches(text, opts[:corrections] || [])

    query =
      from(m in Message,
        join: s in Session,
        on: s.resident_id == m.resident_id and s.key == m.session_key,
        where: m.resident_id == ^resident_id and m.role != "tool",
        where: ^matches,
        order_by: [{^order, m.sent_at}, {^order, m.sequence}, {^order, m.position}],
        limit: ^(limit + 1),
        offset: ^Keyword.get(opts, :offset, 0),
        select: {m, s}
      )

    query =
      Enum.reduce(opts, query, fn
        {:from, %DateTime{} = at}, q ->
          from([m, _s] in q, where: m.sent_at >= ^at)

        {:to, %DateTime{} = at}, q ->
          from([m, _s] in q, where: m.sent_at < ^at)

        {:within, within}, q ->
          within(q, within)

        # A witness's search: no private session, and no sealed turn
        # (kumbukumbu#95), matched or ranked.
        {:witness, true}, q ->
          from([m, s] in q,
            where: (s.private == false or s.shared == true) and m.sealed == false
          )

        {:who, kind}, q when is_binary(kind) ->
          from([m, _s] in q, where: m.actor_kind == ^kind)

        # Whose words (kumbukumbu#96): hers, or the other party's.
        {:role, role}, q when role in ["user", "assistant"] ->
          from([m, _s] in q, where: m.role == ^role)

        # Sent to (kumbukumbu#70): what she says goes to the witness only
        # in the conversations he takes part in; what anyone else says
        # goes to her.
        {:sent_to, "witness"}, q ->
          from([m, s] in q, where: m.actor_kind == "resident" and s.kind in ^@with_witness)

        {:sent_to, "resident"}, q ->
          from([m, _s] in q, where: m.actor_kind != "resident")

        {:conversations, [_ | _] = kinds}, q ->
          from([_m, s] in q, where: s.kind in ^kinds)

        # By domain (kumbukumbu#109): one declared, the common room, or
        # every domain the agreement does not declare, to recategorize.
        {:domain, filter}, q ->
          in_domain(q, filter)

        _other, q ->
          q
      end)

    rows = Repo.all(query)
    {Enum.take(rows, limit), length(rows) > limit}
  end

  defp in_domain(q, :common), do: from([m, _s] in q, where: is_nil(m.domain))

  defp in_domain(q, {:is, person, domain}),
    do: from([m, _s] in q, where: m.domain_person == ^person and m.domain == ^domain)

  defp in_domain(q, {:undeclared, declared}) do
    q = from([m, _s] in q, where: not is_nil(m.domain))

    Enum.reduce(declared, q, fn %{person: p, domain: d}, q ->
      from([m, _s] in q, where: not (m.domain_person == ^p and m.domain == ^d))
    end)
  end

  @doc """
  How often she called the tools named, since `since` (kumbukumbu#71;
  the witness, 2026-11-13: "we'll want to check on how often they're
  used"): `[%{name, day, kind, count}]`, the day the UTC date of the
  call, the kind the conversation's. A tool call is captured as a `tool`
  message whose words open with `name(`; only the name is read, never
  the arguments or the answer.
  """
  @spec tool_uses(String.t(), [String.t()], DateTime.t()) :: [map()]
  def tool_uses(resident_id, names, %DateTime{} = since) do
    Repo.all(
      from(m in Message,
        join: s in Session,
        on: s.resident_id == m.resident_id and s.key == m.session_key,
        where:
          m.resident_id == ^resident_id and m.role == "tool" and m.sent_at >= ^since and
            fragment("split_part(?, '(', 1)", m.content) in ^names,
        group_by: [
          fragment("split_part(?, '(', 1)", m.content),
          fragment("date(?)", m.sent_at),
          s.kind
        ],
        order_by: [fragment("date(?)", m.sent_at), fragment("split_part(?, '(', 1)", m.content)],
        select: %{
          name: fragment("split_part(?, '(', 1)", m.content),
          day: fragment("date(?)", m.sent_at),
          kind: s.kind,
          count: count()
        }
      )
    )
  end

  @doc "Count canonical calls as their existing report names without returning call arguments."
  def canonical_tool_uses(_resident_id, [], _since), do: []

  def canonical_tool_uses(resident_id, selectors, since) do
    %{rows: rows} =
      Repo.query!(
        """
        WITH selectors AS (
          SELECT DISTINCT name, family, action
          FROM jsonb_to_recordset($3::text::jsonb) AS selector(name text, family text, action text)
        )
        SELECT selector.name, date(message.sent_at), session.kind, count(*)
        FROM kumbukumbu_message AS message
        JOIN kumbukumbu_session AS session
          ON session.resident_id = message.resident_id AND session.key = message.session_key
        JOIN selectors AS selector ON selector.family = split_part(message.content, '(', 1)
        JOIN LATERAL (
          SELECT decoded.action
          FROM (
            SELECT CASE
              WHEN pg_input_is_valid(candidate.args, 'jsonb') THEN candidate.args::jsonb ->> 'action'
              WHEN length(candidate.args) % 2 = 0
                AND left(candidate.args, length(candidate.args) / 2) =
                    right(candidate.args, length(candidate.args) / 2)
                AND pg_input_is_valid(left(candidate.args, length(candidate.args) / 2), 'jsonb')
              THEN left(candidate.args, length(candidate.args) / 2)::jsonb ->> 'action'
            END AS action, candidate.n
            FROM (
              SELECT array_to_string(parts[1:n], ') -> ') AS args, n
              FROM LATERAL (
                SELECT string_to_array(
                  substr(message.content, strpos(message.content, '(') + 1), ') -> '
                ) AS parts
              ) AS call
              CROSS JOIN LATERAL generate_subscripts(parts, 1) AS delimiter(n)
              WHERE n < cardinality(parts)
            ) AS candidate
          ) AS decoded
          WHERE decoded.action IS NOT NULL
          ORDER BY decoded.n
          LIMIT 1
        ) AS call ON call.action = selector.action
        WHERE message.resident_id = $1::text::uuid AND message.role = 'tool'
          AND message.sent_at >= $2::timestamptz
        GROUP BY selector.name, date(message.sent_at), session.kind
        """,
        [resident_id, since, Jason.encode!(selectors)]
      )

    for [name, day, kind, count] <- rows, do: %{name: name, day: day, kind: kind, count: count}
  end

  defp phrase_matches(text, corrections) do
    Enum.reduce(corrections, dynamic([m], ilike(m.content, ^search_pattern(text))), fn c, acc ->
      dynamic(
        [m],
        ^acc or
          (m.session_key == ^c.key and m.turn_ref == ^c.ref and m.role == ^c.role and
             m.hash == ^c.hash)
      )
    end)
  end

  defp search_pattern(text), do: "%" <> String.replace(text, ~r/[%_\\]/, &("\\" <> &1)) <> "%"

  @doc "The open capture failures the scope sees, oldest first."
  @spec open_failures() :: [CaptureFailure.t()]
  def open_failures,
    do:
      Repo.all(
        from(f in CaptureFailure,
          where: ^tenant(:both),
          where: is_nil(f.resolved_at),
          order_by: f.failed_at
        )
      )

  @doc "A resident's capture failure by its turn's ref, open or settled; nil when there is none."
  def failure(resident_id, turn_ref),
    do: Repo.get_by(CaptureFailure, resident_id: resident_id, turn_ref: turn_ref)

  @doc "How many turns carried a section by this label, and the last time (brain#68's audit)."
  def shown(label) do
    Repo.one(
      from(i in ContextInjection,
        where: ^tenant(:both),
        where: i.label == ^label,
        select: {count(i.turn_ref, :distinct), max(i.at)}
      )
    )
  end

  @doc "What a turn drew on, in the order it was injected."
  @spec injections(String.t()) :: [ContextInjection.t()]
  def injections(turn_ref),
    do:
      Repo.all(
        from(i in ContextInjection,
          where: ^tenant(:both),
          where: i.turn_ref == ^turn_ref and i.label not in ^@fingerprints,
          order_by: i.position
        )
      )

  def retrieval_run(id, ref) do
    Repo.one(
      from(i in ContextInjection,
        where: i.resident_id == ^id and i.turn_ref == ^ref and i.label == "index",
        select: {i.session_key, i.retrieval_run},
        limit: 1
      )
    )
  end

  def surface_injections(key, ref) do
    Repo.all(
      from(i in ContextInjection,
        where: ^tenant(:both),
        where:
          i.session_key == ^key and i.turn_ref == ^ref and
            i.label in ["context", "tool_surface"]
      )
    )
  end

  @doc "Turn identities for the bounded list of source refs carried by a resume section."
  def reach_turn_identities(refs) do
    from(m in Message,
      where: ^tenant(:both),
      where: m.turn_ref in ^refs,
      distinct: true,
      select: {m.session_key, m.turn_ref}
    )
    |> Repo.all()
    |> Enum.map(fn {session, ref} -> "transcript/#{session}/#{ref}" end)
  end

  @doc "The session of a visible turn with no context injections."
  def context_session(turn_ref) do
    Repo.one(
      from(t in Turn,
        where: ^tenant(),
        where: t.turn_ref == ^turn_ref,
        select: t.session_key,
        limit: 1
      )
    ) ||
      Repo.one(
        from(m in Message,
          where: ^tenant(:both),
          where: m.turn_ref == ^turn_ref,
          select: m.session_key,
          limit: 1
        )
      )
  end

  @doc """
  A turn's input, fingerprinted (kumbukumbu#120): every section's label,
  length and SHA-256, then the withheld markers' and notices', then the
  whole of what the model was sent. Never words.
  """
  @spec fingerprints(String.t()) :: [%{label: String.t(), chars: integer(), digest: String.t()}]
  def fingerprints(turn_ref),
    do:
      Repo.all(
        from(i in ContextInjection,
          where: ^tenant(:both),
          where: i.turn_ref == ^turn_ref and not is_nil(i.digest),
          order_by: i.position,
          select: %{label: i.label, chars: i.chars, digest: i.digest}
        )
      )

  @doc "Which of the given transcript turns are sealed in this session."
  def sealed_context_refs(key, refs) do
    Repo.all(
      from(m in Message,
        where: ^tenant(:both),
        where: m.session_key == ^key and m.turn_ref in ^refs and m.sealed,
        distinct: true,
        select: m.turn_ref
      )
    )
  end

  def historical_receipts(id, targets) do
    Repo.all(
      from(u in RetrievalUse,
        where: u.resident_id == ^id and u.target in ^targets and u.stage != "feedback",
        order_by: [u.at, u.turn_ref, u.position],
        select: map(u, [:session_key, :turn_ref, :target, :stage, :via, :at, :evidence])
      )
    )
  end

  def retrieval_residents do
    Repo.all(
      from(c in RetrievalCount, where: ^tenant(:both), distinct: true, select: c.resident_id)
    )
  end

  @doc "Retrieval facts visible to the current scope for one turn."
  def retrieval_evidence(id, turn_ref) do
    Repo.all(
      from(u in RetrievalUse,
        where: u.resident_id == ^id and u.turn_ref == ^turn_ref and u.stage != "feedback",
        order_by: [u.at, u.position],
        select: map(u, [:target, :stage, :via, :at, :evidence])
      )
    )
  end

  @doc "Whether a turn was captured sealed (kumbukumbu#95)."
  @spec turn_sealed?(String.t()) :: boolean()
  def turn_sealed?(turn_ref),
    do:
      Repo.exists?(
        from(m in Message,
          where: ^tenant(:both),
          where: m.turn_ref == ^turn_ref and m.sealed == true
        )
      )

  @doc "Whether a turn failed sealed (kumbukumbu#258): its failure keeps the seal, settled or not."
  @spec failure_sealed?(String.t()) :: boolean()
  def failure_sealed?(turn_ref),
    do:
      Repo.exists?(
        from(f in CaptureFailure,
          where: ^tenant(:both),
          where: f.turn_ref == ^turn_ref and f.sealed == true
        )
      )

  # ---- memory ----

  @doc "The learned edges out of `froms`, as stored, which is their weight (kumbukumbu#160: no decay on read), from the table the readers read (kumbukumbu#129, #162)."
  @spec edges_from([pos_integer()]) :: [map()]
  def edges_from([]), do: []

  def edges_from(froms) do
    tables = EdgeTables.read()

    Repo.all(
      from(e in {tables.edge, Edge},
        where: ^tenant(),
        where: e.from_number in ^froms,
        select: %{from_number: e.from_number, to_number: e.to_number, w: e.w}
      )
    )
  end

  @doc "One turn's learning record, from the refold's generation (kumbukumbu#161, #162), or nil."
  @spec turn_learning(String.t()) :: Oneiroi.Kumbukumbu.Store.TurnLearning.t() | nil
  def turn_learning(turn_ref) do
    tables = EdgeTables.of(4)

    Repo.one(
      from(t in {tables.turn, Oneiroi.Kumbukumbu.Store.TurnLearning},
        where: ^tenant(),
        where: t.turn_ref == ^turn_ref
      )
    )
  end

  @doc "What a turn cited as used (kumbukumbu#157), `%{target, source}` in target order, from the refold's generation."
  @spec use_citations(String.t(), String.t()) :: [map()]
  def use_citations(session_key, turn_ref) do
    tables = EdgeTables.of(4)

    Repo.all(
      from(c in {tables.use_citation, Oneiroi.Kumbukumbu.Store.UseCitation},
        where: ^tenant(),
        where: c.session_key == ^session_key and c.turn_ref == ^turn_ref,
        order_by: c.target,
        select: %{target: c.target, source: c.source}
      )
    )
  end

  @doc "The completed feedback record of a turn, under the current resident scope."
  @spec settled_feedback(String.t(), String.t() | nil) :: struct() | nil
  def settled_feedback(turn_ref, session_key \\ nil) do
    query =
      from(f in Oneiroi.Kumbukumbu.Store.TurnFeedback,
        where: ^tenant(),
        where: f.turn_ref == ^turn_ref
      )

    query =
      if session_key, do: from(f in query, where: f.session_key == ^session_key), else: query

    Repo.one(from(f in query, limit: 1))
  end

  @doc """
  The settled feedback of `resident_id`'s turns among `turn_refs`, in
  one read (a letter page's citations): every row, ordered by turn and
  conversation, for the caller to pick from as `settled_feedback/2` does.
  """
  @spec settled_feedbacks(String.t(), [String.t()]) :: [struct()]
  def settled_feedbacks(_resident_id, []), do: []

  def settled_feedbacks(resident_id, turn_refs),
    do:
      Repo.all(
        from(f in Oneiroi.Kumbukumbu.Store.TurnFeedback,
          where: f.resident_id == ^resident_id and f.turn_ref in ^turn_refs,
          order_by: [f.turn_ref, f.session_key]
        )
      )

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

    case Map.get(thread_replies(key, [turn_ref]), turn_ref) do
      %{thread: thread, reply: n} ->
        letters ++ [%{"kind" => "household", "ref" => "#{thread}##{n}"}]

      nil ->
        letters
    end
  end

  @doc "How many use-citations (`:use_citation`) or turn connections (`:turn_edge`) the refold's generation holds (kumbukumbu#162)."
  @spec count_generation_4(:use_citation | :turn_edge) :: non_neg_integer()
  def count_generation_4(table) do
    source = Map.fetch!(EdgeTables.of(4), table)
    Repo.one(from(r in source, select: count()))
  end

  @doc "Every turn's learning record of the refold's generation (kumbukumbu#162), oldest first."
  def turn_learnings do
    tables = EdgeTables.of(4)

    Repo.all(
      from(t in {tables.turn, Oneiroi.Kumbukumbu.Store.TurnLearning},
        where: ^tenant(),
        order_by: [t.at, t.turn_ref]
      )
    )
  end

  @doc "Every learned edge of a generation's table, as stored: `{from, to, w}`."
  def learned_edges(generation) do
    tables = EdgeTables.of(generation)

    Repo.all(
      from(e in {tables.edge, Edge},
        where: ^tenant(),
        order_by: [e.from_number, e.to_number],
        select: {e.from_number, e.to_number, e.w}
      )
    )
  end

  @doc "The citations' contributions out of these bookmarks, summed by edge (kumbukumbu#53), from the generation the readers read (kumbukumbu#129)."
  def citation_edges_from([]), do: []

  def citation_edges_from(froms) do
    tables = EdgeTables.read()

    Repo.all(
      from(c in {tables.citation, CitationEdge},
        where: ^tenant(),
        where: c.from_number in ^froms,
        group_by: [c.from_number, c.to_number],
        select: %{from_number: c.from_number, to_number: c.to_number, w: sum(c.w)}
      )
    )
  end

  @doc """
  The resident's oldest messages with words not yet embedded
  (kumbukumbu#131): the user's and the resident's, never a tool's or a
  note. Read off the partial index of the unmarked alone
  (`kumbukumbu_message_unembedded_index`), never against her passages.
  """
  @spec unembedded_messages(String.t(), pos_integer()) :: [Message.t()]
  def unembedded_messages(resident_id, limit) do
    Repo.all(
      from(m in Message,
        where:
          m.resident_id == ^resident_id and is_nil(m.embedded_at) and
            m.role in ["user", "assistant"] and m.content != "",
        order_by: [asc: m.sent_at],
        limit: ^limit
      )
    )
  end

  @doc "Which of these messages of the resident's already have passages (their first part), as `{session_key, sent_at, hash}`."
  @spec passaged(String.t(), [Message.t()]) :: MapSet.t()
  def passaged(_resident_id, []), do: MapSet.new()

  def passaged(resident_id, messages) do
    {keys, sents, hashes} = keyed(messages)

    from(p in Passage,
      join:
        k in fragment(
          "SELECT * FROM unnest(?::text[], ?, ?::text[]) AS k(session_key, sent_at, hash)",
          ^keys,
          type(^sents, {:array, :utc_datetime_usec}),
          ^hashes
        ),
      on: p.session_key == k.session_key and p.sent_at == k.sent_at and p.hash == k.hash,
      where: p.resident_id == ^resident_id and p.part == 0 and p.paragraph,
      select: {p.session_key, p.sent_at, p.hash}
    )
    |> Repo.all()
    |> MapSet.new()
  end

  @doc "Marks these messages of the resident's embedded at `at` (kumbukumbu#131); one already marked keeps its instant."
  @spec mark_embedded(String.t(), [Message.t()], DateTime.t()) :: non_neg_integer()
  def mark_embedded(_resident_id, [], _at), do: 0

  def mark_embedded(resident_id, messages, at) do
    {keys, sents, hashes} = keyed(messages)

    {n, _} =
      Repo.update_all(
        from(m in Message,
          join:
            k in fragment(
              "SELECT * FROM unnest(?::text[], ?, ?::text[]) AS k(session_key, sent_at, hash)",
              ^keys,
              type(^sents, {:array, :utc_datetime_usec}),
              ^hashes
            ),
          on: m.session_key == k.session_key and m.sent_at == k.sent_at and m.hash == k.hash,
          where: m.resident_id == ^resident_id and is_nil(m.embedded_at)
        ),
        set: [embedded_at: at]
      )

    n
  end

  # Messages' keys as three arrays, unnested back into rows in one
  # statement however many there are (`passaged/2`, `mark_embedded/3`).
  defp keyed(messages) do
    {Enum.map(messages, & &1.session_key), Enum.map(messages, & &1.sent_at),
     Enum.map(messages, & &1.hash)}
  end

  def replace_passages(_id, [], _rows), do: :ok

  def replace_passages(id, messages, rows) do
    {keys, sents, hashes} = keyed(messages)

    Repo.delete_all(
      from(p in Passage,
        join:
          k in fragment(
            "SELECT * FROM unnest(?::text[], ?, ?::text[]) AS k(session_key, sent_at, hash)",
            ^keys,
            type(^sents, {:array, :utc_datetime_usec}),
            ^hashes
          ),
        on: p.session_key == k.session_key and p.sent_at == k.sent_at and p.hash == k.hash,
        where: p.resident_id == ^id
      )
    )

    put_passages(rows)
  end

  @doc "Puts passages, a message's parts at once."
  def put_passages([]), do: :ok

  def put_passages(rows) do
    rows
    |> Enum.chunk_every(500)
    |> Enum.each(fn chunk ->
      Repo.insert_all(Passage, chunk,
        on_conflict: {:replace, [:text, :model, :embedding, :at, :paragraph]},
        conflict_target: [:resident_id, :session_key, :sent_at, :hash, :part]
      )
    end)
  end

  @doc """
  The passages of the model nearest a vector within a domain and the
  common room, or across every one (`within/2`), nearest first and then
  by their key; `opts` narrows by `from`/`to`/`role`, and `witness: true`
  leaves a private, unshared session and a sealed turn out (janus#70).

  A deliberate search, so exact (kumbukumbu#245, apsu#83): each round
  ranks her passages by their exact distances on the passage table alone,
  `limit` times `KUMBUKUMBU_PASSAGE_OVERFETCH` of them past the last
  round's, and reads the doors (the domain, the witness's) for those
  candidates' messages alone; a round the doors leave short takes the
  next, twice as many, until `limit` pass or none is left. The rounds
  together are the one ordered list, as the recall's pages are
  (kumbukumbu#247). With `approximate: true` (the search's fallback, run
  inside `Oneiroi.Apsu.Nearest.scanning/2`), each round's candidates are
  her paragraph passages in the passage index's order, put in order again
  by their exact distances.
  """
  def nearest_passages(vector, model, within, limit, opts \\ []) do
    fetch = limit * Oneiroi.Config.fetch!(:kumbukumbu, :passage_overfetch)
    {approximate, opts} = Keyword.pop(opts, :approximate, false)

    search_rounds(
      %{
        vector: vector,
        model: model,
        within: within,
        opts: opts,
        approximate: approximate == true
      },
      limit,
      fetch,
      nil,
      []
    )
  end

  defp search_rounds(q, limit, fetch, cursor, acc) do
    candidates = search_candidates(q, fetch, cursor)
    {taken, next} = passage_edge(candidates, fetch)
    acc = acc ++ search_doors(q, taken)

    cond do
      length(acc) >= limit -> Enum.take(acc, limit)
      is_nil(next) -> acc
      true -> search_rounds(q, limit, fetch * 2, next, acc)
    end
  end

  @doc false
  # Her nearest passages of the model past the cursor, narrowed by what
  # the passage itself carries, from the passage table alone: exactly, or
  # asked for approximate (kumbukumbu#245), her paragraph passages in the
  # passage index's order, put in order again by their exact distances.
  def search_candidates(%{approximate: true} = q, fetch, cursor) do
    nearest =
      from(p in search_base(q, cursor),
        where: p.paragraph,
        order_by: Order.distance(p.embedding, ^q.vector),
        limit: ^fetch
      )

    Repo.all(
      from(c in subquery(nearest),
        order_by: [c.distance, c.session_key, c.sent_at, c.hash, c.part]
      ),
      Nearest.savepoint()
    )
  end

  def search_candidates(q, fetch, cursor) do
    from(p in search_base(q, cursor),
      order_by: [
        # oneiroi:allow vector_index a search she asks for reads exactly within its bound (kumbukumbu#245, apsu#83)
        cosine_distance(p.embedding, ^q.vector),
        p.session_key,
        p.sent_at,
        p.hash,
        p.part
      ],
      limit: ^fetch
    )
    |> Repo.all(Nearest.savepoint())
  end

  defp search_base(q, cursor) do
    from(p in Passage,
      where: ^tenant(),
      where: p.model == ^q.model,
      where: ^passage_after(cursor, q.vector),
      select: %{
        session_key: p.session_key,
        turn_ref: p.turn_ref,
        sent_at: p.sent_at,
        hash: p.hash,
        part: p.part,
        role: p.role,
        text: p.text,
        distance: cosine_distance(p.embedding, ^q.vector)
      }
    )
    |> passage_narrowed(q.opts)
  end

  # The meaning leg narrows as the phrase leg does (kumbukumbu#96): a day
  # range in her zone, whose words (`role`), each on the passage itself.
  defp passage_narrowed(query, opts) do
    Enum.reduce(opts, query, fn
      {:from, %DateTime{} = at}, q -> from(p in q, where: p.sent_at >= ^at)
      {:to, %DateTime{} = at}, q -> from(p in q, where: p.sent_at < ^at)
      {:role, role}, q when role in ["user", "assistant"] -> from(p in q, where: p.role == ^role)
      _other, q -> q
    end)
  end

  # The candidates whose message passes the doors, in their order: the
  # domain, and for a witness (janus#70) no private, unshared session and
  # no sealed turn, as his every search of her (kumbukumbu#28, #95). Read
  # for the candidates' messages alone.
  defp search_doors(_q, []), do: []

  defp search_doors(q, candidates) do
    passed =
      from(m in Message,
        join:
          c in fragment(
            "SELECT * FROM unnest(?::text[], ?::timestamp[], ?::text[]) AS c(session_key, sent_at, hash)",
            ^Enum.map(candidates, & &1.session_key),
            type(^Enum.map(candidates, & &1.sent_at), {:array, :utc_datetime_usec}),
            ^Enum.map(candidates, & &1.hash)
          ),
        on: m.session_key == c.session_key and m.sent_at == c.sent_at and m.hash == c.hash,
        where: ^tenant(),
        where: ^passage_within(q.within),
        select: {m.session_key, m.sent_at, m.hash}
      )
      |> witnessed(Keyword.get(q.opts, :witness) == true)
      |> Repo.all(Nearest.savepoint())
      |> MapSet.new()

    for c <- candidates,
        MapSet.member?(passed, {c.session_key, c.sent_at, c.hash}),
        do: Map.drop(c, [:part])
  end

  defp witnessed(query, false), do: query

  defp witnessed(query, true),
    do:
      from(m in query,
        join: s in Session,
        on: s.resident_id == m.resident_id and s.key == m.session_key,
        where: (s.private == false or s.shared == true) and m.sealed == false
      )

  defp passage_within(:any), do: dynamic(true)
  defp passage_within({:domain, nil}), do: dynamic([m], is_nil(m.domain))

  defp passage_within({:domain, %{person: person, domain: domain}}),
    do:
      dynamic(
        [m],
        is_nil(m.domain) or (m.domain_person == ^person and m.domain == ^domain)
      )

  @doc "The madeleine's rows, by kind and number."
  @spec vectors() :: [Vector.t()]
  def vectors, do: Repo.all(from(v in Vector, where: ^tenant(), order_by: [v.kind, v.number]))

  @doc "Each row of the madeleine's index without its embedding: what a refresh compares (kind, number, hash, model)."
  def vector_keys,
    do:
      Repo.all(
        from(v in Vector,
          where: ^tenant(),
          order_by: [v.kind, v.number],
          select: %{kind: v.kind, number: v.number, hash: v.hash, model: v.model}
        )
      )

  # ---- record chunks (kumbukumbu#246) ----

  @doc "Each chunked record's digest and model, read off its first chunk: no words, no vectors."
  def record_chunk_versions(id) do
    Repo.all(
      from(c in RecordChunk,
        where: c.resident_id == ^id and c.ordinal == 0,
        select: %{ref: c.ref, digest: c.digest, model: c.model}
      )
    )
  end

  @doc "Replaces the chunks of the records `refs` with `rows`: one delete, then the inserts."
  def replace_record_chunks(id, refs, rows) do
    delete_record_chunks(id, refs)

    # A second writer that got here first already put the same words.
    rows
    |> Enum.chunk_every(500)
    |> Enum.each(&Repo.insert_all(RecordChunk, &1, on_conflict: :nothing))

    :ok
  end

  @doc "Drops every chunk of the records `refs`."
  def delete_record_chunks(_id, []), do: :ok

  def delete_record_chunks(id, refs) do
    refs
    |> Enum.chunk_every(1000)
    |> Enum.each(
      &Repo.delete_all(from(c in RecordChunk, where: c.resident_id == ^id and c.ref in ^&1))
    )

    :ok
  end

  @doc """
  The chunks nearest `vector` among the records named, each at the
  digest of its current words, so a record's old words never answer for
  its new ones; nearest first, then by chunk and citation.
  """
  def nearest_record_chunks(id, vector, model, refs, digests, limit) do
    Nearest.nearest(
      "kumbukumbu_record_chunk_hnsw",
      limit,
      &record_chunks(id, vector, model, {refs, digests}, limit, &1),
      set: length(refs)
    )
  end

  # Her chunks of the model among the records named, from the chunk table
  # alone (apsu#83); the digests are matched after, on the candidates.
  @doc false
  def record_chunks(id, vector, model, {refs, digests}, limit, approximate) do
    candidates =
      from(c in RecordChunk,
        where: c.resident_id == ^id and c.model == ^model and c.ref in ^refs,
        select: %{
          ref: c.ref,
          digest: c.digest,
          ordinal: c.ordinal,
          text: c.text,
          distance: cosine_distance(c.embedding, ^vector)
        }
      )
      |> Nearest.candidates(vector, limit, approximate)

    Repo.all(
      from(c in subquery(candidates),
        join:
          a in fragment(
            "SELECT * FROM unnest(?::text[], ?::text[]) AS a(ref, digest)",
            ^refs,
            ^digests
          ),
        on: c.ref == a.ref and c.digest == a.digest,
        order_by: [c.distance, c.ordinal, c.ref],
        limit: ^limit,
        select: %{
          target: c.ref,
          chunk: c.ordinal,
          text: c.text,
          digest: c.digest,
          distance: c.distance
        }
      ),
      Nearest.savepoint()
    )
  end

  @doc "Whether the madeleine's index holds any row of `kind`, read without loading one."
  def any_vector?(kind),
    do: Repo.exists?(from(v in Vector, where: ^tenant(), where: v.kind == ^kind))

  @doc "One row of the madeleine's index."
  def vector(kind, number),
    do:
      Repo.one(
        from(v in Vector, where: ^tenant(), where: v.kind == ^kind and v.number == ^number)
      )

  @doc "Writes rows, replacing any with the same kind and number."
  def put_vectors([]), do: :ok

  def put_vectors(rows) do
    Repo.insert_all(Vector, rows,
      on_conflict: {:replace, [:text, :hash, :model, :embedding, :at]},
      conflict_target: [:resident_id, :kind, :number]
    )

    :ok
  end

  @doc "Drops rows by kind and number."
  def delete_vectors([]), do: :ok

  def delete_vectors(keys) do
    Enum.each(keys, fn {kind, number} ->
      Repo.delete_all(
        from(v in Vector, where: ^tenant(), where: v.kind == ^kind and v.number == ^number)
      )
    end)

    :ok
  end

  @doc "The nearest rows of a kind to a vector, nearest first (then by number), each with its cosine distance and its own embedding."
  def nearest_vectors(vector, kind, limit),
    do: Nearest.nearest("kumbukumbu_vector_hnsw", limit, &vectors(vector, kind, limit, &1))

  # From the vector table alone, through its index or exactly (apsu#83).
  @doc false
  def vectors(vector, kind, limit, approximate) do
    candidates =
      from(v in Vector,
        where: ^tenant(),
        where: v.kind == ^kind,
        select: %{
          number: v.number,
          text: v.text,
          embedding: v.embedding,
          distance: cosine_distance(v.embedding, ^vector)
        }
      )
      |> Nearest.candidates(vector, limit, approximate)

    Repo.all(
      from(c in subquery(candidates), order_by: [c.distance, c.number], limit: ^limit),
      Nearest.savepoint()
    )
  end

  @doc "The admitted bookmarks' vectors of the model nearest a vector, at their current words, nearest first and then by number."
  def admitted_vectors(vector, numbers, model, limit) do
    Nearest.nearest(
      "kumbukumbu_vector_hnsw",
      limit,
      &admitted(vector, numbers, model, limit, &1),
      set: length(numbers)
    )
  end

  # The admitted numbers' vectors from the vector table alone (apsu#83);
  # whether each holds its bookmark's current words is read after, on
  # the candidates alone.
  @doc false
  def admitted(vector, numbers, model, limit, approximate) do
    candidates =
      from(v in Vector,
        where: ^tenant(),
        where: v.kind == "bookmark" and v.number in ^numbers and v.model == ^model,
        select: %{
          resident_id: v.resident_id,
          number: v.number,
          text: v.text,
          distance: cosine_distance(v.embedding, ^vector)
        }
      )
      |> Nearest.candidates(vector, limit, approximate)

    Repo.all(
      from(b in Bookmark,
        join: c in subquery(candidates),
        on: c.resident_id == b.resident_id and c.number == b.number,
        where: ^tenant(),
        where:
          c.text == fragment("concat_ws(' ', nullif(?, ''), nullif(?, ''))", b.line, b.summary),
        order_by: [asc: c.distance, asc: c.number],
        limit: ^limit,
        select: %{number: c.number, distance: c.distance}
      ),
      Nearest.savepoint()
    )
  end

  @doc "The resident's pinned bookmarks, newest first, each with its tags."
  @spec pinned_bookmarks() :: [Bookmark.t()]
  def pinned_bookmarks do
    from(b in Bookmark,
      where: ^tenant(),
      where: not is_nil(b.pinned_at),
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

  @doc "A session's last `limit` messages' domains, newest first, for its input ledger (kumbukumbu#80)."
  @spec recent_domains(String.t(), pos_integer()) :: [map()]
  def recent_domains(session_key, limit),
    do:
      Repo.all(
        from(m in Message,
          where: ^tenant(:both),
          where: m.session_key == ^session_key,
          order_by: [desc: m.sequence, desc: m.position],
          limit: ^limit,
          select: %{
            sequence: m.sequence,
            position: m.position,
            turn_ref: m.turn_ref,
            person: m.domain_person,
            domain: m.domain
          }
        )
      )

  @doc "The timeline's bookmarks with their anchors, for their domains (kumbukumbu#80)."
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

  @doc "Whether a turn has a stored feedback answer."
  @spec feedback_given?(String.t()) :: boolean()
  def feedback_given?(turn_ref) do
    Repo.exists?(
      from(u in RetrievalUse,
        where: ^tenant(:both),
        where:
          u.turn_ref == ^turn_ref and u.via == "feedback" and
            u.stage in ["used", "answered", "feedback"]
      )
    ) or match?(%{reading: reading} when is_binary(reading), settled_feedback(turn_ref))
  end

  @doc "The bookmarks a turn's feedback said it used (kumbukumbu#112): their targets, `bookmark/<n>`."
  def feedback_targets(turn_ref),
    do:
      Repo.all(
        from(u in RetrievalUse,
          where: ^tenant(:both),
          where:
            u.turn_ref == ^turn_ref and
              (u.via == "feedback" or
                 fragment(~S|?->'routes' @> '[{"via":"feedback"}]'::jsonb|, u.evidence)) and
              u.stage in ["used", "feedback"],
          distinct: true,
          select: u.target
        )
      )

  @doc "The anchors of the bookmarks numbered (kumbukumbu#111): `%{number, session_key, anchor_ref}`, for their domains."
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

  @doc "The keys of the private sessions she has not shared (kumbukumbu#28)."
  @spec locked_keys() :: [String.t()]
  def locked_keys,
    do:
      Repo.all(
        from(s in Session,
          where: ^tenant(:both),
          where: s.private and not s.shared,
          select: s.key
        )
      )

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

  @doc "Whether a session holds a message of `role` in the turn named: hers is `assistant`, his `user` (kumbukumbu#56)."
  @spec message?(String.t(), String.t(), String.t()) :: boolean()
  def message?(session_key, turn_ref, role),
    do:
      Repo.exists?(
        from(m in Message,
          where: ^tenant(:both),
          where:
            m.session_key == ^session_key and m.turn_ref == ^turn_ref and
              m.role == ^role
        )
      )

  @doc "Whether a house letter of that number exists (kumbukumbu#56)."
  @spec letter?(integer()) :: boolean()
  def letter?(number),
    do: Repo.exists?(from(l in HouseLetter, where: ^tenant(), where: l.number == ^number))

  @doc """
  Whether a resident has a session another runtime opened as `runtime`
  (sunna#117); under her scope. An adapter's session opened before
  sessions named their runtime (kumbukumbu#40) names none, and counts:
  the adapter that opened it is the one runtime that did then, and a
  conversation she has kept going since was never opened again.
  """
  def runtime_attached?(resident_id, runtime),
    do:
      Repo.exists?(
        from(s in Session,
          where:
            s.resident_id == ^resident_id and
              (s.runtime == ^runtime or (is_nil(s.runtime) and s.kind == "adapter"))
        )
      )

  # The nearest transcript passages, read in two bounded statements
  # (kumbukumbu#247). The candidates are her nearest paragraph passages
  # from the passage table alone, `fetch` of them past the cursor; the
  # doors and each one's ordinal within its turn are read after, for the
  # candidates' turns alone. The rows come back in today's order
  # (distance, ordinal, citation) with the cursor the next page starts
  # from, or nil when no passage of hers is left past this page.
  #
  # A page ends at its last distance: the passages tied there may run on
  # past the fetch, so they wait for the next page, which starts at that
  # distance, and the order across pages stays the order of one list. A
  # fetch tied at one distance throughout is taken whole, the next page
  # starting past its last passage.
  #
  # A statement cancelled by the read's timeout answers `{:error, _}`
  # here, never raised: raised through a scope's transaction it would
  # fail the whole turn's.
  def passage_page(id, vector, model, fetch, cursor, approximate) do
    Nearest.path(approximate, fn ->
      passage_read(id, vector, model, fetch, cursor, approximate)
    end)
  end

  defp passage_read(id, vector, model, fetch, cursor, approximate) do
    with {:ok, candidates} <-
           canceled(fn -> passage_candidates(id, vector, model, fetch, cursor, approximate) end),
         {taken, next} = passage_edge(candidates, fetch),
         {:ok, rows} <- canceled(fn -> passage_doors(id, model, taken) end) do
      {rows, next}
    end
  end

  @doc false
  def passage_edge(rows, fetch) when length(rows) < fetch, do: {rows, nil}

  def passage_edge([%{distance: d} | _] = rows, _) do
    case List.last(rows) do
      %{distance: ^d} = last -> {rows, {:after, d, passage_key(last)}}
      %{distance: edge} -> {Enum.filter(rows, &(&1.distance < edge)), {:from, edge}}
    end
  end

  @doc false
  # `fun`'s statement, `{:error, _}` when the statement timeout
  # cancelled it. Run in a savepoint of its own (`@savepoint`), the
  # transaction is usable after.
  def canceled(fun) do
    Nearest.canceled(fun, fn e ->
      Error.caught(
        :kumbukumbu_passages_timed_out,
        :kumbukumbu_passage_read_timeout,
        e
      )
    end)
  end

  @hnsw "kumbukumbu_passage_paragraph_hnsw"

  @doc """
  Whether the passage read may use the approximate index (kumbukumbu#247):
  pgvector 0.8 or later, for its iterative scans, with the index built and
  valid (`Oneiroi.Apsu.Nearest.usable?/1`, apsu#83); any other answer
  reads exactly.
  """
  def passage_index?, do: Nearest.usable?(@hnsw)

  @doc "Why the passage index may or may not be read, asked now (`Oneiroi.Apsu.Nearest.status/1`): the transcript search's fallback names the check (kumbukumbu#245)."
  def passage_index_status, do: Nearest.status(@hnsw)

  @doc """
  Runs `fun`, a passage read answering `{:ok, result}` or `{:error, _}`, under a statement timeout of `ms` (kumbukumbu#247), set on
  the transaction it joins and put back after. Each passage statement
  runs in a savepoint of its own, so the transaction is usable again
  after one is cancelled. With
  `approximate`, the index's scans are iterative (pgvector 0.8) and
  search as wide as `fetch`. Every statement under it is planned for its
  own values, never a cached generic plan (kumbukumbu#248).
  """
  def passage_bounded(ms, approximate, fetch, fun) do
    Nearest.timed(ms, fn ->
      if approximate, do: Nearest.scanning(fetch, fun), else: fun.()
    end)
  end

  # A cancelled statement rolls back to its own savepoint, not the
  # transaction (kumbukumbu#247).
  @savepoint [mode: :savepoint]

  # Her nearest paragraph passages of the model, from the passage table
  # alone: no join, no window. Approximate, the index orders them by the
  # vectors at half precision and the scan's order is relaxed, so they
  # are put in order again by their exact distances; exact, the ordering
  # is one the index cannot serve, so the planner computes every one.
  @doc false
  def passage_candidates(id, vector, model, fetch, cursor, approximate),
    do:
      Repo.all(
        passage_candidates_query(id, vector, model, fetch, cursor, approximate),
        @savepoint
      )

  @doc false
  # The candidates' statement itself, which the read runs and the
  # nearest-read diagnostic explains (apsu#85).
  def passage_candidates_query(id, vector, model, fetch, cursor, approximate) do
    base =
      from(p in Passage,
        where: p.resident_id == ^id and p.model == ^model and p.paragraph,
        where: ^passage_after(cursor, vector),
        limit: ^fetch,
        select: %{
          session_key: p.session_key,
          sent_at: p.sent_at,
          hash: p.hash,
          part: p.part,
          distance: cosine_distance(p.embedding, ^vector)
        }
      )

    nearest =
      if approximate,
        do: from(p in base, order_by: Order.distance(p.embedding, ^vector)),
        else:
          from(p in base,
            order_by: [
              # oneiroi:allow vector_index recall reads exactly where its index cannot be used (kumbukumbu#247)
              cosine_distance(p.embedding, ^vector),
              p.session_key,
              p.sent_at,
              p.hash,
              p.part
            ]
          )

    from(c in subquery(nearest),
      order_by: [c.distance, c.session_key, c.sent_at, c.hash, c.part]
    )
  end

  defp passage_after(nil, _), do: dynamic(true)

  defp passage_after({:from, d}, vector),
    do: dynamic([p], cosine_distance(p.embedding, ^vector) >= ^d)

  defp passage_after({:after, d, {key, at, hash, part}}, vector),
    do:
      dynamic(
        [p],
        cosine_distance(p.embedding, ^vector) > ^d or
          (cosine_distance(p.embedding, ^vector) == ^d and
             fragment(
               "(?, ?, ?, ?) > (?, ?, ?, ?)",
               p.session_key,
               p.sent_at,
               p.hash,
               p.part,
               ^key,
               type(^at, :utc_datetime_usec),
               ^hash,
               ^part
             ))
      )

  defp passage_key(c), do: {c.session_key, c.sent_at, c.hash, c.part}

  # Each lateral probe names her and the turn (or the message) whole, so
  # it is an index lookup whatever the planner guesses of the candidates:
  # joined as plain relations, the candidates' turns were matched against
  # every message of hers, once per turn (2026-12-23, locally).
  @passage_doors """
  WITH c AS MATERIALIZED (
    SELECT * FROM unnest($2::text[], $3::timestamp[], $4::text[], $5::integer[], $6::float8[])
      AS c(session_key, sent_at, hash, part, distance)
  ),
  turns AS MATERIALIZED (
    SELECT DISTINCT m.session_key, m.turn_ref
      FROM c CROSS JOIN LATERAL (
        SELECT m.session_key, m.turn_ref FROM kumbukumbu_message m
         WHERE m.resident_id = $1 AND m.session_key = c.session_key
           AND m.sent_at = c.sent_at AND m.hash = c.hash AND m.turn_ref IS NOT NULL) m
  ),
  ranked AS MATERIALIZED (
    SELECT p.session_key, p.sent_at, p.hash, p.part, m.turn_ref AS ref, p.text,
           row_number() OVER (PARTITION BY m.session_key, m.turn_ref
                              ORDER BY m.sequence, m.position, p.part) AS ordinal
      FROM turns t
      JOIN kumbukumbu_session s ON s.resident_id = $1 AND s.key = t.session_key AND NOT s.private
      CROSS JOIN LATERAL (
        SELECT m.session_key, m.sent_at, m.hash, m.turn_ref, m.sequence, m.position
          FROM kumbukumbu_message m
         WHERE m.resident_id = $1 AND m.turn_ref = t.turn_ref AND m.session_key = t.session_key
           AND NOT m.sealed AND m.account_id IS NOT NULL AND m.role IN ('user', 'assistant')) m
      JOIN kumbukumbu_passage p
        ON p.resident_id = $1 AND p.session_key = m.session_key AND p.sent_at = m.sent_at
       AND p.hash = m.hash AND p.paragraph AND p.model = $7
  )
  SELECT r.session_key, r.ref, r.ordinal, r.hash, r.text, c.distance
    FROM ranked r JOIN c USING (session_key, sent_at, hash, part)
   ORDER BY c.distance, r.ordinal, concat('transcript/', r.session_key, '/', r.ref)
  """

  # The candidates past their doors, each numbered within its canonical
  # turn, both sides counted: the ordinal breaks distance ties
  # independently of how old the turn is. The window runs over the
  # candidates' turns alone, never over her history.
  defp passage_doors(_id, _model, []), do: []

  # The statement is this module's own literal, `@passage_doors`.
  # sobelow_skip ["SQL.Query"]
  defp passage_doors(id, model, candidates) do
    {sql, params} = passage_doors_statement(id, model, candidates)
    %{rows: rows} = Repo.query!(sql, params, @savepoint)

    for [session, ref, ordinal, hash, text, distance] <- rows,
        do: %{
          session: session,
          ref: ref,
          ordinal: ordinal,
          hash: hash,
          text: text,
          distance: distance
        }
  end

  @doc false
  # The doors' statement and its parameters, which the read runs and the
  # nearest-read diagnostic explains (apsu#85).
  def passage_doors_statement(id, model, candidates) do
    params = [
      Ecto.UUID.dump!(id),
      Enum.map(candidates, & &1.session_key),
      Enum.map(candidates, & &1.sent_at),
      Enum.map(candidates, & &1.hash),
      Enum.map(candidates, & &1.part),
      Enum.map(candidates, & &1.distance),
      model
    ]

    {@passage_doors, params}
  end

  # The whole turns named by `transcript/<session>/<ref>` targets, in
  # order, read by their turn refs; nothing is matched on content
  # (kumbukumbu#236).
  def target_turns(_id, []), do: []

  def target_turns(id, targets) do
    pairs = target_pairs(targets)

    # Ordered here, not in the statement: ordered by session there, the
    # planner walked every message of every session of hers for the few
    # turns named (2026-12-22, about 2.3 seconds on a long history).
    # Its private sessions are read apart, for the same reason.
    rows =
      Repo.all(target_query(id, pairs))
      |> Enum.filter(&MapSet.member?(pairs, {&1.session_key, &1.turn_ref}))

    keys = rows |> Enum.map(& &1.session_key) |> Enum.uniq()

    open =
      if keys == [],
        do: MapSet.new(),
        else:
          MapSet.new(
            Repo.all(
              from(s in Session,
                where: s.resident_id == ^id and s.key in ^keys and not s.private,
                select: s.key
              )
            )
          )

    rows
    |> Enum.filter(&MapSet.member?(open, &1.session_key))
    |> Enum.sort_by(&{&1.session_key, &1.sequence, &1.position})
  end

  # The turn is the last segment; a session key may hold a slash.
  defp target_pairs(targets) do
    for "transcript/" <> rest <- targets,
        [ref | session] = rest |> String.split("/") |> Enum.reverse(),
        session != [],
        into: MapSet.new(),
        do: {session |> Enum.reverse() |> Enum.join("/"), ref}
  end

  @doc false
  def target_turns_query(id, targets), do: target_query(id, target_pairs(targets))

  defp target_query(id, pairs) do
    refs = pairs |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    from(m in Message,
      where: m.resident_id == ^id and m.turn_ref in ^refs,
      where: not m.sealed and not is_nil(m.account_id) and m.role in ["user", "assistant"],
      select: map(m, [:turn_ref, :session_key, :sequence, :position, :content, :role, :hash])
    )
  end

  # A range is one row per session: from the first capture of its first
  # turn to the last of its last. Joining every message of both end turns
  # repeated each message in the range once per pair of them.
  # The resident is named in both ends' reads (`$resident`), so each
  # end is a probe of her (resident_id, turn_ref) index rather than of
  # every tenant's messages (apsu#80).
  defp scene_ranges(resident) do
    """
    ranges AS MATERIALIZED (
      SELECT bounds.a, bounds.b, lo.resident_id, lo.session_key, lo.first, hi.last
      FROM bounds
      CROSS JOIN LATERAL (
        SELECT resident_id, session_key, min(sequence) AS first
        FROM kumbukumbu_message WHERE resident_id = #{resident} AND turn_ref = bounds.a
        GROUP BY resident_id, session_key) AS lo
      JOIN LATERAL (
        SELECT resident_id, session_key, max(sequence) AS last
        FROM kumbukumbu_message WHERE resident_id = #{resident} AND turn_ref = bounds.b
        GROUP BY resident_id, session_key) AS hi
        ON hi.resident_id = lo.resident_id AND hi.session_key = lo.session_key)
    """
  end

  def scene_labels(_id, []), do: []

  # sobelow_skip ["SQL.Query"]
  def scene_labels(id, pairs) do
    {first, last} = Enum.unzip(pairs)

    Repo.query!(
      """
      WITH bounds AS (SELECT DISTINCT a, b FROM unnest($1::text[], $2::text[]) AS t(a, b)),
      #{scene_ranges("$3")}
      SELECT DISTINCT r.a, r.b, m.session_key, m.account_id, m.sealed, m.domain_person, m.domain
      FROM ranges r
      JOIN kumbukumbu_message m ON m.resident_id = r.resident_id
        AND m.session_key = r.session_key AND m.sequence BETWEEN r.first AND r.last
      """,
      [first, last, Ecto.UUID.dump!(id)]
    ).rows
  end

  @doc "Each of `id`'s ranges' session and its first and last sequence, by the ranges `scene_labels/2` reads."
  def scene_bounds(_id, []), do: []

  # sobelow_skip ["SQL.Query"]
  def scene_bounds(id, pairs) do
    {first, last} = Enum.unzip(pairs)

    Repo.query!(
      """
      WITH bounds AS (SELECT DISTINCT a, b FROM unnest($1::text[], $2::text[]) AS t(a, b)),
      #{scene_ranges("$3")}
      SELECT DISTINCT ON (r.a, r.b) r.a, r.b, r.session_key, r.first, r.last
      FROM ranges r ORDER BY r.a, r.b, r.first
      """,
      [first, last, Ecto.UUID.dump!(id)]
    ).rows
  end

  @doc """
  The checks whose every term is a whole word of some message in their
  range, case-insensitive. The words are matched where they are stored,
  so no message's content is read out, and a check stops at its first
  missing term.
  """
  def covered_terms(_id, []), do: []

  # sobelow_skip ["SQL.Query"]
  def covered_terms(id, checks) do
    rows = for {i, a, b, terms} <- checks, t <- terms, do: {i, a, b, t}
    {is, as, bs, ts} = unzip4(rows)

    Repo.query!(
      """
      WITH wanted AS (
        SELECT i, a, b, array_agg(t ORDER BY o) AS terms
        FROM unnest($1::bigint[], $2::text[], $3::text[], $4::text[])
          WITH ORDINALITY AS w(i, a, b, t, o)
        GROUP BY i, a, b),
      bounds AS (SELECT DISTINCT a, b FROM wanted),
      #{scene_ranges("$5")}
      SELECT w.i FROM wanted w
      WHERE NOT EXISTS (
        SELECT 1 FROM unnest(w.terms) AS term(t)
        WHERE NOT EXISTS (
          SELECT 1 FROM ranges r
          JOIN kumbukumbu_message m ON m.resident_id = r.resident_id
            AND m.session_key = r.session_key AND m.sequence BETWEEN r.first AND r.last
          WHERE r.a = w.a AND r.b = w.b
            AND m.content ~* ('(^|[^[:alnum:]])' || term.t || '([^[:alnum:]]|$)')))
      """,
      [is, as, bs, ts, Ecto.UUID.dump!(id)]
    ).rows
    |> Enum.map(&hd/1)
  end

  defp unzip4(rows) do
    {is, as, bs, ts} =
      Enum.reduce(rows, {[], [], [], []}, fn {i, a, b, t}, {is, as, bs, ts} ->
        {[i | is], [a | as], [b | bs], [t | ts]}
      end)

    {Enum.reverse(is), Enum.reverse(as), Enum.reverse(bs), Enum.reverse(ts)}
  end

  def recall_labels([]), do: []

  # One row for each distinct label of a turn, never one per message.
  def recall_labels(refs) do
    Repo.all(
      from(m in Message,
        where: ^tenant(:both),
        where: m.turn_ref in ^refs,
        distinct: true,
        select: {m.turn_ref, m.session_key, m.account_id, m.sealed, m.domain_person, m.domain}
      )
    )
  end

  @doc "Resident-only cutover totals at original grain, without source words."
  def recall_inventory do
    turns =
      Repo.all(
        from(m in Message,
          join: s in Session,
          on: s.key == m.session_key and s.resident_id == m.resident_id,
          where: ^tenant(:both),
          where: not is_nil(m.turn_ref),
          group_by: [m.session_key, m.turn_ref],
          select:
            {fragment("bool_or(? OR ? OR ? IS NULL)", s.private, m.sealed, m.account_id),
             fragment("bool_or(? IS NOT NULL)", m.domain)}
        )
      )

    %{
      turns: Enum.frequencies_by(turns, &turn_class/1),
      vectors:
        Repo.all(
          from(v in Vector,
            where: ^tenant(),
            group_by: [v.kind, v.model],
            select: {v.kind, v.model, count()}
          )
        ),
      passages:
        Repo.all(
          from(p in Passage, where: ^tenant(), group_by: p.model, select: {p.model, count()})
        ),
      # The record chunks by kind and model (kumbukumbu#246), never their words.
      record_chunks:
        Repo.all(
          from(c in RecordChunk,
            where: ^tenant(),
            group_by: [c.kind, c.model],
            select: {c.kind, c.model, count()}
          )
        ),
      evidence:
        Repo.all(
          from(u in RetrievalUse,
            where: ^tenant(:both),
            group_by: [u.target, u.stage],
            select: {u.target, u.stage, count()}
          )
        )
    }
  end

  defp turn_class({true, _}), do: :protected
  defp turn_class({_, true}), do: :domain
  defp turn_class(_), do: :common

  def record_edges(seeds) do
    Repo.all(
      from(e in Oneiroi.Kumbukumbu.Store.RecordEdge,
        where: ^tenant(),
        where: e.source in ^seeds,
        order_by: [e.source, e.destination]
      )
    )
  end
end
