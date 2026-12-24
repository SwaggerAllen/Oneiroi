defmodule Oneiroi.SimaQian.Readable do
  @moduledoc """
  The export's reading copies (sima-qian#41): the transcripts as
  `records/conversations/<day>.md`, the bookmarks as
  `records/bookmarks.md` and the creation's gift reads as
  `records/gift-reads.md` (agathos-daimon#40), rendered from the export's own lines on every
  run and rewritten whole, as the day files are. They are a projection
  of `records/events/`, never a source: nothing reads them back, a
  rebuild replays the lines alone, and no library folder holds them, so
  the index never sees them (the resident asked for duplicates to leave
  search, and a third copy of every turn there would be that bug again).

  Rendered from the lines and not from the store, so what a person reads
  is exactly what the record says: the resident's id is `$self`, a
  redacted field is absent, and a rebuilt resident renders the same
  bytes. A private, unshared session (spec §6.3) is rendered as its
  existence and its counts only: the words are in the event lines, as
  the encryption scheme's open question says (sima-qian#20), and not
  made readable here.
  """

  # A renderer of rows to files like the library's (`RowsFile`): its key
  # is the copy, its rows the export's lines. Its output is the export's
  # own and unchanged; `render/1` is what the export calls.
  @behaviour Oneiroi.SimaQian.RowsFile

  @events "Oneiroi.Kumbukumbu.Events."
  @memory "Oneiroi.Kumbukumbu.Events.Memory."
  @gift_read "Oneiroi.AgathosDaimon.Events.GiftReadGiven"

  # The conversation stream's events a reading copy shows, in the order
  # they happened; `TurnStarted` and `ContextAssembled` carry no words.
  @shown ~w(SessionOpened SessionMadePrivate SessionShared TurnCaptured Compacted CaptureFailed CaptureFailureResolved DisclosureJudged)

  @doc "Every reading copy, `{path, content}`, from the export's lines in sequence order."
  @spec render([map()]) :: [{String.t(), String.t()}]
  def render(lines) do
    private = private_sessions(lines)
    opened = openings(lines)

    conversations =
      lines
      |> Enum.group_by(&day/1)
      |> Enum.sort()
      |> Enum.flat_map(fn {day, day_lines} ->
        List.wrap(conversation_day(day, day_lines, opened, private))
      end)

    conversations ++ whole(lines, private)
  end

  @doc "Where a reading copy is: a day's conversations, the bookmarks, the gift reads."
  @spec path({:day, String.t()} | :bookmarks | :gift_reads) :: String.t()
  @impl Oneiroi.SimaQian.RowsFile
  def path({:day, day}), do: Path.join(["records", "conversations", day <> ".md"])
  def path(:bookmarks), do: Path.join("records", "bookmarks.md")
  def path(:gift_reads), do: Path.join("records", "gift-reads.md")

  @doc "One reading copy's words from the export's lines, \"\" when the lines render none."
  @spec render({:day, String.t()} | :bookmarks | :gift_reads, [map()]) :: String.t()
  @impl Oneiroi.SimaQian.RowsFile
  def render(copy, lines) do
    path = path(copy)

    case Enum.find(render(lines), &(elem(&1, 0) == path)) do
      {^path, content} -> content
      nil -> ""
    end
  end

  @doc "Every reading copy the lines render, `render/1`."
  @spec files(:all, [map()]) :: [{String.t(), String.t()}]
  @impl Oneiroi.SimaQian.RowsFile
  def files(:all, lines), do: render(lines)

  @doc """
  Whether a line is one the whole-history copies read (`whole/2`,
  `private_sessions/1`, `openings/1`): a conversation's opening, its
  privacy and its sharing, every memory event, every gift read. Small
  events all, so the export keeps these across the run and holds the
  rest a day at a time (sima-qian#54): on 2026-11-14 the backup held
  every line of Lily's history at once, decoded and encoded and decoded
  again, and the instance went over its 2 GiB.
  """
  @spec whole?(String.t(), String.t()) :: boolean()
  def whole?(type, stream) do
    String.starts_with?(type, @memory) or type == @gift_read or
      (String.starts_with?(stream, "conversation-") and
         type in Enum.map(~w(SessionOpened SessionMadePrivate SessionShared), &(@events <> &1)))
  end

  @doc "Each session's `SessionOpened` line, by its key, from lines that hold them."
  @spec openings([map()]) :: %{String.t() => map()}
  def openings(lines),
    do: for(l <- lines, conversation_type(l) == "SessionOpened", into: %{}, do: {key(l), l})

  @doc """
  One day's conversations as `{path, content}`, from that day's lines in
  sequence order, or nil when no session showed anything that day.
  `opened` and `private` come from the whole history.
  """
  @spec conversation_day(String.t(), [map()], map(), MapSet.t()) ::
          {String.t(), String.t()} | nil
  def conversation_day(day, day_lines, opened, private) do
    case Enum.filter(day_lines, &(conversation_type(&1) in @shown)) do
      [] ->
        nil

      shown ->
        {path({:day, day}), day_file(day, shown, opened, private)}
    end
  end

  @doc "Whether a line of this type on this stream is one a day's conversations show (`conversation_day/4`)."
  @spec shown?(String.t(), String.t()) :: boolean()
  def shown?(type, stream) do
    String.starts_with?(stream, "conversation-") and
      String.starts_with?(type, @events) and
      String.replace_prefix(type, @events, "") in @shown
  end

  @doc """
  A day's conversations rendered as its lines arrive (sima-qian#94), the
  same bytes `conversation_day/4` renders from the whole day: each
  session's rendering appended to a file of its own under a directory of
  the spool's, a private session's counts kept instead, so nothing of the
  day is held but the line in hand. `feed/2` takes each line in sequence
  order, `spooled/2` writes the day's file, `discard/1` lets the spool go.
  """
  @spec spool(String.t(), map(), MapSet.t()) :: map()
  # The spool's directory is its own under the temp dir, its files named
  # by an ordinal, never by a session key.
  # sobelow_skip ["Traversal.FileModule"]
  def spool(day, opened, private) do
    dir =
      Path.join(System.tmp_dir!(), "oneiroi-day-#{day}-#{System.unique_integer([:positive])}")

    %{day: day, opened: opened, private: private, dir: dir, sessions: %{}, order: []}
  end

  @doc "Adds one decoded line, in sequence order, to a day's spool; a line the day does not show changes nothing."
  @spec feed(map(), map()) :: map()
  def feed(%{} = spool, line) do
    if conversation_type(line) in @shown, do: fed(spool, line), else: spool
  end

  defp fed(spool, line) do
    key = key(line)
    {session, spool} = session_of(spool, key)
    %{spool | sessions: Map.put(spool.sessions, key, add(session, line, spool.day))}
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp session_of(spool, key) do
    case Map.fetch(spool.sessions, key) do
      {:ok, session} ->
        {session, spool}

      :error ->
        private? = MapSet.member?(spool.private, key)

        io =
          if not private? do
            File.mkdir_p!(spool.dir)
            File.open!(Path.join(spool.dir, "#{length(spool.order)}.md"), [:write, :binary])
          end

        session = %{private?: private?, io: io, turns: 0, messages: 0, failed: 0}
        {session, %{spool | order: [key | spool.order]}}
    end
  end

  defp add(%{private?: false, io: io} = session, line, day) do
    IO.binwrite(io, shown(line, day))
    session
  end

  defp add(session, line, _day) do
    case conversation_type(line) do
      "TurnCaptured" ->
        messages = length(line["data"]["messages"] || [])
        %{session | turns: session.turns + 1, messages: session.messages + messages}

      "CaptureFailed" ->
        %{session | failed: session.failed + 1}

      _other ->
        session
    end
  end

  @doc """
  Writes the spooled day's conversations under `root` (the repository
  root), `conversation_day/4`'s bytes, and returns its path; nil, and no
  file, when no session showed anything that day.
  """
  @spec spooled(map(), Path.t()) :: String.t() | nil
  def spooled(%{order: []}, _root), do: nil

  # The path is the renderer's, a day and a fixed name.
  # sobelow_skip ["Traversal.FileModule"]
  def spooled(spool, root) do
    close(spool)
    path = path({:day, spool.day})
    full = Path.join(root, path)
    File.mkdir_p!(Path.dirname(full))
    out = File.open!(full, [:write, :binary])

    try do
      IO.binwrite(out, day_head(spool.day))

      # `conversation_day/4` trims the sessions' trailing whitespace:
      # what is still held at the end is that whitespace, and is dropped.
      _trailing =
        spool.order
        |> Enum.reverse()
        |> Enum.with_index()
        |> Enum.reduce("", fn {key, n}, held ->
          held = if n > 0, do: trimmed(out, "\n", held), else: held
          session = Map.fetch!(spool.sessions, key)
          opened = spool.opened[key]
          heading = "## #{kind(opened)} session `#{key}`\n\n" <> opening(spool.day, opened)
          held = trimmed(out, heading, held)
          body(out, spool, n, session, held)
        end)

      IO.binwrite(out, "\n")
    after
      File.close(out)
    end

    path
  end

  defp body(out, _spool, _n, %{private?: true} = s, held),
    do: trimmed(out, locked_counts(s.turns, s.messages, s.failed), held)

  # sobelow_skip ["Traversal.FileModule"]
  defp body(out, spool, n, _session, held) do
    Path.join(spool.dir, "#{n}.md")
    |> File.stream!(65_536)
    |> Enum.reduce({held, ""}, fn chunk, {held, partial} ->
      case :unicode.characters_to_binary(partial <> chunk) do
        {:incomplete, whole, rest} -> {trimmed(out, whole, held), rest}
        whole when is_binary(whole) -> {trimmed(out, whole, held), ""}
        {:error, _whole, _rest} -> {trimmed(out, partial <> chunk, held), ""}
      end
    end)
    |> then(fn {held, partial} -> trimmed(out, partial, held) end)
  end

  # Writes `piece` but its trailing whitespace, which it holds instead
  # until something else follows it: so the file ends as `String.trim_trailing/1`
  # of the whole would, without the whole in hand.
  defp trimmed(_out, "", held), do: held

  defp trimmed(out, piece, held) do
    case String.trim_trailing(piece) do
      "" ->
        held <> piece

      kept ->
        IO.binwrite(out, [held, kept])
        binary_part(piece, byte_size(kept), byte_size(piece) - byte_size(kept))
    end
  end

  @doc "Lets a spool go: its files closed and removed."
  @spec discard(map()) :: :ok
  # sobelow_skip ["Traversal.FileModule"]
  def discard(spool) do
    close(spool)
    File.rm_rf(spool.dir)
    :ok
  end

  defp close(spool) do
    for {_key, %{io: io}} <- spool.sessions, io != nil, do: File.close(io)
    :ok
  end

  @doc "The copies that read the whole history: the bookmarks and the gift reads."
  @spec whole([map()], MapSet.t()) :: [{String.t(), String.t()}]
  def whole(lines, private), do: bookmarks(lines, private) ++ gift_reads(lines)

  @doc """
  The session keys whose words stay the resident's: opened private under
  the contract (`SessionMadePrivate`) and not shared since
  (`SessionShared`), as the event lines record them.
  """
  @spec private_sessions([map()]) :: MapSet.t(String.t())
  def private_sessions(lines) do
    Enum.reduce(lines, MapSet.new(), fn line, private ->
      case conversation_type(line) do
        "SessionMadePrivate" -> MapSet.put(private, key(line))
        "SessionShared" -> MapSet.delete(private, key(line))
        _other -> private
      end
    end)
  end

  # ---- conversations ----

  defp day_file(day, events, opened, private) do
    sessions =
      events
      |> Enum.group_by(&key/1)
      |> Enum.sort_by(fn {_key, [first | _]} -> first["sequence"] end)
      |> Enum.map_join("\n", fn {key, session_events} ->
        session(day, key, session_events, opened[key], MapSet.member?(private, key))
      end)

    day_head(day) <> String.trim_trailing(sessions) <> "\n"
  end

  defp day_head(day) do
    """
    # Conversations, #{day}

    Every session's turns on this day (UTC), in order, rendered from
    `events/#{day}.jsonl` by Oneiroi on each export. A reading copy:
    the event lines are the record, and this file is never read back
    or searched.

    """
  end

  defp session(day, key, events, opened, private?) do
    heading = "## #{kind(opened)} session `#{key}`\n\n" <> opening(day, opened)

    body =
      if private?,
        do: locked(events),
        else: Enum.map_join(events, "", &shown(&1, day))

    heading <> body
  end

  defp kind(nil), do: "A"

  defp kind(%{"data" => data}),
    do: (data["kind"] || "a") |> to_string() |> String.replace("_", " ") |> String.capitalize()

  defp opening(day, %{"at" => at, "data" => data} = opened) do
    if String.starts_with?(at, day) do
      room = if data["domain"], do: " in the room `#{data["domain"]}`", else: ""
      # An adapter's conversation by the folder it ran in, the base name
      # the server kept (kumbukumbu#40).
      folder = if data["label"], do: " in the folder `#{data["label"]}`", else: ""
      parties = Enum.map_join(data["participants"] || [], ", ", &"`#{&1}`")

      "Opened at #{time(at, day)} by #{who(opened["actor"])}#{room}, through " <>
        "`#{data["adapter"]}`#{folder}; parties: #{if(parties == "", do: "none", else: parties)}.\n\n"
    else
      "Continued from an earlier day.\n\n"
    end
  end

  defp opening(_day, nil), do: "Continued from an earlier day.\n\n"

  # Existence and counts only (spec §6.3): a solo session the contract
  # keeps to the resident lists as a locked row, and so it does here.
  defp locked(events) do
    turns = Enum.filter(events, &(conversation_type(&1) == "TurnCaptured"))
    messages = Enum.sum(Enum.map(turns, &length(&1["data"]["messages"] || [])))
    failed = Enum.count(events, &(conversation_type(&1) == "CaptureFailed"))
    locked_counts(length(turns), messages, failed)
  end

  defp locked_counts(turns, messages, failed) do
    "Private: a solo session the dyad contract keeps to the resident until she " <>
      "shares it (spec §6.3). Its words are not rendered here. On this day: " <>
      "#{count(turns, "turn")}, #{count(messages, "message")}, " <>
      "#{count(failed, "failed capture")}.\n\n"
  end

  defp shown(line, day), do: shown(conversation_type(line), line, line["data"], day)

  defp shown("SessionOpened", _line, _data, _day), do: ""

  defp shown("SessionMadePrivate", line, _data, day),
    do: "*Opened private under the contract at #{time(line["at"], day)}.*\n\n"

  defp shown("SessionShared", line, data, day),
    do: "*Shared by #{who(line["actor"])} at #{time(line["at"], day)}.*" <> note(data) <> "\n\n"

  defp shown("TurnCaptured", line, data, day) do
    "### Turn `#{data["turn_ref"]}`, #{time(data["started_at"] || line["at"], day)}\n\n" <>
      Enum.map_join(data["messages"] || [], "", &message(&1, day))
  end

  defp shown("Compacted", line, data, day) do
    "*Compacted at #{time(line["at"], day)}, through store sequence #{data["through_sequence"]}:*\n\n" <>
      quoted(data["summary"]) <> "\n\n"
  end

  defp shown("CaptureFailed", line, data, day) do
    "### Turn `#{data["turn_ref"]}`, capture failed at #{time(line["at"], day)}\n\n" <>
      "The adapter could not deliver this turn whole: `#{data["reason"]}`.\n\n"
  end

  defp shown("CaptureFailureResolved", line, data, day) do
    how = if data["how"] == "marked_lost", do: "marked lost", else: to_string(data["how"])

    "*The failed capture of turn `#{data["turn_ref"]}` was #{how} by " <>
      "#{who(line["actor"])} at #{time(line["at"], day)}.*" <> note(data) <> "\n\n"
  end

  # The disclosure judge's verdict (kumbukumbu#253): the candidate by its
  # hash, never its words; its reasons and the sources' names only when
  # both readers pass the finding's test at the rendering, the closed
  # answer otherwise (sima-qian#99).
  defp shown("DisclosureJudged", line, data, day) do
    if finding(:verdict, data),
      do: open_verdict(line, data, day),
      else: closed_verdict(line, data, day)
  end

  defp open_verdict(line, data, day) do
    "*Disclosure review of turn `#{data["turn_ref"]}` at #{time(line["at"], day)}, " <>
      "for `#{data["audience"]}` (decision `#{data["decision"]}`, policy version " <>
      "#{data["policy_version"]}), by #{data["model"] || "no model"}: " <>
      "**#{data["verdict"]}**. #{data["reasons"]} The words reviewed: `#{data["candidate_sha"]}`; " <>
      "what was held back: #{Enum.map_join(data["fragment_refs"] || [], ", ", &"`#{&1}`")}.*\n\n"
  end

  defp closed_verdict(line, data, day) do
    "*Disclosure review of turn `#{data["turn_ref"]}` at #{time(line["at"], day)}: " <>
      "the words were withheld from `#{data["audience"]}`, and nothing was delivered " <>
      "(decision `#{data["decision"]}`, policy version #{data["policy_version"]}). " <>
      "The disclosure judge's verdict: **#{data["verdict"]}**. " <>
      Oneiroi.Kumbukumbu.finding_closed_sentence() <> "*\n\n"
  end

  defp message(m, day) do
    refusal = if m["refusal"] == true, do: ", a refusal", else: ""
    content = finding(:text, m["content"])

    "#{speaker(m)}, #{time(m["sent_at"], day)}#{refusal}\n\n" <> quoted(content) <> "\n\n"
  end

  @findings :oneiroi_sima_qian_readable_findings

  @doc """
  Renders `fun`'s copies under her finding test (sima-qian#99): a verdict
  shows its reasons only when both readers pass, and a refusal in a
  message reads as both may read it. Without it (a rebuild's check), the
  copies print what the lines hold.
  """
  @spec with_findings(String.t(), (-> result)) :: result when result: term()
  def with_findings(resident_id, fun) do
    previous = Process.put(@findings, resident_id)

    try do
      fun.()
    after
      if previous, do: Process.put(@findings, previous), else: Process.delete(@findings)
    end
  end

  defp finding(kind, value) do
    case {Process.get(@findings), kind} do
      {nil, :verdict} -> true
      {nil, :text} -> value
      {rid, :verdict} -> Oneiroi.Kumbukumbu.finding_line_open?(rid, value)
      {rid, :text} -> Oneiroi.Kumbukumbu.finding_seen(:both, rid, nil, value)
    end
  end

  defp speaker(%{"role" => role}) when role in ["tool", "system"], do: "**#{role}**"
  defp speaker(m), do: who(m["actor"])

  # ---- bookmarks ----

  defp bookmarks(lines, private) do
    memory = Enum.filter(lines, &String.starts_with?(to_string(&1["type"]), @memory))
    {marks, tags} = Enum.reduce(memory, {%{}, %{}}, &fold/2)

    if marks == %{} and tags == %{} do
      []
    else
      [{path(:bookmarks), bookmarks_file(marks, tags, private)}]
    end
  end

  defp fold(line, {marks, tags}) do
    data = line["data"]
    type = String.replace_prefix(line["type"], @memory, "")

    case data["target_kind"] do
      kind when kind in [nil, "bookmark"] ->
        n = to_string(data["number"] || data["target_id"])
        {mark(type, n, line, data, marks), tag(type, data["slug"], tags)}

      _another_kind ->
        {marks, tags}
    end
  end

  defp mark("BookmarkAdded", n, line, data, marks),
    do:
      Map.put(marks, n, %{
        added: line,
        turns_back: data["turns_back"],
        pin: nil,
        tags: [],
        revisions: []
      })

  defp mark("BookmarkExtended", n, _line, data, marks),
    do: update(marks, n, &%{&1 | turns_back: data["turns_back"]})

  defp mark("BookmarkPinned", n, line, _data, marks), do: update(marks, n, &%{&1 | pin: line})
  defp mark("BookmarkUnpinned", n, _line, _data, marks), do: update(marks, n, &%{&1 | pin: nil})

  defp mark("TagApplied", n, _line, data, marks),
    do: update(marks, n, &%{&1 | tags: Enum.uniq(&1.tags ++ [data["slug"]])})

  defp mark("TaggingRemoved", n, _line, data, marks),
    do: update(marks, n, &%{&1 | tags: List.delete(&1.tags, data["slug"])})

  defp mark("RevisionApplied", n, line, _data, marks),
    do: update(marks, n, &%{&1 | revisions: &1.revisions ++ [line]})

  defp mark(_other, _n, _line, _data, marks), do: marks

  # The tag set: made by the witness or approved from a proposal, and
  # retired without losing a tagging.
  defp tag(made, slug, tags) when made in ["TagCreated", "TagApproved"],
    do: Map.put(tags, slug, false)

  defp tag("TagRetired", slug, tags), do: Map.put(tags, slug, true)
  defp tag(_other, _slug, tags), do: tags

  defp update(marks, n, fun),
    do: if(Map.has_key?(marks, n), do: Map.update!(marks, n, fun), else: marks)

  defp bookmarks_file(marks, tags, private) do
    tag_set =
      tags
      |> Enum.sort()
      |> Enum.map_join("", fn {slug, retired} ->
        "- `#{slug}`#{if retired, do: " (retired)", else: ""}\n"
      end)

    rows =
      marks
      |> Enum.sort_by(fn {n, _} -> {String.length(n), n} end)
      |> Enum.map_join("\n", fn {n, mark} -> bookmark(n, mark, private) end)

    """
    # Bookmarks

    Every bookmark the resident holds, by number, as the memory stream
    records it, rendered from `events/` by Oneiroi on each export. A
    reading copy: the event lines are the record, and this file is never
    read back or searched.

    ## The tag set

    """ <> if(tag_set == "", do: "No tags yet.\n", else: tag_set) <> "\n" <> rows
  end

  # A bookmark made in a private, unshared session is that session's
  # words too (kumbukumbu#62): its existence, place, pin and tags, never
  # its line, summary, register or a revision's text.
  defp bookmark(n, %{added: added} = mark, private) do
    if MapSet.member?(private, added["data"]["session_key"]),
      do: withheld_bookmark(n, mark),
      else: bookmark(n, mark)
  end

  defp withheld_bookmark(n, %{added: added} = mark) do
    d = added["data"]

    tags =
      if mark.tags == [], do: "none", else: Enum.map_join(Enum.sort(mark.tags), ", ", &"`#{&1}`")

    """
    ## #{n}. (in a private session)

    - Bookmarked by #{who(added["actor"])} at #{time(added["at"], nil)}, in a private session she has not shared: its words stay hers.
    - Anchors turn `#{d["anchor_ref"]}` in session `#{d["session_key"]}`, at #{time(d["anchor_at"], nil)}.
    - #{if mark.pin, do: "Pinned by #{who(mark.pin["actor"])} at #{time(mark.pin["at"], nil)}.", else: "Not pinned."}
    - Tags: #{tags}.
    """
  end

  defp bookmark(n, %{added: added} = mark) do
    d = added["data"]

    span =
      if (mark.turns_back || 1) <= 1,
        do: "the anchor turn alone",
        else: "#{mark.turns_back} turns, ending at the anchor"

    pin =
      case mark.pin do
        nil ->
          "Not pinned."

        pinned ->
          evidences = pinned["data"]["evidences"]

          "Pinned by #{who(pinned["actor"])} at #{time(pinned["at"], nil)}" <>
            if(evidences, do: ", as evidence of `#{evidences}`.", else: ".")
      end

    tags =
      if mark.tags == [], do: "none", else: Enum.map_join(Enum.sort(mark.tags), ", ", &"`#{&1}`")

    proposed =
      if d["proposed_by"],
        do: "- Proposed by #{who(d["proposed_by"])} (`#{d["proposal_ref"]}`).\n",
        else: ""

    register = if d["register"], do: "- Register: #{d["register"]}.\n", else: ""

    revisions =
      Enum.map_join(mark.revisions, "", fn r ->
        "\nRevised (#{r["data"]["kind"]}) by #{who(r["actor"])} at #{time(r["at"], nil)}:" <>
          note(r["data"]) <> "\n\n" <> quoted(r["data"]["text"]) <> "\n"
      end)

    """
    ## #{n}. #{d["line"]}

    - Bookmarked by #{who(added["actor"])} at #{time(added["at"], nil)}.
    - Anchors turn `#{d["anchor_ref"]}` in session `#{d["session_key"]}`, at #{time(d["anchor_at"], nil)}; spans #{span}.
    - #{pin}
    - Tags: #{tags}.
    """ <> proposed <> register <> "\n" <> quoted(d["summary"]) <> "\n" <> revisions
  end

  # ---- the gifts' reads (agathos-daimon#40) ----

  defp gift_reads(lines) do
    case Enum.filter(lines, &(&1["type"] == @gift_read)) do
      [] -> []
      reads -> [{path(:gift_reads), gift_reads_file(reads)}]
    end
  end

  defp gift_reads_file(reads) do
    """
    # Gift reads

    Every read of a gift's draft during creation: notes on the draft
    against that gift's guidance, never a rewrite, in the order they were
    asked for, rendered from `events/` by Oneiroi on each export. The
    draft itself is named by its SHA-256; a seed kept with the same words
    carries the same hash in its file's history. A reading copy: the
    event lines are the record, and this file is never read back or
    searched.

    """ <> Enum.map_join(reads, "\n", &gift_read/1)
  end

  defp gift_read(%{"data" => d} = line) do
    notes =
      d["notes"]
      |> List.wrap()
      |> Enum.map_join("", fn n ->
        q = if is_binary(n["quote"]), do: " (\"#{n["quote"]}\")", else: ""
        "- **#{n["kind"]}**: #{n["text"]}#{q}\n"
      end)

    """
    ## #{d["file"]}, #{time(line["at"], nil)}

    - Gift: `#{d["gift"]}`. Asked by #{who(line["actor"])}; read by #{d["model"] || "an unrecorded model"}.
    - Draft: `#{d["draft_sha"]}`.

    """ <> if(notes == "", do: "No notes.\n", else: notes)
  end

  # ---- shared ----

  defp conversation_type(line) do
    type = to_string(line["type"])

    if String.starts_with?(to_string(line["stream"]), "conversation-") and
         String.starts_with?(type, @events),
       do: String.replace_prefix(type, @events, "")
  end

  defp key(line),
    do: line["data"]["session_key"] || String.replace_prefix(line["stream"], "conversation-", "")

  defp day(line), do: String.slice(line["at"], 0, 10)

  defp who(%{"kind" => "resident"} = actor), do: "**resident**" <> model(actor)

  defp who(%{"kind" => kind} = actor) do
    id = if actor["id"] in [nil, "$self"], do: "", else: " `#{actor["id"]}`"
    "**#{kind}**" <> id <> model(actor)
  end

  defp who(_none), do: "**unknown**"

  defp model(%{"model" => model}) when is_binary(model), do: " (#{model})"
  defp model(_actor), do: ""

  defp note(%{"note" => note}) when is_binary(note) and note != "", do: " Note: " <> note
  defp note(_data), do: ""

  # An instant as `HH:MM:SS UTC` on the file's own day, with its date
  # anywhere else; the text as written when it does not parse.
  defp time(nil, _day), do: "an unrecorded time"

  defp time(iso, day) do
    case DateTime.from_iso8601(iso) do
      {:ok, at, _offset} ->
        clock = at |> DateTime.truncate(:second) |> DateTime.to_time() |> Time.to_iso8601()
        date = Date.to_iso8601(DateTime.to_date(at))
        if date == day, do: clock <> " UTC", else: date <> " " <> clock <> " UTC"

      _unparsed ->
        to_string(iso)
    end
  end

  defp quoted(nil), do: ">"

  defp quoted(text) do
    text
    |> to_string()
    |> String.split("\n")
    |> Enum.map_join("\n", fn
      "" -> ">"
      line -> "> " <> line
    end)
  end

  defp count(1, noun), do: "1 " <> noun
  defp count(n, noun), do: "#{n} #{noun}s"
end
