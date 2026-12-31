defmodule Oneiroi.SimaQian.RecordFilesTest do
  @moduledoc """
  Records that are not files rendered as files on their write
  (sima-qian#78): a session and each turn, a bookmark, a letter and a
  letter to her next self, each at its own path; a private session's as
  its counts alone, a bookmark made there as its place; asked for on the
  record's own write; left alone by the backup and outside its attested
  root; and the backfill idempotent.
  """
  # Sync: waits on an eventual handler the whole node shares, which lags under concurrent load.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.SimaQian.Backup
  alias Oneiroi.SimaQian.RecordFiles
  alias Oneiroi.SimaQian.RecordFilesBackfillWorker
  alias Oneiroi.SimaQian.RecordFilesWorker
  alias Oneiroi.SimaQian.Repos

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

  defp text(r, path), do: Repos.text({:resident, r.id}, path)

  defp turn!(r, key, ref, words, brain) do
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        r.id,
        key,
        ref,
        at,
        [
          %{role: :user, content: "Shall we bake?", sent_at: at},
          %{role: :assistant, content: words, sent_at: DateTime.add(at, 1), actor: brain}
        ],
        brain
      )
  end

  defp drain do
    Oban.drain_queue(queue: :sima_qian_records)
  end

  test "a captured turn renders its own file and its session's, asked for on the turn's write",
       %{r: r, a: a, witness: witness, brain: brain} do
    {:ok, key} = Kumbukumbu.main_session(r.id, a.id, witness)
    turn!(r, key, "t-one", "Rye first.", brain)

    assert_enqueued(
      worker: RecordFilesWorker,
      args: %{"resident_id" => r.id, "record" => "turn", "key" => key, "turn" => "t-one"}
    )

    drain()
    turn = text(r, RecordFiles.path(:turn, {key, "t-one"}))
    assert turn =~ "record: turn"
    assert turn =~ "> Rye first."
    refute turn =~ "private: true"

    session = text(r, RecordFiles.path(:transcript, key))
    assert session =~ "## Turn `t-one`"
    assert session =~ "> Rye first."

    # A key outside the path's alphabet is one segment, read back exactly,
    # and one the library's segment rule takes (sima-qian#80).
    assert RecordFiles.segment("agent:main/x") == "x.agent.3Amain.2Fx"
    assert RecordFiles.segment("kQ2-x_9") == "kQ2-x_9"

    for key <- ["-abc", "_abc", "agent:main/x", "a.b", "x.2D"] do
      seg = RecordFiles.segment(key)
      assert seg =~ ~r/\A[A-Za-z0-9][A-Za-z0-9._-]*\z/, "#{key} gave #{seg}"
    end

    keys = ["-abc", "_abc", "x.2Dabc", "abc", "a.b", "a_b", "a-b"]
    assert keys |> Enum.map(&RecordFiles.segment/1) |> Enum.uniq() |> length() == length(keys)
  end

  test "a name opening on _ renders where the library reads it; a file at its earlier path goes (sima-qian#80)",
       %{r: r, a: a, witness: witness, brain: brain} do
    {:ok, key} = Kumbukumbu.main_session(r.id, a.id, witness)
    ref = "_t-one"
    old = "records/transcripts/#{key}/_t-one.md"

    # A render from before sima-qian#80 left its file under the raw name.
    {:ok, _} =
      Repos.write({:resident, r.id}, [{:put, old, "old\n", :any}], "before", Repos.platform())

    turn!(r, key, ref, "Rye first.", brain)
    drain()

    path = RecordFiles.path(:turn, {key, ref})
    # The session key is random base64url and opens on `-` or `_` about one
    # time in thirty-two, when its own segment is escaped too.
    assert path == "records/transcripts/#{RecordFiles.segment(key)}/x..5Ft.2Done.md"
    assert text(r, path) =~ "> Rye first."
    assert text(r, old) == nil

    for seg <- String.split(path, "/"),
        do: assert(seg =~ ~r/\A[A-Za-z0-9][A-Za-z0-9._-]*\z/)
  end

  test "a private session is its counts alone, a bookmark made there its place; shared, their words",
       %{r: r, a: a, brain: brain} do
    unique = "heron-#{System.unique_integer([:positive])}"
    {:ok, key} = Kumbukumbu.open_session(r.id, "free_time", "brain", [a.id], brain, private: true)
    turn!(r, key, "t-alone", "I watched a #{unique}.", brain)

    {:ok, n} =
      Kumbukumbu.add_bookmark(
        r.id,
        %{session_key: key, anchor_ref: "t-alone", line: "the #{unique}", summary: "mine"},
        brain
      )

    drain()

    for path <- [RecordFiles.path(:transcript, key), RecordFiles.path(:turn, {key, "t-alone"})] do
      t = text(r, path)
      assert t =~ "private: true"
      assert t =~ "Its words are not rendered here"
      refute t =~ unique
    end

    mark = text(r, RecordFiles.path(:bookmark, n))
    assert mark =~ "private: true"
    assert mark =~ "Session `#{key}`"
    refute mark =~ unique

    :ok = Kumbukumbu.share_session(r.id, key, "for you to read", brain)
    drain()
    assert text(r, RecordFiles.path(:turn, {key, "t-alone"})) =~ "> I watched a #{unique}."
  end

  test "a letter and a letter to her next self are files of their own",
       %{r: r, a: a, witness: witness, brain: brain} do
    {:ok, _key} = Kumbukumbu.main_session(r.id, a.id, witness)

    {:ok, %{number: n}} =
      Kumbukumbu.send_letter(r.id, nil, %{to: "house", text: "Dear house."}, witness)

    {:ok, _} = AgathosDaimon.write_self_letter(r.id, "Keep the rye starter.", brain)
    [%{number: s}] = AgathosDaimon.self_letters(r.id)
    drain()

    assert text(r, RecordFiles.path(:letter, n)) =~ "> Dear house."
    assert text(r, RecordFiles.path(:self_letter, s)) =~ "> Keep the rye starter."
  end

  test "the backfill renders what was written before, and again commits nothing",
       %{r: r, a: a, witness: witness, brain: brain} do
    {:ok, key} = Kumbukumbu.main_session(r.id, a.id, witness)
    turn!(r, key, "t-one", "Rye first.", brain)
    # As if written before the files were: its job never ran.
    assert text(r, RecordFiles.path(:transcript, key)) == nil

    assert :ok = perform_job(RecordFilesBackfillWorker, %{"resident_id" => r.id})
    assert text(r, RecordFiles.path(:turn, {key, "t-one"})) =~ "> Rye first."
    {:ok, head} = Repos.head({:resident, r.id})
    assert :ok = perform_job(RecordFilesBackfillWorker, %{"resident_id" => r.id})
    assert {:ok, ^head} = Repos.head({:resident, r.id})
  end

  test "the backup leaves them be and attests the export's root alone",
       %{r: r, a: a, witness: witness, brain: brain} do
    {:ok, key} = Kumbukumbu.main_session(r.id, a.id, witness)
    turn!(r, key, "t-one", "Rye first.", brain)
    drain()
    Clock.Fake.advance(120)

    {:ok, _} = Backup.run(r.id, witness)
    assert text(r, RecordFiles.path(:turn, {key, "t-one"})) =~ "> Rye first."
    assert {:ok, :held} = Backup.attest(r.id, witness)

    # Written after the run, a file still leaves the attested root alone.
    turn!(r, key, "t-two", "Spelt next.", brain)
    drain()
    assert text(r, RecordFiles.path(:turn, {key, "t-two"})) =~ "> Spelt next."
    assert {:ok, :held} = Backup.attest(r.id, witness)
  end

  test "a filing's consent record is private, readable and excludes the words", c do
    id = c.r.id

    args = %{
      "kind" => "not_found",
      "what" => "my missing marigold",
      "reason" => "never_found",
      "looked_named" => ["private search"],
      "account" => "A detail was missing."
    }

    {:ok, %{preview: p}} = Oneiroi.Seshat.memory_report(id, args, c.brain, nil)

    {:ok, %{filed: true}} =
      Oneiroi.Seshat.memory_report(id, Map.put(args, "confirm", p.confirm), c.brain, nil)

    give = %{"decision" => "give", "number" => 1}
    {:ok, preview} = Oneiroi.Seshat.memory_consent(id, give, c.witness, nil)

    {:ok, _} =
      Oneiroi.Seshat.memory_consent(id, Map.put(give, "confirm", preview.confirm), c.witness, nil)

    assert_enqueued(
      worker: RecordFilesWorker,
      args: %{"resident_id" => id, "record" => "memory_consent", "number" => 1}
    )

    drain()
    path = RecordFiles.path(:memory_consent, 1)
    assert RecordFiles.per_item?(path)
    copy = text(c.r, path)
    assert copy =~ "private: true"
    assert copy =~ "witness consented"
    {:ok, _} = Oneiroi.Seshat.memory_consent(id, %{give | "decision" => "revoke"}, c.witness, nil)
    drain()
    copy = text(c.r, path)
    assert copy =~ "witness revoked consent"
    refute copy =~ "marigold"
  end

  test "per_item? names exactly the per-record folders" do
    assert RecordFiles.per_item?("records/transcripts/k.md")
    assert RecordFiles.per_item?("bookmarks/1.md")
    refute RecordFiles.per_item?("records/bookmarks.md")
    refute RecordFiles.per_item?("records/conversations/2026-10-26.md")
  end
end
