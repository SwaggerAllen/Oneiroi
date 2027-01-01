defmodule OneiroiWeb.CitationPickerFollowRoutesTest do
  @moduledoc """
  The answers the citation picker (client#46 to client#51) reads, each
  through the real route it calls, as her witness: the follow of a
  resident document pinned and unpinned (195.8: a document's follow opens
  its commit, and gives its words only when \`pinned=true\`), a bookmark, a
  letter, a transcript turn and the house's task, step and question
  targets; a document's versions; the house's thread read and search;
  her search, a noun's hits in it and the reach read's hold of a noun's
  path; a classified thread's reply hits; the queue overview and a
  question's read.
  Each test pins the fields the client reads, so the picker's mocks can
  be held to them.

  With \`CAPTURE_PICKER_ANSWERS\` set to a directory, each answer is also
  written there as JSON, to correct the client's mocks by; unset, the
  tests write nothing.
  """
  # Sync: the queue's process manager is one process for the whole node.
  use OneiroiWeb.ConnCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Queue.Pulls.Fake
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Citations.AtWrite
  alias Oneiroi.Seshat.Citations.MigrationMark
  alias Oneiroi.Seshat.Citations.RebuildMark
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos.Local
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Store.Queue, as: S

  import Ecto.Query, only: [from: 2]

  setup do
    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)
    :ok = Gaia.store_key(account.id, "sk-or-test", andrew)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    house = "rook-#{System.unique_integer([:positive])}"
    {:ok, _} = Seshat.household_name(andrew, house)

    slug = "lily-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Lily", slug, account.id, andrew)
    Fixtures.agreed!(id, account.id)
    {:ok, chat} = Kumbukumbu.main_session(id, account.id, andrew)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(account.id))
      File.rm_rf!(SimaQian.Backup.dir(id))
    end)

    {:ok,
     conn: login(account),
     account: account,
     andrew: andrew,
     house: house,
     h: Gaia.household_id(account.id),
     id: id,
     slug: slug,
     chat: chat,
     lily: Actor.new(:resident, id),
     brain: Actor.new(:resident, id, "fake/model")}
  end

  # The capture, kept behind its variable: unset, nothing is written.
  defp captured(body, name) do
    case System.get_env("CAPTURE_PICKER_ANSWERS") do
      dir when is_binary(dir) and dir != "" ->
        File.mkdir_p!(dir)
        File.write!(Path.join(dir, "#{name}.json"), Jason.encode!(body, pretty: true))

      _unset ->
        :ok
    end

    body
  end

  defp follow(ctx, citation, extra \\ %{}, name) do
    ctx.conn
    |> get("/v1/residents/#{ctx.id}/library/follow", Map.put(extra, :citation, citation))
    |> json_response(200)
    |> captured(name)
  end

  defp versions(ctx, path, name) do
    ctx.conn
    |> get("/v1/residents/#{ctx.id}/library/versions/#{path}")
    |> json_response(200)
    |> captured(name)
  end

  # These are the client's copy builder's strings. Bind just the names,
  # ids and commits minted by this run. The grammar is not used to
  # construct the expected fields or to generate any of the strings.
  @copies Path.expand("../fixtures/ref/copy.json", __DIR__)
  @server "home.example"

  test "Copy citation 8 — Round trip, on valid fixtures", ctx do
    configure(%{{:apsu, :server_name} => @server})
    copies = @copies |> File.read!() |> Jason.decode!()

    {:ok, %{path: thread}} =
      Seshat.household_post(ctx.andrew, %{"title" => "References", "content" => "Read these."})

    binds =
      house_targets(ctx, thread) ++
        record_targets(ctx) ++ outside_targets(ctx) ++ workspace_target(ctx)

    code_targets()

    :ok = RebuildMark.put(:platform, %{"scopes" => 0})
    :ok = MigrationMark.put({"platform", "all"}, "migrated", [])
    assert AtWrite.enforced?()

    strings =
      Enum.map(copies, fn copy ->
        Enum.reduce(binds, copy, fn {key, value}, result -> String.replace(result, key, value) end)
      end)

    paste(ctx, thread, strings)
    configure(%{{:apsu, :server_name} => nil})
    paste(ctx, thread, [Enum.find(copies, &String.contains?(&1, ":pr/"))])
  end

  defp paste(ctx, thread, strings) do
    text = Enum.join(strings, "\n")

    assert {:ok, %{rewrites: []}} =
             Seshat.household_reply(ctx.andrew, thread, %{"content" => text})

    assert {:ok, %{replies: replies}} = Seshat.household_read(ctx.andrew, thread)
    stored = String.trim(List.last(replies).body)
    assert stored == text

    for string <- String.split(stored, "\n") do
      [name, target] = String.split(string, ":")
      [scope, server] = pair(name)
      [path, pin] = pair(target)
      [kind, ref] = String.split(path, "/", parts: 2)

      assert [
               %{
                 target: ^string,
                 scope: ^scope,
                 server: ^server,
                 kind: ^kind,
                 ref: ^ref,
                 pin: ^pin,
                 malformed: nil,
                 count: 1
               }
             ] = Seshat.citation_extract(string)

      assert {:ok, %{opens: %{scope: ^scope} = opens, content: content}} =
               Seshat.follow(ctx.andrew, string, pinned: true)

      if pin, do: assert(opens.commit == pin)
      assert_target(kind, ref, opens, content)
    end
  end

  defp pair(text) do
    case String.split(text, "@") do
      [value] -> [value, nil]
      parts -> parts
    end
  end

  defp assert_target("doc", ref, opens, _),
    do: assert(opens.path in [ref, "external/doc/" <> ref])

  defp assert_target("design", ref, opens, _), do: assert(opens.path == "design/" <> ref)
  defp assert_target("web", ref, opens, _), do: assert(opens.key == ref)
  defp assert_target("step", ref, opens, _), do: assert(opens.act == ref)
  defp assert_target("question", ref, opens, _), do: assert(opens.question == ref)
  defp assert_target("noun", ref, opens, _), do: assert(opens.ref == "noun/" <> ref)

  defp assert_target("thread", ref, opens, _) do
    assert String.trim_trailing(opens.path <> "/" <> to_string(opens[:reply]), "/") ==
             "threads/" <> ref
  end

  defp assert_target("transcript", ref, opens, _),
    do: assert(opens.session <> "/" <> opens.turn == ref)

  defp assert_target(kind, ref, _, content)
       when kind in ~w(alias observation statement candidate),
       do: assert(Enum.any?(Jason.decode!(content)["history"], &(&1["id"] == kind <> "/" <> ref)))

  defp assert_target("decision", ref, opens, _) do
    assert String.replace_suffix(opens.path, ".md", "") <> "/" <> to_string(opens.number) ==
             ref
  end

  defp assert_target("section", "design/oneiroi-spec/9", _, content),
    do: assert(content =~ "## 9")

  defp assert_target(kind, ref, opens, _) when kind in ~w(task letter),
    do: assert(to_string(opens.number) == ref)

  defp assert_target(kind, ref, opens, _) when kind in ~w(pr bookmark),
    do: assert(opens.ref == ref)

  defp house_targets(ctx, "threads/" <> thread) do
    :ok = Gaia.name_witness(ctx.account.id, "Andrew", ctx.andrew)
    path = "human/andrew/plan.md"

    {:ok, _} =
      Seshat.household_post(ctx.andrew, %{
        "kind" => "human",
        "path" => path,
        "content" => "First."
      })

    {:ok, old} = SimaQian.repo_head({:household, ctx.h})
    {:ok, _} = Seshat.household_edit(ctx.andrew, path, %{"content" => "Second."})
    {:ok, current} = SimaQian.repo_head({:household, ctx.h})
    {:ok, _} = Seshat.household_reply(ctx.andrew, "threads/" <> thread, %{"content" => "Ready."})
    {:ok, reply} = SimaQian.repo_head({:household, ctx.h})
    n = open_task(ctx, "Read", [[step(ctx, "Draft")]])
    q = question(ctx, n, "#{n}.1", "Proceed?")

    [
      {"house/strut@", "house/#{ctx.house}@"},
      {"shared/lily/design/ui-spike-04-promote.md", path},
      {"@3c1ff9fae876", "@" <> current},
      {"@9f31c2a", "@" <> old},
      {"task/196", "task/#{n}"},
      {"step/196.3", "step/#{n}.1"},
      {"question/193.1/q2", "question/#{q}"},
      {"2026-12-13-some-ui-changes-that-i-ve-been-mulling/4", thread <> "/1"},
      {"@45f732b", "@" <> reply}
    ]
  end

  defp record_targets(ctx) do
    {:ok, _} = Seshat.write(ctx.id, "design/ui-spike-07-composer.md", "Composer", ctx.lily)
    {:ok, sha} = SimaQian.repo_head({:resident, ctx.id})
    quote = "The lantern needs funding."
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.chat, "t1", nil, nil, ctx.andrew)

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.chat,
        "t1",
        Clock.now(),
        [
          %{role: :user, content: quote, sent_at: Clock.now(), actor: ctx.andrew},
          %{role: :assistant, content: "Yes.", sent_at: Clock.now(), actor: ctx.brain}
        ],
        ctx.brain
      )

    {:ok, b} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: ctx.chat, anchor_ref: "t1", line: "Lantern", summary: nil},
        ctx.brain
      )

    {:ok, %{number: l}} =
      Kumbukumbu.send_letter(ctx.id, nil, %{to: "Oneiroi chat", text: "Ready."}, ctx.andrew)

    source = "transcript/#{ctx.chat}/t1"

    {:ok, [create, observation, candidate]} =
      Seshat.noun_write(
        ctx.id,
        %{
          "op" => "create",
          "kind" => "goal",
          "text" => "Lantern",
          "source" => source,
          "quote" => quote
        },
        ctx.brain
      )

    noun = create["noun"]

    {:ok, [other]} =
      Seshat.noun_write(
        ctx.id,
        %{"op" => "alias", "noun" => noun, "text" => "Lamp", "source" => source},
        ctx.brain
      )

    {:ok, [_, statement]} =
      Seshat.noun_write(
        ctx.id,
        %{"op" => "confirm", "noun" => noun, "part" => candidate["id"]},
        ctx.andrew
      )

    [
      {"lily@", ctx.slug <> "@"},
      {"@6488a9c", "@" <> sha},
      {"transcript/main/t1", source},
      {"bookmark/42", "bookmark/#{b}"},
      {"letter/3114", "letter/#{l}"},
      {"noun/lantern", noun},
      {"alias/lamp", other["id"]},
      {"observation/light", observation["id"]},
      {"candidate/quote", candidate["id"]},
      {"statement/plan", statement["id"]}
    ]
  end

  defp outside_targets(ctx) do
    for {sample, url, commit} <- [
          {"a1b2c3d", "https://github.com/SwaggerAllen/Oneiroi/blob/main/systems/apsu.md",
           String.duplicate("a", 40)},
          {"d2c3b4a", "https://example.org/kept", nil}
        ] do
      {:ok, n, _} = Seshat.commission_external(ctx.id, nil, url, ctx.lily)

      {:ok, _} =
        Seshat.external_fetched(
          ctx.id,
          n,
          %{title: "Kept", text: "Outside.", commit: commit},
          Actor.new(:hands, "reader")
        )

      {:ok, sha} = SimaQian.repo_head({:resident, ctx.id})
      {"@" <> sample, "@" <> sha}
    end
  end

  defp workspace_target(ctx) do
    {:ok, ws} =
      Gaia.open_workspace(
        %{
          kind: "succession",
          household_id: ctx.h,
          resident_id: ctx.id,
          episode: 7,
          dry_run: false
        },
        "opened",
        Actor.platform()
      )

    on_exit(fn -> File.rm_rf!(Local.dir({:workspace, ws})) end)
    :ok = Gaia.admit(ws, {:witness, ctx.account.id}, "judge", Actor.platform())
    :ok = Seshat.succession_step_open(ws, "pool")
    {:ok, sha} = SimaQian.repo_head({:workspace, ws})
    [{"succession/lily-7", "succession/#{ctx.slug}-7"}, {"@f1a2b3c", "@" <> sha}]
  end

  defp code_targets do
    Fake.clear()
    on_exit(&Fake.clear/0)
    Fake.serve("39597c9")

    for at <- [nil, "39597c9"] do
      Fake.content(at, "systems/apsu.md", "# Apsu\n\n- **#64 Code.** Rule.\n")
      Fake.content(at, "systems/kumbukumbu/memory.md", "# Memory\n\n- **#3 Memory.** Rule.\n")
      Fake.content(at, "design/oneiroi-spec.md", "# The spec\n\n## 9 A section\n\nWords.\n")
    end
  end

  # ---- her document: the pinned follow and the unpinned ----

  test "a document followed at its commit opens with its words only when pinned=true",
       ctx do
    words = "# Rivers\n\nThe river runs.\n"
    {:ok, _} = Seshat.write(ctx.id, "design/rivers.md", words, ctx.lily)

    assert %{"path" => "design/rivers.md", "current" => current, "versions" => [v]} =
             versions(ctx, "design/rivers.md", "versions")

    assert %{"current" => true, "commit" => commit, "version" => ^current} = v
    assert commit =~ ~r/^[0-9a-f]{40}$/

    cite = "#{ctx.slug}:design/rivers.md@#{commit}"

    assert %{
             "citation" => ^cite,
             "resolved" => true,
             "content" => ^words,
             "opens" => %{"commit" => opened, "path" => "design/rivers.md", "scope" => scope},
             "notices" => [],
             "reason" => nil,
             "words" => nil
           } = follow(ctx, cite, %{pinned: "true"}, "follow_document_pinned")

    assert scope == ctx.slug
    assert String.starts_with?(commit, opened)

    assert %{
             "citation" => ^cite,
             "resolved" => true,
             "content" => nil,
             "opens" => %{"commit" => current_commit, "path" => "design/rivers.md"},
             "notices" => [],
             "reason" => nil,
             "words" => nil
           } = follow(ctx, cite, "follow_document_unpinned")

    assert {:ok, ^commit} = SimaQian.repo_resolve({:resident, ctx.id}, current_commit)
  end

  # ---- her records ----

  test "Copy citation 27 — A follow names its commit (server)", ctx do
    url = "https://github.com/SwaggerAllen/Oneiroi/blob/main/systems/apsu.md"
    {:ok, n, _} = Seshat.commission_external(ctx.id, nil, url, ctx.lily)
    upstream = String.duplicate("a", 40)

    {:ok, path} =
      Seshat.external_fetched(
        ctx.id,
        n,
        %{text: "# Apsu", title: "Apsu", commit: upstream},
        Actor.new(:hands, "reader")
      )

    {:ok, copy} = SimaQian.repo_head({:resident, ctx.id})
    {:ok, _} = Seshat.write(ctx.id, "design/river.md", "River", ctx.lily)
    {:ok, document} = SimaQian.repo_head({:resident, ctx.id})
    assert copy != upstream and copy != document

    assert %{"opens" => %{"commit" => copy_pin, "path" => ^path}} =
             follow(
               ctx,
               "#{ctx.slug}:doc/github/SwaggerAllen/Oneiroi/systems/apsu.md",
               "follow_outside"
             )

    assert %{"opens" => %{"commit" => document_pin}} =
             follow(ctx, "#{ctx.slug}:design/river.md", "follow_current")

    assert {:ok, ^copy} = SimaQian.repo_resolve({:resident, ctx.id}, copy_pin)
    assert {:ok, ^document} = SimaQian.repo_resolve({:resident, ctx.id}, document_pin)

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.chat,
        "t1",
        Clock.now(),
        [
          %{
            role: :assistant,
            content: "We spoke of rivers.",
            sent_at: Clock.now(),
            actor: ctx.brain
          }
        ],
        ctx.brain
      )

    {:ok, n} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: ctx.chat, anchor_ref: "t1", line: "the river", summary: "rivers talk"},
        ctx.brain
      )

    # Its label is its line; it opens the bookmark by number, and gives no words.
    assert %{
             "resolved" => true,
             "label" => "the river",
             "content" => nil,
             "notices" => [],
             "opens" => %{"kind" => "bookmark", "ref" => ref, "scope" => scope, "commit" => nil}
           } = follow(ctx, "#{ctx.slug}:bookmark/#{n}", "follow_bookmark")

    assert ref == to_string(n) and scope == ctx.slug
  end

  test "a letter's follow: its head line, then its words", ctx do
    {:ok, %{number: n}} =
      Kumbukumbu.send_letter(
        ctx.id,
        nil,
        %{to: "Oneiroi chat", text: "Dear Andrew,\nthe river."},
        ctx.andrew
      )

    assert %{"resolved" => true, "label" => label, "content" => content} =
             follow(ctx, "#{ctx.slug}:letter/#{n}", "follow_letter")

    assert label =~
             ~r/^letter ##{n} \(#{ctx.slug}\) from \S.*, to Oneiroi chat, \d{4}-\d{2}-\d{2} \d{2}:\d{2} UTC$/

    assert [head, rest] = String.split(content, "\n", parts: 2)
    assert head =~ ~r/^##{n} from .*, to Oneiroi chat, \d{4}-\d{2}-\d{2} \d{2}:\d{2} UTC:$/
    assert rest == "Dear Andrew,\nthe river."
  end

  test "a transcript turn's follow", ctx do
    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.chat,
        "t4",
        Clock.now(),
        [
          %{
            role: :assistant,
            content: "The kestrel hovered.",
            sent_at: Clock.now(),
            actor: ctx.brain
          }
        ],
        ctx.brain
      )

    # Its label names the session and turn; it gives no words.
    assert %{
             "resolved" => true,
             "label" => label,
             "content" => nil,
             "notices" => [],
             "opens" => %{"kind" => "transcript", "session" => session, "turn" => "t4"}
           } = follow(ctx, "#{ctx.slug}:transcript/#{ctx.chat}/t4", "follow_transcript")

    assert session == ctx.chat
    assert label == "session main #{ctx.chat}, turn t4"
  end

  # ---- her search and the reach read ----

  test "her search: a document, a bookmark, a letter and a transcript, in the shape the picker reads",
       ctx do
    {:ok, _} = Seshat.write(ctx.id, "design/heron.md", "# Heron\n\nThe heron fished.", ctx.lily)

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.chat,
        "t1",
        Clock.now(),
        [
          %{
            role: :assistant,
            content: "Did you see the heron?",
            sent_at: Clock.now(),
            actor: ctx.brain
          }
        ],
        ctx.brain
      )

    {:ok, _} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: ctx.chat, anchor_ref: "t1", line: "the heron", summary: nil},
        ctx.brain
      )

    {:ok, _} =
      Kumbukumbu.send_letter(
        ctx.id,
        nil,
        %{to: "house", text: "The heron at the weir."},
        ctx.andrew
      )

    search = fn scope, name ->
      ctx.conn
      |> get("/v1/residents/#{ctx.id}/search", %{q: "heron", scope: scope})
      |> json_response(200)
      |> captured(name)
    end

    everything = search.("everything", "search_everything")
    letters = search.("letters", "search_letters")
    results = everything["results"] ++ letters["results"]

    # A letter is found only in "letters", so the picker asks it beside "everything".
    assert ~w(document bookmark transcript) == Enum.map(everything["results"], & &1["type"])
    assert [%{"type" => "letter", "title" => "#1 · witness → house"}] = letters["results"]

    for type <- ~w(document bookmark letter transcript) do
      assert Enum.any?(results, &(&1["type"] == type)), type
    end

    for r <- results do
      assert Enum.sort(Map.keys(r) -- ["domain"]) == ~w(at ref score snippet title type)
    end

    assert %{"ref" => %{"path" => "design/heron.md"}} =
             Enum.find(results, &(&1["type"] == "document"))

    assert %{"ref" => %{"number" => _}} = Enum.find(results, &(&1["type"] == "bookmark"))
    assert %{"ref" => %{"number" => _}} = Enum.find(results, &(&1["type"] == "letter"))

    assert %{"ref" => %{"session_key" => key, "turn_ref" => "t1"}} =
             Enum.find(results, &(&1["type"] == "transcript"))

    assert key == ctx.chat
  end

  # 195.10: her search answers a noun as a document hit at the noun's path,
  # one per matching name or observation, and the reach read holds that
  # path, which is no file. The picker leaves both out (client#48).
  test "her search answers a noun as document hits at its path; the reach read holds it", ctx do
    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.chat, "t1", nil, nil, ctx.andrew)

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.chat,
        "t1",
        Clock.now(),
        [
          %{role: :assistant, content: "The heron again.", sent_at: Clock.now(), actor: ctx.brain}
        ],
        ctx.brain
      )

    source = "transcript/#{ctx.chat}/t1"

    {:ok, [%{"noun" => noun} | _]} =
      Seshat.noun_write(
        ctx.id,
        %{"op" => "create", "text" => "Heron", "kind" => "person", "source" => source},
        ctx.brain
      )

    {:ok, _} =
      Seshat.noun_write(
        ctx.id,
        %{
          "op" => "observe",
          "text" => "The heron fished at dawn",
          "noun" => noun,
          "source" => source
        },
        ctx.brain
      )

    {:ok, _} = Seshat.write(ctx.id, "design/heron.md", "# Heron\n\nThe heron fished.", ctx.lily)
    "noun/" <> _ = noun

    for scope <- ~w(everything records) do
      %{"results" => results} =
        ctx.conn
        |> get("/v1/residents/#{ctx.id}/search", %{q: "heron", scope: scope})
        |> json_response(200)
        |> captured("search_nouns_#{scope}")

      nouns = Enum.filter(results, &(&1["ref"]["path"] == noun))
      assert [_, _] = nouns, scope

      for n <- nouns do
        assert %{"type" => "document", "title" => "Heron", "at" => at, "score" => nil} = n
        assert is_binary(at)
        assert Enum.sort(Map.keys(n)) == ~w(at ref score snippet title type)
      end

      assert Enum.any?(results, &(&1["ref"]["path"] == "design/heron.md")), scope
    end

    assert %{"documents" => [%{"path" => ^noun, "reach" => "held", "commit" => nil}]} =
             ctx.conn
             |> post("/v1/residents/#{ctx.id}/household/reach", %{paths: [noun]})
             |> json_response(200)
  end

  test "the reach read", ctx do
    {:ok, _} = Seshat.write(ctx.id, "design/week.md", "Words.\n", ctx.lily)
    {:ok, _} = Seshat.classify(ctx.id, "design/week.md", nil, nil, "common", ctx.lily)

    assert %{"documents" => [%{"path" => "design/week.md", "reach" => _, "commit" => _}, held]} =
             ctx.conn
             |> post("/v1/residents/#{ctx.id}/household/reach", %{
               paths: ["design/week.md", "design/none.md"]
             })
             |> json_response(200)
             |> captured("household_reach")

    assert held == %{"path" => "design/none.md", "reach" => "held", "commit" => nil}
  end

  test "Copy citation 25 — The boundary (server)", ctx do
    configure(%{{:apsu, :server_name} => @server})

    {:ok, %{path: path}} =
      Seshat.household_post(ctx.andrew, %{"title" => "Meet", "content" => "Shall we?"})

    read = fn at ->
      ctx.conn |> get("/v1/household/read", Map.put(at, :path, path)) |> json_response(200)
    end

    assert %{"commit" => a, "path" => "threads/" <> id} = read.(%{})
    target = "house/#{ctx.house}@#{@server}:thread/#{id}"
    {:ok, _} = Seshat.household_reply(ctx.andrew, path, %{"content" => "After lunch."})
    assert %{"commit" => b, "replies" => [_]} = read.(%{})
    assert a != b
    assert %{"commit" => ^a, "replies" => []} = read.(%{at: a})

    assert %{"opens" => %{"commit" => ^b}} =
             follow(ctx, target, "thread_current")

    assert %{"content" => content, "opens" => %{"commit" => ^a}} =
             follow(ctx, "#{target}@#{a}", %{pinned: "true"}, "thread_at_a")

    assert content =~ "Shall we?"
    refute content =~ "After lunch."
  end

  # ---- the house: a thread with replies and its search ----

  test "the house's read of a thread with replies, and its search hits", ctx do
    {:ok, plans} =
      Seshat.household_post(ctx.andrew, %{
        "title" => "Plans",
        "content" => "The heron walk is Sunday."
      })

    {:ok, _} =
      Seshat.household_reply(ctx.andrew, plans.path, %{"content" => "Bring the long lens."})

    {:ok, _} = Seshat.household_reply(ctx.andrew, plans.path, %{"content" => "Yes.\nAnd tea."})

    assert %{
             "path" => path,
             "title" => "Plans",
             "commit" => commit,
             "cited_as" => cited_as,
             "replies" => [first, second]
           } =
             ctx.conn
             |> get("/v1/household/read", %{path: plans.path})
             |> json_response(200)
             |> captured("household_read_thread")

    assert path == plans.path
    assert commit =~ ~r/^[0-9a-f]{40}$/
    "threads/" <> id = path
    assert cited_as == "house/#{ctx.house}:thread/#{id}@#{String.slice(commit, 0, 12)}"

    for {r, n} <- [{first, "1"}, {second, "2"}] do
      assert %{"path" => _, "body" => _, "meta" => %{"reply" => ^n, "by" => _}} = r
    end

    assert %{"results" => [hit | _]} =
             ctx.conn
             |> get("/v1/household/search", %{q: "heron", scope: "everything"})
             |> json_response(200)
             |> captured("household_search")

    assert %{"type" => "thread", "path" => ^path, "title" => "Plans", "snippet" => _} = hit

    # 195.10: a classified thread's matching replies are hits of their own on
    # the thread's path, typed a thread; their kind, unit and citation name
    # the reply (the picker lists each as the reply, keyed by its unit).
    {:ok, walk} =
      Seshat.household_post(ctx.andrew, %{
        "title" => "Walk",
        "content" => "The egret walk.",
        "domains" => ["common-room"]
      })

    for words <- ["Bring the egret lens.", "Egret tea."] do
      {:ok, _} =
        Seshat.household_reply(ctx.andrew, walk.path, %{
          "content" => words,
          "domains" => ["common-room"]
        })
    end

    %{"results" => egret} =
      ctx.conn
      |> get("/v1/household/search", %{q: "egret", scope: "everything"})
      |> json_response(200)
      |> captured("household_search_replies")

    "threads/" <> walk_id = walk.path
    unit = "thread/" <> walk_id

    assert [
             %{"type" => "thread", "kind" => "thread", "unit" => ^unit},
             %{
               "type" => "thread",
               "kind" => "reply",
               "unit" => u1,
               "citation" => c1,
               "author" => _
             },
             %{"type" => "thread", "kind" => "reply", "unit" => u2, "citation" => c2}
           ] = Enum.sort_by(egret, &{&1["kind"] != "thread", &1["unit"]})

    assert Enum.all?(
             egret,
             &(&1["path"] == walk.path and &1["title"] == "Walk" and is_binary(&1["at"]))
           )

    assert {u1, u2} == {unit <> "/1", unit <> "/2"}
    assert c1 =~ ~r"^house/#{ctx.house}:thread/#{walk_id}/1@[0-9a-f]{12}$"
    assert c2 =~ ~r"^house/#{ctx.house}:thread/#{walk_id}/2@[0-9a-f]{12}$"

    # 195.8/q3: an unclassified thread is one hit (legacy_thread/2), built
    # from the post that matched: when the word is only in a reply, that
    # one hit is the reply, on the thread's path.
    {:ok, dawn} =
      Seshat.household_post(ctx.andrew, %{"title" => "Dawn", "content" => "Up early."})

    {:ok, _} = Seshat.household_reply(ctx.andrew, dawn.path, %{"content" => "An osprey dove."})

    "threads/" <> dawn_id = dawn.path

    assert %{"results" => [only]} =
             ctx.conn
             |> get("/v1/household/search", %{q: "osprey", scope: "everything"})
             |> json_response(200)
             |> captured("household_search_legacy_reply")

    dawn_unit = "thread/#{dawn_id}/1"

    assert %{
             "type" => "thread",
             "kind" => "reply",
             "path" => path_d,
             "title" => "Dawn",
             "unit" => ^dawn_unit,
             "citation" => c_d
           } = only

    assert path_d == dawn.path
    assert c_d =~ ~r"^house/#{ctx.house}:thread/#{dawn_id}/1@[0-9a-f]{12}$"

    assert %{"results" => [charter]} =
             ctx.conn
             |> get("/v1/household/search", %{q: "share this house", scope: "charter"})
             |> json_response(200)
             |> captured("household_search_charter")

    assert %{"type" => "charter", "path" => "CONTRACT.md"} = charter
  end

  # ---- the house's queue, followed through her follow as the picker does ----

  defp open_task(ctx, title, layers) do
    case Sunna.queue_open_project(ctx.h, %{slug: "q", name: "Q"}, ctx.andrew) do
      :ok -> :ok
      {:error, %{kind: :sunna_queue_project_exists}} -> :ok
    end

    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: "t#{System.unique_integer([:positive])}",
          title: title,
          outcome: "followed",
          layers: layers
        },
        ctx.andrew
      )

    n
  end

  defp step(ctx, name), do: %{name: name, type: "draft", assignee: "resident:#{ctx.id}"}

  defp question(ctx, n, asks, decision) do
    {:ok, q} =
      Sunna.queue_add_question(
        ctx.h,
        n,
        %{asks: asks, answerer: "witness:#{ctx.account.id}", decision: decision, lean: "(a)"},
        ctx.lily
      )

    q
  end

  defp question_read(ctx, n, q, name) do
    ctx.conn
    |> get("/v1/household/queue/tasks/#{n}/questions/#{URI.encode_www_form(q)}")
    |> json_response(200)
    |> captured(name)
  end

  test "a task, a step and a question followed as the picker follows them, and the question's read",
       ctx do
    n = open_task(ctx, "The picker", [[step(ctx, "Draft"), step(ctx, "Side")]])
    q = question(ctx, n, "#{n}.2", "Which way?")
    house = "house/#{ctx.house}"

    assert %{"resolved" => true, "label" => task_label, "opens" => %{"number" => ^n}} =
             follow(ctx, "#{house}:task/#{n}", "follow_task")

    assert task_label == "task ##{n} The picker (#{house}), open"

    assert %{
             "resolved" => true,
             "label" => step_label,
             "content" => step_content,
             "opens" => %{"number" => ^n, "act" => act}
           } =
             follow(ctx, "#{house}:step/#{n}.1", "follow_step")

    assert act == "#{n}.1"
    # The task's title is in the step's words, never its label.
    assert step_label == "step #{n}.1 Draft of task ##{n} (#{house}), ready"

    assert String.starts_with?(step_content, "Step #{n}.1 Draft of task ##{n} The picker\n")

    assert %{
             "resolved" => true,
             "label" => q_label,
             "content" => q_content,
             "opens" => %{"number" => ^n, "question" => ^q}
           } = follow(ctx, "#{house}:question/#{q}", "follow_question")

    assert q_label == "question #{q} of task ##{n} (#{house}), open"
    assert q_content =~ "of task ##{n} The picker\n"

    assert %{
             "question" => %{
               "status" => "open",
               "decision" => "Which way?",
               "title" => "The picker"
             }
           } =
             question_read(ctx, n, q, "queue_question_open")
  end

  test "an old question alias follows respelled", ctx do
    n = open_task(ctx, "Fifty", [[step(ctx, "Draft"), step(ctx, "Side")]])
    q = question(ctx, n, "#{n}.2", "Which?")
    alias_id = "#{n}.9"

    Scope.platform(fn ->
      Repo.update_all(
        from(x in S.Question, where: x.household_id == ^ctx.h and x.citation == ^q),
        set: [alias: alias_id]
      )
    end)

    assert %{"resolved" => true, "label" => label, "opens" => %{"respell" => ^q, "number" => ^n}} =
             follow(ctx, "house/#{ctx.house}:step/#{alias_id}", "follow_question_alias")

    assert label =~ "old question alias #{alias_id}, question #{q}"
  end

  test "a withdrawn question follows with its notices, and its read says withdrawn", ctx do
    n = open_task(ctx, "Fifty", [[step(ctx, "Draft"), step(ctx, "Side")]])
    q = question(ctx, n, "#{n}.2", "Which?")
    :ok = Sunna.queue_withdraw_question(ctx.h, n, q, "Not needed.", ctx.lily)

    assert %{"resolved" => true, "notices" => notices, "label" => label} =
             follow(ctx, "house/#{ctx.house}:question/#{q}", "follow_question_withdrawn")

    # Withdrawn is said in its label and words, never as a notice.
    assert notices == []
    assert label == "question #{q} of task ##{n} (house/#{ctx.house}), withdrawn"

    assert %{"question" => %{"status" => "withdrawn"}} =
             question_read(ctx, n, q, "queue_question_withdrawn")
  end

  test "the queue overview lists a finished task beside an open one, and no archived task",
       ctx do
    open = open_task(ctx, "Still open", [[step(ctx, "Draft")]])
    done = open_task(ctx, "All done", [[step(ctx, "Draft")]])
    :ok = Sunna.queue_finish(ctx.h, done, "#{done}.1", %{}, ctx.lily)
    gone = open_task(ctx, "Old work", [[step(ctx, "Draft")]])
    :ok = Sunna.queue_archive(ctx.h, gone, "Done with it.", ctx.andrew)

    assert %{"tasks" => tasks} =
             ctx.conn |> get("/v1/household/queue") |> json_response(200) |> captured("queue")

    assert %{"title" => "Still open", "status" => "open"} =
             Enum.find(tasks, &(&1["number"] == open))

    assert %{"title" => "All done", "status" => "complete"} =
             Enum.find(tasks, &(&1["number"] == done))

    refute Enum.any?(tasks, &(&1["number"] == gone))

    # Its follow still resolves, saying it was archived.
    assert %{"resolved" => true, "notices" => [%{"reason" => "task_archived"}]} =
             follow(ctx, "house/#{ctx.house}:task/#{gone}", "follow_task_archived")
  end
end
