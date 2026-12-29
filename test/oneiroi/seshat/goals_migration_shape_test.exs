defmodule Oneiroi.Seshat.GoalsMigrationShapeTest do
  @moduledoc """
  The migration on GOALS.md's real shape (kumbukumbu/memory#11, task #64's
  64.10 review, A.1 to A.5): a title and its comment, paragraphs and
  bullets wrapped at about 72 columns, nested groups, and two of her marks
  in one section beside a line an earlier version of his wrote. Invented
  residents only.
  """
  use Oneiroi.DataCase, async: true
  alias Oneiroi.{Actor, AgathosDaimon, Fixtures}
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Seshat.Library.Goals
  alias Oneiroi.Seshat.Library.NounBook

  setup do
    a = Fixtures.account!()
    w = Actor.new(:witness, a.id)
    r = Fixtures.resident!(a)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(r.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    her = Actor.new(:resident, r.id, "fake/model")
    {:ok, id: r.id, name: elem(AgathosDaimon.fetch(r.id), 1).name, w: w, her: her}
  end

  defp goals!(c, content),
    do: :ok = AgathosDaimon.write_file(c.id, "GOALS.md", content, %{origin: "authored"}, c.w)

  defp docs(c), do: elem(NounBook.read(c.id, :resident), 0)
  defp named(c, name), do: Enum.find(docs(c), &(&1.name == name))
  defp rendered(c), do: elem(AgathosDaimon.file(c.id, "GOALS.md"), 1).content
  defp parts(doc), do: Enum.map(doc.statement, &{&1["part"], &1["text"]})
  defp framing(c), do: Goals.framing(elem(NounBook.load(c.id), 0))

  # His earlier version: the Oneiroi section holds one line of his.
  defp earlier(name) do
    real(name)
    |> String.replace(
      ~r/The current work.*?amend freely\.\]\n/s,
      "Andrew keeps the release calendar himself.\n"
    )
  end

  defp real(name) do
    """
    # GOALS

    <!-- Kept by Sam; Lily keeps the rendering. Wrapped at about seventy-
    two columns, as he writes it. -->

    These are the things Sam is working toward, roughly in the order of
    how much of his week they take.

    ## Projects

    ### Haven

    A small house in the hills where the family can gather on weekends,
    why we keep saving at all, paid for without any debt.

    Done looks like: the keys in hand, the mortgage at zero, and the
    first winter spent there without anyone sleeping on the floor of the
    living room.

    ### Catapult

    A press for small books, printed and bound by hand in the garage.

    Resolution (2026-10-28): Catapult pauses until spring; the press
    stays oiled, status unchanged, and nothing new is promised.

    ### Oneiroi

    The current work (from David) is the platform for residents and
    their witnesses, built in the open;
    why it matters is written in the spec.

    Each resident keeps her own memory, and the household reads only
    what it is given.
    [Entry added by #{name} at Sam's request]

    Andrew keeps the release calendar himself.

    Status: the first release is out and the household runs on it,
    week by week. [Entry added by #{name} at Sam's request; amend freely.]

    ## Goals

    - Public discourse where the voices belong to real people, not to
      the loudest accounts
    - Keep Sundays free

    ## Life outside the projects

    Family first, then the sea. Everything above bends around
    that.
    """
  end

  test "A.1 to A.5: the real file's shape migrates into whole parts, true names and kinds", c do
    file = real(c.name)
    goals!(c, earlier(c.name))
    Clock.Fake.advance(60)
    goals!(c, file)
    assert :ok = Goals.migrate(c.id)

    # 2: the title and its comment are his framing, not a goal named GOALS.
    kinds = docs(c) |> Enum.map(&{&1.name, &1.kind}) |> Enum.sort()

    # 3 and 4: bullets named by the whole item; the nearest group decides.
    assert kinds == [
             {"Catapult", "project"},
             {"Haven", "project"},
             {"Keep Sundays free", "goal"},
             {"Oneiroi", "project"},
             {"Public discourse where the voices belong to real people, not to the loudest accounts",
              "goal"}
           ]

    assert Enum.map_join(framing(c), & &1["text"]) =~ "# GOALS\n\n<!-- Kept by Sam"
    assert Enum.any?(framing(c), &(&1["text"] =~ "seventy-\ntwo columns"))

    # 1: a part is a whole paragraph; its opening words decide its type.
    assert parts(named(c, "Haven")) == [
             {"what",
              "A small house in the hills where the family can gather on weekends,\nwhy we keep saving at all, paid for without any debt.\n\n"},
             {"done",
              "Done looks like: the keys in hand, the mortgage at zero, and the\nfirst winter spent there without anyone sleeping on the floor of the\nliving room.\n"}
           ]

    # No special case: the resolution migrates as his, a part of its own.
    assert parts(named(c, "Catapult")) == [
             {"what", "A press for small books, printed and bound by hand in the garage.\n\n"},
             {"what",
              "Resolution (2026-10-28): Catapult pauses until spring; the press\nstays oiled, status unchanged, and nothing new is promised.\n"}
           ]

    assert parts(
             named(
               c,
               "Public discourse where the voices belong to real people, not to the loudest accounts"
             )
           ) ==
             [
               {"what",
                "- Public discourse where the voices belong to real people, not to\n  the loudest accounts\n"}
             ]

    # 5: each mark reaches back to the one before it or the heading; the
    # line his earlier version wrote stays his.
    oneiroi = named(c, "Oneiroi")
    assert parts(oneiroi) == [{"what", "Andrew keeps the release calendar himself.\n\n"}]

    offered = Enum.map(oneiroi.offers, &{&1["line_part"], &1["text"]})

    assert offered == [
             {"what",
              "The current work (from David) is the platform for residents and\ntheir witnesses, built in the open;\nwhy it matters is written in the spec.\n\n"},
             {"what",
              "Each resident keeps her own memory, and the household reads only\nwhat it is given.\n[Entry added by #{c.name} at Sam's request]\n\n"},
             {"status",
              "Status: the first release is out and the household runs on it,\nweek by week. [Entry added by #{c.name} at Sam's request; amend freely.]\n"}
           ]

    {rows, _} = NounBook.load(c.id)
    summary = Enum.find(rows, &(&1["op"] == "migrated"))["lines"]
    assert Enum.sort(summary) == Enum.sort(Enum.map(oneiroi.offers, & &1["id"]))

    # The rendering is the file minus exactly the offered lines.
    assert rendered(c) ==
             Enum.reduce(oneiroi.offers, file, &String.replace(&2, &1["text"], "", global: false))
  end

  test "A.4: every open group heading is rendered, and the nearest one decides the kind", c do
    file = """
    # Goals

    ## Projects

    ### Lantern

    A lamp for the night market.

    ## Someday

    ### Sail

    Learn to sail before the boat needs paint.
    """

    goals!(c, file)
    assert :ok = Goals.migrate(c.id)
    assert {named(c, "Lantern").kind, named(c, "Sail").kind} == {"project", "goal"}
    assert rendered(c) == file
  end

  test "A.5: one mark reaches back to the heading over paragraphs of the same version", c do
    file =
      "# Projects\n\n## Lantern\n\nA lamp for the night market.\n\nWicks from the coast.\n[Entry added by #{c.name} at Sam's request]\n\n## Harbor\n\nA boat shed.\n"

    goals!(c, file)
    assert :ok = Goals.migrate(c.id)
    assert named(c, "Lantern").statement == []
    assert length(named(c, "Lantern").offers) == 2
    assert parts(named(c, "Harbor")) == [{"what", "A boat shed.\n"}]
    assert rendered(c) == "# Projects\n\n## Harbor\n\nA boat shed.\n"
  end

  test "A.1: a paragraph is split where the author changes, and only there", c do
    goals!(c, "# Projects\n\n## Lantern\n\nA lamp for the night market,\nlit by hand.\n")
    Clock.Fake.advance(60)

    :ok =
      AgathosDaimon.write_file(
        c.id,
        "GOALS.md",
        "# Projects\n\n## Lantern\n\nA lamp for the night market,\nlit by hand.\nWicks come from the coast.\n",
        %{},
        c.her
      )

    assert :ok = Goals.migrate(c.id)
    lantern = named(c, "Lantern")
    assert parts(lantern) == [{"what", "A lamp for the night market,\nlit by hand.\n"}]
    assert Enum.map(lantern.offers, & &1["text"]) == ["Wicks come from the coast.\n"]

    assert rendered(c) ==
             "# Projects\n\n## Lantern\n\nA lamp for the night market,\nlit by hand.\n"
  end

  test "A.5: a mark reaches no further back than the mark before it", c do
    goals!(
      c,
      "# Projects\n\n## Lantern\n\nWicks from the coast.\n[Entry added by #{c.name} at Sam's request]\n"
    )

    Clock.Fake.advance(60)

    file =
      "# Projects\n\n## Lantern\n\nA lamp for the night market.\n\nWicks from the coast.\n[Entry added by #{c.name} at Sam's request]\n\nGlass is cheaper in May.\n[Entry added by #{c.name} at Sam's request]\n"

    goals!(c, file)
    assert :ok = Goals.migrate(c.id)
    lantern = named(c, "Lantern")
    assert parts(lantern) == [{"what", "A lamp for the night market.\n\n"}]
    assert length(lantern.offers) == 2
    assert rendered(c) == "# Projects\n\n## Lantern\n\nA lamp for the night market.\n\n"
  end
end
