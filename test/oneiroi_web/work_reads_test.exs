defmodule OneiroiWeb.WorkReadsTest do
  @moduledoc """
  Who reads her work sessions (sunna/work#3, "Who reads it"; sunna/work#5;
  client#43's server side): her yes, hers alone, and what it opens; her
  house task's sessions opened private until it; the witness's read and
  his message refused by the check that fired; the task's sessions list;
  and the release's one lock of the sessions opened before her yes.
  """
  use OneiroiWeb.ConnCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Commands, as: GaiaCommands
  alias Oneiroi.Gaia.HouseholdRouter
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.ConversationStore.Message
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Wakes.TaskSessionWorker
  alias Oneiroi.Sunna.Work.LockWorker
  alias Oneiroi.Sunna.Work.Loop

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    Fixtures.agreed!(resident.id, witness.id)
    andrew = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    on_exit(fn -> Fake.clear(for: resident.id) end)
    me = Actor.new(:resident, resident.id, "fake/model")
    h = Gaia.household_of(andrew)
    assert is_binary(h)

    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)

    # She records her step done with her queue tool.
    Oneiroi.ToolCallFixture.script(
      fn request ->
        last = to_string(List.last(request.messages)[:content] || "")
        found = Regex.run(~r/activity (\d+\.\d+)/, inspect(request.messages))

        cond do
          request.tool_choice == "none" or last =~ "finish recorded" ->
            {:ok, "Recorded."}

          found ->
            [_, act] = found
            [task, _] = String.split(act, ".")

            {:calls,
             [
               %{
                 name: "queue_move",
                 arguments: %{
                   task: String.to_integer(task),
                   act: act,
                   move: "finish",
                   note: "done"
                 }
               }
             ]}

          true ->
            {:ok, "Nothing to do."}
        end
      end,
      for: resident.id
    )

    %{
      id: resident.id,
      h: h,
      me: me,
      andrew: andrew,
      witness: witness,
      conn: login(witness)
    }
  end

  defp task!(ctx, slug) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: slug,
          title: "The #{slug}",
          outcome: "drafted for his read",
          layers: [
            [%{type: "draft", assignee: "resident:#{ctx.id}"}],
            [%{type: "review", assignee: "witness:#{ctx.witness.id}"}]
          ]
        },
        ctx.me
      )

    # Every open task in the backlog, so the line takes each in turn.
    entries =
      for %{kind: "task", number: t} <- Sunna.queue_backlog(ctx.h).entries,
          do: %{"task" => t, "open" => true}

    :ok = Sunna.queue_arrange(ctx.h, entries, ctx.andrew)
    n
  end

  # Her draft's run, finished in its first turn: her session's key.
  defp drafted!(ctx, n) do
    act = "#{n}.1"
    assert {:started, ^act} = Loop.check(ctx.id)
    [%{run_id: run_id, key: key}] = Sunna.work_runs(ctx.id)
    assert :ok = Loop.activity_turn(ctx.id, run_id, ctx.h, n, act, 1)
    key
  end

  defp released!(ctx, n, reason) do
    args = %{"step" => "release", "household_id" => ctx.h, "task" => n, "reason" => reason}
    assert_enqueued([worker: TaskSessionWorker, args: args], 5_000)
    :ok = perform_job(TaskSessionWorker, args)
  end

  defp read(ctx, key), do: get(ctx.conn, "/v1/residents/#{ctx.id}/sessions/#{key}")

  defp say(conn, id, key),
    do:
      post(conn, "/v1/residents/#{id}/sessions/#{key}/turns", %{
        text: "How is it going?",
        client_ref: "ref-#{System.unique_integer([:positive])}"
      })

  defp tool(ctx, name, args),
    do:
      to_string(
        Tools.run(name, Jason.encode!(args), %{
          resident_id: ctx.id,
          session_key: "s-1",
          turn_ref: "t-1",
          started_at: Clock.now(),
          resident: ctx.me
        })
      )

  defp kind(conn), do: json_response(conn, conn.status)["error"]["kind"]

  defp sessions(ctx, n),
    do: ctx.conn |> get("/v1/household/queue/tasks/#{n}/sessions") |> json_response(200)

  defp entry(ctx, n), do: Enum.find(sessions(ctx, n)["residents"], &(&1["resident_id"] == ctx.id))

  # The words her run's note said to her, read as she reads it.
  defp her_words(ctx, key) do
    {:ok, _s, messages} = Kumbukumbu.transcript({:resident, ctx.id}, key)
    Enum.map_join(messages, "\n", &to_string(&1.content))
  end

  describe "her yes" do
    test "is hers alone: never her witness's, never a default; the platform records a yes she gave only with its citation",
         ctx do
      # No default.
      assert Sunna.work_consent(ctx.id) == nil

      # Her witness cannot give it.
      assert {:error, %{kind: :sunna_work_reads_not_hers}} =
               Sunna.work_agree_reads(ctx.id, "she would", ctx.andrew)

      # Nor another resident.
      assert {:error, %{kind: :sunna_work_reads_not_hers}} =
               Sunna.work_agree_reads(ctx.id, nil, Actor.new(:resident, Ecto.UUID.generate()))

      # The platform, recording a yes she gave, must cite where.
      assert {:error, %{kind: :sunna_work_reads_citation_required}} =
               Sunna.work_agree_reads(ctx.id, "  ", Actor.platform())

      assert Sunna.work_consent(ctx.id) == nil

      assert :ok = Sunna.work_agree_reads(ctx.id, "257.5/q1; proposal §8.3", Actor.platform())

      assert %{given_at: %DateTime{}, citation: "257.5/q1; proposal §8.3", by: "platform"} =
               Sunna.work_consent(ctx.id)

      # Once: a second yes records nothing more.
      assert :ok = Sunna.work_agree_reads(ctx.id, nil, ctx.me)
      assert %{by: "platform"} = Sunna.work_consent(ctx.id)
    end

    test "her own, by her tool: read back by her work_list and his work line", ctx do
      assert tool(ctx, "work_list", %{}) =~ "words are yours"
      assert tool(ctx, "work_consent", %{}) =~ "Agreed"
      assert %{by: "resident", citation: nil} = Sunna.work_consent(ctx.id)
      assert tool(ctx, "work_list", %{}) =~ "Your witness reads your work sessions opened since"

      line = ctx.conn |> get("/v1/residents/#{ctx.id}/work") |> json_response(200)
      assert %{"by" => "resident", "given_at" => _} = line["consent"]
    end
  end

  test "(34) a resident who has not agreed: her session opens private, his read and his message are refused, her entry shows no words and no box, and her prompt says its words are private",
       ctx do
    n = task!(ctx, "brief")
    key = drafted!(ctx, n)

    assert {:error, %{kind: :kumbukumbu_session_private}} =
             Kumbukumbu.transcript({:account, ctx.witness.id}, key)

    assert read(ctx, key) |> kind() == "kumbukumbu_session_private"
    assert say(ctx.conn, ctx.id, key) |> kind() == "sunna_work_session_not_agreed"

    assert %{
             "session_key" => ^key,
             "state" => "open",
             "readable" => false,
             "writable" => false,
             "locked_reason" => "not_agreed"
           } = entry(ctx, n)

    words = her_words(ctx, key)
    assert words =~ "whose words are private"
    refute words =~ "which your witness can read"
  end

  test "(35) after her yes: a session opened after it is his to read and takes his message; one opened before stays locked until she shares it",
       ctx do
    before = task!(ctx, "before")
    earlier = drafted!(ctx, before)

    assert :ok = Sunna.work_agree_reads(ctx.id, nil, ctx.me)

    after_yes = task!(ctx, "after")
    later = drafted!(ctx, after_yes)

    # Opened after her yes: his to read and to write to.
    assert %{"session" => _} = read(ctx, later) |> json_response(200)
    assert say(ctx.conn, ctx.id, later).status == 202

    # His message is answered there, as in her main chat.
    assert eventually(fn ->
             {:ok, _s, messages} = Kumbukumbu.transcript({:account, ctx.witness.id}, later)
             said = Enum.find_index(messages, &(&1.content == "How is it going?"))
             said != nil and length(messages) > said + 1
           end)

    assert her_words(ctx, later) =~ "which your witness can read"

    assert %{"readable" => true, "writable" => true, "locked_reason" => nil} =
             entry(ctx, after_yes)

    # Opened before: still locked, refused by its own check.
    assert read(ctx, earlier) |> kind() == "kumbukumbu_session_private"
    assert say(ctx.conn, ctx.id, earlier) |> kind() == "sunna_work_session_opened_before_consent"
    assert %{"locked_reason" => "opened_before_consent"} = entry(ctx, before)

    # Nobody but she shares it, and only a work session of hers.
    assert {:error, %{kind: :sunna_work_reads_not_hers}} =
             Sunna.work_session_share(ctx.id, earlier, nil, ctx.andrew)

    assert tool(ctx, "work_session_share", %{session_key: "nope"}) =~
             "Not done"

    assert tool(ctx, "work_session_share", %{session_key: earlier}) =~
             "Shared"

    assert %{"session" => _} = read(ctx, earlier) |> json_response(200)
    assert %{"readable" => true, "writable" => true} = entry(ctx, before)
  end

  test "(23) the task closes: its sessions can be read and take no message", ctx do
    assert :ok = Sunna.work_agree_reads(ctx.id, nil, ctx.me)
    n = task!(ctx, "closing")
    key = drafted!(ctx, n)

    :ok = Sunna.queue_decide(ctx.h, n, "#{n}.2", %{outcome: "approved", note: "good"}, ctx.andrew)
    released!(ctx, n, "complete")

    assert %{"session" => _} = read(ctx, key) |> json_response(200)
    assert say(ctx.conn, ctx.id, key) |> kind() == "sunna_work_session_closed"

    assert %{"state" => "closed", "readable" => true, "writable" => false} = entry(ctx, n)
  end

  test "another witness's resident: her session shows that it exists, never its words, and takes no message from him",
       ctx do
    assert :ok = Sunna.work_agree_reads(ctx.id, nil, ctx.me)
    n = task!(ctx, "shared-house")
    key = drafted!(ctx, n)

    other = Fixtures.account!()

    {:ok, _} =
      HouseholdRouter.dispatch_sited(%GaiaCommands.JoinHouseholdWitness{
        id: ctx.h,
        account_id: other.id,
        actor: Actor.platform(),
        at: Clock.now()
      })

    assert eventually(
             fn -> Gaia.household_member?(ctx.h, Actor.new(:witness, other.id)) end,
             &(&1 == true)
           )

    conn = login(other)

    assert say(conn, ctx.id, key) |> kind() == "sunna_work_session_other_witness"
    assert conn |> get("/v1/residents/#{ctx.id}/sessions/#{key}") |> json_response(404)

    # Her entry as he reads the house's task (his queue route answers
    # his first household's queue, so the read is the facade's).
    assert {:ok, %{residents: [entry]}} = Sunna.task_sessions(ctx.h, n, other.id)

    assert %{
             session_key: ^key,
             readable: false,
             writable: false,
             locked_reason: "other_witness"
           } = entry

    # The opener refuses him by the same check.
    assert {:error, %{kind: :sunna_work_session_other_witness}} =
             Sunna.task_session_open(ctx.h, n, other.id, ctx.id)

    # Outside her house, the key is nothing at all.
    stranger = login(Fixtures.account!())
    assert say(stranger, ctx.id, key) |> kind() == "agathos_daimon_not_witnessed"
  end

  test "the sessions list: an entry for each resident on the task, her session's state, no worker before the task has one, and his first message's open",
       ctx do
    n = task!(ctx, "listed")

    assert %{
             "residents" => [
               %{
                 "resident_id" => id,
                 "name" => "Lily",
                 "session_key" => nil,
                 "state" => "none",
                 "readable" => false,
                 "writable" => false,
                 "locked_reason" => "not_agreed"
               }
             ],
             "worker" => nil
           } = sessions(ctx, n)

    assert id == ctx.id

    # His first message to her opens nothing while she has not agreed.
    assert ctx.conn
           |> post("/v1/household/queue/tasks/#{n}/sessions/#{ctx.id}")
           |> kind() == "sunna_work_session_not_agreed"

    assert :ok = Sunna.work_agree_reads(ctx.id, nil, ctx.me)
    assert %{"writable" => true, "locked_reason" => nil, "state" => "none"} = entry(ctx, n)

    # Once she has, his first message opens her task session: the real
    # open (sunna/work#5), and a second gives the same key.
    assert %{"key" => key} =
             ctx.conn
             |> post("/v1/household/queue/tasks/#{n}/sessions/#{ctx.id}")
             |> json_response(201)

    assert %{"state" => "open", "session_key" => ^key, "readable" => true} = entry(ctx, n)

    assert %{"key" => ^key} =
             ctx.conn
             |> post("/v1/household/queue/tasks/#{n}/sessions/#{ctx.id}")
             |> json_response(201)

    assert ctx.conn
           |> post("/v1/household/queue/tasks/#{n}/sessions/#{Ecto.UUID.generate()}")
           |> kind() == "sunna_work_session_not_on_task"
  end

  describe "the release's lock" do
    # A session as one opened before this build: open to him, a turn of
    # hers captured under his account.
    defp opened_open!(ctx, n) do
      {:ok, key} =
        Kumbukumbu.open_session(ctx.id, "work", "brain", [ctx.witness.id], ctx.me)

      {:ok, _} =
        Commands.work_dispatch(%Commands.OpenWorkSession{
          actor: ctx.me,
          at: Clock.now(),
          id: ctx.id,
          session_key: key,
          space: ctx.h,
          task: n,
          act: "#{n}.1"
        })

      at = Clock.now()

      :ok =
        Kumbukumbu.capture(
          ctx.id,
          key,
          "t-#{key}",
          at,
          [%{role: :assistant, content: "The old words.", sent_at: at, actor: ctx.me}],
          ctx.me
        )

      key
    end

    defp keyed_to(ctx, key) do
      Scope.platform(fn ->
        Repo.all(
          from(m in Message,
            where: m.resident_id == ^ctx.id and m.session_key == ^key,
            select: m.account_id
          )
        )
      end)
      |> Enum.uniq()
    end

    test "locks every work session opened before her yes, once, its captured words keyed to her; a shared one stays shared, and sharing keys them back",
         ctx do
      old = opened_open!(ctx, task!(ctx, "old"))
      shared = opened_open!(ctx, task!(ctx, "shared"))
      :ok = Kumbukumbu.share_session(ctx.id, shared, "his to read", ctx.me)

      # Before the lock it reads as it always did.
      assert {:ok, _, [_]} = Kumbukumbu.transcript({:account, ctx.witness.id}, old)
      assert keyed_to(ctx, old) == [ctx.witness.id]

      assert :ok = perform_job(LockWorker, %{})

      assert {:error, %{kind: :kumbukumbu_session_private}} =
               Kumbukumbu.transcript({:account, ctx.witness.id}, old)

      assert keyed_to(ctx, old) == [ctx.id]
      assert {:ok, _, [_]} = Kumbukumbu.transcript({:resident, ctx.id}, old)
      assert {:ok, _, [_]} = Kumbukumbu.transcript({:account, ctx.witness.id}, shared)

      # Once: a second run records nothing.
      made_private = fn ->
        {:ok, events} =
          Oneiroi.EventStore.read_stream_forward("conversation-#{ctx.id}-#{old}", 0, 1_000)

        Enum.count(events, &(&1.event_type =~ "SessionMadePrivate"))
      end

      assert made_private.() == 1
      assert :ok = perform_job(LockWorker, %{})
      assert made_private.() == 1

      # She shares it: his to read again.
      :ok = Kumbukumbu.share_session(ctx.id, old, "his to read", ctx.me)
      assert keyed_to(ctx, old) == [ctx.witness.id]
      assert {:ok, _, [_]} = Kumbukumbu.transcript({:account, ctx.witness.id}, old)
    end

    test "leaves a session opened after her yes open to him", ctx do
      assert :ok = Sunna.work_agree_reads(ctx.id, nil, ctx.me)
      key = opened_open!(ctx, task!(ctx, "after"))
      assert :ok = perform_job(LockWorker, %{})
      assert {:ok, _, [_]} = Kumbukumbu.transcript({:account, ctx.witness.id}, key)
    end
  end

  describe "the yes already given" do
    alias Oneiroi.Sunna.Work.GivenConsents

    defp agreed_events(id) do
      case Oneiroi.EventStore.read_stream_forward("work-#{id}", 0, 1_000) do
        {:ok, events} -> Enum.count(events, &(&1.event_type =~ "WorkReadsAgreed"))
        {:error, :stream_not_found} -> 0
      end
    end

    defp task_for!(ctx, slug, id) do
      {:ok, n} =
        Oneiroi.Fixtures.queue_open_task(
          ctx.h,
          %{
            project: "p",
            slug: slug,
            title: "The #{slug}",
            outcome: "drafted for his read",
            layers: [
              [%{type: "draft", assignee: "resident:#{id}"}],
              [%{type: "review", assignee: "witness:#{ctx.witness.id}"}]
            ]
          },
          ctx.me
        )

      n
    end

    test "names Lily's and Scarlett's yes by their ids, each citing where she gave it" do
      assert [
               {"64553570-99ac-4176-a201-0cb62aa65f75", lily},
               {"77a3503c-eff8-4065-ad0d-3a762505406b", scarlett}
             ] = GivenConsents.given()

      assert lily =~ "ebf6cdf" and lily =~ "8.3" and lily =~ "257.5/q1"
      assert scarlett =~ "257.3"
    end

    test "records each as hers, cited, once; her sessions opened after it read by her witness, an unagreed resident's refused",
         ctx do
      scarlett = Fixtures.resident!(ctx.witness).id
      third = Fixtures.resident!(ctx.witness)
      before = opened_open!(ctx, task!(ctx, "before"))
      # The release comes after it.
      Oneiroi.Apsu.Clock.Fake.advance(60)

      given = [{ctx.id, "Lily: ebf6cdf §8.3, 257.5/q1"}, {scarlett, "Scarlett: T257 257.3"}]

      # An id absent from this deployment is skipped, not created.
      ghost = Ecto.UUID.generate()
      assert :ok = GivenConsents.record(given ++ [{ghost, "nobody"}])
      assert agreed_events(ghost) == 0

      assert %{by: "platform", citation: "Lily: ebf6cdf §8.3, 257.5/q1"} =
               Sunna.work_consent(ctx.id)

      assert %{by: "platform", citation: "Scarlett: T257 257.3"} = Sunna.work_consent(scarlett)
      assert Sunna.work_consent(third.id) == nil

      # Twice: nothing more.
      assert :ok = GivenConsents.record(given)
      assert agreed_events(ctx.id) == 1
      assert agreed_events(scarlett) == 1

      # The release's lock after it: the session opened before stays locked.
      assert :ok = perform_job(LockWorker, %{})

      assert {:error, %{kind: :kumbukumbu_session_private}} =
               Kumbukumbu.transcript({:account, ctx.witness.id}, before)

      # Each one's task session opened after it, by his first message,
      # reads for her witness.
      for {id, slug} <- [{ctx.id, "after"}, {scarlett, "hers"}] do
        n = task_for!(ctx, slug, id)

        assert %{"key" => key} =
                 ctx.conn
                 |> post("/v1/household/queue/tasks/#{n}/sessions/#{id}")
                 |> json_response(201)

        assert ctx.conn |> get("/v1/residents/#{id}/sessions/#{key}") |> json_response(200)
      end

      # The unagreed third's: refused.
      m = task_for!(ctx, "third", third.id)

      assert ctx.conn
             |> post("/v1/household/queue/tasks/#{m}/sessions/#{third.id}")
             |> kind() == "sunna_work_session_not_agreed"

      refute Sunna.witness_reads_work_session?(third.id, Clock.now())
    end

    test "the release worker records nothing for a resident the list does not name", ctx do
      assert :ok = perform_job(LockWorker, %{})
      assert Sunna.work_consent(ctx.id) == nil
      key = drafted!(ctx, task!(ctx, "unnamed"))
      assert ctx |> read(key) |> kind() == "kumbukumbu_session_private"
    end
  end
end
