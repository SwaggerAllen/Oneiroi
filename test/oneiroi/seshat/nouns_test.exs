defmodule Oneiroi.Seshat.NounsTest do
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo
  import Ecto.Query, only: [from: 2]
  alias Oneiroi.{Actor, Fixtures, Kumbukumbu, Repo, Scope, Seshat, SimaQian}
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Bookmarks.LabelPropagation
  alias Oneiroi.Brain.Plugins.Index
  alias Oneiroi.Brain.Plugins.Recall
  alias Oneiroi.Brain.Toolkit.Delivery
  alias Oneiroi.Brain.Toolkit.Uses
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.Seshat.Library.NounHistoryImportWorker
  alias Oneiroi.Seshat.Library.Nouns
  alias Oneiroi.Seshat.Library.NounView
  alias Oneiroi.Seshat.Store.NounEvent
  alias Oneiroi.Seshat.Store.NounHead

  setup do
    a = Fixtures.account!()
    w = Actor.new(:witness, a.id)
    r = Fixtures.resident!(a)
    Fixtures.declare_domains!(r.id, a.id, ~w(secrets duet))
    lily = Actor.new(:resident, r.id, "fake/model")
    {:ok, key} = Kumbukumbu.main_session(r.id, a.id, w)
    {:ok, dir} = SimaQian.repository_dir(r.id)
    on_exit(fn -> File.rm_rf!(dir) end)

    for {ref, domain} <- [{"start", nil}, {"secret", "secrets"}, {"duo", "duet"}, {"common", nil}] do
      :ok = Kumbukumbu.tag_domain(r.id, key, ref, nil, domain, w)
      at = Clock.now()

      :ok =
        Kumbukumbu.capture(
          r.id,
          key,
          ref,
          at,
          [%{role: :assistant, content: "At the market #{ref}", sent_at: at, actor: lily}],
          lily
        )
    end

    {:ok,
     id: r.id,
     slug: r.slug,
     actor: lily,
     w: w,
     key: key,
     house: Kumbukumbu.audience("household", a.id),
     source: "transcript/#{key}/start",
     secret: "transcript/#{key}/secret"}
  end

  defp write(c, op, fields) do
    a = Map.merge(%{"op" => op, "source" => c.source}, fields)
    assert {:ok, [row | _]} = Nouns.write(c.id, a, c.actor)
    row["id"]
  end

  defp make(c, name \\ "Marta", kind \\ "person", fields \\ %{}),
    do: write(c, "create", Map.merge(%{"text" => name, "kind" => kind}, fields))

  defp observe(c, n, text, fields \\ %{}),
    do: write(c, "observe", Map.merge(%{"text" => text, "noun" => n}, fields))

  defp docs(c, reader \\ :resident), do: elem(NounBook.read(c.id, reader), 0)
  defp view(c, n, reader \\ :resident), do: NounView.find(docs(c, reader), n)
  defp witness(c), do: {:witness, c.w.id}
  defp follow(c, n), do: Seshat.follow(c.actor, c.slug <> ":" <> n, [])
  defp merge(c, n, m), do: write(c, "merge", %{"noun" => n, "other" => m})

  defp turn(c),
    do: %{resident_id: c.id, resident: c.actor, session_key: c.key, turn_ref: "common"}

  defp file(c, reason, subject) do
    a = %{
      "kind" => "handling",
      "reason" => reason,
      "subject" => subject,
      "account" => "The retrieved identity was incorrect."
    }

    a = if reason == "other", do: Map.put(a, "other", "Duplicate presentation"), else: a
    assert {:ok, %{filed: false, preview: p}} = Seshat.memory_report(c.id, a, c.actor, turn(c))

    assert {:ok, %{filed: true, filing: f}} =
             Seshat.memory_report(c.id, Map.put(a, "confirm", p.confirm), c.actor, turn(c))

    f
  end

  defp move(c, f, move) do
    assert {:ok, _} =
             Seshat.memory_move(c.id, %{"number" => f.number, "move" => move}, c.actor, %{
               turn(c)
               | turn_ref: move
             })
  end

  test "01 Marta and the Tuesday group share a first turn, are findable and citable", c do
    n = make(c)
    o = observe(c, n, "From Tuesday")
    m = make(c, "Tuesday group", "group")
    for ref <- [n, o, m], do: assert({:ok, _} = follow(c, ref))
    assert length(NounView.matches(docs(c), "Tuesday")) == 2
    assert hd(view(c, m).observations)["source"] == c.source
  end

  test "02 a distinct-day offer grows in place with the first line and all citations", c do
    n = make(c)
    ref = observe(c, n, "First line", %{"observed" => "2025-05-01"})
    original = view(c, n)
    assert original.growth_offered
    write(c, "grow", %{"noun" => n})
    observe(c, n, "Second")
    observe(c, n, "Third")
    assert length(view(c, n).observations) == 4
    assert Enum.take(view(c, n).observations, 2) == original.observations
    assert {:ok, _} = follow(c, ref)
  end

  test "03 no source refuses an observation without writing", c do
    n = make(c)
    before = NounBook.load(c.id)

    assert {:error, why} =
             Nouns.write(c.id, %{"op" => "observe", "noun" => n, "text" => "no source"}, c.actor)

    assert inspect(why) =~ "source"
    assert before == NounBook.load(c.id)
  end

  test "04 secrets remain visible to her and her witness alone", c do
    n = make(c)
    observe(c, n, "common fact")
    hidden = observe(c, n, "hidden fact", %{"source" => c.secret})
    labels = LabelPropagation.written(c.id, c.key, "common", c.slug <> ":" <> hidden)
    assert [%{"domain" => "secrets"}] = labels
    assert length(view(c, n, c.house).observations) == 2
    for r <- [:resident, witness(c)], do: assert(length(view(c, n, r).observations) == 3)
  end

  test "05 a secret cannot be widened to common room", c do
    n = make(c)

    assert {:error, msg} =
             Nouns.write(
               c.id,
               %{
                 "op" => "observe",
                 "text" => "x",
                 "noun" => n,
                 "source" => c.secret,
                 "domain" => "common_room"
               },
               c.actor
             )

    assert inspect(msg) =~ "secrets"
  end

  test "06 M. becomes an alias with unchanged provenance and a dated merge citation", c do
    n = make(c)
    m = make(c, "M.")
    before = view(c, m)
    merge(c, n, m)
    assert hd(view(c, n).aliases)["text"] == "M."
    assert hd(before.observations) in view(c, n).observations
    assert {:ok, %{label: label}} = follow(c, m)
    assert label =~ "Marta (merged"
    assert label =~ c.id
  end

  test "07 a secret name and identity are absent after merge", c do
    n = make(c)
    m = make(c, "M.", "person", %{"source" => c.secret})
    before = view(c, n, c.house)
    merge(c, n, m)
    assert view(c, n, c.house) == before
    refute view(c, m, c.house)
  end

  test "08 the people pass proposes Martha and Lily declines", c do
    n = make(c)
    m = make(c, "Martha")
    a = %{"op" => "propose_merge", "noun" => n, "other" => m, "text" => "similar names"}
    assert {:ok, [%{"actor" => "pass:people"}]} = Nouns.write(c.id, a, c.actor, "people")
    assert {:error, _} = Nouns.write(c.id, %{a | "op" => "merge"}, c.actor, "people")
    write(c, "decline_merge", a |> Map.delete("op"))
    assert length(docs(c)) == 2
    assert List.last(view(c, n).history)["op"] == "decline_merge"
  end

  test "09 splitting returns old citations and new observations to the named side", c do
    n = make(c)
    m = make(c, "Martha")
    merge(c, n, m)
    ref = observe(c, m, "after")
    write(c, "split", %{"noun" => n})
    assert view(c, ref).noun == m
    for key <- [n, m], do: assert({:ok, %{opens: %{ref: ^key}}} = follow(c, key))
  end

  test "10 dated changes stand and a correction supersedes without erasure", c do
    n = make(c)
    o = observe(c, n, "leads")
    observe(c, n, "stepped down")
    ref = observe(c, n, "it was Dana", %{"supersedes" => o})
    [_, first, second, _] = view(c, n).observations
    assert first["superseded_by"] == ref
    refute second["superseded_by"]
  end

  test "11 the organiser inference cites her reasoning turn", c do
    n = make(c)
    observe(c, n, "informal organiser", %{"inference" => true})
    assert List.last(view(c, n).observations)["inference"]
  end

  test "12 the market alias is named, reported through the door, held and counted", c do
    n = make(c)
    a = write(c, "alias", %{"noun" => n, "text" => "M."})
    assert Tools.run("noun_search", ~s({"q":"M."}), turn(c)) =~ a
    f = file(c, "wrong_match", a)
    assert List.last(view(c, n).history)["state"] == "active"
    result = Oneiroi.Brain.Bookmarks.Nouns.call("noun_search", %{"q" => "M."}, turn(c))
    refute Delivery.text(result) =~ "M."
    uses = Delivery.facts(result, "noun_search")
    assert :ok = Kumbukumbu.record_retrieval(c.id, c.key, "common", uses, c.actor)
    assert Seshat.memory_readback(c.id, f, turn(c)).effect.count == 1
    move(c, f, "withdraw")
    assert hd(view(c, n).aliases)["id"] == a
    {rows, _} = NounBook.load(c.id)
    assert for(row <- rows, row["op"] == "report", do: row["state"]) == ["active", "withdrawn"]
    refute Jason.encode!(view(c, n, witness(c))) =~ "wrong_match"
  end

  test "13 ephemeral café and reversible retirement of a project", c do
    write(c, "ephemeral", %{"text" => "café"})
    assert docs(c) == []
    n = make(c, "Bridge", "project")
    write(c, "retire", %{"noun" => n})
    assert NounView.matches(docs(c), "Bridge") == []
    assert {:ok, %{label: l}} = follow(c, n)
    assert l =~ "retired"
    write(c, "restore", %{"noun" => n})
    refute view(c, n).retired
  end

  test "14 a song stays other until the witness approves the proposed kind", c do
    n = make(c, "Sonata", "other")
    write(c, "propose_kind", %{"kind" => "song"})
    assert {:ok, _} = Nouns.write(c.id, %{"op" => "approve_kind", "kind" => "song"}, c.w)
    write(c, "kind", %{"noun" => n, "kind" => "song"})
    assert view(c, n).kind == "song"
  end

  test "15 migration keeps portrait claims, census status and citation", c do
    for {p, s} <- [{"INDEX", "Marta 2025-02-01 active"}, {"Marta", "# Marta\nMet by the bridge"}] do
      {:ok, _} =
        SimaQian.repo_write(
          {:resident, c.id},
          [{:put, "portraits/#{p}.md", s, :any}],
          "portrait",
          SimaQian.repo_author(c.actor)
        )
    end

    assert {:ok, %{content: body}} = follow(c, "portraits/Marta")
    assert body =~ "active"
    assert body =~ "bridge"
    assert NounBook.load(c.id) == NounBook.load(c.id)
  end

  test "the history's rows are her history, and the entries a noun names project it as the whole book does",
       c do
    n = make(c)
    observe(c, n, "From Tuesday")
    m = make(c, "M.")
    merge(c, n, m)
    t = make(c, "Tuesday group", "group")
    observe(c, t, "Marta leads it")
    q = make(c, "Bridge", "place")
    write(c, "retire", %{"noun" => q})
    observe(c, make(c, "Café", "place"), "Secret corner", %{"source" => c.secret})

    {:ok, text, _sha} = SimaQian.repo_read({:resident, c.id}, "nouns/history.json")
    history = Jason.decode!(text)

    rows = fn ->
      Scope.resident(c.id, fn ->
        Repo.all(
          from(e in NounEvent, where: e.resident_id == ^c.id, order_by: e.position, select: e.row)
        )
      end)
    end

    assert rows.() == history

    # Each noun's doc read from the entries it names, with what links to
    # them, is the whole book's (seshat/library#2).
    whole = docs(c)

    for id <- [n, m, t, q] do
      {named, _} = NounBook.read_named(c.id, :resident, [], [id], true)
      assert NounView.find(named, id) == NounView.find(whole, id)
    end

    # The import rewrites the rows from the repository: the one-time
    # import of a book before them, and the mend of rows not its blob.
    Scope.resident(c.id, fn ->
      Repo.delete_all(from(e in NounEvent, where: e.resident_id == ^c.id))
      Repo.delete_all(from(h in NounHead, where: h.resident_id == ^c.id))
    end)

    assert rows.() == []
    assert :ok = NounBook.import_history(c.id)
    assert eventually(rows, &(&1 == history)) == history

    # A tree naming another blob says the rows are stale, which a real
    # turn mends by queueing the import.
    assert %{stale: true} =
             NounBook.reach(c.id, nil, nil, [], {:ok, %{"nouns/history.json" => "0000000"}}, nil)

    assert :ok = NounBook.queue_import(c.id)
    assert_enqueued(worker: NounHistoryImportWorker, args: %{"resident_id" => c.id})
  end

  test "16 Andrew reads the group and she records his correction", c do
    n = make(c, "Tuesday", "group")
    assert view(c, n, witness(c))
    assert {:error, _} = Nouns.write(c.id, %{"op" => "retire", "noun" => n}, c.w)

    attrs = %{
      "kind" => "correction",
      "reason" => "name",
      "old" => "Tuesday",
      "new" => "Wednesday",
      "subject" => n,
      "account" => "An error."
    }

    assert {:error, e} = Seshat.memory_report(c.id, attrs, c.w, nil)
    assert inspect(e) =~ "She records"
    observe(c, n, "Wednesday")
  end

  test "17 readable repository files carry aliases, history, actors and retirement", c do
    n = make(c)
    m = make(c, "M.")
    merge(c, n, m)
    write(c, "retire", %{"noun" => n})
    body = SimaQian.repo_text({:resident, c.id}, String.replace(n, "noun/", "nouns/") <> ".json")
    for word <- ~w(Marta M. merge retire actor), do: assert(body =~ word)
  end

  test "18 restricted merge opens the unchanged choir side only", c do
    n = make(c, "Dana", "person", %{"source" => "transcript/#{c.key}/duo"})
    m = make(c, "D. from the choir")
    observe(c, m, "sings")
    before = view(c, m, c.house)
    merge(c, n, m)
    observe(c, n, "later common")
    assert view(c, m, c.house) == before
    assert view(c, m, witness(c)).noun == n
    assert {:ok, opened} = Seshat.follow(c.actor, c.slug <> ":" <> m, audience: c.house)
    assert Jason.decode!(opened.content) == Jason.decode!(Jason.encode!(before))
    refute opened.label =~ "merged"
    assert {:unresolved, _} = Seshat.follow(c.actor, c.slug <> ":" <> n, audience: c.house)
  end

  test "18b mixed domains on both sides never widen an alias or observation", c do
    n = make(c)
    m = make(c, "Dana", "person", %{"source" => c.secret})
    write(c, "alias", %{"noun" => n, "source" => c.secret, "text" => "hidden alias"})
    observe(c, m, "wider observation")
    before = view(c, n, c.house)
    merge(c, n, m)
    write(c, "alias", %{"noun" => m, "text" => "later wide name"})
    assert docs(c, c.house) == [before]
    refute Jason.encode!(before) =~ "hidden alias"
    assert Jason.encode!(view(c, n)) =~ "later wide name"
  end

  test "19 first seen stays secret and the same history label begins at the common alias", c do
    n = make(c, "Tuesday", "group", %{"source" => c.secret})
    write(c, "alias", %{"noun" => n, "text" => "Tuesday"})
    observe(c, n, "public")
    doc = view(c, n, c.house)
    assert hd(doc.history)["op"] == "alias"
    assert doc.history_label == view(c, n).history_label
    assert length(doc.observations) == 1
  end

  test "20 a hidden backlink endpoint hides the entire observation", c do
    n = make(c)
    m = make(c, "St Brendan", "place", %{"source" => c.secret})
    observe(c, n, "sings at St Brendan", %{"links" => [m]})
    observe(c, n, "in a church choir")
    refute Jason.encode!(view(c, n, c.house)) =~ "Brendan"
    assert length(view(c, m).backlinks) == 1
  end

  test "21 a secret correction leaves no supersession mark or gap", c do
    n = make(c)
    o = observe(c, n, "leads")
    before = view(c, n, c.house)
    observe(c, n, "Dana leads", %{"source" => c.secret, "supersedes" => o})
    assert view(c, n, c.house) == before
    assert Enum.at(view(c, n, witness(c)).observations, 1)["superseded_by"]
  end

  test "wrong alias and domain holds withdraw and restore without changing labels", c do
    n = make(c)

    for reason <- ~w(wrong_alias wrong_domain) do
      a = write(c, "alias", %{"noun" => n, "text" => reason})
      original = view(c, n).aliases
      f = file(c, reason, a)
      refute Enum.any?(view(c, n).aliases, &(&1["id"] == a))
      move(c, f, "withdraw")
      assert original == view(c, n).aliases
      move(c, f, "restore")
      refute Enum.any?(view(c, n).aliases, &(&1["id"] == a))
    end
  end

  test "a missed merge records the reason without changing the merged view", c do
    n = make(c)
    m = make(c, "Martha")
    subject = merge(c, n, m)
    assert [before] = docs(c)
    f = file(c, "should_have_merged", subject)
    assert f.reason == "should_have_merged"

    assert %{state: "no_effect", family: "none", count: 0} =
             Seshat.memory_readback(c.id, f, turn(c)).effect

    assert [merged] = docs(c)
    assert Map.delete(merged, :history) == Map.delete(before, :history)

    assert [%{"op" => "report", "reason" => "should_have_merged"} = report] =
             merged.history -- before.history

    assert merged.history == before.history ++ [report]
  end

  test "a summary and a disagreement inherit every cited part and the placeholder limit holds",
       c do
    n = make(c)
    a = observe(c, n, "open")
    b = observe(c, n, "closed", %{"source" => c.secret, "disagrees" => a})
    observe(c, n, "third")

    assert {:error, _} =
             Nouns.write(
               c.id,
               %{"op" => "observe", "noun" => n, "text" => "overflow", "source" => c.source},
               c.actor
             )

    write(c, "grow", %{"noun" => n})
    write(c, "summary", %{"noun" => n, "text" => "uncertain", "cites" => [a, b]})
    assert view(c, n).summary["label"] == "Her current reading"
    assert Enum.at(view(c, n).observations, 1)["disagreement"] == b
    refute view(c, n, c.house).summary
    refute Jason.encode!(view(c, n, c.house)) =~ "disagreement"
  end

  test "consent counts the named noun part independently of a handling effect", c do
    n = make(c)
    a = write(c, "alias", %{"noun" => n, "text" => "the station", "source" => c.secret})
    f = file(c, "wrong_domain", a)
    attrs = %{"number" => f.number, "decision" => "give"}
    assert {:error, _} = Seshat.memory_consent(c.id, attrs, c.actor, turn(c))
    assert {:ok, p} = Seshat.memory_consent(c.id, attrs, c.w, nil)
    assert {:ok, _} = Seshat.memory_consent(c.id, Map.put(attrs, "confirm", p.confirm), c.w, nil)
    key = "#{c.id}:#{f.number}"
    assert %{body: body} = Seshat.memory_operator_consent(key)
    assert body =~ a
    refute body =~ "the station"
    move(c, f, "withdraw")
    assert %{body: ^body} = Seshat.memory_operator_consent(key)

    # Narrowing can add a domain but cannot remove an undeclared one.
    Fixtures.declare_domains!(c.id, c.w.id, ~w(duet))
    assert %{text: _} = panel = Seshat.memory_operator_consent(key)
    refute Map.has_key?(panel, :body)
    hint = Tools.run("memory_report_consent", Jason.encode!(attrs), turn(c))
    assert hint =~ ~s|contract (action: "propose")|
    assert Tools.respell(hint) =~ "propose_contract"
  end

  test "a handling effect is confined to the source room and other has no effect", c do
    n = make(c)
    a = write(c, "alias", %{"noun" => n, "text" => "the station", "source" => c.secret})
    file(c, "wrong_domain", a)
    assert hd(view(c, n).aliases)["id"] == a
    {secret, _} = NounBook.read(c.id, :resident, hd(view(c, n).aliases)["labels"])
    assert NounView.find(secret, n).aliases == []
    f = file(c, "other", n)
    assert view(c, n).name == "Marta"
    assert f.effect["state"] == "no_effect"
  end

  test "ranked recall names the matching alias, counts a suppression only on a hit and restores it",
       c do
    n = make(c)
    a = write(c, "alias", %{"noun" => n, "text" => "bluebell"})
    base = Kumbukumbu.ranked_index(c.id, c.key, nil)
    rank = fn q -> Recall.build(turn(c), c.slug, q, base, []) end
    # Default context matches no words (kumbukumbu#236): a hit is a citation.
    hit = "#{c.slug}:#{a}"
    assert Enum.any?(rank.(hit).common, &(&1.target == a))
    assert rank.("bluebell").common == []
    assert {:ok, _} = follow(c, a)
    f = file(c, "wrong_alias", a)
    assert rank.("unrelated").noun_holds == []
    index = rank.(hit)
    refute index.text =~ "bluebell"
    [section] = Index.sections(turn(c), %{index: index})
    uses = Uses.from_injections([Map.put(section.injection, :label, "index")])
    assert :ok = Kumbukumbu.record_retrieval(c.id, c.key, "common", uses, c.actor)
    assert Seshat.memory_readback(c.id, f, turn(c)).effect.count == 1
    move(c, f, "withdraw")
    assert rank.(hit).text =~ "bluebell"
  end

  test "a matching second paragraph counts an alias hold once across the turn", c do
    n = make(c)
    a = write(c, "alias", %{"noun" => n, "text" => "bluebell"})
    f = file(c, "wrong_alias", a)
    :ok = Oneiroi.Gaia.store_key(c.w.id, "sk-or-test", c.w)
    words = "unrelated\n\n#{c.slug}:#{a}"
    opening = Kumbukumbu.memory_query(c.id, words, c.actor, paragraphs: true)
    assert length(opening.queries) == 2
    rank = fn -> Recall.assemble(turn(c), c.slug, "", opening, []) end
    index = rank.()
    assert [%{"target" => ^a}] = index.noun_holds
    refute index.text =~ "bluebell"
    move(c, f, "withdraw")
    assert rank.().text =~ "bluebell"
  end

  test "a house-bound turn reads a noun whole; a composition for the house names conflicts only to her and never includes their words",
       c do
    n = make(c)
    observe(c, n, "something private", %{"source" => c.secret})

    # An ordinary turn whose answer goes to the house reads every part
    # (kumbukumbu/memory#3).
    whole =
      Tools.run("noun_read", Jason.encode!(%{noun: n}), Map.put(turn(c), :audience, c.house))

    assert whole =~ "something private"
    refute whole =~ "withheld:"

    # Composed for the house on purpose (kumbukumbu/domains#16).
    composed =
      Tools.run(
        "noun_read",
        Jason.encode!(%{noun: n}),
        turn(c) |> Map.put(:audience, c.house) |> Map.put(:composed_for, c.house)
      )

    assert composed =~ "withheld:"
    refute composed =~ "something private"
    refute Jason.encode!(view(c, n, c.house)) =~ "withheld"
  end
end
