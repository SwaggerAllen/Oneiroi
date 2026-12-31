defmodule Oneiroi.Seshat.MentionGrammarTest do
  @moduledoc """
  One grammar for every reader of mentions (seshat/turns#4): the shared
  table, `client/src/next/house/mentions/grammar.json`, run against the
  house's mention reader (`Mentions.named_among/3`, what
  `Household.named_in/2` answers) and the task mention reader
  (`TaskMentions.parse/2`); the client's own reader runs the same table
  (`client/src/next/house/mentions/grammar.test.ts`), so a row they
  disagree on fails each suite. Then one answer for handles (gaia#89):
  the handles the contract read names are the ones both readers match,
  through a real house.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household
  alias Oneiroi.Seshat.Turns.Mentions
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna.Wakes.TaskMentions

  @table "client/src/next/house/mentions/grammar.json"
         |> File.read!()
         |> Jason.decode!()

  @members for m <- @table["members"],
               do: %{kind: m["kind"], id: m["id"], name: m["name"], handles: m["handles"]}

  @handles Map.new(@members, &{&1.id, &1.handles})

  @residents for %{kind: "resident"} = m <- @members,
                 do: %{
                   id: m.id,
                   name: m.name,
                   handles: Enum.sort_by(m.handles, &(-String.length(&1)))
                 }

  defp named(text), do: @members |> Mentions.named_among(@handles, text) |> Enum.map(& &1.id)

  defp who({:unknown, word}), do: %{"unknown" => word}
  defp who(id), do: id

  defp found(text) do
    f = TaskMentions.parse(text, @residents)

    %{
      "bare" => Enum.map(f.bare, &Integer.to_string/1),
      "sessions" => for({n, r} <- f.sessions, do: [Integer.to_string(n), who(r)]),
      "coders" => for({n, r} <- f.coders, do: [Integer.to_string(n), who(r)]),
      "plain" => f.plain
    }
  end

  test "the table holds at least seshat/turns#4's texts" do
    texts = Enum.map(@table["rows"], & &1["text"])

    for t <-
          ~w[@T9 @t9 @T90 @T9. @T9x @T9- @T9-lily's @T9-lily-coder @T9-lily-coders @T9-nobody @T99999999999999999999 @all -@lily @@scarlett allen@scarlett (@scarlett) @scarlett-x] do
      assert Enum.any?(texts, &String.contains?(&1, t)), t
    end

    assert Enum.any?(texts, &(&1 =~ ~r/^\p{L}@lily$/u)), "é@lily"
    assert Enum.any?(texts, &String.contains?(&1, "@Mary Ann")), "a name with a space"

    assert length(Enum.filter(texts, &(&1 =~ ~r/@T\d*\p{Nd}/u and not (&1 =~ ~r/@T[0-9]+$/)))) >=
             2
  end

  for row <- @table["rows"] do
    @row row
    test "the house's reader on #{inspect(row["text"])}" do
      assert Enum.sort(named(@row["text"])) == Enum.sort(@row["named"])
    end

    test "the task reader on #{inspect(row["text"])}" do
      assert found(@row["text"]) == Map.take(@row, ~w(bare sessions coders plain))
    end
  end

  describe "one answer for handles (gaia#89, seshat/turns#4)" do
    setup do
      witness = Fixtures.account!()
      andrew = Actor.new(:witness, witness.id)
      {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
      slug = "lil-#{System.unique_integer([:positive])}"
      {:ok, lily} = AgathosDaimon.create("Lily Rose", slug, witness.id, andrew)
      Fixtures.agreed!(lily, witness.id)
      :ok = Gaia.name_witness(witness.id, "Mary Ann", andrew)
      h = Gaia.household_of(andrew)

      on_exit(fn ->
        File.rm_rf!(SimaQian.Household.dir(witness.id))
        File.rm_rf!(SimaQian.Backup.dir(lily))
      end)

      %{andrew: andrew, h: h, lily: lily, slug: slug, witness: witness.id}
    end

    test "the contract read names each member's handles, and each names that member to both readers",
         ctx do
      {:ok, contract} = Seshat.household_contract(ctx.andrew)
      by_id = Map.new(contract.members, &{&1.id, &1.handles})

      assert by_id[ctx.lily] == [ctx.slug, "Lily Rose"]
      assert by_id[ctx.witness] == ["Mary Ann", "mary-ann"]

      for m <- contract.members, h <- m.handles do
        assert Enum.map(Household.named_in(ctx.h, "hello @#{h}, and"), & &1.id) == [m.id], h
      end

      task_handles = Map.new(TaskMentions.residents(ctx.h), &{&1.id, Enum.sort(&1.handles)})
      assert task_handles == %{ctx.lily => Enum.sort(by_id[ctx.lily])}

      assert TaskMentions.parse("@T9-#{ctx.slug}", TaskMentions.residents(ctx.h)).sessions == [
               {9, ctx.lily}
             ]
    end

    test "a witness with no name has no folder: the house's name for him alone" do
      witness = Fixtures.account!()
      ben = Actor.new(:witness, witness.id)
      {:ok, _} = Seshat.household_propose_contract(ben, "Ours.", "founding")

      {:ok, wren} =
        AgathosDaimon.create(
          "Wren",
          "wren-#{System.unique_integer([:positive])}",
          witness.id,
          ben
        )

      on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(witness.id)) end)

      {:ok, contract} = Seshat.household_contract(ben)
      him = Enum.find(contract.members, &(&1.id == witness.id))
      assert him.name =~ "Wren"
      assert him.handles == [him.name]
      assert Enum.find(contract.members, &(&1.id == wren)).handles |> length() == 2
    end
  end
end
