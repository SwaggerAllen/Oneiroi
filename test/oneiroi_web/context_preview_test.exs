defmodule OneiroiWeb.ContextPreviewTest do
  @moduledoc """
  The two witness reads of what the resident is given (kumbukumbu#38,
  brain#41): Memory's index as it stands now, and Chat's preview of the
  next turn, whole by default and, under the contract's term, with
  withheld words never on the wire; another account answered
  404 and an adapter's token refused before the controller.
  """
  use OneiroiWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Index
  alias Oneiroi.Kumbukumbu.Traversal
  alias Oneiroi.Nisaba.Provider.Fake, as: Model

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    Fixtures.declare_domains!(resident.id, account.id, ~w(intimate))
    id = resident.id
    actor = Actor.new(:witness, account.id)
    brain = Actor.new(:resident, id, "fake/model")
    {:ok, key} = Kumbukumbu.main_session(id, account.id, actor)

    conn =
      login(account)

    {:ok,
     conn: conn, id: id, key: key, account: account, actor: actor, brain: brain, at: Clock.now()}
  end

  defp capture!(ctx, key, ref) do
    :ok =
      Kumbukumbu.capture(
        ctx.id,
        key,
        ref,
        ctx.at,
        [%{role: :assistant, content: "a moment", sent_at: ctx.at, actor: ctx.brain}],
        ctx.brain
      )
  end

  defp bookmark!(ctx, key, ref, n, line) do
    {:ok, ^n} =
      Kumbukumbu.add_bookmark(ctx.id, %{session_key: key, anchor_ref: ref, line: line}, ctx.brain)
  end

  test "Memory's index is what is in front of every turn now (the pins) and how the rest are ranked, worded by the server",
       ctx do
    {:ok, ikey} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.account.id], ctx.actor)

    :ok = Kumbukumbu.tag_domain(ctx.id, ikey, "t-intimate", nil, "intimate", ctx.actor)

    capture!(ctx, ctx.key, "t-main")
    capture!(ctx, ikey, "t-intimate")
    bookmark!(ctx, ctx.key, "t-main", 1, "the garden")
    bookmark!(ctx, ikey, "t-intimate", 2, "the night we talked")
    bookmark!(ctx, ctx.key, "t-main", 3, "the heron")
    :ok = Kumbukumbu.pin_bookmark(ctx.id, 1, ctx.actor)

    budget = Oneiroi.Config.fetch!(:kumbukumbu, :index_tokens)

    assert %{
             "listed" => [1],
             "left_out" => 1,
             "elsewhere" => 1,
             "description" => description
           } = index = ctx.conn |> get("/v1/residents/#{ctx.id}/index") |> json_response(200)

    spec = OneiroiWeb.ApiSpec.spec()
    assert_schema(index, "IndexNow", spec)

    assert description =~ "under a budget of #{budget} tokens (a bound)"
    assert description =~ "1 pin in front of every turn, in the stable prefix."
    assert description =~ "ranked only where the conversation is in that domain"

    # Every row is unmarked: the tab never read last_indexed_at.
    rows = ctx.conn |> get("/v1/residents/#{ctx.id}/bookmarks") |> json_response(200)
    assert Enum.all?(rows, &is_nil(&1["last_indexed_at"]))
    for b <- rows, do: assert_schema(b, "Bookmark", spec)
  end

  test "an empty memory lists nothing and says so", ctx do
    assert %{"listed" => [], "left_out" => 0, "elsewhere" => 0, "description" => d} =
             ctx.conn |> get("/v1/residents/#{ctx.id}/index") |> json_response(200)

    assert d =~ "0 pins in front of every turn"
  end

  test "the preview answers every section whole by default, and under the contract's term withheld words are not on the wire",
       ctx do
    :ok = Oneiroi.Gaia.store_key(ctx.account.id, "sk-or-test", ctx.actor)
    :ok = AgathosDaimon.write_file(ctx.id, "SOUL.md", "# Soul\n\nCurious.", %{}, ctx.actor)
    Model.reply("I hear you.", for: ctx.id)
    on_exit(fn -> Model.clear(for: ctx.id) end)
    {:ok, %{turn_ref: ref}} = Oneiroi.Brain.turn(ctx.id, ctx.key, "hello", ctx.actor)

    bookmark!(ctx, ctx.key, ref, 1, "the heron")

    # Words the bookmark shares: common recall returns only what passes
    # its relevance bar (kumbukumbu#218).
    response =
      ctx.conn
      |> post("/v1/residents/#{ctx.id}/sessions/#{ctx.key}/preview", %{text: "hi, heron"})

    body = response.resp_body

    assert %{"description" => _, "compacts_first" => false, "sections" => sections} =
             preview = json_response(response, 200)

    spec = OneiroiWeb.ApiSpec.spec()
    assert_schema(preview, "ContextPreview", spec)

    # By default the preview is whole (the author's decision, round 44).
    by = Map.new(sections, &{&1["label"], &1})
    refute Map.has_key?(by, "honcho")
    assert %{"text" => "bookmark " <> index, "shown" => true} = by["index"]
    assert index =~ "bookmark/1 — the heron"
    assert %{"text" => "# SOUL.md" <> _, "shown" => true} = by["SOUL.md"]

    # Under the contract's term, withheld words are not on the wire.
    {:ok, version} =
      AgathosDaimon.propose_contract(
        ctx.id,
        %{"preview_withholds_words" => true},
        "",
        "keep it to what I read",
        ctx.actor
      )

    :ok = AgathosDaimon.agree_contract(ctx.id, version, "agreed", ctx.brain)

    response =
      ctx.conn
      |> post("/v1/residents/#{ctx.id}/sessions/#{ctx.key}/preview", %{text: "hi, heron"})

    refute response.resp_body =~ "the heron"
    withheld = json_response(response, 200)
    assert_schema(withheld, "ContextPreview", spec)
    by = withheld |> Map.fetch!("sections") |> Map.new(&{&1["label"], &1})
    assert %{"text" => nil, "shown" => false} = by["index"]
    assert %{"text" => "# SOUL.md" <> _, "shown" => true} = by["SOUL.md"]
    assert body =~ "the heron"
    assert %{"run" => false, "text" => nil} = by["madeleine"]
  end

  test "preview renders cited memories without committing a run or a return", ctx do
    capture!(ctx, ctx.key, "preview-anchor")
    {:ok, %{slug: slug}} = AgathosDaimon.fetch(ctx.id)
    bookmark!(ctx, ctx.key, "preview-anchor", 1, "The memory reached by citation")
    bookmark!(ctx, ctx.key, "preview-anchor", 2, "See #{slug}:bookmark/1")
    assert {:ok, source, _} = Kumbukumbu.bookmark(ctx.id, 2)
    configure(%{{:kumbukumbu, :index_tokens} => Index.tokens(Index.line(source))})
    assert %{included: [2]} = Kumbukumbu.index(ctx.id, ctx.key)

    # Common recall's line is its canonical citation and excerpt
    # (kumbukumbu#218): the budget holds that line of #2's alone.
    line = "bookmark #{slug}:bookmark/2 — See #{slug}:bookmark/1"
    configure(%{{:kumbukumbu, :index_tokens} => Index.tokens(line)})

    preview =
      ctx.conn
      # The draft names #2, so common recall returns it by its direct
      # evidence (kumbukumbu#218) and its citation reaches #1.
      |> post("/v1/residents/#{ctx.id}/sessions/#{ctx.key}/preview", %{
        text: "hello, #{slug}:bookmark/2"
      })
      |> json_response(200)

    assert %{"text" => text, "shown" => true} =
             Enum.find(preview["sections"], &(&1["label"] == "cited_memories"))

    assert text =~ "The memory reached by citation (cited by #2)"
    assert Traversal.get(ctx.id, 1) == nil
    assert Kumbukumbu.retrieval({:resident, ctx.id}, target: "bookmark/1") == []
  end

  test "the preview is the witness's: another account, another resident's session and a private session get 404, an adapter's token is refused",
       ctx do
    path = "/v1/residents/#{ctx.id}/sessions/#{ctx.key}/preview"
    other = Fixtures.account!()

    other_conn =
      login(other)

    assert %{"error" => %{"kind" => "agathos_daimon_not_witnessed"}} =
             other_conn |> post(path, %{}) |> json_response(404)

    assert other_conn |> get("/v1/residents/#{ctx.id}/index") |> json_response(404)

    {:ok, token} = AgathosDaimon.register_adapter(ctx.id, "claude-code", "brain", ctx.actor)

    adapter = fn conn -> put_req_header(conn, "authorization", "Bearer " <> token) end

    # An adapter's token opens the adapter contract's four paths and is
    # refused before any controller everywhere else (RequirePrincipal):
    # a 401 naming no principal, as on every account route.
    for refused <- [
          build_conn() |> adapter.() |> post(path, %{}),
          build_conn() |> adapter.() |> get("/v1/residents/#{ctx.id}/index")
        ] do
      assert %{"error" => %{"kind" => "gaia_not_a_principal"}} = json_response(refused, 401)
    end

    # A session of another resident the same account witnesses is not
    # this resident's next turn.
    second = Fixtures.resident!(ctx.account)
    {:ok, second_key} = Kumbukumbu.main_session(second.id, ctx.account.id, ctx.actor)

    assert %{"error" => %{"kind" => "no_such_session"}} =
             ctx.conn
             |> post("/v1/residents/#{ctx.id}/sessions/#{second_key}/preview", %{})
             |> json_response(404)

    {:ok, private} =
      Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.account.id], ctx.actor,
        private: true
      )

    assert %{"error" => %{"kind" => "kumbukumbu_session_private"}} =
             ctx.conn
             |> post("/v1/residents/#{ctx.id}/sessions/#{private}/preview", %{})
             |> json_response(404)
  end
end
