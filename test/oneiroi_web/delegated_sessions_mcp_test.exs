defmodule OneiroiWeb.DelegatedSessionsMCPTest do
  @moduledoc """
  A delegated session's letters through /mcp as her runner (brain#225,
  seshat#194): the runner's turn carries no outputs of its own, and the
  record still takes each letter's own number, its real recipient and
  whether it is held from what the send returned, never from its words.
  """
  # Sync: the run's turn waits on the one runner board the platform has.
  use OneiroiWeb.ConnCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Catalog.Row
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.WorkRouter
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.Title

  @opus "anthropic/claude-opus-4.5"

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    Fixtures.agreed!(resident.id, account.id)
    witness = Actor.new(:witness, account.id)
    {:ok, token, _} = Gaia.issue_token(account.id, "t", witness)
    :ok = Gaia.store_key(account.id, "sk-or-test", witness)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    Fake.clear()
    me = Actor.new(:resident, resident.id, "fake/model")
    h = account.id
    :ok = Sunna.set_work_in_quiet_hours(resident.id, "on", witness)
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)
    {:ok, chat} = Kumbukumbu.main_session(resident.id, account.id, Actor.platform())

    ctx = %{
      id: resident.id,
      h: h,
      me: me,
      witness: witness,
      account: account,
      token: token,
      chat: chat,
      slug: resident.slug
    }

    {:ok, v} =
      AgathosDaimon.propose_contract(
        ctx.id,
        %{"delegated_sessions" => true},
        "",
        "sessions",
        witness
      )

    :ok = AgathosDaimon.agree_contract(ctx.id, v, "yes", me)
    {:ok, on_runner(ctx)}
  end

  defp as(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)
  defp base(ctx), do: "/v1/residents/#{ctx.id}"

  # Her model pinned and priced, her runtime the runner, its token.
  defp on_runner(ctx) do
    Scope.platform(fn ->
      Repo.insert!(%Row{
        model_id: @opus,
        name: @opus,
        input_nanos: 5,
        output_nanos: 25,
        tools: true,
        fetched_at: Clock.now()
      })
    end)

    :ok = AgathosDaimon.pin_model(ctx.id, @opus, "witness", ctx.witness)

    put(as(ctx.token), base(ctx) <> "/runtime", %{runtime: "runner", offline: "dont_accept"})
    |> json_response(200)

    {:ok, runner} = AgathosDaimon.register_adapter(ctx.id, "runner", "runner", ctx.witness)
    Map.put(ctx, :runner, runner)
  end

  defp task!(ctx, slug) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: slug,
          title: "Task #{slug}",
          outcome: "triaged",
          layers: [[%{type: "draft", assignee: "resident:#{ctx.id}"}]]
        },
        ctx.me
      )

    entries =
      for %{kind: "task", number: t} <- Sunna.queue_backlog(ctx.h).entries,
          do: %{"task" => t, "open" => true}

    :ok = Sunna.queue_arrange(ctx.h, entries, ctx.witness)
    n
  end

  defp fired!(ctx, scope) do
    turn = %{
      resident_id: ctx.id,
      session_key: ctx.chat,
      turn_ref: "chat-" <> Integer.to_string(System.unique_integer([:positive])),
      resident: ctx.me,
      started_at: Clock.now()
    }

    answer =
      Tools.run(
        "session_fire",
        Jason.encode!(%{outcome: "letters sent", scope: scope, prompt: "Write the letters."}),
        turn
      )

    assert [_, n] = Regex.run(~r/task #(\d+)/, answer), answer
    String.to_integer(n)
  end

  # The session's run claimed, its turn leased to her runner and started.
  defp leased_run!(ctx, n) do
    post(as(ctx.runner), base(ctx) <> "/runner/heartbeat", %{backend: "claude-code"})
    |> json_response(200)

    assert {:started, _} = Loop.check(ctx.id)
    assert %{key: key} = Enum.find(Sunna.work_runs(ctx.id), &(&1.task == n))

    # The run's turn in its work session, as its wake submits it.
    ref = Kumbukumbu.turn_ref()
    {:ok, _} = Brain.submit(ctx.id, key, "Write the letters.", Actor.platform(), ref)

    assert %{"turn_ref" => ^ref} =
             as(ctx.runner)
             |> get(base(ctx) <> "/runner/next?wait=5")
             |> json_response(200)

    assert %{"system" => _} =
             as(ctx.runner)
             |> post(base(ctx) <> "/runner/turns/#{ref}/start", %{})
             |> json_response(200)

    Map.put(ctx, :ref, ref)
  end

  defp mcp(ctx, id, name, args) do
    as(ctx.runner)
    |> put_req_header("x-oneiroi-turn", ctx.ref)
    |> post("/mcp", %{
      jsonrpc: "2.0",
      id: id,
      method: "tools/call",
      params: %{name: name, arguments: args}
    })
    |> json_response(200)
    |> get_in(["result", "content", Access.at(0), "text"])
  end

  defp letters(ctx, n),
    do:
      Enum.filter(
        Sunna.queue_task(ctx.h, n).task.session["entries"],
        &(&1["outcome"] == "letter")
      )

  test "brain#225 a runner's letters in a session's run: each by its own number, citation, recipient and held state",
       ctx do
    scarlett = Fixtures.resident!(%{id: ctx.h})
    Fixtures.agreed!(scarlett.id, ctx.h)
    on_exit(fn -> Fake.clear(for: scarlett.id) end)

    name =
      Enum.find_value(Gaia.household_members(ctx.h), &(&1.id == scarlett.id && &1.name))

    _ended = ended_run!(ctx, 27, "27.1")
    a = task!(ctx, "a")
    n = fired!(ctx, ["#{a}"])

    # Her letters run ahead of Scarlett's, so her copy's number and
    # Scarlett's differ.
    for i <- 1..3,
        do: {:ok, _} = Kumbukumbu.letter_to_session(ctx.id, ctx.chat, "x#{i}", Actor.platform())

    ctx = leased_run!(ctx, n)

    # (a) to a housemate: her copy's number, never Scarlett's.
    answer = mcp(ctx, 11, "letter", %{action: "send", to: name, text: "a word about #{a}"})
    assert [_, theirs] = Regex.run(~r/Sent letter #(\d+)/, answer), answer
    assert [_, mine] = Regex.run(~r/your copy is #(\d+)/, answer)
    refute theirs == mine
    mine = String.to_integer(mine)

    # (b) to an ended run: gone to her chat instead.
    answer = mcp(ctx, 12, "letter", %{action: "send", to: "Work · #27", text: "for #27"})
    assert answer =~ "went to your Oneiroi chat instead", answer

    # (c) to her own chat: held while a work run sends it (sunna#168).
    answer = mcp(ctx, 13, "letter", %{action: "send", to: "Oneiroi chat", text: "to my chat"})
    refute answer =~ "Not done", answer

    assert [first, second, third] = letters(ctx, n)

    assert %{"letter" => ^mine, "to" => ^name, "held" => false, "citation" => cite} = first
    assert cite == "#{ctx.slug}:letter/#{mine}"
    assert first["target"] == "letter to #{name}"

    assert %{"letter" => redirected, "to" => "Oneiroi chat", "citation" => cite2} = second
    assert is_integer(redirected)
    assert cite2 == "#{ctx.slug}:letter/#{redirected}"
    assert second["target"] == "letter to Oneiroi chat"
    assert second["held"] == Sunna.work_letter_held?(ctx.id, redirected)

    assert %{meant_for: %{"title" => "Work · #27"}, to_name: "Oneiroi chat"} =
             Kumbukumbu.letter(ctx.id, redirected)

    assert %{"letter" => own, "to" => "Oneiroi chat", "held" => true, "citation" => cite3} =
             third

    assert is_integer(own)
    assert cite3 == "#{ctx.slug}:letter/#{own}"
    assert Sunna.work_letter_held?(ctx.id, own)

    # The runner's turn keeps its own once-a-turn feedback after the
    # letters: the first accepted, the second refused, neither an entry.
    refute mcp(ctx, 14, "memory", %{action: "feedback", used: []}) =~ "Not done"
    assert mcp(ctx, 15, "memory", %{action: "feedback", used: []}) =~ "once a turn"
    assert length(Sunna.queue_task(ctx.h, n).task.session["entries"]) == 3
  end

  # A run on another task, started and ended, so a letter to its title
  # is redirected to her chat (kumbukumbu#138).
  defp ended_run!(ctx, task, act) do
    {:ok, key} =
      Kumbukumbu.open_session(ctx.id, "work", "brain", [ctx.account.id], Actor.platform(),
        label: "##{task} a task · #{act}",
        work: Title.session_work(%{task: task, act: act, household: ctx.h})
      )

    {:ok, [_]} =
      WorkRouter.dispatch(%Commands.StartActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: ctx.id,
        run_id: key,
        household: ctx.h,
        task: task,
        act: act,
        session_key: key,
        day: "2026-10-26"
      })

    {:ok, _} =
      WorkRouter.dispatch(%Commands.EndActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: ctx.id,
        run_id: key
      })

    key
  end
end
