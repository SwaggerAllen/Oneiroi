defmodule Oneiroi.Kumbukumbu.ConversationStore.Queries do
  @moduledoc """
  The conversation tables' queries behind the conversation store's facade,
  `Oneiroi.Kumbukumbu.ConversationStore`.
  """

  # The rows that fingerprint a turn's input rather than name something
  # it drew on (kumbukumbu#120).
  @fingerprints ["withheld", "context"]
  import Ecto.Query, only: [from: 2, dynamic: 2]
  import Oneiroi.Scope, only: [tenant: 0, tenant: 1]

  alias Oneiroi.Kumbukumbu.Sessions

  alias Oneiroi.Kumbukumbu.ConversationStore.{
    CaptureFailure,
    ContextInjection,
    Message,
    Session,
    ThreadReply,
    Turn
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
    imported = Sessions.imported()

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

  @doc "A session's last `limit` messages' domains, newest first, for its input ledger (kumbukumbu/domains#14)."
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

  @doc """
  The query of the transcript turns `targets` name that recall may show
  (kumbukumbu/retrieval#5), one row a turn: its citation, its words (both
  sides' messages, none sealed, in their order), the role and hash of
  each message, none of a private session and none of the `recent`
  turns the context already shows, for recall's admission to label by
  the turn and check in the statement; nil for none. Not run here.
  """
  def recall_turns(id, targets, recent) do
    case targets |> target_pairs() |> Enum.unzip() do
      {[], []} -> nil
      {keys, refs} -> recall_turns_query(id, keys, refs, recent)
    end
  end

  defp recall_turns_query(id, keys, refs, recent) do
    from(m in Message,
      join: s in Session,
      on: s.resident_id == m.resident_id and s.key == m.session_key and not s.private,
      where: m.resident_id == ^id,
      where:
        fragment(
          "(?, ?) IN (SELECT * FROM unnest(?::text[], ?::text[]))",
          m.session_key,
          m.turn_ref,
          ^keys,
          ^refs
        ),
      where: not m.sealed and not is_nil(m.account_id) and m.role in ["user", "assistant"],
      where: m.turn_ref not in ^recent,
      group_by: [m.resident_id, m.session_key, m.turn_ref],
      select: %{
        resident_id: m.resident_id,
        session_key: m.session_key,
        turn_ref: m.turn_ref,
        citation: fragment("'transcript/' || ? || '/' || ?", m.session_key, m.turn_ref),
        words:
          fragment(
            "string_agg(coalesce(?, ''), ' ' ORDER BY ?, ?)",
            m.content,
            m.sequence,
            m.position
          ),
        messages:
          type(
            fragment("array_agg(jsonb_build_object('role', ?, 'hash', ?))", m.role, m.hash),
            {:array, :map}
          )
      }
    )
  end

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
end
