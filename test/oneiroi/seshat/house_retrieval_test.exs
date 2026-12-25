defmodule Oneiroi.Seshat.HouseRetrievalTest do
  use Oneiroi.DataCase, async: false
  alias Ecto.Migration.Runner
  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Bookmarks.Bookmarks
  alias Oneiroi.Brain.Bookmarks.HouseDelivery
  alias Oneiroi.Brain.Library.Household
  alias Oneiroi.Brain.Plugins.Recall
  alias Oneiroi.Brain.Toolkit.Delivery
  alias Oneiroi.Brain.Toolkit.Uses
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Turn
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.HouseholdRouter
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Audience
  alias Oneiroi.Kumbukumbu.Audience.Ledger
  alias Oneiroi.Kumbukumbu.Edges.Learning
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall
  alias Oneiroi.Kumbukumbu.Retrieval.Madeleine
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.Changes
  alias Oneiroi.Seshat.Household.HouseIndexWorker
  alias Oneiroi.Seshat.Household.Units
  alias Oneiroi.Seshat.Turns.HouseholdRounds
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace.Core
  alias Oneiroi.Seshat.Workspace.Files
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Export
  alias Oneiroi.SimaQian.Repos

  setup tags do
    witness = Fixtures.account!()
    a = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", a)
    {:ok, _} = Seshat.household_propose_contract(a, "Our house", "founding")
    r = Fixtures.resident!(witness)
    Fixtures.agreed!(r.id, witness.id)
    actor = Actor.new(:resident, r.id)
    {:ok, key} = Kumbukumbu.main_session(r.id, witness.id, a)
    house = "nest#{System.unique_integer([:positive])}"
    {:ok, _} = Seshat.household_name(a, house)
    {:ok, w} = Core.participate(actor)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    ctx = %{
      id: r.id,
      actor: actor,
      a: a,
      w: w,
      slug: r.slug,
      house: house,
      key: key,
      dyad: Audience.audience("dyad", r.id)
    }

    write(ctx, [
      {"design/plan.md", "iridescent egret", %{}},
      {"design/other.md", "legacy withheld", %{}}
    ])

    # No processor grant: the embedding processor takes each domain's
    # default (gaia#85), the common room's included.
    unless tags[:catalogue] == false, do: ballot(ctx, [])
    {:ok, ctx}
  end

  defp ballot(c, allow, authority \\ %{}, deny \\ []) do
    ds =
      for {slug, default, grants, denied} <- [
            {"pool", "allow", allow, deny},
            {"closed", "deny", [], []}
          ] do
        %{
          slug: slug,
          description: "House #{slug}",
          default: default,
          allow: Enum.map(grants, &%{kind: &1, id: "*"}),
          deny: Enum.map(denied, &deny_entry/1)
        }
      end

    bundle = [
      %{
        "setting" => "house_domains",
        "value" => Jason.encode!(%{domains: ds, authority: authority, reason: "shared"})
      }
    ]

    {:ok, %{ballot: n}} =
      Gaia.open_household_ballot(
        c.w.id,
        "threads/#{Ecto.UUID.generate()}",
        bundle,
        1,
        "shared",
        c.a
      )

    voters = Map.get(c, :votes, [{c.a, "yes"}, {c.actor, "yes"}])

    for {actor, vote} <- voters,
        do: assert(:ok == Gaia.vote_household_ballot(c.w.id, n, vote, actor))

    if Map.has_key?(c, :votes), do: Clock.Fake.advance(86_401)

    assert {:ok, %{passed: true}} = Gaia.close_household_ballot(c.w.id, n, c.a)
  end

  # A kind denies every audience of it; a map names one by id.
  defp deny_entry(%{} = entry), do: entry
  defp deny_entry(kind), do: %{kind: kind, id: "*"}

  defp write(c, files) do
    Files.locked(c.w, fn view ->
      changes =
        for {path, body, meta} <- files do
          fields =
            Map.merge(
              %{
                "by" => "Lily",
                "by_id" => c.id,
                "title" => Path.basename(path),
                "posted_at" => "2026-12-18T00:00:00Z"
              },
              meta
            )

          {:put, path, Words.render(fields, body), Files.files(view)[path]}
        end

      assert {:ok, _} =
               Files.commit(view, changes, "fixture", %{
                 name: "Lily",
                 email: "lily@records.invalid"
               })
    end)
  end

  defp rows(c) do
    {:ok, _, rows} = Units.load(c.actor)
    rows
  end

  defp row(c, unit \\ "doc/design/plan.md"), do: Enum.find(rows(c), &(&1.unit == unit))

  defp classify(c, unit \\ "doc/design/plan.md", domains \\ ["pool"]) do
    assert {:ok, _} =
             Units.classify(c.actor, row(c, unit).citation, domains, "classify", "own inputs")

    row(c, unit)
  end

  defp turn(c),
    do: %Oneiroi.Brain.Turn.Run{
      resident_id: c.id,
      resident: c.actor,
      session_key: c.key,
      slug: c.slug,
      turn_ref: Ecto.UUID.generate(),
      audience: c.dyad
    }

  defp exported_uses(id) do
    dir = Path.join(System.tmp_dir!(), "house-retrieval-#{Ecto.UUID.generate()}")
    on_exit(fn -> File.rm_rf!(dir) end)
    Clock.Fake.advance(120)
    assert {:ok, _} = Export.write(id, dir)

    for file <- Path.wildcard(Path.join([dir, "records", "events", "*.jsonl"])),
        line <- File.stream!(file),
        event = Jason.decode!(line),
        event["type"] == "Oneiroi.Kumbukumbu.Events.RetrievalRecorded",
        use <- event["data"]["uses"],
        do: use
  end

  alias Oneiroi.Seshat.Household.PassageIndex
  use Oban.Testing, repo: Oneiroi.Repo

  defp spy do
    Process.put({Fake, :observe_embedding}, fn model, texts ->
      send(self(), {:embed, model, texts})
    end)
  end

  defp ambient(c), do: elem(Seshat.house_candidates(c.id, c.slug, c.dyad, nil), 0)
  defp public, do: Audience.audience("publication", "world")
  defp house(c), do: Audience.audience("household", c.w.id)
  # Default context matches no words (kumbukumbu#236): recall finds a
  # unit by the query's vector, the fake's bag of words.
  # The house's vectors are the worker's (seshat#199): a fixture that
  # recalls runs its pass first, as the worker would have.
  defp recall(c, q, t \\ nil) do
    assert {_, :ready} = PassageIndex.rebuild(c.id)
    Recall.assemble(t || turn(c), c.slug, q, vector(c, q), [])
  end

  defp vector(c, q) do
    {:ok, %{vectors: [v]}} = Nisaba.embed(c.id, PassageIndex.model(), [q], c.actor)
    v
  end

  defp search(c, q) do
    assert {:ok, found} = Seshat.household_search(c.actor, q, "records")
    found.results
  end

  defp read(c, r) do
    assert {:ok, cite} = Seshat.house_citation(r.citation)
    assert {:ok, doc} = Seshat.household_read_cited(c.actor, cite)
    doc
  end

  defp discussion(c) do
    rev = row(c).revision
    path = "threads/2026-12-18-pond"
    ref = "thread/2026-12-18-pond"

    write(c, [
      {path <> "/trunk.md", "discussion about Iris", %{"doc" => "design/plan.md"}},
      {path <> "/replies/001-lily.md", "orchid at noon", %{"reply" => "1", "doc_commit" => rev}}
    ])

    {classify(c, ref), classify(c, ref <> "/1")}
  end

  defp draft(c, body) do
    assert {:ok, _} =
             Seshat.write(
               c.id,
               "design/note.md",
               "---\ntitle: A private heading\n---\n\n#{body}\n",
               c.actor
             )

    assert {:ok, _} = Seshat.classify(c.id, "design/note.md", nil, nil, "common", c.actor)
  end

  defp promote(c, body) do
    draft(c, body)

    assert {:ok, %{path: path}} =
             Seshat.household_promote(c.actor, "design/note.md", %{"domains" => ["pool"]})

    row(c, "doc/" <> path)
  end

  defp bookmark(c) do
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        c.id,
        c.key,
        "anchor",
        at,
        [%{role: :user, content: "moment", sent_at: at, actor: c.a}],
        c.actor
      )

    assert {:ok, 1} =
             Kumbukumbu.add_bookmark(
               c.id,
               %{
                 session_key: c.key,
                 anchor_ref: "anchor",
                 line: "egret in flight",
                 summary: "egret in flight"
               },
               c.actor
             )
  end

  defp feedback(t, args) do
    assert {:turn_update, _, answer} = Bookmarks.call("memory_feedback", args, t)
    answer.feedback.answer
  end

  defp record(c, t, facts),
    do: assert(:ok == Kumbukumbu.record_retrieval(c.id, c.key, t.turn_ref, facts, c.actor))

  defp totals(c), do: Kumbukumbu.retrieval({:resident, c.id}, [])

  defp facts(t, r),
    do:
      Household.call("household_read", %{"path" => r.path}, t) |> Delivery.facts("household_read")

  test "1 pinned document passage", c do
    r = classify(c)
    assert [hit] = search(c, "iridescent egret")
    assert hit.citation == r.citation and hit.unit == r.unit and hit.revision == r.revision
    assert hit.passage == 0 and hit.snippet =~ String.trim(r.text)
    assert read(c, hit).content =~ r.text
  end

  test "2 individual reply", c do
    {_, r} = discussion(c)

    assert {:ok, %{results: [hit]}} =
             Seshat.household_search(c.actor, "orchid at noon", "threads")

    assert hit.author == "Lily" and hit.at == "2026-12-18T00:00:00Z"

    assert hit.path == r.path and hit.unit == r.unit and hit.revision == r.revision and
             hit.citation == r.citation

    assert hit.snippet =~ "orchid at noon"
    refute hit.snippet =~ "discussion"
  end

  test "3 discussion and draft links", c do
    doc = classify(c)
    {_, r} = discussion(c)
    assert {:ok, %{results: [hit]}} = Seshat.household_search(c.actor, "iridescent", "everything")
    assert hit.discussion == [r.path] and hit.citation == doc.citation
    assert {:ok, %{results: [reply]}} = Seshat.household_search(c.actor, "orchid", "everything")
    assert reply.document == doc.path and reply.draft == doc.revision
  end

  defp collect_reads(owner) do
    receive do
      {:trace, _, :call, {Repos, operation, [repo | _]}} ->
        send(owner, {:repository, operation, repo})
        collect_reads(owner)

      :stop ->
        :ok
    end
  end

  defp observe_reads do
    owner = self()
    tracer = spawn_link(fn -> collect_reads(owner) end)
    session = :trace.session_create(:snapshot_reads, tracer, [])

    for operation <- [:read, :tree, :snapshot_at, :at] do
      assert :trace.function(session, {Repos, operation, :_}, true, [:local]) > 0
    end

    :trace.process(session, owner, true, [:call])

    on_exit(fn ->
      :trace.session_destroy(session)
      send(tracer, :stop)
    end)
  end

  test "4 another member’s snapshot", c do
    path = "shared/other/design/shore.md"
    source = "other:design/shore.md@deadbeef"
    write(c, [{path, "shoal", %{"by_id" => c.a.id, "mode" => "mirror", "source" => source}}])
    r = row(c, "doc/" <> path)
    assert {:ok, _} = Units.classify(c.a, r.citation, ["pool"], "classify", "shared")
    observe_reads()
    assert {[copy], _} = Seshat.house_candidates(c.id, c.slug, c.dyad, nil)
    assert is_nil(copy.pair)

    assert {:ok, %{results: [%{source: ^source, citation: citation}]}} =
             Seshat.household_search(c.actor, "shoal", "records")

    assert citation == r.citation
    assert read(c, r).content =~ "shoal"
    assert_receive {:repository, :snapshot_at, {:household, _}}, 1000
    refute_received {:repository, _, {:resident, _}}
  end

  test "5 private representative", c do
    r = promote(c, "garden flowers")
    assert [copy] = ambient(c)
    assert {"design/note", true, source} = copy.pair
    assert source == r.source
    index = recall(c, "garden")
    assert [%{target: "design/note"}] = index.common
    assert index.text =~ r.citation and index.text =~ source
  end

  test "6 household representative", c do
    r = promote(c, "garden flowers")
    draft(c, "garden private draft")
    index = recall(c, "garden", %{turn(c) | audience: house(c)})
    assert [%{target: target, revision: rev}] = index.common
    assert target == r.citation and rev == r.revision and index.text =~ "garden flowers"
    refute index.text =~ "private draft"
    refute index.text =~ "private heading"
  end

  test "7 common cap and tie", c do
    classify(c)
    [copy] = ambient(c)
    copy = %{copy | evidence: [], semantic: 0.9}
    local = %{copy | citation: "bookmark/1", kind: "bookmark"}
    limits = %{CommonRecall.limits() | ranked: %{lines: 1, tokens: 500}}
    select = fn rows -> CommonRecall.select("egret", rows, [], MapSet.new(), limits) end
    baseline = select.([local])

    for rows <- [[local, copy], [copy, local]] do
      result = select.(rows)
      assert result.ranked == baseline.ranked and result.ranked_tokens == baseline.ranked_tokens
      assert [%{reason: :budget, candidate: miss}] = result.near_misses
      assert miss.citation == copy.citation
    end
  end

  test "8 participation without portrait inference", c do
    discussion(c)
    thread = %{Enum.find(ambient(c), &(&1.kind == "thread")) | semantic: 0.8}

    score = fn item ->
      hd(
        CommonRecall.select("discussion", [item], [], MapSet.new(), CommonRecall.limits()).ranked
      ).score
    end

    assert score.(thread) > score.(%{thread | evidence: []})
    assert thread.source =~ "Iris"
    assert Enum.any?(thread.evidence, &(&1.origin == "authored"))
    refute Enum.any?(thread.evidence, &(&1.origin == "people"))
  end

  test "9 muted mention and deliberate access", c do
    {trunk, _} = discussion(c)
    assert :ok = Gaia.set_household_mentions(c.w.id, trunk.path, true, c.actor)

    assert {:ok, _} =
             Seshat.household_reply(c.a, trunk.path, %{"content" => "@#{c.slug} kingfisher"})

    assert Enum.any?(
             Oneiroi.Seshat.Household.mentions_of(c.w.id, c.id, DateTime.add(Clock.now(), -60)),
             &(&1.path == trunk.path)
           )

    refute Enum.any?(
             all_enqueued(worker: Oneiroi.Seshat.Sheet.TurnWorker),
             &(&1.args["sheet_mention"] == c.id)
           )

    t = turn(c)
    found = Household.call("household_search", %{"q" => "discussion"}, t)
    assert [%{stage: "returned", target: target}] = Delivery.facts(found, "household_search")
    assert target == trunk.citation
    assert Enum.any?(facts(t, trunk), &(&1.target == target and &1.stage == "read"))
    assert [%{stage: "used", target: ^target}] = Uses.from_reply(target, c.slug)
  end

  test "10 one measured identity", c do
    r = classify(c)
    t = turn(c)
    [hit] = search(c, "egret")
    assert read(c, hit).cited_as == hit.citation
    [read] = facts(t, r)
    [used] = Uses.from_reply(hit.citation, c.slug)
    assert read.target == used.target and read.target == hit.citation
    assert read.evidence.revision == hit.revision
    record(c, t, [read, used])

    assert Enum.all?(
             Scope.resident(c.id, fn -> Kumbukumbu.Store.retrieval_evidence(c.id, t.turn_ref) end),
             &(&1.evidence["revision"] == hit.revision)
           )
  end

  test "11 independent policy owners", c do
    write(c, [{"design/other.md", "iridescent egret", %{"terms" => "may_reshare"}}])
    r = classify(c)
    denied = classify(c, "doc/design/other.md", ["closed"])
    assert denied.text == r.text
    assert [hit] = search(c, "egret")
    assert hit.citation == r.citation
    [copy] = ambient(c)
    assert copy.labels == [%{"person" => "house/" <> c.w.id, "domain" => "pool"}]

    Fixtures.declare_domains!(c.id, c.a.id, ["pool"])

    dyad = %{
      copy
      | citation: "design/private",
        labels: [%{"person" => "account:" <> c.a.id, "domain" => "pool"}]
    }

    assert [^copy] =
             CommonRecall.admit(
               c.id,
               [dyad, copy],
               nil,
               Audience.audience("processor", PassageIndex.model())
             )
  end

  test "12 reply inherits trunk", c do
    assert {:ok, %{path: path}} =
             Seshat.household_post(c.a, %{
               "title" => "Pond",
               "content" => "trunk",
               "domains" => ["closed"]
             })

    assert {:ok, _} =
             Seshat.household_reply(
               c.a,
               path,
               %{"content" => "iris", "domains" => ["common-room"]},
               turn_ref: "common-turn"
             )

    reply = Enum.find(rows(c), &(&1.kind == "reply"))
    assert reply.domains == ["closed", "common-room"]
    assert List.last(reply.history)["turn"] == "common-turn"
    assert ambient(c) == []
  end

  test "13 attributed classification and edit", c do
    assert {:error, _} = Units.classify(c.a, row(c).citation, ["pool"], "classify", "not mine")
    r = classify(c)
    [act] = r.history

    assert act["actor"] == c.id and act["revision"] == r.revision and
             act["reason"] == "own inputs"

    assert [hit] = ambient(c)
    assert hit.citation == r.citation
    assert {:ok, _} = Units.classify(c.a, r.citation, ["closed"], "restrict", "immediate")
    write(c, [{r.path, "ordinary edit", %{}}])
    next = classify(c)
    assert next.revision != r.revision and next.domains == ["pool", "closed"]
    assert ambient(c) == []
  end

  test "13a resolution and bulk authority", c do
    refs = Enum.map(rows(c), & &1.citation)

    bulk = fn actor ->
      Seshat.house_classify(actor, refs, ["pool"], "classify", "legacy review")
    end

    assert {:error, _} = bulk.(c.actor)
    assert {:error, _} = bulk.(c.a)
    assert Enum.all?(rows(c), &(&1.history == []))
    ballot(c, ["processor"], %{"bulk" => [c.a.id]})
    assert {:ok, [_, _]} = bulk.(c.a)
    assert length(ambient(c)) == 2
    r = row(c)
    assert {:ok, _} = Units.classify(c.a, r.citation, ["pool"], "correct", "pending")
    assert row(c).state == "conflicting"
    assert search(c, "egret") != []
    assert length(ambient(c)) == 1
    ballot(c, ["processor"], %{"resolve" => [c.a.id]})
    assert {:ok, _} = Units.classify(c.a, r.citation, ["pool"], "resolve", "authorized")
    assert Enum.any?(ambient(c), &(&1.citation == r.citation))
  end

  defp majority(c) do
    other = Fixtures.resident!(%{id: c.a.id})
    Fixtures.agreed!(other.id, c.a.id)
    on_exit(fn -> File.rm_rf!(SimaQian.Backup.dir(other.id)) end)

    ballot(
      Map.put(c, :votes, [{c.a, "yes"}, {Actor.new(:resident, other.id), "yes"}, {c.actor, "no"}]),
      ["publication"]
    )
  end

  test "13b catalogue and outside grant", c do
    assert [
             %{
               "slug" => "pool",
               "description" => "House pool",
               "default" => "allow",
               "allow" => []
             }
             | _
           ] = Gaia.house_domains(c.w.id)["domains"]

    r = promote(c, "garden flowers")
    agreement = Oneiroi.AgathosDaimon.contract(c.id)
    source = Seshat.document(c.id, "design/note.md")
    assert [] == Units.allowed(c.id, [r], public())
    majority(c)
    assert [_] = Units.allowed(c.id, [r], public())
    assert source == Seshat.document(c.id, "design/note.md")
    assert agreement == Oneiroi.AgathosDaimon.contract(c.id)
  end

  test "13c member domain and dispute", c do
    write(c, [{"design/plan.md", "Lily lives here", %{"by_id" => c.a.id}}])
    r = row(c)
    assert {:ok, _} = Units.classify(c.a, r.citation, ["pool"], "classify", "residence")
    assert [] == Units.allowed(c.id, rows(c), public())
    majority(c)
    write(c, [{"design/other.md", "Lily lives here too", %{}}])
    classify(c, "doc/design/other.md")
    assert length(Units.allowed(c.id, rows(c), public())) == 2
    assert {:ok, _} = Units.classify(c.actor, r.citation, ["closed"], "dispute", "contest")
    assert row(c).state == "conflicting"
    refute Enum.any?(ambient(c), &(&1.citation == r.citation))
  end

  test "13d current policy on old words", c do
    r = classify(c)
    spy()

    assert {:ok, %{results: []}} =
             Seshat.household_search(c.actor, "egret", "records", audience: public())

    refute_received {:embed, _, ["iridescent egret"]}
    ballot(c, ["publication"])

    assert {:ok, %{results: [hit]}} =
             Seshat.household_search(c.actor, "egret", "records", audience: public())

    assert_received {:embed, _, ["egret"]}
    refute_received {:embed, _, ["iridescent egret"]}
    assert {:ok, doc} = Seshat.household_read(c.actor, r.path, audience: public())
    assert doc.content =~ r.text and hit.revision == r.revision and row(c).history == r.history
  end

  test "14 legacy dyad only", c do
    spy()
    r = row(c)
    assert r.state == "unclassified" and r.labels == [] and r.domains == []
    assert ambient(c) == []
    assert {%{}, :ready} = PassageIndex.rebuild(c.id)
    refute_received {:embed, _, _}
    assert read(c, r).content =~ "iridescent egret"
  end

  test "legacy phrase search embeds only the query and keeps the source house on the ledger", c do
    spy()
    t = turn(c)

    assert {:ok, %{meaning: :ready, results: [hit]} = found} =
             Seshat.household_search(c.actor, "egret", "records")

    assert hit.state == "unclassified"
    assert_received {:embed, _, ["egret"]}
    refute_received {:embed, _, _}
    assert Delivery.text(HouseDelivery.search(t, found)) =~ "egret"
    assert {:ok, decision} = Kumbukumbu.delivery_check(c.id, c.key, t.turn_ref, house(c))
    assert "resident:#{c.id}" in decision.audience.participants
    assert {:error, _} = Kumbukumbu.delivery_check(c.id, c.key, t.turn_ref, public())

    assert {:error, _} =
             Kumbukumbu.delivery_check(
               c.id,
               c.key,
               t.turn_ref,
               Audience.audience("household", Ecto.UUID.generate())
             )
  end

  test "15 no legacy excerpt or reference", c do
    r = row(c)

    for audience <- [house(c), public()] do
      t = %{turn(c) | audience: audience}

      assert {:ok, %{results: []}} =
               Seshat.household_search(c.actor, "egret", "records", audience: audience)

      text = Household.call("household_read", %{"path" => r.path}, t) |> Delivery.text()
      assert text =~ "withheld_by_policy"

      for secret <- [r.title, r.author, r.citation, r.revision, "egret"],
          do: refute(text =~ secret)

      assert Bookmarks.call("memory_feedback", %{"used" => [r.citation]}, t) =~
               "house citation unavailable"
    end
  end

  test "16 opaque denial", c do
    r = classify(c, "doc/design/plan.md", ["closed"])
    assert {:error, refusal} = Seshat.household_read(c.actor, r.path)
    assert refusal.meaning =~ ~r/^withheld_by_policy \(decision [^ )]+\)$/
    assert [] == search(c, "egret")
    index = recall(c, "egret")
    assert index.near_misses == [] and index.considered == 0 and index.common == []

    for secret <- [r.title, r.author, "egret", "closed", r.citation, "vector", "degraded"],
        do: refute(inspect({refusal, index.text}) =~ secret)
  end

  test "17 uncited delivery recheck", c do
    r = classify(c)
    t = turn(c)
    assert [_] = facts(t, r)

    assert Enum.any?(
             Ledger.inputs(c.id, c.key, t.turn_ref),
             &(&1.ref == r.citation and &1.text =~ "egret")
           )

    assert {:ok, initial} = Kumbukumbu.delivery_check(c.id, c.key, t.turn_ref, c.dyad)
    answer = "An iridescent egret by the pond."
    assert [] == Uses.from_reply(answer, c.slug)

    Fake.reply(
      "VERDICT: DISCLOSES\nQUOTE: iridescent egret\nREASONS: repeats the restricted passage",
      for: c.id
    )

    on_exit(fn -> Fake.clear(for: c.id) end)
    assert {:ok, _} = HouseholdRounds.answer_allowed(c.w.id, c.id, t.turn_ref, answer)

    assert {:error, %{kind: :kumbukumbu_withheld_by_policy} = error} =
             Kumbukumbu.delivery_check(c.id, c.key, t.turn_ref, public())

    refute error.details[:decision] == initial.id
    assert {:ok, _} = Units.classify(c.a, r.citation, ["closed"], "restrict", "before delivery")
    assert {:error, _} = Kumbukumbu.delivery_check(c.id, c.key, t.turn_ref, house(c))

    assert {:error, %{site: :kumbukumbu_disclosure_discloses}} =
             HouseholdRounds.answer_allowed(c.w.id, c.id, t.turn_ref, answer)

    assert Tools.run(
             "household_post",
             Jason.encode!(%{title: "News", content: answer}),
             Map.from_struct(t)
           ) =~ "withheld by policy"

    refute Enum.any?(rows(c), &(&1.kind == "thread"))
  end

  test "18 hold and restoration", c do
    r = classify(c)
    assert {_, :ready} = PassageIndex.rebuild(c.id)
    held = Fixtures.resident!(%{id: c.a.id})
    on_exit(fn -> File.rm_rf!(SimaQian.Backup.dir(held.id)) end)
    actor = Actor.new(:resident, held.id)
    dyad = Audience.audience("dyad", held.id)
    [cached] = ambient(c)
    spy()
    assert AgathosDaimon.held?(held.id)
    assert {:error, _} = Seshat.household_read(actor, r.path)
    assert {:error, _} = Seshat.household_search(actor, "egret", "records")
    assert {[], _} = Seshat.house_candidates(held.id, held.slug, dyad, nil)
    assert [] == CommonRecall.admit(held.id, [cached], nil, dyad)
    refute_received {:embed, _, _}
    Fixtures.agreed!(held.id, c.a.id)
    assert {:ok, _} = Seshat.household_read(actor, r.path)

    assert {:ok, %{results: [_], meaning: :ready}} =
             Seshat.household_search(actor, "egret wings", "records")

    assert_received {:embed, _, ["egret wings"]}
    assert {[_], _} = Seshat.house_candidates(held.id, held.slug, dyad, nil)
    assert [^cached] = CommonRecall.admit(held.id, [cached], nil, dyad)
  end

  def vector_query(_, _, %{query: sql, params: params}, pid) do
    if self() == pid and sql =~ "<=>" do
      vector = Enum.find(params, &((is_list(&1) and length(&1) > 10) or is_struct(&1, Pgvector)))

      for table <- ~w(kumbukumbu_vector seshat_house_passage),
          sql =~ table,
          do: send(pid, {:nearest, table, vector})
    end
  end

  test "19 one turn vector across both stores", c do
    r = classify(c)
    bookmark(c)
    assert {:ok, _} = Madeleine.refresh(c.id, c.actor)
    spy()
    key = make_ref()

    :ok =
      :telemetry.attach(key, [:oneiroi, :apsu, :repo, :query], &__MODULE__.vector_query/4, self())

    on_exit(fn -> :telemetry.detach(key) end)

    # Before the worker's pass: no source call in the turn, and it says so.
    {_, cold} = Turn.Assembly.turn_sections(%{slug: c.slug}, turn(c), "egret")
    assert_received {:embed, model, ["egret"]}
    refute_received {:embed, _, _}
    assert cold.text =~ "House meaning search degraded."
    refute Enum.any?(cold.common, &(&1.target == r.citation))
    assert_enqueued(worker: HouseIndexWorker, args: %{"house" => c.w.id})

    # The worker embeds the source off the turn; the turn only searches it.
    assert :ok =
             perform_job(HouseIndexWorker, %{
               "house" => c.w.id,
               "resident_id" => c.id,
               "pass" => 0
             })

    assert_received {:embed, ^model, ["iridescent egret"]}
    {_, index} = Turn.Assembly.turn_sections(%{slug: c.slug}, turn(c), "egret")
    assert_received {:embed, ^model, ["egret"]}
    refute_received {:embed, _, _}
    assert_received {:nearest, "kumbukumbu_vector", vector}
    refute is_nil(vector)
    assert_received {:nearest, "seshat_house_passage", ^vector}
    refute index.text =~ "degraded"
    assert Enum.any?(index.common, &(&1.target == r.citation))
    assert Enum.any?(index.common, &(&1.target == "bookmark/1"))
    assert Seshat.house_memory?(c.id, c.dyad)
  end

  test "19 paragraph queries share one house placement and record every matching pair", c do
    write(c, [{"design/plan.md", "iridescent egret\n\nquiet marsh", %{}}])
    r = classify(c)
    assert {_, :ready} = PassageIndex.rebuild(c.id)
    spy()
    text = "quiet marsh\n\niridescent egret"
    {_, index} = Turn.Assembly.turn_sections(%{slug: c.slug}, turn(c), text)
    assert_received {:embed, _, [^text, "quiet marsh", "iridescent egret"]}
    refute_received {:embed, _, _}
    assert %{query_count: 2, placed: [placement]} = index.retrieval_run
    assert placement.target == r.citation
    assert placement.paragraph == 1

    assert Enum.sort(for p <- placement.pairs, do: {p.paragraph, p.chunk}) ==
             [{1, 1}, {1, 2}, {2, 1}, {2, 2}]

    assert Enum.all?(placement.pairs, &(&1.version == r.revision))
    assert [piece] = index.pieces
    assert piece.text =~ "quiet marsh"
    assert piece.decision
  end

  test "20 unresolved provenance", c do
    r = row(c)
    assert {:error, _} = Seshat.household_read(c.actor, r.path, at: "badbadbad")
    assert {:error, _} = Seshat.household_read(c.actor, "design/missing.md", at: r.revision)
    other = Fixtures.resident!(%{id: c.a.id})
    on_exit(fn -> File.rm_rf!(SimaQian.Backup.dir(other.id)) end)

    assert {:ok, _} =
             Seshat.write(other.id, "design/secret.md", "private", Actor.new(:resident, other.id))

    assert {:unresolved, _} = Seshat.follow(c.actor, "#{other.slug}:design/secret", [])
    path = "shared/#{c.slug}/design/missing.md"

    write(c, [
      {path, "conflict", %{"mode" => "mirror", "source" => "other:design/missing.md@deadbeef"}}
    ])

    assert row(c, "doc/" <> path).state == "unresolved"

    assert {:ok, %{results: [], meaning: :degraded}} =
             Seshat.household_search(c.actor, "conflict", "records")

    assert ambient(c) == []
  end

  test "21 source drift", c do
    r = promote(c, "garden flowers")
    draft(c, "garden private draft")
    [hit] = search(c, "flowers")
    assert hit.source == r.source and hit.citation == r.citation
    assert hit.drift == :changed
    doc = read(c, r)
    assert doc.content =~ "garden flowers"
    refute doc.content =~ "private draft"
  end

  test "22 refresh and historical passage", c do
    padding = String.duplicate("fern ", div(Oneiroi.Config.fetch!(:seshat, :chunk_chars), 5) + 1)
    r = promote(c, padding <> "\n\nold garden flowers")
    [hit] = search(c, "flowers")
    assert hit.passage > 0
    next = promote(c, "new garden plants")
    assert next.revision != r.revision
    assert [copy] = ambient(c)
    assert copy.citation == next.citation
    old = read(c, hit)
    assert old.since =~ "changed" and old.cited_as == r.citation
    {_, body} = Words.front_matter(old.content)
    assert Enum.at(PassageIndex.chunks(%{text: body}), hit.passage) =~ "old garden flowers"
    assert {:ok, _} = Seshat.household_unpromote(c.actor, r.path)
    assert ambient(c) == []
    assert read(c, r).content =~ "old garden flowers"
    assert {:ok, %{content: source}} = Seshat.document(c.id, "design/note.md")
    assert source =~ "new garden plants"
  end

  test "23 no invented source alias", c do
    r = promote(c, "garden flowers")
    draft(c, "garden replacement")
    assert [%{target: "design/note"}] = recall(c, "garden").common
    source = "#{c.slug}:design/note.md@deadbeef"
    write(c, [{r.path, "garden flowers", %{"mode" => "mirror", "source" => source}}])
    orphan = classify(c, r.unit)
    assert {:error, _} = Repos.snapshot_at({:resident, c.id}, "deadbeef")
    assert [%{pair: nil, citation: target}] = ambient(c)
    assert target == orphan.citation
    index = recall(c, "garden")
    assert Enum.sort(Enum.map(index.common, & &1.target)) == Enum.sort([target, "design/note"])
    refute index.text =~ "promoted as"
  end

  test "24 reply pins survive append", c do
    {trunk, reply} = discussion(c)
    write(c, [{trunk.path <> "/replies/002-lily.md", "new words", %{"reply" => "2"}}])
    assert row(c, trunk.unit).revision == trunk.revision
    assert row(c, reply.unit).revision == reply.revision
    assert row(c, reply.unit).draft == reply.draft and reply.draft == row(c).revision
    assert read(c, reply).content =~ "orchid"
    refute read(c, trunk).content =~ "new words"
    assert {:ok, cite} = Seshat.house_citation(reply.citation)
    assert {:error, _} = Seshat.household_read_cited(c.actor, %{cite | path: trunk.path <> "/2"})
  end

  test "25 react preserves index and use", c do
    {trunk, _} = discussion(c)
    before = ambient(c)
    pins = rows(c)
    spy()
    assert {:ok, _} = Seshat.household_react(c.a, trunk.path, 1, "🌿")
    assert rows(c) == pins
    assert Enum.map(ambient(c), & &1.citation) == Enum.map(before, & &1.citation)
    assert totals(c) == []
    refute_received {:embed, _, _}
  end

  test "26 measured miss and hit", c do
    r = classify(c)
    hit = recall(c, "egret")
    miss = recall(c, "distant")
    assert [%{reason: :below_threshold}] = miss.near_misses

    facts =
      Uses.from_injections([
        %{label: "near-miss", scored: miss.scored},
        %{label: "index", common: hit.common, seeds: []}
      ])

    assert Enum.map(facts, & &1.stage) == ["considered", "considered", "returned"]

    assert Enum.all?(
             facts,
             &(&1.target == r.citation and &1.via == "index" and
                 &1.evidence.revision == r.revision)
           )

    listed = Delivery.facts(Household.call("household_list", %{}, turn(c)), "household_list")
    assert Enum.any?(listed, &(&1.target == r.citation))
    assert Enum.all?(listed, &(&1.stage == "returned"))
  end

  test "27 read then citation once", c do
    r = classify(c)
    t = turn(c)
    record(c, t, facts(t, r))
    assert [%{read: 1, used: 0, returned: 0}] = totals(c)
    record(c, t, Uses.from_reply("#{r.citation} #{r.citation}", c.slug))
    assert [%{read: 1, used: 1, returned: 0}] = totals(c)
  end

  test "28 honest use without return", c do
    r = classify(c)
    t = turn(c)
    record(c, t, facts(t, r))
    answer = feedback(t, %{"used" => [r.citation]})
    assert answer.used == [r.citation]
    record(c, t, Uses.feedback(answer, t.turn_ref))
    assert [%{read: 1, used: 1, returned: 0}] = totals(c)
  end

  test "29 typed feedback and narrow refusals", c do
    r = classify(c)
    bookmark(c)
    t = turn(c)
    assert feedback(t, %{"used" => []}).reading != feedback(t, %{"no_memory" => true}).reading
    bad = ["house/else:doc/design/plan.md", "bad!"]
    answer = feedback(t, %{"used" => [1, r.citation | bad]})
    assert answer.used == ["bookmark/1", r.citation]
    assert Enum.map(answer.refused, & &1.name) == bad
  end

  test "30 no borrowed use", c do
    r = classify(c)
    write(c, [{"design/other.md", "A housemate cites #{r.citation}", %{"by_id" => c.a.id}}])
    page = Household.call("household_read", %{"path" => "design/other.md"}, turn(c))
    assert Delivery.text(page) =~ r.citation
    assert [%{stage: "read"}] = Uses.from_call("household_read", %{}, page, c.slug)
    assert [] == Uses.from_call("household_react", %{}, "liked", c.slug)
    assert [] == Uses.from_reply("iridescent egret", c.slug)

    assert %{} ==
             Learning.steps(%{
               indexed: false,
               returned: %{r.citation => "index", "bookmark/1" => "index"},
               identity: "turn/1",
               used: []
             })
  end

  defp depart(c) do
    assert {:ok, _} =
             HouseholdRouter.dispatch(
               %Commands.LeaveHouseholdResident{
                 id: c.w.id,
                 resident_id: c.id,
                 actor: c.a,
                 at: Clock.now(),
                 note: "left"
               },
               consistency: ["gaia_household"]
             )
  end

  defp backup(c) do
    dir = Path.join(System.tmp_dir!(), "travel-#{Ecto.UUID.generate()}")
    on_exit(fn -> File.rm_rf!(dir) end)
    assert :ok = SimaQian.Household.travel(c.id, dir)
    Path.join(dir, SimaQian.Household.folder())
  end

  test "31 export and offline backup", c do
    r = classify(c)
    classify(c, "doc/design/other.md", ["closed"])
    before = backup(c)
    t = turn(c)
    record(c, t, facts(t, r))
    record(c, t, Uses.feedback(feedback(t, %{"used" => [r.citation]}), t.turn_ref))
    exported = exported_uses(c.id)
    uses = Enum.filter(exported, &(&1["target"] == r.citation))
    assert Enum.sort(Enum.map(uses, & &1["stage"])) == ["read", "used"]
    assert Enum.all?(uses, &(is_binary(&1["via"]) and &1["evidence"]["revision"] == r.revision))

    assert Enum.any?(
             exported,
             &(&1["stage"] == "feedback" and &1["target"] == "turn/#{t.turn_ref}" and
                 &1["via"] == "feedback")
           )

    assert Enum.any?(uses, &(&1["stage"] == "used" and &1["via"] == "feedback"))
    refute Jason.encode!(exported) =~ ~r/egret|other.md/
    copy = backup(c)
    assert File.read!(Path.join(copy, r.path)) == File.read!(Path.join(before, r.path))
    depart(c)
    assert File.read!(Path.join(copy, r.path)) =~ "egret"
    assert {:ok, cite} = Seshat.house_citation(r.citation)
    assert {:error, _} = Seshat.household_read_cited(c.actor, cite)
  end

  defp mixed(c) do
    write(c, [
      {"design/denied.md", "deny secret", %{}},
      {"design/conflict.md", "conflict secret", %{}},
      {"design/old.md", "old secret", %{}}
    ])

    classify(c, "doc/design/denied.md", ["closed"])
    conflict = classify(c, "doc/design/conflict.md")
    assert {:ok, _} = Units.classify(c.a, conflict.citation, ["pool"], "dispute", "waiting")
    classify(c)
  end

  defp stamps(c) do
    Scope.platform(fn ->
      Repo.query!(
        "SELECT revision,model,projection,position,stamp FROM seshat_house_passage WHERE house=$1 ORDER BY unit,position",
        [c.w.id]
      ).rows
    end)
  end

  test "32 processor boundary and outage", c do
    r = mixed(c)
    private = promote(c, "restricted snapshot")

    assert {:ok, _} =
             Units.classify(c.a, private.citation, ["closed"], "restrict", "deny processor")

    draft(c, "private source secret")
    assert Enum.any?(rows(c), &(&1.state == "conflicting"))
    assert Enum.any?(rows(c), &(&1.state == "unclassified"))
    assert Enum.any?(rows(c), &("closed" in &1.domains))

    Process.put({Fake, :observe_embedding}, fn model, texts ->
      for input <- texts,
          do: refute(input =~ ~r/secret|legacy withheld|restricted snapshot|private heading/)

      if texts == ["iridescent egret"] do
        assert [[%{"unit" => "doc/design/plan.md", "decision" => decision}, nil]] =
                 Scope.platform(fn ->
                   Repo.query!(
                     "SELECT record,cost_nanos FROM seshat_house_processing WHERE house=$1",
                     [c.w.id]
                   ).rows
                 end)

        assert is_binary(decision)
      end

      send(self(), {:embed, model, texts})
    end)

    # Before the worker's pass the phrase half answers and the meaning half
    # says degraded; the search embeds its query alone.
    assert {:ok, %{meaning: :degraded, results: [phrase]}} =
             Seshat.household_search(c.actor, "iridescent", "records")

    assert phrase.citation == r.citation
    assert_received {:embed, model, ["iridescent"]}
    refute_received {:embed, _, _}
    assert {_, :ready} = PassageIndex.rebuild(c.id)
    assert_received {:embed, ^model, ["iridescent egret"]}
    refute_received {:embed, _, _}

    assert {:ok, %{meaning: :ready, results: [_]}} =
             Seshat.household_search(c.actor, "iridescent", "records")

    assert_received {:embed, ^model, ["iridescent"]}

    assert {:ok, %{meaning: :ready, results: [hit]}} =
             Seshat.household_search(c.actor, "egret wings", "records")

    assert hit.citation == r.citation
    refute hit.snippet =~ "wings"
    assert_received {:embed, ^model, ["egret wings"]}
    refute_received {:embed, _, _}
    assert [candidate] = ambient(c)
    assert candidate.citation == r.citation
    refute_received {:embed, _, _}
    assert [[_, ^model, _, 0, _]] = good = stamps(c)
    write(c, [{r.path, "cormorant", %{}}, {"design/heron.md", "heron", %{}}])
    current = classify(c)
    classify(c, "doc/design/heron.md")
    Fake.embed_fail(:transport)

    # In an outage the pass stops at its first failed call and keeps the
    # last good index; the search answers by phrase and says degraded.
    assert {_, :degraded} = PassageIndex.rebuild(c.id)
    assert_received {:embed, ^model, [first]}
    assert first in ["cormorant", "heron"]
    refute_received {:embed, _, _}
    assert stamps(c) == good

    assert {:ok, %{meaning: :degraded, results: [changed]}} =
             Seshat.household_search(c.actor, "cormorant", "records")

    assert changed.revision == current.revision and stamps(c) == good
    assert_received {:embed, ^model, ["cormorant"]}
    refute_received {:embed, _, _}
    Fake.clear()
    assert {_, :ready} = PassageIndex.rebuild(c.id)

    assert {:ok, %{meaning: :ready, results: []}} =
             Seshat.household_search(c.actor, "egret", "records")

    rev = current.revision
    assert [_, _] = stamps(c)
    assert Enum.any?(stamps(c), &match?([^rev, ^model, _, 0, _], &1))
  end

  test "33 rebuild and revocation", c do
    r = classify(c)
    assert {_, :ready} = PassageIndex.rebuild(c.id)
    assert [[_, _, 1, 0, _]] = original = stamps(c)
    spy()

    for change <- ["model='retired'", "projection=0"] do
      Scope.platform(fn ->
        Repo.query!("UPDATE seshat_house_passage SET " <> change <> " WHERE house=$1", [c.w.id])
      end)

      assert {_, :ready} = PassageIndex.rebuild(c.id)
      assert_received {:embed, _, ["iridescent egret"]}
      assert stamps(c) == original
    end

    write(c, [{r.path, "cormorant", %{}}])
    next = classify(c)
    assert {_, :ready} = PassageIndex.rebuild(c.id)
    assert_received {:embed, _, ["cormorant"]}
    assert [[revision, _, 1, 0, _]] = stamps(c)
    assert revision == next.revision
    assert [] == CommonRecall.admit(c.id, [r], nil, c.dyad)
    ballot(c, [], %{}, ["processor"])
    assert {_, :ready} = PassageIndex.rebuild(c.id)
    assert stamps(c) == []
    refute_received {:embed, _, _}
    assert read(c, r).content =~ "egret"
    assert read(c, next).content =~ "cormorant"
  end

  test "34 reproducible projection", c do
    write(c, [{"design/other.md", "iridescent egret", %{}}])
    r = classify(c)
    classify(c, "doc/design/other.md")
    t = turn(c)
    record(c, t, Uses.feedback(feedback(t, %{"used" => [r.citation]}), t.turn_ref))

    build = fn ->
      assert {_, :ready} = PassageIndex.rebuild(c.id)

      {Enum.map(rows(c), &{&1.unit, &1.citation, PassageIndex.chunks(&1)}), stamps(c),
       Enum.map(search(c, "egret"), & &1.unit), Repos.snapshot(c.w.repo), Repos.head(c.w.repo),
       totals(c)}
    end

    assert {_, [_, _], ["doc/design/other.md", "doc/design/plan.md"], {:ok, _}, {:ok, _},
            [%{used: 1}]} = first = build.()

    Scope.platform(fn ->
      Repo.query!("DELETE FROM seshat_house_passage WHERE house=$1", [c.w.id])
    end)

    assert first == build.()
  end

  test "35 migration mints no use", c do
    assert totals(c) == []
    assert Enum.all?(rows(c), &(&1.state == "unclassified"))
    # Replay the actual migration over a populated shelf in a sandbox-local schema.
    migration = Oneiroi.Repo.Migrations.SeshatHouseRetrieval

    unless Code.ensure_loaded?(migration) do
      Code.require_file("priv/repo/migrations/20261219001000_seshat_house_retrieval.exs")
    end

    Scope.platform(fn ->
      Runner.run(
        Repo,
        Repo.config(),
        20_261_219_001_000,
        migration,
        :forward,
        :change,
        :up,
        prefix: "pg_temp",
        log: false
      )

      assert [[0]] =
               Repo.query!("SELECT count(*) FROM pg_temp.seshat_house_passage").rows
    end)

    assert totals(c) == []
    assert {_, :ready} = PassageIndex.rebuild(c.id)
    classify(c)
    assert {_, :ready} = PassageIndex.rebuild(c.id)
    assert [_] = stamps(c)
    assert totals(c) == []
    assert exported_uses(c.id) == []
  end

  test "36 revoke before delivery", c do
    ballot(c, ["publication", "processor"])
    r = classify(c)
    t = %{turn(c) | audience: public()}
    assert {:ok, found} = Seshat.household_search(c.actor, "egret", "records", audience: public())
    Ledger.assemble(c.id, c.key, t.turn_ref, public(), [], [])
    delivered = HouseDelivery.search(t, found)
    assert Delivery.text(delivered) =~ "egret"
    [cached] = ambient(c)
    assert [^cached] = CommonRecall.admit(c.id, [cached], nil, public())
    assert {:ok, view} = Core.read_view(c.w)
    queued = [%{"k" => "doc", "p" => r.path, "s" => Files.files(view)[r.path]}]
    kept = Ledger.encode(Ledger.inputs(c.id, c.key, t.turn_ref))
    assert [] == Kumbukumbu.ledger_withheld(c.id, kept, public())
    assert ^queued = Changes.authorized(queued, view, c.w.id, c.id, public())
    assert {:ok, _} = Kumbukumbu.delivery_check(c.id, c.key, t.turn_ref, public())
    ballot(c, ["processor"])

    assert {:ok, %{results: []}} =
             Seshat.household_search(c.actor, "egret", "records", audience: public())

    assert [] == CommonRecall.admit(c.id, [cached], nil, public())
    refute [] == Kumbukumbu.ledger_withheld(c.id, kept, public())
    assert [] == Changes.authorized(queued, view, c.w.id, c.id, public())
    assert {:error, _} = Kumbukumbu.delivery_check(c.id, c.key, t.turn_ref, public())
    assert Delivery.text(HouseDelivery.search(t, found)) =~ "withheld_by_policy"
    assert Delivery.text(delivered) =~ "egret"
  end

  test "37 departure and rejoin", c do
    r = classify(c)
    t = turn(c)
    record(c, t, facts(t, r))
    [cached] = ambient(c)
    depart(c)
    assert {:error, _} = Seshat.household_read(c.actor, r.path)
    assert {:error, _} = Seshat.household_search(c.actor, "egret", "records")
    assert [] == ambient(c)
    assert [] == CommonRecall.admit(c.id, [cached], nil, c.dyad)
    assert %{labels: []} = CommonRecall.metadata(c.id, r.citation)
    assert Enum.any?(exported_uses(c.id), &(&1["target"] == r.citation and &1["stage"] == "read"))

    assert {:ok, _} =
             HouseholdRouter.dispatch(
               %Commands.JoinHouseholdResident{
                 id: c.w.id,
                 resident_id: c.id,
                 actor: c.a,
                 at: Clock.now()
               },
               consistency: ["gaia_household"]
             )

    assert [_] = ambient(c)
    assert [%{read: 1, used: 0, returned: 0}] = totals(c)
  end

  test "38 common selection and learning", c do
    r = classify(c)
    bookmark(c)
    assert {:ok, _} = Madeleine.refresh(c.id, c.actor)
    index = recall(c, "egret")
    assert Enum.sort(Enum.map(index.common, & &1.target)) == ["bookmark/1", r.citation]
    assert [budget] = Enum.uniq(Enum.map(index.common, & &1.budget))
    assert budget.spent <= CommonRecall.limits().ranked.tokens
    t = turn(c)
    answer = feedback(t, %{"used" => [1, r.citation]})
    uses = Uses.feedback(answer, t.turn_ref)
    used = for %{stage: "used", target: target} <- uses, do: target
    assert Enum.sort(used) == ["bookmark/1", r.citation]
    steps = Learning.steps(%{indexed: false, identity: t.turn_ref, used: used})
    assert steps[Learning.key("bookmark/1", r.citation)] == ["co-use"]
    assert steps[Learning.key(r.citation, "bookmark/1")] == ["co-use"]
  end

  test "39 legacy shelf counts", c do
    r = mixed(c)
    write(c, for(n <- 1..4, do: {"design/legacy#{n}.md", "old record", %{}}))

    write(c, [
      {"threads/2026-12-18-legacy/trunk.md", "untagged", %{}},
      {"threads/2026-12-18-legacy/replies/001-lily.md", "untagged reply", %{"reply" => "1"}}
    ])

    assert Units.counts(rows(c)) == %{
             "thread" => %{"unclassified" => 1},
             "reply" => %{"unclassified" => 1},
             "design" => %{"classified" => 2, "conflicting" => 1, "unclassified" => 6}
           }

    assert [hit] = ambient(c)
    assert hit.citation == r.citation
    assert {:ok, doc} = Seshat.household_read(c.actor, "design/legacy1.md")
    assert doc.content =~ "old record"
  end

  @tag catalogue: false
  test "40 the embedding processor takes the domain's default, with no catalogue", c do
    assert Gaia.house_domains(c.w.id)["domains"] == []
    r = classify(c, "doc/design/plan.md", ["common-room"])
    spy()
    assert {_, :ready} = PassageIndex.rebuild(c.id)
    assert_received {:embed, _, ["iridescent egret"]}
    assert [[_, _, _, 0, _]] = stamps(c)
    index = recall(c, "egret")
    assert Enum.any?(index.common, &(&1.target == r.citation))
    assert [] == Units.allowed(c.id, [row(c)], public())

    # A domain whose default denies still blocks it, with no deny named.
    ballot(c, [])
    closed = classify(c, "doc/design/other.md", ["closed"])
    assert {_, :ready} = PassageIndex.rebuild(c.id)
    refute_received {:embed, _, ["legacy withheld"]}
    assert [] == Units.allowed(c.id, [closed], PassageIndex.processor())
    assert [_] = Units.allowed(c.id, [row(c)], PassageIndex.processor())
    assert [_] = stamps(c)
  end

  defp full_loads(fun) do
    owner = self()
    tracer = spawn_link(fn -> count_loads(owner, 0) end)
    session = :trace.session_create(:house_loads, tracer, [])
    assert :trace.function(session, {Units, :enumerate, 2}, true, [:local]) > 0
    :trace.process(session, owner, true, [:call])
    result = fun.()
    ref = :trace.delivered(session, owner)
    assert_receive {:trace_delivered, ^owner, ^ref}, 1000
    :trace.session_destroy(session)
    send(tracer, {:count, owner})
    assert_receive {:loads, n}, 1000
    {result, n}
  end

  defp count_loads(owner, n) do
    receive do
      {:trace, _, :call, {Units, :enumerate, _}} -> count_loads(owner, n + 1)
      {:count, ^owner} -> send(owner, {:loads, n})
    end
  end

  test "41 a turn loads the house once and rechecks it before it returns", c do
    r = classify(c)
    {trunk, reply} = discussion(c)
    assert {_, :ready} = PassageIndex.rebuild(c.id)
    text = "egret\n\norchid at noon\n\n#{r.citation}"

    {{_, index}, loads} =
      full_loads(fn -> Turn.Assembly.turn_sections(%{slug: c.slug}, turn(c), text) end)

    assert loads == 1
    targets = Enum.map(index.common, & &1.target)
    assert r.citation in targets and reply.citation in targets
    refute Map.has_key?(index, :house_turn)

    # A unit changed between the selection and the return is caught by
    # the cheap head recheck, which loads the house again only then.
    house = Seshat.house_turn(c.id, c.slug, c.dyad)
    assert {_, 0} = full_loads(fn -> Seshat.house_recheck(house) end)
    assert {:ok, _} = Units.classify(c.a, trunk.citation, ["closed"], "restrict", "moved")
    assert {moved, 1} = full_loads(fn -> Seshat.house_recheck(house) end)
    labels = fn h -> Seshat.house_metadata(h, [reply.citation])[reply.citation].labels end
    assert Enum.any?(labels.(moved), &(&1["domain"] == "closed"))
    refute Enum.any?(labels.(house), &(&1["domain"] == "closed"))
  end

  test "9.25/q1 witness search billing", c do
    classify(c)
    assert {_, :ready} = PassageIndex.rebuild(c.id)
    Clock.Fake.advance(60)
    second = Fixtures.resident!(%{id: c.a.id})
    on_exit(fn -> File.rm_rf!(SimaQian.Backup.dir(second.id)) end)
    assert {:ok, %{meaning: :ready}} = Seshat.household_search(c.a, "egret", "records")
    since = DateTime.add(Clock.now(), -3600)

    assert [%{key: "embeddings", calls: 2}] =
             Nisaba.spend(c.id, :witness, :purpose, since)

    assert [] == Nisaba.spend(second.id, :witness, :purpose, since)
    other = Actor.new(:witness, Fixtures.account!().id)

    assert {:ok, _} =
             HouseholdRouter.dispatch(
               %Commands.JoinHouseholdWitness{
                 id: c.w.id,
                 account_id: other.id,
                 actor: c.a,
                 at: Clock.now()
               },
               consistency: ["gaia_household"]
             )

    spy()

    assert {:error, %{site: :seshat_house_search_no_resident}} =
             Seshat.household_search(other, "egret", "records")

    refute_received {:embed, _, _}

    assert [%{key: "embeddings", calls: 2}] =
             Nisaba.spend(c.id, :witness, :purpose, since)
  end

  # A house whose first resident member is held, its second not.
  defp held_first(c) do
    witness = Fixtures.account!()
    a = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", a)
    {:ok, _} = Seshat.household_propose_contract(a, "Our house", "founding")
    held = Fixtures.resident!(witness)
    # Apart on the fake clock: a join's time is its creation's, and two
    # at one instant would be listed in no fixed order.
    Clock.Fake.advance(1)
    payer = Fixtures.resident!(witness)
    Fixtures.agreed!(payer.id, witness.id)
    actor = Actor.new(:resident, payer.id)
    {:ok, _} = Seshat.household_name(a, "nest#{System.unique_integer([:positive])}")
    {:ok, w} = Core.participate(actor)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [held, payer], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    house = %{
      c
      | id: payer.id,
        actor: actor,
        a: a,
        w: w,
        slug: payer.slug,
        dyad: Audience.audience("dyad", payer.id)
    }

    write(house, [{"design/plan.md", "iridescent egret", %{}}])
    # The held resident cannot vote, so the ballot closes at its term.
    ballot(Map.put(house, :votes, [{a, "yes"}, {actor, "yes"}]), [])
    {house, held}
  end

  test "9.25/q3 a held first resident: the next resident pays and the house is indexed", c do
    {h, held} = held_first(c)
    r = classify(h)
    assert [held.id, h.id] == for(m <- h.w.members, m.kind == "resident", do: m.id)
    assert AgathosDaimon.held?(held.id)
    assert h.id == HouseIndexWorker.payer(h.w.members)

    :ok = HouseIndexWorker.queue_house(h.w)
    job = %{"house" => h.w.id, "resident_id" => h.id}
    assert_enqueued(worker: HouseIndexWorker, args: job)
    since = DateTime.add(Clock.now(), -3600)
    spy()

    assert :ok = perform_job(HouseIndexWorker, Map.put(job, "pass", 0))
    assert_received {:embed, _, ["iridescent egret"]}

    assert [%{key: "embeddings", calls: 1}] =
             Nisaba.spend(h.id, :witness, :purpose, since)

    assert [] == Nisaba.spend(held.id, :witness, :purpose, since)

    assert {:ok, %{meaning: :ready, results: [hit]}} =
             Seshat.household_search(h.actor, "egret wings", "records")

    assert hit.citation == r.citation
    refute hit.snippet =~ "wings"
    assert_received {:embed, _, ["egret wings"]}

    # The tick chooses the same payer for the house.
    assert :ok = perform_job(HouseIndexWorker, %{})
    assert_enqueued(worker: HouseIndexWorker, args: job)

    refute_enqueued(
      worker: HouseIndexWorker,
      args: %{"house" => h.w.id, "resident_id" => held.id}
    )

    # A payer held by the time her pass runs, and a house none can pay,
    # are logged; nothing is embedded.
    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert :ok =
                 perform_job(HouseIndexWorker, %{
                   "house" => h.w.id,
                   "resident_id" => held.id,
                   "pass" => 0
                 })

        assert :ok =
                 HouseIndexWorker.queue_house(%{
                   id: h.w.id,
                   members: [%{kind: "resident", id: held.id}]
                 })
      end)

    assert log =~ "payer can no longer read the house"
    assert log =~ "no resident of a house can pay"
    refute_received {:embed, _, _}
  end

  test "9.25 a pass loads the house once, its head read before each call", c do
    write(c, [{"design/long.md", "first egret\n\nsecond heron\n\nthird crane", %{}}])
    long = classify(c, "doc/design/long.md")
    assert length(PassageIndex.chunks(long)) == 3
    configure(%{{:seshat, :embed_batch_inputs} => 1})
    spy()

    assert {{:ok, %{more: false}}, 1} = full_loads(fn -> PassageIndex.pass(c.id) end)
    assert_received {:embed, _, [_]}
    assert_received {:embed, _, [_]}
    assert_received {:embed, _, [_]}
    refute_received {:embed, _, _}

    # Every call has its processing record, written before it.
    assert [[3]] =
             Scope.platform(fn ->
               Repo.query!(
                 "SELECT count(*)::int FROM seshat_house_processing WHERE house=$1",
                 [c.w.id]
               ).rows
             end)
  end

  test "9.25 a unit restricted mid-pass is skipped with no call; the pass goes on", c do
    r = classify(c)
    write(c, [{"design/heron.md", "heron", %{}}])
    classify(c, "doc/design/heron.md")

    Process.put({Fake, :observe_embedding}, fn model, texts ->
      unless Process.get(:restricted) do
        Process.put(:restricted, true)
        assert {:ok, _} = Units.classify(c.a, r.citation, ["closed"], "restrict", "moved")
      end

      send(self(), {:embed, model, texts})
    end)

    # The head moved once, so the pass loads the house twice, not per
    # batch; the restriction's own act reads it once more.
    assert {{:ok, %{more: true}}, 3} = full_loads(fn -> PassageIndex.pass(c.id) end)
    assert_received {:embed, _, ["heron"]}
    refute_received {:embed, _, _}
    assert {:ok, %{more: false}} = PassageIndex.pass(c.id)
    refute_received {:embed, _, _}
  end

  test "9.25 a classified unit with no words waits for no vectors", c do
    write(c, [{"design/blank.md", "", %{}}])
    blank = classify(c, "doc/design/blank.md")
    assert [] == PassageIndex.chunks(blank)
    assert [_] = Units.allowed(c.id, [blank], PassageIndex.processor())
    assert {_, :ready} = PassageIndex.rebuild(c.id)
    assert :ready == PassageIndex.status(c.w, [blank])
    assert {:ok, %{meaning: :ready}} = Seshat.household_search(c.actor, "egret", "records")
  end

  test "9.25 a domain that keeps the payer out is still indexed for her housemate", c do
    r = classify(c)
    # Apart on the fake clock, so the roster's order is join order.
    Clock.Fake.advance(1)
    other = Fixtures.resident!(%{id: c.a.id})
    Fixtures.agreed!(other.id, c.a.id)
    on_exit(fn -> File.rm_rf!(SimaQian.Backup.dir(other.id)) end)
    mate = Actor.new(:resident, other.id)
    assert {:ok, house} = Core.participate(mate)

    # The pool denies the first resident's own dyad, by id, and still
    # allows the processor: she pays for the house and cannot read it.
    votes = [{c.a, "yes"}, {mate, "yes"}, {c.actor, "yes"}]
    ballot(Map.put(c, :votes, votes), [], %{}, [%{kind: "dyad", id: c.id}])
    assert c.id == HouseIndexWorker.payer(house.members)
    assert [] == Units.allowed(c.id, [row(c)], c.dyad)
    assert [_] = Units.allowed(c.id, [row(c)], PassageIndex.processor())
    spy()

    assert {:ok, %{more: false}} = PassageIndex.pass(c.id)
    assert_received {:embed, _, ["iridescent egret"]}
    assert [_] = written = stamps(c)

    # A further pass, with nothing waiting, keeps the unit's vectors.
    assert {:ok, %{more: false}} = PassageIndex.pass(c.id)
    refute_received {:embed, _, ["iridescent egret"]}
    assert written == stamps(c)

    assert {:ok, %{meaning: :ready, results: [hit]}} =
             Seshat.household_search(mate, "egret", "records")

    assert hit.citation == r.citation

    # The payer's own search and recall show nothing of it.
    assert {:ok, found} = Seshat.household_search(c.actor, "egret", "records")
    assert found.results == []
    index = recall(c, "egret")
    assert index.near_misses == [] and index.considered == 0 and index.common == []

    for secret <- [r.title, r.author, "egret", r.citation, "degraded"],
        do: refute(inspect({found.results, index.text}) =~ secret)

    assert written == stamps(c)
  end
end
