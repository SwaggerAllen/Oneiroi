defmodule Oneiroi.SimaQian.RecordFilesBatchTest do
  @moduledoc """
  A session's record files are rendered a batch of messages at a time
  (sima-qian#95): one turn's job reads at most a batch a query and stops
  at the session file's bound, and the bytes are the ones the whole
  session in hand rendered (`Before`, the rendering as it was).
  """
  # Sync: settings changed for the test, and the turn's job waits on an eventual handler.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.SimaQian.Backup
  alias Oneiroi.SimaQian.RecordFiles
  alias Oneiroi.SimaQian.RecordFilesBatchTest.Before
  alias Oneiroi.SimaQian.Repos

  @event [:oneiroi, :apsu, :repo, :query]

  setup do
    a = Fixtures.account!()
    r = Fixtures.resident!(a)
    on_exit(fn -> File.rm_rf!(Backup.dir(r.id)) end)

    {:ok,
     a: a,
     r: r,
     witness: Actor.new(:witness, a.id),
     brain: Actor.new(:resident, r.id, "fake/model")}
  end

  defp turns!(r, key, n, brain) do
    for i <- 1..n do
      at = Clock.now()

      :ok =
        Kumbukumbu.capture(
          r.id,
          key,
          "t-#{i}",
          at,
          [
            %{role: :user, content: "Turn #{i}: shall we bake?", sent_at: at},
            %{
              role: :assistant,
              content: String.duplicate("Rye, then spelt. ", 40) <> "\nTurn #{i}.",
              sent_at: DateTime.add(at, 1),
              actor: brain
            }
          ],
          brain
        )

      Clock.Fake.advance(5)
    end

    :ok
  end

  # Every message row each query read, in the order read.
  defp rows_read(fun) do
    parent = self()
    id = {__MODULE__, make_ref()}

    :telemetry.attach(
      id,
      @event,
      fn _event, _measurements, meta, _config ->
        with true <- self() == parent,
             "kumbukumbu_message" <- meta[:source],
             {:ok, %{num_rows: n}} <- meta[:result],
             do: send(parent, {id, n})
      end,
      nil
    )

    try do
      result = fun.()
      {result, counted(id, [])}
    after
      :telemetry.detach(id)
    end
  end

  defp counted(id, acc) do
    receive do
      {^id, n} -> counted(id, [n | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp sorted(files), do: Enum.sort(files)

  test "a turn's job reads a batch a query and stops at the session file's bound",
       %{r: r, a: a, witness: witness, brain: brain} do
    configure(%{{:sima_qian, :record_files_batch} => 3, {:sima_qian, :record_file_bytes} => 4000})
    {:ok, key} = Kumbukumbu.main_session(r.id, a.id, witness)
    turns!(r, key, 20, brain)

    {files, reads} =
      rows_read(fn -> RecordFiles.files(r.id, "turn", %{"key" => key, "turn" => "t-20"}) end)

    # A query's page and the one row that says more remain.
    assert Enum.max(reads) <= 4,
           "a query read #{Enum.max(reads)} rows: #{inspect(reads, charlists: :as_lists)}"

    # Forty messages in the session; the file's bound holds a few turns.
    assert Enum.sum(reads) < 20,
           "read #{Enum.sum(reads)} rows: #{inspect(reads, charlists: :as_lists)}"

    assert sorted(files) ==
             sorted(Before.files(r.id, "turn", %{"key" => key, "turn" => "t-20"}))

    [{_, session} | _] = files
    assert session =~ "every turn is in its own file beside it"
  end

  test "the bytes are the whole session's rendering, cut or not, private or not, written or not",
       %{r: r, a: a, witness: witness, brain: brain} do
    configure(%{{:sima_qian, :record_files_batch} => 3})
    {:ok, key} = Kumbukumbu.main_session(r.id, a.id, witness)
    turns!(r, key, 7, brain)

    {:ok, alone} =
      Kumbukumbu.open_session(r.id, "free_time", "brain", [a.id], brain, private: true)

    turns!(r, alone, 4, brain)

    for bound <- [262_144, 4000, 100],
        k <- [key, alone],
        {record, args} <- [
          {"transcript", %{"key" => k}},
          {"turn", %{"key" => k, "turn" => "t-1"}},
          {"turn", %{"key" => k, "turn" => "t-4"}},
          {"turn", %{"key" => k, "turn" => "t-none"}}
        ] do
      configure(%{{:sima_qian, :record_file_bytes} => bound})
      expected = sorted(Before.files(r.id, record, args))
      assert sorted(RecordFiles.files(r.id, record, args)) == expected, "#{record} at #{bound}"
    end

    # Written in parts of at most two files, the files are the same.
    configure(%{{:sima_qian, :record_file_bytes} => 4000, {:sima_qian, :commit_files} => 2})
    {:ok, before} = Repos.head({:resident, r.id})
    assert :ok = RecordFiles.write(r.id, "transcript", %{"key" => key})

    for {path, content} <- Before.files(r.id, "transcript", %{"key" => key}),
        do: assert(Repos.text({:resident, r.id}, path) == content, path)

    {:ok, log} = Repos.log({:resident, r.id}, "records", 100)
    assert length(Enum.take_while(log, &(&1.sha != before))) >= 4

    # Again, nothing.
    {:ok, head} = Repos.head({:resident, r.id})
    assert :ok = RecordFiles.write(r.id, "transcript", %{"key" => key})
    assert {:ok, ^head} = Repos.head({:resident, r.id})
  end
end

defmodule Oneiroi.SimaQian.RecordFilesBatchTest.Before do
  @moduledoc "The rendering before sima-qian#95, the whole session read and held: the bytes the batches must give."
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.SimaQian.RecordFiles

  @sealed "[sealed: her answer to a letter between residents; its words are the letter's parties' alone (kumbukumbu#95)]"

  def files(resident_id, "transcript", %{"key" => key}) do
    case session(resident_id, key) do
      {s, messages} ->
        turns = Enum.chunk_by(messages, & &1.turn_ref)

        [{RecordFiles.path(:transcript, key), session_file(s, turns)}] ++
          for(
            [%{turn_ref: ref} | _] = t <- turns,
            is_binary(ref),
            do: {RecordFiles.path(:turn, {key, ref}), turn_file(s, ref, t)}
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

        [{RecordFiles.path(:transcript, key), session_file(s, turns)}] ++
          if(mine == [],
            do: [],
            else: [{RecordFiles.path(:turn, {key, ref}), turn_file(s, ref, mine)}]
          )

      nil ->
        []
    end
  end

  defp session(resident_id, key) do
    case Kumbukumbu.transcript_after({:resident, resident_id}, key, nil, 100_000) do
      {:ok, s, messages, false} -> {s, messages}
      _absent -> nil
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
        "`#{Path.rootname(RecordFiles.path(:transcript, s.key))}/<turn>.md`.\n\n"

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
