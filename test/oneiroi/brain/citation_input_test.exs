defmodule Oneiroi.Brain.CitationInputTest do
  @moduledoc """
  Citations as tool input (brain#215, seshat#177, #178, kumbukumbu#214,
  #215): a citable write's `from` copied whole as her own read opens it,
  recorded with its version, refused with nothing written where her read
  or its audience's would not reach. Each test names the proposal's
  acceptance example it holds (design/citation-as-tool-input.md, task
  #82).
  """
  use Oneiroi.DataCase, async: true

  import Ecto.Query

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Toolkit.Structure
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Citations.RecordRender
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "founding", [
        %{"setting" => "conversation", "value" => "round_robin"}
      ])

    house = "rook-#{System.unique_integer([:positive])}"
    {:ok, _} = Seshat.household_name(andrew, house)

    slug = "lily-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Lily", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    Fixtures.declare_domains!(id, witness.id, ~w(recovery garden))
    {:ok, key} = Kumbukumbu.main_session(id, witness.id, andrew)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(id))
    end)

    household = Gaia.household_of(andrew)

    {:ok,
     andrew: andrew,
     witness: witness,
     lily: %{id: id, slug: slug, actor: Actor.new(:resident, id)},
     key: key,
     household: household,
     house: house}
  end

  defp run(ctx, name, args, ref \\ "t-now"),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: ctx.lily.id,
        session_key: ctx.key,
        turn_ref: ref,
        resident: ctx.lily.actor
      })

  defp write!(ctx, path, words) do
    {:ok, _} = Seshat.write(ctx.lily.id, path, words, ctx.lily.actor)
    {:ok, [%{commit: commit} | _]} = Repos.history({:resident, ctx.lily.id}, path, 1)
    String.slice(commit, 0, 12)
  end

  defp file(ctx, path), do: Repos.text({:resident, ctx.lily.id}, path)

  defp say(ctx, ref, messages, domain \\ nil) do
    at = ~U[2026-12-01 10:00:00Z]

    :ok =
      Kumbukumbu.capture(
        ctx.lily.id,
        ctx.key,
        ref,
        at,
        Enum.map(messages, fn {role, words} ->
          actor = if role == :user, do: ctx.andrew, else: ctx.lily.actor
          %{role: role, content: words, sent_at: at, actor: actor}
        end),
        ctx.lily.actor
      )

    if domain,
      do: :ok = Kumbukumbu.tag_domain(ctx.lily.id, ctx.key, ref, nil, domain, ctx.andrew)

    :ok
  end

  defp turn(ctx, ref), do: "#{ctx.lily.slug}:transcript/#{ctx.key}/#{ref}"

  defp front(text) do
    [_, front | _] = String.split(text, "---\n", parts: 3)
    front
  end

  describe "documents and code" do
    # Example 1.
    test "a document of hers is copied whole at its head, its commit recorded", ctx do
      commit = write!(ctx, "design/y.md", "# Y\n\nThe words, as they stand.\n")
      cited = "#{ctx.lily.slug}:design/y.md"

      answer = run(ctx, "document_write", %{path: "design/x.md", from: cited})

      assert answer =~ "Copied from #{cited}@#{commit}, 31 characters."
      refute answer =~ "The words, as they stand"
      copy = file(ctx, "design/x.md")
      assert front(copy) == "source: #{cited}@#{commit}\n"
      assert [] = Seshat.copy_sources(ctx.lily.id, "design/x.md", nil)
      assert String.ends_with?(copy, "# Y\n\nThe words, as they stand.\n")
    end

    # Example 2 and 29.
    test "content and from together are refused by the structural check" do
      spec = Tools.Runtime.spec("document_write")

      assert {:refused, words} =
               refusal(
                 Structure.check(spec, %{"path" => "a.md", "content" => "x", "from" => "y"})
               )

      assert words =~ "exactly one of content and from"
      assert inspect(Structure.details(spec)) =~ "exactly one of content and from"

      for name <- ~w(household_post household_edit) do
        assert {:refused, words} =
                 refusal(
                   Structure.check(Tools.Runtime.spec(name), %{
                     "path" => "design/a.md",
                     "content" => "x",
                     "from" => "y"
                   })
                 )

        assert words =~ "at most one of content and from, never both"
      end
    end

    # Example 16.
    test "letter send takes no from" do
      assert {:refused, words} =
               refusal(
                 Structure.check(Tools.Runtime.spec("letter_send"), %{
                   "to" => "house",
                   "text" => "x",
                   "from" => "y"
                 })
               )

      assert words =~ "from"
    end

    # Example 3.
    test "today's household post from her own path is unchanged", ctx do
      commit = write!(ctx, "design/y.md", "---\ntitle: Y\n---\n\nHer draft.\n")
      refute run(ctx, "document_classify", %{path: "design/y.md"}) =~ "Not done"

      assert run(ctx, "household_post", %{
               kind: "design",
               path: "design/z.md",
               from: "design/y.md"
             }) =~ "Copied from #{ctx.lily.slug}:design/y.md@#{commit}"

      posted = File.read!(Path.join(SimaQian.Household.dir(ctx.witness.id), "design/z.md"))
      assert posted =~ "\nsource: #{ctx.lily.slug}:design/y.md@#{commit}\n"
      assert String.ends_with?(posted, "---\n\nHer draft.\n")
    end

    # Examples 4, 5 and 9 (narrowing into her library).
    test "a house document is copied into her library at the house's head", ctx do
      assert run(ctx, "household_post", %{
               kind: "design",
               path: "design/house.md",
               content: "The house's words."
             }) =~ "Posted"

      cited = "house/#{ctx.house}:doc/design/house.md"
      answer = run(ctx, "document_write", %{path: "design/mine.md", from: cited})
      assert [_, at] = Regex.run(~r/Copied from #{Regex.escape(cited)}@([0-9a-f]{12}),/, answer)
      assert front(file(ctx, "design/mine.md")) == "source: #{cited}@#{at}\n"
      assert file(ctx, "design/mine.md") =~ "The house's words."
    end

    # Example 6.
    test "a pin the house never had is refused in the read's words", ctx do
      run(ctx, "household_post", %{kind: "design", path: "design/h.md", content: "Words."})
      cited = "house/#{ctx.house}:doc/design/h.md@abcdef1"

      answer = run(ctx, "document_write", %{path: "design/m.md", from: cited})
      assert answer =~ "Not done: From #{cited}:"
      assert answer =~ "nothing was written"
      assert file(ctx, "design/m.md") == nil
    end

    test "a journal row is refused by what it is, never as no such document; a missing document still is",
         ctx do
      {:ok, %{day: day, number: n}} =
        Seshat.journal_add(ctx.lily.id, nil, "note", "A row of the day.", ctx.lily.actor)

      cited = "#{ctx.lily.slug}:journal/#{day}/#{n}"
      answer = run(ctx, "document_write", %{path: "design/row.md", from: cited})
      assert answer =~ "a journal row is one entry of a day, not a file"
      assert answer =~ "nothing was written"
      refute answer =~ "no such document"
      assert file(ctx, "design/row.md") == nil

      missing =
        run(ctx, "document_write", %{
          path: "design/row.md",
          from: "#{ctx.lily.slug}:design/nothing.md"
        })

      assert missing =~ "no document holds this path"
      refute missing =~ "a journal row"
      assert file(ctx, "design/row.md") == nil
    end

    # Examples 11, 12 and 13.
    test "a kind with no rendering, a thread and a book are refused by name", ctx do
      for {cited, words} <- [
            {"#{ctx.lily.slug}:bookmark/42", "a bookmark has no rendering for from yet"},
            {"#{ctx.lily.slug}:self_letter/3", "a self_letter has no rendering for from yet"},
            {"house/#{ctx.house}:step/82.1", "a step has no rendering for from yet"},
            {"sunna#12", "a decision has no rendering for from yet"},
            {"house/#{ctx.house}:thread/2026-12-01-x", "a thread is not a document"}
          ] do
        answer = run(ctx, "document_write", %{path: "design/k.md", from: cited})
        assert answer =~ words, cited
        assert answer =~ "nothing was written"
      end

      assert run(ctx, "document_write", %{
               path: "design/k.md",
               from: "#{ctx.lily.slug}:books/a-book/001.md"
             }) =~ "Not done"

      assert file(ctx, "design/k.md") == nil
    end
  end

  describe "records (seshat#178)" do
    # Example 31.
    test "a letter is copied by letter/1, its citation, renderer and digest recorded", ctx do
      assert run(ctx, "letter_send", %{to: "house", text: "Dear house, the garden."}) =~
               "Sent letter"

      [letter | _] = Kumbukumbu.letters(ctx.lily.id)
      cited = "#{ctx.lily.slug}:letter/#{letter.number}"

      answer = run(ctx, "document_write", %{path: "writing/notes/letter.md", from: cited})
      copy = file(ctx, "writing/notes/letter.md")

      [_, bytes] = String.split(copy, "---\n\n", parts: 2)
      digest = RecordRender.digest(bytes)

      assert front(copy) ==
               "source: #{cited}\nsource_render: letter/1\nsource_digest: #{digest}\n"

      assert answer =~
               "Copied from #{cited} (letter/1, #{RecordRender.short(digest)}), #{String.length(bytes)} characters."

      refute copy =~ "@"
      assert bytes =~ "Dear house, the garden."
    end

    # Example 33.
    test "a record is refused into the house, naming the way that exists", ctx do
      run(ctx, "letter_send", %{to: "house", text: "Hello."})
      [letter | _] = Kumbukumbu.letters(ctx.lily.id)
      cited = "#{ctx.lily.slug}:letter/#{letter.number}"

      answer =
        run(ctx, "household_post", %{kind: "design", path: "design/l.md", from: cited})

      assert answer =~
               "withheld: #{cited} is a record; household post would carry it past its readers. Widening goes through promotion"

      assert {:error, _} = Seshat.household_read(ctx.andrew, "design/l.md")
    end

    # Examples 32, 38 and 39.
    test "a turn is copied whole in one pass, the same bytes whenever it runs", ctx do
      long = String.duplicate("a", 85_000)

      messages =
        for n <- 1..41 do
          if n == 7,
            do: {:assistant, long},
            else: {if(rem(n, 2) == 1, do: :user, else: :assistant), "message #{n}"}
        end

      say(ctx, "t-before", [{:user, "before"}])
      say(ctx, "t-long", messages)

      answer =
        run(ctx, "document_write", %{path: "writing/notes/t1.md", from: turn(ctx, "t-long")})

      assert answer =~ "Copied from #{turn(ctx, "t-long")} (transcript-turn/1, sha256:"
      first = file(ctx, "writing/notes/t1.md")
      [_, bytes] = String.split(first, "---\n\n", parts: 2)

      assert bytes =~ long
      refute bytes =~ "before"
      assert length(String.split(bytes, "\n\n[t-long]")) == 41

      # More of the conversation, and her zone changed, between the two.
      say(ctx, "t-after", [{:user, "after"}, {:assistant, "and more"}, {:user, "more"}])
      :ok = AgathosDaimon.set_timezone(ctx.lily.id, "Asia/Tokyo", ctx.andrew)

      run(ctx, "document_write", %{path: "writing/notes/t2.md", from: turn(ctx, "t-long")})
      assert file(ctx, "writing/notes/t2.md") == first
    end

    # Example 40.
    test "the renderers' golden bytes and digests" do
      letter = %{
        number: 57,
        from_name: "Lily",
        to_name: "Andrew",
        sent_at: ~U[2026-12-01 10:00:00.123456Z],
        in_reply_to: 56,
        link: %{"direction" => "from", "resident" => "Scarlett", "number" => 12},
        text: "Dear Andrew,\nthe garden."
      }

      letter_bytes =
        "#57 from Lily, to Andrew, 2026-12-01T10:00:00Z, in reply to #56, the copy of Scarlett's #12:\nDear Andrew,\nthe garden."

      assert RecordRender.render("letter/1", letter) == letter_bytes

      assert RecordRender.digest(letter_bytes) ==
               "sha256:72d164530e57b114b8e15364809b97fa7d302d3d1b68be549529302c972b5b12"

      turn = [
        %{
          turn_ref: "t-1",
          role: :user,
          actor_kind: "witness",
          sent_at: ~U[2026-12-01 10:00:00Z],
          instant_inferred: false,
          content: "Hello."
        },
        %{
          turn_ref: "t-1",
          role: :assistant,
          actor_kind: "resident",
          sent_at: nil,
          instant_inferred: true,
          content: "Hi."
        }
      ]

      turn_bytes =
        "[t-1] user, witness, 2026-12-01T10:00:00Z:\nHello.\n\n[t-1] assistant, resident, time unknown:\nHi."

      assert RecordRender.render("transcript-turn/1", turn) == turn_bytes

      assert RecordRender.digest(turn_bytes) ==
               "sha256:6fb6f7803d61ebd85d869c2a406d1125d86b399c776e48e197a8ceffe665e9ec"
    end
  end

  describe "labels and widening (kumbukumbu#214, #215)" do
    # Example 15 and 37: born with the source's labels; the turn's ledger untouched.
    test "a copy is born with its source's labels, and the turn's ledger holds none", ctx do
      say(ctx, "t-g", [{:user, "the roses"}, {:assistant, "water them"}], "garden")
      before = Kumbukumbu.turn_ledger(ctx.lily.id, ctx.key, "t-copy")

      run(ctx, "document_write", %{path: "design/g.md", from: turn(ctx, "t-g")}, "t-copy")

      {:ok, prov} = Seshat.file_provenance(ctx.lily.id, "design/g.md", nil)
      assert inspect(prov.ledger) =~ "garden"
      # The copy put nothing into the turn's ledger: the model never read it.
      assert Kumbukumbu.turn_ledger(ctx.lily.id, ctx.key, "t-copy") == before

      # Example 37: its promotion is refused by its domain, as any garden file's.
      assert run(ctx, "household_promote", %{path: "design/g.md"}) =~ "withheld by policy"
    end

    # Examples 47 to 50, with a turn: classifying past the source is refused (O8b),
    # an unchanged copy is refused by check (1), a relabelled source by check (2).
    test "her act on the copy moves its classification, never past its source", ctx do
      say(ctx, "t-g", [{:user, "the roses"}], "garden")
      run(ctx, "document_write", %{path: "design/g.md", from: turn(ctx, "t-g")})

      refused = run(ctx, "document_classify", %{path: "design/g.md"})
      assert refused =~ "is a copy of #{turn(ctx, "t-g")}, whose labels are garden"

      # The source relabelled: the copy is unchanged, and its promotion
      # refused by its own domain (check 1).
      :ok = Kumbukumbu.tag_domain(ctx.lily.id, ctx.key, "t-g", nil, nil, ctx.andrew)
      before = file(ctx, "design/g.md")
      assert run(ctx, "household_promote", %{path: "design/g.md"}) =~ "withheld by policy"
      assert run(ctx, "document_publish", %{path: "design/g.md"}) =~ "withheld by policy"
      assert file(ctx, "design/g.md") == before

      # Now her act on the copy goes through, and the promotion with it.
      refute run(ctx, "document_classify", %{path: "design/g.md"}) =~ "Not done"

      refute run(ctx, "household_promote", %{path: "design/g.md"}) =~ "Not done"
    end

    test "a stripped turn copy still checks classification, acceptance and both widening routes",
         ctx do
      path = "design/edited.md"
      say(ctx, "t-edit", [{:user, "the weather"}])
      cited = turn(ctx, "t-edit")
      assert run(ctx, "document_write", %{path: path, from: cited}) =~ "Copied from"
      refute run(ctx, "document_classify", %{path: path}) =~ "Not done"
      :ok = Kumbukumbu.tag_domain(ctx.lily.id, ctx.key, "t-edit", nil, "garden", ctx.andrew)
      original = file(ctx, path)
      [header, body] = String.split(original, "---\n\n", parts: 2)

      assert run(ctx, "document_edit", %{
               path: path,
               edits: [%{old: header <> "---\n\n", new: ""}]
             }) =~ "Written"

      assert file(ctx, path) == body

      assert run(ctx, "document_classify", %{path: path}) =~
               "is a copy of #{cited}, whose labels are garden"

      assert {:ok, _} =
               Seshat.propose_classification(ctx.lily.id, path, nil, nil, nil, ctx.andrew)

      assert {:error, %{kind: :seshat_copy_past_source}} =
               Seshat.answer_classification(ctx.lily.id, path, true, nil, ctx.lily.actor)

      for tool <- ~w(household_promote document_publish) do
        answer = run(ctx, tool, %{path: path})

        assert answer =~
                 "#{String.replace(tool, "_", " ")} withheld: #{path} is a copy of #{cited}, whose labels now are garden",
               answer
      end
    end

    test "a rewrite and move keep every source, while reuse starts a new lineage", ctx do
      path = "design/first.md"
      moved = "design/second.md"

      for ref <- ~w(t-first t-second) do
        say(ctx, ref, [{:user, ref}])
        assert run(ctx, "document_write", %{path: path, from: turn(ctx, ref)}) =~ "Copied from"
      end

      commit = write!(ctx, path, "rewritten")
      :ok = Kumbukumbu.tag_domain(ctx.lily.id, ctx.key, "t-first", nil, "garden", ctx.andrew)
      :ok = Kumbukumbu.tag_domain(ctx.lily.id, ctx.key, "t-second", nil, nil, ctx.andrew)
      assert {:ok, _} = Seshat.move(ctx.lily.id, path, moved, ctx.lily.actor)

      assert run(ctx, "document_classify", %{path: moved}) =~
               "is a copy of #{turn(ctx, "t-first")}"

      write!(ctx, path, "new document")
      refute run(ctx, "document_classify", %{path: path}) =~ "Not done"
      assert [] = Seshat.copy_sources(ctx.lily.id, path, nil)
      assert [_, _] = Seshat.copy_sources(ctx.lily.id, path, commit)

      assert run(ctx, "document_publish", %{path: path, commit: commit}) =~
               "is a copy of #{turn(ctx, "t-first")}"
    end

    # Example 49.
    test "a source tagged narrower after the copy stops its promotion by check (2)", ctx do
      say(ctx, "t-c", [{:user, "the weather"}])
      run(ctx, "document_write", %{path: "design/c.md", from: turn(ctx, "t-c")})
      :ok = Kumbukumbu.tag_domain(ctx.lily.id, ctx.key, "t-c", nil, "garden", ctx.andrew)

      answer = run(ctx, "household_promote", %{path: "design/c.md"})
      assert answer =~ "is a copy of #{turn(ctx, "t-c")}, whose labels now are garden"
      assert answer =~ "household promote withheld:"
    end

    # Example 41.
    test "a source that no longer renders as copied stops its promotion by check (3)", ctx do
      say(ctx, "t-d", [{:user, "the weather"}, {:assistant, "fine"}])
      run(ctx, "document_write", %{path: "design/d.md", from: turn(ctx, "t-d")})
      before = file(ctx, "design/d.md")

      # The stored record changes under the copy (a fixture redacts a field).
      Oneiroi.Scope.resident(ctx.lily.id, fn ->
        Oneiroi.Repo.update_all(
          from(m in Oneiroi.Kumbukumbu.ConversationStore.Message, where: m.turn_ref == "t-d"),
          set: [content: "redacted"]
        )
      end)

      answer = run(ctx, "household_promote", %{path: "design/d.md"})
      assert answer =~ "#{turn(ctx, "t-d")} no longer renders as it did when copied (sha256:"
      assert answer =~ "household promote withheld:"
      assert file(ctx, "design/d.md") == before
    end
  end

  defp refusal({:ok, _normalized}), do: :passed
  defp refusal({:refused, words}), do: {:refused, words}
  defp refusal(other), do: {:refused, inspect(other)}
end
