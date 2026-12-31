defmodule OneiroiWeb.HouseSearchExcerptsTest do
  @moduledoc "House search quotes the words around the hit in characters (seshat#80)."
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  @runs ~w(é — “ ” 😀 ⚜️)

  setup do
    account = Fixtures.account!()
    witness = Actor.new(:witness, account.id)
    {:ok, _} = Seshat.household_propose_contract(witness, "We share this house.", "founding")
    {:ok, _} = Seshat.household_name(witness, "nest#{System.unique_integer([:positive])}")
    resident = Fixtures.resident!(account)
    Fixtures.agreed!(resident.id, account.id)
    on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(account.id)) end)
    {:ok, witness: witness, me: Actor.new(:resident, resident.id)}
  end

  defp thread(ctx, title, body) do
    {:ok, %{path: path}} =
      Seshat.household_post(ctx.witness, %{
        "title" => title,
        "content" => body,
        "domains" => ["common-room"]
      })

    path
  end

  defp replies(ctx, bodies) do
    path = thread(ctx, "Plans", "This week")

    for {body, i} <- Enum.with_index(bodies) do
      # Stay within the house post quota.
      if i == 20, do: Clock.Fake.advance(86_401)

      {:ok, _} =
        Seshat.household_reply(ctx.witness, path, %{"content" => body})
    end
  end

  defp excerpts(ctx, term) do
    {:ok, %{results: hits}} = Seshat.household_search(ctx.me, term, "threads")
    Enum.map(hits, & &1.snippet)
  end

  defp surround(char, words) do
    run = String.duplicate(char, 200)
    run <> words <> run
  end

  test "a reply is cut on both sides of the hit", ctx do
    replies(ctx, Enum.map(@runs, &surround(&1, "laundry")))
    pieces = excerpts(ctx, "laundry")
    assert length(pieces) == length(@runs)

    for piece <- pieces do
      assert String.valid?(piece)
      assert piece =~ "laundry"
      assert String.length(piece) == 162
    end
  end

  # With four letters the old byte window left 60 before and 96 after,
  # both aligned for every run. Shift just one end at a time.
  defp alignments do
    for char <- @runs,
        n <- 0..3,
        pad = String.duplicate("x", n),
        words <- [pad <> "wash", "wash" <> pad],
        uniq: true,
        do: surround(char, words)
  end

  test "every alignment of either end leaves valid text", ctx do
    bodies = alignments()
    replies(ctx, bodies)
    pieces = excerpts(ctx, "wash")
    assert length(pieces) == length(bodies)

    for piece <- pieces do
      assert String.valid?(piece)
      assert piece =~ "wash"
    end
  end

  test "MCP returns the hits whole and through the answer pager", ctx do
    bodies = alignments()
    replies(ctx, bodies)
    {:ok, token} = AgathosDaimon.register_adapter(ctx.me.id, "claude-code", "brain", ctx.witness)
    configure(%{{:brain, :tool_grammar} => :nouns, {:brain, :tool_result_chars} => 30_000})
    args = %{action: "search", q: "wash"}
    whole = search(token, args)
    assert length(Regex.scan(~r/wash/, whole)) == length(bodies)
    first = search(token, Map.put(args, :from, 0))
    assert first =~ "from: 0"
    assert first =~ "wash"

    configure(%{{:brain, :tool_grammar} => :nouns, {:brain, :tool_result_chars} => 1_200})
    page = search(token, args)
    assert page =~ "wash"
    assert page =~ "The next page:"
  end

  defp search(token, args) do
    %{"result" => %{"isError" => false, "content" => [%{"text" => text}]}} =
      build_conn()
      |> put_req_header("authorization", "Bearer " <> token)
      |> post("/mcp", %{
        jsonrpc: "2.0",
        id: 1,
        method: "tools/call",
        params: %{name: "household", arguments: args}
      })
      |> json_response(200)

    text
  end

  test "à survives beside whitespace and in the query", ctx do
    replies(ctx, ["voilà la\u2003lessive"])

    for q <- ["lessive", "voilà", "voilà\u2003lessive"] do
      assert ["voilà la lessive…"] = excerpts(ctx, q)
    end
  end

  test "lowercase expansion before the hit cannot move it out of the excerpt", ctx do
    replies(ctx, [String.duplicate("İ", 200) <> "Merteuil"])
    assert [piece] = excerpts(ctx, "merteuil")
    assert piece =~ "Merteuil"
  end

  test "a title-only match quotes the opening 160 characters", ctx do
    thread(ctx, "Merteuil", String.duplicate("é", 200))
    assert [piece] = excerpts(ctx, "Merteuil")
    assert String.valid?(piece)
    assert piece == String.duplicate("é", 160)
  end

  test "plain text keeps its exact window and ellipses", ctx do
    replies(ctx, [surround("x", "Laundry")])

    assert excerpts(ctx, "laundry") == [
             "…" <> String.duplicate("x", 60) <> "Laundry" <> String.duplicate("x", 93) <> "…"
           ]
  end
end
