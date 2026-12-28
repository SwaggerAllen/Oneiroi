defmodule Oneiroi.Seshat.GoalsPrivacyTest do
  @moduledoc """
  Privacy of his goal and project words through every path that writes
  them (kumbukumbu/memory#9, task #64 revision B.6 and B.7): a part's
  noun citations are computed from its text on every path and kept
  through a revision, a part citing an unreachable noun is absent whole
  (framing included), and a revision keeps the replaced version's domain
  unless he names another. Invented residents only.
  """
  use Oneiroi.DataCase, async: true
  alias Oneiroi.{Actor, AgathosDaimon, Fixtures, Kumbukumbu, SimaQian}
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Seshat.Library.Goals
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.Seshat.Library.Nouns
  alias Oneiroi.Seshat.Library.NounView

  @sam """
  Sam's goals, as he keeps them.

  # Projects

  ## Harbor

  A boat shed that pays for everything else.
  Done looks like: the shed earns its rent.

  # Life outside the projects

  Family first, then the sea.
  """

  @said %{
    "start" => "Harbor needs a new roof before the storms.",
    "secret" => "I want to stay sober through the launch."
  }

  setup do
    a = Fixtures.account!()
    w = Actor.new(:witness, a.id)
    r = Fixtures.resident!(a)
    Fixtures.declare_domains!(r.id, a.id, ~w(secrets recovery))
    her = Actor.new(:resident, r.id, "fake/model")
    {:ok, key} = Kumbukumbu.main_session(r.id, a.id, w)
    {:ok, dir} = SimaQian.repository_dir(r.id)
    on_exit(fn -> File.rm_rf!(dir) end)

    for {ref, domain} <- [{"start", nil}, {"secret", "secrets"}] do
      :ok = Kumbukumbu.tag_domain(r.id, key, ref, nil, domain, w)
      capture!(r.id, key, ref, @said[ref], w, her)
    end

    {:ok,
     id: r.id,
     slug: r.slug,
     her: her,
     w: w,
     account: a.id,
     key: key,
     house: Kumbukumbu.audience("household", a.id),
     recovery: [%{"domain" => "recovery", "person" => "account:" <> a.id}],
     turn: fn ref -> "transcript/#{key}/#{ref}" end}
  end

  defp capture!(id, key, ref, said, w, her) do
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        id,
        key,
        ref,
        at,
        [
          %{role: :user, content: said, sent_at: at, actor: w},
          %{role: :assistant, content: "Heard: #{ref}", sent_at: at, actor: her}
        ],
        her
      )
  end

  # ---- helpers ----

  defp migrate!(c) do
    :ok = AgathosDaimon.write_file(c.id, "GOALS.md", @sam, %{origin: "authored"}, c.w)
    assert :ok = Goals.migrate(c.id)
  end

  defp docs(c, reader), do: elem(NounBook.read(c.id, reader), 0)
  defp named(c, name, reader \\ :resident), do: Enum.find(docs(c, reader), &(&1.name == name))
  defp named_by(c, noun, reader \\ :resident), do: NounView.find(docs(c, reader), noun)
  defp part(doc, kind), do: Enum.find(doc.statement, &(&1["part"] == kind))

  defp his(c, op, fields) do
    assert {:ok, rows} = Nouns.write(c.id, Map.put(fields, "op", op), c.w)
    rows
  end

  defp her(c, op, fields) do
    assert {:ok, rows} = Nouns.write(c.id, Map.put(fields, "op", op), c.her)
    rows
  end

  # A goal only her dyad reaches: named from a secrets turn, his words in
  # recovery.
  defp sober!(c) do
    [create | _] =
      her(c, "create", %{
        "text" => "Stay sober through the launch",
        "kind" => "goal",
        "source" => c.turn.("secret")
      })

    his(c, "state", %{
      "noun" => create["noun"],
      "part" => "what",
      "text" => "Stay sober through the launch",
      "domain" => "recovery"
    })

    create["noun"]
  end

  defp cite(c, noun), do: "#{c.slug}:#{noun}"

  defp cited_back?(c, noun, from),
    do: Enum.any?(named_by(c, noun).backlinks, &(&1.noun == from))

  defp listed!(c, entry) do
    {rows, _} = NounBook.load(c.id)
    his(c, "list", %{"entries" => Goals.list(rows) ++ [entry]})
  end

  # ---- B.6: links on every path ----

  test "his widening a part that cites an unreachable goal keeps it absent, and its backlink",
       c do
    migrate!(c)
    harbor = named(c, "Harbor")
    sober = sober!(c)

    [row] =
      his(c, "state", %{
        "noun" => harbor.noun,
        "part" => "why",
        "text" => "So I can keep #{cite(c, sober)} in view",
        "domain" => "recovery"
      })

    his(c, "domain", %{"noun" => harbor.noun, "part" => row["id"], "domain" => "common_room"})
    assert part(named(c, "Harbor"), "why")["labels"] == [%{"kind" => "common_room"}]
    refute Jason.encode!(named(c, "Harbor", c.house)) =~ "So I can keep"
    refute Goals.render(c.id, c.house) =~ "So I can keep"
    assert Goals.render(c.id) =~ "So I can keep"
    assert cited_back?(c, sober, harbor.noun)
  end

  test "an accepted wording citing an unreachable goal is absent, its proposal too, with its backlink",
       c do
    migrate!(c)
    harbor = named(c, "Harbor")
    sober = sober!(c)
    what = part(harbor, "what")

    [p] =
      her(c, "propose_wording", %{
        "noun" => harbor.noun,
        "part" => what["id"],
        "text" => "A boat shed that shelters #{cite(c, sober)}."
      })

    assert p["links"] == [sober]
    his(c, "answer_wording", %{"noun" => harbor.noun, "part" => p["id"], "accept" => true})
    assert part(named(c, "Harbor"), "what")["text"] =~ "shelters"
    refute Jason.encode!(named(c, "Harbor", c.house)) =~ "shelters"
    refute Goals.render(c.id, c.house) =~ "shelters"
    assert cited_back?(c, sober, harbor.noun)
  end

  test "a link he named apart from the text is kept through his revision and an accepted wording",
       c do
    migrate!(c)
    harbor = named(c, "Harbor")
    sober = sober!(c)

    [row] =
      his(c, "state", %{
        "noun" => harbor.noun,
        "part" => "why",
        "text" => "So I can keep it in view",
        "links" => [sober]
      })

    [_, revised] =
      his(c, "state", %{
        "noun" => harbor.noun,
        "part" => "why",
        "text" => "So I keep it in view",
        "revises" => row["id"]
      })

    assert revised["links"] == [sober]

    [p] =
      her(c, "propose_wording", %{
        "noun" => harbor.noun,
        "part" => revised["id"],
        "text" => "So that I keep it in view"
      })

    [_, _, accepted] =
      his(c, "answer_wording", %{"noun" => harbor.noun, "part" => p["id"], "accept" => true})

    assert accepted["links"] == [sober]
    refute Jason.encode!(named(c, "Harbor", c.house)) =~ "keep it in view"
    assert cited_back?(c, sober, harbor.noun)
  end

  test "his rewrite of a candidate citing an unreachable goal is absent, with its backlink", c do
    migrate!(c)
    sober = sober!(c)

    [create | _] =
      her(c, "create", %{"text" => "Roof", "kind" => "goal", "source" => c.turn.("start")})

    [cand] =
      her(c, "candidate", %{
        "noun" => create["noun"],
        "text" => @said["start"],
        "source" => c.turn.("start")
      })

    [_, s] =
      his(c, "rewrite", %{
        "noun" => create["noun"],
        "part" => cand["id"],
        "text" => "Fix the roof, for #{cite(c, sober)}"
      })

    assert s["links"] == [sober]
    refute Jason.encode!(named_by(c, create["noun"], c.house)) =~ "Fix the roof"
    assert cited_back?(c, sober, create["noun"])
  end

  test "his confirming a candidate that cites an unreachable goal makes a part absent from the house",
       c do
    sober = sober!(c)
    quote = "I will keep #{cite(c, sober)} first."
    capture!(c.id, c.key, "cites", quote, c.w, c.her)

    [create | _] =
      her(c, "create", %{
        "text" => "Keep it first",
        "kind" => "goal",
        "source" => c.turn.("start")
      })

    [cand] =
      her(c, "candidate", %{
        "noun" => create["noun"],
        "text" => quote,
        "source" => c.turn.("cites")
      })

    [_, s] = his(c, "confirm", %{"noun" => create["noun"], "part" => cand["id"]})
    assert s["links"] == [sober]
    assert cited_back?(c, sober, create["noun"])
    refute Jason.encode!(named_by(c, create["noun"], c.house)) =~ "keep"
  end

  test "his adopting an offered line that cites an unreachable goal makes a part absent from the house",
       c do
    sober = sober!(c)
    :ok = AgathosDaimon.write_file(c.id, "GOALS.md", @sam, %{origin: "authored"}, c.w)
    line = "[Added by the resident: mind #{cite(c, sober)}.]\n"

    with_hers =
      String.replace(
        @sam,
        "Done looks like: the shed earns its rent.\n",
        "Done looks like: the shed earns its rent.\n" <> line
      )

    :ok = AgathosDaimon.write_file(c.id, "GOALS.md", with_hers, %{}, c.her)
    assert :ok = Goals.migrate(c.id)
    harbor = named(c, "Harbor")
    [offer] = harbor.offers
    [_, s] = his(c, "adopt", %{"noun" => harbor.noun, "part" => offer["id"]})
    assert s["links"] == [sober]
    assert cited_back?(c, sober, harbor.noun)
    refute Goals.render(c.id, c.house) =~ "mind"
    assert Goals.render(c.id) =~ "mind"
  end

  test "his framing citing an unreachable goal is absent from an audience's rendering", c do
    migrate!(c)
    sober = sober!(c)
    [f, %{"op" => "list"}] = his(c, "framing", %{"text" => "Days around #{cite(c, sober)}.\n"})
    assert f["links"] == [sober]
    listed!(c, %{"framing" => f["statement"]})
    refute Goals.render(c.id, c.house) =~ "Days around"
    assert Goals.render(c.id, c.house) =~ "Family first"
    assert Goals.render(c.id) =~ "Days around"
  end

  test "his framing keeps a link he named apart from its text through a revision", c do
    migrate!(c)
    sober = sober!(c)

    [f, %{"op" => "list"}] =
      his(c, "framing", %{"text" => "Days around it.\n", "links" => [sober]})

    listed!(c, %{"framing" => f["statement"]})

    [_, v] = his(c, "framing", %{"text" => "Days around it all.\n", "revises" => f["statement"]})
    assert v["links"] == [sober]
    refute Goals.render(c.id, c.house) =~ "Days around"
    assert Goals.render(c.id) =~ "Days around it all"
  end

  test "a citation that resolves to nothing is refused on his framing and her proposal", c do
    migrate!(c)
    harbor = named(c, "Harbor")
    ghost = cite(c, "noun/" <> Ecto.UUID.generate())

    assert {:error, _} = Nouns.write(c.id, %{"op" => "framing", "text" => ghost}, c.w)

    assert {:error, _} =
             Nouns.write(
               c.id,
               %{
                 "op" => "propose_wording",
                 "noun" => harbor.noun,
                 "part" => part(harbor, "what")["id"],
                 "text" => ghost
               },
               c.her
             )
  end

  # ---- B.7: a revision keeps its domain ----

  test "his change to a recovery part keeps it in recovery unless he names another domain", c do
    migrate!(c)
    harbor = named(c, "Harbor")

    [row] =
      his(c, "state", %{
        "noun" => harbor.noun,
        "part" => "why",
        "text" => "So I stay sober through it.\n",
        "domain" => "recovery"
      })

    [_, typo] =
      his(c, "state", %{
        "noun" => harbor.noun,
        "part" => "why",
        "text" => "So I stay sober through it all.\n",
        "revises" => row["id"]
      })

    assert typo["labels"] == c.recovery
    refute Goals.render(c.id, c.house) =~ "sober"
    refute Jason.encode!(named(c, "Harbor", c.house)) =~ "sober"

    [_, named_wider] =
      his(c, "state", %{
        "noun" => harbor.noun,
        "part" => "why",
        "text" => "So I stay steady through it all.\n",
        "revises" => typo["id"],
        "domain" => "common_room"
      })

    assert named_wider["labels"] == [%{"kind" => "common_room"}]
    assert Goals.render(c.id, c.house) =~ "steady"
  end

  test "his change to a recovery framing part keeps it in recovery", c do
    migrate!(c)

    [f, %{"op" => "list"}] =
      his(c, "framing", %{"text" => "Meetings on Tuesdays.\n", "domain" => "recovery"})

    listed!(c, %{"framing" => f["statement"]})

    [_, v] =
      his(c, "framing", %{"text" => "Meetings on Thursdays.\n", "revises" => f["statement"]})

    assert v["labels"] == c.recovery
    refute Goals.render(c.id, c.house) =~ "Meetings"
    assert Goals.render(c.id) =~ "Thursdays"
  end

  # ---- third round, 1: his narrowing is where every framing act starts ----

  test "a migrated framing part he narrowed stays narrowed through a change; widening it is a new version",
       c do
    migrate!(c)
    {rows, _} = NounBook.load(c.id)
    [f] = Enum.filter(Goals.framing(rows), &(&1["text"] =~ "Family first"))
    assert f["labels"] == [%{"kind" => "common_room"}]

    assert [%{"op" => "narrow"}] = his(c, "domain", %{"part" => f["id"], "domain" => "recovery"})
    refute Goals.render(c.id, c.house) =~ "Family first"

    # A typo fixed with Change, naming no domain.
    [_, v] =
      his(c, "framing", %{"text" => "Family first, then the boat.\n", "revises" => f["statement"]})

    assert v["labels"] == c.recovery
    refute Goals.render(c.id, c.house) =~ "Family first"
    assert Goals.render(c.id) =~ "Family first, then the boat."

    # Every framing read gives the version his narrowing left it.
    {rows, _} = NounBook.load(c.id)
    assert Enum.find(Goals.framing_all(rows), &(&1["id"] == f["id"]))["labels"] == c.recovery

    # Narrowing the new version, then widening it: the widening is a new
    # version, never a narrowing in place.
    assert [%{"op" => "narrow"}] =
             his(c, "domain", %{"part" => v["id"], "domain" => "recovery"})

    [marker, wide] = his(c, "domain", %{"part" => v["id"], "domain" => "common_room"})
    assert marker["op"] == "revised" and marker["labels"] == c.recovery
    assert wide["op"] == "framing" and wide["id"] != v["id"] and wide["widened"] == true
    assert wide["labels"] == [%{"kind" => "common_room"}]
    assert Goals.render(c.id, c.house) =~ "Family first, then the boat."
  end

  test "a narrowed migrated framing part widened at once is a new version", c do
    migrate!(c)
    {rows, _} = NounBook.load(c.id)
    [f] = Enum.filter(Goals.framing(rows), &(&1["text"] =~ "Family first"))
    his(c, "domain", %{"part" => f["id"], "domain" => "recovery"})

    assert [%{"op" => "revised"}, %{"op" => "framing"} = wide] =
             his(c, "domain", %{"part" => f["id"], "domain" => "common_room"})

    assert wide["id"] != f["id"]
    assert Goals.render(c.id, c.house) =~ "Family first"
  end

  # ---- third round, 4: the migration's links come from the text ----

  test "migrated lines citing an existing noun link it; a citation of a missing noun links nothing",
       c do
    sober = sober!(c)
    ghost = cite(c, "noun/" <> Ecto.UUID.generate())

    his_file = """
    Sam's goals, around #{cite(c, sober)}.

    # Projects

    ## Harbor

    A boat shed that pays for everything else.
    Done looks like: the shed earns its rent, past #{cite(c, sober)}.

    ## Lantern

    A lamp, as #{ghost} said.

    # Life outside the projects

    Family first, then the sea, says #{ghost}.
    """

    :ok = AgathosDaimon.write_file(c.id, "GOALS.md", his_file, %{origin: "authored"}, c.w)

    hers =
      String.replace(
        his_file,
        "past #{cite(c, sober)}.\n",
        "past #{cite(c, sober)}.\n\nAsk around #{cite(c, sober)} about the roof.\n[Added by the resident at Sam's request.]\n"
      )

    :ok = AgathosDaimon.write_file(c.id, "GOALS.md", hers, %{}, c.her)
    assert :ok = Goals.migrate(c.id)

    {rows, _} = NounBook.load(c.id)

    by_text = fn words ->
      Enum.find(rows, &(&1["migration"] && is_binary(&1["text"]) && &1["text"] =~ words))
    end

    assert by_text.("earns its rent")["links"] == [sober]
    assert %{"op" => "observe", "offer" => true, "links" => [^sober]} = by_text.("about the roof")
    assert by_text.("Sam's goals")["links"] == [sober]
    assert by_text.("A lamp, as")["links"] == []
    assert by_text.("Family first")["links"] == []

    house = Goals.render(c.id, c.house)
    refute house =~ "earns its rent"
    refute house =~ "Sam's goals"
    assert house =~ "A boat shed"
    assert house =~ "A lamp, as"
    assert house =~ "Family first"

    dyad = Goals.render(c.id)
    assert dyad =~ "earns its rent"
    assert dyad =~ "Sam's goals"
    assert dyad =~ "A lamp, as"
    assert dyad =~ "Family first"

    assert cited_back?(c, sober, named(c, "Harbor").noun)
  end

  # ---- fourth round, 1: widening carries the version's own links ----

  defp ghost_file(c, cited) do
    """
    Sam's goals.

    # Projects

    ## Harbor

    A boat shed that pays for everything else.
    Done looks like: the shed earns its rent, says #{cited}.

    # Life outside the projects

    Family first, then the sea, says #{cited}.
    """
    |> then(&AgathosDaimon.write_file(c.id, "GOALS.md", &1, %{origin: "authored"}, c.w))
  end

  defp rent(c, reader \\ :resident),
    do: Enum.find(named(c, "Harbor", reader).statement, &(&1["text"] =~ "earns its rent"))

  defp family(c) do
    {rows, _} = NounBook.load(c.id)
    Enum.find(Goals.framing(rows), &(&1["text"] =~ "Family first"))
  end

  test "a migrated part citing a missing noun, narrowed then widened, is still read by the two of them and the household",
       c do
    ghost = cite(c, "noun/" <> Ecto.UUID.generate())
    :ok = ghost_file(c, ghost)
    assert :ok = Goals.migrate(c.id)
    harbor = named(c, "Harbor").noun

    # His statement part.
    part = rent(c)
    assert part["links"] == []

    assert [%{"op" => "narrow"}] =
             his(c, "domain", %{"noun" => harbor, "part" => part["id"], "domain" => "recovery"})

    refute Goals.render(c.id, c.house) =~ "earns its rent"

    [_, wide] =
      his(c, "domain", %{"noun" => harbor, "part" => part["id"], "domain" => "common_room"})

    assert wide["links"] == []

    # His framing part.
    f = family(c)
    assert f["links"] == []
    assert [%{"op" => "narrow"}] = his(c, "domain", %{"part" => f["id"], "domain" => "recovery"})
    refute Goals.render(c.id, c.house) =~ "Family first"
    [_, fwide] = his(c, "domain", %{"part" => f["id"], "domain" => "common_room"})
    assert fwide["links"] == []

    for reader <- [nil, c.house] do
      rendered = if reader, do: Goals.render(c.id, reader), else: Goals.render(c.id)
      assert rendered =~ "earns its rent"
      assert rendered =~ "Family first"
    end

    # Still on the page, with its controls, for him and her.
    assert rent(c)["id"] == wide["id"]
    assert rent(c, c.house)["id"] == wide["id"]
    assert family(c)["id"] == fwide["id"]
  end

  test "a migrated part citing an existing recovery goal, narrowed then widened, stays absent from the household, with its backlink",
       c do
    sober = sober!(c)
    :ok = ghost_file(c, cite(c, sober))
    assert :ok = Goals.migrate(c.id)
    harbor = named(c, "Harbor").noun

    part = rent(c)
    assert part["links"] == [sober]
    his(c, "domain", %{"noun" => harbor, "part" => part["id"], "domain" => "recovery"})

    [_, wide] =
      his(c, "domain", %{"noun" => harbor, "part" => part["id"], "domain" => "common_room"})

    assert wide["links"] == [sober]

    f = family(c)
    assert f["links"] == [sober]
    his(c, "domain", %{"part" => f["id"], "domain" => "recovery"})
    [_, fwide] = his(c, "domain", %{"part" => f["id"], "domain" => "common_room"})
    assert fwide["links"] == [sober]

    house = Goals.render(c.id, c.house)
    refute house =~ "earns its rent"
    refute house =~ "Family first"
    refute Jason.encode!(named(c, "Harbor", c.house)) =~ "earns its rent"
    dyad = Goals.render(c.id)
    assert dyad =~ "earns its rent"
    assert dyad =~ "Family first"
    assert cited_back?(c, sober, harbor)
  end
end
