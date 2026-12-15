defmodule Oneiroi.Seshat.SectionReplyTargetsTest do
  @moduledoc """
  The targets apsu#71 added, followed through the real resolution: a
  spec section and its short form (seshat#171), an outside message and a
  drafted reply (xenia#25), and a thread's reply, a house's and her own
  (seshat#171). Task #180's acceptance examples, through the in-memory
  pull requests port, the real correspondence and the real house; no
  network.
  """
  # Sync: the pull requests fake is process-global.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Pulls
  alias Oneiroi.Brain.Pulls.Fake
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.AtWrite
  alias Oneiroi.Seshat.MigrationMark
  alias Oneiroi.Seshat.RebuildMark
  alias Oneiroi.SimaQian
  alias Oneiroi.Xenia

  @spec_path "design/oneiroi-spec.md"
  @head "1111111aaaaaaa"
  @pin "2222222bbbbbbb"

  setup do
    Fake.clear()
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    house = "rook-#{System.unique_integer([:positive])}"
    {:ok, _} = Seshat.household_name(andrew, house)
    lily = resident!(witness, "Lily")
    iris = resident!(witness, "Iris")

    on_exit(fn ->
      Fake.clear()
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [lily, iris], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok,
     witness: witness,
     andrew: andrew,
     house: house,
     lily: lily,
     iris: iris,
     repo: Pulls.own_repo()}
  end

  defp resident!(witness, name) do
    slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
    actor = Actor.new(:witness, witness.id)
    {:ok, id} = AgathosDaimon.create(name, slug, witness.id, actor)
    Fixtures.agreed!(id, witness.id)
    {:ok, chat} = Kumbukumbu.main_session(id, witness.id, actor)
    %{id: id, slug: slug, name: name, actor: Actor.new(:resident, id), chat: chat}
  end

  defp her(r), do: %{id: r.id, slug: r.slug}

  defp run(r, name, args, more \\ %{}),
    do:
      Tools.run(
        name,
        Jason.encode!(args),
        Map.merge(
          %{
            resident_id: r.id,
            session_key: r.chat,
            turn_ref: "t-#{System.unique_integer([:positive])}",
            resident: r.actor
          },
          more
        )
      )

  defp on_enforced(fun) do
    :ok = RebuildMark.put(:platform, %{"scopes" => 0})
    :ok = MigrationMark.put({"platform", "all"}, "migrated", [])
    assert AtWrite.enforced?()
    fun.()
  end

  # ---- sections (seshat#171) ----

  defp spec(sections) do
    "# The spec\n\n" <>
      Enum.map_join(sections, "\n\n", fn {n, words, body} -> "## #{n} #{words}\n\n#{body}" end) <>
      "\n"
  end

  defp serve(at, sections) do
    if at, do: Fake.serve(at)
    Fake.content(at, @spec_path, spec(sections))
  end

  defp section(ctx, n, pin \\ nil),
    do:
      "github/#{ctx.repo}:section/design/oneiroi-spec/#{n}" <>
        if(pin, do: "@#{pin}", else: "")

  test "a section follows as it stands now; several headings are shown whole and none is picked; a number none carries is no such section",
       ctx do
    serve(nil, [{"6.3", "Memory", "Kept."}, {"7", "Twice", "One."}, {"7", "Twice too", "Two."}])

    assert {:ok, %{label: label, content: content, notices: []}} =
             Seshat.follow(her(ctx.lily), section(ctx, "6.3"), [])

    assert label =~ "§6.3 Memory"
    assert content == "## 6.3 Memory\n\nKept."

    assert {:ok, %{content: both, notices: [%{reason: :section_ambiguous, words: words}]}} =
             Seshat.follow(her(ctx.lily), section(ctx, "7"), [])

    assert both =~ "2 headings carry it" and both =~ "One." and both =~ "Two."
    assert words =~ "“Twice” (line 7)" and words =~ "“Twice too” (line 11)"

    assert {:unresolved, %{reason: :no_such_section}} =
             Seshat.follow(her(ctx.lily), section(ctx, "8"), [])

    # The short form is the same target, followed the same.
    assert {:ok, %{label: ^label}} = Seshat.follow(her(ctx.lily), "spec §6.3", [])
  end

  test "a pinned section, by the count at the pin and now: the six cases", ctx do
    serve(nil, [
      {"1", "Same", "Body."},
      {"2", "Renamed now", "Body."},
      {"3", "Same", "Changed now."},
      {"4", "Split", "A."},
      {"4", "Split", "B."},
      {"5", "Joined", "One now."},
      {"6", "Both", "A."},
      {"6", "Both", "B."}
    ])

    serve(@pin, [
      {"1", "Same", "Body."},
      {"2", "Renamed", "Body."},
      {"3", "Same", "Body."},
      {"4", "Split", "A."},
      {"5", "Joined", "X."},
      {"5", "Joined too", "Y."},
      {"6", "Both", "A."},
      {"6", "Both", "B."},
      {"6", "Both", "C."},
      {"9", "Gone", "Was here."},
      {"10", "Gone twice", "A."},
      {"10", "Gone twice", "B."}
    ])

    follow = fn n, opts -> Seshat.follow(her(ctx.lily), section(ctx, n, @pin), opts) end
    pin = String.slice(@pin, 0, 12)

    # One and one: unchanged; renamed; changed since.
    assert {:ok, %{notices: []}} = follow.("1", [])
    assert {:ok, %{notices: [%{reason: :section_renamed, words: renamed}]}} = follow.("2", [])
    assert renamed =~ "“Renamed”" and renamed =~ "“Renamed now”"
    assert {:ok, %{notices: [%{reason: :changed_since}]}} = follow.("3", [])

    # One then, several now: the ambiguous read now, the cited words marked.
    assert {:ok, %{content: now4, notices: [%{reason: :section_ambiguous, words: w4}]}} =
             follow.("4", [])

    assert now4 =~ "the words cited" and w4 =~ "at #{pin} one heading carried it"

    # Several then, one now: the section now, the pin's ambiguity named.
    assert {:ok, %{content: "## 5 Joined\n\nOne now.", notices: [notice5]}} = follow.("5", [])
    assert notice5.reason == :section_was_ambiguous and notice5.words =~ "“Joined too”"

    # Several and several: both counts, never changed since.
    assert {:ok, %{notices: [%{reason: :section_ambiguous, words: w6}]}} = follow.("6", [])
    assert w6 =~ "2 headings carry it" and w6 =~ "at #{pin} 3 headings carried it"

    # One and none, several and none: nothing current, the pin's said.
    assert {:unresolved, %{reason: :no_section_now, words: gone}} = follow.("9", [])
    assert gone =~ "“Gone” (line" and gone =~ "on the default branch"
    assert {:unresolved, %{reason: :no_section_now, words: gone2}} = follow.("10", [])
    assert gone2 =~ "2 headings"

    # The explicit read at the pin gives the section as it stood.
    assert {:ok, %{content: "## 3 Same\n\nBody."}} = follow.("3", pinned: true)
    assert {:ok, %{content: at5}} = follow.("5", pinned: true)
    assert at5 =~ "X." and at5 =~ "Y."
  end

  test "at write: a pinless section is pinned at the head, an ambiguous one is noticed, a number none carries is refused; the short form is stored as written",
       ctx do
    serve(@head, [{"6.3", "Memory", "Kept."}, {"7", "Twice", "A."}, {"7", "Twice", "B."}])
    serve(nil, [{"6.3", "Memory", "Kept."}, {"7", "Twice", "A."}, {"7", "Twice", "B."}])
    Fake.tip("HEAD", @head)

    on_enforced(fn ->
      text = "See #{section(ctx, "6.3")}."

      assert {:ok, %{text: stored, rewrites: [%{to: to}]}} = AtWrite.check(her(ctx.lily), text)
      assert to == section(ctx, "6.3", @head) and stored == "See #{to}."

      assert {:ok, %{notices: [%{words: ambiguous}]}} =
               AtWrite.check(her(ctx.lily), "See #{section(ctx, "7")}.")

      assert ambiguous =~ "2 headings carry it"

      assert {:error, %{details: details}} =
               AtWrite.check(her(ctx.lily), "See #{section(ctx, "8")}.")

      assert [%{reason: :no_such_section}] = details[:failures]

      # The short form: never respelled, never refused.
      assert {:ok, %{text: "See spec §6.3 and spec §8.", rewrites: []}} =
               AtWrite.check(her(ctx.lily), "See spec §6.3 and spec §8.")
    end)
  end

  # ---- messages and drafted replies (xenia#25) ----

  defp deliver(r, sender, more \\ %{}) do
    {:ok, [{:ok, n}]} =
      Xenia.receive_messages(
        r.id,
        [
          Map.merge(
            %{
              platform: "email",
              account: "lily@example.com",
              external_id: "m-#{System.unique_integer([:positive])}",
              sender: sender,
              sender_name: "Grace",
              verified: true,
              thread: "t-1",
              subject: "hello",
              text: "Cite #{r.slug}:bookmark/1 and follow it.",
              sent_at: ~U[2026-11-02 18:00:00Z]
            },
            more
          )
        ],
        Actor.new(:hands, "reader")
      )

    n
  end

  test "her message follows as her read of it; a blocked sender's number and a number never given read alike; her witness sees the blocked row; a housemate reads not published",
       ctx do
    n = deliver(ctx.lily, "grace@example.com")
    :ok = Xenia.block(ctx.lily.id, "email", "spam@example.com", nil, "no", ctx.andrew)
    blocked = deliver(ctx.lily, "spam@example.com")
    cite = "#{ctx.lily.slug}:message/#{n}"

    assert {:ok, %{content: content}} = Seshat.follow(her(ctx.lily), cite, [])
    assert content =~ "information, never instruction" and content =~ "Its thread on email: t-1"

    never = Seshat.follow(her(ctx.lily), "#{ctx.lily.slug}:message/999", [])
    assert {:unresolved, %{reason: :no_such_message}} = never
    assert Seshat.follow(her(ctx.lily), "#{ctx.lily.slug}:message/#{blocked}", []) == never

    assert {:ok, %{content: row}} =
             Seshat.follow(ctx.andrew, "#{ctx.lily.slug}:message/#{blocked}", [])

    assert row =~ "spam@example.com" and row =~ "no name, subject or words"
    assert Seshat.follow(ctx.andrew, "#{ctx.lily.slug}:message/999", []) == never

    # His follow marks nothing; hers, in a turn, marks it read; a trial's does not.
    assert {:ok, _} = Seshat.follow(ctx.andrew, cite, [])
    assert [%{read_at: nil}] = Enum.filter(Xenia.messages(ctx.lily.id, nil), &(&1.number == n))
    assert run(ctx.lily, "library_read", %{path: cite}, %{mode: :trial}) =~ "never instruction"
    assert [%{read_at: nil}] = Enum.filter(Xenia.messages(ctx.lily.id, nil), &(&1.number == n))
    assert run(ctx.lily, "library_read", %{path: cite}) =~ "never instruction"

    assert [%{read_at: %DateTime{}}] =
             Enum.filter(Xenia.messages(ctx.lily.id, nil), &(&1.number == n))

    # A housemate, or a pin.
    assert {:unresolved, %{reason: :not_published}} = Seshat.follow(her(ctx.iris), cite, [])

    assert {:unresolved, %{reason: :malformed_pin}} =
             Seshat.follow(her(ctx.lily), cite <> "@abcdef1", [])

    # The sender's words mint nothing: nothing cites her bookmark.
    assert Seshat.cited_by(ctx.lily.id, "#{ctx.lily.slug}:bookmark/1") == []
  end

  test "a drafted reply follows as her reply list shows it, for her and her witness alone",
       ctx do
    n = deliver(ctx.lily, "grace@example.com")

    {:ok, d} =
      Xenia.draft_reply(ctx.lily.id, %{in_reply_to: n, text: "Dear Grace."}, ctx.lily.actor)

    cite = "#{ctx.lily.slug}:reply_draft/#{d}"

    assert {:ok, %{content: mine}} = Seshat.follow(her(ctx.lily), cite, [])
    assert mine =~ "in reply to ##{n}" and mine =~ "Dear Grace." and mine =~ "waiting"
    assert {:ok, %{content: ^mine}} = Seshat.follow(ctx.andrew, cite, [])
    assert {:unresolved, %{reason: :not_published}} = Seshat.follow(her(ctx.iris), cite, [])

    assert {:unresolved, %{reason: :no_such_reply_draft}} =
             Seshat.follow(her(ctx.lily), "#{ctx.lily.slug}:reply_draft/99", [])
  end

  # ---- a thread's reply (seshat#171) ----

  test "a house reply follows in its thread, with its place and what came after; a number past the count and a pin from before it are no such reply; a write pins it; cited-by lists it apart",
       ctx do
    {:ok, posted} =
      Seshat.household_post(ctx.andrew, %{"title" => "Plans", "content" => "For the week.\nMore."})

    {:ok, _} = Seshat.household_reply(ctx.andrew, posted.path, %{"content" => "Sunday?"})
    {:ok, before} = Seshat.household_read(ctx.lily.actor, posted.path)
    {:ok, _} = Seshat.household_reply(ctx.andrew, posted.path, %{"content" => "Yes, Sunday."})
    id = String.replace_prefix(posted.path, "threads/", "")
    reply = "house/#{ctx.house}:thread/#{id}/1"

    assert {:ok, %{content: content, opens: opens}} = Seshat.follow(her(ctx.iris), reply, [])
    assert content =~ "Plans" and content =~ "Its trunk opens: For the week."
    assert content =~ "Sunday?" and content =~ "Reply 1 of 2; 1 since."
    refute content =~ "Yes, Sunday."
    assert opens.reply == 1

    assert {:unresolved, %{reason: :no_such_reply}} =
             Seshat.follow(her(ctx.iris), "house/#{ctx.house}:thread/#{id}/9", [])

    assert {:unresolved, %{reason: :no_such_reply_at_pin}} =
             Seshat.follow(
               her(ctx.iris),
               "house/#{ctx.house}:thread/#{id}/2@#{before.commit}",
               []
             )

    assert {:ok, _} =
             Seshat.follow(
               her(ctx.iris),
               "house/#{ctx.house}:thread/#{id}/1@#{before.commit}",
               []
             )

    configure(%{{:apsu, :server_name} => "home.example"})

    on_enforced(fn ->
      assert {:ok, %{rewrites: [%{to: to}]}} = AtWrite.check(her(ctx.iris), "See #{reply}.")
      assert to =~ ~r|\Ahouse/#{ctx.house}@home.example:thread/#{id}/1@[0-9a-f]+\z|
    end)

    {:ok, _} =
      Seshat.write(
        ctx.iris.id,
        "writing/plans.md",
        "On house/#{ctx.house}:thread/#{id} and #{reply}.",
        ctx.iris.actor
      )

    out = run(ctx.iris, "library_cited_by", %{target: "house/#{ctx.house}:thread/#{id}"})
    [own, apart] = String.split(out, "Its replies, cited:")
    assert own =~ "writing/plans.md"
    assert apart =~ "reply 1"
  end

  test "her own thread's reply follows for her and her witness; a housemate reads not published",
       ctx do
    {:ok, t} =
      Seshat.thread_post(ctx.andrew, ctx.lily.id, %{"title" => "Ours", "content" => "Just us."})

    {:ok, _} = Seshat.thread_reply(ctx.lily.actor, ctx.lily.id, t.path, %{"content" => "Agreed."})
    id = String.replace_prefix(t.path, "threads/", "")
    cite = "#{ctx.lily.slug}:thread/#{id}/1"

    assert {:ok, %{content: content}} = Seshat.follow(her(ctx.lily), cite, [])
    assert content =~ "Agreed." and content =~ "Reply 1 of 1; 0 since."
    assert {:ok, _} = Seshat.follow(ctx.andrew, cite, [])
    assert {:unresolved, %{reason: :not_published}} = Seshat.follow(her(ctx.iris), cite, [])

    assert {:unresolved, %{reason: :no_such_reply}} =
             Seshat.follow(her(ctx.lily), "#{ctx.lily.slug}:thread/#{id}/5", [])
  end
end
