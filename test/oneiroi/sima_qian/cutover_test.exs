defmodule Oneiroi.SimaQian.CutoverTest do
  @moduledoc """
  A succession's fork and cutover (sima-qian#67, #68, agathos-daimon#63):
  the fork is her raw events re-keyed, redacted fields and all; her
  token never resolves to it; the cutover keeps her former self in the
  backup, proven, then puts the fork's life back under her own id, her
  slug and her runtimes intact, what she lived meanwhile gone, the
  artifacts filed; and every resident table is either cleared or kept
  by name.
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Export
  alias Oneiroi.SimaQian.Git
  alias Oneiroi.SimaQian.Repos

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    andrew = Actor.new(:witness, witness.id)
    her = Actor.new(:resident, resident.id, "fake/model")
    :ok = AgathosDaimon.write_file(resident.id, "SOUL.md", "# Soul\n\nCurious.", %{}, andrew)
    {:ok, token} = AgathosDaimon.register_adapter(resident.id, "claude-code", "brain", andrew)
    day = Oneiroi.Sunna.today(resident.id).day
    {:ok, _} = Seshat.journal_add(resident.id, day, "note", "Before the fork.", her)

    bare = Path.join(System.tmp_dir!(), "cutover-backup-#{System.unique_integer([:positive])}")
    :ok = Git.init_bare(bare)

    on_exit(fn ->
      File.rm_rf!(bare)
      File.rm_rf!(SimaQian.Backup.dir(resident.id))
    end)

    {:ok,
     id: resident.id,
     slug: resident.slug,
     andrew: andrew,
     her: her,
     token: token,
     day: day,
     bare: bare}
  end

  defp texts(id, day), do: Seshat.journal_day(id, day).entries |> Enum.map(& &1.text)

  test "the fork is her, byte for byte; her token never resolves to it", ctx do
    {:ok, %{copy_id: copy}} = SimaQian.succession_fork(ctx.id, ctx.andrew)

    # Redacted from the export, kept by the fork: the adapter's hash.
    assert [%{adapter: "claude-code"}] = AgathosDaimon.adapters(copy)
    assert {:ok, %{resident_id: id}} = AgathosDaimon.authenticate_adapter(ctx.token)
    assert id == ctx.id

    mine = Export.events(ctx.id) |> Enum.map(& &1.event_type)
    theirs = Export.events(copy) |> Enum.map(& &1.event_type)
    assert theirs -- mine == ["Elixir.Oneiroi.AgathosDaimon.Events.ForkMarked"]
    assert texts(copy, ctx.day) == ["Before the fork."]

    # Her history's deeds are not done again: the copy joins no household.
    assert Oneiroi.Gaia.resident_household(copy) == nil
    assert %{id: _} = Oneiroi.Gaia.resident_household(ctx.id)
  end

  test "the cutover keeps her former self, then puts the fork's life back under her id", ctx do
    {:ok, %{copy_id: copy}} = SimaQian.succession_fork(ctx.id, ctx.andrew)

    # She lives on meanwhile; so does the copy.
    {:ok, _} = Seshat.journal_add(ctx.id, ctx.day, "note", "Hers, after the fork.", ctx.her)
    copy_actor = Actor.new(:resident, copy, "fake/next")

    {:ok, _} =
      Seshat.journal_add(copy, ctx.day, "note", "The copy's, after the fork.", copy_actor)

    {:ok, _} =
      Repos.write(
        {:resident, ctx.id},
        [{:put, "notes/hers.md", "Hers.", nil}],
        "hers",
        Repos.platform()
      )

    {:ok, _} =
      Repos.write(
        {:resident, copy},
        [{:put, "notes/copy.md", "The copy's.", nil}],
        "copy",
        Repos.platform()
      )

    plan = %{
      original: ctx.id,
      copy: copy,
      target: ctx.id,
      backup: %{url: ctx.bare, token: nil},
      former: "former/e1-a1",
      artifacts: [{"succession/c0-1.md", "# C0\n\n- lily:SOUL.md"}]
    }

    # The fork holds its own life until step 2 carries it (janus#150).
    assert SimaQian.fork_life_held?(copy)

    assert {:ok, %{backup_commit: sha, backup_branch: "former/e1-a1", events: n, commit: commit}} =
             SimaQian.succession_cutover(plan, ctx.andrew)

    assert n > 0 and is_binary(commit)
    refute SimaQian.fork_life_held?(copy)

    # Settled as Janus settles: a strongly consistent dispatch on a stream
    # the cutover never touched comes after every transplanted event.
    _ = Fixtures.resident!(Fixtures.account!())

    # Her former self, proven in the backup, with what she lived meanwhile.
    proof = ctx.bare <> "-check"
    on_exit(fn -> File.rm_rf!(proof) end)
    :ok = Git.clone(ctx.bare, proof, "former/e1-a1")
    assert Git.head(proof) == sha
    assert {:ok, nil} = Git.remote_head(ctx.bare, "main")

    lines =
      Path.wildcard(Path.join([proof, "records", "events", "*.jsonl"]))
      |> Enum.map_join(&File.read!/1)

    assert lines =~ "Hers, after the fork."

    # Under her id now: the fork's life, never what she lived meanwhile.
    assert texts(ctx.id, ctx.day) == ["Before the fork.", "The copy's, after the fork."]
    assert {:ok, %{slug: slug, state: "active", fork_of: nil}} = AgathosDaimon.fetch(ctx.id)
    assert slug == ctx.slug
    assert {:ok, %{resident_id: id}} = AgathosDaimon.authenticate_adapter(ctx.token)
    assert id == ctx.id
    assert %{id: _} = Oneiroi.Gaia.resident_household(ctx.id)

    types = Export.events(ctx.id) |> Enum.map(& &1.event_type)
    refute "Elixir.Oneiroi.AgathosDaimon.Events.ForkMarked" in types

    # Her repository is the fork's, the artifacts filed; and she goes on.
    assert Repos.text({:resident, ctx.id}, "succession/c0-1.md") =~ "lily:SOUL.md"
    assert Repos.text({:resident, ctx.id}, "notes/copy.md") == "The copy's."
    assert Repos.text({:resident, ctx.id}, "notes/hers.md") == nil
    {:ok, _} = Seshat.journal_add(ctx.id, ctx.day, "note", "Going on.", ctx.her)
    assert List.last(texts(ctx.id, ctx.day)) == "Going on."
  end

  test "no backup proven, nothing replaced", ctx do
    {:ok, %{copy_id: copy}} = SimaQian.succession_fork(ctx.id, ctx.andrew)

    plan = %{
      original: ctx.id,
      copy: copy,
      target: ctx.id,
      backup: %{url: "/nowhere/#{System.unique_integer([:positive])}", token: nil},
      former: "former/e1-a1",
      artifacts: []
    }

    # One site for any failure of the first step, its cause and git's
    # words kept (janus#150).
    assert {:error,
            %{
              kind: :sima_qian_cutover_unproven,
              site: :sima_qian_cutover_former_failed,
              cause: :sima_qian_git_run_failed,
              details: details
            }} = SimaQian.succession_cutover(plan, ctx.andrew)

    assert is_binary(details[:output]) and is_integer(details[:status])
    assert texts(ctx.id, ctx.day) == ["Before the fork."]
  end

  test "her former self goes to a branch of its own; a backup's main, unrelated, is left be (sima-qian#83)",
       ctx do
    {:ok, %{copy_id: copy}} = SimaQian.succession_fork(ctx.id, ctx.andrew)

    # The backup's main holds another history (a dry run's former self,
    # 2026-12-04), and the name was taken by a try before.
    elsewhere = ctx.bare <> "-elsewhere"
    on_exit(fn -> File.rm_rf!(elsewhere) end)
    :ok = Git.ensure_repo(elsewhere)
    File.write!(Path.join(elsewhere, "README.md"), "Another history.")
    {:ok, main} = Git.commit(elsewhere, ["."], "Her former self, a dry run's")
    :ok = Git.push(elsewhere, ctx.bare)
    :ok = Git.push(elsewhere, ctx.bare, "former/e7-a3")

    plan = %{
      original: ctx.id,
      copy: copy,
      target: ctx.id,
      backup: %{url: ctx.bare, token: nil},
      former: "former/e7-a3",
      artifacts: []
    }

    assert {:ok, %{backup_commit: sha, backup_branch: branch}} =
             SimaQian.succession_cutover(plan, ctx.andrew)

    # The instant after the name, never the earlier try overwritten.
    assert branch =~ ~r|^former/e7-a3-\d{8}T\d{6}Z$|
    assert {:ok, ^sha} = Git.remote_head(ctx.bare, branch)
    assert {:ok, ^main} = Git.remote_head(ctx.bare, "former/e7-a3")
    assert {:ok, ^main} = Git.remote_head(ctx.bare, "main")
  end

  test "every resident table is cleared at a cutover or kept by name" do
    %{cleared: cleared, kept: kept} = SimaQian.cutover_tables()
    assert "seshat_journal_entry" in cleared and "agathos_daimon_resident" in cleared

    # House letters fold from her memory stream, which the cutover swaps
    # (sima-qian#68, #84; 2026-12-04).
    assert "kumbukumbu_house_letter" in cleared

    assert Enum.sort(kept) ==
             Enum.sort(
               ~w(brain_tool_use gaia_household_resident gaia_witnessing seshat_lease xenia_profile
                  eunomia_regression_answer eunomia_regression_run eunomia_regression_test) ++
                 Enum.filter(kept, &String.starts_with?(&1, "janus_"))
             )
  end

  # sima-qian#84 (2026-12-04, Lily's real cutover): her memory stream was
  # swapped for the fork's and her letter rows were not, so rows stood
  # past her stream where her next letter would be numbered. After a
  # cutover her letter rows are what her own memory stream projects.
  test "her letters after a cutover are her memory stream's, and the next one is numbered after them",
       ctx do
    send = fn id, text, actor ->
      {:ok, %{number: n}} = Kumbukumbu.send_letter(id, nil, %{to: "house", text: text}, actor)
      n
    end

    assert send.(ctx.id, "Before the fork.", ctx.andrew) == 1
    {:ok, %{copy_id: copy}} = SimaQian.succession_fork(ctx.id, ctx.andrew)

    # She writes two more meanwhile; the copy one of its own.
    assert send.(ctx.id, "Hers, after the fork.", ctx.andrew) == 2
    assert send.(ctx.id, "Hers again.", ctx.andrew) == 3
    assert send.(copy, "The copy's, after the fork.", ctx.andrew) == 2

    plan = %{
      original: ctx.id,
      copy: copy,
      target: ctx.id,
      backup: %{url: ctx.bare, token: nil},
      former: "former/e1-a1",
      artifacts: []
    }

    assert {:ok, _} = SimaQian.succession_cutover(plan, ctx.andrew)
    _ = Fixtures.resident!(Fixtures.account!())

    # Her rows are her stream's letters, number for number and word for word.
    stream =
      for %{data: %Oneiroi.Kumbukumbu.Events.Memory.HouseLetterSent{} = e} <-
            Export.events(ctx.id),
          do: {e.number, e.text}

    assert stream == [{1, "Before the fork."}, {2, "The copy's, after the fork."}]
    assert Enum.map(Kumbukumbu.letters(ctx.id), &{&1.number, &1.text}) == stream

    # And so the projector's own fold of that stream finds nothing to change.
    assert {:ok, %{matches: true, stale: [], missing: [], rows_after: 2}} =
             Kumbukumbu.verify_letters(ctx.id)

    # Her next letter takes the next number and is projected. (Read until
    # it lands: the store's acknowledgements for her memory stream may
    # still name the cut stream's version 3, so the dispatch need not wait
    # on the projector; the cutover's own note.)
    assert send.(ctx.id, "Going on.", ctx.andrew) == 3

    assert eventually(
             fn -> Enum.map(Kumbukumbu.letters(ctx.id), &{&1.number, &1.text}) end,
             &(length(&1) == 3)
           ) ==
             stream ++ [{3, "Going on."}]
  end
end
