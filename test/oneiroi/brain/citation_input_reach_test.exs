defmodule Oneiroi.Brain.CitationInputReachTest do
  @moduledoc """
  Citations as tool input, where a read reaches some members and not
  others (seshat#177, #178, kumbukumbu#214, #215): a housemate's
  published draft, a succession workspace's roster, a sealed or private
  turn, a domain her witness is not declared in, a housemate's letter,
  a letter copy's publication and its labels in order, and the copy's
  cited-by. Each test names the acceptance example it holds
  (design/citation-as-tool-input.md, task #82). Opens a succession
  workspace, whose streams the event store keeps across tests, so not
  async.
  """
  use Oneiroi.DataCase, async: false

  import Ecto.Query

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.MemoryStream.Commands, as: MemoryCommands
  alias Oneiroi.Kumbukumbu.MemoryStream.Router, as: MemoryRouter
  alias Oneiroi.Nisaba.Provider.Fake, as: Model
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos
  alias Oneiroi.Sunna

  defmodule NextRender do
    @moduledoc false
    alias Oneiroi.Seshat.Citations.RecordRender

    def current("letter"), do: "letter/2"
    def runs?("letter/2"), do: true
    def runs?(version), do: RecordRender.runs?(version)
    def render("letter/2", letter), do: "Letter: " <> render("letter/1", letter)
    def render(version, letter), do: RecordRender.render(version, letter)
  end

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", andrew)
    Model.clear()

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "founding", [
        %{"setting" => "conversation", "value" => "round_robin"}
      ])

    house = "rook-#{System.unique_integer([:positive])}"
    {:ok, _} = Seshat.household_name(andrew, house)
    lily = resident!(witness, "Lily", ~w(recovery garden))
    scarlett = resident!(witness, "Scarlett", ~w(poetry))

    on_exit(fn ->
      Model.clear()
      File.rm_rf!(SimaQian.Household.dir(witness.id))

      for r <- [lily, scarlett] do
        File.rm_rf!(SimaQian.Backup.dir(r.id))

        case SimaQian.repository_dir(r.id) do
          {:ok, dir} -> File.rm_rf!(dir)
          _none -> :ok
        end
      end
    end)

    {:ok, witness: witness, andrew: andrew, house: house, lily: lily, scarlett: scarlett}
  end

  defp resident!(witness, name, domains) do
    slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
    actor = Actor.new(:witness, witness.id)
    {:ok, id} = AgathosDaimon.create(name, slug, witness.id, actor)
    Fixtures.agreed!(id, witness.id)
    Fixtures.declare_domains!(id, witness.id, domains)
    {:ok, chat} = Kumbukumbu.main_session(id, witness.id, actor)
    %{id: id, name: name, slug: slug, actor: Actor.new(:resident, id), chat: chat}
  end

  defp run(r, name, args, ref \\ "t-now", key \\ nil),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: r.id,
        session_key: key || r.chat,
        turn_ref: ref,
        resident: r.actor
      })

  defp write!(r, path, words) do
    {:ok, _} = Seshat.write(r.id, path, words, r.actor)
    head(r, path)
  end

  defp head(r, path) do
    {:ok, [%{commit: commit} | _]} = Repos.history({:resident, r.id}, path, 1)
    String.slice(commit, 0, 12)
  end

  defp file(r, path), do: Repos.text({:resident, r.id}, path)

  defp front(text) do
    [_, front | _] = String.split(text, "---\n", parts: 3)
    front
  end

  defp say(ctx, r, key, ref, words, opts \\ []) do
    at = ~U[2026-12-01 10:00:00Z]

    :ok =
      Kumbukumbu.capture(
        r.id,
        key,
        ref,
        at,
        [
          %{role: :user, content: "about #{words}", sent_at: at, actor: ctx.andrew},
          %{role: :assistant, content: words, sent_at: at, actor: r.actor}
        ],
        r.actor,
        opts
      )
  end

  defp turn(r, key, ref), do: "#{r.slug}:transcript/#{key}/#{ref}"

  defp copy!(r, path, cited) do
    answer = run(r, "document_write", %{path: path, from: cited})
    assert answer =~ "Copied from #{cited}", answer
    answer
  end

  # A letter between Lily and Scarlett, both copies, as the send stores
  # them, with labels as given (nil: none sent).
  defp letter_between!(ctx, text, labels, open) do
    {:ok, [%{number: hers}]} =
      store_letter(ctx.lily.id, %{
        from: "Oneiroi chat",
        from_session: ctx.lily.chat,
        to: "Scarlett",
        text: text,
        labels: labels,
        open: open,
        link: %{"direction" => "to", "resident_id" => ctx.scarlett.id, "resident" => "Scarlett"}
      })

    {:ok, [%{number: _theirs}]} =
      store_letter(ctx.scarlett.id, %{
        from: "Lily",
        from_session: nil,
        to: "Oneiroi chat",
        text: text,
        labels: labels,
        open: open,
        link: %{
          "direction" => "from",
          "resident_id" => ctx.lily.id,
          "resident" => "Lily",
          "number" => hers
        }
      })

    hers
  end

  defp store_letter(id, attrs),
    do:
      MemoryRouter.dispatch_sited(
        struct!(
          MemoryCommands.SendHouseLetter,
          Map.merge(
            %{
              actor: Actor.new(:resident, id),
              at: Clock.now(),
              id: id,
              to_session: nil,
              in_reply_to: nil,
              keepsake: nil,
              turn_ref: nil,
              quiet: false
            },
            attrs
          )
        )
      )

  defp letter(r, n), do: "#{r.slug}:letter/#{n}"

  describe "a housemate's draft and a succession's roster" do
    # Example 7.
    test "a housemate's published draft is copied at its published commit; an unpublished one is refused",
         ctx do
      s = ctx.scarlett
      write!(s, "design/q.md", "---\ntitle: Q\n---\n\nHer draft.\n")
      refute run(s, "document_classify", %{path: "design/q.md"}) =~ "Not done"
      published = head(s, "design/q.md")
      refute run(s, "document_publish", %{path: "design/q.md"}) =~ "Not done"

      cited = "#{s.slug}:design/q.md@#{published}"
      copy!(ctx.lily, "design/q.md", cited)
      assert front(file(ctx.lily, "design/q.md")) =~ "source: #{s.slug}:design/q.md@#{published}"
      assert file(ctx.lily, "design/q.md") =~ "Her draft."

      later = write!(s, "design/q.md", "---\ntitle: Q\n---\n\nA later draft, never published.\n")

      refused =
        run(ctx.lily, "document_write", %{
          path: "design/q2.md",
          from: "#{s.slug}:design/q.md@#{later}"
        })

      assert refused =~ "not published to you"
      assert refused =~ "nothing was written"
      assert file(ctx.lily, "design/q2.md") == nil
    end

    # Examples 8, 9 and 24.
    test "a succession's document reaches its roster, never the wider house; her file posts there against the roster",
         ctx do
      lily = ctx.lily
      ws = workspace!(ctx)

      commit = write!(lily, "design/y.md", "---\ntitle: Y\n---\n\nHer notes.\n")
      refute run(lily, "document_classify", %{path: "design/y.md"}) =~ "Not done"

      # Example 24: posted in the workspace, its source y at its commit.
      answer =
        run(lily, "household_post", %{
          space: "succession",
          kind: "design",
          path: "design/x.md",
          from: "#{lily.slug}:design/y.md"
        })

      assert answer =~ "Copied from #{lily.slug}:design/y.md@#{commit}", answer
      posted = Repos.text({:workspace, ws}, "design/x.md")
      assert posted =~ "\nsource: #{lily.slug}:design/y.md@#{commit}\n"
      assert posted =~ "Her notes."
      refute Map.has_key?(Tools.Runtime.spec("household_edit").params, :space)

      # Example 8: the house holds Scarlett, who is not on the roster.
      cited = "succession/#{lily.slug}-2:doc/design/x.md"
      refused = run(lily, "household_post", %{kind: "design", path: "design/w.md", from: cited})
      assert refused =~ "withheld: #{cited} is not readable by everyone in"
      assert refused =~ "Nothing was written."
      assert {:error, _} = Seshat.household_read(ctx.andrew, "design/w.md")

      # Example 9: into her own library, a roster member's, it narrows.
      copy!(lily, "design/w.md", cited)
    end
  end

  describe "turns her witness may not read (kumbukumbu#215)" do
    # Example 34.
    test "a turn sealed to a letter's parties is refused into her library", ctx do
      lily = ctx.lily
      say(ctx, lily, lily.chat, "t-sealed", "between us", sealed: ["resident:#{lily.id}"])
      cited = turn(lily, lily.chat, "t-sealed")

      answer = run(lily, "document_write", %{path: "writing/s.md", from: cited})
      assert answer =~ "withheld: #{cited} is not readable by everyone in your library"
      assert answer =~ "Nothing was written."
      assert file(lily, "writing/s.md") == nil
    end

    # Examples 42 and 44.
    test "a private unshared session is refused, her own read stands, and once shared it copies",
         ctx do
      lily = ctx.lily

      {:ok, key} =
        Kumbukumbu.open_session(lily.id, "free_time", "brain", [ctx.witness.id], ctx.andrew,
          private: true
        )

      say(ctx, lily, key, "t-free", "the lake at dusk")
      cited = turn(lily, key, "t-free")

      answer = run(lily, "document_write", %{path: "writing/f.md", from: cited})
      assert answer =~ "withheld: #{cited} is not readable by everyone in your library"
      refute answer =~ "private to her"
      assert file(lily, "writing/f.md") == nil
      assert run(lily, "transcript_read", %{session: key}) =~ "the lake at dusk"

      :ok = Kumbukumbu.share_session(lily.id, key, "for the copy", lily.actor)
      copy!(lily, "writing/f.md", cited)
      assert file(lily, "writing/f.md") =~ "the lake at dusk"
    end

    # Example 43.
    test "a session in a domain not declared for her witness is refused the same way", ctx do
      lily = ctx.lily
      say(ctx, lily, lily.chat, "t-biz", "the roses")
      :ok = Kumbukumbu.tag_domain(lily.id, lily.chat, "t-biz", nil, "garden", ctx.andrew)
      # A new agreement no longer declares garden.
      Fixtures.declare_domains!(lily.id, ctx.witness.id, ~w(recovery))
      cited = turn(lily, lily.chat, "t-biz")

      answer = run(lily, "document_write", %{path: "writing/b.md", from: cited})
      assert answer =~ "withheld: #{cited} is not readable by everyone in your library"
      assert file(lily, "writing/b.md") == nil
    end

    # Example 45.
    test "a copy whose source her witness can no longer read stays, and its widening is refused by check (3)",
         ctx do
      lily = ctx.lily
      say(ctx, lily, lily.chat, "t-c", "the weather")
      cited = turn(lily, lily.chat, "t-c")
      copy!(lily, "design/c.md", cited)
      refute run(lily, "document_classify", %{path: "design/c.md"}) =~ "Not done"
      before = file(lily, "design/c.md")

      # The session moves to garden, and a new agreement undeclares it:
      # the turn's own labels stay the common room, his read of it is gone.
      say(ctx, lily, lily.chat, "t-later", "the roses")
      :ok = Kumbukumbu.tag_domain(lily.id, lily.chat, "t-later", nil, "garden", ctx.andrew)
      Fixtures.declare_domains!(lily.id, ctx.witness.id, ~w(recovery))

      for tool <- ~w(household_promote document_publish) do
        answer = run(lily, tool, %{path: "design/c.md"})
        assert answer =~ "withheld: #{cited} is not readable by everyone in", answer
        assert answer =~ "#{String.replace(tool, "_", " ")} withheld:"
        refute answer =~ "private to her"
      end

      assert file(lily, "design/c.md") == before
      header = "---\n" <> front(before) <> "---\n\n"

      assert run(lily, "document_edit", %{path: "design/c.md", edits: [%{old: header, new: ""}]}) =~
               "Written"

      assert file(lily, "design/c.md") == String.replace_prefix(before, header, "")

      for tool <- ~w(household_promote document_publish) do
        assert run(lily, tool, %{path: "design/c.md"}) =~
                 "withheld: #{cited} is not readable by everyone in"
      end
    end
  end

  describe "letters (seshat#178, kumbukumbu#214)" do
    # Example 35.
    test "a housemate's letter is copied only where her witness reads it", ctx do
      for open <- [false, true] do
        run(ctx.scarlett, "letter_send", %{
          to: "Lily",
          text: "From Scarlett, open #{open}.",
          open: open
        })
      end

      mine = Kumbukumbu.letters(ctx.lily.id)
      sealed = Enum.find(mine, &(&1.text =~ "open false"))
      open = Enum.find(mine, &(&1.text =~ "open true"))

      refused =
        run(ctx.lily, "document_write", %{
          path: "writing/sealed.md",
          from: letter(ctx.lily, sealed.number)
        })

      assert refused =~
               "withheld: #{letter(ctx.lily, sealed.number)} is not readable by everyone in your library"

      refute refused =~ "sealed"
      assert file(ctx.lily, "writing/sealed.md") == nil

      copy!(ctx.lily, "writing/open.md", letter(ctx.lily, open.number))
      assert file(ctx.lily, "writing/open.md") =~ "From Scarlett, open true."
    end

    test "letter/1 still widens under letter/2 until the stored letter changes", ctx do
      lily = ctx.lily
      n = letter_between!(ctx, "For the house.", [%{"kind" => "common_room"}], true)
      cited = letter(lily, n)
      path = "writing/original.md"
      copy!(lily, path, cited)
      assert file(lily, path) =~ "source_render: letter/1"
      Process.put(Seshat.Citations.RecordRender, NextRender)
      copy!(lily, "writing/later.md", cited)
      assert file(lily, "writing/later.md") =~ "source_render: letter/2"
      published = run(lily, "document_publish", %{path: path})
      refute published =~ "Not done", published
      assert published =~ "Published", published

      Oneiroi.Scope.resident(lily.id, fn ->
        {1, _} =
          Oneiroi.Repo.update_all(
            from(l in Oneiroi.Kumbukumbu.MemoryStore.HouseLetter,
              where: l.resident_id == ^lily.id and l.number == ^n
            ),
            set: [text: "Changed."]
          )
      end)

      assert run(lily, "document_publish", %{path: path}) =~
               "document publish withheld: #{cited} no longer renders as it did when copied"
    end

    # Example 46.
    test "a letter copy is published where every member follows the letter, and refused by check (3) where one does not",
         ctx do
      lily = ctx.lily
      n = letter_between!(ctx, "To Scarlett, for the house.", [%{"kind" => "common_room"}], true)
      copy!(lily, "writing/to-scarlett.md", letter(lily, n))
      published = run(lily, "document_publish", %{path: "writing/to-scarlett.md"})
      refute published =~ "Not done", published
      refute published =~ "withheld", published

      # A letter between her conversations: no housemate follows it.
      assert run(lily, "letter_send", %{to: "house", text: "Between us."}) =~ "Sent letter"
      between = Enum.find(Kumbukumbu.letters(lily.id), &(&1.text == "Between us."))
      cited = letter(lily, between.number)
      copy!(lily, "writing/between.md", cited)
      refute run(lily, "document_classify", %{path: "writing/between.md"}) =~ "Not done"

      refused = run(lily, "document_publish", %{path: "writing/between.md"})
      assert refused =~ "withheld: #{cited} is not readable by everyone in", refused
      assert refused =~ "document publish withheld:"
      refute refused =~ "Scarlett"
    end

    # Example 47, with a letter.
    test "a letter's classification moves, and the copy's moves only by her act on it", ctx do
      lily = ctx.lily
      n = letter_between!(ctx, "The roses, for Scarlett.", [%{"kind" => "common_room"}], true)

      assert run(lily, "record_classify", %{kind: "letter", id: "#{n}", domain: "garden"}) =~
               "Classified letter #{n} as garden"

      copy!(lily, "design/l.md", letter(lily, n))
      {:ok, prov} = Seshat.file_provenance(lily.id, "design/l.md", nil)
      assert inspect(prov.ledger) =~ "garden"

      assert run(lily, "document_classify", %{path: "design/l.md"}) =~
               "is a copy of #{letter(lily, n)}, whose labels are garden"

      assert run(lily, "record_classify", %{kind: "letter", id: "#{n}", domain: "none"}) =~
               "as the common room"

      # The copy is still garden: its promotion refused by its domain (check 1).
      assert run(lily, "household_promote", %{path: "design/l.md"}) =~ "withheld by policy"

      refute run(lily, "document_classify", %{path: "design/l.md"}) =~ "Not done"
      promoted = run(lily, "household_promote", %{path: "design/l.md"})
      refute promoted =~ "Not done", promoted
    end

    # Example 48, with a letter.
    test "a letter with no labels makes an unclassified copy, refused until her act on it", ctx do
      lily = ctx.lily
      n = letter_between!(ctx, "Unlabelled, for Scarlett.", nil, true)
      copy!(lily, "design/u.md", letter(lily, n))

      assert run(lily, "household_promote", %{path: "design/u.md"}) =~ "unclassified"

      assert run(lily, "document_classify", %{path: "design/u.md"}) =~
               "is a copy of #{letter(lily, n)}, whose labels are"

      assert run(lily, "record_classify", %{kind: "letter", id: "#{n}", domain: "none"}) =~
               "as the common room"

      assert run(lily, "household_promote", %{path: "design/u.md"}) =~ "unclassified"

      refute run(lily, "document_classify", %{path: "design/u.md"}) =~ "Not done"
      promoted = run(lily, "household_promote", %{path: "design/u.md"})
      refute promoted =~ "Not done", promoted
    end
  end

  # Example 20.
  test "the copy's cited-by lists it through its source edge, the index run", ctx do
    lily = ctx.lily
    write!(lily, "design/y.md", "# Y\n\nThe words.\n")
    copy!(lily, "design/x.md", "#{lily.slug}:design/y.md")

    assert {:ok, _figures} = Seshat.index(lily.id, ctx.andrew)

    assert Enum.any?(
             Seshat.cited_by(lily.id, "#{lily.slug}:design/y.md"),
             &(&1.from_path == "design/x.md")
           )

    assert run(lily, "library_cited_by", %{target: "#{lily.slug}:design/y.md"}) =~ "design/x.md"
  end

  defp workspace!(ctx) do
    lily = ctx.lily
    h = Gaia.household_of(ctx.andrew)

    {:ok, ws} =
      Gaia.open_workspace(
        %{kind: "succession", household_id: h, resident_id: lily.id, episode: 2, dry_run: true},
        "the succession opened",
        Actor.platform()
      )

    :ok = Gaia.admit(ws, {:resident, lily.id}, "her own", Actor.platform())
    :ok = Gaia.admit(ws, {:witness, ctx.witness.id}, "her witness", Actor.platform())
    assert [_, _] = eventually(fn -> Sunna.queue_roster(ws) end, &(length(&1) == 2))
    on_exit(fn -> File.rm_rf!(Repos.Local.dir({:workspace, ws})) end)
    ws
  end
end
