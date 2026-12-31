defmodule Oneiroi.RouterLateTest do
  @moduledoc """
  Every router tells "recorded, and the read copy is late" apart from a
  failure (task #256, conventions §8, apsu#41). With Commanded's
  consistency wait forced to nothing, one command through each router in
  the tree answers that system's `_recorded_late` kind, keeping
  `:consistency_timeout` as its cause, and its event is on the stream.
  A middleware refusal still answers as it did, with nothing written.
  The routers come from the compiled tree, not from a list, so a router
  added without a command here fails the test.

  Commanded reads its consistency timeout from the application env at
  the wait, so this file is not async.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures

  setup do
    on_exit(fn -> Application.delete_env(:commanded, :dispatch_consistency_timeout) end)
    :ok
  end

  # Every module in the application that `use`s `Oneiroi.Router`: it
  # names its stream prefix, and so its `dispatch_sited/1` (conventions §8).
  defp routers do
    {:ok, modules} = :application.get_key(:oneiroi, :modules)

    modules
    |> Enum.filter(fn m ->
      Code.ensure_loaded?(m) and function_exported?(m, :__stream_prefix__, 0) and
        function_exported?(m, :dispatch_sited, 1)
    end)
    |> Enum.sort()
  end

  # One command each router's aggregate accepts on a fresh stream and
  # answers with an event.
  defp command(router) do
    id = Ecto.UUID.generate()
    acc = Ecto.UUID.generate()

    build(router, %{
      at: Clock.now(),
      p: Actor.platform(),
      id: id,
      acc: acc,
      w: Actor.new(:witness, acc),
      r: Actor.new(:resident, id),
      n: System.unique_integer([:positive])
    })
  end

  defp build(Oneiroi.AgathosDaimon.AsksRouter, %{at: at, id: id, r: r}) do
    %Oneiroi.AgathosDaimon.Commands.MakeAsk{
      actor: r,
      at: at,
      id: id,
      kind: "act",
      subject: "Post it",
      why: "Done."
    }
  end

  defp build(Oneiroi.AgathosDaimon.PluginsRouter, %{at: at, id: id, r: r}) do
    %Oneiroi.AgathosDaimon.Commands.ProposePlugin{
      actor: r,
      at: at,
      id: id,
      key: "journal",
      tier: "installable",
      change: "install",
      note: "I want it."
    }
  end

  defp build(Oneiroi.AgathosDaimon.Router, %{at: at, id: id, n: n}) do
    account = Fixtures.account!()

    %Oneiroi.AgathosDaimon.Commands.CreateResident{
      actor: Actor.new(:witness, account.id),
      at: at,
      id: id,
      name: "Lily",
      slug: "lily-late-#{n}",
      witness_account_id: account.id
    }
  end

  defp build(Oneiroi.Ethos.Router, %{at: at, id: id, r: r}) do
    %Oneiroi.Ethos.Commands.PlantSeed{actor: r, at: at, id: id, number: 1, text: "becoming"}
  end

  defp build(Oneiroi.Eunomia.JudgementRouter, %{at: at, id: id, w: w}) do
    %Oneiroi.Eunomia.JudgementCommands.SetJudgeModel{
      actor: w,
      at: at,
      id: id,
      model: "fake/other"
    }
  end

  defp build(Oneiroi.Eunomia.Router, %{at: at, id: id, w: w}) do
    %Oneiroi.Eunomia.Commands.WriteTest{
      actor: w,
      at: at,
      id: id,
      prompt: "Say hi",
      passes_if: "greets",
      fails_if: "silent"
    }
  end

  defp build(Oneiroi.Gaia.CoverageRouter, %{at: at, p: p, id: id}) do
    %Oneiroi.Gaia.Commands.SetDigestOptOut{actor: p, at: at, id: id, out: true}
  end

  defp build(Oneiroi.Gaia.FeedbackRouter, %{at: at, p: p, id: id, acc: acc}) do
    %Oneiroi.Gaia.Commands.FileFeedback{
      actor: p,
      at: at,
      id: id,
      kind: "bug",
      body: "words",
      account_id: acc
    }
  end

  defp build(Oneiroi.Gaia.HouseholdRouter, %{at: at, p: p, id: id, acc: acc}) do
    %Oneiroi.Gaia.Commands.FoundHousehold{actor: p, at: at, id: id, account_id: acc}
  end

  defp build(Oneiroi.Gaia.InviteRouter, %{at: at, p: p, id: id, n: n}) do
    %Oneiroi.Gaia.Commands.IssueInvite{
      actor: p,
      at: at,
      id: id,
      code_hash: "hash-#{n}",
      plan: "monthly",
      price_nanos: 0,
      discount_pct: 100,
      term_days: 90,
      uses: 1,
      expires_at: nil,
      note: "issued"
    }
  end

  defp build(Oneiroi.Gaia.PlatformRouter, %{at: at, p: p, id: id}) do
    %Oneiroi.Gaia.Commands.RecordBoot{actor: p, at: at, id: id, commit: "aaaaaaa1"}
  end

  defp build(Oneiroi.Gaia.RoundsRouter, %{at: at, p: p, id: id}) do
    %Oneiroi.Gaia.Commands.OptOutOfRounds{
      actor: p,
      at: at,
      id: id,
      thread: "threads/t",
      resident_id: Ecto.UUID.generate()
    }
  end

  defp build(Oneiroi.Gaia.Router, %{at: at, p: p, id: id, n: n}) do
    %Oneiroi.Gaia.Commands.CreateAccount{
      actor: p,
      at: at,
      id: id,
      email: "late-#{n}@example.org",
      password_hash: "x"
    }
  end

  defp build(Oneiroi.Gaia.SheetRouter, %{at: at, p: p, id: id}) do
    %Oneiroi.Gaia.Commands.FenceSheet{actor: p, at: at, id: id, fenced: true, note: "flip"}
  end

  defp build(Oneiroi.Gaia.WorkspaceRouter, %{at: at, p: p, id: id}) do
    %Oneiroi.Gaia.Commands.OpenWorkspace{
      actor: p,
      at: at,
      id: id,
      kind: "succession",
      household_id: Ecto.UUID.generate(),
      resident_id: Ecto.UUID.generate(),
      episode: 1,
      dry_run: false,
      note: "opened"
    }
  end

  defp build(Oneiroi.Glitnir.Router, %{at: at, id: id, r: r}) do
    %Oneiroi.Glitnir.Commands.FileReport{actor: r, at: at, id: id, text: "A report."}
  end

  defp build(Oneiroi.HuginnMuninn.Router, %{at: at, id: id, w: w}) do
    %Oneiroi.HuginnMuninn.Commands.DefineCounter{
      actor: w,
      at: at,
      id: id,
      key: "tea",
      label: "Cups of tea"
    }
  end

  defp build(Oneiroi.Janus.Commands.Router, %{at: at, id: id, w: w}) do
    %Oneiroi.Janus.Commands.ProposeSuccession{
      actor: w,
      at: at,
      id: id,
      dry_run: false,
      note: "if you want it"
    }
  end

  defp build(Oneiroi.Kumbukumbu.Conversation.Router, %{at: at, id: id, acc: acc, r: r}) do
    %Oneiroi.Kumbukumbu.Conversation.Commands.OpenSession{
      actor: r,
      at: at,
      id: "#{id}-s1",
      resident_id: id,
      session_key: "s1",
      kind: "main",
      adapter: "brain",
      participants: [acc]
    }
  end

  defp build(Oneiroi.Kumbukumbu.Letters.ReactsRouter, %{at: at, id: id, w: w}) do
    %Oneiroi.Kumbukumbu.Conversation.Commands.React{
      actor: w,
      at: at,
      id: id,
      target: %{"kind" => "letter", "number" => 1},
      emoji: "🌿"
    }
  end

  defp build(Oneiroi.Kumbukumbu.MemoryStream.Router, %{at: at, id: id, w: w}) do
    %Oneiroi.Kumbukumbu.MemoryStream.Commands.CreateTag{
      actor: w,
      at: at,
      id: id,
      slug: "haven"
    }
  end

  defp build(Oneiroi.Kumbukumbu.Traversal.TraversalRouter, %{at: at, id: id, w: w}) do
    %Oneiroi.Kumbukumbu.Conversation.Commands.SetSplatDefault{
      actor: w,
      at: at,
      id: id,
      branches: nil
    }
  end

  defp build(Oneiroi.Nisaba.Router, %{at: at, id: id, w: w}) do
    %Oneiroi.Nisaba.Commands.SetBudget{
      actor: w,
      at: at,
      id: id,
      purpose: :chat,
      cap_nanos: 1_000,
      period: :month
    }
  end

  defp build(Oneiroi.Nisaba.SubscriptionRouter, %{at: at, id: id, w: w}) do
    %Oneiroi.Nisaba.SubscriptionCommands.Start{
      actor: w,
      at: at,
      id: id,
      plan: "core",
      price_nanos: 1,
      period_days: 30,
      renews_at: DateTime.add(at, 30 * 86_400, :second)
    }
  end

  defp build(Oneiroi.Seshat.Household.HouseReactRouter, %{at: at, p: p, id: id}) do
    %Oneiroi.Seshat.Commands.TellHouseReacts{
      actor: p,
      at: at,
      id: id,
      author_id: Ecto.UUID.generate(),
      through: 1,
      session_key: "test"
    }
  end

  defp build(Oneiroi.Seshat.Journal.JournalRouter, %{at: at, p: p, id: id}) do
    %Oneiroi.Seshat.Journal.Commands.AddJournalEntry{
      actor: p,
      at: at,
      id: id,
      day: "2026-12-30",
      kind: "note",
      text: "x"
    }
  end

  defp build(Oneiroi.Seshat.Journal.SceneRouter, %{at: at, p: p, id: id}) do
    %Oneiroi.Seshat.Journal.SceneCommands.CloseScenes{
      actor: p,
      at: at,
      id: id,
      day: "2026-12-30"
    }
  end

  defp build(Oneiroi.Seshat.Library.KindsRouter, %{at: at, id: id, w: w}) do
    %Oneiroi.Seshat.Commands.DefineKind{
      actor: w,
      at: at,
      id: id,
      kind: "test-kind",
      descriptor: %{"kind" => "test-kind"},
      note: nil
    }
  end

  defp build(Oneiroi.Seshat.Library.NounHistoryRouter, %{at: at, p: p, id: id}) do
    %Oneiroi.Seshat.Commands.RecordNounHistory{
      actor: p,
      at: at,
      id: id,
      from: 0,
      rows: "[]",
      total: 0,
      blob_sha: "0000"
    }
  end

  defp build(Oneiroi.Seshat.Library.PiecesRouter, %{at: at, id: id, w: w}) do
    %Oneiroi.Seshat.Commands.ReviewPiece{
      actor: w,
      at: at,
      id: id,
      path: "writing/piece.md",
      decision: "approve",
      note: "ok",
      hash: "h"
    }
  end

  defp build(Oneiroi.Seshat.Library.Router, %{at: at, p: p, id: id}) do
    %Oneiroi.Seshat.Commands.AskDigest{
      actor: p,
      at: at,
      id: id,
      session_key: "test",
      since: at
    }
  end

  defp build(Oneiroi.Seshat.Library.ThemeRouter, %{at: at, id: id, r: r}) do
    %Oneiroi.Seshat.Commands.ProposeTheme{
      actor: r,
      at: at,
      id: id,
      ground: "#101010",
      resident: "#c08040",
      witness: "#4080c0",
      note: "proposal"
    }
  end

  defp build(Oneiroi.Seshat.MemoryReports.MemoryReportsRouter, %{at: at, id: id, w: w}) do
    %Oneiroi.Seshat.MemoryReports.Commands.NoticeWitnessWrite{
      actor: w,
      at: at,
      id: id,
      path: "notes/x.md",
      hash: "abc"
    }
  end

  defp build(Oneiroi.Seshat.Workspace.HouseFilesRouter, %{at: at, p: p, id: id}) do
    %Oneiroi.Seshat.Commands.RefoldHouseUnits{
      actor: p,
      at: at,
      id: "household-" <> id,
      space_kind: "household",
      space_id: id
    }
  end

  defp build(Oneiroi.Sunna.Commands.QueueRouter, %{at: at, acc: acc, w: w}) do
    %Oneiroi.Sunna.Commands.Queue.PauseQueue{actor: w, at: at, id: acc, note: "routers test"}
  end

  defp build(Oneiroi.Sunna.Commands.ScheduleRouter, %{at: at, p: p, id: id}) do
    %Oneiroi.Sunna.Commands.CutOverCheckins{actor: p, at: at, id: id}
  end

  defp build(Oneiroi.Sunna.Commands.TaskRouter, %{at: at, acc: acc, w: w}) do
    %Oneiroi.Sunna.Commands.Queue.OpenTask{
      actor: w,
      at: at,
      id: acc,
      task: 1,
      project: "p",
      slug: "routers-test",
      title: "Routers test",
      outcome: "One event written",
      owner: "witness:" <> acc,
      layers: [[%{name: "Look", type: "review", assignee: "witness:" <> acc}]],
      start_layer: 0,
      links: [],
      builders: []
    }
  end

  defp build(Oneiroi.Sunna.Commands.WorkRouter, %{at: at, p: p, id: id}) do
    %Oneiroi.Sunna.Commands.RestWork{actor: p, at: at, id: id, reason: "routers test"}
  end

  defp build(Oneiroi.Truss.Router, %{at: at, p: p, id: id}) do
    %Oneiroi.Truss.Commands.RequestPermission{
      actor: p,
      at: at,
      id: id,
      tool: "Bash",
      summary: "ls"
    }
  end

  defp build(Oneiroi.Xenia.PresenceRouter, %{at: at, id: id, w: w}) do
    %Oneiroi.Xenia.Commands.SetPresence{actor: w, at: at, id: id, enabled: true, handle: nil}
  end

  defp build(Oneiroi.Xenia.ProfilesRouter, %{at: at, id: id, w: w}) do
    %Oneiroi.Xenia.Commands.SetProfile{
      actor: w,
      at: at,
      id: id,
      key: "default",
      profile: %{},
      note: nil
    }
  end

  defp build(Oneiroi.Xenia.Router, %{at: at, id: id, w: w}) do
    %Oneiroi.Xenia.Commands.SetReaderSites{actor: w, at: at, id: id, scrape: [], research: []}
  end

  defp build(Oneiroi.Xenia.RoutesRouter, %{at: at, id: id, w: w}) do
    %Oneiroi.Xenia.Commands.DefineRoute{
      actor: w,
      at: at,
      id: id,
      key: "r1",
      descriptor: %{},
      note: nil
    }
  end

  defp build(other, _c) do
    flunk("no command for #{inspect(other)}: a router new to the tree is given one here")
  end

  # The system a router's kinds are prefixed with: its error module's
  # component slug, as the late kind names it.
  defp late_kind?(kind), do: kind |> Atom.to_string() |> String.ends_with?("_recorded_late")

  defp events(stream) do
    case Oneiroi.EventStore.read_stream_forward(stream, 0, 1000) do
      {:ok, events} -> events
      {:error, :stream_not_found} -> []
    end
  end

  test "the tree's routers are the ones this test knows" do
    assert length(routers()) >= 43
    for router <- routers(), do: assert(%_{} = command(router))
  end

  # Test 13.
  test "a command recorded with its read copy late answers its system's recorded_late, and is on the stream" do
    for router <- routers() do
      command = command(router)
      stream = router.__stream__(command)
      Application.put_env(:commanded, :dispatch_consistency_timeout, 0)
      answer = router.dispatch_sited(command)
      Application.delete_env(:commanded, :dispatch_consistency_timeout)

      assert {:error, %{kind: kind, cause: :consistency_timeout, site: site} = e} = answer,
             "#{inspect(router)} answered #{inspect(answer)}"

      assert late_kind?(kind), "#{inspect(router)} answered #{inspect(kind)}"
      assert kind == router.__late__(command).kind
      assert e.meaning =~ "recorded"
      assert Atom.to_string(site) =~ ~r/_late\z/
      assert events(stream) != [], "#{inspect(router)} wrote nothing on #{stream}"
    end
  end

  # Test 14 (guard).
  test "a middleware refusal still answers as it did, and writes nothing" do
    for router <- routers() do
      command = %{command(router) | actor: nil}
      stream = router.__stream__(command)
      Application.put_env(:commanded, :dispatch_consistency_timeout, 0)
      answer = router.dispatch_sited(command)
      Application.delete_env(:commanded, :dispatch_consistency_timeout)

      assert {:error, %{kind: kind}} = answer
      refute late_kind?(kind), "#{inspect(router)} answered #{inspect(kind)} for a refusal"
      assert kind == router.__failed__({:refused, [:actor_required]}, command).kind
      assert events(stream) == [], "#{inspect(router)} wrote on #{stream} for a refusal"
    end
  end

  # Test 17: the words of what a router's catch-all builds, and of what a
  # caller builds from a failed dispatch, never claim nothing was recorded.
  @claims ~r/did not reach|not recorded|was not written|could not be written|did not complete|nothing was recorded\z/i

  test "no catch-all of a router, nor a caller's error from a failed dispatch, says nothing was recorded" do
    for router <- routers() do
      command = command(router)

      for e <- [
            router.__failed__(:store_down, command),
            router.__failed__(:aggregate_execution_timeout, command)
          ] do
        refute e.meaning =~ @claims, "#{inspect(router)}: #{e.kind} says #{e.meaning}"

        refute (e.remedy || "") =~ ~r/\Aretry|\Atry again|\Atry once more/i,
               "#{inspect(router)}: #{e.kind} says #{e.remedy}"

        assert e.meaning =~ "may have been recorded"
      end

      late = router.__late__(command)
      assert late_kind?(late.kind)
      assert late.cause == :consistency_timeout
      assert late.remedy =~ "don't send it again"
    end

    # What callers build from a failed dispatch of their own.
    for e <- [
          Oneiroi.Gaia.Error.new(:gaia_session_unavailable, :gaia_test_late_session),
          Oneiroi.Gaia.Error.new(:gaia_report_recorded_late, :gaia_test_late_report),
          Oneiroi.Gaia.Error.new(:gaia_session_not_ready, :gaia_test_late_not_ready),
          Oneiroi.Nisaba.Error.new(:nisaba_not_recorded, :nisaba_test_late_record)
        ] do
      refute e.meaning =~ @claims, "#{e.kind} says #{e.meaning}"
    end
  end

  # The timeout `Oneiroi.Awaited` answers for an awaited handler that has
  # not handled the command's events in time: the same answer.
  test "an awaited handler past the timeout answers consistency_timeout, which the router answers as late" do
    Application.put_env(:commanded, :dispatch_consistency_timeout, 0)

    dispatched = fn _opts ->
      {:ok, %{aggregate_uuid: "x-1", aggregate_version: 1, events: [:e]}}
    end

    assert {:error, :consistency_timeout} =
             Oneiroi.Awaited.dispatch(dispatched, ["nobody_handles_this"])

    # Through a router whose command awaits an eventual handler by name.
    command = command(Oneiroi.Janus.Commands.Router)

    assert {:error, %{kind: :janus_recorded_late}} =
             Oneiroi.Janus.Commands.Router.dispatch_sited(command)

    assert events(Oneiroi.Janus.Commands.Router.__stream__(command)) != []
  end

  # Test 22.
  test "a router without failed/2, or without late/1, does not compile" do
    n = System.unique_integer([:positive])

    router = fn name, body ->
      """
      defmodule Oneiroi.RouterLateTest.#{name}#{n} do
        use Oneiroi.Router,
          aggregate: "Oneiroi.Gaia.Feedback",
          prefix: "late-test-#{name}-#{n}-",
          commands: "Oneiroi.Gaia.Commands",
          dispatching: ~w(FileFeedback)

        alias Oneiroi.Gaia.Error
        #{body}
      end
      """
    end

    failed =
      "defp failed(reason, _c), do: Error.caught(:gaia_dispatch_failed, :gaia_late_test_x, reason)"

    late =
      "defp late(_c), do: Error.caught(:gaia_recorded_late, :gaia_late_test_y, :consistency_timeout)"

    for {name, body, missing} <- [
          {"NoFailed", late, "failed/2"},
          {"NoLate", failed, "late/1"},
          {"Neither", "", "failed/2 or late/1"}
        ] do
      e = assert_raise CompileError, fn -> Code.compile_string(router.(name, body)) end
      assert Exception.message(e) =~ "does not define #{missing}"
    end

    assert [{_module, _}] = Code.compile_string(router.("Both", failed <> "\n" <> late))
  end

  # Test 23: plain `dispatch` (Commanded's, past the router's sited path)
  # is called in lib only where conventions §8 lists.
  @allowed %{
    "lib/oneiroi/gaia/handlers/household.ex" => 1,
    "lib/oneiroi/nisaba/ledgers.ex" => 1
  }

  test "plain dispatch is called in lib only from the places conventions §8 lists" do
    routers = MapSet.new(routers())

    found =
      for path <- Path.wildcard("lib/**/*.ex"),
          {:ok, ast} = Code.string_to_quoted(File.read!(path)),
          calls = plain_dispatches(ast, routers),
          calls > 0,
          into: %{},
          do: {path, calls}

    assert found == @allowed
  end

  # Remote calls `X.dispatch(...)` whose `X`, after the file's aliases, is
  # a router.
  defp plain_dispatches(ast, routers) do
    aliases = aliases(ast)

    {_ast, count} =
      Macro.prewalk(ast, 0, fn
        {{:., _, [{:__aliases__, _, parts}, :dispatch]}, _, args} = node, acc
        when is_list(args) and length(args) in [1, 2] ->
          module = resolve(parts, aliases)
          {node, if(MapSet.member?(routers, module), do: acc + 1, else: acc)}

        node, acc ->
          {node, acc}
      end)

    count
  end

  defp aliases(ast) do
    {_ast, acc} =
      Macro.prewalk(ast, %{}, fn
        {:alias, _, [{:__aliases__, _, parts}]} = node, acc ->
          {node, Map.put(acc, List.last(parts), Module.concat(parts))}

        {:alias, _, [{:__aliases__, _, parts}, [as: {:__aliases__, _, [as]}]]} = node, acc ->
          {node, Map.put(acc, as, Module.concat(parts))}

        {:alias, _, [{{:., _, [{:__aliases__, _, base}, :{}]}, _, leaves}]} = node, acc ->
          acc =
            Enum.reduce(leaves, acc, fn {:__aliases__, _, leaf}, acc ->
              Map.put(acc, List.last(leaf), Module.concat(base ++ leaf))
            end)

          {node, acc}

        node, acc ->
          {node, acc}
      end)

    acc
  end

  defp resolve([first | rest], aliases) do
    case Map.fetch(aliases, first) do
      {:ok, module} -> Module.concat([module | rest])
      :error -> Module.concat([first | rest])
    end
  end
end
