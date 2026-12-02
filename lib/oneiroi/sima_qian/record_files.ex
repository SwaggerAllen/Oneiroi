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

  @folders ~w(transcripts bookmarks house-letters self-letters)
  @page 200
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
    if Regex.match?(~r/\A[A-Za-z0-9][A-Za-z0-9_-]*\z/, name) do
      name
    else
      # A kept segment never holds `.`, so an escaped one never names it.
      "x." <>
        for <<c <- name>>, into: "" do
          if c in ?a..?z or c in ?A..?Z or c in ?0..?9,
            do: <<c>>,
            else: "." <> Base.encode16(<<c>>)
        end
    end
  end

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
  def path(:bookmark, n), do: "records/bookmarks/#{n}.md"
  def path(:letter, n), do: "records/house-letters/#{n}.md"
  def path(:self_letter, n), do: "records/self-letters/#{n}.md"

  @doc """
  Renders and commits one record's file(s): `"transcript"` with a
  session key (the session and every turn of it), `"turn"` with
  `key` and `turn` (the turn and its session), `"bookmark"`,
  `"letter"` or `"self_letter"` with a number. A record gone renders
  nothing; an unchanged file commits nothing.
  """
  @spec write(String.t(), String.t(), map()) :: :ok | {:error, term()}
  def write(resident_id, record, args) do
    case files(resident_id, record, args) do
      [] ->
        :ok

      files ->
        commit(
          resident_id,
          files,
          legacy_paths(record, args),
          "Records: #{record} #{label(args)}"
        )
    end
  end

  defp label(%{"key" => key, "turn" => turn}), do: "#{key} #{turn}"
  defp label(%{"key" => key}), do: key
  defp label(%{"number" => n}), do: to_string(n)
  defp label(_args), do: ""

  @doc "The files a record renders to, `{path, content}`, without writing them."
  @spec files(String.t(), String.t(), map()) :: [{String.t(), String.t()}]
  def files(resident_id, "transcript", %{"key" => key}) do
    case session(resident_id, key) do
      {s, messages} ->
        turns = Enum.chunk_by(messages, & &1.turn_ref)

        [{path(:transcript, key), session_file(s, turns)}] ++
          for(
            [%{turn_ref: ref} | _] = t <- turns,
            is_binary(ref),
            do: {path(:turn, {key, ref}), turn_file(s, ref, t)}
          )

      nil ->
        []
    end
  end

  def files(resident_id, "turn", %{"key" => key, "turn" => ref}) do
    case session(resident_id, key) do
      {s, messages} ->
        turns = Enum.chunk_by(messages, & &1.turn_ref)
        mine = Enum.filter(messages, &(&1.turn_ref == ref))

        [{path(:transcript, key), session_file(s, turns)}] ++
          if(mine == [], do: [], else: [{path(:turn, {key, ref}), turn_file(s, ref, mine)}])

      nil ->
        []
    end
  end

  def files(resident_id, "bookmark", %{"number" => n}) do
    case Kumbukumbu.bookmark(resident_id, n) do
      {:ok, b, span} -> [{path(:bookmark, n), bookmark_file(resident_id, b, span)}]
      _gone -> []
    end
  end

  def files(resident_id, "letter", %{"number" => n}) do
    case Enum.find(Kumbukumbu.letters(resident_id), &(&1.number == n)) do
      nil -> []
      l -> [{path(:letter, n), letter_file(l)}]
    end
  end

  def files(resident_id, "self_letter", %{"number" => n}) do
    case Enum.find(AgathosDaimon.self_letters(resident_id), &(&1.number == n)) do
      nil -> []
      l -> [{path(:self_letter, n), self_letter_file(l)}]
    end
  end

  def files(_resident_id, _record, _args), do: []

  # ---- the session, read under her own scope, whole and in order ----

  defp session(resident_id, key) do
    scope = {:resident, resident_id}

    case Kumbukumbu.transcript_after(scope, key, nil, @page) do
      {:ok, s, messages, more} -> {s, messages ++ rest(scope, key, messages, more)}
      _absent -> nil
    end
  end

  defp rest(_scope, _key, _messages, false), do: []
  defp rest(_scope, _key, [], _more), do: []

  defp rest(scope, key, messages, true) do
    last = List.last(messages)

    case Kumbukumbu.transcript_after(scope, key, {last.sequence, last.position}, @page) do
      {:ok, _s, next, more} -> next ++ rest(scope, key, next, more)
      _gone -> []
    end
  end

  defp private?(s), do: Map.get(s, :private) == true and Map.get(s, :shared) != true

  defp session_file(s, turns) do
    private = private?(s)
    bound = Config.fetch!(:sima_qian, :record_file_bytes)

    head =
      front(record: "transcript", session: s.key, kind: s.kind, private: private) <>
        "# #{kind(s.kind)} session `#{s.key}`\n\n" <>
        opening(s) <>
        "A reading copy, rendered by Oneiroi from the session's rows on each of its turns; " <>
        "the event lines are the record. Each turn is also its own file, " <>
        "`#{Path.rootname(path(:transcript, s.key))}/<turn>.md`.\n\n"

    if private do
      head <> locked(turns)
    else
      bounded(head, Enum.map(turns, &turn_section/1), bound)
    end
  end

  # As many turns as fit the bound, then where the rest is.
  defp bounded(head, sections, bound) do
    {body, cut} =
      Enum.reduce_while(sections, {head, false}, fn section, {acc, _cut} ->
        if byte_size(acc) + byte_size(section) > bound and acc != head,
          do: {:halt, {acc, true}},
          else: {:cont, {acc <> section, false}}
      end)

    if cut,
      do:
        body <>
          "*The session goes on past this file's bound; every turn is in its own file beside it.*\n",
      else: body
  end

  defp turn_file(s, ref, messages) do
    private = private?(s)
    sealed = Enum.any?(messages, &(Map.get(&1, :sealed) == true))

    front(
      record: "turn",
      session: s.key,
      turn: ref,
      kind: s.kind,
      private: private,
      sealed: sealed
    ) <>
      "# Turn `#{ref}` of #{String.downcase(kind(s.kind))} session `#{s.key}`\n\n" <>
      if(private,
        do: locked([messages]),
        else: turn_body(messages)
      )
  end

  defp turn_section([%{turn_ref: ref} = first | _] = messages),
    do: "## Turn `#{ref}`, #{iso(first.sent_at)}\n\n" <> turn_body(messages)

  defp turn_body(messages), do: Enum.map_join(messages, "", &message/1)

  defp message(m) do
    refusal = if Map.get(m, :refusal) == true, do: ", a refusal", else: ""
    model = if is_binary(Map.get(m, :model)), do: " (#{m.model})", else: ""
    words = if Map.get(m, :sealed) == true, do: @sealed, else: m.content || ""

    "**#{m.role}**#{model}, #{iso(m.sent_at)}#{refusal}\n\n" <> quoted(words) <> "\n\n"
  end

  # Existence and counts only (spec §6.3), as the day's copy says it.
  defp locked(turns) do
    messages = Enum.sum(Enum.map(turns, &length/1))

    "Private: a solo session the dyad contract keeps to the resident until she shares it " <>
      "(spec §6.3). Its words are not rendered here: #{count(length(turns), "turn")}, " <>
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

  defp commit(resident_id, files, legacy, message) do
    repo = {:resident, resident_id}

    with {:ok, head} <- Repos.snapshot(repo) do
      changes =
        for(
          {path, content} <- files,
          Repos.at(repo, head, path) != content,
          do: {:put, path, content, :any}
        ) ++
          for(old <- legacy, Repos.at(repo, head, old) != nil, do: {:delete, old, :any})

      case Repos.write(repo, changes, message, Repos.platform()) do
        {:ok, _} -> :ok
        failed -> failed
      end
    end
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
