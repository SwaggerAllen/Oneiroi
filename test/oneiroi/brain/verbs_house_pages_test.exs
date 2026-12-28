defmodule Oneiroi.Brain.VerbsHousePagesTest do
  @moduledoc """
  A house page read under the verb grammar (brain/tools#10): the call at
  its foot is a verb call that opens the next page, and a noun call in
  what a member wrote stays as written. The page's header and foot are
  the platform's words; only the stored body is a record.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  @noun ~s{household (action: "read", path: "threads/x")}

  setup do
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", andrew)

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "the founding version")

    slug = "lily-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Lily", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    {:ok, chat} = Kumbukumbu.main_session(id, witness.id, andrew)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(id))
    end)

    turn = %{
      resident_id: id,
      session_key: chat,
      turn_ref: "t-house-pages",
      started_at: Clock.now(),
      resident: Actor.new(:resident, id, "fake/model")
    }

    configure(%{{:brain, :tool_grammar} => :verbs})
    {:ok, id: id, turn: turn}
  end

  defp exec(ctx, name, args) do
    {words, _turn} = Brain.execute_tool(name, Jason.encode!(args), ctx.turn, [])
    words
  end

  # On the house's sign-up sheet (gaia#70).
  defp in_turn(ctx, fun) do
    Clock.Fake.advance(1)
    actor = Actor.new(:resident, ctx.id)
    {:ok, %{turn: %{}}} = Seshat.household_register(actor)
    result = fun.()
    {:ok, _} = Seshat.household_turn_end(actor, false)
    result
  end

  defp post!(ctx, args) do
    said = in_turn(ctx, fn -> exec(ctx, "post", args) end)
    found = Regex.run(~r/(threads\/[a-z0-9-]+|design\/[a-z0-9-]+\.md)/, said)
    assert found, said
    List.last(found)
  end

  defp long(n), do: Enum.map_join(1..n, "\n", &"line #{&1} of a long one, #{@noun}")

  defp next_page!(said, target) do
    found =
      Regex.run(
        ~r/The next page: read\(target: "#{Regex.escape(target)}"[^)]*offset: (\d+)\)\.\)\z/,
        said
      )

    assert found, String.slice(said, -400, 400)
    [_, offset] = found
    refute String.slice(said, -400, 400) =~ ~s{household with action}
    String.to_integer(offset)
  end

  test "a cut house thread ends in the verb call for its next page; her noun call stays", ctx do
    thread = post!(ctx, %{"title" => "A long one", "text" => long(800)})
    first = exec(ctx, "read", %{"target" => thread})
    assert first =~ "line 1 of a long one, #{@noun}"
    offset = next_page!(first, thread)
    second = exec(ctx, "read", %{"target" => thread, "offset" => offset})
    refute second =~ "Not done", second
    assert second =~ @noun
  end

  test "a cut house document ends in the verb call for its next page; her noun call stays",
       ctx do
    doc =
      post!(ctx, %{
        "title" => "A long doc",
        "kind" => "design",
        "path" => "design/long-house.md",
        "text" => long(800)
      })

    first = exec(ctx, "read", %{"target" => "house:" <> doc})
    assert first =~ "line 1 of a long one, #{@noun}"
    offset = next_page!(first, "house:" <> doc)
    refute exec(ctx, "read", %{"target" => "house:" <> doc, "offset" => offset}) =~ "Not done"
  end

  test "a cut shelf ends in the verb call for its next page; a title stays as written", ctx do
    title = "Try #{@noun} first"
    # The household's post quota is 24 a day: a day passes every 20.
    for i <- 1..50 do
      if rem(i, 20) == 0, do: Clock.Fake.advance(86_400)
      post!(ctx, %{"title" => "Thread #{i}", "text" => "words #{i}"})
    end

    post!(ctx, %{"title" => title, "text" => "a short one"})

    shelf = exec(ctx, "list", %{"kind" => "house"})
    assert shelf =~ title

    found = Regex.run(~r/list\(kind: "house", offset: (\d+)\)\.\)\z/, shelf)
    assert found, String.slice(shelf, -400, 400)
    [_, offset] = found

    refute String.slice(shelf, -400, 400) =~ "household with action"

    refute exec(ctx, "list", %{"kind" => "house", "offset" => String.to_integer(offset)}) =~
             "Not done"
  end
end
