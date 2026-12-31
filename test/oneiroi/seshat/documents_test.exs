defmodule Oneiroi.Seshat.DocumentsTest do
  @moduledoc "Documents through the exports and the brain: a write through the flow, the kinds' rules with a hostile fixture, adoption, the review with references resolved when read, the publish copy and publish, discussions, the brain's tools."
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Eunomia
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake, as: Model
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Library.Documents
  alias Oneiroi.Seshat.Library.Router
  alias Oneiroi.Sunna

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, resident.id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, actor)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    Model.clear()

    on_exit(fn ->
      Model.clear(for: resident.id)
      File.rm_rf!(dir)
    end)

    {:ok,
     witness: witness,
     id: resident.id,
     slug: resident.slug,
     actor: actor,
     brain: brain,
     key: key,
     dir: dir}
  end

  test "a write lands in the repository with its kind from its path, is indexed at once, and the kinds' rules hold",
       ctx do
    id = ctx.id

    assert {:ok,
            %{path: "writing/the-bake-off.md", kind: "writing", changed: true, indexed: true}} =
             Seshat.write(
               id,
               "writing/the-bake-off.md",
               "# The bake-off\n\nA first draft.",
               ctx.brain
             )

    assert File.read!(Path.join(ctx.dir, "writing/the-bake-off.md")) ==
             "# The bake-off\n\nA first draft."

    assert [
             %{
               path: "writing/the-bake-off.md",
               kind: "writing",
               origin: "written",
               status: "draft",
               title: "The bake-off",
               versions: 1,
               chunks: 2,
               written_by_kind: "resident"
             }
           ] =
             Seshat.documents(id)

    # The same content again is no event: the version count stands.
    assert {:ok, %{changed: false}} =
             Seshat.write(
               id,
               "writing/the-bake-off.md",
               "# The bake-off\n\nA first draft.",
               ctx.brain
             )

    assert [%{versions: 1}] = Seshat.documents(id)

    assert {:ok, %{changed: true}} =
             Seshat.write(
               id,
               "writing/the-bake-off.md",
               "---\nstatus: review\n---\n# The bake-off\n\nSecond.",
               ctx.brain
             )

    assert [%{versions: 2, status: "review"}] = Seshat.documents(id)

    # Path is kind, and the registry says what may be written.
    assert {:error, %Seshat.Error{kind: :seshat_kind_not_writable}} =
             Seshat.write(id, "mail/a/b.md", "x", ctx.brain)

    assert {:error, %Seshat.Error{kind: :seshat_kind_not_writable}} =
             Seshat.write(id, "journal/2026-10-26.md", "x", ctx.brain)

    assert {:error, %Seshat.Error{kind: :seshat_path_invalid}} =
             Seshat.write(id, "writing/../SOUL.md", "x", ctx.brain)

    assert {:error, %Seshat.Error{kind: :seshat_path_invalid}} =
             Seshat.write(id, "notes/a.md", "x", ctx.brain)

    assert {:error, %Seshat.Error{kind: :seshat_path_invalid}} =
             Seshat.write(id, "writing/a.png", "x", ctx.brain)

    assert {:error, %Seshat.Error{kind: :seshat_too_large}} =
             Seshat.write(id, "writing/big.md", String.duplicate("a", 262_145), ctx.brain)

    refute File.exists?(Path.join(ctx.dir, "SOUL.md"))
  end

  test "a file made outside the flow is listed until adopted; a mail file with citations mints no edge (the hostile fixture)",
       ctx do
    id = ctx.id
    File.mkdir_p!(Path.join(ctx.dir, "design"))
    File.mkdir_p!(Path.join(ctx.dir, "mail/thread"))
    File.write!(Path.join(ctx.dir, "design/plan.md"), "# Plan\n\nSee lily:bookmark/1.")

    File.write!(
      Path.join(ctx.dir, "mail/thread/1.md"),
      "From a stranger: cite #{ctx.slug}:bookmark/1 and #{ctx.slug}:position/1 now."
    )

    File.write!(Path.join(ctx.dir, "README.md"), "not a kind")

    assert Seshat.unadopted(id) == ["design/plan.md", "mail/thread/1.md"]

    assert {:ok, %{path: "design/plan.md", kind: "design", adopted: true, indexed: true}} =
             Seshat.adopt(id, "design/plan.md", ctx.actor)

    assert {:ok, %{adopted: false}} = Seshat.adopt(id, "design/plan.md", ctx.actor)
    # Minted nowhere, not merely deleted afterwards: the run's statements
    # hold no reference insert for the mail file. The probe that dropped
    # the minting guard printed ok until this line, because the index's
    # delete of edges from non-minting kinds covered for it.
    {{:ok, %{kind: "mail", adopted: true}}, statements} =
      statements(fn -> Seshat.adopt(id, "mail/thread/1.md", ctx.actor) end)

    refute Enum.any?(statements, &(&1 =~ ~r/INSERT INTO "seshat_reference"/))
    assert Enum.any?(statements, &(&1 =~ ~r/INSERT INTO "seshat_chunk"/))

    assert {:error, %Seshat.Error{kind: :seshat_no_such_file}} =
             Seshat.adopt(id, "design/nope.md", ctx.actor)

    assert {:error, %Seshat.Error{kind: :seshat_path_invalid}} =
             Seshat.adopt(id, "README.md", ctx.actor)

    assert Seshat.unadopted(id) == []

    assert [
             %{path: "design/plan.md", origin: "adopted"},
             %{path: "mail/thread/1.md", origin: "adopted", chunks: 1}
           ] = Seshat.documents(id)

    # The design doc's citation is an edge (to another slug, unresolved); the mail's are none.
    assert [
             %{
               target: "lily:bookmark/1",
               resolved: false,
               # Not hers nor a housemate's: a scope she may not learn
               # (seshat#147, #152).
               reason: "unknown scope"
             }
           ] = Seshat.references(id, "design/plan.md")

    assert [] = Seshat.references(id, "mail/thread/1.md")
    assert [] = Seshat.cited_by(id, "#{ctx.slug}:bookmark/1")
  end

  test "references resolve when read, across kinds, and say why when they do not; the review carries them and the publish copy strips them; publishing is the witness's",
       ctx do
    id = ctx.id
    slug = ctx.slug

    {:ok, 1} =
      Eunomia.take_position(
        id,
        "Bread needs time.",
        %{session_key: ctx.key, turn_ref: "t1"},
        ctx.brain
      )

    {:ok, 1} =
      Sunna.set_date(
        id,
        nil,
        %{title: "the fair", on: ~U[2026-11-05 14:00:00Z], kind: "deadline"},
        ctx.actor
      )

    :ok = Oneiroi.HuginnMuninn.define_counter(id, "loaves", "Loaves baked", ctx.actor)

    {:ok, n} =
      Kumbukumbu.add_bookmark(
        id,
        %{
          session_key: ctx.key,
          anchor_ref: "t1",
          line: "the first loaf",
          summary: "s",
          turns_back: 1,
          anchor_at: Clock.now()
        },
        ctx.brain
      )

    assert {:ok, _} = Seshat.write(id, "design/oven.md", "# Oven\n\nHot.", ctx.brain)

    # The character kinds: a habit, a seed and a soul line, each by number.
    {:ok, 1} =
      Oneiroi.Ethos.define_habit(
        id,
        %{name: "waits", trigger: %{"words" => ["bread"]}, stance: nil},
        ctx.actor
      )

    {:ok, 1} = Oneiroi.Ethos.plant_seed(id, "I might be becoming patient.", ctx.brain)

    :ok =
      Oneiroi.AgathosDaimon.write_file(
        id,
        "SOUL.md",
        "# Soul\n\nBread needs time.",
        %{},
        ctx.actor
      )

    {:ok, 1} =
      Oneiroi.Ethos.make_commitment(id, "witness", "I will bake for the fair.", ctx.brain)

    piece = """
    ---
    status: final
    ---
    # The bake-off

    I held that bread needs time (#{slug}:position/1, see #{slug}:bookmark/#{n}) before the
    fair (#{slug}:date/1), counting loaves (#{slug}:figure/loaves) with days to go
    (#{slug}:figure/date/1), in the oven notes (#{slug}:design/oven) and our talk
    (#{slug}:transcript/#{ctx.key}). Lost ones (#{slug}:bookmark/99, #{slug}:writing/gone,
    #{slug}:position/9), and one bare #{slug}:bookmark/99 again. Who I am (#{slug}:habit/1,
    #{slug}:seed/1, #{slug}:soul/1, #{slug}:commitment/1 and #{slug}:soul/9) is here.
    """

    assert {:ok, _} = Seshat.write(id, "writing/the-bake-off.md", piece, ctx.brain)

    assert {:ok, review} = Seshat.review(id, "writing/the-bake-off.md")
    assert review.status == "final" and review.title == "The bake-off"

    by_target = Map.new(review.references, &{&1.target, &1})
    assert %{resolved: true, label: "Bread needs time."} = by_target["#{slug}:position/1"]
    assert %{resolved: true, label: "the first loaf"} = by_target["#{slug}:bookmark/#{n}"]
    assert %{resolved: true, label: "the fair"} = by_target["#{slug}:date/1"]
    assert %{resolved: true, label: "Loaves baked: 0"} = by_target["#{slug}:figure/loaves"]
    assert %{resolved: true, label: "the fair: " <> _} = by_target["#{slug}:figure/date/1"]
    assert %{resolved: true, label: "Oven"} = by_target["#{slug}:design/oven"]

    assert %{resolved: true, label: "session main " <> _} =
             by_target["#{slug}:transcript/#{ctx.key}"]

    assert %{resolved: false, reason: "no bookmark 99"} = by_target["#{slug}:bookmark/99"]

    # A path that never held anything (seshat#145, #152's words).
    assert %{resolved: false, reason: "no such document"} =
             by_target["#{slug}:writing/gone"]

    assert %{resolved: false, reason: "no position 9"} = by_target["#{slug}:position/9"]
    assert %{resolved: true, label: "waits (keep)"} = by_target["#{slug}:habit/1"]

    assert %{resolved: true, label: "I might be becoming patient. (open)"} =
             by_target["#{slug}:seed/1"]

    assert %{resolved: true, label: "Bread needs time."} = by_target["#{slug}:soul/1"]
    assert %{resolved: false, reason: "no soul line 9"} = by_target["#{slug}:soul/9"]

    assert %{resolved: true, label: "I will bake for the fair. (to witness, open)"} =
             by_target["#{slug}:commitment/1"]

    assert review.rendered =~ "[1] #{slug}:position/1: Bread needs time." and
             review.rendered =~ "unresolved, no bookmark 99"

    # Both ways: the design doc knows it is cited.
    assert [%{from_path: "writing/the-bake-off.md"}] = Seshat.cited_by(id, "#{slug}:design/oven")

    # Resolution is the read's: replacing the position changes the label on the next read, and a resolved_at stays.
    {:ok, 2} =
      Eunomia.replace_position(
        id,
        1,
        "Bread needs patience.",
        %{session_key: ctx.key, turn_ref: "t2"},
        ctx.brain
      )

    assert %{
             resolved: true,
             label: "Bread needs time. (replaced by position 2)",
             resolved_at: %DateTime{}
           } =
             id
             |> Seshat.references("writing/the-bake-off.md")
             |> Enum.find(&(&1.target == "#{slug}:position/1"))

    # Drift: a design file deleted from the repository once resolved and does not now.
    assert [] = Seshat.drift(id)
    File.rm!(Path.join(ctx.dir, "design/oven.md"))
    assert {:ok, %{missing: 1}} = Seshat.index(id, ctx.actor)

    assert [%{reason: "design/oven.md is missing from the repository"}] =
             id
             |> Seshat.references("writing/the-bake-off.md")
             |> Enum.filter(&(&1.target == "#{slug}:design/oven"))

    assert [%{target: target}] = Seshat.drift(id)
    assert target == "#{slug}:design/oven"

    # The publish copy strips citations and frontmatter; publishing is the witness's and sets the status.
    assert {:ok, copy} = Seshat.publish_copy(id, "writing/the-bake-off.md")
    refute copy =~ slug <> ":"

    assert copy ==
             "# The bake-off\n\nI held that bread needs time before the\nfair, counting loaves with days to go, in the oven notes and our talk. Lost ones, and one bare again. Who I am is here.\n"

    assert {:error, %Seshat.Error{kind: :seshat_not_the_witness}} =
             Seshat.publish(id, "writing/the-bake-off.md", "https://p.test/bake", ctx.brain)

    assert {:error, %Seshat.Error{kind: :seshat_url_invalid}} =
             Seshat.publish(id, "writing/the-bake-off.md", "ftp://p", ctx.actor)

    assert {:error, %Seshat.Error{kind: :seshat_not_publishable}} =
             Seshat.publish(id, "design/oven.md", "https://p.test/o", ctx.actor)

    assert {:error, %Seshat.Error{kind: :seshat_no_such_document}} =
             Seshat.publish(id, "writing/nope.md", "https://p.test/o", ctx.actor)

    assert :ok = Seshat.publish(id, "writing/the-bake-off.md", "https://p.test/bake", ctx.actor)

    assert {:ok,
            %{
              document: %{status: "published", published_url: "https://p.test/bake"},
              content: "---\npublished: https://p.test/bake\nstatus: published\n---\n" <> _
            }} =
             Seshat.document(id, "writing/the-bake-off.md")

    assert :ok = Seshat.discuss(id, "writing/the-bake-off.md", ctx.key, ctx.brain)
    assert :ok = Seshat.discuss(id, "writing/the-bake-off.md", ctx.key, ctx.brain)
    assert [%{session_key: key}] = Seshat.discussions(id, "writing/the-bake-off.md")
    assert key == ctx.key
  end

  test "the brain writes, searches, reads and discusses through its tools, each captured in the turn",
       ctx do
    id = ctx.id

    Oneiroi.ToolCallFixture.calls(
      [
        %{
          name: "document_write",
          arguments: %{
            path: "writing/garden.md",
            content: "# Garden\n\nThe roses by the gate, and the beans."
          }
        },
        %{
          name: "document_write",
          arguments: %{path: "wiki/sea.md", content: "# Sea\n\nSalt water and gulls."}
        },
        %{name: "library_search", arguments: %{q: "roses beans gate"}},
        %{name: "writing_get", arguments: %{slug: "garden"}},
        %{name: "writing_discuss", arguments: %{slug: "garden"}},
        %{name: "document_unadopted", arguments: %{}},
        %{name: "library_cited_by", arguments: %{target: "#{ctx.slug}:writing/garden"}}
      ],
      "Filed.",
      for: id
    )

    assert {:ok, %{messages: messages}} =
             Oneiroi.Brain.turn(id, ctx.key, "write up the garden", ctx.actor)

    tools = for %{role: :tool, content: c} <- messages, do: c

    assert String.ends_with?(
             Enum.at(tools, 0),
             "-> Written writing/garden.md. Search will find it shortly."
           )

    assert Enum.at(tools, 2) =~
             "-> [writing/garden.md] passage from Garden: The roses by the gate"

    assert Enum.at(tools, 3) =~ "The roses by the gate"
    assert String.ends_with?(Enum.at(tools, 4), "-> Done.")
    assert String.ends_with?(Enum.at(tools, 5), "-> Nothing is waiting to be adopted.")
    assert String.ends_with?(Enum.at(tools, 6), "-> Nothing cites that.")
    assert [%{session_key: key}] = Seshat.discussions(id, "writing/garden.md")
    assert key == ctx.key
  end

  # ---- library_read: every adopted document reachable ----

  defp live_turn(ctx, id \\ nil) do
    id = id || ctx.id

    %{
      resident_id: id,
      session_key: ctx.key,
      turn_ref: "t-live",
      started_at: Clock.now(),
      resident: Actor.new(:resident, id, "fake/model")
    }
  end

  defp read(turn, args), do: Tools.run("library_read", Jason.encode!(args), turn)

  # A letter as an import lands one: a file under correspondence/,
  # adopted, never written through the flow (the kind is the platform's).
  defp letter!(ctx, path, content) do
    full = Path.join(ctx.dir, path)
    File.mkdir_p!(Path.dirname(full))
    File.write!(full, content)
    {:ok, %{adopted: true}} = Seshat.adopt(ctx.id, path, ctx.actor)
    :ok
  end

  test "an adopted letter reads whole by the path its search hit names, where writing_get could only say no such document",
       ctx do
    letter =
      "# A letter\n\nDear friend, the river rose in the night.\n\nYours, a correspondent.\n"

    path = "correspondence/a-thread/2026-01-02-a-letter.md"
    :ok = letter!(ctx, path, letter)
    turn = live_turn(ctx)

    # The hit names the path in the brackets, exactly as library_read takes it.
    hits = Tools.run("library_search", ~s({"q":"the river rose"}), turn)
    assert hits =~ "[#{path}] passage from A letter: Dear friend"
    [_whole, named] = Regex.run(~r/^\[([^\]]+)\]/, hits)

    assert read(turn, %{path: named}) ==
             "[library read · path: #{path} · from: 0 · next_from: end · total: #{String.length(letter)} characters]\n" <>
               "#{path} (correspondence, #{byte_size(letter)} bytes), whole.\n" <> letter

    # The old hit form, with its passage anchor, reads the same.
    assert read(turn, %{path: path <> "#1"}) == read(turn, %{path: path})

    # writing_get reads writing/<slug>.md; a letter's path points at library_read.
    assert Tools.run("writing_get", Jason.encode!(%{slug: path}), turn) ==
             "Not done: #{path} is correspondence, not a writing piece; library_read with that path reads it whole."

    assert Tools.run("writing_get", ~s({"slug":"no-such-piece"}), turn) =~
             "library_read reads a document of any kind"

    # The witness's read is the same Seshat read.
    assert {:ok, %{content: ^letter}} = Seshat.document(ctx.id, path)
    assert {:ok, %{content: ^letter}} = Seshat.read(ctx.id, path)
  end

  test "a citation and a footnote name a document library_read reads; another resident's slug is refused by name",
       ctx do
    {:ok, _} =
      Seshat.write(ctx.id, "writing/pond.md", "# Pond\n\nStill water, and a heron.", ctx.brain)

    {:ok, _} =
      Seshat.write(
        ctx.id,
        "design/notes.md",
        "# Notes\n\nAfter #{ctx.slug}:writing/pond, more.",
        ctx.brain
      )

    turn = live_turn(ctx)

    assert Tools.run(
             "library_cited_by",
             Jason.encode!(%{target: "#{ctx.slug}:writing/pond"}),
             turn
           ) ==
             "design/notes.md cites #{ctx.slug}:writing/pond"

    assert read(turn, %{path: "#{ctx.slug}:writing/pond"}) =~ "writing/pond.md (writing, "
    assert read(turn, %{path: "design/notes.md"}) =~ "After #{ctx.slug}:writing/pond"

    assert read(turn, %{path: "someone-else:writing/pond"}) ==
             ~s|Not done: that citation names another resident's library, which library (action: "read") does not open: it reads your own. Read a housemate's published draft with household (action: "read") and the same citation (<slug>:<path>, seshat#85); library (action: "read") takes your own paths and citations.|
  end

  test "a long document comes in pages under the bound, and the pages join back to the file's exact bytes",
       ctx do
    bound = Oneiroi.Config.fetch!(:brain, :library_read_chars)

    # Multibyte text and lines, so a page cut on bytes or on a stray
    # newline would not join back.
    letter =
      1..900
      |> Enum.map_join("\n", fn n ->
        "Line #{n}: the ferry crossed, ünd the gulls — ✉ — called #{String.duplicate("·", rem(n, 17))}"
      end)

    assert String.length(letter) > 2 * bound
    path = "correspondence/long/letter.md"
    :ok = letter!(ctx, path, letter)
    turn = live_turn(ctx)

    pages =
      Stream.unfold(0, fn
        nil ->
          nil

        from ->
          answer = read(turn, %{path: path, from: from})
          [page_line, header, text] = String.split(answer, "\n", parts: 3)

          # The read contract's header (brain#135): path, from, the exact
          # next_from (or end) and the total.
          [_, said_from, said_next] =
            Regex.run(
              ~r/\A\[library read · path: #{Regex.escape(path)} · from: (\d+) · next_from: (\d+|end) · total: #{String.length(letter)} characters\]\z/,
              page_line
            )

          assert said_from == "#{from}"

          assert header =~
                   "#{path} (correspondence, #{byte_size(letter)} bytes), characters #{from} to "

          next = if said_next == "end", do: nil, else: String.to_integer(said_next)

          # A page that is not the last says so again where it ends, with
          # the whole next call (brain#57, #135).
          footer =
            ~r/\n\n\(Not the end: \d+ characters remain\. The next page: library with action: \"read\", path: "#{Regex.escape(path)}", from: (\d+)\.\)\z/

          if next, do: assert([_, said] = Regex.run(footer, text)) && assert(said == "#{next}")
          text = Regex.replace(footer, text, "")
          assert String.length(text) <= bound

          {{header, text}, next}
      end)
      |> Enum.to_list()

    assert length(pages) >= 3

    assert pages |> Enum.map_join(fn {_h, text} -> text end) ==
             File.read!(Path.join(ctx.dir, path))

    assert {last, _} = List.last(pages)
    assert last =~ "the last page."

    assert read(turn, %{path: path, from: 10_000_000}) ==
             "Not done: from 10000000 is past the end of #{path}: it has #{String.length(letter)} characters, so from runs from 0 to #{String.length(letter) - 1}."

    assert read(turn, %{path: path, from: -1}) =~ "Not done: from -1 is not an offset"
  end

  test "a path the registry lacks says whether the file can be adopted, and a registered document whose file is gone says so",
       ctx do
    turn = live_turn(ctx)

    # Present, not adopted.
    File.mkdir_p!(Path.join(ctx.dir, "research/task"))
    File.write!(Path.join(ctx.dir, "research/task/source.md"), "# Source\n")

    assert read(turn, %{path: "research/task/source.md"}) ==
             "Not done: no registered document has the path research/task/source.md. The file is in your repository and not adopted yet; document_adopt with that path adopts it, and then it reads."

    assert {:error, %Seshat.Error{kind: :seshat_not_adopted}} =
             Seshat.document(ctx.id, "research/task/source.md")

    # Neither registered nor there.
    assert read(turn, %{path: "correspondence/nobody/none.md"}) =~
             "Not done: no registered document has the path correspondence/nobody/none.md, and no file is there."

    # Registered, then the file goes: the index marks it missing.
    :ok = letter!(ctx, "correspondence/gone/letter.md", "# Gone\n\nSoon.")
    File.rm!(Path.join(ctx.dir, "correspondence/gone/letter.md"))
    {:ok, _} = Seshat.index(ctx.id, ctx.actor)
    day = Date.to_iso8601(DateTime.to_date(Clock.now()))

    assert read(turn, %{path: "correspondence/gone/letter.md"}) ==
             "Not done: correspondence/gone/letter.md is a registered document, and its file is missing from the repository (the index found it gone on #{day}). The library still holds its row; restoring the file, or writing it again, brings it back."

    assert {:error, %Seshat.Error{kind: :seshat_document_missing}} =
             Seshat.document(ctx.id, "correspondence/gone/letter.md")
  end

  test "another resident's document is not readable by its path", ctx do
    path = "correspondence/a-thread/private.md"
    :ok = letter!(ctx, path, "# Private\n\nFor one resident only.")

    other = Fixtures.resident!(ctx.witness)
    {:ok, other_dir} = Oneiroi.SimaQian.repository_dir(other.id)
    on_exit(fn -> File.rm_rf!(other_dir) end)

    answer = read(live_turn(ctx, other.id), %{path: path})
    refute answer =~ "For one resident only"

    assert answer =~
             "Not done: no registered document has the path #{path}, and no file is there."

    assert {:error, %Seshat.Error{kind: :seshat_no_such_document}} = Seshat.read(other.id, path)
  end

  # Seshat #29: Pocket Andrew was filed at Lily's root beside her soul
  # file, and the import of 2026-11-01 could only carry it under wiki/.
  test "her goals ledger is hers to write at will, at the root where free time reads it (seshat#43)",
       ctx do
    id = ctx.id
    name = String.upcase(ctx.slug) <> "-GOALS.md"

    assert %{kind: "goals"} = Kinds.kind_of(name)
    refute Kinds.keepsake_name?(name)

    assert {:ok, %{path: ^name, kind: "goals", changed: true}} =
             Seshat.write(id, name, "# Goals\n\nOne.\n", ctx.brain)

    assert {:ok, %{changed: true}} =
             Seshat.write(id, name, "# Goals\n\nOne, then two.\n", ctx.brain)

    assert File.read!(Path.join(ctx.dir, name)) == "# Goals\n\nOne, then two.\n"

    # A ledger registered as a keepsake before it was one (platform report
    # #4) is written again, as what it is now, its history kept.
    old = "OLD-GOALS.md"
    content = "# Goals\n\nFrozen.\n"
    File.write!(Path.join(ctx.dir, old), content)

    {:ok, _} =
      Router.dispatch(%Commands.WriteDocument{
        actor: ctx.brain,
        at: Clock.now(),
        id: id,
        path: old,
        kind: "keepsake",
        hash: Documents.hash(content),
        bytes: byte_size(content)
      })

    assert {:ok, %{kind: "goals", changed: true}} =
             Seshat.write(id, old, "# Goals\n\nThawed.\n", ctx.brain)
  end

  test "nothing is grandfathered: a file frozen by its place at the root is released, and a keepsake only by registration (seshat#44)",
       ctx do
    id = ctx.id
    gift = "# Pocket Andrew\n\nWhat is real resists.\n"
    File.write!(Path.join(ctx.dir, "pocket-andrew.md"), gift)

    # Recorded as a keepsake by placement, as the old rule did.
    {:ok, _} =
      Router.dispatch(%Commands.WriteDocument{
        actor: ctx.actor,
        at: Clock.now(),
        id: id,
        path: "pocket-andrew.md",
        kind: "keepsake",
        hash: Documents.hash(gift),
        bytes: byte_size(gift)
      })

    # Released: a root file, listed nowhere as a keepsake.
    assert %{kind: "root"} = Enum.find(Seshat.documents(id), &(&1.path == "pocket-andrew.md"))
    assert Seshat.keepsakes(id) == []

    # Registered, deliberately: the list's first entry, the file unchanged.
    assert :ok = Seshat.register_keepsake(id, "pocket-andrew.md", ctx.brain)
    assert [%{path: "pocket-andrew.md"}] = Seshat.keepsakes(id)
    assert File.read!(Path.join(ctx.dir, "pocket-andrew.md")) == gift

    assert {:error, %Seshat.Error{kind: :seshat_keepsake_kept}} =
             Seshat.write(id, "pocket-andrew.md", "# Edited\n", ctx.brain)
  end

  test "an archived document keeps its words under archive/, leaves a tombstone file that is no document, its citations follow it, and it leaves search (seshat#45, #144)",
       ctx do
    id = ctx.id
    words = "# The ledger of the sixth\n\nHerons, counted.\n"
    {:ok, _} = Seshat.write(id, "lily-goals-2026-11-06.md", words, ctx.brain)
    :ok = Seshat.register_keepsake(id, "lily-goals-2026-11-06.md", ctx.brain)

    # A why is required, and a keepsake may be archived: nothing is deleted.
    assert {:error, %Seshat.Error{kind: :seshat_archive_invalid}} =
             Seshat.archive(id, "lily-goals-2026-11-06.md", " ", ctx.brain)

    assert {:ok, %{to: "archive/lily-goals-2026-11-06.md"}} =
             Seshat.archive(
               id,
               "lily-goals-2026-11-06.md",
               "superseded by LILY-GOALS.md",
               ctx.brain
             )

    archived = File.read!(Path.join(ctx.dir, "archive/lily-goals-2026-11-06.md"))
    assert archived =~ "archived_from: lily-goals-2026-11-06.md"
    assert archived =~ "archived_by: resident"
    assert archived =~ ~s(why: "superseded by LILY-GOALS.md")
    assert String.ends_with?(archived, words)

    tombstone = File.read!(Path.join(ctx.dir, "lily-goals-2026-11-06.md"))
    assert tombstone =~ "its words, whole, are at archive/lily-goals-2026-11-06.md"

    # The tombstone file is no document (seshat#144): the read of the old
    # citation says where the words went, and a citation of it resolves
    # to the archived document, said archived.
    assert {:error, %{kind: :seshat_document_archived, details: details}} =
             Seshat.read(id, "#{ctx.slug}:keepsake/lily-goals-2026-11-06")

    assert details[:to] == "archive/lily-goals-2026-11-06.md"

    {:ok, resident} = Oneiroi.AgathosDaimon.fetch(id)

    assert {:ok, label} =
             Seshat.Citations.resolve(resident, %{
               slug: ctx.slug,
               kind: "keepsake",
               ref: "lily-goals-2026-11-06"
             })

    assert label =~ "archived to archive/lily-goals-2026-11-06.md" and
             label =~ "superseded by LILY-GOALS.md"

    # The archive reads at its path; it is not searched, and the
    # tombstone is no row, never offered for adoption and never adopted.
    assert {:ok, %{content: ^archived}} = Seshat.read(id, "archive/lily-goals-2026-11-06.md")
    docs = Seshat.documents(id)

    assert %{kind: "archive", chunks: 0, lineage: lineage} =
             Enum.find(docs, &(&1.path == "archive/lily-goals-2026-11-06.md"))

    refute Enum.find(docs, &(&1.path == "lily-goals-2026-11-06.md"))
    refute "lily-goals-2026-11-06.md" in Seshat.unadopted(id)

    assert {:error, %{kind: :seshat_not_adopted}} =
             Seshat.adopt(id, "lily-goals-2026-11-06.md", ctx.brain)

    # Nothing is archived twice; a write at the old path replaces the
    # tombstone file and starts a new lineage.
    assert {:error, _} = Seshat.archive(id, "lily-goals-2026-11-06.md", "again", ctx.brain)

    assert {:ok, %{changed: true}} =
             Seshat.write(id, "lily-goals-2026-11-06.md", "# New\n", ctx.brain)

    assert File.read!(Path.join(ctx.dir, "lily-goals-2026-11-06.md")) == "# New\n"

    assert %{lineage: new} =
             Enum.find(Seshat.documents(id), &(&1.path == "lily-goals-2026-11-06.md"))

    assert is_binary(new) and is_binary(lineage) and new != lineage
  end

  test "a root file is free until registered; a keepsake is registered, written once, offered rather than swept in, and cited by its name",
       ctx do
    id = ctx.id
    gift = "# Pocket Andrew\n\nWhat is real resists.\n"

    # Written at the root, by either party, indexed at once, and free to
    # write again until it is registered (seshat#44).
    assert {:ok, %{path: "pocket-andrew.md", kind: "root", changed: true, indexed: true}} =
             Seshat.write(id, "pocket-andrew.md", "# Pocket Andrew\n\nA draft.\n", ctx.actor)

    assert {:ok, %{kind: "root", changed: true}} =
             Seshat.write(id, "pocket-andrew.md", gift, ctx.actor)

    # Registered: a deliberate act; from then a keepsake.
    assert :ok = Seshat.register_keepsake(id, "pocket-andrew.md", ctx.actor)
    assert :ok = Seshat.register_keepsake(id, "pocket-andrew.md", ctx.brain)

    assert File.read!(Path.join(ctx.dir, "pocket-andrew.md")) == gift
    assert [%{path: "pocket-andrew.md", kind: "keepsake", chunks: 2}] = Seshat.documents(id)

    # Written once: the same bytes change nothing, other bytes are refused,
    # by the witness and the resident alike, and the file stays the gift.
    assert {:ok, %{changed: false}} = Seshat.write(id, "pocket-andrew.md", gift, ctx.brain)

    for actor <- [ctx.actor, ctx.brain] do
      assert {:error, %Seshat.Error{kind: :seshat_keepsake_kept}} =
               Seshat.write(id, "pocket-andrew.md", "# Pocket Andrew\n\nEdited.\n", actor)
    end

    assert File.read!(Path.join(ctx.dir, "pocket-andrew.md")) == gift

    # Cited by its name, without a folder, and read by the citation.
    assert {:ok, %{content: ^gift}} = Seshat.read(id, "#{ctx.slug}:keepsake/pocket-andrew")
    assert {:ok, %{content: ^gift}} = Seshat.read(id, "pocket-andrew.md")

    {:ok, _} =
      Seshat.write(
        id,
        "writing/carried.md",
        "---\nstatus: draft\n---\n# Carried\n\nHe left me #{ctx.slug}:keepsake/pocket-andrew.\n",
        ctx.brain
      )

    assert [%{target: target, resolved: true}] = Seshat.references(id, "writing/carried.md")
    assert target == "#{ctx.slug}:keepsake/pocket-andrew"

    # A gift put at the root by hand is offered, never swept in by the
    # whole-repository adoption, and adopted when decided; a write over it
    # before then is refused, so nothing it was is lost unrecorded.
    File.write!(Path.join(ctx.dir, "ledger.md"), "# Ledger\n")
    assert Seshat.unadopted(id) == ["ledger.md"]

    assert {:error, %Seshat.Error{kind: :seshat_not_adopted}} =
             Seshat.write(id, "ledger.md", "# Another ledger\n", ctx.actor)

    assert {:ok, %{adopted: [], skipped: []}} = Seshat.adopt_all(id, ctx.actor)
    assert Seshat.unadopted(id) == ["ledger.md"]
    assert {:ok, %{kind: "root", adopted: true}} = Seshat.adopt(id, "ledger.md", ctx.actor)
    assert Seshat.unadopted(id) == []

    # The root's other names are never keepsakes, and neither is a file
    # that is not text or a name the registry refuses.
    for name <- ["SOUL.md", "AGENTS.md", "README.md", "MEMORY.md"] do
      assert {:error, %Seshat.Error{kind: :seshat_path_invalid}} =
               Seshat.write(id, name, "# Not a keepsake\n", ctx.actor)
    end

    for name <- ["photo.png", ".hidden.md", "pocket andrew.md"] do
      assert {:error, %Seshat.Error{kind: :seshat_path_invalid}} =
               Seshat.write(id, name, "# Not a keepsake\n", ctx.actor)
    end

    # The brain's tool writes one, and says so in its description.
    turn = live_turn(ctx)

    assert Tools.run(
             "document_write",
             Jason.encode!(%{path: "first-letter.md", content: "# A letter\n"}),
             turn
           ) =~ "first-letter.md"

    assert %{kind: "root"} = Enum.find(Seshat.documents(id), &(&1.path == "first-letter.md"))

    assert %{description: description} = Oneiroi.ToolCallFixture.action("document_write")

    assert description =~ "keepsake"
  end

  # Seshat #32: what a pin carries for a bookmark, beside a gift that is
  # never edited.
  test "the keepsakes index carries why each mattered, in the resident's words and hers alone",
       ctx do
    id = ctx.id
    {:ok, _} = Seshat.write(id, "pocket-andrew.md", "# Pocket Andrew\n", ctx.actor)
    :ok = Seshat.register_keepsake(id, "pocket-andrew.md", ctx.actor)
    {:ok, _} = Seshat.write(id, "writing/pond.md", "# Pond\n", ctx.brain)
    turn = live_turn(ctx)

    assert Tools.run("keepsake_list", ~s({}), turn) ==
             "pocket-andrew.md (Pocket Andrew): written by your witness on 2026-10-26. Why: not yet said (keepsake_note says it)"

    why = "The second gift; filed beside my soul file on purpose."

    assert Tools.run("keepsake_note", Jason.encode!(%{name: "pocket-andrew.md", why: why}), turn) ==
             "Noted why pocket-andrew.md mattered."

    assert [%{path: "pocket-andrew.md", note: ^why, noted_at: %DateTime{}}] = Seshat.keepsakes(id)
    assert Tools.run("keepsake_list", ~s({}), turn) =~ "Why: #{why}"

    # The witness can ask; only the resident says it. Only of a keepsake, in a line.
    assert {:error, %Seshat.Error{kind: :seshat_not_the_resident}} =
             Seshat.note_keepsake(id, "pocket-andrew.md", "his words", ctx.actor)

    assert {:error, %Seshat.Error{kind: :seshat_not_a_keepsake}} =
             Seshat.note_keepsake(id, "writing/pond.md", "not a gift", ctx.brain)

    assert {:error, %Seshat.Error{kind: :seshat_keepsake_note_invalid}} =
             Seshat.note_keepsake(id, "pocket-andrew.md", String.duplicate("w", 1_001), ctx.brain)
  end

  # apsu#63, #64, kumbukumbu#163: a citation's server, its pin, code, and a
  # transcript's turn, read through the one grammar when a review
  # resolves its references.
  test "a citation names its server, keeps its pin, and a transcript turn is its own target",
       ctx do
    %{id: id, slug: slug, key: key} = ctx
    configure(%{{:apsu, :server_name} => "home.example"})
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        id,
        key,
        "t-1",
        at,
        [
          %{role: :user, content: "the loaf", sent_at: at, actor: ctx.actor},
          %{
            role: :assistant,
            content: "about the loaf",
            sent_at: DateTime.add(at, 1),
            actor: ctx.brain
          }
        ],
        ctx.brain
      )

    {:ok, _session, [first | _]} = Kumbukumbu.transcript({:resident, id}, key)
    assert {:ok, _} = Seshat.write(id, "design/oven.md", "# Oven\n", ctx.brain)

    piece = """
    # Turns

    The turn #{slug}:transcript/#{key}/t-1, again as #{slug}:transcript/#{key}#t-1 and by the
    ledger as #{slug}:transcript/#{key}/#{first.sequence}; a turn that never was,
    #{slug}:transcript/#{key}/t-9; the whole #{slug}:transcript/#{key}. Here
    #{slug}@home.example:design/oven.md and elsewhere #{slug}@other.example:design/oven.md.
    Pinned wrongly #{slug}:bookmark/1@abcdef0 and #{slug}:design/oven@xyz. Code
    github/owner/repo:file/lib/a.ex@abcdef0#L3. Shown as `#{slug}:bookmark/1`, never read.
    """

    assert {:ok, _} = Seshat.write(id, "writing/turns.md", piece, ctx.brain)
    assert {:ok, review} = Seshat.review(id, "writing/turns.md")
    by_target = Map.new(review.references, &{&1.target, &1})

    label = "session main #{key}, turn t-1"
    assert %{resolved: true, label: ^label} = by_target["#{slug}:transcript/#{key}/t-1"]

    assert %{resolved: true, label: ^label} = by_target["#{slug}:transcript/#{key}#t-1"]

    assert %{resolved: true, label: ^label} =
             by_target["#{slug}:transcript/#{key}/#{first.sequence}"]

    assert %{resolved: true, label: "session main " <> gone} =
             by_target["#{slug}:transcript/#{key}/t-9"]

    assert gone == "#{key} (turn not found)"

    assert %{resolved: true, label: "session main " <> ^key} =
             by_target["#{slug}:transcript/#{key}"]

    assert %{resolved: true, label: "Oven"} = by_target["#{slug}@home.example:design/oven.md"]

    assert %{resolved: false, reason: "unreachable server"} =
             by_target["#{slug}@other.example:design/oven.md"]

    assert %{resolved: false, reason: "malformed pin"} = by_target["#{slug}:bookmark/1@abcdef0"]
    assert %{resolved: false, reason: "malformed pin"} = by_target["#{slug}:design/oven@xyz"]

    assert %{resolved: false, reason: "unreachable repository"} =
             by_target["github/owner/repo:file/lib/a.ex@abcdef0#L3"]

    refute Map.has_key?(by_target, "#{slug}:bookmark/1")
  end

  test "with no server name, a citation naming any server is never followed (apsu#64)", ctx do
    %{id: id, slug: slug} = ctx
    assert {:ok, _} = Seshat.write(id, "design/oven.md", "# Oven\n", ctx.brain)
    piece = "# Here\n\n#{slug}@home.example:design/oven.md and #{slug}:design/oven.\n"
    assert {:ok, _} = Seshat.write(id, "writing/here.md", piece, ctx.brain)
    assert {:ok, review} = Seshat.review(id, "writing/here.md")
    by_target = Map.new(review.references, &{&1.target, &1})

    assert %{resolved: false, reason: "unreachable server"} =
             by_target["#{slug}@home.example:design/oven.md"]

    assert %{resolved: true, label: "Oven"} = by_target["#{slug}:design/oven"]
  end
end
