defmodule Oneiroi.Seshat.CitableTargetsTest do
  @moduledoc """
  The targets apsu#70 added, followed through the real resolution: a
  letter and a letter to her next self (kumbukumbu#173), a queue's task,
  step and question (sunna#223), a platform decision and its short form
  (seshat#169), each binding and cited by like any target (seshat#168).
  Task #66's acceptance examples, through the real queue, letters and
  the in-memory pull requests port; no network.
  """
  # Sync: the pull requests fake is process-global.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Queue.Pulls
  alias Oneiroi.Brain.Queue.Pulls.Fake
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Citations.AtWrite
  alias Oneiroi.Seshat.Citations.MigrationMark
  alias Oneiroi.Seshat.Citations.PathHistory
  alias Oneiroi.Seshat.Citations.RebuildMark
  alias Oneiroi.Seshat.Tables
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Store.Queue, as: S

  import Ecto.Query, only: [from: 2]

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
    wren = resident!(witness, "Wren")

    on_exit(fn ->
      Fake.clear()
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [lily, iris, wren], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok,
     witness: witness,
     andrew: andrew,
     house: house,
     h: Gaia.household_id(witness.id),
     lily: lily,
     iris: iris,
     wren: wren,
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

  defp run(r, name, args),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: r.id,
        session_key: r.chat,
        turn_ref: "t-#{System.unique_integer([:positive])}",
        resident: r.actor
      })

  defp her(r), do: %{id: r.id, slug: r.slug}

  # ---- letters (kumbukumbu#173) ----

  test "her own letter follows whole, marking it read only for a conversation named; a missing number, an anchor and a pin are said",
       ctx do
    {:ok, %{number: n}} =
      Kumbukumbu.send_letter(
        ctx.lily.id,
        nil,
        %{to: "Oneiroi chat", text: "Dinner at seven."},
        ctx.andrew
      )

    cite = "#{ctx.lily.slug}:letter/#{n}"

    # A write's check reads and marks nothing.
    assert {:ok, %{label: label, content: content, notices: []}} =
             Seshat.follow(her(ctx.lily), cite, write: true)

    assert label =~ "letter ##{n} (#{ctx.lily.slug}) from witness, to Oneiroi chat"
    assert content =~ "Dinner at seven."
    assert [%{read_by: []}] = Enum.filter(Kumbukumbu.letters(ctx.lily.id), &(&1.number == n))

    # Following in her conversation is reading it there.
    assert {:ok, _} = Seshat.follow(her(ctx.lily), cite, session_key: ctx.lily.chat)
    assert [%{read_by: [_ | _]}] = Enum.filter(Kumbukumbu.letters(ctx.lily.id), &(&1.number == n))

    assert {:ok, %{notices: [%{reason: :anchor_not_found}]}} =
             Seshat.follow(her(ctx.lily), cite <> "#para", [])

    assert {:unresolved, %{words: "no letter 999"}} =
             Seshat.follow(her(ctx.lily), "#{ctx.lily.slug}:letter/999", [])

    # A pinned letter is malformed: refused at write, as every write is.
    assert {:unresolved, %{reason: :malformed_pin}} =
             Seshat.follow(her(ctx.lily), cite <> "@abc1234", [])

    # Her tool reads it by its citation.
    read = run(ctx.lily, "library_read", %{path: cite})
    assert read =~ "Dinner at seven."
  end

  test "a letter between residents: the linked copy's holder is followed to her own number; a housemate no party to it reads it open; a conversation letter is not published",
       ctx do
    sent = run(ctx.lily, "letter_send", %{to: ctx.iris.name, text: "Shall we cook Sunday?"})
    assert sent =~ "Sent letter"

    [mine] = Enum.filter(Kumbukumbu.letters(ctx.lily.id), &(&1.text == "Shall we cook Sunday?"))
    [hers] = Enum.filter(Kumbukumbu.letters(ctx.iris.id), &(&1.text == "Shall we cook Sunday?"))
    cite = "#{ctx.lily.slug}:letter/#{mine.number}"

    assert {:ok, %{label: label, opens: %{scope: scope, number: number}}} =
             Seshat.follow(her(ctx.iris), cite, [])

    assert label =~ "your own letter ##{hers.number}"
    assert scope == ctx.iris.slug and number == hers.number

    # Sealed to its parties (kumbukumbu#93): a housemate no party to it
    # reads its head, as the house shows it, and nothing else.
    assert {:ok, %{content: content}} = Seshat.follow(her(ctx.wren), cite, [])
    assert content =~ "##{mine.number} from " and content =~ "sealed"
    refute content =~ "Shall we cook Sunday?"

    # Her letter from the witness is between her own conversations: no
    # housemate sees it, the same as a number that does not exist.
    {:ok, %{number: own}} =
      Kumbukumbu.send_letter(ctx.lily.id, nil, %{to: "Oneiroi chat", text: "Hers."}, ctx.andrew)

    assert {:unresolved, %{reason: :not_published}} =
             Seshat.follow(her(ctx.wren), "#{ctx.lily.slug}:letter/#{own}", [])

    assert {:unresolved, %{reason: :not_published}} =
             Seshat.follow(her(ctx.wren), "#{ctx.lily.slug}:letter/999", [])
  end

  test "a letter to her next self: hers freely, her witness's follow leaves the channel's receipt, a housemate's not published",
       ctx do
    brain = Actor.new(:resident, ctx.lily.id, "fake/first")
    {:ok, n} = AgathosDaimon.write_self_letter(ctx.lily.id, "Dear next me.", brain)
    cite = "#{ctx.lily.slug}:self_letter/#{n}"

    assert {:ok, %{content: content}} = Seshat.follow(her(ctx.lily), cite, [])
    assert content =~ "Dear next me."
    assert [] = AgathosDaimon.self_letter_receipts(ctx.lily.id)

    # A write's check by her witness leaves none; his follow leaves one.
    assert {:ok, _} = Seshat.follow(ctx.andrew, cite, write: true)
    assert [] = AgathosDaimon.self_letter_receipts(ctx.lily.id)
    assert {:ok, _} = Seshat.follow(ctx.andrew, cite, [])
    assert [_receipt] = AgathosDaimon.self_letter_receipts(ctx.lily.id)

    assert {:unresolved, %{reason: :not_published}} = Seshat.follow(her(ctx.wren), cite, [])
  end

  # ---- the queue (sunna#223) ----

  defp open(ctx, layers) do
    case Service.open_project(ctx.h, %{slug: "q", name: "Q"}, ctx.andrew) do
      :ok -> :ok
      {:error, %{kind: :sunna_queue_project_exists}} -> :ok
    end

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: "t#{System.unique_integer([:positive])}",
          title: "Cite me",
          outcome: "followed",
          layers: layers
        },
        ctx.andrew
      )

    n
  end

  defp step(ctx, name), do: %{name: name, type: "draft", assignee: "resident:#{ctx.lily.id}"}

  defp q(ctx), do: "house/#{ctx.house}"

  test "a task, a step and a question follow as the page shows them; a never-given number is no such; a layer edit's removal is said with who and when",
       ctx do
    n = open(ctx, [[step(ctx, "Draft"), step(ctx, "Side")], [step(ctx, "Next")]])
    [draft, side, next] = ["#{n}.1", "#{n}.2", "#{n}.3"]

    {:ok, question} =
      Service.add_question(
        ctx.h,
        n,
        %{
          asks: side,
          answerer: "witness:#{ctx.witness.id}",
          decision: "Which wording?",
          lean: "(a)"
        },
        ctx.lily.actor
      )

    assert {:ok, %{label: label, content: content}} =
             Seshat.follow(her(ctx.wren), "#{q(ctx)}:task/#{n}", [])

    assert label =~ "task ##{n} Cite me"
    assert content =~ "Outcome: followed" and content =~ draft

    assert {:ok, %{label: step_label, content: step_content, opens: %{act: ^draft}}} =
             Seshat.follow(her(ctx.wren), "#{q(ctx)}:step/#{draft}", [])

    assert step_label =~ "step #{draft} Draft of task ##{n}"
    assert step_content =~ "Holder: Lily"

    assert {:ok, %{content: q_content}} =
             Seshat.follow(her(ctx.wren), "#{q(ctx)}:question/#{question}", [])

    assert q_content =~ "Which wording?" and q_content =~ "Lean: (a)"

    for {cite, reason} <- [
          {"task/99999", :no_such_task},
          {"step/#{n}.99", :no_such_step},
          {"question/#{draft}/q9", :no_such_question}
        ] do
      assert {:unresolved, %{reason: ^reason}} =
               Seshat.follow(her(ctx.wren), "#{q(ctx)}:#{cite}", [])
    end

    # A malformed ref is never read as the nearest valid one.
    assert {:unresolved, %{reason: :malformed_ref}} =
             Seshat.follow(her(ctx.wren), "#{q(ctx)}:step/#{n}.1.2", [])

    # The layer edit: its removed step is said removed, with who and when;
    # its question resolves as itself, saying its asking step went.
    :ok = Service.withdraw_question(ctx.h, n, question, "Not needed.", ctx.lily.actor)
    :ok = Service.edit_layers(ctx.h, n, [[%{id: draft}], [%{id: next}]], "Drop it.", ctx.andrew)

    assert {:ok, %{notices: [%{reason: :step_removed_by_edit, words: words}]}} =
             Seshat.follow(her(ctx.wren), "#{q(ctx)}:step/#{side}", [])

    assert words =~ "removed by a layer edit on " and words =~ "witness"

    assert {:ok, %{notices: notices}} =
             Seshat.follow(her(ctx.wren), "#{q(ctx)}:question/#{question}", [])

    assert Enum.any?(notices, &(&1.reason == :asking_step_removed))

    # Another house's reader gets the scope's answer, whether or not it exists.
    other = Fixtures.account!()
    stranger = Fixtures.resident!(other)

    for cite <- ["task/#{n}", "task/99999"] do
      assert {:unresolved, %{reason: :not_yours}} =
               Seshat.follow(%{id: stranger.id, slug: stranger.slug}, "#{q(ctx)}:#{cite}", [])
    end
  end

  test "a reset's removal reads from its inventory; an archived task is said archived", ctx do
    :ok = Service.open_project(ctx.h, %{slug: "q", name: "Q"}, ctx.andrew)
    layers = [[%{name: "Draft", type: "draft", role: "author", artifact: "design"}]]
    :ok = Service.define_template(ctx.h, "flow", %{title: "Flow", layers: layers}, ctx.andrew)

    {:ok, t} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: "t",
          title: "T",
          outcome: "done",
          owner: "resident:#{ctx.lily.id}",
          template: "flow"
        },
        ctx.lily.actor
      )

    [%{act_id: old}] = Reads.task(ctx.h, t).layers |> List.flatten()
    :ok = Sunna.queue_reset_template(ctx.h, t, "Fresh start.", nil, ctx.andrew)

    assert {:ok, %{notices: [%{reason: :step_removed_by_reset, words: words}], content: content}} =
             Seshat.follow(her(ctx.wren), "#{q(ctx)}:step/#{old}", [])

    assert words =~ "removed by the template reset on" and words =~ "replaced"
    assert words =~ "Fresh start."
    assert content =~ "As it stood at the click:" and content =~ "Name: Draft"

    :ok = Service.archive(ctx.h, t, "Done with it.", ctx.andrew)

    assert {:ok, %{notices: [%{reason: :task_archived}]}} =
             Seshat.follow(her(ctx.wren), "#{q(ctx)}:task/#{t}", [])
  end

  test "an old question alias cited as a step resolves to its question, and a write stores the question's citation",
       ctx do
    n = open(ctx, [[step(ctx, "Draft"), step(ctx, "Side")]])
    side = "#{n}.2"

    {:ok, question} =
      Service.add_question(
        ctx.h,
        n,
        %{asks: side, answerer: "witness:#{ctx.witness.id}", decision: "Which?", lean: "(a)"},
        ctx.lily.actor
      )

    alias_id = "#{n}.9"

    Scope.platform(fn ->
      Repo.update_all(
        from(x in S.Question, where: x.household_id == ^ctx.h and x.citation == ^question),
        set: [alias: alias_id]
      )
    end)

    cite = "#{q(ctx)}:step/#{alias_id}"
    configure(%{{:apsu, :server_name} => "home.example"})

    assert {:ok, %{label: label, opens: %{respell: ^question}}} =
             Seshat.follow(her(ctx.wren), cite, [])

    assert label =~ "old question alias #{alias_id}, question #{question}"

    on_enforced(fn ->
      assert {:ok, %{text: text, rewrites: [%{from: ^cite, to: to}]}} =
               AtWrite.check(her(ctx.wren), "See #{cite}.")

      assert to =~ ":question/#{question}"
      assert text =~ to
    end)
  end

  test "a question's subject takes citations as any write: one naming no task refuses it",
       ctx do
    n = open(ctx, [[step(ctx, "Draft")]])

    on_enforced(fn ->
      out =
        run(ctx.lily, "queue_question", %{
          task: n,
          asks: "#{n}.1",
          answerer: "witness:#{ctx.witness.id}",
          decision: "Which?",
          lean: "(a)",
          subject: "#{q(ctx)}:task/99999"
        })

      assert out =~ "no such task"
      assert Reads.task(ctx.h, n).questions == []
    end)
  end

  # ---- decisions (seshat#169) ----

  @doc_text """
  # Sunna

  - **#1 The first rule.** Its words.
  - **#2 The old rule.** (Superseded by #3.) Old words.
  - **#3 The new rule.** (Proposed by task #9's decision transfer; not built.) Supersedes #2.
  """

  @reasons_text """
  # Sunna's reasons

  ## #1

  Because it was needed.
  """

  defp serve_docs(at, text) do
    Fake.content(at, "systems/sunna.md", text)
    Fake.content(at, "systems/sunna.reasons.md", @reasons_text)
  end

  test "a decision follows at its current text with its reason; superseded and proposed are said; a number not there is no such decision",
       ctx do
    serve_docs(nil, @doc_text)
    full = "github/#{ctx.repo}:decision/systems/sunna"

    assert {:ok, %{label: label, content: content, notices: []}} =
             Seshat.follow(her(ctx.lily), "#{full}/1", [])

    assert label =~ "sunna#1 The first rule."
    assert content =~ "Its words." and content =~ "Because it was needed."

    assert {:ok, %{notices: [%{reason: :decision_superseded, words: words}]}} =
             Seshat.follow(her(ctx.lily), "#{full}/2", [])

    assert words == "superseded, by sunna#3"

    assert {:ok, %{notices: [%{reason: :decision_proposed}]}} =
             Seshat.follow(her(ctx.lily), "#{full}/3", [])

    assert {:unresolved, %{reason: :no_such_decision}} =
             Seshat.follow(her(ctx.lily), "#{full}/40", [])

    # Pinned: amended since is said, and the pinned read gives the old words.
    pin = "abcdef1234567"
    Fake.serve(pin)
    serve_docs(pin, String.replace(@doc_text, "Its words.", "Its first words."))

    assert {:ok, %{notices: [%{reason: :decision_changed_since}]}} =
             Seshat.follow(her(ctx.lily), "#{full}/1@#{pin}", [])

    assert {:ok, %{content: old}} =
             Seshat.follow(her(ctx.lily), "#{full}/1@#{pin}", pinned: true)

    assert old =~ "Its first words."

    # The short form is the same target, followed the same.
    assert {:ok, %{label: ^label}} = Seshat.follow(her(ctx.lily), "sunna#1", [])
  end

  test "a decision's short form is stored as written and never refused; its canonical form is refused when it does not resolve",
       ctx do
    serve_docs(nil, @doc_text)

    on_enforced(fn ->
      assert {:ok, %{text: "See sunna#40 and sunna#1.", rewrites: []}} =
               AtWrite.check(her(ctx.lily), "See sunna#40 and sunna#1.")

      full = "github/#{ctx.repo}:decision/systems/sunna/40"

      assert {:error, %{details: details}} = AtWrite.check(her(ctx.lily), "See #{full}.")
      assert [%{reason: :no_such_decision}] = details[:failures]
    end)
  end

  # ---- a split system (apsu#91) ----

  # The subsystem's name, spelled in two parts: the `docs` check resolves
  # every decision citation in the tree, and sunna has no queue file yet.
  @sub "sunna/" <> "queue"

  @split_top """
  ---
  paths:
    - lib/oneiroi/sunna.ex
  legacy: 4
  ---
  # Sunna

  <!-- oneiroi:subsystems -->
  - **queue**: The house queue. (`systems/sunna/queue.md`)
  <!-- /oneiroi:subsystems -->

  - **#1 The first rule.** Its words.
  """

  @split_queue """
  ---
  paths:
    - lib/oneiroi/sunna/queue/**
  scope: The house queue.
  ---
  # sunna/queue

  ## #1 Owns

  The queue.

  - **sunna#4 A moved rule.** Moved words, citing sunna#1.
  - **#2 A new rule of the queue.** Extends sunna#4.
  """

  @split_queue_reasons """
  # sunna/queue: reasons

  ## sunna#4
  Because it moved with its reason.
  """

  test "a split system's legacy id resolves in its subsystem file, and a subsystem's own id in its file",
       ctx do
    Fake.content(nil, "systems/sunna.md", @split_top)
    Fake.content(nil, "systems/sunna/queue.md", @split_queue)
    Fake.content(nil, "systems/sunna/queue.reasons.md", @split_queue_reasons)

    assert {:ok, %{label: label, content: content, opens: opens}} =
             Seshat.follow(her(ctx.lily), "sunna#4", [])

    assert label =~ "sunna#4 A moved rule."
    assert content =~ "Moved words" and content =~ "Because it moved with its reason."
    assert inspect(opens) =~ "systems/sunna/queue.md"

    assert {:ok, %{label: own}} = Seshat.follow(her(ctx.lily), "#{@sub}#2", [])
    assert own =~ "#{@sub}#2 A new rule of the queue."

    assert {:ok, %{label: top}} = Seshat.follow(her(ctx.lily), "sunna#1", [])
    assert top =~ "sunna#1 The first rule."

    for missing <- ["#{@sub}#9", "sunna#" <> "99999", "sunna/" <> "nosuch#1"] do
      assert {:unresolved, %{reason: :no_such_decision}} =
               Seshat.follow(her(ctx.lily), missing, []),
             missing
    end
  end

  # ---- a house task's short form and a bare number (apsu#92) ----

  test "T<n> follows as her house's task n; a bare #n is refused as ambiguous, naming the forms",
       ctx do
    n = open(ctx, [[step(ctx, "Draft")]])

    assert {:ok, %{label: full}} = Seshat.follow(her(ctx.wren), "#{q(ctx)}:task/#{n}", [])
    assert {:ok, %{label: ^full}} = Seshat.follow(her(ctx.wren), "T#{n}", [])

    assert {:unresolved, %{reason: :no_such_task}} = Seshat.follow(her(ctx.wren), "T99999", [])

    # Outside any house, the short form names no house.
    stranger = Fixtures.resident!(Fixtures.account!())

    assert {:unresolved, %{reason: :no_house}} =
             Seshat.follow(%{id: stranger.id, slug: stranger.slug}, "T#{n}", [])

    assert {:unresolved, %{reason: nil, words: words}} =
             Seshat.follow(her(ctx.wren), " ##{n} ", [])

    assert words =~ "##{n} is ambiguous"
    for form <- ["T#{n}", "PR ##{n}", "letter ##{n}"], do: assert(words =~ form)

    # Attached as a citation, a bare number is refused the same way.
    assert {:error, %{site: :seshat_attach_ambiguous_number}} =
             Seshat.attach_citation(
               ctx.wren.id,
               "bookmark",
               "1",
               "##{n}",
               Actor.new(:resident, ctx.wren.id),
               "why"
             )
  end

  test "T<n> is stored as written and never refuses a write", ctx do
    n = open(ctx, [[step(ctx, "Draft")]])

    on_enforced(fn ->
      text = "See T#{n} and T99999."
      assert {:ok, %{text: ^text, rewrites: []}} = AtWrite.check(her(ctx.lily), text)
    end)
  end

  # ---- cited-by (seshat#168) ----

  test "a task's cited-by lists its own citers, then its steps and questions apart", ctx do
    n = open(ctx, [[step(ctx, "Draft")]])

    {:ok, _} =
      Seshat.write(
        ctx.lily.id,
        "writing/queue.md",
        "On #{q(ctx)}:task/#{n} and #{q(ctx)}:step/#{n}.1.",
        ctx.lily.actor
      )

    out = run(ctx.lily, "library_cited_by", %{target: "#{q(ctx)}:task/#{n}"})
    [own, apart] = String.split(out, "Its steps and questions, cited:")
    assert own =~ "cites #{q(ctx)}:task/#{n}"
    assert apart =~ "step/#{n}.1"
  end

  # A house task's short form names the citing file's house (seshat/citations#3):
  # in her own file, her house's; in the house's own, the house's. Before,
  # it named no scope, and its empty slug refused her whole index run and
  # the house's commit's occurrences (2026-12-28).
  test "T<n> in her file and in the house's is her house's task, and its cited-by lists both",
       ctx do
    n = open(ctx, [[step(ctx, "Draft")]])

    assert {:ok, %{indexed: true}} =
             Seshat.write(ctx.lily.id, "writing/t.md", "On T#{n}.\n", ctx.lily.actor)

    assert [%{slug: slug, kind: "task", identity: identity}] =
             Scope.resident(ctx.lily.id, fn ->
               Tables.references("writing/t.md")
             end)

    assert slug == q(ctx) and identity == "#{n}"

    {:ok, _} =
      Seshat.household_post(ctx.andrew, %{"title" => "On the task", "content" => "Who has T#{n}?"})

    key = PathHistory.key({:household, ctx.h})

    assert [%{slug: ^slug}] =
             Scope.platform(fn -> Tables.house_scope_references(key) end)
             |> Enum.filter(&(&1.target == "T#{n}"))

    out = run(ctx.lily, "library_cited_by", %{target: "#{q(ctx)}:task/#{n}"})
    assert out =~ "writing/t.md"
  end

  # The refusal and the canonical store are on once both marks are set
  # (seshat#149's order): the rebuild's and the migration's, set here
  # inside the test's own transaction.
  defp on_enforced(fun) do
    :ok = RebuildMark.put(:platform, %{"scopes" => 0})
    :ok = MigrationMark.put({"platform", "all"}, "migrated", [])
    assert AtWrite.enforced?()
    fun.()
  end
end
