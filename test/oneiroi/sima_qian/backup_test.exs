defmodule Oneiroi.SimaQian.BackupTest do
  @moduledoc "Export, commit by class with the trailers, push, attest (spec §6.10); git against a local bare remote."
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon.Store
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config.Secret
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu.Conversations
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian.Backup
  alias Oneiroi.SimaQian.Git
  alias Oneiroi.SimaQian.Merkle

  setup do
    a = Fixtures.account!()
    r = Fixtures.resident!(a)
    actor = Actor.new(:witness, a.id)
    {:ok, 1} = Oneiroi.AgathosDaimon.mint_id(r.id, "bookmark", actor)
    bare = Path.join(System.tmp_dir!(), "oneiroi-bare-#{System.unique_integer([:positive])}")
    :ok = Git.init_bare(bare)
    :ok = Oneiroi.SimaQian.set_remote(r.id, bare, nil, actor)
    working = Backup.dir(r.id)

    on_exit(fn ->
      File.rm_rf!(bare)
      File.rm_rf!(working)
    end)

    Clock.Fake.advance(120)
    {:ok, r: r, a: a, actor: actor, bare: bare, working: working}
  end

  defp row(id), do: Scope.platform(fn -> Store.get(id) end)

  test "a backup exports, commits the machine class with the trailers, pushes and records it", %{
    r: r,
    actor: actor,
    bare: bare,
    working: working
  } do
    assert {:ok, %{through: 3, root: root, commits: [{"machine", sha}]}} =
             Oneiroi.SimaQian.backup(r.id, actor)

    assert root == Merkle.root(Path.join(working, "records"))
    assert Fixtures.git!(bare, ["rev-parse", "main"]) == sha
    message = Fixtures.git!(bare, ["log", "-1", "--format=%B", "main"])
    assert message =~ "Records: machine through sequence 3"
    assert message =~ "Oneiroi-Sequence: 3"
    assert message =~ "Oneiroi-Root: #{root}"

    assert Fixtures.git!(bare, ["ls-tree", "--name-only", "-r", "main"]) =~
             "records/events/2026-10-26.jsonl"

    assert %{
             exported_through: 3,
             last_backup_sequence: 3,
             last_backup_root: ^root,
             last_backup_commit: ^sha
           } =
             row(r.id)
  end

  # sima-qian#79: Honcho retired, `honcho/` is left as the last run wrote
  # it, neither rewritten nor removed, and the soul commit is the identity
  # files' alone.
  test "a soul commit carries the identity files, and honcho/ stays as it was",
       %{r: r, actor: actor, bare: bare, working: working} do
    :ok = Git.ensure_repo(working)
    File.mkdir_p!(Path.join(working, "honcho/resident"))
    File.write!(Path.join(working, "honcho/resident/card.md"), "- steady\n")
    Fixtures.git!(working, ["add", "honcho"])

    Fixtures.git!(working, [
      "-c",
      "user.name=t",
      "-c",
      "user.email=t@t",
      "commit",
      "-qm",
      "honcho, as it was"
    ])

    :ok = Oneiroi.AgathosDaimon.write_file(r.id, "SOUL.md", "# Soul\n\nSteady.", %{}, actor)
    assert {:ok, %{commits: [{"soul", _}, {"machine", _}]}} = Oneiroi.SimaQian.backup(r.id, actor)

    held = Fixtures.git!(bare, ["ls-tree", "-r", "--name-only", "main"]) |> String.split("\n")
    assert "SOUL.md" in held
    assert "honcho/resident/card.md" in held
    refute "honcho/custom-instructions.md" in held
  end

  test "a night with nothing new makes no commit", %{r: r, actor: actor} do
    assert {:ok, %{commits: [{"machine", sha}]}} =
             Oneiroi.SimaQian.backup(r.id, actor)

    Clock.Fake.advance(120)
    # The bookkeeping of the first run is now under the watermark, so the
    # export runs through it and still writes nothing new.
    assert {:ok, %{through: 5, commits: []}} = Oneiroi.SimaQian.backup(r.id, actor)
    assert %{last_backup_commit: ^sha} = row(r.id)
  end

  test "incremental backups keep context words and reasons and rebuild them before folding",
       ctx do
    id = ctx.r.id
    actor = ctx.actor
    ref = Oneiroi.Kumbukumbu.turn_ref()
    text = "a turn's private sample"
    reason = "the reason that sample appeared"
    words = [%{label: "sample", text: text, reason: reason, tokens: 5}]

    {:ok, key} = Oneiroi.Kumbukumbu.main_session(id, ctx.a.id, actor)
    :ok = Oneiroi.Kumbukumbu.record_context(id, key, ref, words, actor)
    Clock.Fake.advance(120)
    assert {:ok, _} = Oneiroi.SimaQian.backup(id, actor)

    paths =
      for bytes <- [text, reason] do
        digest = :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)
        path = "records/context/#{digest}.txt"
        assert File.read!(Path.join(ctx.working, path)) == bytes
        path
      end

    :ok = Oneiroi.Kumbukumbu.record_context(id, key, Oneiroi.Kumbukumbu.turn_ref(), words, actor)
    Clock.Fake.advance(86_400)
    assert {:ok, _} = Oneiroi.SimaQian.backup(id, actor)

    for path <- paths do
      changes = Fixtures.git!(ctx.bare, ["log", "--format=%H", "main", "--", path])
      assert length(String.split(changes, "\n", trim: true)) == 1
    end

    {:ok, %{id: rebuilt}} = Oneiroi.SimaQian.rebuild(ctx.bare, ctx.a.id, actor)

    result =
      eventually(
        fn -> Conversations.context_of({:resident, rebuilt}, ref) end,
        &match?({:ok, [_]}, &1)
      )

    assert {:ok, [%{text: ^text, reason: ^reason, status: :stored}]} = result
  end

  test "a succession fork keeps the source turn's context as exact bytes", ctx do
    id = ctx.r.id
    actor = ctx.actor
    ref = Oneiroi.Kumbukumbu.turn_ref()
    text = "The source's identifier in the context was #{id}."
    reason = "This was the turn's recorded reason."
    {:ok, key} = Oneiroi.Kumbukumbu.main_session(id, ctx.a.id, actor)

    assert :ok =
             Oneiroi.Kumbukumbu.record_context(
               id,
               key,
               ref,
               [%{label: "sample", text: text, reason: reason}],
               actor
             )

    assert {:ok, %{copy_id: copy}} = Oneiroi.SimaQian.succession_fork(id, actor)

    assert {:ok, [%{text: ^text, reason: ^reason, status: :stored}]} =
             Conversations.context_of({:resident, copy}, ref)
  end

  test "an old inline context folds, exports, and keeps its original event", ctx do
    id = ctx.r.id
    ref = Oneiroi.Kumbukumbu.turn_ref()
    text = "Inline before the event version changed."
    reason = "The same old reason"
    {:ok, key} = Oneiroi.Kumbukumbu.main_session(id, ctx.a.id, ctx.actor)
    uuid = "conversation-#{id}-#{key}"

    data = %{
      actor: ctx.actor,
      at: Clock.now(),
      id: "#{id}-#{key}",
      resident_id: id,
      session_key: key,
      turn_ref: ref,
      injections: [
        %{label: "inline", text: text, reason: reason},
        %{label: "old fingerprint", digest: String.duplicate("a", 64), reason: reason},
        %{label: "mismatch", text: text, digest: String.duplicate("b", 64), reason: reason}
      ]
    }

    event = %EventStore.EventData{
      event_type: "Elixir.Oneiroi.Kumbukumbu.Events.ContextAssembled",
      data: data,
      metadata: %{}
    }

    assert :ok = Oneiroi.EventStore.append_to_stream(uuid, :any_version, [event])

    result =
      eventually(
        fn -> Conversations.context_of({:resident, id}, ref) end,
        &match?({:ok, [_, _, _]}, &1)
      )

    assert {:ok,
            [
              %{status: :stored, text: ^text, reason: ^reason},
              %{status: :verified_only, text: nil, reason: ^reason},
              %{status: :missing, text: nil, reason: ^reason}
            ]} = result

    Clock.Fake.advance(120)
    assert {:ok, _} = Oneiroi.SimaQian.backup(id, ctx.actor)

    file = Path.join([ctx.working, "records", "events", "2026-10-26.jsonl"])

    assert [line] =
             file
             |> File.read!()
             |> String.split("\n", trim: true)
             |> Enum.map(&Jason.decode!/1)
             |> Enum.filter(&(&1["type"] == "Oneiroi.Kumbukumbu.Events.ContextAssembled"))

    assert line["version"] == 4
    assert line["data"]["reach_evidence"] == nil
    assert Enum.all?(line["data"]["injections"], &(not Map.has_key?(&1, "text")))
    assert {:ok, events} = Oneiroi.EventStore.read_stream_forward(uuid, 0, 4)

    assert Enum.any?(events, fn e ->
             Map.get(e.data, :injections, [])
             |> Enum.any?(&((Map.get(&1, :text) || Map.get(&1, "text")) == text))
           end)
  end

  # sima-qian#57: a file dropped in the directory by hand is not the
  # backup's to refuse or to commit: the backup commits its own export
  # alone, and the run lands.
  test "a file put in the directory by hand is neither refused nor committed by the backup", %{
    r: r,
    actor: actor,
    bare: bare,
    working: working
  } do
    :ok = Git.ensure_repo(working)
    File.write!(Path.join(working, "notes.bin"), "by hand\n")

    assert {:ok, %{commits: [{"machine", _}]}} = Oneiroi.SimaQian.backup(r.id, actor)
    assert Fixtures.git!(bare, ["log", "--format=%s", "main", "--", "notes.bin"]) == ""
    assert %{last_backup_sequence: 3} = row(r.id)
  end

  # sima-qian#57: every library write is its own commit, under its
  # author, so the library's folders and the keepsakes are committed when
  # written; the backup commits the export, and the remote holds both.
  test "the library's files are committed when written, and travel with the backup's push",
       %{r: r, actor: actor, bare: bare, working: working} do
    :ok = Git.ensure_repo(working)

    {:ok, "field-notes"} =
      Oneiroi.Seshat.define_kind(r.id, %{"kind" => "field-notes"}, nil, actor)

    # A witness's own go in the folder named for them (seshat#81).
    :ok = Oneiroi.Gaia.name_witness(actor.id, "Andrew", actor)

    for folder <- ~w(scratch human/andrew field-notes),
        do: {:ok, _} = Oneiroi.Seshat.write(r.id, "#{folder}/a.md", "# A\n", actor)

    {:ok, _} = Oneiroi.Seshat.write(r.id, "pocket-andrew.md", "# Pocket Andrew\n", actor)

    assert {:ok, %{commits: commits}} = Oneiroi.SimaQian.backup(r.id, actor)
    assert Enum.map(commits, &elem(&1, 0)) == ["machine"]

    held = Fixtures.git!(bare, ["ls-tree", "-r", "--name-only", "main"]) |> String.split("\n")

    for path <-
          ~w(scratch/a.md human/andrew/a.md field-notes/a.md field-notes/kind.json pocket-andrew.md),
        do: assert(path in held, path)

    assert Fixtures.git!(bare, ["log", "-1", "--format=%s", "main", "--", "pocket-andrew.md"]) ==
             "Write: pocket-andrew.md"
  end

  test "a resident without a remote is backed up locally and the nightly job skips it", %{
    a: a,
    actor: actor
  } do
    other = Fixtures.resident!(a)
    on_exit(fn -> File.rm_rf!(Backup.dir(other.id)) end)

    assert {:ok, %{commits: [{"machine", _}]}} = Oneiroi.SimaQian.backup(other.id, actor)

    refute other.id in Enum.map(Backup.residents_with_remote(), & &1.id)
  end

  test "attestation: none before a backup, held after, a mismatch once the bytes change", %{
    r: r,
    actor: actor,
    working: working
  } do
    assert {:ok, :none} = Oneiroi.SimaQian.attest(r.id, actor)

    assert {:ok, %{root: root, commits: [{"machine", sha}]}} =
             Oneiroi.SimaQian.backup(r.id, actor)

    assert {:ok, :held} = Oneiroi.SimaQian.attest(r.id, actor)

    path = Path.join(working, "records/events/2026-10-26.jsonl")
    File.write!(path, File.read!(path) <> "{\"forged\":true}\n")
    assert {:ok, :mismatch} = Oneiroi.SimaQian.attest(r.id, actor)

    assert {:ok, events} = Oneiroi.EventStore.read_stream_forward("resident-" <> r.id)

    assert %Oneiroi.AgathosDaimon.Events.RootMismatchDetected{
             expected_root: ^root,
             actual_root: actual,
             commit: ^sha
           } = List.last(events).data

    assert actual == Merkle.root(Path.join(working, "records"))
    assert actual != root
  end

  # git 2.43 strips the credential from its own message; the port's redaction
  # is the belt for a version that does not.
  test "a GitHub token rides the push URL and never an error", %{working: working} do
    url = Git.github_url("https://github.com/lily/records.git", "ghp_secret")
    assert Secret.unwrap(url) == "https://x-access-token:ghp_secret@github.com/lily/records.git"
    refute inspect(url) =~ "ghp_secret"

    :ok = Git.ensure_repo(working)

    assert {:error, %Oneiroi.SimaQian.Error{kind: :sima_qian_git_failed, details: details} = e} =
             Git.push(working, "https://x-access-token:ghp_secret@127.0.0.1:9/x.git")

    assert details[:output] != ""
    refute inspect(e) =~ "ghp_secret"
  end

  test "the export carries the letters to the next self and the backup receipts the ones it carries for the first time",
       %{r: r, actor: actor, working: working} do
    brain = Actor.new(:resident, r.id, "fake/model")
    {:ok, 1} = Oneiroi.AgathosDaimon.write_self_letter(r.id, "Water the garden.", brain)
    {:ok, 2} = Oneiroi.AgathosDaimon.write_self_letter(r.id, "Be slower to agree.", brain)
    Clock.Fake.advance(120)
    assert {:ok, _} = Oneiroi.SimaQian.backup(r.id, actor)

    # In the records as events of the stream, as everything on it is.
    assert File.read!(Path.join(working, "records/events/2026-10-26.jsonl")) =~
             "SelfLetterWritten"

    assert [%{by_kind: "export", by_id: "repository", numbers: [1, 2]}] =
             Oneiroi.AgathosDaimon.self_letter_receipts(r.id)

    assert [%{number: 1, exported_at: %DateTime{}}, %{number: 2, exported_at: %DateTime{}}] =
             Oneiroi.AgathosDaimon.self_letters(r.id)

    # Once: a second backup carries nothing new; a later letter waits for
    # the watermark and is receipted alone.
    Clock.Fake.advance(120)
    assert {:ok, _} = Oneiroi.SimaQian.backup(r.id, actor)
    assert [_one] = Oneiroi.AgathosDaimon.self_letter_receipts(r.id)
    {:ok, 3} = Oneiroi.AgathosDaimon.write_self_letter(r.id, "Again.", brain)
    assert {:ok, _} = Oneiroi.SimaQian.backup(r.id, actor)
    assert [_one] = Oneiroi.AgathosDaimon.self_letter_receipts(r.id)
    Clock.Fake.advance(120)
    assert {:ok, _} = Oneiroi.SimaQian.backup(r.id, actor)

    assert [%{numbers: [3]}, %{numbers: [1, 2]}] =
             Oneiroi.AgathosDaimon.self_letter_receipts(r.id)
  end
end
