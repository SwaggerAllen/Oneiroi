defmodule Oneiroi.Seshat.HouseModelUnreadSearchTest do
  @moduledoc """
  The unread count, search (seshat#80), Work's threads (seshat#128,
  #129), mentions and the watch over an imported house (seshat#162):
  each answers as it did from the repository, asks the repository
  nothing, and search reads the rows in a few statements however many
  threads, still showing a member only what she may read (seshat#64).
  The local repositories; no network.
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  import Oneiroi.StatementBudget

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.SandboxCallers
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household
  alias Oneiroi.Seshat.Household.TaskThreadWorker
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.Files
  alias Oneiroi.Seshat.Workspace.Model
  alias Oneiroi.Seshat.Workspace.ModelImport
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna.Queue.Service

  @plan "human/andrew/plan.md"
  @platform %{name: "Oneiroi", email: "oneiroi@records.invalid"}

  defmodule Counted do
    @moduledoc "The local repositories, each call told to the test that made it, as a fake Gitea counts them."
    alias Oneiroi.SimaQian.Repos.Adapter
    alias Oneiroi.SimaQian.Repos.Local

    @behaviour Adapter

    for {name, arity} <- Adapter.behaviour_info(:callbacks) do
      args = Macro.generate_arguments(arity, __MODULE__)

      @impl true
      def unquote(name)(unquote_splicing(args)) do
        send(List.last(Process.get(:"$callers", [self()])), {:repos_call, unquote(name)})
        Local.unquote(name)(unquote_splicing(args))
      end
    end
  end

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
    :ok = Gaia.name_witness(witness.id, "Andrew", andrew)
    house = "nest#{System.unique_integer([:positive])}"
    {:ok, _} = Seshat.household_name(andrew, house)
    h = Gaia.household_of(andrew)
    :ok = Service.open_project(h, %{slug: "p", name: "P"}, andrew)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [lily, scarlett], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok,
     andrew: andrew,
     lily: lily,
     scarlett: scarlett,
     h: h,
     house: house,
     w: Workspace.house(h, [], nil, %{})}
  end

  # ---- the house written ----

  defp ok!({:ok, answer}), do: answer

  # A thread and a document by someone no longer in the house, written
  # as the platform writes: hers to read only where every member reads
  # the whole house.
  defp former_member!(ctx) do
    gone = Ecto.UUID.generate()
    at = Words.iso(Clock.now())

    page = fn title, field ->
      "---\ntitle: #{title}\nby: Wren\nby_id: #{gone}\n#{field}: #{at}\n---\n\nHeron at the weir.\n"
    end

    {:ok, _} =
      Files.locked(
        ctx.w,
        &Files.commit(
          &1,
          [
            {:create, "threads/2026-12-01-heron/trunk.md", page.("Heron", "posted_at")},
            {:create, "design/heron.md", page.("The heron", "posted_at")}
          ],
          "A former member's",
          @platform
        )
      )

    gone
  end

  # A resident's post's front matter at the clock's instant, `field` its
  # instant's name (`posted_at` on a trunk, `at` on a reply); advances
  # the clock a minute after.
  defp post(who, field, meta) do
    at = Words.iso(Clock.now())
    Clock.Fake.advance(60)

    Map.merge(meta, %{
      "by" => if(who.slug =~ "lily", do: "Lily", else: "Scarlett"),
      "by_id" => who.id,
      field => at
    })
  end

  # Files written by one platform commit, each `{path, meta, body}`.
  defp write!(ctx, files) do
    changes =
      for {path, meta, body} <- files,
          do: {:create, path, Words.render(meta, body)}

    {:ok, _} = Files.locked(ctx.w, &Files.commit(&1, changes, "written", @platform))
  end

  defp task!(ctx) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "one",
          title: "Task one",
          outcome: "read",
          layers: [
            [
              %{
                name: "Read it",
                type: "review",
                assignee: "witness:#{ctx.andrew.id}",
                artifact: "house/#{ctx.house}:doc/#{@plan}"
              }
            ]
          ]
        },
        ctx.andrew
      )

    assert :ok =
             perform_job(TaskThreadWorker, %{"op" => "open", "household_id" => ctx.h, "task" => n})

    {n, Seshat.task_thread_path(n)}
  end

  # Threads, replies, mentions, documents, a task's thread and a work
  # document thread, after the witness's first looks; answers `since`,
  # the instant mentions are asked for from.
  defp script!(ctx) do
    ok!(
      Seshat.household_post(ctx.andrew, %{
        "kind" => "human",
        "path" => @plan,
        "title" => "The plan",
        "content" => "Draft one: moss first."
      })
    )

    # A mention before `since`, never among hers.
    old = ok!(Seshat.household_post(ctx.andrew, %{"title" => "Old", "content" => "@Lily, moss?"}))
    _ = former_member!(ctx)

    # The witness's first looks set the house's and Work's baselines.
    _ = ok!(Seshat.household_unreads(ctx.andrew))
    Clock.Fake.advance(3600)
    since = Clock.now()
    Clock.Fake.advance(60)

    # The residents' posts as their files hold them: on the sign-up sheet
    # a resident writes only in her turn, which this file is not about.
    garden = "threads/2026-12-02-the-garden"

    write!(ctx, [
      {"#{garden}/trunk.md", post(ctx.lily, "posted_at", %{"title" => "The garden"}),
       "Moss in the shade, fern by the wall."}
    ])

    write!(ctx, [
      {"#{garden}/replies/0001-scarlett.md", post(ctx.scarlett, "at", %{"reply" => "1"}),
       "@#{ctx.lily.slug} the moss is spreading."}
    ])

    write!(ctx, [
      {"#{old.path}/replies/0001-lily.md", post(ctx.lily, "at", %{"reply" => "1"}), "Moss, yes."}
    ])

    write!(ctx, [
      {"threads/2026-12-02-supper/trunk.md",
       post(ctx.scarlett, "posted_at", %{"title" => "Supper"}), "@all supper at six."}
    ])

    {n, task_thread} = task!(ctx)
    Clock.Fake.advance(60)
    ok!(Seshat.household_reply(ctx.lily.actor, task_thread, %{"content" => "Moss read."}))

    ok!(Seshat.household_post(ctx.andrew, %{"doc" => @plan, "task" => n, "content" => "Notes."}))
    Clock.Fake.advance(60)
    %{since: since, garden: garden, task: n}
  end

  # The import as its job runs it, its events folded as the projection's
  # own process folds them (under an async test nothing else does).
  defp import!(ctx) do
    stream = "house-files-household-" <> ctx.h
    before = version(stream)
    assert :ok = ModelImport.import_space(ctx.w)
    now = version(stream)

    SandboxCallers.fold_inline(
      Oneiroi.Commanded,
      stream,
      now,
      now - before,
      %{SandboxCallers.key() => SandboxCallers.callers()},
      ["seshat_house_model"]
    )

    assert Model.imported?(ctx.w)
  end

  defp version(stream) do
    case Commanded.EventStore.stream_forward(Oneiroi.Commanded, stream) do
      {:error, :stream_not_found} -> 0
      events -> Enum.count(events)
    end
  end

  defp flush_calls(calls) do
    receive do
      {:repos_call, name} -> flush_calls([name | calls])
    after
      0 -> calls
    end
  end

  # Each read this file is about, by name.
  defp answers(ctx, s) do
    searches =
      for {scope, q} <- [
            {"everything", "moss"},
            {"threads", "moss"},
            {"records", "draft"},
            {"charter", "house"},
            {"everything", "heron"}
          ],
          do: {{:search, scope, q}, ok!(Seshat.household_search(ctx.andrew, q, scope))}

    Map.new(
      [
        unreads: ok!(Seshat.household_unreads(ctx.andrew)),
        unread: ok!(Seshat.household_unread(ctx.andrew)),
        work_unread: ok!(Seshat.household_work_unread(ctx.andrew)),
        work: ok!(Seshat.household_work_threads(ctx.andrew)),
        work_task: ok!(Seshat.household_work_threads(ctx.andrew, %{task: s.task})),
        doc_threads: ok!(Seshat.household_doc_threads(ctx.andrew, @plan)),
        mentions: Household.mentions_of(ctx.h, ctx.lily.id, s.since),
        all_mentions: Household.mentions_of(ctx.h, ctx.lily.id, ~U[2000-01-01 00:00:00Z]),
        watch: ok!(Seshat.household_watch(ctx.lily.actor, s.garden, 2)),
        lily_search: ok!(Seshat.household_search(ctx.lily.actor, "moss", "everything"))
      ] ++ searches
    )
  end

  test "unread, search, Work's threads, mentions and the watch answer from the rows as from the repository",
       ctx do
    s = script!(ctx)
    before = answers(ctx, s)

    # What was written is what is read: guards against an empty script.
    assert before.unreads.house.count == 4
    assert before.unreads.work.count == 1
    assert [%{thread: %{replies: 2}, doc_threads: [_]}] = before.work.tasks

    assert [%{title: "Supper"}, %{title: "The garden"}] =
             Enum.sort_by(before.mentions, & &1.at, :desc)

    assert length(before.all_mentions) == 3
    assert length(before[{:search, "everything", "moss"}].results) == 3
    assert [%{type: "charter"}] = before[{:search, "charter", "house"}].results
    assert [%{type: "document"}] = before[{:search, "records", "draft"}].results
    assert [%{thread_kind: "work_doc", task: n}] = before.doc_threads
    assert n == s.task

    import!(ctx)
    configure(%{{:sima_qian, :repos_client} => Counted})
    _ = flush_calls([])

    imported = answers(ctx, s)
    assert flush_calls([]) == [], "the repository was asked once imported"

    for {read, was} <- before,
        do: assert(imported[read] == was, "#{inspect(read)} answered otherwise from the rows")
  end

  # seshat#170: every member reads the whole house, so a witness's search
  # finds what a resident's does, whoever wrote it.
  test "search answers a witness what it answers a resident, from the rows as from the files",
       ctx do
    s = script!(ctx)

    search = fn -> ok!(Seshat.household_search(ctx.andrew, "heron", "everything")) end
    lily_search = fn -> ok!(Seshat.household_search(ctx.lily.actor, "heron", "everything")) end
    assert [%{path: "design/heron.md"}, %{path: "threads/2026-12-01-heron"}] = search.().results
    assert search.().results == lily_search.().results

    assert [%{type: "charter"}] =
             ok!(Seshat.household_search(ctx.andrew, "house", "charter")).results

    before = {search.(), lily_search.(), answers(ctx, s)}

    import!(ctx)
    assert {search.(), lily_search.(), answers(ctx, s)} == before
  end

  # `threads` threads of `replies` replies each, by the witness, in one
  # platform commit.
  defp seed!(ctx, threads, replies) do
    at = Words.iso(Clock.now())
    meta = %{"by" => "Andrew", "by_id" => ctx.andrew.id}

    files =
      for t <- threads,
          id = "2026-12-01-thread-#{t}",
          {path, meta, body} <- [
            {"threads/#{id}/trunk.md",
             Map.merge(meta, %{"title" => "Thread #{t}", "posted_at" => at}), "Some words."}
            | for(
                r <- 1..replies,
                do:
                  {"threads/#{id}/replies/000#{r}-andrew.md",
                   Map.merge(meta, %{"reply" => "#{r}", "at" => at}), "More words, #{t}.#{r}."}
              )
          ],
          do: {path, meta, body}

    write!(ctx, files)
  end

  test "an imported house's search reads its rows in a few statements however many threads",
       ctx do
    seed!(ctx, 1..30, 5)
    read = fn -> Seshat.household_search(ctx.andrew, "words", "everything") end
    {{:ok, was}, _statements} = count_statements(read)
    assert length(was.results) == 30

    import!(ctx)
    {{:ok, now}, statements} = count_statements(read)
    assert now == was
    # Was 188 at 30 threads from the rows (each thread's files read one
    # thread at a time), then under 100 with one query a part; 14 with the
    # read one transaction (seshat#166). The imported threads are
    # unclassified, which are now sources of the meaning pass
    # (kumbukumbu/domains#5): that was 48 with the query's embed and the
    # house's reload after it. With no provider key there is nothing to
    # embed the query with: no provider call and no reload, only the
    # vectors' status read and, while units wait for theirs, the index
    # pass queued (seshat/household#4). 33, of which 16 are the snapshot
    # and the key check, still the same however many threads.
    assert statements <= 33, "#{statements} statements"

    # Thirty threads more, written after the import: not one statement more.
    seed!(ctx, 31..60, 5)
    {{:ok, more}, ^statements} = count_statements(read)
    assert length(more.results) == 50
  end
end
