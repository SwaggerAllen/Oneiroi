defmodule Oneiroi.Seshat.GoalsTest do
  @moduledoc """
  Goals and projects as noun documents (task #64): kumbukumbu/memory#4 to
  #11, agathos-daimon#78 to #81 and seshat/memory_reports#4, one test for
  each of the proposal's twenty-six acceptance examples, with invented
  residents only (Sam, Lantern, Harbor).
  """
  use Oneiroi.DataCase, async: true
  alias Oneiroi.{Actor, AgathosDaimon, Fixtures, Kumbukumbu, Seshat, SimaQian}
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Seshat.Citations.Links
  alias Oneiroi.Seshat.Library.Goals
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.Seshat.Library.Nouns
  alias Oneiroi.Seshat.Library.NounView

  @sam """
  Sam's goals, as he keeps them.

  # Projects

  ## Lantern

  A lamp for the night market.
  Done looks like: twenty lamps sold by spring.

  ## Harbor

  A boat shed that pays for everything else.
  Done looks like: the shed earns its rent.

  # Goals

  - Public discourse where the voices belong to real people
  - Learn to sail
  - Keep Sundays free

  # Life outside the projects

  Family first, then the sea.
  """

  @said %{
    "start" => "Lantern needs funding before the fair.",
    "insurance" => "I have to fix the insurance gap before the 31st.",
    "lamp" => "The lamp project should glow in the rain.",
    "secret" => "I want to pay back what I owe my brother by summer.",
    "common" => "Nothing much today."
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

    for {ref, domain} <- [
          {"start", nil},
          {"insurance", nil},
          {"lamp", nil},
          {"secret", "secrets"},
          {"common", nil}
        ] do
      :ok = Kumbukumbu.tag_domain(r.id, key, ref, nil, domain, w)
      at = Clock.now()

      :ok =
        Kumbukumbu.capture(
          r.id,
          key,
          ref,
          at,
          [
            %{role: :user, content: @said[ref], sent_at: at, actor: w},
            %{role: :assistant, content: "Heard: #{ref}", sent_at: at, actor: her}
          ],
          her
        )
    end

    {:ok,
     id: r.id,
     name: elem(AgathosDaimon.fetch(r.id), 1).name,
     slug: r.slug,
     her: her,
     w: w,
     account: a.id,
     key: key,
     house: Kumbukumbu.audience("household", a.id),
     turn: fn ref -> "transcript/#{key}/#{ref}" end}
  end

  # ---- helpers ----

  defp goals!(c, content, origin \\ "authored") do
    :ok = AgathosDaimon.write_file(c.id, "GOALS.md", content, %{origin: origin}, c.w)
  end

  defp migrate!(c, content \\ @sam) do
    goals!(c, content)
    assert :ok = Goals.migrate(c.id)
  end

  defp docs(c, reader \\ :resident), do: elem(NounBook.read(c.id, reader), 0)
  defp named(c, name, reader \\ :resident), do: Enum.find(docs(c, reader), &(&1.name == name))
  defp rendered(c), do: elem(AgathosDaimon.file(c.id, "GOALS.md"), 1).content

  defp his(c, op, fields) do
    assert {:ok, rows} = Nouns.write(c.id, Map.put(fields, "op", op), c.w)
    rows
  end

  defp her(c, op, fields) do
    assert {:ok, rows} = Nouns.write(c.id, Map.put(fields, "op", op), c.her)
    rows
  end

  defp refused(c, actor, op, fields) do
    before = NounBook.load(c.id)
    assert {:error, why} = Nouns.write(c.id, Map.put(fields, "op", op), actor)
    assert before == NounBook.load(c.id)
    inspect(why)
  end

  defp part(doc, kind), do: Enum.find(doc.statement, &(&1["part"] == kind))
  defp texts(doc), do: Enum.map(doc.statement, &String.trim(&1["text"]))

  defp placeholder(c, name, ref, kind \\ "goal") do
    [create | _] =
      her(c, "create", %{
        "text" => name,
        "kind" => kind,
        "source" => c.turn.(ref),
        "quote" => @said[ref]
      })

    create["noun"]
  end

  defp candidate(c, noun), do: hd(named_by(c, noun).candidates)
  defp named_by(c, noun, reader \\ :resident), do: NounView.find(docs(c, reader), noun)

  defp turn(c),
    do: %{resident_id: c.id, resident: c.her, session_key: c.key, turn_ref: "common"}

  defp report(c, reason, subject) do
    a = %{
      "kind" => "handling",
      "reason" => reason,
      "subject" => subject,
      "account" => "It matched a story, not this."
    }

    assert {:ok, %{filed: false, preview: p}} = Seshat.memory_report(c.id, a, c.her, turn(c))
    assert p.his_words =~ "rendering of GOALS.md still shows it"

    assert {:ok, %{filed: true, filing: f}} =
             Seshat.memory_report(c.id, Map.put(a, "confirm", p.confirm), c.her, turn(c))

    f
  end

  # ---- the examples ----

  test "01 migration: two projects, three goals and his framing, rendered as the file was", c do
    migrate!(c)
    kinds = docs(c) |> Enum.map(&{&1.name, &1.kind}) |> Enum.sort()

    assert kinds == [
             {"Harbor", "project"},
             {"Keep Sundays free", "goal"},
             {"Lantern", "project"},
             {"Learn to sail", "goal"},
             {"Public discourse where the voices belong to real people", "goal"}
           ]

    lantern = named(c, "Lantern")

    assert texts(lantern) == [
             "A lamp for the night market.",
             "Done looks like: twenty lamps sold by spring."
           ]

    assert part(lantern, "done")["written_by"] == "witness:" <> c.account
    assert part(lantern, "done")["written_at"]
    {rows, _} = NounBook.load(c.id)
    assert Enum.map_join(Goals.framing(rows), & &1["text"]) =~ "Family first"
    assert rendered(c) == @sam

    assert AgathosDaimon.identity_context(c.id) |> List.keyfind("GOALS.md", 0) ==
             {"GOALS.md", @sam}
  end

  test "02 a resident-written line is offered to him, out of the rendering until he adopts it",
       c do
    goals!(c, @sam)
    line = "[Added by the resident at Sam's request.]\n"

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
    assert offer["text"] == line and offer["state"] == "offered"
    refute Enum.any?(harbor.statement, &(&1["text"] == line))
    {rows, _} = NounBook.load(c.id)
    assert offer["id"] in Enum.find(rows, &(&1["op"] == "migrated"))["lines"]
    assert rendered(c) == @sam

    his(c, "adopt", %{"noun" => harbor.noun, "part" => offer["id"]})
    assert Enum.any?(named(c, "Harbor").statement, &(&1["adopted"] == offer["id"]))
    assert rendered(c) == with_hers
  end

  test "02b an uploaded file's line the text marks as hers is hers, to the entry it closes", c do
    file =
      "# Goals\n\n- Learn to sail\n- Fix the roof [Entry added by #{c.name} at Sam's request]\n- Keep Sundays free\n"

    goals!(c, file, "uploaded")
    assert :ok = Goals.migrate(c.id)
    roof = named(c, "Fix the roof [Entry added by #{c.name} at Sam's request]")
    assert roof.statement == [] and length(roof.offers) == 1
    assert rendered(c) == "# Goals\n\n- Learn to sail\n- Keep Sundays free\n"
    assert texts(named(c, "Learn to sail")) == ["- Learn to sail"]
  end

  test "02c a line his own write marks as hers is hers, the whole entry back to its heading",
       c do
    file =
      "# Projects\n\n## Lantern\n\nA lamp for the night market.\n\nDone looks like: twenty lamps.\n[Entry added by #{c.name} at Sam's request; amend freely.]\n"

    goals!(c, file)
    assert :ok = Goals.migrate(c.id)
    lantern = named(c, "Lantern")
    assert texts(lantern) == []
    offered = Enum.map_join(lantern.offers, & &1["text"])

    assert offered ==
             "A lamp for the night market.\n\nDone looks like: twenty lamps.\n[Entry added by #{c.name} at Sam's request; amend freely.]\n"

    assert rendered(c) == ""
  end

  test "03 his words are refused to her; her proposed fix changes them as his act", c do
    migrate!(c)
    lantern = named(c, "Lantern")
    done = part(lantern, "done")

    why =
      refused(c, c.her, "state", %{
        "noun" => lantern.noun,
        "part" => "done",
        "text" => "x",
        "revises" => done["id"]
      })

    assert why =~ "propose_wording"

    [p] =
      her(c, "propose_wording", %{
        "noun" => lantern.noun,
        "part" => done["id"],
        "text" => "Done looks like: twenty lamps sold by spring!\n\n"
      })

    assert part(named(c, "Lantern"), "done")["id"] == done["id"]
    his(c, "answer_wording", %{"noun" => lantern.noun, "part" => p["id"], "accept" => true})
    now = part(named(c, "Lantern"), "done")
    assert now["text"] =~ "spring!" and now["actor"] == "witness:" <> c.account
  end

  test "04 his change takes effect at once, the old wording stays, and she is told", c do
    migrate!(c)
    harbor = named(c, "Harbor")
    old = part(harbor, "done")

    his(c, "state", %{
      "noun" => harbor.noun,
      "part" => "done",
      "text" => "Done looks like: the shed pays two rents.\n",
      "revises" => old["id"]
    })

    harbor = named(c, "Harbor")
    assert part(harbor, "done")["text"] =~ "two rents"
    assert Enum.any?(harbor.statement_versions, &(&1["id"] == old["id"]))
    assert Enum.any?(Seshat.memory_notices(c.id, "resident"), &(&1.path =~ "nouns/"))
    assert rendered(c) =~ "two rents"
  end

  test "05 a small goal from his words: a quoted candidate, rewritten by him, schedules nothing",
       c do
    n = placeholder(c, "Insurance gap", "insurance")
    cand = candidate(c, n)
    assert cand["state"] == "live" and cand["label"] =~ "not confirmed by him"
    assert cand["text"] =~ "before the 31st"
    assert named_by(c, n).statement == []

    his(c, "rewrite", %{
      "noun" => n,
      "part" => cand["id"],
      "text" => "Coverage with no gap, confirmed in writing",
      "statement_part" => "done"
    })

    doc = named_by(c, n)
    assert texts(doc) == ["Coverage with no gap, confirmed in writing"]
    assert part(doc, "done")

    assert hd(doc.candidates)["state"] == "rewritten" and
             hd(doc.candidates)["text"] =~ "before the 31st"

    refute Enum.any?(doc.history, &(&1["op"] in ~w(schedule event reminder)))
  end

  test "05b a quote not in his words of the cited turn is refused", c do
    why =
      refused(c, c.her, "create", %{
        "text" => "Gap",
        "kind" => "goal",
        "source" => c.turn.("insurance"),
        "quote" => "I never said this."
      })

    assert why =~ "verbatim"
  end

  test "06 unconfirmed stays unconfirmed until he dismisses it; dismissal retires nothing", c do
    migrate!(c)
    n = placeholder(c, "Glowing lamp", "lamp")
    cand = candidate(c, n)
    assert hd(named_by(c, n).candidates)["state"] == "live"
    refute rendered(c) =~ "glow"

    assert refused(c, c.her, "confirm", %{"noun" => n, "part" => cand["id"]}) =~
             "Only he confirms"

    his(c, "dismiss", %{"noun" => n, "part" => cand["id"]})
    doc = named_by(c, n)

    assert hd(doc.candidates)["state"] == "dismissed" and
             hd(doc.candidates)["label"] == "Dismissed by him"

    refute doc.retired
    assert {:ok, _} = Seshat.follow(c.her, c.slug <> ":" <> cand["id"], [])
    assert NounView.matches(docs(c), "glow in the rain") == []
    her(c, "retire", %{"noun" => n})
    assert named_by(c, n).retired
  end

  test "07 what is said accrues and comes back alone, naming what matched", c do
    migrate!(c)
    lantern = named(c, "Lantern")
    her(c, "grow", %{"noun" => lantern.noun})

    for text <- [
          "Wicks from the coast",
          "Funding from the fair committee",
          "Glass is cheaper in May",
          "Two stalls",
          "A rival lamp"
        ],
        do:
          her(c, "observe", %{
            "noun" => lantern.noun,
            "text" => text,
            "source" => c.turn.("start")
          })

    hits = NounView.matches(docs(c), "funding")

    assert [
             %{
               noun: noun,
               words: "her observation",
               match: %{"text" => "Funding from the fair committee"}
             }
           ] = hits

    assert noun == lantern.noun
  end

  test "08 her disagreement stands beside his words, which are unchanged", c do
    migrate!(c)
    harbor = named(c, "Harbor")
    before = texts(harbor)

    her(c, "observe", %{
      "noun" => harbor.noun,
      "text" => "Three months in, Harbor has earned nothing; the plan has moved to Lantern",
      "source" => c.turn.("start")
    })

    harbor = named(c, "Harbor")
    assert texts(harbor) == before
    assert Enum.any?(harbor.observations, &(&1["text"] =~ "earned nothing"))
  end

  test "09 status is his: her observation leaves it open until he sets it met", c do
    migrate!(c)
    sail = named(c, "Learn to sail")
    his(c, "state", %{"noun" => sail.noun, "part" => "status", "status" => "open"})

    her(c, "observe", %{
      "noun" => sail.noun,
      "text" => "He seems to have met it",
      "source" => c.turn.("start")
    })

    assert part(named(c, "Learn to sail"), "status")["status"] == "open"

    assert refused(c, c.her, "state", %{
             "noun" => sail.noun,
             "part" => "status",
             "status" => "met"
           }) =~ "his"

    status = part(named(c, "Learn to sail"), "status")

    his(c, "state", %{
      "noun" => sail.noun,
      "part" => "status",
      "status" => "met",
      "revises" => status["id"]
    })

    assert rendered(c) =~ "Status: met"
    assert Enum.any?(named(c, "Learn to sail").observations, &(&1["text"] =~ "met it"))
  end

  test "10 a project inside a project: its statement cites the parent, which lists it back, each its own file",
       c do
    migrate!(c)
    lantern = named(c, "Lantern")

    [create | _] =
      her(c, "create", %{
        "text" => "Lantern's website",
        "kind" => "project",
        "source" => c.turn.("start")
      })

    his(c, "state", %{
      "noun" => create["noun"],
      "part" => "what",
      "text" => "The website for Lantern",
      "links" => [lantern.noun]
    })

    assert Enum.any?(named(c, "Lantern").backlinks, &(&1.noun == create["noun"]))

    for n <- [lantern.noun, create["noun"]] do
      "noun/" <> ref = n
      assert {:ok, body, _} = SimaQian.repo_read({:resident, c.id}, "nouns/#{ref}.json")
      assert body =~ "statement"
    end
  end

  test "11 a part he sets to recovery is absent from an audience's rendering, with no marker",
       c do
    migrate!(c)
    harbor = named(c, "Harbor")

    [row] =
      his(c, "state", %{
        "noun" => harbor.noun,
        "part" => "why",
        "text" => "…so I can stay sober through it.\n"
      })

    his(c, "domain", %{"noun" => harbor.noun, "part" => row["id"], "domain" => "recovery"})
    refute Goals.render(c.id, c.house) =~ "sober"
    assert Goals.render(c.id, c.house) =~ "A boat shed"
    assert rendered(c) =~ "sober"
    assert Enum.any?(named(c, "Harbor", {:witness, c.w.id}).statement, &(&1["text"] =~ "sober"))
  end

  test "12 her observation from a secrets turn stays out of an audience's view", c do
    migrate!(c)
    lantern = named(c, "Lantern")

    her(c, "observe", %{
      "noun" => lantern.noun,
      "text" => "Money is tight",
      "source" => c.turn.("secret")
    })

    refute Jason.encode!(named(c, "Lantern", c.house)) =~ "Money is tight"
    assert Jason.encode!(named(c, "Lantern")) =~ "Money is tight"
  end

  test "13 editing GOALS.md after the cutover is refused, naming the documents", c do
    migrate!(c)
    assert {:error, e} = AgathosDaimon.write_file(c.id, "GOALS.md", "new", %{}, c.w)
    assert e.kind == :agathos_daimon_goals_rendered
    assert inspect(e) =~ "Lantern" and inspect(e) =~ "noun/"

    assert {:error, %{kind: :agathos_daimon_goals_rendered}} =
             AgathosDaimon.write_file(c.id, "GOALS.md", "new", %{}, c.her)

    assert {:error, %{kind: :agathos_daimon_goals_rendered}} =
             AgathosDaimon.propose_edit(c.id, "GOALS.md", "new", "note", c.w)

    assert rendered(c) == @sam
  end

  test "14 a wrong match reported on his statement holds it in her read and changes none of his words",
       c do
    migrate!(c)
    lantern = named(c, "Lantern")
    hit = Tools.run("noun_search", Jason.encode!(%{q: "lamp for the night"}), turn(c))
    assert inspect(hit) =~ "matched his statement"
    what = part(lantern, "what")
    f = report(c, "wrong_match", what["id"])

    assert Enum.any?(
             named(c, "Lantern").history,
             &(&1["op"] == "report" and &1["part"] == what["id"])
           )

    refute Enum.any?(named(c, "Lantern").statement, &(&1["id"] == what["id"]))
    assert rendered(c) == @sam
    {rows, _} = NounBook.load(c.id)
    assert Enum.find(rows, &(&1["id"] == what["id"]))["text"] == what["text"]
    assert f.subject == what["id"]
  end

  test "15 merges keep every candidate and statement; two statements are his to merge and split",
       c do
    migrate!(c)
    lantern = named(c, "Lantern")
    lamp = placeholder(c, "the lamp project", "lamp", "project")
    gone = placeholder(c, "lamp two", "lamp", "project")
    his(c, "dismiss", %{"noun" => gone, "part" => candidate(c, gone)["id"]})
    her(c, "merge", %{"noun" => lantern.noun, "other" => lamp})
    # A merged noun takes no second merge until it is split (kumbukumbu/memory#8 as built).
    her(c, "merge", %{"noun" => named(c, "Harbor").noun, "other" => gone})
    l = named(c, "Lantern")
    assert [%{"state" => "live", "text" => lamp_said}] = l.candidates
    assert lamp_said == @said["lamp"]

    assert [%{"state" => "dismissed", "label" => "Dismissed by him"}] =
             named(c, "Harbor").candidates

    assert Enum.any?(l.aliases, &(&1["text"] == "the lamp project"))
    assert texts(l) == texts(lantern)
    assert rendered(c) == @sam

    funded = placeholder(c, "Lantern funded", "start")
    pays = placeholder(c, "Lantern pays its way", "start")
    his(c, "confirm", %{"noun" => funded, "part" => candidate(c, funded)["id"]})
    his(c, "confirm", %{"noun" => pays, "part" => candidate(c, pays)["id"]})
    {rows, _} = NounBook.load(c.id)
    his(c, "list", %{"entries" => Goals.list(rows) ++ [%{"noun" => funded}, %{"noun" => pays}]})
    assert refused(c, c.her, "merge", %{"noun" => funded, "other" => pays}) =~ "only he merges"
    her(c, "propose_merge", %{"noun" => funded, "other" => pays, "text" => "One goal"})
    his(c, "merge", %{"noun" => funded, "other" => pays})
    merged = named_by(c, funded)
    assert length(merged.statement) == 2
    assert rendered(c) |> String.split("## Lantern funded") |> length() == 2
    refute rendered(c) =~ "## Lantern pays its way"
    stale = Enum.find(merged.statement, &(&1["noun"] == funded))
    his(c, "withdraw", %{"noun" => funded, "part" => stale["id"]})
    assert length(named_by(c, funded).statement) == 1

    # A part he writes after the merge waits for his sign-off on its side (64.5/q2).
    [late] =
      his(c, "state", %{"noun" => funded, "part" => "why", "text" => "So the stall stands"})

    assert refused(c, c.w, "split", %{"noun" => funded}) =~ "sign-off"

    assert refused(c, c.w, "sign_side", %{"noun" => funded, "part" => late["id"], "side" => pays}) =~
             "proposed"

    her(c, "propose_side", %{"noun" => funded, "part" => late["id"], "side" => funded})
    his(c, "sign_side", %{"noun" => funded, "part" => late["id"], "side" => pays})
    assert refused(c, c.her, "split", %{"noun" => funded}) =~ "whoever"
    his(c, "split", %{"noun" => funded})
    assert named_by(c, funded).statement == []
    assert Enum.any?(named_by(c, funded).history, &(&1["op"] == "withdraw"))

    assert Enum.map(named_by(c, pays).statement, & &1["text"]) |> Enum.sort() ==
             ["So the stall stands", @said["start"]] |> Enum.sort()
  end

  test "16 she takes GOALS.md out of her prefix and puts it back; the documents stay", c do
    migrate!(c)
    :ok = AgathosDaimon.retire_identity_file(c.id, "GOALS.md", true, "lives in my nouns", c.her)
    refute List.keyfind(AgathosDaimon.identity_context(c.id), "GOALS.md", 0)
    assert named(c, "Lantern")
    assert {:ok, _} = Seshat.follow(c.her, c.slug <> ":" <> named(c, "Lantern").noun, [])
    :ok = AgathosDaimon.retire_identity_file(c.id, "GOALS.md", false, "back", c.her)
    assert {"GOALS.md", @sam} = List.keyfind(AgathosDaimon.identity_context(c.id), "GOALS.md", 0)
  end

  test "17 the export carries every document, his parts with actors, her lines and the rendered GOALS.md",
       c do
    migrate!(c)
    placeholder(c, "Insurance gap", "insurance")
    assert {:ok, history, _} = SimaQian.repo_read({:resident, c.id}, "nouns/history.json")
    for word <- ~w(state candidate written_by framing), do: assert(history =~ word)

    for d <- docs(c),
        "noun/" <> ref = d.noun,
        do: assert({:ok, _, _} = SimaQian.repo_read({:resident, c.id}, "nouns/#{ref}.json"))

    goals = Enum.find(AgathosDaimon.files(c.id), &(&1.name == "GOALS.md"))
    assert goals.content == @sam and goals.rendered_from
  end

  test "18 withdrawing a part leaves the rendering and nothing else", c do
    migrate!(c)
    harbor = named(c, "Harbor")

    [why] =
      his(c, "state", %{"noun" => harbor.noun, "part" => "why", "text" => "Because the sea.\n"})

    assert rendered(c) =~ "Because the sea."
    his(c, "withdraw", %{"noun" => harbor.noun, "part" => why["id"]})
    harbor = named(c, "Harbor")
    refute rendered(c) =~ "Because the sea."
    assert rendered(c) == @sam
    assert Enum.any?(harbor.statement_versions, &(&1["id"] == why["id"]))
    refute harbor.retired
    assert {:ok, _} = Seshat.follow(c.her, c.slug <> ":" <> why["id"], [])
  end

  test "19 retirement is hers alone and changes nothing of his", c do
    migrate!(c)
    harbor = named(c, "Harbor")
    her(c, "retire", %{"noun" => harbor.noun})
    assert named(c, "Harbor").retired
    assert rendered(c) == @sam

    assert Enum.find(named(c, "Harbor").history, &(&1["op"] == "retire"))["actor"] ==
             "resident:" <> c.id

    her(c, "restore", %{"noun" => harbor.noun})
    her(c, "retire", %{"noun" => harbor.noun})
    his(c, "state", %{"noun" => harbor.noun, "part" => "status", "status" => "set_aside"})
    assert named(c, "Harbor").retired
    assert part(named(c, "Harbor"), "status")["status"] == "set_aside"
  end

  test "20 a definite match takes his statement onto the noun she already has", c do
    [create | _] =
      her(c, "create", %{"text" => "Lantern", "kind" => "project", "source" => c.turn.("start")})

    n = create["noun"]
    her(c, "alias", %{"noun" => n, "text" => "the lamp project", "source" => c.turn.("lamp")})

    for t <- ~w(one two three),
        do: her(c, "observe", %{"noun" => n, "text" => t, "source" => c.turn.("start")})

    migrate!(c)
    [lantern] = Enum.filter(docs(c), &(&1.name == "Lantern"))
    assert lantern.noun == n
    assert length(lantern.observations) == 4 and length(lantern.aliases) == 1

    assert texts(lantern) == [
             "A lamp for the night market.",
             "Done looks like: twenty lamps sold by spring."
           ]
  end

  test "21 an uncertain match is not guessed: a new noun and a possible match for her", c do
    [create | _] =
      her(c, "create", %{"text" => "Harbor", "kind" => "project", "source" => c.turn.("start")})

    migrate!(c, String.replace(@sam, "## Harbor", "## Harbour"))
    harbour = named(c, "Harbour")
    assert harbour.noun != create["noun"]

    assert Enum.any?(
             harbour.history,
             &(&1["op"] == "propose_merge" and &1["other"] == create["noun"])
           )

    her(c, "merge", %{"noun" => create["noun"], "other" => harbour.noun})
    assert texts(named_by(c, create["noun"])) == texts(harbour)
  end

  test "22 an interrupted migration leaves the file working and nothing visible; a retry gives one result",
       c do
    goals!(c, @sam)
    {:ok, r} = AgathosDaimon.fetch(c.id)
    {events, _} = book = NounBook.load(c.id)
    rows = Goals.rows(c.id, r, @sam, "goals/interrupted", events)
    {:ok, _} = NounBook.save(c.id, book, rows, Actor.platform())
    assert docs(c) == []
    edited = @sam <> "\nOne more line.\n"
    :ok = AgathosDaimon.write_file(c.id, "GOALS.md", edited, %{}, c.w)
    assert :ok = Goals.migrate(c.id)
    assert :ok = Goals.migrate(c.id)

    assert docs(c) |> Enum.map(& &1.name) |> Enum.frequencies() |> Map.values() |> Enum.uniq() ==
             [1]

    assert length(docs(c)) == 5
    assert rendered(c) =~ "One more line."
    {rows, _} = NounBook.load(c.id)
    assert Enum.count(NounBook.live(c.id, rows), &(&1["op"] == "list")) == 1
  end

  test "22b the same file migrated twice saves nothing new", c do
    goals!(c, @sam)
    {:ok, r} = AgathosDaimon.fetch(c.id)
    migration = "goals/" <> String.slice(AgathosDaimon.goals_sha(c.id <> "\0" <> @sam), 0, 32)
    {events, _} = book = NounBook.load(c.id)

    {:ok, _} =
      NounBook.save(c.id, book, Goals.rows(c.id, r, @sam, migration, events), Actor.platform())

    {before, _} = NounBook.load(c.id)
    assert :ok = Goals.migrate(c.id)
    {after_rows, _} = NounBook.load(c.id)
    assert before == Enum.reject(after_rows, &(&1["op"] == "cut"))
    assert length(docs(c)) == 5
  end

  test "23 an old wording in a narrower domain is absent from an audience's history", c do
    migrate!(c)
    lantern = named(c, "Lantern")
    old = part(lantern, "done")

    his(c, "state", %{
      "noun" => lantern.noun,
      "part" => "done",
      "text" => "Done looks like: …and enough to cover rehab costs.\n\n",
      "revises" => old["id"]
    })

    rehab = part(named(c, "Lantern"), "done")
    his(c, "domain", %{"noun" => lantern.noun, "part" => rehab["id"], "domain" => "recovery"})

    his(c, "state", %{
      "noun" => lantern.noun,
      "part" => "done",
      "text" => "Done looks like: …and enough to cover a year's costs.\n\n",
      "revises" => rehab["id"],
      "domain" => "common_room"
    })

    house = named(c, "Lantern", c.house)
    refute Jason.encode!(house) =~ "rehab"
    assert part(house, "done")["text"] =~ "a year's costs"
    assert Jason.encode!(named(c, "Lantern")) =~ "rehab"
    assert Jason.encode!(named(c, "Lantern", {:witness, c.w.id})) =~ "rehab"
  end

  test "24 a statement part linking to an unreachable goal is absent whole, with its section and backlink",
       c do
    migrate!(c)
    harbor = named(c, "Harbor")

    [create | _] =
      her(c, "create", %{
        "text" => "Stay sober through the launch",
        "kind" => "goal",
        "source" => c.turn.("secret")
      })

    sober = create["noun"]

    [s] =
      his(c, "state", %{
        "noun" => sober,
        "part" => "what",
        "text" => "Stay sober through the launch",
        "domain" => "recovery"
      })

    assert s["labels"] == [%{"domain" => "recovery", "person" => "account:" <> c.account}]

    his(c, "state", %{
      "noun" => harbor.noun,
      "part" => "why",
      "text" => "So I can keep #{c.slug}:#{sober} in view",
      "links" => [sober]
    })

    {rows, _} = NounBook.load(c.id)
    his(c, "list", %{"entries" => Goals.list(rows) ++ [%{"noun" => sober}]})
    house = Goals.render(c.id, c.house)
    refute house =~ "So I can keep"
    refute house =~ "Stay sober"
    assert house =~ "A boat shed"
    refute named_by(c, sober, c.house)
    refute Jason.encode!(named(c, "Harbor", c.house)) =~ "So I can keep"
    assert rendered(c) =~ "Stay sober" and rendered(c) =~ "So I can keep"
    assert rendered(c) =~ "in view\n\n# Goals"
    assert Enum.any?(named_by(c, sober).backlinks, &(&1.noun == harbor.noun))
  end

  test "25 his widening reaches the household with his words alone, its history beginning there",
       c do
    [create | _] =
      her(c, "create", %{"text" => "Repay", "kind" => "goal", "source" => c.turn.("start")})

    n = create["noun"]

    [cand] =
      her(c, "candidate", %{"noun" => n, "text" => @said["secret"], "source" => c.turn.("secret")})

    [_confirm, s] = his(c, "confirm", %{"noun" => n, "part" => cand["id"]})
    assert s["labels"] == cand["labels"]
    refute Jason.encode!(named_by(c, n, c.house)) =~ "brother"
    his(c, "domain", %{"noun" => n, "part" => s["id"], "domain" => "common_room"})
    house = named_by(c, n, c.house)
    assert [%{"text" => text}] = house.statement
    assert text =~ "brother"
    assert Enum.count(house.history, &(&1["op"] == "state")) == 1
    refute Enum.any?(house.history, &(&1["op"] in ~w(candidate confirm)))
    refute Jason.encode!(house) =~ cand["id"] or Jason.encode!(house) =~ "secret"
  end

  test "26 a secrets candidate and its dismissal leave the household's view untouched", c do
    n = placeholder(c, "Repay my brother", "secret")
    house = docs(c, c.house)
    refute Jason.encode!(house) =~ "brother"
    assert NounView.matches(docs(c, c.house), "brother") == []

    assert [%{words: "a quoted candidate, not confirmed by him"} | _] =
             NounView.matches(docs(c), "owe my brother")

    cand = candidate(c, n)
    assert cand["labels"] |> Enum.any?(&(&1["domain"] == "secrets"))

    assert refused(c, c.her, "narrow", %{
             "noun" => n,
             "part" => cand["id"],
             "domain" => "common_room"
           }) =~ "widen"

    his(c, "dismiss", %{"noun" => n, "part" => cand["id"]})
    assert docs(c, c.house) == house
    assert hd(named_by(c, n, {:witness, c.w.id}).candidates)["state"] == "dismissed"
  end

  test "his correction of her noun is refused, naming that she records it", c do
    migrate!(c)

    why =
      refused(c, c.w, "observe", %{
        "noun" => named(c, "Lantern").noun,
        "text" => "x",
        "source" => c.turn.("start")
      })

    assert why =~ "she records the rest"

    assert refused(c, Actor.new(:resident, c.id, "fake/model"), "list", %{"entries" => []}) =~
             "His GOALS.md list"
  end

  test "a pass records no quoted candidate", c do
    assert {:error, why} =
             Nouns.write(
               c.id,
               %{
                 "op" => "create",
                 "text" => "Gap",
                 "kind" => "goal",
                 "source" => c.turn.("insurance"),
                 "quote" => @said["insurance"]
               },
               c.her,
               "people/x"
             )

    assert inspect(why) =~ "pass"
  end

  test "an open GOALS.md proposal is closed by the cutover, its words kept", c do
    goals!(c, @sam)
    :ok = AgathosDaimon.first_contact(c.id, c.key, "start", c.her)
    {:ok, ref} = AgathosDaimon.propose_edit(c.id, "GOALS.md", @sam <> "- more\n", "one more", c.w)
    assert :ok = Goals.migrate(c.id)
    [p] = AgathosDaimon.edit_proposals(c.id, :answered)
    assert p.ref == ref and p.state == "closed" and p.content =~ "- more"
  end

  test "a cutover whose copies were not written is published by the next run", c do
    goals!(c, @sam)
    {:ok, r} = AgathosDaimon.fetch(c.id)
    migration = "goals/" <> String.slice(AgathosDaimon.goals_sha(c.id <> "\0" <> @sam), 0, 32)
    {events, _} = book = NounBook.load(c.id)

    {:ok, _} =
      NounBook.save(c.id, book, Goals.rows(c.id, r, @sam, migration, events), Actor.platform())

    {rows, _} = NounBook.load(c.id)
    live = NounBook.live_as(rows, migration)

    :ok =
      AgathosDaimon.cut_over_goals(
        c.id,
        migration,
        AgathosDaimon.goals_sha(@sam),
        Goals.render_rows(live, fn _ -> true end),
        []
      )

    "noun/" <> ref = named(c, "Lantern").noun
    assert {:error, _} = SimaQian.repo_read({:resident, c.id}, "nouns/#{ref}.json")
    assert :ok = Goals.migrate(c.id)
    assert {:ok, _, _} = SimaQian.repo_read({:resident, c.id}, "nouns/#{ref}.json")
    {after_rows, _} = NounBook.load(c.id)
    assert :ok = Goals.migrate(c.id)
    assert {^after_rows, _} = NounBook.load(c.id)
  end

  test "the cutover is refused when GOALS.md moved after the migration read it", c do
    goals!(c, @sam)
    stale = AgathosDaimon.goals_sha("an older GOALS.md")

    assert {:error, %{kind: :agathos_daimon_goals_moved}} =
             AgathosDaimon.cut_over_goals(c.id, "goals/x", stale, @sam, [])

    refute AgathosDaimon.goals_cut_over(c.id)
    assert :ok = AgathosDaimon.write_file(c.id, "GOALS.md", "still a file", %{}, c.w)
  end

  test "a resident with no GOALS.md cuts over with nothing to migrate", c do
    assert :ok = Goals.migrate(c.id)
    assert AgathosDaimon.goals_cut_over(c.id)
    assert docs(c) == []
    refute List.keyfind(AgathosDaimon.identity_context(c.id), "GOALS.md", 0)
  end

  # ---- #485 fifth round: which of his words make a connection, and what an observation rests on ----

  test "a line offered to him makes no connection until he adopts it; then his part does, via the part",
       c do
    goals!(c, @sam)
    cited = "#{c.slug}:bookmark/7"
    line = "[Added by the resident: see #{cited}.]\n"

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
    assert Links.links(c.id, [harbor.noun], :from) == []
    assert Links.links(c.id, ["bookmark/7"], :to) == []

    his(c, "adopt", %{"noun" => harbor.noun, "part" => offer["id"]})
    adopted = Enum.find(named(c, "Harbor").statement, &(&1["adopted"] == offer["id"]))

    assert [%{from: from, to: "bookmark/7", via: via}] = Links.links(c.id, [harbor.noun], :from)
    assert from == harbor.noun and via == adopted["id"]
    assert [%{from: ^from, via: ^via}] = Links.links(c.id, ["bookmark/7"], :to)
  end

  test "her observation resting on his statement part is absent wherever that part is", c do
    n = placeholder(c, "Lantern", "start")

    [part] =
      his(c, "state", %{"noun" => n, "part" => "why", "text" => "So the market has light."})

    [obs] =
      her(c, "observe", %{
        "noun" => n,
        "text" => "He means the night stalls",
        "source" => "#{c.slug}:#{part["id"]}"
      })

    assert obs["source"] == part["id"]
    assert Enum.any?(named_by(c, n, c.house).observations, &(&1["id"] == obs["id"]))

    his(c, "domain", %{"noun" => n, "part" => part["id"], "domain" => "recovery"})

    house = Jason.encode!(named_by(c, n, c.house))
    refute house =~ "night stalls"
    refute house =~ part["id"]
    assert Enum.any?(named_by(c, n).observations, &(&1["id"] == obs["id"]))
  end
end
