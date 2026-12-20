defmodule Oneiroi.Seshat.HouseRetrievalTest do
  use Oneiroi.DataCase, async: false
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Delivery
  alias Oneiroi.Brain.Recall
  alias Oneiroi.Brain.Tools.Bookmarks
  alias Oneiroi.Brain.Tools.Household
  alias Oneiroi.Brain.Turn
  alias Oneiroi.Brain.Uses
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.HouseholdRouter
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Audience
  alias Oneiroi.Kumbukumbu.CommonRecall
  alias Oneiroi.Kumbukumbu.Learning
  alias Oneiroi.Kumbukumbu.Ledger
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.Changes
  alias Oneiroi.Seshat.Household.Core
  alias Oneiroi.Seshat.Household.Files
  alias Oneiroi.Seshat.Household.Units
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Export
  alias Oneiroi.SimaQian.Repos

  setup do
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

    ballot(ctx, ["processor"])
    {:ok, ctx}
  end

  defp ballot(c, allow, authority \\ %{}) do
    ds =
      for {slug, default, grants} <- [{"pool", "allow", allow}, {"closed", "deny", []}] do
        %{
          slug: slug,
          description: "House #{slug}",
          default: default,
          allow: Enum.map(grants, &%{kind: &1, id: "*"}),
          deny: []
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

    for actor <- [c.a, c.actor],
        do: assert(:ok == Gaia.vote_household_ballot(c.w.id, n, "yes", actor))

    assert {:ok, %{passed: true}} = Gaia.close_household_ballot(c.w.id, n, c.a)
  end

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

          {:put, path, Files.render(fields, body), Files.files(view)[path]}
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

  test "1, 19, 32: actual provider calls for classified words and one query, with an empty bookmark index",
       c do
    r = classify(c)

    Process.put({Fake, :observe_embedding}, fn model, texts ->
      if texts == ["iridescent egret"] do
        assert [[%{"unit" => "doc/design/plan.md", "decision" => decision}, nil]] =
                 Scope.platform(fn ->
                   Repo.query!(
                     "SELECT record, cost_nanos FROM seshat_house_processing WHERE house=$1",
                     [c.w.id]
                   ).rows
                 end)

        assert is_binary(decision)
      end

      send(self(), {:embed, model, texts})
    end)

    assert {:ok, %{results: [hit | _], meaning: :ready}} =
             Seshat.household_search(c.actor, "iridescent", "records")

    assert hit.citation == r.citation
    assert hit.revision == r.revision and hit.passage == 0
    assert {:ok, doc} = Seshat.household_read(c.actor, hit.path)
    assert doc.content =~ hit.snippet |> String.trim_trailing("…")
    assert_received {:embed, model, ["iridescent egret"]}
    assert_received {:embed, ^model, ["iridescent"]}
    refute_received {:embed, _, _}

    assert {:ok, %{meaning: :ready, results: [semantic]}} =
             Seshat.household_search(c.actor, "egret wings", "records")

    assert semantic.citation == r.citation
    assert_received {:embed, ^model, ["egret wings"]}
    refute_received {:embed, _, _}
    assert Seshat.house_memory?(c.id, c.dyad)
    vector = Kumbukumbu.memory_query(c.id, "egret", c.actor, additional: true)
    assert is_list(vector)
    assert {[candidate], :ready} = Seshat.house_candidates(c.id, c.slug, c.dyad, vector)
    assert candidate.semantic > 0
    assert_received {:embed, ^model, ["egret"]}
    refute_received {:embed, _, _}
    {_, index} = Turn.Assembly.turn_sections(%{slug: c.slug}, turn(c), "egret")
    assert Enum.any?(index.common, &(&1.target == r.citation))
    assert_received {:embed, ^model, ["egret"]}
    refute_received {:embed, _, _}
    Fake.embed_fail(:transport)

    assert {:ok, %{meaning: :degraded, results: [_]}} =
             Seshat.household_search(c.actor, "iridescent", "records")

    assert {[same], :ready} = Seshat.house_candidates(c.id, c.slug, c.dyad, vector)
    assert same.semantic == candidate.semantic
  end

  defp turn(c),
    do: %Turn{
      resident_id: c.id,
      resident: c.actor,
      session_key: c.key,
      slug: c.slug,
      turn_ref: Ecto.UUID.generate(),
      audience: c.dyad
    }

  test "2, 3, 8, 9, 24, 25: a muted discussion has independently pinned replies and no duplicated draft",
       c do
    rev = row(c).revision
    path = "threads/2026-12-18-pond"
    ref = "thread/2026-12-18-pond"

    write(c, [
      {path <> "/trunk.md", "discussion", %{"doc" => "design/plan.md"}},
      {path <> "/replies/001-lily.md", "orchid at noon", %{"reply" => "1", "doc_commit" => rev}}
    ])

    trunk = classify(c, ref)
    reply = classify(c, ref <> "/1")
    assert :ok = Gaia.set_household_mentions(c.w.id, path, true, c.actor)
    assert Gaia.household_muted?(c.w.id, c.id, path)
    assert {:ok, %{results: [hit | _]}} = Seshat.household_search(c.actor, "orchid", "threads")
    assert hit.author == "Lily" and hit.at != nil and hit.citation == reply.citation
    assert hit.draft == rev and hit.document == "design/plan.md"
    assert hit.snippet =~ "orchid"
    refute hit.snippet =~ "discussion"
    assert {:ok, %{results: [doc]}} = Seshat.household_search(c.actor, "iridescent", "everything")
    assert doc.discussion == [path]
    Process.put({Fake, :observe_embedding}, fn _, texts -> send(self(), {:embed, texts}) end)

    write(c, [
      {path <> "/reacts.md", "like", %{}},
      {path <> "/replies/002-lily.md", "new words", %{"reply" => "2"}}
    ])

    assert row(c, ref).revision == trunk.revision
    assert row(c, ref <> "/1").draft == rev
    assert {candidates, _} = Seshat.house_candidates(c.id, c.slug, c.dyad, nil)
    assert length(candidates) == 2
    thread = Enum.find(candidates, &(&1.kind == "thread"))

    score = fn candidate ->
      result =
        CommonRecall.select("discussion", [candidate], [], MapSet.new(), CommonRecall.limits())

      hd(result.ranked).score
    end

    assert score.(thread) > score.(%{thread | evidence: []})
    refute Enum.any?(thread.evidence, &(&1.origin == "people"))
    assert Enum.all?(candidates, fn r -> Enum.any?(r.evidence, &(&1.origin == "authored")) end)
    refute_received {:embed, _}
    assert {:ok, pin} = Seshat.household_read(c.actor, path, at: reply.revision)
    refute pin.content =~ "new words"
    assert pin.content =~ "orchid"
    assert {:ok, cite} = Seshat.house_citation(reply.citation)
    assert {:ok, cited} = Seshat.household_read_cited(c.actor, cite)
    assert cited.content =~ "orchid"
    assert {:error, _} = Seshat.household_read_cited(c.actor, %{cite | path: path <> "/99"})
  end

  test "4, 20, 21, 22, 23: promoted words have their own history even with no readable source",
       c do
    file = "writing/bird.md"
    path = "shared/#{c.slug}/#{file}"
    unit = "doc/" <> path
    meta = %{"mode" => "mirror", "source" => "#{c.slug}:#{file}@deadbeef"}
    write(c, [{path, "v1 snapshot", meta}])
    old = classify(c, unit)
    assert {[copy], _} = Seshat.house_candidates(c.id, c.slug, c.dyad, nil)
    assert copy.pair == nil
    assert {:ok, %{results: [hit]}} = Seshat.household_search(c.actor, "snapshot", "records")
    assert hit.source == meta["source"] and hit.citation == old.citation
    write(c, [{path, "v2 snapshot", %{meta | "source" => "#{c.slug}:#{file}@beeffeed"}}])
    assert row(c, unit).state == "unclassified"
    current = classify(c, unit)
    refute old.revision == current.revision
    assert {:ok, historical} = Seshat.household_read(c.actor, path, at: old.revision)
    assert historical.content =~ "v1 snapshot"
    assert historical.since
    assert {:error, _} = Seshat.household_read(c.actor, path, at: "badbadbad")
    write(c, [{path, "v2 snapshot", Map.put(meta, "unpromoted_at", "today")}])
    refute row(c, unit).current
    assert {[], _} = Seshat.house_candidates(c.id, c.slug, c.dyad, nil)
    assert {:ok, _} = Seshat.household_read(c.actor, path, at: old.revision)
    write(c, [{path, "bad", %{meta | "source" => "other:#{file}@deadbeef"}}])
    assert row(c, unit).state == "unresolved"

    assert {:ok, %{results: [], meaning: :degraded}} =
             Seshat.household_search(c.actor, "bad", "records")
  end

  test "5, 6, 7, 26, 38: the receiving context selects one representative under one cap", c do
    r = classify(c)
    {[copy], _} = Seshat.house_candidates(c.id, c.slug, c.dyad, nil)

    local = %{
      copy
      | citation: "writing/plan",
        kind: "writing",
        excerpt: "private draft",
        evidence: []
    }

    private = %{copy | pair: {local.citation, true, "old"}}
    assert [chosen] = Recall.representatives([private, local])
    assert chosen.citation == local.citation
    assert chosen.detail =~ r.citation
    shared = %{copy | pair: {local.citation, false, "old"}}
    assert [^shared] = Recall.representatives([local, shared])
    limits = %{CommonRecall.limits() | ranked: %{lines: 1, tokens: 500}}
    result = CommonRecall.select("egret", [local, copy], [], MapSet.new(), limits)
    assert [winner] = result.ranked
    assert winner.candidate == %{copy | source: nil, evidence: Enum.sort(copy.evidence)}
    assert result.ranked_tokens <= 500
    assert [%{reason: :budget}] = result.near_misses
    index = Recall.assemble(turn(c), c.slug, "egret", nil, [])
    assert Enum.any?(index.common, &(&1.target == r.citation and &1.revision == r.revision))
    facts = Uses.from_injections([%{label: "index", common: index.common, seeds: []}])
    assert Enum.map(facts, & &1.stage) |> Enum.sort() == ["considered", "returned"]
    assert Enum.all?(facts, &(&1.via == "index"))
    assert %{} = CommonRecall.metadata(c.id, r.citation)
    miss = Recall.assemble(turn(c), c.slug, "distant", nil, [])
    assert [%{target: target, revision: rev, reason: :below_threshold}] = miss.near_misses
    assert target == r.citation and rev == r.revision
    assert miss.common == []
  end

  test "10, 27, 28, 29, 30, 31: read, output, list and honest feedback remain separate", c do
    r = classify(c)
    t = turn(c)
    page = Household.call("household_read", %{"path" => r.path}, t)

    assert [%{target: target, stage: "read", via: "household_read"} = read] =
             Delivery.facts(page, "household_read")

    assert target == r.citation
    assert read.evidence.revision == r.revision
    refute Jason.encode!(read) =~ "egret"
    assert [%{target: ^target, stage: "used"}] = Uses.from_reply(target, c.slug)
    assert :ok = Kumbukumbu.record_retrieval(c.id, c.key, t.turn_ref, [read], c.actor)

    assert [%{stage: "read", target: ^target, via: "household_read", evidence: evidence}] =
             Scope.resident(c.id, fn -> Kumbukumbu.Store.retrieval_evidence(c.id, t.turn_ref) end)

    assert evidence["revision"] == r.revision
    refute Jason.encode!(evidence) =~ "egret"

    assert [%{read: 1, returned: 0, used: 0, target: ^target}] =
             Kumbukumbu.retrieval({:resident, c.id}, [])

    assert [] = Uses.from_call("household_react", %{}, "liked", c.slug)

    assert {:turn_update, _, answer} =
             Bookmarks.call(
               "memory_feedback",
               %{"used" => [target, "house/else:doc/design/plan.md", "bad!"]},
               t
             )

    assert answer.feedback.answer.used == [target]
    assert length(answer.feedback.answer.refused) == 2

    assert [%{stage: "feedback"}, %{stage: "used", target: ^target}] =
             Uses.feedback(answer.feedback.answer, t.turn_ref)

    uses = Uses.feedback(answer.feedback.answer, t.turn_ref)
    assert :ok = Kumbukumbu.record_retrieval(c.id, c.key, t.turn_ref, uses, c.actor)

    assert [%{read: 1, returned: 0, used: 1, target: ^target}] =
             Kumbukumbu.retrieval({:resident, c.id}, [])

    exported = exported_uses(c.id)
    facts = Enum.filter(exported, &(&1["target"] == target))
    assert Enum.sort(Enum.map(facts, & &1["stage"])) == ["read", "used"]
    assert Enum.all?(facts, &(is_binary(&1["via"]) and &1["evidence"]["revision"] == r.revision))
    assert Enum.any?(exported, &(&1["stage"] == "feedback"))
    refute Jason.encode!(exported) =~ "egret"

    assert {:turn_update, _, empty} = Bookmarks.call("memory_feedback", %{"used" => []}, t)
    assert {:turn_update, _, flag} = Bookmarks.call("memory_feedback", %{"no_memory" => true}, t)
    refute empty.feedback.answer.reading == flag.feedback.answer.reading
    shelf = Household.call("household_list", %{}, t)
    facts = Delivery.facts(shelf, "household_list")
    assert Enum.any?(facts, &(&1.target == target))
    assert Enum.all?(facts, &(&1.stage == "returned"))
    learning = %{indexed: false, returned: %{target => "index"}, identity: "turn/1", used: []}
    assert Learning.steps(learning) == %{}
    assert map_size(Learning.steps(%{learning | used: [target]})) == 2
  end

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

  test "11, 12, 13, 13a: the author classifies, restrictions persist and only named authority resolves",
       c do
    r = row(c)
    assert {:error, _} = Units.classify(c.a, r.citation, ["pool"], "classify", "not mine")
    r = classify(c)
    assert List.last(r.history)["actor"] == c.id
    assert {:ok, _} = Units.classify(c.a, r.citation, ["closed"], "restrict", "immediate")
    restricted = row(c)
    assert restricted.domains == ["pool", "closed"]
    assert Units.allowed(c.id, [restricted], c.dyad) == []

    assert Units.inherit(%{r | domains: ["common-room"]}, restricted).domains == [
             "pool",
             "closed",
             "common-room"
           ]

    write(c, [{r.path, "ordinary edit", %{}}])
    next = classify(c)
    assert next.domains == restricted.domains
    assert {:ok, _} = Units.classify(c.a, next.citation, ["pool"], "correct", "wait")
    assert row(c).state == "conflicting"
    ballot(c, ["processor"], %{"resolve" => [c.a.id]})
    assert {:ok, _} = Units.classify(c.a, next.citation, ["pool"], "resolve", "authorized")
    assert [resolved] = Units.allowed(c.id, rows(c), c.dyad)
    assert resolved.domains == ["pool"]
  end

  test "13b, 13c, 13d, 17, 36: later grants and revocation decide the same inherited ledger", c do
    assert [%{"description" => "House pool"} | _] = Gaia.house_domains(c.w.id)["domains"]
    r = classify(c)
    public = Audience.audience("publication", "world")

    ledger =
      Ledger.read_inputs("read/" <> r.citation, r.citation, r.labels, "words") |> Ledger.encode()

    refute Kumbukumbu.ledger_withheld(c.id, ledger, public) == []
    ballot(c, ["publication", "processor"])
    assert Kumbukumbu.ledger_withheld(c.id, ledger, public) == []
    assert [allowed] = Units.allowed(c.id, rows(c), public)
    assert {:ok, view} = Core.read_view(c.w)
    queued = [%{"k" => "doc", "p" => r.path, "s" => Files.files(view)[r.path]}]
    assert ^queued = Changes.authorized(queued, view, c.w.id, c.id, public)
    assert allowed.revision == r.revision and allowed.history == r.history
    ballot(c, ["processor"])
    refute Kumbukumbu.ledger_withheld(c.id, ledger, public) == []
    assert [] == Units.allowed(c.id, [allowed], public)
    assert [] == Changes.authorized(queued, view, c.w.id, c.id, public)
    assert {:error, refusal} = Seshat.household_read(c.actor, r.path, audience: public)
    assert refusal.meaning =~ "withheld_by_policy (decision "
    refute refusal.meaning =~ "plan"
    refute refusal.meaning =~ "pool"
    assert {:ok, _} = Units.classify(c.a, r.citation, ["closed"], "restrict", "changes")
    assert [] == CommonRecall.admit(c.id, [r], nil, c.dyad)
  end

  test "14, 15, 16, 32, 33, 34, 35, 39: no processor leakage from a mostly legacy shelf", c do
    write(c, [
      {"design/denied.md", "deny secret", %{}},
      {"design/conflict.md", "conflict secret", %{}},
      {"design/old.md", "old secret", %{}}
    ])

    assert {:ok, _} =
             Repos.write(
               {:resident, c.id},
               [{:create, "writing/secret.md", "private source secret"}],
               "private",
               Repos.platform()
             )

    classify(c, "doc/design/denied.md", ["closed"])
    conflict = classify(c, "doc/design/conflict.md")
    {:ok, _} = Units.classify(c.a, conflict.citation, ["pool"], "dispute", "waiting")
    Process.put({Fake, :observe_embedding}, fn _, texts -> send(self(), {:embed, texts}) end)
    assert {:ok, %{results: [hit]}} = Seshat.household_search(c.actor, "legacy", "records")
    assert hit.state == "unclassified"
    assert {:ok, _} = Seshat.household_read(c.actor, hit.path)
    assert_received {:embed, ["legacy"]}
    refute_received {:embed, _}

    assert {:ok, %{results: []}} =
             Seshat.household_search(c.actor, "secret", "records",
               audience: Audience.audience("household", c.w.id)
             )

    assert_received {:embed, ["secret"]}
    refute_received {:embed, _}
    r = classify(c)
    assert rows(c) == rows(c)
    assert {:ok, before_index} = Repos.head(c.w.repo)

    assert Enum.frequencies_by(rows(c), &{&1.kind, &1.state}) == %{
             {"design", "classified"} => 2,
             {"design", "conflicting"} => 1,
             {"design", "unclassified"} => 2
           }

    assert {[one], _} = Seshat.house_candidates(c.id, c.slug, c.dyad, nil)
    assert one.citation == r.citation
    assert {:ok, ^before_index} = Repos.head(c.w.repo)
    assert_received {:embed, ["iridescent egret"]}
    refute_received {:embed, _}
    assert [] == Kumbukumbu.retrieval({:resident, c.id}, [])
    assert {:ok, _} = Units.classify(c.a, r.citation, ["closed"], "restrict", "revoke")
    assert {[], _} = Seshat.house_candidates(c.id, c.slug, c.dyad, nil)
    refute_received {:embed, _}
  end

  test "32, 33, 34: a failed source refresh preserves the prior index without serving it as current",
       c do
    before = classify(c)
    assert {:ok, %{meaning: :ready}} = Seshat.household_search(c.actor, "egret", "records")

    stamps = fn ->
      Scope.platform(fn ->
        Repo.query!("SELECT revision FROM seshat_house_passage WHERE house=$1", [c.w.id]).rows
      end)
    end

    assert stamps.() == [[before.revision]]
    write(c, [{before.path, "cormorant", %{}}])
    current = classify(c)
    Fake.embed_fail(:transport)

    assert {:ok, %{meaning: :degraded, results: [hit]}} =
             Seshat.household_search(c.actor, "cormorant", "records")

    assert hit.revision == current.revision
    assert stamps.() == [[before.revision]]
    Fake.clear()

    assert {:ok, %{meaning: :ready, results: []}} =
             Seshat.household_search(c.actor, "egret", "records")

    assert stamps.() == [[current.revision]]
    assert [] == CommonRecall.admit(c.id, [before], nil, c.dyad)
  end

  test "4, 23: another member's snapshot is a house target in its own right", c do
    path = "shared/other/design/shore.md"
    source = "other:design/shore.md@deadbeef"
    write(c, [{path, "shoal", %{"by_id" => c.a.id, "mode" => "mirror", "source" => source}}])
    r = row(c, "doc/" <> path)
    assert {:ok, _} = Units.classify(c.a, r.citation, ["pool"], "classify", "shared")
    assert {[copy], _} = Seshat.house_candidates(c.id, c.slug, c.dyad, nil)
    assert is_nil(copy.pair)

    assert {:ok, %{results: [%{source: ^source, citation: citation}]}} =
             Seshat.household_search(c.actor, "shoal", "records")

    assert citation == r.citation
  end

  test "18, 37: a nonmember cannot use the cached house target or read its source", c do
    r = classify(c)
    assert {[_], _} = Seshat.house_candidates(c.id, c.slug, c.dyad, nil)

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

    assert {:error, _} = Seshat.household_read(c.actor, r.path)
    assert {:error, _} = Seshat.household_search(c.actor, "egret", "records")
    assert {[], _} = Seshat.house_candidates(c.id, c.slug, c.dyad, nil)
    assert %{labels: []} = CommonRecall.metadata(c.id, r.citation)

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

    assert {[_], _} = Seshat.house_candidates(c.id, c.slug, c.dyad, nil)
    assert [] = Kumbukumbu.retrieval({:resident, c.id}, [])
    other = Fixtures.resident!(Fixtures.account!())
    actor = Actor.new(:resident, other.id)
    assert {:error, _} = Seshat.household_read(actor, r.path)
    assert {:error, _} = Seshat.household_search(actor, "egret", "records")
    assert {[], _} = Seshat.house_candidates(other.id, other.slug, c.dyad, nil)
    assert [] == CommonRecall.admit(other.id, [Map.put(r, :citation, r.citation)], nil, c.dyad)
    assert %{labels: []} = CommonRecall.metadata(other.id, r.citation)
  end
end
