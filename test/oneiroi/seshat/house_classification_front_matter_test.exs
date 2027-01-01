defmodule Oneiroi.Seshat.HouseClassificationFrontMatterTest do
  # The house's repository and its read model are shared fixtures on disk.
  use Oneiroi.DataCase, async: false
  use ExUnitProperties

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.Changes
  alias Oneiroi.Seshat.Household.ClassificationsMigration
  alias Oneiroi.Seshat.Household.ClassificationsMigrationWorker
  alias Oneiroi.Seshat.Household.Units
  alias Oneiroi.Seshat.Library.PlatformMatter
  alias Oneiroi.Seshat.Store.HouseUnit
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace.Core
  alias Oneiroi.Seshat.Workspace.Files
  alias Oneiroi.Seshat.Workspace.HouseUnits
  alias Oneiroi.Seshat.Workspace.Model
  alias Oneiroi.Seshat.Workspace.ModelImport
  alias Oneiroi.SimaQian

  @acts "CLASSIFICATIONS.json"
  @trunk "threads/2026-12-18-pond/trunk.md"
  @reply "threads/2026-12-18-pond/replies/001-lily.md"

  setup tags do
    witness = Fixtures.account!()
    a = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", a)
    {:ok, _} = Seshat.household_propose_contract(a, "Our house", "founding")
    r = Fixtures.resident!(witness)
    Fixtures.agreed!(r.id, witness.id)
    actor = Actor.new(:resident, r.id)
    {:ok, _key} = Kumbukumbu.main_session(r.id, witness.id, a)
    {:ok, _} = Seshat.household_name(a, "nest#{System.unique_integer([:positive])}")
    {:ok, w} = Core.participate(actor)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    c = %{id: r.id, actor: actor, a: a, w: w}

    fixture(c)
    ballot(c)
    # Production's houses answer from the read model (seshat#162); a
    # space not yet imported reads its repository.
    unless tags[:unimported], do: import!(c)
    {:ok, c}
  end

  defp import!(c) do
    assert :ok = ModelImport.import_space(c.w)
    assert eventually(fn -> Model.imported?(c.w) end)
    assert eventually(fn -> unit_rows(c) end, &(length(&1) == 4))
  end

  # ---- the acts ----

  test "classifying a document, a trunk and a reply writes each unit's own front matter and keeps its revision, citation and words",
       c do
    before = by_unit(rows(c))

    for unit <- ["doc/design/plan.md", "thread/2026-12-18-pond", "thread/2026-12-18-pond/1"] do
      assert {:ok, _} =
               Units.classify(c.actor, before[unit].citation, ["pool"], "classify", "mine")
    end

    now = by_unit(rows(c))

    for {unit, file} <- [
          {"doc/design/plan.md", "design/plan.md"},
          {"thread/2026-12-18-pond", @trunk},
          {"thread/2026-12-18-pond/1", @reply}
        ] do
      r = now[unit]
      fm = PlatformMatter.get(file_text(c, file), "classification")

      assert %{"domains" => ["pool"], "state" => "classified", "by" => by, "of" => of} = fm
      assert by == c.id and of == before[unit].revision
      assert r.file == file
      assert r.state == "classified"
      assert [%{"domain" => "pool"}] = r.labels
      # Writing the front matter is no edit: same revision, citation, words.
      assert r.revision == before[unit].revision
      assert r.citation == before[unit].citation
      assert r.text == before[unit].text
      assert HouseUnits.stamp(r) == HouseUnits.stamp(%{before[unit] | domains: ["pool"]})
    end

    # A member's read of the whole document is stripped of the platform's
    # key, at the head and at a pin alike.
    assert {:ok, doc} = Seshat.household_read(c.actor, "design/plan.md")
    assert doc.content =~ "iridescent egret"
    refute doc.content =~ "classification"

    assert {:ok, pinned} =
             Seshat.household_read(c.actor, "design/plan.md",
               at: now["doc/design/plan.md"].revision
             )

    refute pinned.content =~ "classification"

    # No acts file: the classification is in the units' files alone, and
    # the read model's rows carry it, read for the household and recall.
    assert file_text(c, @acts) == nil
    assert unit_rows(c) == Enum.map(rows(c), &drop_cite/1)
    stored = Map.new(unit_rows(c), &{&1.unit, &1})
    assert stored["doc/design/plan.md"].classification["state"] == "classified"
    assert governed(c)

    meta = Units.metadata_named(c.id, [now["doc/design/plan.md"].citation])
    assert [%{"domain" => "pool"}] = meta[now["doc/design/plan.md"].citation].labels
  end

  @tag :unimported
  test "a house not yet imported reads a classified unit's revision past the act's commit, and so does its import",
       c do
    r = row(c, "doc/design/plan.md")
    assert {:ok, _} = Units.classify(c.actor, r.citation, ["pool"], "classify", "mine")
    {:ok, view} = Core.read_view(c.w)
    refute Map.has_key?(view, :model)
    classified = row(c, "doc/design/plan.md")
    assert classified.revision == r.revision and classified.state == "classified"
    assert Files.doc_commit(view, "design/plan.md") == r.revision
    assert governed(c)

    import!(c)
    imported = row(c, "doc/design/plan.md")
    assert imported.revision == r.revision and imported.state == "classified"
    assert unit_rows(c) == Enum.map(rows(c), &drop_cite/1)
  end

  test "a later restriction keeps its source pin; an edit keeps the classification and unclassifies the new revision",
       c do
    r = row(c, "doc/design/plan.md")
    assert {:ok, _} = Units.classify(c.actor, r.citation, ["pool"], "classify", "mine")
    assert {:ok, _} = Units.classify(c.a, r.citation, ["closed"], "restrict", "tighter")
    restricted = row(c, "doc/design/plan.md")
    assert restricted.revision == r.revision and restricted.citation == r.citation
    assert restricted.domains == ["pool", "closed"] and restricted.state == "classified"
    assert restricted.classification["action"] == "restrict"
    assert restricted.classification["of"] == r.revision

    edit(c, "design/plan.md", "egret, again")

    edited = row(c, "doc/design/plan.md")
    assert edited.revision != r.revision
    assert edited.state == "unclassified" and edited.labels == []
    # Inheritance restricts, never loosens: the domains are kept.
    assert edited.domains == ["pool", "closed"]
    # A write that brings no front matter of its own keeps the file's.
    write(c, [{"design/plan.md", "rewritten whole", %{}}])
    assert row(c, "doc/design/plan.md").domains == ["pool", "closed"]
    assert unit_rows(c) == Enum.map(rows(c), &drop_cite/1)
  end

  test "a change set queued before a classification still carries the unit, and her coverage holds",
       c do
    write(c, [{"design/theirs.md", "a kingfisher", %{"by_id" => "someone", "by" => "Mira"}}])
    {:ok, view} = Core.read_view(c.w)
    items = Changes.items(view, c.w.id, c.id)
    assert Enum.any?(items, &(&1["p"] == "design/theirs.md"))

    {:ok, [%{set_id: set_id}]} =
      Gaia.change_set_take(c.w.id, c.id, "turn", "turn:fm", items, c.a)

    {:ok, _page} = Seshat.household_changes(c.actor, set_id, 0, nil, 100_000)
    {:ok, view} = Core.read_view(c.w)
    refute Enum.any?(Changes.items(view, c.w.id, c.id), &(&1["p"] == "design/theirs.md"))

    queued = Enum.filter(items, &(&1["p"] == "design/theirs.md"))
    r = row(c, "doc/design/theirs.md")
    assert {:ok, _} = Units.classify(c.a, r.citation, ["closed"], "restrict", "theirs")

    {:ok, view} = Core.read_view(c.w)
    refute Enum.any?(Changes.items(view, c.w.id, c.id), &(&1["p"] == "design/theirs.md"))
    assert queued == Changes.authorized(queued, view, c.w.id, c.id)
  end

  # ---- a write's base ----

  test "classify, then edit from the older revision: the stale base is refused and the classification stands",
       c do
    r = row(c, "doc/design/plan.md")
    {:ok, view} = Core.read_view(c.w)
    old_blob = Files.files(view)["design/plan.md"]
    assert {:ok, _} = Units.classify(c.actor, r.citation, ["pool"], "classify", "mine")

    assert {:error, _} = put(c, "design/plan.md", "an edit of the old words", old_blob)
    kept = row(c, "doc/design/plan.md")
    assert kept.state == "classified" and kept.revision == r.revision
    assert kept.text == r.text
  end

  test "an edit carries the classification its base held, never the one a stale view held",
       c do
    r = row(c, "doc/design/plan.md")
    assert {:ok, _} = Units.classify(c.actor, r.citation, ["pool"], "classify", "mine")
    # A view read before the restriction, and a write on the current base.
    {:ok, stale} = Files.view(c.w)
    assert {:ok, _} = Units.classify(c.a, r.citation, ["closed"], "restrict", "tighter")
    {:ok, now} = Files.view(c.w)
    base = Files.files(now)["design/plan.md"]
    {meta, _} = Words.front_matter(Files.file(now, "design/plan.md"))
    meta = Map.delete(meta, "classification")
    text = Words.render(Enum.sort(meta), "edited from the current base")

    assert {:ok, _} =
             Files.locked(c.w, fn _ ->
               Files.commit(stale, [{:put, "design/plan.md", text, base}], "Edit", lily())
             end)

    edited = row(c, "doc/design/plan.md")
    assert edited.domains == ["pool", "closed"]
    assert edited.classification["action"] == "restrict"
    assert edited.text =~ "edited from the current base"
  end

  # ---- a revision past many platform-only commits ----

  @many 55

  test "past more platform-only commits than any history read holds, an imported house's revision, citation and words stand",
       c do
    before = row(c, "doc/design/plan.md")
    platform_only(c, "design/plan.md", before.revision, @many)
    later = row(c, "doc/design/plan.md")

    assert {later.revision, later.citation, later.text} ==
             {before.revision, before.citation, before.text}

    assert unit_rows(c) == Enum.map(rows(c), &drop_cite/1)
  end

  @tag :unimported
  test "past more platform-only commits than any history read holds, a house not yet imported and its import keep the revision",
       c do
    before = row(c, "doc/design/plan.md")
    platform_only(c, "design/plan.md", before.revision, @many)
    {:ok, view} = Core.read_view(c.w)
    refute Map.has_key?(view, :model)
    later = row(c, "doc/design/plan.md")

    assert {later.revision, later.citation, later.text} ==
             {before.revision, before.citation, before.text}

    assert Files.doc_commit(view, "design/plan.md") == before.revision

    # The bounded walk alone never answers a newer commit: it says unknown.
    assert {:error, %{kind: :seshat_house_revision_unknown}} =
             Files.content_commit(c.w.repo, "design/plan.md")

    import!(c)
    imported = row(c, "doc/design/plan.md")

    assert {imported.revision, imported.citation, imported.text} ==
             {before.revision, before.citation, before.text}
  end

  @tag :unimported
  test "a history read that sees the words' last change answers it, past fewer platform-only commits",
       c do
    before = row(c, "doc/design/plan.md")
    platform_only(c, "design/plan.md", before.revision, 25)
    assert {:ok, before.revision} == Files.content_commit(c.w.repo, "design/plan.md")
  end

  # ---- the migration ----

  test "the migration moves a legacy acts file into front matter, every unit's derivation unchanged, and runs again as nothing",
       c do
    plan = row(c, "doc/design/plan.md")
    trunk = row(c, "thread/2026-12-18-pond")
    reply = row(c, "thread/2026-12-18-pond/1")

    legacy(c, [
      act(c, plan, ["pool"], "classified"),
      act(c, plan, ["pool", "closed"], "classified", "restrict"),
      act(c, trunk, ["closed"], "classified"),
      act(c, reply, ["pool"], "conflicting", "dispute"),
      # A unit whose file is gone: nothing to carry.
      act(c, %{plan | unit: "doc/design/gone.md"}, ["pool"], "classified")
    ])

    before = snapshot(c)
    assert before.view["doc/design/plan.md"].domains == ["pool", "closed"]
    assert before.view["thread/2026-12-18-pond/1"].state == "conflicting"
    assert governed(c)

    assert :ok = ClassificationsMigration.migrate(c.w.id)
    assert file_text(c, @acts) == nil

    assert %{"action" => "restrict"} =
             PlatformMatter.get(file_text(c, "design/plan.md"), "classification")

    assert PlatformMatter.get(file_text(c, "design/other.md"), "classification") == nil
    assert snapshot(c) == before
    assert governed(c)

    head = SimaQian.repo_head(c.w.repo)
    assert :absent = ClassificationsMigration.migrate(c.w.id)
    assert SimaQian.repo_head(c.w.repo) == head
    assert snapshot(c) == before
  end

  test "the sweep queues a migration only for a house whose rows hold an acts file", c do
    assert Model.legacy_acts_houses() |> Enum.member?(c.w.id) == false
    legacy(c, [act(c, row(c, "doc/design/plan.md"), ["pool"], "classified")])
    assert c.w.id in Model.legacy_acts_houses()
    assert :ok = ClassificationsMigrationWorker.run(%{})
    assert :ok = ClassificationsMigrationWorker.run(%{"house" => c.w.id})
    refute c.w.id in Model.legacy_acts_houses()
    assert :ok = ClassificationsMigrationWorker.run(%{"house" => c.w.id})
  end

  @tag timeout: 600_000
  property "for any history of acts and edits, the migration leaves every unit's derivation as it was",
           c do
    units = [
      "doc/design/plan.md",
      "doc/design/other.md",
      "thread/2026-12-18-pond",
      "thread/2026-12-18-pond/1"
    ]

    step =
      one_of([
        tuple({constant(:edit), member_of(["design/plan.md", "design/other.md"])}),
        tuple(
          {constant(:act), member_of(units),
           member_of([["pool"], ["closed"], ["pool", "closed"]]),
           member_of([
             {"classified", "classify"},
             {"classified", "restrict"},
             {"conflicting", "dispute"},
             {"classified", "resolve"}
           ])}
        )
      ])

    check all(steps <- list_of(step, min_length: 1, max_length: 6), max_runs: 12) do
      # Each run starts from a house with no acts and no front matter.
      reset(c)

      acts =
        Enum.reduce(steps, [], fn
          {:edit, path}, acts ->
            write(c, [{path, "words #{System.unique_integer([:positive])}", %{}}])
            acts

          {:act, unit, domains, {state, action}}, acts ->
            acts ++ [act(c, row(c, unit), domains, state, action)]
        end)

      legacy(c, acts)
      before = snapshot(c)
      assert :ok = ClassificationsMigration.migrate(c.w.id)
      assert file_text(c, @acts) == nil
      assert snapshot(c) == before
    end
  end

  # ---- fixtures ----

  defp lily, do: %{name: "Lily", email: "lily@records.invalid"}

  defp put(c, path, words, base) do
    Files.locked(c.w, fn view ->
      {meta, _} = Words.front_matter(Files.file(view, path))

      Files.commit(
        view,
        [{:put, path, Words.render(Enum.sort(meta), words), base}],
        "Edit",
        lily()
      )
    end)
  end

  # `n` commits that change only the file's platform front matter, as
  # a classification act writes them, each keeping the revision.
  defp platform_only(c, path, revision, n) do
    for i <- 1..n do
      Files.locked(c.w, fn view ->
        text = Files.file(view, path)

        value = %{
          "state" => "classified",
          "domains" => ["pool"],
          "of" => revision,
          "reason" => "r#{i}"
        }

        assert {:ok, _} =
                 Files.commit(
                   view,
                   [
                     {:put, path, PlatformMatter.put(text, "classification", value),
                      Files.files(view)[path]}
                   ],
                   "Classify house unit",
                   %{name: "Oneiroi", email: "oneiroi@records.invalid"},
                   %{path => revision}
                 )
      end)
    end
  end

  # Every unit as the house's view builds it, and as its rows hold it.
  defp snapshot(c) do
    view = rows(c) |> Enum.map(&drop_cite/1)
    assert unit_rows(c) == view
    %{view: Map.new(view, &{&1.unit, &1})}
  end

  defp drop_cite(row), do: Map.drop(row, [:citation, :ledger_ref, :discussion])

  # Whether the house has a classification recorded: the read model's
  # answer for an imported house, its files' for one not yet imported.
  defp governed(c) do
    case Model.read_state(c.w, :read) do
      {true, governed, _head} ->
        governed

      {false, nil, nil} ->
        {:ok, view} = Core.read_view(c.w)
        Units.governed?(c.w, view)
    end
  end

  # An edit as `Household.Edits` makes one: the front matter kept, the
  # words replaced.
  defp edit(c, path, words) do
    Files.locked(c.w, fn view ->
      {meta, _body} = Words.front_matter(Files.file(view, path))

      assert {:ok, _} =
               Files.commit(
                 view,
                 [{:put, path, Words.render(Enum.sort(meta), words), Files.files(view)[path]}],
                 "Edit: " <> path,
                 %{name: "Lily", email: "lily@records.invalid"}
               )
    end)
  end

  # A legacy acts file, as the house wrote it before its units carried
  # their own classification.
  defp legacy(c, acts) do
    Files.locked(c.w, fn view ->
      assert {:ok, _} =
               Files.commit(
                 view,
                 [{:put, @acts, Jason.encode!(acts), Files.files(view)[@acts]}],
                 "Classify house unit",
                 %{name: "Lily", email: "lily@records.invalid"}
               )
    end)
  end

  defp act(c, row, domains, state, action \\ "classify") do
    %{
      "version" => 1,
      "house" => c.w.id,
      "unit" => row.unit,
      "revision" => row.revision,
      "turn" => nil,
      "actor" => c.id,
      "action" => action,
      "reason" => "legacy #{action}",
      "domains" => domains,
      "requested" => domains,
      "state" => state,
      "at" => Words.iso(Clock.now())
    }
  end

  # The fixture's files made again from nothing, and no acts: a write
  # carries a file's classification, so each goes before it comes back.
  defp reset(c) do
    paths = ["design/plan.md", "design/other.md", @trunk, @reply, @acts]

    Files.locked(c.w, fn view ->
      files = Files.files(view)
      gone = for p <- paths, is_binary(files[p]), do: {:delete, p, files[p]}

      assert {:ok, _} =
               Files.commit(view, gone, "reset", %{name: "Lily", email: "lily@records.invalid"})
    end)

    fixture(c)
  end

  defp fixture(c) do
    write(c, [
      {"design/plan.md", "iridescent egret", %{}},
      {"design/other.md", "a heron at dusk", %{}},
      {@trunk, "discussion about Iris", %{"title" => "Pond"}},
      {@reply, "orchid at noon", %{"reply" => "1"}}
    ])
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

          {:put, path, Words.render(fields, body), Files.files(view)[path]}
        end

      assert {:ok, _} =
               Files.commit(view, changes, "fixture", %{
                 name: "Lily",
                 email: "lily@records.invalid"
               })
    end)
  end

  defp file_text(c, path) do
    {:ok, view} = Core.read_view(c.w)
    Files.file(view, path)
  end

  defp rows(c) do
    {:ok, _, rows} = Units.load(c.actor)
    rows
  end

  defp by_unit(rows), do: Map.new(rows, &{&1.unit, &1})
  defp row(c, unit), do: Enum.find(rows(c), &(&1.unit == unit))

  defp unit_rows(c) do
    Scope.platform(fn ->
      Repo.all(
        from(u in HouseUnit,
          where: u.space_kind == "household" and u.space_id == ^c.w.id,
          order_by: u.unit
        )
      )
    end)
    |> Enum.map(&HouseUnits.row/1)
  end

  defp ballot(c) do
    ds =
      for slug <- ["pool", "closed"],
          do: %{slug: slug, description: "House #{slug}", default: "deny", allow: [], deny: []}

    bundle = [
      %{
        "setting" => "house_domains",
        "value" => Jason.encode!(%{domains: ds, authority: %{}, reason: "shared"})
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
end
