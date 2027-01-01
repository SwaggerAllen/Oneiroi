defmodule Oneiroi.Seshat.PublishedMigrationTest do
  @moduledoc """
  PUBLISHED.md's migration into its files' front matter (seshat/library#23):
  what a housemate could read by its citation before, she reads after, at
  the same commits, and nothing more; the seed from the library streams,
  then one commit a repository that marks each published file and removes
  the file; run twice, nothing changes. The in-memory provider; no network.
  """
  # the seed upserts every tenant's events, beside other tests' rows
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Library
  alias Oneiroi.Seshat.Library.PlatformMatter
  alias Oneiroi.Seshat.Library.Publications
  alias Oneiroi.Seshat.Library.PublishedMigration
  alias Oneiroi.Seshat.Store.Publication
  alias Oneiroi.Seshat.Store.Unpublication
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")

    resident = fn name ->
      slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
      {:ok, id} = AgathosDaimon.create(name, slug, witness.id, andrew)
      Fixtures.agreed!(id, witness.id)
      {:ok, chat} = Kumbukumbu.main_session(id, witness.id, andrew)
      %{id: id, slug: slug, actor: Actor.new(:resident, id), chat: chat}
    end

    lily = resident.("Lily")
    scarlett = resident.("Scarlett")
    wren = resident.("Wren")
    :ok = Gaia.name_witness(witness.id, "Andrew", andrew)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [lily, scarlett, wren], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok, andrew: andrew, lily: lily, scarlett: scarlett, wren: wren}
  end

  # A publish as the old code recorded it: the event, and its line in
  # PUBLISHED.md, no front matter.
  defp old_publish(r, path, sha, actor, note) do
    at = Clock.now()

    {:ok, _} =
      Library.router_dispatch_sited(%Commands.PublishDocument{
        actor: actor,
        at: at,
        id: r.id,
        path: path,
        commit: sha,
        note: note
      })

    line(path, sha, at, actor, note)
  end

  defp line(path, sha, at, actor, note),
    do: "- #{path} @ #{sha} · #{DateTime.to_iso8601(at)} · #{actor.kind}:#{actor.id} · #{note}"

  defp write_published!(r, lines) do
    text =
      "# PUBLISHED\n\nThe drafts public to the household (seshat#85), oldest first.\n\n" <>
        Enum.join(lines, "\n") <> "\n"

    {:ok, _} =
      SimaQian.repo_write(
        {:resident, r.id},
        [{:put, "PUBLISHED.md", text, nil}],
        "Published",
        SimaQian.repo_author(Actor.platform())
      )
  end

  defp head(r, path) do
    {:ok, [%{commit: sha} | _]} = Repos.history({:resident, r.id}, path, 1)
    sha
  end

  defp commits(r, path) do
    {:ok, h} = Repos.history({:resident, r.id}, path, 50)
    Enum.map(h, & &1.commit)
  end

  # What a housemate reads of a resident's paths: every commit of each,
  # pinned, readable or not, and what each path's unpinned citation opens.
  defp view(reader, owner, paths) do
    for path <- paths, into: %{} do
      cite = "#{owner.slug}:#{path}"

      pinned =
        for c <- commits(owner, path),
            match?({:ok, _}, Seshat.household_read_published(reader.actor, "#{cite}@#{c}")),
            into: MapSet.new(),
            do: c

      latest =
        case Seshat.household_read_published(reader.actor, cite) do
          {:ok, %{commit: c}} -> c
          _refused -> nil
        end

      {path, {pinned, latest}}
    end
  end

  # The migration's seed, as the migration runs it: the owner, which may
  # read the event store's schema, under the platform scope.
  defp seed! do
    Scope.platform(fn ->
      Repo.query!("SET LOCAL ROLE NONE")

      try do
        for statement <- Publications.seed_statements(),
            do: {:ok, _} = Repo.query(statement)
      after
        Repo.query!("SET LOCAL ROLE #{Repo.app_role()}")
      end
    end)
  end

  defp wipe_rows!(ids) do
    Scope.platform(fn ->
      Repo.delete_all(from(p in Publication, where: p.resident_id in ^ids))
      Repo.delete_all(from(u in Unpublication, where: u.resident_id in ^ids))
    end)
  end

  test "what a housemate reads before the migration she reads after, at the same commits", ctx do
    %{lily: lily, scarlett: scarlett, wren: wren, andrew: andrew} = ctx

    # Lily: one path published at three commits (the latest wins), one
    # draft never published, and her witness's name-folder file.
    a = "writing/a.md"
    {:ok, _} = Seshat.write(lily.id, a, "A one.\n", lily.actor)
    a1 = head(lily, a)
    l1 = old_publish(lily, a, a1, lily.actor, "first")
    {:ok, _} = Seshat.write(lily.id, a, "A two.\n", lily.actor)
    a2 = head(lily, a)
    l2 = old_publish(lily, a, a2, lily.actor, "second")
    {:ok, _} = Seshat.write(lily.id, a, "A three.\n", lily.actor)
    a3 = head(lily, a)
    l3 = old_publish(lily, a, a3, lily.actor, "third")
    {:ok, _} = Seshat.write(lily.id, a, "A four, unpublished.\n", lily.actor)

    {:ok, _} = Seshat.write(lily.id, "writing/private.md", "Mine.\n", lily.actor)

    h = "human/andrew/notes.md"
    {:ok, _} = Seshat.write(lily.id, h, "His notes.\n", andrew)
    lh = old_publish(lily, h, head(lily, h), andrew, "his")

    write_published!(lily, [l1, l2, l3, lh])

    # Scarlett: one publish, and a line her stream does not record (a
    # repository carried from elsewhere): public today, public after.
    b = "writing/b.md"
    {:ok, _} = Seshat.write(scarlett.id, b, "B one.\n", scarlett.actor)
    b1 = head(scarlett, b)
    {:ok, _} = Seshat.write(scarlett.id, b, "B two.\n", scarlett.actor)
    b2 = head(scarlett, b)
    lb = old_publish(scarlett, b, b2, scarlett.actor, "b")
    carried = line(b, b1, ~U[2026-01-01 00:00:00Z], scarlett.actor, "from before")
    write_published!(scarlett, [carried, lb])

    paths_l = [a, "writing/private.md", h]
    paths_s = [b]

    # Before: the old reads, which read the file's lines; the table as the
    # projection left it is not what they read, so it is set aside and
    # the view is the file's.
    lines_l = PublishedMigration.parse(Repos.text({:resident, lily.id}, "PUBLISHED.md"))
    lines_s = PublishedMigration.parse(Repos.text({:resident, scarlett.id}, "PUBLISHED.md"))

    expected = fn lines, paths ->
      for path <- paths, into: %{} do
        mine = Enum.filter(lines, &(&1.path == path))
        latest = if mine == [], do: nil, else: List.last(mine).commit
        {path, {MapSet.new(mine, & &1.commit), latest}}
      end
    end

    before_l = expected.(lines_l, paths_l)
    before_s = expected.(lines_s, paths_s)

    # The deploy: the tables seeded from the streams, as the migration
    # does, then each repository's job.
    wipe_rows!([lily.id, scarlett.id, wren.id])
    seed!()

    # The seed alone, before any job: every publish her stream records
    # reads as it did, so no read ever sees the tables empty.
    assert view(scarlett, lily, paths_l) == before_l

    # The sweep queues each repository still holding PUBLISHED.md.
    assert :ok = perform_job(Oneiroi.Seshat.Library.PublishedWorker, %{})

    assert_enqueued(
      worker: Oneiroi.Seshat.Library.PublishedWorker,
      args: %{"resident_id" => lily.id}
    )

    refute_enqueued(
      worker: Oneiroi.Seshat.Library.PublishedWorker,
      args: %{"resident_id" => wren.id}
    )

    assert :ok =
             perform_job(Oneiroi.Seshat.Library.PublishedWorker, %{"resident_id" => lily.id})

    :ok = PublishedMigration.migrate(scarlett.id)
    # A repository with no PUBLISHED.md is left as it is.
    :ok = PublishedMigration.migrate(wren.id)

    assert view(scarlett, lily, paths_l) == before_l
    assert view(wren, lily, paths_l) == before_l
    assert view(lily, scarlett, paths_s) == before_s
    assert view(wren, scarlett, paths_s) == before_s

    # PUBLISHED.md is gone, each published file marked with its latest
    # publication, her words untouched, in one commit by the platform.
    for r <- [lily, scarlett], do: refute(Repos.text({:resident, r.id}, "PUBLISHED.md"))

    text = Repos.text({:resident, lily.id}, a)
    assert %{"commit" => ^a3, "note" => "third"} = PlatformMatter.get(text, "published")
    assert PlatformMatter.strip(text) == "A four, unpublished.\n"

    assert %{"by" => "witness:" <> _} =
             PlatformMatter.get(Repos.text({:resident, lily.id}, h), "published")

    refute PlatformMatter.get(Repos.text({:resident, lily.id}, "writing/private.md"), "published")
    {:ok, [last | _]} = SimaQian.repo_log({:resident, lily.id}, nil, 1)
    {:ok, [on_a | _]} = SimaQian.repo_log({:resident, lily.id}, a, 1)
    {:ok, [on_h | _]} = SimaQian.repo_log({:resident, lily.id}, h, 1)
    assert last.sha == on_a.sha and last.sha == on_h.sha

    # The marker is no draft: the publication stands at a3.
    assert Seshat.published_latest(lily.id, a) == a3

    assert %{"commit" => ^b2} =
             PlatformMatter.get(Repos.text({:resident, scarlett.id}, b), "published")

    # Run again: nothing changes.
    heads = for r <- [lily, scarlett, wren], do: SimaQian.repo_log({:resident, r.id}, nil, 1)
    for r <- [lily, scarlett, wren], do: assert(:ok = PublishedMigration.migrate(r.id))

    assert heads ==
             for(r <- [lily, scarlett, wren], do: SimaQian.repo_log({:resident, r.id}, nil, 1))

    assert view(scarlett, lily, paths_l) == before_l
    assert view(lily, scarlett, paths_s) == before_s
  end

  test "a publish the seed missed is taken in by the repository's job", ctx do
    %{lily: lily, scarlett: scarlett} = ctx
    a = "writing/late.md"
    {:ok, _} = Seshat.write(lily.id, a, "Late.\n", lily.actor)
    sha = head(lily, a)
    write_published!(lily, [old_publish(lily, a, sha, lily.actor, "late")])

    # Recorded between the seed and the projection's start: no row.
    wipe_rows!([lily.id])
    refute Seshat.published_latest(lily.id, a)

    :ok = PublishedMigration.migrate(lily.id)
    assert Seshat.published_latest(lily.id, a) == sha

    assert {:ok, %{commit: ^sha}} =
             Seshat.household_read_published(scarlett.actor, "#{lily.slug}:#{a}")
  end

  test "an unpublish before the job withdraws an older line the job carries in", ctx do
    %{lily: lily, scarlett: scarlett} = ctx
    a = "writing/withdrawn.md"
    cite = "#{lily.slug}:#{a}"
    {:ok, _} = Seshat.write(lily.id, a, "Old.\n", lily.actor)
    old = head(lily, a)
    {:ok, _} = Seshat.write(lily.id, a, "New.\n", lily.actor)
    new = head(lily, a)

    # A line her stream never recorded, older than everything after it.
    write_published!(lily, [line(a, old, ~U[2026-01-01 00:00:00Z], lily.actor, "carried")])

    # On the stream: a later publish, then the path taken back, before the
    # repository's job has run.
    {:ok, %{commit: ^new}} = Seshat.publish(lily.id, a, nil, "later", lily.actor)
    Clock.Fake.advance(60)
    {:ok, _} = Seshat.unpublish(lily.id, a, "back", lily.actor)

    :ok = PublishedMigration.migrate(lily.id)

    # Unpublished everywhere: the tables, the aggregate, her list, the file
    # and her housemate's reads, the carried line's commit included.
    refute Seshat.published_latest(lily.id, a)
    assert {[], 0} = Seshat.published_list(lily.id, 0, 50)
    refute PlatformMatter.get(Repos.text({:resident, lily.id}, a), "published")
    refute Repos.text({:resident, lily.id}, "PUBLISHED.md")

    for c <- [cite, "#{cite}@#{old}", "#{cite}@#{new}"],
        do: assert({:error, _} = Seshat.household_read_published(scarlett.actor, c))

    assert {:error, %{kind: :seshat_unpublish_not_published}} =
             Seshat.unpublish(lily.id, a, nil, lily.actor)

    # A draft published again is accepted, the carried line's own included.
    assert {:ok, %{commit: ^old}} = Seshat.publish(lily.id, a, old, "again", lily.actor)
    assert {:ok, %{commit: ^old}} = Seshat.household_read_published(scarlett.actor, cite)

    # Seeded again from the streams, which now hold one commit published
    # twice (the carried line's and the new one): the latest of each wins.
    wipe_rows!([lily.id])
    seed!()
    assert Seshat.published_latest(lily.id, a) == old
    assert {[%{note: "again"}], 1} = Seshat.published_list(lily.id, 0, 50)
  end

  # A publish recorded before its event carried a lineage, as the old code
  # appended it: no `lineage` in its data.
  defp legacy_publish!(r, path, sha) do
    stream = "library-" <> r.id

    event = %EventStore.EventData{
      event_type: "Elixir.Oneiroi.Seshat.Events.DocumentPublished",
      data: %{
        "id" => r.id,
        "path" => path,
        "commit" => sha,
        "at" => DateTime.to_iso8601(Clock.now()),
        "actor" => %{"id" => r.id, "kind" => "resident", "model" => nil},
        "note" => "before lineages"
      },
      metadata: %{}
    }

    :ok = Oneiroi.EventStore.append_to_stream(stream, :any_version, [event])
  end

  test "a publish from before lineages, then a move: seeded and taken in by lineage, listed once at the new path",
       ctx do
    %{lily: lily, scarlett: scarlett} = ctx
    {a, b} = {"writing/old.md", "writing/new.md"}
    {:ok, _} = Seshat.write(lily.id, a, "Old words.\n", lily.actor)
    sha = head(lily, a)
    legacy_publish!(lily, a, sha)
    {:ok, _} = Seshat.move(lily.id, a, b, lily.actor)

    check = fn ->
      assert [%{path: ^a, commit: ^sha, lineage: lineage, now: ^b}] = Seshat.published(lily.id)
      assert is_binary(lineage)
      assert {[%{path: ^b, commit: ^sha}], 1} = Seshat.published_list(lily.id, 0, 50)

      for cite <- ["#{lily.slug}:#{a}", "#{lily.slug}:#{b}", "#{lily.slug}:#{a}@#{sha}"],
          do:
            assert(
              {:ok, %{commit: ^sha, content: "Old words.\n"}} =
                Seshat.household_read_published(scarlett.actor, cite)
            )
    end

    # The seed gives it the lineage her path history held the path by then.
    wipe_rows!([lily.id])
    seed!()
    check.()

    # The repository's job, folding her stream again, gives it the same.
    wipe_rows!([lily.id])
    write_published!(lily, [line(a, sha, Clock.now(), lily.actor, "before lineages")])
    :ok = PublishedMigration.migrate(lily.id)
    check.()

    # Its aggregate keys it by lineage too: unpublished by the new path,
    # every citation of it is withdrawn.
    assert {:ok, %{path: ^b, commit: ^sha}} = Seshat.unpublish(lily.id, b, nil, lily.actor)

    for cite <- ["#{lily.slug}:#{a}", "#{lily.slug}:#{b}", "#{lily.slug}:#{a}@#{sha}"],
        do: assert({:error, _} = Seshat.household_read_published(scarlett.actor, cite))

    wipe_rows!([lily.id])
    seed!()
    assert {[], 0} = Seshat.published_list(lily.id, 0, 50)
  end
end
