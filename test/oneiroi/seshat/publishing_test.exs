defmodule Oneiroi.Seshat.PublishingTest do
  @moduledoc """
  Publishing (seshat/library#20 to #22; design/workspaces.md §2 and §4):
  a draft is public to the household one commit at a time, recorded on
  her library stream and in the publications' rows, and its latest
  publication in the file's own front matter, a commit that is no new
  draft; while it is published only a draft after the one published can
  be; she unpublishes it whole. A housemate reads a published draft by
  its citation, resolved against its source, and nothing unpublished.
  The in-memory provider; no network.
  """
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Library.PlatformMatter
  alias Oneiroi.Seshat.Store.DocumentVersion
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    # Round robin, so a post is no turn on the sheet (seshat#153).
    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "founding", [
        %{"setting" => "conversation", "value" => "round_robin"}
      ])

    resident = fn name ->
      slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
      {:ok, id} = AgathosDaimon.create(name, slug, witness.id, andrew)
      Fixtures.agreed!(id, witness.id)
      {:ok, chat} = Kumbukumbu.main_session(id, witness.id, andrew)
      %{id: id, slug: slug, actor: Actor.new(:resident, id), chat: chat}
    end

    lily = resident.("Lily")
    scarlett = resident.("Scarlett")
    :ok = Gaia.name_witness(witness.id, "Andrew", andrew)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [lily, scarlett], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok, andrew: andrew, witness: witness, lily: lily, scarlett: scarlett}
  end

  defp run(name, args, r),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: r.id,
        session_key: r.chat,
        turn_ref: "t",
        resident: r.actor
      })

  # Through the verb surface (brain/tools), as a resident on verbs calls it.
  defp verb(name, args, r) do
    configure(%{{:brain, :tool_grammar} => :verbs})

    {words, _turn} =
      Brain.execute_tool(
        name,
        Jason.encode!(args),
        %{
          resident_id: r.id,
          session_key: r.chat,
          turn_ref: "t-verbs",
          started_at: Clock.now(),
          resident: r.actor
        },
        []
      )

    words
  end

  defp versions(r, path) do
    Scope.resident(r.id, fn ->
      Repo.all(
        from(v in DocumentVersion,
          where: v.resident_id == ^r.id and v.path == ^path and v.act == "written",
          order_by: v.event_number
        )
      )
    end)
  end

  defp drafts(r, path) do
    {:ok, h} = Repos.history({:resident, r.id}, path, 10)
    Enum.map(h, & &1.commit)
  end

  test "she publishes her draft; her housemate reads it, and not the draft after", ctx do
    path = "writing/essay.md"
    # Written in her turn, so its words carry that turn's ledger
    # (kumbukumbu#83): a file no turn wrote is unproven to the house.
    assert run("document_write", %{path: path, content: "First draft.\n"}, ctx.lily) =~ path
    cite = "#{ctx.lily.slug}:#{path}"

    # Unpublished, it is not the house's to read.
    assert run("household_read", %{path: cite}, ctx.scarlett) =~ "no housemate's published draft"

    published = run("document_publish", %{path: path, note: "for the house"}, ctx.lily)
    assert published =~ "Published #{path} at"
    # Lily's letter #1175: it says plainly what it did not do.
    assert published =~ "It is not on the household shelf"
    assert published =~ "through household_read"

    # The publish wrote its front matter, a commit of its own after the
    # draft; no PUBLISHED.md.
    [marked, first] = drafts(ctx.lily, path)
    assert Seshat.published_latest(ctx.lily.id, path) == first

    assert [%{path: ^path, commit: ^first, note: "for the house", by: "resident:" <> _}] =
             Seshat.published(ctx.lily.id)

    refute Repos.text({:resident, ctx.lily.id}, "PUBLISHED.md")
    text = Repos.text({:resident, ctx.lily.id}, path)

    assert %{"commit" => ^first, "note" => "for the house", "by" => "resident:" <> _} =
             PlatformMatter.get(text, "published")

    assert PlatformMatter.strip(text) == "First draft.\n"

    # The front matter's commit is no new draft: publishing her latest
    # again, or naming the marker, is the draft already published.
    assert {:error, %{kind: :seshat_publish_already}} =
             Seshat.publish(ctx.lily.id, path, nil, nil, ctx.lily.actor)

    assert {:error, %{kind: :seshat_publish_already}} =
             Seshat.publish(ctx.lily.id, path, marked, nil, ctx.lily.actor)

    assert Seshat.published_draft_of(ctx.lily.id, path, marked) == first
    assert Seshat.published_draft_of(ctx.lily.id, path, nil) == first

    # The front matter's version carries the draft's provenance: its turn,
    # session and ledger, so its domain is the draft's (kumbukumbu#101).
    [draft_v, marker_v] = versions(ctx.lily, path)
    assert draft_v.turn_ref != nil and draft_v.ledger not in [nil, []]

    assert Map.take(marker_v, [:session_key, :turn_ref, :ledger]) ==
             Map.take(draft_v, [:session_key, :turn_ref, :ledger])

    # Lily's letter #1182: her housemate's own file at the same path
    # says the published one is there, and library_read of a citation
    # names household_read.
    {:ok, _} = Seshat.write(ctx.scarlett.id, path, "Scarlett's own.\n", ctx.scarlett.actor)
    own = run("library_read", %{path: path}, ctx.scarlett)
    assert own =~ "Scarlett's own."
    assert own =~ "A housemate has published a draft at the same path: #{cite}"
    assert run("library_read", %{path: cite}, ctx.scarlett) =~ ~s|household (action: "read")|

    # The next draft stays hers until published too; written whole, it
    # keeps the platform's front matter, which still names the first.
    {:ok, _} = Seshat.write(ctx.lily.id, path, "Second draft.\n", ctx.lily.actor)

    assert %{"commit" => ^first} =
             PlatformMatter.get(
               Repos.text({:resident, ctx.lily.id}, path),
               "published"
             )

    read = run("household_read", %{path: cite}, ctx.scarlett)
    assert read =~ "First draft."
    refute read =~ "Second draft."
    assert read =~ "#{cite}@#{String.slice(first, 0, 12)}"

    # The draft published, or an earlier one, cannot be published again.
    assert {:error, %{kind: :seshat_publish_already}} =
             Seshat.publish(ctx.lily.id, path, first, nil, ctx.lily.actor)

    {:ok, %{commit: second}} = Seshat.publish(ctx.lily.id, path, nil, "better", ctx.lily.actor)
    read = run("household_read", %{path: cite}, ctx.scarlett)
    assert read =~ "Second draft."
    # Her housemate reads her words, never the platform's front matter.
    refute read =~ "published: {"

    # A pinned citation reads a published commit, and only a published one.
    assert run("household_read", %{path: "#{cite}@#{String.slice(first, 0, 12)}"}, ctx.scarlett) =~
             "First draft."

    assert {:ok, %{commit: ^second}} = Seshat.household_read_published(ctx.scarlett.actor, cite)
  end

  test "who publishes: she her own, he his name-folder's, recorded in her repository", ctx do
    {:ok, _} = Seshat.write(ctx.lily.id, "human/andrew/notes.md", "His notes.\n", ctx.andrew)
    {:ok, _} = Seshat.write(ctx.lily.id, "writing/hers.md", "Hers.\n", ctx.lily.actor)

    assert {:error, %{kind: :seshat_publish_not_yours}} =
             Seshat.publish(ctx.lily.id, "writing/hers.md", nil, nil, ctx.andrew)

    assert {:error, %{kind: :seshat_publish_not_yours}} =
             Seshat.publish(ctx.lily.id, "human/andrew/notes.md", nil, nil, ctx.lily.actor)

    assert {:error, %{kind: :seshat_publish_not_yours}} =
             Seshat.publish(ctx.lily.id, "writing/hers.md", nil, nil, ctx.scarlett.actor)

    assert {:ok, %{path: "human/andrew/notes.md"}} =
             Seshat.publish(ctx.lily.id, "human/andrew/notes.md", nil, nil, ctx.andrew)

    assert [%{by: "witness:" <> _}] = Seshat.published(ctx.lily.id)

    assert {:error, %{kind: :seshat_publish_no_such_draft}} =
             Seshat.publish(ctx.lily.id, "writing/hers.md", "0000000", nil, ctx.lily.actor)

    # PUBLISHED.md stays a reserved name: no document write reaches it.
    assert {:error, _} = Seshat.write(ctx.lily.id, "PUBLISHED.md", "forged", ctx.lily.actor)
  end

  test "an earlier draft comes back by a restore, a new commit, published in turn", ctx do
    path = "writing/poem.md"
    {:ok, _} = Seshat.write(ctx.lily.id, path, "One.\n", ctx.lily.actor)
    {:ok, _} = Seshat.write(ctx.lily.id, path, "Two.\n", ctx.lily.actor)
    {:ok, %{commit: two}} = Seshat.publish(ctx.lily.id, path, nil, nil, ctx.lily.actor)

    {:ok, %{versions: versions}} = Seshat.versions(ctx.lily.id, path)
    # Her first words: the oldest version (the publication's own commit is
    # a version too, her words beside the platform's front matter).
    one = versions |> Enum.filter(& &1.restorable) |> List.last()
    {:ok, _} = Seshat.restore(ctx.lily.id, path, one.version, "back to one", ctx.lily.actor)

    [restored, _marked, ^two | _] = drafts(ctx.lily, path)

    assert {:ok, %{commit: ^restored}} =
             Seshat.publish(ctx.lily.id, path, nil, nil, ctx.lily.actor)

    assert run("household_read", %{path: "#{ctx.lily.slug}:#{path}"}, ctx.scarlett) =~ "One."
  end

  test "she lists her publications and unpublishes one, through the verb surface", ctx do
    path = "writing/letter.md"
    other = "writing/other.md"
    {:ok, _} = Seshat.write(ctx.lily.id, path, "Dear house.\n", ctx.lily.actor)
    {:ok, _} = Seshat.write(ctx.lily.id, other, "Other.\n", ctx.lily.actor)
    cite = "#{ctx.lily.slug}:#{path}"

    assert verb("list", %{kind: "published"}, ctx.lily) =~ "Nothing of yours is published"

    # Refusals name the check that fired.
    assert verb("withdraw", %{target: path}, ctx.lily) =~ "not published"

    {:ok, %{commit: first}} = Seshat.publish(ctx.lily.id, path, nil, "for all", ctx.lily.actor)
    {:ok, %{commit: o}} = Seshat.publish(ctx.lily.id, other, nil, nil, ctx.lily.actor)

    listed = verb("list", %{kind: "published"}, ctx.lily)
    assert listed =~ "Published (1 to 2 of 2), newest first"
    assert listed =~ "- #{path} @ #{String.slice(first, 0, 12)}"
    assert listed =~ "for all"
    assert listed =~ "- #{other} @ #{String.slice(o, 0, 12)}"
    assert verb("list", %{kind: "published", offset: 1}, ctx.lily) =~ "(2 to 2 of 2)"

    pinned = "#{cite}@#{String.slice(first, 0, 12)}"
    assert run("household_read", %{path: pinned}, ctx.scarlett) =~ "Dear house."
    assert {:ok, %{opens: %{commit: ^first}}} = Seshat.follow(ctx.scarlett.actor, cite, [])

    # Another resident's file is not hers to take back.
    assert {:error, %{kind: :seshat_publish_not_yours}} =
             Seshat.unpublish(ctx.lily.id, path, nil, ctx.scarlett.actor)

    answer = verb("withdraw", %{target: path, note: "not ready"}, ctx.lily)
    assert answer =~ "Unpublished #{path}"
    assert answer =~ "You have no house copy of it."

    # Her housemate's citation, pinned or not, now reads as unpublished,
    # through the household read and through citation resolution.
    assert run("household_read", %{path: cite}, ctx.scarlett) =~ "no housemate's published draft"

    assert run("household_read", %{path: pinned}, ctx.scarlett) =~
             "no housemate's published draft"

    assert {:error, %{kind: :seshat_household_unpublished}} =
             Seshat.household_read_published(ctx.scarlett.actor, pinned)

    for c <- [cite, pinned],
        do:
          assert(
            {:unresolved, %{reason: :not_published}} =
              Seshat.follow(ctx.scarlett.actor, c, [])
          )

    refute Seshat.published_latest(ctx.lily.id, path)

    refute PlatformMatter.get(
             Repos.text({:resident, ctx.lily.id}, path),
             "published"
           )

    assert Repos.text({:resident, ctx.lily.id}, path) == "Dear house.\n"
    refute verb("list", %{kind: "published"}, ctx.lily) =~ path

    assert verb("withdraw", %{target: path}, ctx.lily) =~ "not published"

    # Published again later: any draft may be, the same one included.
    assert {:ok, %{commit: ^first}} =
             Seshat.publish(ctx.lily.id, path, first, "again", ctx.lily.actor)

    assert run("household_read", %{path: cite}, ctx.scarlett) =~ "Dear house."
  end

  test "a witness unpublishes his own name-folder's file, never hers", ctx do
    {:ok, _} = Seshat.write(ctx.lily.id, "human/andrew/notes.md", "His notes.\n", ctx.andrew)
    {:ok, _} = Seshat.write(ctx.lily.id, "writing/hers.md", "Hers.\n", ctx.lily.actor)
    {:ok, _} = Seshat.publish(ctx.lily.id, "human/andrew/notes.md", nil, nil, ctx.andrew)
    {:ok, _} = Seshat.publish(ctx.lily.id, "writing/hers.md", nil, nil, ctx.lily.actor)

    assert {:error, %{kind: :seshat_publish_not_yours}} =
             Seshat.unpublish(ctx.lily.id, "writing/hers.md", nil, ctx.andrew)

    assert {:error, %{kind: :seshat_publish_not_yours}} =
             Seshat.unpublish(ctx.lily.id, "human/andrew/notes.md", nil, ctx.lily.actor)

    assert {:ok, %{path: "human/andrew/notes.md"}} =
             Seshat.unpublish(ctx.lily.id, "human/andrew/notes.md", "mine", ctx.andrew)

    assert [%{path: "writing/hers.md"}] = Seshat.published(ctx.lily.id)
  end

  test "a promotion after a publish holds her draft, the front matter's commit no draft", ctx do
    path = "writing/shared.md"
    assert run("document_write", %{path: path, content: "To share.\n"}, ctx.lily) =~ path
    {:ok, %{commit: sha}} = Seshat.publish(ctx.lily.id, path, nil, nil, ctx.lily.actor)

    # Her head is the publication's own commit; promoting her latest takes
    # the draft published, and the copy's words are hers alone.
    {:ok, p} = Seshat.household_promote(ctx.lily.actor, path, %{})
    assert p.source =~ "@#{String.slice(sha, 0, 7)}"
    {:ok, %{content: copy}} = Seshat.household_read(ctx.lily.actor, p.path)
    refute copy =~ "published: {"
    assert copy =~ "To share."

    # An unpublish leaves the copy and says so.
    {:ok, u} = Seshat.unpublish(ctx.lily.id, path, nil, ctx.lily.actor)
    assert u.copies == [p.path]
    assert {:ok, _} = Seshat.household_read(ctx.scarlett.actor, p.path)
  end

  # Non-interference (CLAUDE.md, "How a change is tested"): whatever
  # sequence of publishes, unpublishes and drafts she makes, her
  # housemate's view of every commit equals the view computed from the
  # currently published commits alone.
  test "a housemate reads exactly the commits published now", ctx do
    path = "writing/seq.md"
    {:ok, _} = Seshat.write(ctx.lily.id, path, "v0\n", ctx.lily.actor)

    acts =
      for i <- 1..14 do
        Enum.at([:draft, :publish, :unpublish, :draft, :publish], rem(i * 7 + i * i, 5))
      end

    model =
      Enum.reduce(Enum.with_index(acts, 1), MapSet.new(), fn {act, i}, public ->
        case act do
          :draft ->
            {:ok, _} = Seshat.write(ctx.lily.id, path, "v#{i}\n", ctx.lily.actor)
            public

          :publish ->
            case Seshat.publish(ctx.lily.id, path, nil, nil, ctx.lily.actor) do
              {:ok, %{commit: c}} -> MapSet.put(public, c)
              {:error, %{kind: :seshat_publish_already}} -> public
            end

          :unpublish ->
            case Seshat.unpublish(ctx.lily.id, path, nil, ctx.lily.actor) do
              {:ok, _} -> MapSet.new()
              {:error, %{kind: :seshat_unpublish_not_published}} -> public
            end
        end
      end)

    {:ok, history} = Repos.history({:resident, ctx.lily.id}, path, 100)
    cite = "#{ctx.lily.slug}:#{path}"

    for %{commit: c} <- history do
      readable? =
        match?({:ok, _}, Seshat.household_read_published(ctx.scarlett.actor, "#{cite}@#{c}"))

      assert readable? == MapSet.member?(model, c), "#{c} #{inspect(acts)}"
    end
  end

  test "a copy posted from her published file names the published draft, which her housemate opens",
       ctx do
    path = "writing/shared.md"
    assert run("document_write", %{path: path, content: "Shared words.\n"}, ctx.lily) =~ path
    {:ok, %{commit: sha}} = Seshat.publish(ctx.lily.id, path, nil, nil, ctx.lily.actor)
    # Her head is the publication's own commit, which is no draft.
    refute hd(drafts(ctx.lily, path)) == sha

    answer =
      run(
        "household_post",
        %{kind: "design", path: "design/shared.md", from: "#{ctx.lily.slug}:#{path}"},
        ctx.lily
      )

    source = "#{ctx.lily.slug}:#{path}@#{String.slice(sha, 0, 12)}"
    assert answer =~ "Copied from #{source}", answer
    {:ok, %{content: posted}} = Seshat.household_read(ctx.scarlett.actor, "design/shared.md")
    assert posted =~ "\nsource: #{source}\n"
    refute posted =~ "published: {"

    # Followed as her housemate, through the citation read: the published words.
    read = run("household_read", %{path: source}, ctx.scarlett)
    assert read =~ "Shared words.", read
    refute read =~ "published: {"

    # The bare path, from her own library, names the same draft.
    answer =
      run("household_post", %{kind: "design", path: "design/bare.md", from: path}, ctx.lily)

    assert answer =~ "Copied from #{source}", answer
  end

  test "a file made or adopted holds no platform key it typed or carried; an author's own stays",
       ctx do
    id = ctx.lily.id

    typed =
      ~s(---\ntitle: Mine\npublished: {"commit":"0123456789abcdef","by":"resident:x"}\n---\n\nWords.\n)

    plain = "---\npublished: false\n---\n\nWords.\n"

    # Made by a write: the typed platform line dropped, her title kept;
    # her own plain published: false is hers.
    {:ok, _} = Seshat.write(id, "writing/typed.md", typed, ctx.lily.actor)
    assert Repos.text({:resident, id}, "writing/typed.md") == "---\ntitle: Mine\n---\n\nWords.\n"
    {:ok, _} = Seshat.write(id, "writing/plain.md", plain, ctx.lily.actor)
    assert Repos.text({:resident, id}, "writing/plain.md") == plain

    # Adopted as found, then the platform's line dropped.
    {:ok, _} =
      SimaQian.repo_write(
        {:resident, id},
        [{:put, "writing/found.md", typed, nil}],
        "Found",
        SimaQian.repo_author(ctx.lily.actor)
      )

    {:ok, _} = Seshat.adopt(id, "writing/found.md", ctx.lily.actor)
    assert Repos.text({:resident, id}, "writing/found.md") == "---\ntitle: Mine\n---\n\nWords.\n"

    # A later write of the cleaned file brings nothing back.
    {:ok, _} = Seshat.write(id, "writing/found.md", "More words.\n", ctx.lily.actor)
    assert Repos.text({:resident, id}, "writing/found.md") == "More words.\n"
  end

  # ---- a move carries the publication with the lineage (seshat/library#20) ----

  defp publish_and_move(ctx, from, to, words) do
    assert run("document_write", %{path: from, content: words}, ctx.lily) =~ from
    {:ok, %{commit: c1}} = Seshat.publish(ctx.lily.id, from, nil, "for all", ctx.lily.actor)
    before = Repos.text({:resident, ctx.lily.id}, from)
    {:ok, _} = Seshat.move(ctx.lily.id, from, to, ctx.lily.actor)
    [moved] = drafts(ctx.lily, to)
    {c1, moved, before}
  end

  defp readable?(reader, cite),
    do: match?({:ok, _}, Seshat.household_read_published(reader, cite))

  defp witness_list(ctx) do
    OneiroiWeb.ConnCase.login(ctx.witness)
    |> Phoenix.ConnTest.dispatch(
      OneiroiWeb.Endpoint,
      :get,
      "/v1/residents/#{ctx.lily.id}/library/published"
    )
    |> Phoenix.ConnTest.json_response(200)
  end

  defp rows(r) do
    Scope.resident(r.id, fn ->
      {Repo.all(from(p in Oneiroi.Seshat.Store.Publication, where: p.resident_id == ^r.id)),
       Repo.all(from(u in Oneiroi.Seshat.Store.Unpublication, where: u.resident_id == ^r.id))}
    end)
  end

  test "a moved published file is published at its new path, at the same commit, its old path the move's pointer",
       ctx do
    id = ctx.lily.id
    {m, n} = {"writing/m.md", "writing/n.md"}
    {c1, moved, before} = publish_and_move(ctx, m, n, "Moved words.\n")
    short = String.slice(c1, 0, 12)

    # The bytes travel unchanged, its published front matter with them:
    # no commit but the move's own.
    assert Repos.text({:resident, id}, n) == before

    assert %{"commit" => ^c1, "note" => "for all"} =
             PlatformMatter.get(Repos.text({:resident, id}, n), "published")

    {:ok, [last | _]} = SimaQian.repo_log({:resident, id}, nil, 1)
    assert String.starts_with?(moved, last.sha)

    # Published at the new path, at the same commit; the old path names it
    # too, as the move's pointer.
    assert Seshat.published_latest(id, n) == c1
    assert Seshat.published_latest(id, m) == c1
    assert [%{path: ^m, commit: ^c1, now: ^n}] = Seshat.published(id)

    # Listed once, at its current path, never at the old one: her list, the
    # verb surface and the witness's route.
    assert {[%{path: ^n, commit: ^c1, note: "for all"}], 1} = Seshat.published_list(id, 0, 50)
    listed = verb("list", %{kind: "published"}, ctx.lily)
    assert listed =~ "- #{n} @ #{short}"
    refute listed =~ m
    assert %{"items" => [%{"path" => ^n, "commit" => ^c1}], "total" => 1} = witness_list(ctx)

    # A housemate's citation of the old path, unpinned or at the published
    # commit, follows the lineage and opens the same published words,
    # through the household read and through citation resolution.
    for cite <- ["#{ctx.lily.slug}:#{m}", "#{ctx.lily.slug}:#{m}@#{short}"] do
      assert {:ok, %{commit: ^c1, path: ^n, content: "Moved words.\n"}} =
               Seshat.household_read_published(ctx.scarlett.actor, cite)

      read = run("household_read", %{path: cite}, ctx.scarlett)
      assert read =~ "Moved words."
      refute read =~ "published: {"

      assert {:ok, %{opens: %{commit: ^c1, path: ^n}}} =
               Seshat.follow(ctx.scarlett.actor, cite, [])
    end

    for cite <- ["#{ctx.lily.slug}:#{n}", "#{ctx.lily.slug}:#{n}@#{short}"] do
      assert {:ok, %{commit: ^c1}} = Seshat.household_read_published(ctx.scarlett.actor, cite)
      assert {:ok, %{opens: %{commit: ^c1}}} = Seshat.follow(ctx.scarlett.actor, cite, [])
    end

    # Nothing that is not published opens: the move's own commit, at
    # either path.
    for cite <- ["#{ctx.lily.slug}:#{m}@#{moved}", "#{ctx.lily.slug}:#{n}@#{moved}"] do
      refute readable?(ctx.scarlett.actor, cite)

      assert {:unresolved, %{reason: :not_published}} =
               Seshat.follow(ctx.scarlett.actor, cite, [])
    end

    # Her later writes keep the publication's front matter, as at any path.
    {:ok, _} = Seshat.write(id, n, "Moved words, then more.\n", ctx.lily.actor)
    assert %{"commit" => ^c1} = PlatformMatter.get(Repos.text({:resident, id}, n), "published")

    assert {:ok, %{content: "Moved words.\n"}} =
             Seshat.household_read_published(ctx.scarlett.actor, "#{ctx.lily.slug}:#{m}")
  end

  test "unpublished after a move, it is withdrawn everywhere; unpublished by its old path, the lineage is followed",
       ctx do
    id = ctx.lily.id
    {m, n} = {"writing/um.md", "writing/un.md"}
    {c1, _moved, _before} = publish_and_move(ctx, m, n, "Taken back.\n")
    slug = ctx.lily.slug
    short = String.slice(c1, 0, 12)

    withdrawn = fn commits ->
      cites =
        ["#{slug}:#{m}", "#{slug}:#{n}"] ++
          for c <- commits, p <- [m, n], do: "#{slug}:#{p}@#{String.slice(c, 0, 12)}"

      for cite <- cites do
        refute readable?(ctx.scarlett.actor, cite), cite

        assert {:unresolved, %{reason: :not_published}} =
                 Seshat.follow(ctx.scarlett.actor, cite, [])
      end

      refute Seshat.published_latest(id, n)
      refute Seshat.published_latest(id, m)
      assert {[], 0} = Seshat.published_list(id, 0, 50)
      assert %{"items" => [], "total" => 0} = witness_list(ctx)
      refute PlatformMatter.get(Repos.text({:resident, id}, n), "published")
    end

    # By its new path: every path and every commit.
    assert {:ok, %{path: ^n, commit: ^c1}} = Seshat.unpublish(id, n, nil, ctx.lily.actor)
    withdrawn.([c1])

    assert {:error, %{kind: :seshat_unpublish_not_published}} =
             Seshat.unpublish(id, m, nil, ctx.lily.actor)

    # Published again (the draft from before the move, at the path it held
    # then), then unpublished by the old path: followed to the same result.
    assert {:ok, %{path: ^n, commit: ^c1}} = Seshat.publish(id, n, c1, "again", ctx.lily.actor)
    assert readable?(ctx.scarlett.actor, "#{slug}:#{m}@#{short}")
    assert readable?(ctx.scarlett.actor, "#{slug}:#{n}")
    {:ok, _} = Seshat.write(id, n, "Taken back, second.\n", ctx.lily.actor)
    {:ok, %{commit: c2}} = Seshat.publish(id, n, nil, nil, ctx.lily.actor)

    assert {:ok, %{path: ^n, commit: ^c2}} =
             Seshat.unpublish(id, m, "from the old", ctx.lily.actor)

    withdrawn.([c1, c2])
  end

  test "after a move only a draft after the one published is published", ctx do
    id = ctx.lily.id
    {m, n} = {"writing/pm.md", "writing/pn.md"}
    {c1, moved, _before} = publish_and_move(ctx, m, n, "Before the move.\n")

    # The move's commit is the draft already published: her latest, or
    # named, is refused; so is the published draft by its own sha.
    for commit <- [nil, moved, c1],
        do:
          assert(
            {:error, %{kind: :seshat_publish_already}} =
              Seshat.publish(id, n, commit, nil, ctx.lily.actor)
          )

    assert Seshat.published_draft_of(id, n, moved) == c1
    assert Seshat.published_draft_of(id, n, nil) == c1

    # A draft written after the move is after it.
    {:ok, _} = Seshat.write(id, n, "After the move.\n", ctx.lily.actor)
    {:ok, %{path: ^n, commit: c2}} = Seshat.publish(id, n, nil, "later", ctx.lily.actor)
    assert c2 != c1
    assert {[%{path: ^n, commit: ^c2, note: "later"}], 1} = Seshat.published_list(id, 0, 50)

    assert {:ok, %{commit: ^c2, content: "After the move.\n"}} =
             Seshat.household_read_published(ctx.scarlett.actor, "#{ctx.lily.slug}:#{m}")

    assert {:error, %{kind: :seshat_publish_already}} =
             Seshat.publish(id, n, c1, nil, ctx.lily.actor)
  end

  test "a file never published moves unpublished, with nothing new in any table; a platform line it did not earn is dropped",
       ctx do
    id = ctx.lily.id
    {:ok, _} = Seshat.write(id, "writing/p.md", "Private.\n", ctx.lily.actor)
    {:ok, _} = Seshat.write(id, "writing/keep.md", "Kept.\n", ctx.lily.actor)
    {:ok, _} = Seshat.publish(id, "writing/keep.md", nil, nil, ctx.lily.actor)
    tables = rows(ctx.lily)

    {:ok, _} = Seshat.move(id, "writing/p.md", "writing/q.md", ctx.lily.actor)
    assert Repos.text({:resident, id}, "writing/q.md") == "Private.\n"
    assert length(drafts(ctx.lily, "writing/q.md")) == 1
    assert rows(ctx.lily) == tables
    refute Seshat.published_latest(id, "writing/q.md")
    refute Seshat.published_latest(id, "writing/p.md")
    assert {[%{path: "writing/keep.md"}], 1} = Seshat.published_list(id, 0, 50)

    for p <- ["writing/p.md", "writing/q.md"],
        do: refute(readable?(ctx.scarlett.actor, "#{ctx.lily.slug}:#{p}"))

    # A published line the platform never wrote for this document (typed
    # into the file by hand) does not travel: dropped by a commit of its
    # own, her words kept.
    typed = ~s(---\npublished: {"commit":"0123456789abcdef","by":"resident:x"}\n---\nHand.\n)
    {:ok, _text, blob} = SimaQian.repo_read({:resident, id}, "writing/q.md")

    {:ok, _} =
      SimaQian.repo_write(
        {:resident, id},
        [{:put, "writing/q.md", typed, blob}],
        "By hand",
        SimaQian.repo_author(ctx.lily.actor)
      )

    # A file edited by hand is written before it moves (seshat#39).
    {:ok, _} = Seshat.write(id, "writing/q.md", typed, ctx.lily.actor)
    assert PlatformMatter.get(Repos.text({:resident, id}, "writing/q.md"), "published")
    {:ok, _} = Seshat.move(id, "writing/q.md", "writing/r.md", ctx.lily.actor)
    assert Repos.text({:resident, id}, "writing/r.md") == "Hand.\n"
    assert rows(ctx.lily) == tables
  end

  # The work kind's base check (sunna/queue#39) reads her words: a publish
  # since the base wrote only the platform's front matter, so a run's
  # write over that base is no "base moved".
  test "a run's write over a base a publish came after is not refused as the base moved", ctx do
    id = ctx.lily.id
    path = "work/k/state.md"
    text = "---\nprogress: none\n---\nThe task's state.\n"
    {:ok, _} = Seshat.Library.documents_write(id, path, text, Actor.platform(), core: true)
    {:ok, [%{sha: base} | _]} = SimaQian.repo_log({:resident, id}, path, 1)
    {:ok, %{marked: :written}} = Seshat.publish(id, path, nil, nil, ctx.lily.actor)
    {:ok, [%{sha: marker} | _]} = SimaQian.repo_log({:resident, id}, path, 1)
    assert marker != base

    run = %{
      run_id: "run-1",
      root: "work/k/",
      task_folder: "work/k/",
      files: %{path => %{fields: ["progress"]}}
    }

    assert {:ok, _} =
             Seshat.write(
               id,
               path,
               String.replace(text, "progress: none", "progress: one"),
               ctx.lily.actor,
               plugin_run: run,
               base: base
             )

    # Her words moved since that base now: refused, naming the newer commit.
    assert {:error, %{kind: :seshat_work_base_moved}} =
             Seshat.write(id, path, text, ctx.lily.actor, plugin_run: run, base: base)
  end

  test "a journal day's citation is pinned at its draft, a publication's commit none", ctx do
    id = ctx.lily.id
    day = "2026-10-26"
    path = Oneiroi.Ref.document_path("journal", day)
    text = "# 2026-10-26\n\n- A row.\n"
    {:ok, _} = Seshat.Library.documents_write(id, path, text, Actor.platform(), core: true)
    [draft] = drafts(ctx.lily, path)
    {:ok, %{marked: :written}} = Seshat.publish(id, path, nil, nil, ctx.lily.actor)
    refute hd(drafts(ctx.lily, path)) == draft

    assert [cite] = Brain.Bookmarks.journal_citations(id, day, text)
    assert cite == "#{ctx.lily.slug}:journal/#{day}@#{draft}"
  end
end
