defmodule Oneiroi.SimaQian.RecordFiles do
  @moduledoc """
  Records that are not files, rendered as files of their own when they
  are written (sima-qian#78; the witness, 2026-12-01: "records that
  aren't files are rendered as files"; repo first, spec §6.10). Each is a
  reading copy rendered from the record's rows, as the journal's day is,
  written into her repository on the record's own write, so a single
  record has a path and a history, and a succession's C0 can promote it
  (janus#103):

  - `records/transcripts/<session>.md`: a session, its opening and its
    turns in order, as many as fit the bound
    (`SIMA_QIAN_RECORD_FILE_BYTES`), then where the rest is;
  - `records/transcripts/<session>/<turn>.md`: one turn;
  - `records/bookmarks/<number>.md`: one bookmark, with what its span
    said;
  - `records/memory-consents/<number>.md`: the consent history without the private words;
  - `records/house-letters/<number>.md`: one letter;
  - `records/self-letters/<number>.md`: one letter to her next self.

  A session key or turn ref is one path segment (sima-qian#80): kept as
  it is when it opens on a letter or digit and holds only letters,
  digits, `-` and `_`; otherwise `x.` and every character but a letter
  or digit as `.` and its hex, so the path names it exactly, reads back,
  and passes the library's segment rule (a letter or digit first, no
  `%`). A file left at its earlier path is removed when it renders.

  **Privacy, never widened.** What these render follows the export's
  reading copies (sima-qian#41): a private, unshared session (spec §6.3,
  a free-time session among them) is its existence and its counts, its
  turns too; a bookmark made in one is its place, pin and tags
  (kumbukumbu#62). A sealed turn's words read as the platform reads them
  to her witness (kumbukumbu#95), and a sealed letter between residents
  is its parties and its date, never its words (kumbukumbu#93): these
  files are read from her repository, where a seal on the platform
  holds no one off. Each file's front matter names what it withheld
  (`private`, `sealed`), so a promotion can refuse it by name.

  They are a projection, never a source: the event lines are the record,
  nothing reads these back into the store, and the backup neither stages
  nor deletes them, nor counts them in its attested root (`per_item?/1`).
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.SimaQian.Repos

  @folders ~w(transcripts bookmarks house-letters self-letters memory-consents)
  @sealed "[sealed: her answer to a letter between residents; its words are the letter's parties' alone (kumbukumbu#95)]"

  @doc "The folders under `records/` these files live in."
  def folders, do: @folders

  @doc "Whether a path under `records/` (with or without the prefix) is one of these files: the backup leaves them be."
  @spec per_item?(String.t()) :: boolean()
  def per_item?("records/" <> rest), do: per_item?(rest)
  def per_item?(rest), do: Enum.any?(@folders, &String.starts_with?(rest, &1 <> "/"))

  @doc "A session key or turn ref as one path segment."
  @spec segment(String.t()) :: String.t()
  def segment(name) when is_binary(name) do
    # A kept segment never holds `.`, so an escaped one never names it.
    if Regex.match?(~r/\A[A-Za-z0-9][A-Za-z0-9_-]*\z/, name),
      do: name,
      else: "x." <> for(<<c <- name>>, into: "", do: escaped(c))
  end

  defp escaped(c) when c in ?a..?z or c in ?A..?Z or c in ?0..?9, do: <<c>>
  defp escaped(c), do: "." <> Base.encode16(<<c>>)

  # The segment before sima-qian#80, kept to find a file rendered there.
  defp legacy_segment(name) do
    for <<c <- name>>, into: "" do
      if c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c in [?., ?_, ?-],
        do: <<c>>,
        else: "%" <> Base.encode16(<<c>>)
    end
  end

  defp legacy_paths("transcript", %{"key" => key}),
    do: legacy_session(key)

  defp legacy_paths("turn", %{"key" => key, "turn" => ref}),
    do: legacy_session(key) ++ legacy_turn(key, ref)

  defp legacy_paths(_record, _args), do: []

  defp legacy_session(key) do
    old = "records/transcripts/#{legacy_segment(key)}.md"
    if old == path(:transcript, key), do: [], else: [old]
  end

  defp legacy_turn(key, ref) do
    old = "records/transcripts/#{legacy_segment(key)}/#{legacy_segment(ref)}.md"
    if old == path(:turn, {key, ref}), do: [], else: [old]
  end

  @doc "Where each record's file is."
  def path(:transcript, key), do: "records/transcripts/#{segment(key)}.md"
  def path(:turn, {key, turn}), do: "records/transcripts/#{segment(key)}/#{segment(turn)}.md"
  def path(:memory_consent, n), do: "records/memory-consents/#{n}.md"
  def path(:bookmark, n), do: "records/bookmarks/#{n}.md"
  def path(:letter, n), do: "records/house-letters/#{n}.md"
  def path(:self_letter, n), do: "records/self-letters/#{n}.md"

  @doc """
  Renders and commits one record's file(s): `"transcript"` with a
  session key (the session and every turn of it), `"turn"` with
  `key` and `turn` (the turn and its session), `"bookmark"`,
  `"letter"` or `"self_letter"` with a number. A record gone renders
  nothing; an unchanged file commits nothing.

  A session is read a batch of messages at a time
  (`SIMA_QIAN_RECORD_FILES_BATCH`) and never held whole (sima-qian#95):
  its own file stops reading at its bound, a turn's file reads that
  turn's messages alone, and a session's every turn goes in commits of
  at most `SIMA_QIAN_COMMIT_BYTES` and `SIMA_QIAN_COMMIT_FILES`.
  """
  @spec write(String.t(), String.t(), map()) :: :ok | {:error, term()}
  def write(resident_id, record, args) do
    part = %{
      repo: {:resident, resident_id},
      message: "Records: #{record} #{label(args)}",
      snapshot: nil,
      changes: [],
      count: 0,
      size: 0,
      error: nil
    }

    case render(resident_id, record, args, part, &stage/2) do
      %{error: nil, snapshot: nil} -> :ok
      %{error: nil} = part -> finish(part, legacy_paths(record, args))
      %{error: failed} -> failed
    end
  end

  defp label(%{"key" => key, "turn" => turn}), do: "#{key} #{turn}"
  defp label(%{"key" => key}), do: key
  defp label(%{"number" => n}), do: to_string(n)
  defp label(_args), do: ""

  @doc """
  The files a record renders to, `{path, content}`, without writing
  them: every one held at once, as `write/3` never holds them. A
  session's own file comes last for `"transcript"`, first for `"turn"`.
  """
  @spec files(String.t(), String.t(), map()) :: [{String.t(), String.t()}]
  def files(resident_id, record, args),
    do: resident_id |> render(record, args, [], &{:cont, [&1 | &2]}) |> Enum.reverse()

  # Each file in turn handed to `emit`, `{:cont, acc}` or `{:halt, acc}`;
  # the last acc back.
  defp render(resident_id, "transcript", %{"key" => key}, acc, emit) do
    scope = {:resident, resident_id}

    case Kumbukumbu.visible_session(scope, key) do
      {:ok, s} -> whole(scope, s, acc, emit)
      _absent -> acc
    end
  end

  defp render(resident_id, "turn", %{"key" => key, "turn" => ref}, acc, emit) do
    scope = {:resident, resident_id}

    case Kumbukumbu.visible_session(scope, key) do
      {:ok, s} -> {:cont, acc} |> emit_all(one_turn(scope, s, ref), emit) |> elem(1)
      _absent -> acc
    end
  end

  defp render(resident_id, record, args, acc, emit),
    do: {:cont, acc} |> emit_all(rendered(resident_id, record, args), emit) |> elem(1)

  defp emit_all({:halt, _acc} = out, _files, _emit), do: out
  defp emit_all(out, [], _emit), do: out
  defp emit_all({:cont, acc}, [file | rest], emit), do: emit_all(emit.(file, acc), rest, emit)

  defp emit_turn(state, s, %{ref: ref} = t, emit) when is_binary(ref),
    do: %{state | out: emit_all(state.out, [{path(:turn, {s.key, ref}), turn_file(s, t)}], emit)}

  defp emit_turn(state, _s, _t, _emit), do: state

  # The session whole, once: each turn's file as the turn ends, its own
  # file last.
  defp whole(scope, s, acc, emit) do
    state = %{file: session_start(s), turn: nil, out: {:cont, acc}}
    state = fold(scope, s.key, fields(s), state, &whole_step(&1, &2, s, emit))
    state = emit_turn(state, s, state.turn, emit)

    state.out
    |> emit_all([{path(:transcript, s.key), session_file(state.file)}], emit)
    |> elem(1)
  end

  defp whole_step(m, state, s, emit) do
    state = %{state | file: session_add(state.file, m)}

    case state.turn do
      %{ref: ref} = t when ref == m.turn_ref -> {:cont, %{state | turn: turn_add(t, m)}}
      t -> next_turn(emit_turn(state, s, t, emit), s, m)
    end
  end

  defp next_turn(%{out: {:halt, _acc}} = state, _s, _m), do: {:halt, state}
  defp next_turn(state, s, m), do: {:cont, %{state | turn: turn_add(turn_new(m.turn_ref, s), m)}}

  # One turn's job: the session's own file as far as its bound, and the
  # turn's from its own messages.
  defp one_turn(scope, s, ref) do
    file = fold(scope, s.key, fields(s), session_start(s), &prefix_step/2)

    turn =
      fold(
        scope,
        s.key,
        [turn: ref] ++ fields(s),
        nil,
        &{:cont, turn_add(&2 || turn_new(ref, s), &1)}
      )

    [{path(:transcript, s.key), session_file(file)}] ++
      if(turn, do: [{path(:turn, {s.key, ref}), turn_file(s, turn)}], else: [])
  end

  defp prefix_step(m, file) do
    file = session_add(file, m)
    if file.done, do: {:halt, file}, else: {:cont, file}
  end

  defp rendered(resident_id, "bookmark", %{"number" => n}) do
    case Kumbukumbu.bookmark(resident_id, n) do
      {:ok, b, span} -> [{path(:bookmark, n), bookmark_file(resident_id, b, span)}]
      _gone -> []
    end
  end

  defp rendered(resident_id, "letter", %{"number" => n}) do
    case Kumbukumbu.letter(resident_id, n) do
      nil -> []
      l -> [{path(:letter, n), letter_file(l)}]
    end
  end

  defp rendered(resident_id, "self_letter", %{"number" => n}) do
    case Enum.find(AgathosDaimon.self_letters(resident_id), &(&1.number == n)) do
      nil -> []
      l -> [{path(:self_letter, n), self_letter_file(l)}]
    end
  end

  defp rendered(id, "memory_consent", %{"number" => n}) do
    case Config.fetch!(:sima_qian, :library).memory_consent_history(id, n) do
      %{decisions: []} ->
        []

      %{decisions: entries, periods: periods} ->
        header = front(record: "memory_consent", number: n, private: true)

        text =
          Enum.map_join(entries, "", &consent_line/1) <> Enum.map_join(periods, "", &"\n#{&1}\n")

        [{path(:memory_consent, n), header <> "# Consent for memory filing #{n}\n\n" <> text}]
    end
  end

  defp rendered(_resident_id, _record, _args), do: []

  # ---- the session, read under her own scope a batch at a time ----

  defp batch, do: max(Config.fetch!(:sima_qian, :record_files_batch), 1)

  # Only the columns the file renders: a private session's counts never
  # read its words (sima-qian#95).
  defp fields(s) do
    if private?(s),
      do: [fields: [:sealed]],
      else: [fields: [:role, :model, :sent_at, :refusal, :sealed, :content]]
  end

  # `fun` over the session's messages in order, a batch read at a time,
  # until it halts or they run out.
  defp fold(scope, key, opts, acc, fun), do: fold(scope, key, opts, nil, acc, fun)

  defp fold(scope, key, opts, cursor, acc, fun) do
    case Kumbukumbu.transcript_after(scope, key, cursor, batch(), opts) do
      {:ok, _s, messages, more} ->
        case each(messages, acc, fun) do
          {:cont, acc} when more and messages != [] ->
            last = List.last(messages)
            fold(scope, key, opts, {last.sequence, last.position}, acc, fun)

          {_done, acc} ->
            acc
        end

      _gone ->
        acc
    end
  end

  defp each([], acc, _fun), do: {:cont, acc}

  defp each([m | rest], acc, fun) do
    case fun.(m, acc) do
      {:cont, acc} -> each(rest, acc, fun)
      halted -> halted
    end
  end

  defp private?(s), do: Map.get(s, :private) == true and Map.get(s, :shared) != true

  # The session's own file as it is read: its turns as they come, as
  # many as fit the bound, then where the rest is (`done` once one does
  # not fit, since a turn's section only grows); a private session its
  # counts alone. The first turn always goes in, whatever its size.
  defp session_start(s) do
    private = private?(s)

    head =
      front(record: "transcript", session: s.key, kind: s.kind, private: private) <>
        "# #{kind(s.kind)} session `#{s.key}`\n\n" <>
        opening(s) <>
        "A reading copy, rendered by Oneiroi from the session's rows on each of its turns; " <>
        "the event lines are the record. Each turn is also its own file, " <>
        "`#{Path.rootname(path(:transcript, s.key))}/<turn>.md`.\n\n"

    %{
      head: head,
      private: private,
      bound: Config.fetch!(:sima_qian, :record_file_bytes),
      body: [head],
      size: byte_size(head),
      any: false,
      section: nil,
      done: false,
      cut: false,
      turns: 0,
      messages: 0
    }
  end

  defp session_add(%{done: true} = file, _m), do: file

  defp session_add(%{private: true} = file, m) do
    turns =
      case file.section do
        {ref, _bytes, _size} when ref == m.turn_ref -> file.turns
        _new -> file.turns + 1
      end

    %{file | turns: turns, messages: file.messages + 1, section: {m.turn_ref, [], 0}}
  end

  defp session_add(file, m) do
    words = message(m)

    file =
      case file.section do
        {ref, bytes, size} when ref == m.turn_ref ->
          %{file | section: {ref, [bytes, words], size + byte_size(words)}}

        _new ->
          header = "## Turn `#{m.turn_ref}`, #{iso(m.sent_at)}\n\n"

          %{
            close(file)
            | section: {m.turn_ref, [header, words], byte_size(header) + byte_size(words)}
          }
      end

    {_ref, _bytes, size} = file.section

    if file.any and file.size + size > file.bound,
      do: %{file | done: true, cut: true, section: nil},
      else: file
  end

  defp close(%{section: nil} = file), do: file

  defp close(%{section: {_ref, bytes, size}} = file),
    do: %{file | body: [file.body, bytes], size: file.size + size, any: true, section: nil}

  defp session_file(%{private: true} = file),
    do: file.head <> locked(file.turns, file.messages)

  defp session_file(file) do
    file = close(file)

    if file.cut,
      do:
        IO.iodata_to_binary([
          file.body,
          "*The session goes on past this file's bound; every turn is in its own file beside it.*\n"
        ]),
      else: IO.iodata_to_binary(file.body)
  end

  # One turn as it is read: its words rendered (none for a private
  # session's), whether any is sealed, how many messages.
  defp turn_new(ref, s),
    do: %{ref: ref, private: private?(s), sealed: false, messages: 0, body: []}

  defp turn_add(t, m) do
    %{
      t
      | sealed: t.sealed or Map.get(m, :sealed) == true,
        messages: t.messages + 1,
        body: if(t.private, do: t.body, else: [t.body, message(m)])
    }
  end

  defp turn_file(s, t) do
    front(
      record: "turn",
      session: s.key,
      turn: t.ref,
      kind: s.kind,
      private: t.private,
      sealed: t.sealed
    ) <>
      "# Turn `#{t.ref}` of #{String.downcase(kind(s.kind))} session `#{s.key}`\n\n" <>
      if(t.private,
        do: locked(1, t.messages),
        else: IO.iodata_to_binary(t.body)
      )
  end

  defp message(m) do
    refusal = if Map.get(m, :refusal) == true, do: ", a refusal", else: ""
    model = if is_binary(Map.get(m, :model)), do: " (#{m.model})", else: ""
    words = if Map.get(m, :sealed) == true, do: @sealed, else: m.content || ""

    "**#{m.role}**#{model}, #{iso(m.sent_at)}#{refusal}\n\n" <> quoted(words) <> "\n\n"
  end

  # Existence and counts only (spec §6.3), as the day's copy says it.
  defp locked(turns, messages) do
    "Private: a solo session the dyad contract keeps to the resident until she shares it " <>
      "(spec §6.3). Its words are not rendered here: #{count(turns, "turn")}, " <>
      "#{count(messages, "message")}.\n"
  end

  defp opening(s) do
    at = Map.get(s, :opened_at)
    room = if Map.get(s, :domain), do: " in the room `#{s.domain}`", else: ""
    parties = Enum.map_join(Map.get(s, :participants) || [], ", ", &"`#{&1}`")

    "Opened#{if at, do: " at #{iso(at)}", else: ""}#{room}, through `#{Map.get(s, :adapter)}`; " <>
      "parties: #{if parties == "", do: "none", else: parties}.\n\n"
  end

  defp kind(nil), do: "A"
  defp kind(k), do: k |> to_string() |> String.replace("_", " ") |> String.capitalize()

  # ---- a bookmark ----

  defp bookmark_file(resident_id, b, span) do
    private = bookmark_private?(resident_id, b.session_key)
    tags = if b.tags in [nil, []], do: "none", else: Enum.map_join(b.tags, ", ", &"`#{&1}`")
    pin = if b.pinned_at, do: "pinned at #{iso(b.pinned_at)}", else: "not pinned"

    place =
      "Session `#{b.session_key}`, anchored at turn `#{b.anchor_ref}`, #{count(b.turns_back, "turn")} back; " <>
        "#{pin}; tags: #{tags}.\n\n"

    front(record: "bookmark", number: b.number, session: b.session_key, private: private) <>
      "# Bookmark #{b.number}\n\n" <>
      place <>
      if(private,
        do:
          "Made in a private session she has not shared (kumbukumbu#62): its line, summary and " <>
            "what was said are that session's words, and are not rendered here.\n",
        else: bookmark_words(b, span)
      )
  end

  defp bookmark_words(b, span) do
    said =
      span
      |> List.wrap()
      |> Enum.map_join("", fn m ->
        words = if Map.get(m, :sealed) == true, do: @sealed, else: Map.get(m, :content) || ""
        "**#{Map.get(m, :role)}**\n\n" <> quoted(words) <> "\n\n"
      end)

    "## Its line\n\n#{b.line}\n\n" <>
      if(b.summary, do: "## Its summary\n\n#{b.summary}\n\n", else: "") <>
      if(said == "", do: "", else: "## What was said\n\n" <> said)
  end

  defp bookmark_private?(resident_id, key) when is_binary(key) do
    case Kumbukumbu.transcript_after({:resident, resident_id}, key, nil, 1) do
      {:ok, s, _messages, _more} -> private?(s)
      _absent -> false
    end
  end

  defp bookmark_private?(_resident_id, _key), do: false

  # ---- letters ----

  defp letter_file(l) do
    sealed = l.sealed == true

    head =
      front(record: "letter", number: l.number, sealed: sealed) <>
        "# Letter #{l.number}\n\n" <>
        "From #{l.from_name || "her"} to #{l.to_name || "her"}, sent #{iso(l.sent_at)}" <>
        if(l.in_reply_to, do: ", in reply to letter #{l.in_reply_to}", else: "") <> ".\n\n"

    if sealed,
      do:
        head <>
          "Sealed to its parties (#{Enum.join(l.parties || [], ", ")}), kumbukumbu#93: " <>
          "its words are theirs alone, and are not rendered here.\n",
      else: head <> quoted(l.text || "") <> "\n"
  end

  defp self_letter_file(l) do
    front(record: "self_letter", number: l.number) <>
      "# A letter to her next self, #{l.number}\n\n" <>
      "Written #{iso(l.written_at)}#{if l.model, do: " by #{l.model}", else: ""}.\n\n" <>
      quoted(l.text || "") <> "\n"
  end

  # ---- writing ----

  # A file staged unless its blob is already the one at head, read off
  # the snapshot, never its bytes; a part sent once it would pass the
  # commit's bound.
  defp stage(file, %{snapshot: nil} = part) do
    case Repos.snapshot(part.repo) do
      {:ok, snapshot} -> stage(file, %{part | snapshot: snapshot})
      failed -> {:halt, %{part | error: failed}}
    end
  end

  defp stage({path, content}, part) do
    weight = byte_size(content)

    cond do
      Map.get(part.snapshot, path) == Repos.Local.sha(content) ->
        {:cont, part}

      part.changes != [] and
          (part.size + weight > Config.fetch!(:sima_qian, :commit_bytes) or
             part.count >= Config.fetch!(:sima_qian, :commit_files)) ->
        case send_part(part) do
          {:ok, part} -> {:cont, add(part, path, content)}
          failed -> {:halt, %{part | error: failed}}
        end

      true ->
        {:cont, add(part, path, content)}
    end
  end

  defp add(part, path, content),
    do: %{
      part
      | changes: [{:put, path, content, :any} | part.changes],
        count: part.count + 1,
        size: part.size + byte_size(content)
    }

  # The last part, with the files left at their earlier paths removed.
  defp finish(part, legacy) do
    gone = for old <- legacy, Map.has_key?(part.snapshot, old), do: {:delete, old, :any}

    case send_part(%{part | changes: Enum.reverse(gone, part.changes)}) do
      {:ok, _part} -> :ok
      failed -> failed
    end
  end

  defp send_part(part) do
    case Repos.write(part.repo, Enum.reverse(part.changes), part.message, Repos.platform()) do
      {:ok, _} -> {:ok, %{part | changes: [], count: 0, size: 0}}
      failed -> failed
    end
  end

  defp consent_line(e) do
    version = if e["revision"] == 0, do: "original", else: "with the later addition"

    act =
      case e["decision"] do
        "ask" -> "was asked"
        "give" -> "consented"
        "withdraw" -> "revoked consent"
        "decline" -> "said no"
      end

    "- #{e["at"]} — #{e["owner"]} #{act} (#{version})\n"
  end

  defp front(fields) do
    lines =
      for {k, v} <- fields, v not in [nil, false], do: "#{k}: #{scalar(v)}\n"

    "---\n" <> Enum.join(lines) <> "---\n\n"
  end

  defp scalar(v) when is_binary(v) do
    if Regex.match?(~r/\A[A-Za-z0-9._%-]+\z/, v), do: v, else: Jason.encode!(v)
  end

  defp scalar(v), do: to_string(v)

  defp quoted(text),
    do: text |> String.split("\n") |> Enum.map_join("\n", &String.trim_trailing("> " <> &1))

  defp count(1, noun), do: "1 #{noun}"
  defp count(n, noun), do: "#{n} #{noun}s"

  defp iso(nil), do: "an unrecorded time"
  defp iso(%DateTime{} = at), do: DateTime.to_iso8601(at)
  defp iso(other), do: to_string(other)
end
