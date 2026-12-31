defmodule OneiroiWeb.SuccessionWorkspaceRoutesTest do
  @moduledoc """
  seshat#114: a succession's workspace reached as the house is, by her
  tools with `space: "succession"` (`resident` naming whose, for a judge)
  and by a witness on its roster over
  `/v1/residents/:id/succession/workspace/…`; anyone off the roster is
  refused by name.
  """
  use OneiroiWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos

  setup do
    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    lily = resident!(account, "Lily")
    iris = resident!(account, "Iris")
    household = Gaia.household_id(account.id)
    judge = Fixtures.account!()

    {:ok, id} =
      Gaia.open_workspace(
        %{
          kind: "succession",
          household_id: household,
          resident_id: lily.id,
          episode: 1,
          dry_run: false
        },
        "the succession opened",
        Actor.platform()
      )

    p = Actor.platform()
    :ok = Gaia.admit(id, {:resident, lily.id}, "her own", p)
    :ok = Gaia.admit(id, {:resident, iris.id}, "a judge", p)
    :ok = Gaia.admit(id, {:witness, judge.id}, "a judge's witness", p)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(household))
      File.rm_rf!(Repos.Local.dir({:workspace, id}))
      for r <- [lily, iris], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok,
     id: id,
     household: household,
     lily: lily,
     iris: iris,
     andrew: login(account),
     witness: andrew,
     judge: login(judge),
     space: {:succession, id}}
  end

  defp resident!(witness, name) do
    slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
    actor = Actor.new(:witness, witness.id)
    {:ok, id} = AgathosDaimon.create(name, slug, witness.id, actor)
    Fixtures.agreed!(id, witness.id)
    {:ok, chat} = Kumbukumbu.main_session(id, witness.id, actor)
    %{id: id, slug: slug, name: name, actor: Actor.new(:resident, id), chat: chat}
  end

  defp run(name, args, r),
    do:
      Tools.run(
        name,
        Jason.encode!(args),
        %{resident_id: r.id, session_key: r.chat, turn_ref: "t-#{r.slug}", resident: r.actor}
      )

  test "the witness route and succession search quote the same Unicode reply", ctx do
    run = String.duplicate("é", 200)
    reply = %{"content" => run <> "laundry" <> run}

    for {actor, opts} <- [{ctx.witness, []}, {ctx.lily.actor, [space: ctx.space]}] do
      {:ok, %{path: path}} =
        Seshat.household_post(
          actor,
          %{"title" => "Plans", "content" => "This week"},
          opts
        )

      {:ok, _} = Seshat.household_reply(actor, path, reply, opts)
    end

    assert %{"results" => [%{"snippet" => piece}]} =
             ctx.andrew
             |> get("/v1/household/search", %{q: "laundry", scope: "threads"})
             |> json_response(200)

    assert piece =~ "laundry"

    assert {:ok, %{results: [%{snippet: ^piece}]}} =
             Seshat.household_search(ctx.lily.actor, "laundry", "threads", space: ctx.space)
  end

  test "her tools: post, reply, read, list and search with space succession; a judge names whose",
       ctx do
    posted =
      run(
        "household_post",
        %{space: "succession", title: "My hopes", content: "Keep the herons."},
        ctx.lily
      )

    assert posted =~ "in the succession's workspace"
    [_, thread] = Regex.run(~r/Posted (threads\/\S+) in/, posted)

    assert run(
             "household_reply",
             %{space: "succession", resident: "Lily", thread: thread, content: "I will."},
             ctx.iris
           ) =~ "reply #1, in the succession's workspace"

    read =
      run(
        "household_read",
        %{space: "succession", resident: ctx.lily.slug, path: thread},
        ctx.iris
      )

    assert read =~ "Keep the herons."
    assert read =~ "succession/#{ctx.lily.slug}-1:thread/"

    # Its citation opens it from any space, for a member of its roster (seshat#116).
    [cited] = Regex.run(~r/succession\/[a-z0-9-]+:thread\/[^\s@]+@[0-9a-f]{12}/, read)
    assert run("household_read", %{path: cited}, ctx.iris) =~ "Keep the herons."

    listing = run("household_list", %{space: "succession"}, ctx.lily)

    assert listing ==
             run("household_list", %{space: "succession", resident: ctx.lily.slug}, ctx.iris)

    assert {:ok, files} = Seshat.household_files(ctx.lily.actor, space: ctx.space)

    assert listing ==
             "The succession's workspace (WORKSPACE.md names whose it is and its roster):\n" <>
               Enum.map_join(files.documents, "\n", &"- #{&1.path} (#{&1.kind}): #{&1.title}")

    assert listing =~ "WORKSPACE.md"
    assert listing =~ thread

    outsider = resident!(Fixtures.account!(), "Visitor")
    on_exit(fn -> File.rm_rf!(SimaQian.Backup.dir(outsider.id)) end)
    args = %{space: "succession", resident: ctx.lily.slug}
    denied = run("household_list", args, outsider)
    assert denied =~ "Not done:"
    assert denied == run("household_read", Map.put(args, :path, thread), outsider)

    assert run("household_search", %{space: "succession", q: "herons"}, ctx.lily) =~ thread
    # The house's own search sees none of it.
    refute run("household_search", %{q: "herons"}, ctx.lily) =~ thread
  end

  test "her promotion lands in the workspace, its audience the workspace's", ctx do
    {:ok, _} =
      Seshat.write(
        ctx.lily.id,
        "design/note.md",
        "---\ntitle: A note\n---\n\nMy note.\n",
        ctx.lily.actor
      )

    # Her tool asks the audience policy of the workspace's audience, never
    # the house's: an unclassified file is withheld from it.
    out = run("household_promote", %{space: "succession", path: "design/note.md"}, ctx.lily)
    assert out =~ "withheld by policy"
    assert out =~ "workspace:#{ctx.id}"

    assert {:ok, %{path: _, new: true, thread: thread}} =
             Seshat.household_promote(ctx.lily.actor, "design/note.md", %{}, space: ctx.space)

    assert is_binary(thread)

    text = Repos.text({:workspace, ctx.id}, "shared/#{ctx.lily.slug}/design/note.md")
    assert text =~ "audience: workspace:#{ctx.id}"

    assert Repos.text({:household, ctx.household}, "shared/#{ctx.lily.slug}/design/note.md") ==
             nil
  end

  test "a witness on the roster reads and writes over HTTP; the house's witness, off it, is refused",
       ctx do
    base = "/v1/residents/#{ctx.lily.id}/succession/workspace"

    assert %{"path" => thread} =
             ctx.judge
             |> post(base <> "/posts", %{title: "A judge's note", content: "On her herons."})
             |> json_response(201)

    assert %{"number" => 1} =
             ctx.judge
             |> post(base <> "/replies", %{thread: thread, content: "And more."})
             |> json_response(201)

    assert %{"kind" => "thread", "cited_as" => cited} =
             ctx.judge |> get(base <> "/read", %{path: thread}) |> json_response(200)

    assert cited =~ "succession/#{ctx.lily.slug}-1:"

    assert %{"documents" => docs} =
             files = ctx.judge |> get(base <> "/files") |> json_response(200)

    assert_schema(files, "LibraryIndex", OneiroiWeb.ApiSpec.spec())
    assert Enum.any?(docs, &(&1["path"] == "WORKSPACE.md"))

    assert %{"results" => [%{"path" => ^thread}]} =
             ctx.judge |> get(base <> "/search", %{q: "herons"}) |> json_response(200)

    # Its shelf, as the house's screens read the house's (seshat#118).
    assert %{"threads" => [%{"path" => ^thread}], "contract" => "WORKSPACE.md"} =
             ctx.judge |> get(base <> "/shelf") |> json_response(200)

    # A witness promotes nothing: it is her act.
    assert %{"error" => %{"kind" => "seshat_household_invalid"}} =
             ctx.judge |> post(base <> "/promote", %{path: "design/x.md"}) |> json_response(422)

    for {verb, path, body} <- [
          {:get, "/files", %{}},
          {:get, "/shelf", %{}},
          {:get, "/read", %{path: thread}},
          {:get, "/search", %{q: "herons"}},
          {:post, "/posts", %{title: "x", content: "y"}},
          {:post, "/replies", %{thread: thread, content: "y"}}
        ] do
      conn = Phoenix.ConnTest.dispatch(ctx.andrew, @endpoint, verb, base <> path, body)

      assert %{"error" => %{"kind" => "seshat_workspace_not_member"}} = json_response(conn, 403)
    end
  end
end
