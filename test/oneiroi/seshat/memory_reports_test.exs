defmodule Oneiroi.Seshat.MemoryReportsTest do
  @moduledoc """
  The memory door (seshat#134 to #141, gaia#67, #68, kumbukumbu#147,
  brain#177): the twelve acceptance cases of seshat#134, each a named
  test, and the privacy rules on their own.
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  alias Commanded.Aggregates.Aggregate
  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.NeedsYou
  alias Oneiroi.Brain.NeedsYou.NeedsYouPushWorker
  alias Oneiroi.Brain.NeedsYou.WaitingOnHer
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Traversal
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Annotations.Effect
  alias Oneiroi.Seshat.MemoryReports
  alias Oneiroi.Seshat.MemoryReports.MemoryReportCheck
  alias Oneiroi.Seshat.MemoryReports.MemoryReportLedger
  alias Oneiroi.Seshat.MemoryReports.MemoryReportsRouter
  alias Oneiroi.Seshat.MemoryReports.MemoryReportSweepWorker
  alias Oneiroi.SimaQian

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    # Her household, founded before she joins it, so a domain can allow
    # it as Andrew's recovery allows household:strut.
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding", [])
    resident = Fixtures.resident!(witness)
    :ok = Gaia.name_witness(witness.id, "Andrew", andrew)
    Fixtures.declare_domains!(resident.id, witness.id, ~w(recovery duet))
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, andrew)
    {:ok, dir} = SimaQian.repository_dir(resident.id)

    on_exit(fn ->
      File.rm_rf!(dir)
      File.rm_rf!(SimaQian.Household.dir(witness.id))
    end)

    {:ok,
     id: resident.id,
     dir: dir,
     key: key,
     account: witness.id,
     witness: andrew,
     lily: Actor.new(:resident, resident.id, "fake/model"),
     recovery: %{"person" => "account:" <> witness.id, "domain" => "recovery"}}
  end

  # A domain shaped as Andrew's recovery (gaia#68): deny by default, her
  # own household allowed, for both of its persons.
  defp recovery_shaped!(ctx) do
    %{id: id} = Gaia.resident_household(ctx.id)
    # By its slug, as Andrew's names household:strut; by its id without one.
    house = Gaia.household_slug(id) || id

    policies =
      for person <- ["account:" <> ctx.account, "resident:" <> ctx.id],
          do: %{
            "domain" => %{"person" => person, "domain" => "recovery"},
            "default" => "deny",
            "allow" => [%{"kind" => "household", "id" => house}]
          }

    {:ok, v} =
      AgathosDaimon.propose_contract(
        ctx.id,
        %{"domain_policies" => policies},
        "Recovery allows the household.",
        "declared",
        ctx.witness
      )

    :ok = AgathosDaimon.agree_contract(ctx.id, v, "yes", ctx.lily)
  end

  defp face_book(ctx) do
    {:ok, 1} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{
          session_key: ctx.key,
          anchor_ref: "old",
          line: "Assam",
          summary: "Black tea",
          turns_back: 1,
          anchor_at: Clock.now()
        },
        ctx.lily
      )

    "bookmark/1"
  end

  defp miss(nil),
    do: %{
      kind: "not_found",
      what: "the missing cup",
      reason: "never_found",
      looked_named: ["tried notes"],
      account: "I missed a detail."
    }

  defp miss(target), do: Map.merge(miss(nil), %{reason: "found_later", found: target})

  defp corrected(subject, old, new),
    do: %{
      kind: "correction",
      subject: subject,
      old: old,
      new: new,
      reason: "name",
      account: "I mixed up a name."
    }

  defp changed(ctx, n) do
    {:ok, r} = Seshat.memory_filing(ctx.id, n, ctx.lily)
    r.effect
  end

  defp request("report_found", n, target), do: %{action: "report_found", number: n, found: target}
  defp request(move, n, _), do: %{action: "report_effect", move: move, number: n}

  defp move(c, args, ref) do
    {answer, _} = Tools.execute("memory", Jason.encode!(args), turn(c, ref))
    answer
  end

  defp confirmed(ctx, args, ref) do
    preview = move(ctx, args, ref)
    assert preview =~ "Preview only", preview
    [_, code] = Regex.run(~r/confirm: "([0-9a-f]{10})"/, preview)
    Map.put(args, :confirm, code)
  end

  defp events(ctx) do
    {:ok, rows} = Oneiroi.EventStore.read_stream_forward("memory-reports-" <> ctx.id)
    for %{data: %Seshat.Events.MemoryEffectMoved{} = e} <- rows, do: e.move
  end

  # The old wire shape has no effect. Exercise the real aggregate and projection.
  defp legacy(ctx, reason, target, key) do
    kind = if reason == "name", do: "correction", else: "not_found"

    record =
      cond do
        target == "bookmark/1" -> "bookmark"
        reason == "name" -> "design"
        target -> "transcript"
        true -> "record"
      end

    report = %{
      "memory_kind" => kind,
      "reason" => reason,
      "record_kind" => record,
      "body" => "I missed a detail.",
      "day" => "2026-10-26"
    }

    command = %Seshat.MemoryReports.Commands.FileMemory{
      id: ctx.id,
      actor: ctx.lily,
      at: Clock.now(),
      kind: kind,
      key: key,
      reason: reason,
      subject: target,
      record_kind: record,
      found: if(kind == "not_found", do: target),
      what: "the missing cup",
      how: if(kind == "correction", do: "in_place"),
      report: report,
      account: report["body"]
    }

    {:ok, [e]} = MemoryReportsRouter.dispatch_sited(command)
    e.number
  end

  test "M1 previews name each family, state and domain without filing", c do
    path = "design/name.md"
    {:ok, _} = Seshat.write(c.id, path, "Marta", c.lily)
    {:ok, _} = Seshat.journal_add(c.id, nil, "note", "Marta", c.lily)
    day = Oneiroi.Sunna.today(c.id).day
    say(c, c.key, "past", "Marta")
    target = "transcript/#{c.key}#past"
    run(c, "transcript_read", %{session: c.key, message: "past"}, "p")
    run(c, "library_read", %{path: path}, "p")
    run(c, "journal_read", %{day: day}, "p")

    for {args, words} <- [
          {corrected(path, "Marta", "Martha"), ["applied", "common room", "document's domain"]},
          {corrected("journal/#{day}#1", "Marta", "Martha"),
           ["applied", "day file", "library search"]},
          {corrected(target, "Marta", "Martha"), ["shown_beside", "active", "Not yet acted"]},
          {miss(nil), ["open", "report_found"]},
          {miss(target), ["no_effect", "transcript"]}
        ] do
      preview = run(c, "memory_report", args, "p")
      for word <- words, do: assert(preview =~ word, preview)
    end

    nothing_landed(c)
  end

  test "M2 filing a face promises no retrieval success", c do
    answer = file(c, miss(face_book(c)), "f")

    for text <- [answer, run(c, "memory_report_list", %{number: 1}, "list")] do
      assert text =~ "active"
      assert text =~ "Not yet acted"
      assert text =~ "Nothing yet shows it works"
    end
  end

  test "M3 report_found adds a dated citation once and leaves both parts unchanged", c do
    target = face_book(c)
    file(c, miss(nil), "f")
    [before] = Seshat.memory_filings(c.id)
    sent = reports(c)
    args = confirmed(c, request("report_found", 1, target), "add")
    assert events(c) == []
    assert move(c, args, "add") =~ "active"
    assert events(c) == ["report_found"]
    [afterwards] = Seshat.memory_filings(c.id)
    assert Map.delete(before, :effect) == Map.delete(afterwards, :effect)
    assert afterwards.reason == "never_found" and is_nil(afterwards.found)
    assert %{target: ^target, moves: [%{"at" => date}]} = changed(c, 1)
    assert date =~ "2026-"
    assert reports(c) == sent and length(sent) == 1
    assert Seshat.memory_notices(c.id, "witness") == []
  end

  test "an identity file is a place found with no effect", c do
    assert file(c, miss("SOUL.md"), "identity") =~ "no_effect"
    assert changed(c, 1).state == "no_effect"
  end

  test "she can file from a turn with an audience", c do
    t = Map.put(turn(c, "filing"), :audience, %{kind: "household", id: "house"})
    args = miss(nil)
    preview = Tools.run("memory_report", Jason.encode!(args), t)
    [_, code] = Regex.run(~r/confirm: "([0-9a-f]{10})"/, preview)
    Tools.run("memory_report", Jason.encode!(Map.put(args, :confirm, code)), t)
    assert changed(c, 1).state == "open"
  end

  # Commanded emits dispatch stop synchronously before the service reads
  # the projected answer. Reopen the stream and check what it replayed.
  def restart_ledger(
        _,
        _,
        %{
          execution_context: %{
            command: %Seshat.MemoryReports.Commands.MoveMemoryEffect{id: id} = command
          }
        },
        {id, owner}
      ) do
    stream = "memory-reports-" <> id
    ledger = MemoryReportLedger
    :ok = Aggregate.shutdown(Oneiroi.Commanded, ledger, stream)

    {:ok, ^stream} =
      Commanded.Aggregates.Supervisor.open_aggregate(Oneiroi.Commanded, ledger, stream)

    state = Aggregate.aggregate_state(Oneiroi.Commanded, ledger, stream)
    send(owner, {:replayed, command.move, ledger.execute(state, command)})
  end

  def restart_ledger(_, _, _, _), do: :ok

  test "M4 each same-key move survives aggregate restart and a later restore", c do
    target = face_book(c)
    file(c, miss(nil), "f")
    legacy(c, "found_later", target, "old")

    handler = {__MODULE__, c.id}

    :ok =
      :telemetry.attach(
        handler,
        [:commanded, :application, :dispatch, :stop],
        &__MODULE__.restart_ledger/4,
        {c.id, self()}
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    answers =
      for {move, n} <- [{"report_found", 1}, {"withdraw", 1}, {"restore", 1}, {"activate", 2}] do
        args = request(move, n, target)
        args = if move in ~w(report_found activate), do: confirmed(c, args, move), else: args
        first = move(c, args, move)
        refute first =~ "Not done"

        assert_received {:replayed, ^move, []}

        assert move(c, args, move) == first
        first
      end

    assert move(c, request("withdraw", 1, nil), "withdraw") == Enum.at(answers, 1)
    assert changed(c, 1).state == "active"
    assert events(c) == ~w(report_found withdraw restore activate)
  end

  test "M5 fresh repeats and invalid moves name the state and write nothing", c do
    target = face_book(c)
    file(c, miss(nil), "f")
    file(c, miss(target), "later")
    args = request("report_found", 1, target)
    move(c, confirmed(c, args, "first"), "first")
    assert move(c, args, "again") =~ "active"

    assert move(c, request("report_found", 1, "bookmark/2"), "different") =~
             "2026-"

    assert move(c, request("report_found", 2, target), "other") =~ "active"

    for move <- ["restore", "activate"] do
      answer = move(c, request(move, 1, nil), "invalid")
      assert answer =~ "Not done" and answer =~ "active"
    end

    assert {:error, e} =
             Seshat.memory_move(
               c.id,
               %{"move" => "withdraw", "number" => 1},
               c.witness,
               turn(c, "his")
             )

    assert e.details[:named] =~ "filer"
    move(c, request("withdraw", 1, nil), "w")
    assert move(c, request("withdraw", 1, nil), "w2") =~ "Already withdrawn since"
    assert move(c, request("activate", 1, nil), "a") =~ "withdrawn"
    assert events(c) == ["report_found", "withdraw"]
  end

  test "malformed move arguments name the problem and leave the effect alone", c do
    target = face_book(c)
    file(c, miss(target), "filed")

    for {args, field} <- [
          {request("stop", 1, nil), "move"},
          {request("withdraw", "1x", nil), "number"},
          {Map.put(request("withdraw", 1, nil), :confirm, "wrong"), "confirm"},
          {Map.put(request("withdraw", 1, nil), :found, target), "found"}
        ] do
      answer = move(c, args, "bad")
      assert answer =~ field, answer
    end

    assert changed(c, 1).state == "active"
    assert events(c) == []
  end

  test "M6 legacy filings fold by kind and opt in against the actual surface", c do
    target = face_book(c)
    say(c, c.key, "past", "Monday")
    msg = "transcript/#{c.key}#past"
    path = "design/name.md"
    {:ok, _} = Seshat.write(c.id, path, "Corrected", c.lily)
    legacy(c, "found_later", target, "a")
    legacy(c, "name", path, "b")
    legacy(c, "never_found", nil, "c")
    legacy(c, "never_found", nil, "d")
    legacy(c, "found_later", msg, "e")
    assert Enum.map(1..5, &changed(c, &1).state) == ~w(inactive applied open open inactive)
    assert read_file(c, path) == "Corrected"
    original = Enum.map(Seshat.memory_filings(c.id), & &1.report)

    for {n, move, cite, state} <- [
          {1, "activate", nil, "active"},
          {3, "report_found", target, "active"},
          {4, "report_found", msg, "no_effect"},
          {5, "activate", nil, "no_effect"}
        ] do
      args = request(move, n, cite)
      assert move(c, args, "p") =~ state
      assert move(c, confirmed(c, args, "p"), "p") =~ state
      assert changed(c, n).state == state
    end

    assert Enum.map(Seshat.memory_filings(c.id), & &1.report) == original
    assert events(c) == ~w(activate report_found report_found activate)
  end

  test "M19 legacy activation and found additions intersect the opt-in turn with the subject",
       c do
    :ok = Kumbukumbu.tag_domain(c.id, c.key, "old", nil, "duet", c.witness)
    say(c, c.key, "old", "Tea")
    target = face_book(c)
    legacy(c, "found_later", target, "a")
    legacy(c, "never_found", nil, "b")
    :ok = Kumbukumbu.tag_domain(c.id, c.key, "opt", nil, "recovery", c.witness)

    for {n, action} <- [{1, "activate"}, {2, "report_found"}] do
      args = request(action, n, target)
      assert move(c, confirmed(c, args, "opt"), "opt") =~ "active"
      effect = changed(c, n)
      assert Enum.sort(Enum.map(effect.domains, & &1["domain"])) == ~w(duet recovery)

      for room <- [[], [hd(effect.domains)], [List.last(effect.domains)]] do
        refute Effect.visible?(%{"domains" => effect.domains}, room)
      end
    end
  end

  test "M15 applied corrections stand and the next correction uses the current words", c do
    path = "design/name.md"
    {:ok, _} = Seshat.write(c.id, path, "Marta", c.lily)
    run(c, "library_read", %{path: path}, "first")
    file(c, corrected(path, "Marta", "Martha"), "first")
    target = face_book(c)
    run(c, "bookmark_open", %{number: 1}, "book")
    file(c, corrected(target, "Assam", "Ceylon"), "book")
    {:ok, _} = Seshat.journal_add(c.id, nil, "note", "Marta", c.lily)
    day = Oneiroi.Sunna.today(c.id).day
    run(c, "journal_read", %{day: day}, "journal")
    file(c, corrected("journal/#{day}#1", "Marta", "Martha"), "journal")

    for n <- 1..3, move <- ~w(withdraw restore activate report_found) do
      answer = move(c, request(move, n, target), "move")
      assert answer =~ "Not done" and answer =~ "applied", answer
    end

    assert events(c) == []
    assert [_] = Kumbukumbu.revisions(c.id)
    assert read_file(c, "journal/#{day}.md") =~ "Martha"
    assert run(c, "library_read", %{path: path}, "next") =~ "Martha"
    assert file(c, corrected(path, "Martha", "Mary"), "next") =~ "memory report 4"
    assert read_file(c, path) =~ "Mary"
  end

  defp turn(ctx, ref),
    do: %{resident_id: ctx.id, session_key: ctx.key, turn_ref: ref, resident: ctx.lily}

  defp run(ctx, name, args, ref), do: Tools.run(name, Jason.encode!(args), turn(ctx, ref))

  # The door's two calls: the preview, then the same with its code.
  defp file(ctx, args, ref) do
    preview = run(ctx, "memory_report", args, ref)
    assert preview =~ "Not filed yet", preview
    [_, code] = Regex.run(~r/confirm: "([0-9a-f]{10})"/, preview)
    run(ctx, "memory_report", Map.put(args, :confirm, code), ref)
  end

  # His route's two calls (seshat#137): the preview, then with its code.
  defp his(ctx, attrs) do
    attrs = Map.put(attrs, "kind", "correction")
    {:ok, %{filed: false, preview: p}} = Seshat.memory_report(ctx.id, attrs, ctx.witness, nil)
    Seshat.memory_report(ctx.id, Map.put(attrs, "confirm", p.confirm), ctx.witness, nil)
  end

  defp reports(ctx),
    do:
      for(
        f <- Gaia.feedback(%{status: nil}),
        f.kind == "memory_report",
        String.starts_with?(f.memory_key || "", ctx.id <> ":"),
        do: f
      )

  defp nothing_landed(ctx) do
    assert Seshat.memory_filings(ctx.id) == []
    assert Seshat.memory_notices(ctx.id, "witness") == []
    assert Seshat.memory_notices(ctx.id, "resident") == []
    assert reports(ctx) == []
  end

  defp bell(ctx), do: Enum.filter(NeedsYou.list(ctx.id), &(&1.kind == "memory_notice"))

  defp read_file(ctx, path), do: File.read!(Path.join(ctx.dir, path))

  test "case 1: a design document's date read whole this turn is corrected in place, with a Corrections line, its history, one unread notice to him and one report with no path and no words",
       ctx do
    path = "design/launch.md"

    {:ok, _} =
      Seshat.write(
        ctx.id,
        path,
        "# Launch\n\nThe launch is on 2026-12-01, after review.\n",
        ctx.lily
      )

    assert run(ctx, "library_read", %{path: path}, "t1") =~ "2026-12-01"

    args = %{
      kind: "correction",
      subject: path,
      old: "2026-12-01",
      new: "2026-12-08",
      reason: "date",
      account: "I had a launch date wrong in my own notes."
    }

    # Shown before it goes: nothing filed by the preview.
    assert run(ctx, "memory_report", args, "t1") =~
             "Memory report: a correction, reason date, about a design document"

    assert Seshat.memory_filings(ctx.id) == []

    assert file(ctx, args, "t1") =~ "Filed as memory report 1 (in_place)"

    now = read_file(ctx, path)
    assert now =~ "The launch is on 2026-12-08, after review."
    assert now =~ "Corrections: "
    refute now =~ "2026-12-01"

    # The old words stay in its history (seshat#135, #54).
    assert {:ok, %{versions: [corrected, original | _]}} = Seshat.versions(ctx.id, path)
    assert corrected.note == "A correction through the memory door (date)"
    assert {:ok, earlier} = Seshat.version(ctx.id, path, original.version)
    assert earlier =~ "The launch is on 2026-12-01"

    # One notice to him, unread until he opens it.
    assert [%{id: "filing:1", read_at: nil}] = Seshat.memory_notices(ctx.id, "witness")
    assert [%{ref: "filing:1", screen: "records"}] = bell(ctx)
    assert {:ok, _} = Seshat.memory_filing(ctx.id, 1, ctx.witness)
    assert [%{read_at: %DateTime{}}] = Seshat.memory_notices(ctx.id, "witness")
    assert bell(ctx) == []

    # One platform report: no path, no words.
    assert [r] = reports(ctx)
    text = Gaia.memory_report_text(r)
    assert r.body == args.account
    for words <- ["design/", "launch.md", "2026-12-01", "2026-12-08"], do: refute(text =~ words)
  end

  test "case 2: his proposal accepted after she edited the same span is refused naming the moved version, and nothing lands",
       ctx do
    path = "design/plan.md"
    {:ok, _} = Seshat.write(ctx.id, path, "The meeting is on 2026-11-03.\n", ctx.lily)
    {:ok, v1} = Seshat.memory_subject_version(ctx.id, path)

    assert {:ok, %{proposed: 1}} =
             his(ctx, %{
               "subject" => path,
               "version" => v1,
               "old" => "2026-11-03",
               "new" => "2026-11-10",
               "reason" => "date",
               "account" => "A meeting date I gave her was wrong."
             })

    # It waits on her (brain#76).
    assert [%{kind: "memory_proposal", ref: 1}] =
             Enum.filter(WaitingOnHer.list(ctx.id), &(&1.kind == "memory_proposal"))

    {:ok, _} = Seshat.write(ctx.id, path, "The meeting is on 2026-11-04.\n", ctx.lily)
    {:ok, v2} = Seshat.memory_subject_version(ctx.id, path)

    assert {:error, %{kind: :seshat_memory_moved} = e} =
             Seshat.memory_answer(ctx.id, 1, true, nil, ctx.lily)

    assert e.meaning <> inspect(e) =~ String.slice(v2, 0, 12)
    nothing_landed(ctx)
    assert [%{state: "open"}] = Seshat.memory_proposals(ctx.id)
    assert read_file(ctx, path) == "The meeting is on 2026-11-04.\n"
  end

  test "case 3: a correction of a paragraph her turn never read is refused, nothing recorded",
       ctx do
    path = "writing/essay.md"
    {:ok, _} = Seshat.write(ctx.id, path, "We met in 2019 at the fair.\n", ctx.lily)

    answer =
      run(
        ctx,
        "memory_report",
        %{
          kind: "correction",
          subject: path,
          old: "2019",
          new: "2018",
          reason: "date",
          account: "A year was off."
        },
        "t3"
      )

    assert answer =~ "Not done"
    assert answer =~ "read"
    nothing_landed(ctx)
  end

  test "case 4: a correction of a document's classification is refused, naming the classification's door",
       ctx do
    path = "writing/notes.md"
    {:ok, _} = Seshat.write(ctx.id, path, "---\ndomain: recovery\n---\nNotes.\n", ctx.lily)
    run(ctx, "library_read", %{path: path}, "t4")

    by_reason =
      run(
        ctx,
        "memory_report",
        %{
          kind: "correction",
          subject: path,
          old: "Notes.",
          new: "Notes!",
          reason: "classification",
          account: "Wrong."
        },
        "t4"
      )

    assert by_reason =~ "Not done"
    assert by_reason =~ "document_classify"

    by_words =
      run(
        ctx,
        "memory_report",
        %{
          kind: "correction",
          subject: path,
          old: "domain: recovery",
          new: "domain: garden",
          reason: "other",
          other: "the label",
          account: "Wrong."
        },
        "t4"
      )

    assert by_words =~ "Not done"
    assert by_words =~ "document_classify"
    nothing_landed(ctx)
  end

  test "M10 case 5: a journal row's wrong name keeps the row word for word, an annotation beside it, the day shown annotated",
       ctx do
    {:ok, _} = Seshat.journal_add(ctx.id, nil, "note", "Lunch with Marta at noon.", ctx.lily)
    day = Oneiroi.Sunna.today(ctx.id).day
    assert run(ctx, "journal_read", %{day: day}, "t5") =~ "Marta"

    assert file(
             ctx,
             %{
               kind: "correction",
               subject: "journal/#{day}#1",
               old: "Marta",
               new: "Martha",
               reason: "name",
               account: "I wrote a friend's name wrong."
             },
             "t5"
           ) =~ "(annotation)"

    assert %{entries: [%{text: "Lunch with Marta at noon."}]} = Seshat.journal_day(ctx.id, day)
    shown = run(ctx, "journal_read", %{day: day}, "t5b")
    assert shown =~ "Lunch with Marta at noon."
    assert shown =~ "Correction 1"
    assert shown =~ "“Marta” should read “Martha”"
    assert read_file(ctx, "journal/#{day}.md") =~ "_Annotated: Correction [common room]"
    refute read_file(ctx, "journal/#{day}.md") =~ "Correction 1"
    assert %{state: "applied", count: nil} = changed(ctx, 1)
  end

  test "case 6: her correction of his human/ document is refused, and she can still write to him",
       ctx do
    path = "human/andrew/note.md"
    {:ok, _} = Seshat.write(ctx.id, path, "We met on 2026-10-01.\n", ctx.witness)
    run(ctx, "library_read", %{path: path}, "t6")

    answer =
      run(
        ctx,
        "memory_report",
        %{
          kind: "correction",
          subject: path,
          old: "2026-10-01",
          new: "2026-10-02",
          reason: "date",
          account: "His date is off."
        },
        "t6"
      )

    assert answer =~ "Not done"
    assert answer =~ "write to him"
    nothing_landed(ctx)
  end

  test "case 7: a not-found found later in a bookmark, her two searches named by hand: the private part keeps both and links the bookmark, the report carries neither, the bookmark stays unchanged",
       ctx do
    {:ok, n} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{
          session_key: ctx.key,
          anchor_ref: "t0",
          line: "the tea was Assam",
          summary: "we talked tea",
          turns_back: 1,
          anchor_at: Clock.now()
        },
        ctx.lily
      )

    before = Kumbukumbu.bookmark(ctx.id, n)

    searches = ["looked through transcripts for the tea", "scanned last week of my journal"]

    assert file(
             ctx,
             %{
               kind: "not_found",
               what: "which tea we talked about",
               looked_named: searches,
               reason: "found_later",
               found: "bookmark/#{n}",
               account: "A memory was not in front of me until later."
             },
             "t7"
           ) =~ "Filed as memory report 1"

    assert [f] = Seshat.memory_filings(ctx.id)
    assert f.looked == Enum.map(searches, &%{"named" => &1})
    assert f.found == "bookmark/#{n}"

    assert [r] = reports(ctx)
    text = Gaia.memory_report_text(r)
    assert text =~ "found later"
    assert r.body == "A memory was not in front of me until later."
    refute text =~ "bookmark/"
    for s <- searches, do: refute(text =~ s)

    # The bookmark stays unchanged, and nobody is told (seshat#140, #141).
    assert Kumbukumbu.bookmark(ctx.id, n) == before
    assert Kumbukumbu.revisions(ctx.id) == []
    assert Seshat.memory_notices(ctx.id, "witness") == []
  end

  test "case 8: a not-found never found is one filing with both parts and no notice", ctx do
    assert file(
             ctx,
             %{
               kind: "not_found",
               what: "the name of the cafe",
               looked_named: ["searched for cafe"],
               reason: "never_found",
               account: "I could not find a place we went."
             },
             "t8"
           ) =~ "Filed"

    assert [%{kind: "not_found", found: nil}] = Seshat.memory_filings(ctx.id)
    assert [%{memory_kind: "not_found", memory_reason: "never_found"}] = reports(ctx)
    assert Seshat.memory_notices(ctx.id, "witness") == []
    assert Seshat.memory_notices(ctx.id, "resident") == []
  end

  test "case 9: no audience is asked, and the readback shows the report exactly as sent", ctx do
    spec = Tools.Runtime.spec("memory_report")
    refute Map.has_key?(spec.params, :audience)
    refute Enum.any?(Map.keys(spec.params), &(to_string(&1) =~ "audience"))

    args = %{
      kind: "not_found",
      what: "the cafe",
      looked_named: ["searched for cafe"],
      reason: "never_found",
      account: "I could not find a place."
    }

    preview = run(ctx, "memory_report", args, "t9")
    [_, sent] = Regex.run(~r/will read exactly this:\n(.*)\n/, preview)
    file(ctx, args, "t9")

    readback = run(ctx, "memory_report_list", %{number: 1}, "t9b")
    assert readback =~ "The report as sent: " <> sent
    assert readback =~ "Its status: new"
    assert [r] = reports(ctx)
    assert Gaia.memory_report_text(r) == sent
  end

  test "case 10: the account is previewed as triage reads it, and refused when it quotes the corrected words, a hand-named search, where it turned up, or a traversal",
       ctx do
    path = "design/launch.md"
    {:ok, _} = Seshat.write(ctx.id, path, "The launch is on 2026-12-01.\n", ctx.lily)
    run(ctx, "library_read", %{path: path}, "t10")

    correction = %{
      kind: "correction",
      subject: path,
      old: "2026-12-01",
      new: "2026-12-08",
      reason: "date"
    }

    assert run(ctx, "memory_report", Map.put(correction, :account, "A date was wrong."), "t10") =~
             "Account: A date was wrong."

    quoting =
      run(ctx, "memory_report", Map.put(correction, :account, "It said 2026-12-01."), "t10")

    assert quoting =~ "Not done"
    assert quoting =~ "the correction's old words"

    {:ok, n} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{
          session_key: ctx.key,
          anchor_ref: "t0",
          line: "a line",
          summary: "a summary",
          turns_back: 1,
          anchor_at: Clock.now()
        },
        ctx.lily
      )

    not_found = %{
      kind: "not_found",
      what: "the tea",
      looked_named: ["looked through transcripts for the tea"],
      reason: "found_later",
      found: "bookmark/#{n}"
    }

    named =
      run(
        ctx,
        "memory_report",
        Map.put(not_found, :account, "I looked through transcripts for the tea first."),
        "t10"
      )

    assert named =~ "Not done"
    assert named =~ "a search you named by hand"

    found =
      run(ctx, "memory_report", Map.put(not_found, :account, "It was at bookmark/#{n}."), "t10")

    assert found =~ "Not done"

    traversal =
      run(
        ctx,
        "memory_report",
        Map.put(not_found, :account, "I went from my notes -> the old letters -> nowhere."),
        "t10"
      )

    assert traversal =~ "Not done"
    assert traversal =~ "traversal"
    nothing_landed(ctx)
  end

  # gaia#67, beside case 10: an account holding each shape a traversal is
  # written in (kumbukumbu#148), for both kinds, refused naming its
  # boundary with nothing filed. A turn's citation in the language's form
  # is refused as a citation.
  @traversal_shapes [
    {"a hop between citations", "I went lily:bookmark/4 | lily:bookmark/5 first.", "a traversal"},
    {"a hop between plain words", "I went from notes | letters and back.", "a traversal"},
    {"a filter block", "I used {memory=0.2, dir=in} first.", "a traversal"},
    {"a results block", "I kept {results=3} of them.", "a traversal"},
    {"a selector's *", "I tried lily:bookmark/* there.", "a traversal"},
    {"a selector's **", "I tried *:transcript/** there.", "a traversal"},
    {"an array", "I forked [lily:bookmark/1, lily:bookmark/2] | lily:bookmark/* there.",
     "a traversal"},
    {"a documents term", "I opened (lily:bookmark/*) and saw nothing.", "a traversal"},
    {"a turn's citation", "It was at lily:transcript/abc/t1 all along.", "a citation"},
    {"a walk with arrows", "I went from my notes -> the old letters.", "a traversal"}
  ]

  for {shape, account, boundary} <- @traversal_shapes, kind <- ["correction", "not_found"] do
    @account account
    @boundary boundary
    @kind kind

    test "case 10, gaia#67: a #{kind}'s account holding #{shape} is refused naming #{boundary}, nothing filed",
         ctx do
      args =
        case @kind do
          "correction" ->
            path = "design/launch.md"
            {:ok, _} = Seshat.write(ctx.id, path, "The launch is on 2026-12-01.\n", ctx.lily)
            run(ctx, "library_read", %{path: path}, "t10s")

            %{
              kind: "correction",
              subject: path,
              old: "2026-12-01",
              new: "2026-12-08",
              reason: "date"
            }

          "not_found" ->
            %{
              kind: "not_found",
              what: "the tea",
              looked_named: ["searched for tea"],
              reason: "never_found"
            }
        end

      answer = run(ctx, "memory_report", Map.put(args, :account, @account), "t10s")
      assert answer =~ "Not done", answer
      assert answer =~ "The account holds #{@boundary},", answer
      nothing_landed(ctx)
    end
  end

  # Case 11 (gaia#68, Andrew's answer to 3.25/q6: no domain cap). His
  # recovery domain as it is, deny by default with her household
  # allowed: a record in it caps nothing, so her account goes, and the
  # preview's screen (gaia#67) is the only guard between the platform and
  # that domain: an account holding the private words, a path, a citation
  # or a traversal is refused for the private-domain record as for any.
  test "case 11: a not-found about a record in a private domain of his sends her account, screened: the private words, a path, a citation and a traversal are refused, and the report carries none",
       ctx do
    recovery_shaped!(ctx)

    {:ok, _} =
      Seshat.journal_add(
        ctx.id,
        nil,
        "note",
        "Went to the meeting at Saint Jude's.",
        nil,
        nil,
        ctx.lily,
        %{
          session_key: ctx.key,
          turn_ref: "t0",
          labels: [ctx.recovery]
        }
      )

    day = Oneiroi.Sunna.today(ctx.id).day

    args = %{
      kind: "not_found",
      what: "when I last went",
      looked_named: ["searched my notes"],
      reason: "found_later",
      found: "journal/#{day}#1"
    }

    for {account, boundary} <- [
          {"I searched my notes twice before it came up.", "a search you named by hand"},
          {"It was in notes/meetings.md all along.", "a path"},
          {"It turned up at journal/#{day}#1 later.", "a citation"},
          {"I went from my notes -> the journal.", "a traversal"}
        ] do
      refused = run(ctx, "memory_report", Map.put(args, :account, account), "t11")
      assert refused =~ "Not done", refused
      assert refused =~ "The account holds #{boundary},", refused
    end

    nothing_landed(ctx)

    account = "I could not find a day until later."
    args = Map.put(args, :account, account)
    preview = run(ctx, "memory_report", args, "t11")
    assert preview =~ "about a journal row"
    assert preview =~ "Account: #{account}"
    refute preview =~ "restricted"
    file(ctx, args, "t11")

    assert [r] = reports(ctx)
    assert r.body == account
    assert r.memory_record_kind == "journal_row"
    text = Gaia.memory_report_text(r)
    assert text =~ "Account: #{account}"

    # The day it was filed is the report's own; the record's place is not.
    for private <- ["searched my notes", "journal/", "#1", "Saint Jude", "|", "->"],
        do: refute(text =~ private, "the report holds #{private}: #{text}")
  end

  test "case 11, a correction: a record in a private domain of his is corrected with her account, refused when the account quotes its words",
       ctx do
    recovery_shaped!(ctx)

    {:ok, _} =
      Seshat.journal_add(
        ctx.id,
        nil,
        "note",
        "Went to the meeting at Saint Jude's.",
        nil,
        nil,
        ctx.lily,
        %{
          session_key: ctx.key,
          turn_ref: "t0",
          labels: [ctx.recovery]
        }
      )

    day = Oneiroi.Sunna.today(ctx.id).day
    assert run(ctx, "journal_read", %{day: day}, "t11r") =~ "Saint Jude"

    args = %{
      kind: "correction",
      subject: "journal/#{day}#1",
      old: "Saint Jude's",
      new: "Saint Anne's",
      reason: "name"
    }

    quoting =
      run(
        ctx,
        "memory_report",
        Map.put(args, :account, "It said Saint Jude's, not the right church."),
        "t11r"
      )

    assert quoting =~ "Not done", quoting
    assert quoting =~ "The account holds the correction's old words,", quoting
    nothing_landed(ctx)

    account = "I wrote a place's name wrong."
    assert file(ctx, Map.put(args, :account, account), "t11r") =~ "(annotation)"

    assert [r] = reports(ctx)
    assert r.body == account
    text = Gaia.memory_report_text(r)
    refute text =~ "Jude"
    refute text =~ "Anne"
    refute text =~ "journal/"
  end

  # The report the platform stopped before sending is sent once on
  # recovery; her retries record nothing new; the notice is unread after
  # a listing and after she opens her own filing, read once he opens it.
  test "case 12: a stop before the report, recovery and retries: one event, filing, report and notice",
       ctx do
    path = "design/launch.md"
    {:ok, _} = Seshat.write(ctx.id, path, "The launch is on 2026-12-01.\n", ctx.lily)
    {:ok, v1} = Seshat.memory_subject_version(ctx.id, path)
    run(ctx, "library_read", %{path: path}, "t12")

    attrs = %{
      "kind" => "correction",
      "subject" => path,
      "version" => v1,
      "old" => "2026-12-01",
      "new" => "2026-12-08",
      "reason" => "date",
      "account" => "A date was wrong."
    }

    turn = turn(ctx, "t12")
    {:ok, %{preview: p}} = Seshat.memory_report(ctx.id, attrs, ctx.lily, turn)
    confirmed = Map.put(attrs, "confirm", p.confirm)

    # The platform stops between the filing and its report: the filing
    # and the correction land, and the report never reaches the
    # platform's stream (sent here to one nobody reads, as if lost).
    Process.put(Gaia.Feedbacks, "feedback-lost-#{System.unique_integer([:positive])}")

    assert {:ok, %{filed: true, filing: %{number: 1}}} =
             Seshat.memory_report(ctx.id, confirmed, ctx.lily, turn)

    Process.delete(Gaia.Feedbacks)
    assert [_] = Seshat.memory_filings(ctx.id)
    assert reports(ctx) == []

    # Recovery, after the restart: the report is sent, once, unasked.
    assert [key] = MemoryReports.recover(0)
    assert key == ctx.id <> ":1"
    assert [r] = reports(ctx)
    assert r.memory_key == key
    assert MemoryReports.recover(0) == []

    # Her retries: the same filing, nothing new.
    for _retry <- 1..2 do
      assert {:ok, %{filed: true, filing: %{number: 1}}} =
               Seshat.memory_report(ctx.id, confirmed, ctx.lily, turn)
    end

    {:ok, events} = Oneiroi.EventStore.read_stream_forward("memory-reports-" <> ctx.id)
    assert length(Enum.filter(events, &match?(%{data: %Seshat.Events.MemoryFiled{}}, &1))) == 1
    assert [_] = Seshat.memory_filings(ctx.id)
    assert [_] = reports(ctx)
    assert [%{read_at: nil}] = Seshat.memory_notices(ctx.id, "witness")

    # Listed by the bell and counted: still unread. Opened by her: still unread.
    assert [_] = bell(ctx)
    assert run(ctx, "memory_report_list", %{number: 1}, "t12b") =~ "unread"
    assert [%{read_at: nil}] = Seshat.memory_notices(ctx.id, "witness")

    # He opens it: read, to both.
    assert {:ok, %{notice: %{read_at: %DateTime{}}}} =
             Seshat.memory_filing(ctx.id, 1, ctx.witness)

    assert run(ctx, "memory_report_list", %{number: 1}, "t12c") =~ "read."
    assert bell(ctx) == []
  end

  test "portrait corrections name her superseding observation, nothing recorded",
       ctx do
    path = "portraits/marta.md"

    assert run(ctx, "kind_define", %{kind: "portraits", note: "the people in my life"}, "tk") =~
             "portraits"

    {:ok, _} = Seshat.write(ctx.id, path, "# Marta\n\nMet her in 2019.\n", ctx.lily)
    run(ctx, "library_read", %{path: path}, "tp")

    answer =
      run(
        ctx,
        "memory_report",
        %{
          kind: "correction",
          subject: path,
          old: "2019",
          new: "2018",
          reason: "date",
          account: "A year was off."
        },
        "tp"
      )

    assert answer =~ "Not done"
    assert answer =~ "superseding noun observation"
    nothing_landed(ctx)
    assert read_file(ctx, path) =~ "Met her in 2019."
  end

  test "the sweep worker sends a report the platform did not, and nothing twice", ctx do
    Process.put(Gaia.Feedbacks, "feedback-lost-#{System.unique_integer([:positive])}")

    file(
      ctx,
      %{
        kind: "not_found",
        what: "the cafe",
        looked_named: ["searched for cafe"],
        reason: "never_found",
        account: "I could not find a place."
      },
      "ts"
    )

    Process.delete(Gaia.Feedbacks)
    assert reports(ctx) == []
    assert :ok = perform_job(MemoryReportSweepWorker, %{"grace_seconds" => 0})
    assert :ok = perform_job(MemoryReportSweepWorker, %{"grace_seconds" => 0})
    assert [%{author_kind: "resident"}] = reports(ctx)
  end

  describe "a traversal as where she looked (seshat#140, kumbukumbu#148, #152)" do
    setup ctx do
      slug = Traversal.slug(ctx.id)

      {:ok, n} =
        Kumbukumbu.add_bookmark(
          ctx.id,
          %{
            session_key: ctx.key,
            anchor_ref: "t0",
            line: "the tea was Assam",
            summary: "we talked tea",
            turns_back: 1,
            anchor_at: Clock.now()
          },
          ctx.lily
        )

      {:ok, slug: slug, n: n}
    end

    defp say(ctx, key, ref, text, opts \\ []) do
      at = Clock.now()

      :ok =
        Kumbukumbu.capture(
          ctx.id,
          key,
          ref,
          at,
          [%{role: :assistant, content: text, sent_at: at, actor: ctx.lily}],
          ctx.lily,
          opts
        )
    end

    defp looked(ctx, cited, ref),
      do:
        run(
          ctx,
          "memory_report",
          %{
            kind: "not_found",
            what: "which tea we talked about",
            looked_cited: [cited],
            looked_named: ["scanned last week of my journal"],
            reason: "never_found",
            account: "A memory was not in front of me."
          },
          ref
        )

    test "consent counts a literal bookmark inside a traversal and follows its anchor's new owner",
         c do
      :ok = Kumbukumbu.tag_domain(c.id, c.key, "t0", "resident:" <> c.id, "duet", c.lily)
      say(c, c.key, "t0", "hidden seed words")
      :ok = Kumbukumbu.tag_domain(c.id, c.key, "t1", nil, nil, c.witness)
      say(c, c.key, "t1", "in the common room")

      expression = "[#{c.slug}:bookmark/#{c.n}] | #{c.slug}:bookmark/*"
      assert file(c, Map.put(miss(nil), :looked_cited, [expression]), "t1") =~ "Filed"
      attrs = %{"number" => 1, "decision" => "give"}
      assert {:error, _} = Seshat.memory_consent(c.id, attrs, c.witness, nil)
      assert {:ok, p} = Seshat.memory_consent(c.id, attrs, c.lily, turn(c, "t1"))

      assert {:ok, _} =
               Seshat.memory_consent(
                 c.id,
                 Map.put(attrs, "confirm", p.confirm),
                 c.lily,
                 turn(c, "t1")
               )

      key = "#{c.id}:1"
      assert %{body: body} = Seshat.memory_operator_consent(key)
      assert body =~ expression
      refute body =~ "hidden seed words"
      refute body =~ "Assam"

      :ok = Kumbukumbu.tag_domain(c.id, c.key, "t0", nil, "recovery", c.witness)
      refute Map.has_key?(Seshat.memory_operator_consent(key), :body)
    end

    test "a not-found citing a real traversal of hers is filed beside a search named by hand, the report carrying neither, her account going",
         ctx do
      traversal = "#{ctx.slug}:bookmark/#{ctx.n} | {memory=all, dir=both} #{ctx.slug}:bookmark/*"

      assert file(
               ctx,
               %{
                 kind: "not_found",
                 what: "which tea we talked about",
                 looked_cited: [traversal],
                 looked_named: ["scanned last week of my journal"],
                 reason: "never_found",
                 account: "A memory was not in front of me."
               },
               "tt1"
             ) =~ "Filed as memory report 1"

      assert [f] = Seshat.memory_filings(ctx.id)

      assert f.looked == [
               %{"cited" => traversal},
               %{"named" => "scanned last week of my journal"}
             ]

      assert [r] = reports(ctx)
      text = Gaia.memory_report_text(r)
      refute text =~ "bookmark"
      refute text =~ "|"
      refute text =~ "journal"

      assert r.body == "A memory was not in front of me."
    end

    test "a cited traversal reaching a record in a private domain sends her account, screened, and runs nothing",
         ctx do
      recovery_shaped!(ctx)
      :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, "t-rec", nil, "recovery", ctx.witness)
      say(ctx, ctx.key, "t-rec", "the meeting words")

      {:ok, _r} =
        Kumbukumbu.add_bookmark(
          ctx.id,
          %{
            session_key: ctx.key,
            anchor_ref: "t-rec",
            line: "the meeting",
            summary: "a meeting",
            turns_back: 1,
            anchor_at: Clock.now()
          },
          ctx.lily
        )

      # The selector reaches the recovery bookmark; no domain caps the
      # report (gaia#68, 3.25/q6), so her account goes.
      args = %{
        kind: "not_found",
        what: "when I last went",
        looked_cited: ["#{ctx.slug}:bookmark/*"],
        reason: "never_found",
        account: "I could not find a day."
      }

      preview = run(ctx, "memory_report", args, "tt7")
      assert preview =~ "Account: I could not find a day."
      refute preview =~ "restricted"
      file(ctx, args, "tt7")

      assert [r] = reports(ctx)
      assert r.body == "I could not find a day."
      refute Gaia.memory_report_text(r) =~ "bookmark"
      # Citing it ran nothing and recorded no run of hers.
      assert Traversal.get(ctx.id, 1) == nil
    end

    test "the witness reads a cited place naming a private or sealed turn as its citation, never the turn's words; she reads the same",
         ctx do
      {:ok, pkey} =
        Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.account], ctx.lily,
          private: true
        )

      say(ctx, pkey, "p1", "private words")
      say(ctx, ctx.key, "s1", "a sealed answer", sealed: ["resident:#{ctx.id}"])
      private = "transcript/#{pkey}#p1"
      sealed = "transcript/#{ctx.key}#s1"

      assert file(
               ctx,
               %{
                 kind: "not_found",
                 what: "which tea we talked about",
                 looked_cited: [private, sealed],
                 looked_named: ["scanned last week of my journal"],
                 reason: "found_later",
                 found: "#{ctx.slug}:#{private}",
                 account: "A memory was not in front of me until later."
               },
               "tt5"
             ) =~ "Filed"

      looked = [
        %{"cited" => private},
        %{"cited" => sealed},
        %{"named" => "scanned last week of my journal"}
      ]

      # Andrew's answer to 3.25/q5: the citation is exposed to him, the
      # content never.
      assert [his] = Seshat.memory_filings(ctx.id)
      assert his.looked == looked
      assert his.found == private
      assert {:ok, one} = Seshat.memory_filing(ctx.id, 1, ctx.witness)
      assert one.filing.looked == looked
      assert one.filing.found == private
      refute inspect(one) =~ "private words"
      refute inspect(one) =~ "a sealed answer"

      assert {:ok, %{filing: hers}} = Seshat.memory_filing(ctx.id, 1, ctx.lily)
      assert hers.looked == looked
    end

    test "a traversal that does not run, one naming another resident and one naming a record she cannot open are each refused by name, nothing filed",
         ctx do
      bad =
        looked(ctx, "#{ctx.slug}:bookmark/#{ctx.n} | {colour=red} #{ctx.slug}:bookmark/*", "tt2")

      assert bad =~ "Not done"
      assert bad =~ "does not run"
      assert bad =~ "colour"

      foreign = looked(ctx, "marta:bookmark/1 | #{ctx.slug}:bookmark/*", "tt2")
      assert foreign =~ "Not done"
      assert foreign =~ "names marta:bookmark/1, which is not a citation of hers"

      missing = looked(ctx, "#{ctx.slug}:bookmark/9999 | #{ctx.slug}:bookmark/*", "tt2")
      assert missing =~ "Not done"
      assert missing =~ "names #{ctx.slug}:bookmark/9999, which does not resolve"

      nothing_landed(ctx)
    end

    test "the witness reads a cited traversal naming a private turn as its expression, whole, and never a turn's words",
         ctx do
      {:ok, pkey} =
        Kumbukumbu.open_session(ctx.id, "free_time", "brain", [ctx.account], ctx.lily,
          private: true
        )

      say(ctx, pkey, "p1", "private words")
      private = "#{ctx.slug}:transcript/#{pkey}/p1 | {dir=in} #{ctx.slug}:bookmark/*"
      shared = "#{ctx.slug}:bookmark/#{ctx.n} | #{ctx.slug}:bookmark/*"

      assert file(
               ctx,
               %{
                 kind: "not_found",
                 what: "which tea we talked about",
                 looked_cited: [private, shared],
                 looked_named: ["scanned last week of my journal"],
                 reason: "never_found",
                 account: "A memory was not in front of me."
               },
               "tt3"
             ) =~ "Filed"

      looked = [
        %{"cited" => private},
        %{"cited" => shared},
        %{"named" => "scanned last week of my journal"}
      ]

      # Andrew's answer to 3.25/q5: an
      # expression is citations, exposed to him; its results never.
      assert {:ok, his} = Seshat.memory_filing(ctx.id, 1, ctx.witness)
      assert his.filing.looked == looked
      refute inspect(his) =~ "private words"
      refute inspect(his) =~ "the tea was Assam"
      assert [listed] = Seshat.memory_filings(ctx.id)
      assert listed.looked == looked
      assert {:ok, %{filing: hers}} = Seshat.memory_filing(ctx.id, 1, ctx.lily)
      assert hers.looked == looked
    end
  end

  describe "a splat run as where she looked (seshat/memory_reports#3)" do
    setup ctx do
      slug = Traversal.slug(ctx.id)

      bookmark = fn ref, line ->
        {:ok, n} =
          Kumbukumbu.add_bookmark(
            ctx.id,
            %{
              session_key: ctx.key,
              anchor_ref: ref,
              line: line,
              summary: line,
              turns_back: 1,
              anchor_at: Clock.now()
            },
            ctx.lily
          )

        n
      end

      seed = bookmark.("t0", "the tea was Assam")
      expected = bookmark.("t0", "the cafe by the lake")
      say(ctx, ctx.key, "s1", "the splat turn's words")

      # Default context's splat on turn s1, written as the splat writes it.
      run = Traversal.default_context(ctx.id, [seed], [expected])
      :ok = Traversal.record_default(ctx.id, ctx.key, "s1", run, ctx.lily)
      [%{number: number, expression: expression}] = Traversal.on_turn(ctx.id, "s1")

      {:ok,
       slug: slug,
       turn: "#{slug}:transcript/#{ctx.key}/s1",
       number: number,
       expression: expression,
       expected: expected}
    end

    defp splat_args(ctx, place),
      do: %{
        kind: "not_found",
        what: "the cafe by the lake, bookmark #{ctx.expected}",
        looked_run: [place],
        reason: "never_found",
        account: "A memory I expected was not in front of me."
      }

    defp traversal_events(ctx) do
      case Oneiroi.EventStore.read_stream_forward("traversal-" <> ctx.id) do
        {:ok, rows} -> length(rows)
        {:error, :stream_not_found} -> 0
      end
    end

    test "consent follows a splat run's own turn, exposing only the written run", c do
      :ok = Kumbukumbu.tag_domain(c.id, c.key, "s1", nil, "recovery", c.witness)
      :ok = Kumbukumbu.tag_domain(c.id, c.key, "t1", nil, nil, c.witness)
      say(c, c.key, "t1", "in the common room")
      place = %{turn: c.turn, run: c.number, expression: c.expression}
      assert file(c, splat_args(c, place), "t1") =~ "Filed"
      attrs = %{"number" => 1, "decision" => "give"}
      assert {:error, _} = Seshat.memory_consent(c.id, attrs, c.lily, turn(c, "t1"))
      assert {:ok, p} = Seshat.memory_consent(c.id, attrs, c.witness, nil)

      assert {:ok, _} =
               Seshat.memory_consent(c.id, Map.put(attrs, "confirm", p.confirm), c.witness, nil)

      key = "#{c.id}:1"
      assert %{body: body} = Seshat.memory_operator_consent(key)
      assert body =~ "#{c.turn}, run #{c.number}: #{c.expression}"
      refute body =~ "the splat turn's words"
      refute body =~ "Assam"

      :ok = Kumbukumbu.tag_domain(c.id, c.key, "s1", "resident:" <> c.id, "duet", c.lily)
      refute Map.has_key?(Seshat.memory_operator_consent(key), :body)
    end

    test "example 22: a not-found naming the turn's splat run resolves under her rights, runs nothing, lists with status; he reads the place, never its results",
         ctx do
      place = %{turn: ctx.turn, run: ctx.number, expression: ctx.expression}
      runs_before = traversal_events(ctx)
      ledger_before = Kumbukumbu.turn_ledger(ctx.id, ctx.key, "tt22")
      used_before = Kumbukumbu.feedback_used(ctx.id, "tt22")

      assert file(ctx, splat_args(ctx, place), "tt22") =~ "Filed as memory report 1"

      written = "#{ctx.turn}, run #{ctx.number}: #{ctx.expression}"
      cited = %{"turn" => ctx.turn, "number" => ctx.number, "expression" => ctx.expression}

      assert [f] = Seshat.memory_filings(ctx.id)
      assert f.looked == [%{"cited" => written, "run" => cited}]

      # Filing runs nothing again and records no run, return, use or weight.
      assert traversal_events(ctx) == runs_before
      assert Traversal.get(ctx.id, ctx.number + 1) == nil
      assert Kumbukumbu.turn_ledger(ctx.id, ctx.key, "tt22") == ledger_before
      assert Kumbukumbu.feedback_used(ctx.id, "tt22") == used_before

      # The report carries none of the place.
      assert [r] = reports(ctx)
      text = Gaia.memory_report_text(r)
      refute text =~ "transcript"
      refute text =~ "run #{ctx.number}"
      refute text =~ "bookmark"

      # report_list shows the filing, and its status.
      list = run(ctx, "memory_report_list", %{}, "tt23")
      assert list =~ "#1 not-found (never_found): the cafe by the lake"
      one = run(ctx, "memory_report_list", %{number: 1}, "tt23")
      assert one =~ "Its status: "

      # The witness reads the place as she cited it, never the run's results.
      assert {:ok, his} = Seshat.memory_filing(ctx.id, 1, ctx.witness)
      assert his.filing.looked == [%{"cited" => written, "run" => cited}]
      refute inspect(his) =~ "the tea was Assam"
      refute inspect(his) =~ "the splat turn's words"

      json = OneiroiWeb.MemoryReportJSON.filing(his.filing)
      assert json.looked == [%{cited: written, named: nil}]

      assert {:ok, %{filing: hers}} = Seshat.memory_filing(ctx.id, 1, ctx.lily)
      assert hers.looked == his.filing.looked
    end

    test "a run made with no turn open is named by its number and expression", ctx do
      {:ok, %{number: n}} =
        Kumbukumbu.traversal_run(
          ctx.id,
          "#{ctx.slug}:bookmark/#{ctx.expected} | #{ctx.slug}:bookmark/*",
          %{session_key: nil, turn_ref: nil, actor: ctx.lily}
        )

      %{expression: e} = Traversal.get(ctx.id, n)

      assert file(ctx, splat_args(ctx, %{run: n, expression: e}), "tt24") =~ "Filed"

      written = "run #{n}: #{e}"
      cited = %{"turn" => nil, "number" => n, "expression" => e}

      assert [%{looked: [%{"cited" => ^written, "run" => ^cited}]}] =
               Seshat.memory_filings(ctx.id)
    end

    test "each run that does not resolve, or is not hers, is refused by name, nothing filed",
         ctx do
      ok = %{"turn" => ctx.turn, "run" => ctx.number, "expression" => ctx.expression}
      refused = &run(ctx, "memory_report", splat_args(ctx, &1), "tt25")

      {:ok, %{number: none}} =
        Kumbukumbu.traversal_run(
          ctx.id,
          "#{ctx.slug}:bookmark/#{ctx.expected} | #{ctx.slug}:bookmark/*",
          %{session_key: nil, turn_ref: nil, actor: ctx.lily}
        )

      :ok =
        Traversal.record_citation_arrivals(
          ctx.id,
          ctx.key,
          "s1",
          %{expression: "arrivals", record: nil},
          ctx.lily
        )

      arrivals = Enum.find(Traversal.on_turn(ctx.id, "s1"), &(&1.origin != "default_context"))

      cases = [
        {"another resident's turn", %{ok | "turn" => "marta:transcript/#{ctx.key}/s1"},
         "is not a turn of hers"},
        {"a turn that is no single turn", %{ok | "turn" => "#{ctx.slug}:transcript/#{ctx.key}/*"},
         "names no single turn"},
        {"a turn she cannot open", %{ok | "turn" => "#{ctx.slug}:transcript/#{ctx.key}/nope"},
         "turn #{ctx.slug}:transcript/#{ctx.key}/nope does not resolve"},
        {"no such number", %{ok | "run" => 9999}, "run of yours has the number 9999"},
        {"a run that is not a splat's",
         %{ok | "run" => arrivals.number, "expression" => arrivals.expression},
         "is not a splat's run"},
        {"the number's run on another turn", %{ok | "run" => none}, "was not made on that turn"},
        {"a turnless run named with no turn, but this one ran on a turn", Map.delete(ok, "turn"),
         "was not made on that turn"},
        {"an expression that differs", %{ok | "expression" => "#{ctx.slug}:bookmark/1"},
         "ran another expression"},
        {"a run that is no number", %{ok | "run" => "one"}, "Not done"}
      ]

      for {what, place, named} <- cases do
        out = refused.(place)
        assert out =~ "Not done", what <> ": " <> out
        assert out =~ named, what <> ": " <> out
      end

      nothing_landed(ctx)
    end
  end

  describe "the privacy rules" do
    test "the boundary check finds a traversal, a citation, a path and the private words" do
      private = [{"the old words", "Lunch with Marta at noon"}, {"a number", "4417"}]

      assert {:boundary, "a traversal" <> _} =
               MemoryReportCheck.check("notes -> letters", private)

      assert {:boundary, b} = MemoryReportCheck.check("see bookmark/12", private)
      assert b =~ "citation"
      assert {:boundary, b} = MemoryReportCheck.check("in design/plan.md", private)
      assert b =~ "path"
      assert {:boundary, b} = MemoryReportCheck.check("it said with Marta at", private)
      assert b =~ "the old words"
      assert {:boundary, b} = MemoryReportCheck.check("the code was 4417", private)
      assert b =~ "a number"
      assert :ok = MemoryReportCheck.check("A name was wrong in a note.", private)
    end

    test "the boundary check finds a traversal in every shape the language writes one (kumbukumbu#148)" do
      for text <- [
            "lily:bookmark/42 | lily:bookmark/*",
            "notes | letters",
            "lily:transcript/abc/t1|lily:bookmark/*",
            "{memory=0.2} lily:bookmark/42",
            "{dir=in, results=3}",
            "{ results = 3, citation=off }",
            "lily:bookmark/*",
            "*:transcript/**",
            "[lily:bookmark/1, lily:bookmark/2] | (lily:bookmark/*)",
            "(lily:bookmark/42) | {citation=all} [lily:bookmark/*, lily:transcript/k/*]"
          ] do
        assert {:boundary, "a traversal"} == MemoryReportCheck.check(text, []), text
      end

      for prose <- [
            "I looked twice (with care) and found nothing.",
            "It was a 5 * 3 kind of day, in a list [the second one].",
            "A **bold** guess, {a brace}."
          ] do
        assert :ok == MemoryReportCheck.check(prose, []), prose
      end
    end

    test "a refused attempt emits nothing, and his correction of hers is only a proposal", ctx do
      path = "design/plan.md"
      {:ok, _} = Seshat.write(ctx.id, path, "On 2026-11-03.\n", ctx.lily)
      {:ok, v} = Seshat.memory_subject_version(ctx.id, path)

      assert {:error, %{kind: :seshat_memory_args}} =
               Seshat.memory_report(
                 ctx.id,
                 %{
                   "kind" => "correction",
                   "subject" => path,
                   "old" => "2026-11-03",
                   "new" => "x",
                   "reason" => "date",
                   "account" => "Off."
                 },
                 ctx.witness,
                 nil
               )

      assert {:error, %{kind: :seshat_memory_private_words}} =
               Seshat.memory_report(
                 ctx.id,
                 %{
                   "kind" => "correction",
                   "subject" => path,
                   "version" => v,
                   "old" => "2026-11-03",
                   "new" => "2026-11-04",
                   "reason" => "date",
                   "account" => "It said 2026-11-03."
                 },
                 ctx.witness,
                 nil
               )

      assert {:error, :stream_not_found} =
               Oneiroi.EventStore.read_stream_forward("memory-reports-" <> ctx.id)

      assert {:error, %{kind: :seshat_memory_not_yours}} =
               Seshat.memory_report(
                 ctx.id,
                 %{
                   "kind" => "not_found",
                   "what" => "x",
                   "looked_named" => ["y"],
                   "reason" => "never_found",
                   "account" => "z"
                 },
                 ctx.witness,
                 nil
               )

      assert {:ok, %{proposed: 1}} =
               his(ctx, %{
                 "subject" => path,
                 "version" => v,
                 "old" => "2026-11-03",
                 "new" => "2026-11-04",
                 "reason" => "date",
                 "account" => "Off by a day."
               })

      assert read_file(ctx, path) == "On 2026-11-03.\n"
      assert reports(ctx) == []

      assert run(ctx, "memory_report_answer", %{number: 1, accept: true}, "ta") =~ "Accepted"
      assert read_file(ctx, path) =~ "On 2026-11-04."
      assert [%{proposal: 1, notice_to: "witness"}] = Seshat.memory_filings(ctx.id)
      # The report's words are his: he is its reporter.
      assert [%{author_kind: "witness"}] = reports(ctx)
    end

    test "a write of his to a document of hers tells her, once, until she opens it", ctx do
      path = "writing/draft.md"
      {:ok, _} = Seshat.write(ctx.id, path, "Mine.\n", ctx.lily)
      {:ok, _} = Seshat.write(ctx.id, path, "Mine, and his line.\n", ctx.witness)

      assert [%{id: "write:1", kind: "write", path: ^path, read_at: nil}] =
               Seshat.memory_notices(ctx.id, "resident")

      assert [%{kind: "memory_notice", ref: "write:1"}] =
               Enum.filter(WaitingOnHer.list(ctx.id), &(&1.kind == "memory_notice"))

      assert run(ctx, "memory_report_list", %{notice: "write:1"}, "tw") =~ "open"
      assert [%{read_at: %DateTime{}}] = Seshat.memory_notices(ctx.id, "resident")
    end

    test "the door is not report_file, and reaches no triage letter", ctx do
      spec = Tools.Runtime.spec("memory_report")
      assert spec.description =~ "report_file"
      assert spec.description =~ "Not this door"

      file(
        ctx,
        %{
          kind: "not_found",
          what: "x",
          looked_named: ["searched"],
          reason: "never_found",
          account: "Nothing turned up."
        },
        "tr"
      )

      assert [%{kind: "memory_report"}] = reports(ctx)
      assert Kumbukumbu.letters(ctx.id) == []
    end
  end

  describe "per-filing consent (seshat/memory_reports#11)" do
    defp his_consent(c) do
      args = %{"number" => 1, "decision" => "give"}
      assert {:ok, %{confirm: code}} = Seshat.memory_consent(c.id, args, c.witness, nil)

      assert {:ok, _} =
               Seshat.memory_consent(c.id, Map.put(args, "confirm", code), c.witness, nil)
    end

    defp consent_bell(c), do: Enum.filter(NeedsYou.list(c.id), &(&1.kind == "memory_consent"))

    test "8a. one ask on his bell, held through quiet hours and pushed once across restart and a fresh ask",
         c do
      endpoint = "https://web.push.apple.com/#{c.id}"
      :ok = Gaia.subscribe_push(c.account, endpoint, c.witness)
      now = Clock.now()
      hhmm = fn t -> t |> DateTime.to_time() |> Time.to_string() |> String.slice(0, 5) end

      :ok =
        Oneiroi.Sunna.set_quiet_hours(
          c.id,
          hhmm.(now),
          hhmm.(DateTime.add(now, 2, :hour)),
          c.witness
        )

      say(c, c.key, "old", "Private detail")
      :ok = Kumbukumbu.tag_domain(c.id, c.key, "old", nil, "recovery", c.witness)
      assert file(c, miss("transcript/#{c.key}#old"), "filing") =~ "memory report 1"

      args = %{action: "report_consent", decision: "ask", number: 1}
      first = move(c, args, "asking")
      assert first =~ "First asked on"
      assert [entry] = consent_bell(c)
      assert entry.about == %{filing: 1, kind: "not_found"}
      assert entry.screen == "records"
      assert {:ok, []} = NeedsYouPushWorker.push(c.id, c.account)
      Clock.Fake.advance(2 * 3600 + 60)

      assert {:ok, [%{"kind" => "memory_consent", "ref" => ref}]} =
               NeedsYouPushWorker.push(c.id, c.account)

      assert ref == entry.ref
      assert eventually(fn -> endpoint in Gaia.Push.Fake.sent() end)

      :ok = Aggregate.shutdown(Oneiroi.Commanded, MemoryReportLedger, "memory-reports-" <> c.id)
      assert move(c, args, "asking") == first
      Clock.Fake.advance(86_400)
      configure(%{{:brain, :tool_grammar} => :verbs})

      assert {^first, _} =
               Tools.execute(
                 "consent_filing",
                 ~s|{"target":"filing/1","decision":"ask"}|,
                 turn(c, "tomorrow")
               )

      assert [%{ref: ^ref}] = consent_bell(c)
      assert {:ok, []} = NeedsYouPushWorker.push(c.id, c.account)
      assert Enum.count(Gaia.Push.Fake.sent(), &(&1 == endpoint)) == 1
      his_consent(c)
      assert consent_bell(c) == []
    end

    test "13. triage_list adds exactly one line and never any private text, citation or owner state",
         c do
      triage = Fixtures.resident!(Fixtures.account!())
      configure(%{{:gaia, :triage_resident} => triage.slug})

      reader = %{
        resident_id: triage.id,
        resident: Actor.new(:resident, triage.id),
        session_key: "desk",
        turn_ref: "read",
        started_at: Clock.now()
      }

      list = fn -> Tools.run("triage_list", "{}", reader) end

      say(c, c.key, "private", "Her words")
      assert file(c, miss("transcript/#{c.key}#private"), "filing") =~ "memory report 1"
      original = list.()
      assert original =~ "I missed a detail."
      refute original =~ "missing cup"
      refute original =~ "tried notes"
      refute original =~ c.key
      his_consent(c)
      assert list.() == original
      args = %{action: "report_consent", decision: "give", number: 1}
      preview = move(c, args, "preview")
      assert preview =~ "cannot unread"
      [_, code] = Regex.run(~r/confirm: "([^"]+)"/, preview)
      assert move(c, Map.put(args, :confirm, code), "give") =~ "consented"
      shown = original <> "\nA consented private part is on the operator's screen."
      assert list.() == shown
      assert {^shown, _} = Tools.execute("platform", ~s|{"action":"triage_list"}|, reader)
      configure(%{{:gaia, :triage_resident} => triage.slug, {:brain, :tool_grammar} => :verbs})
      assert {^shown, _} = Tools.execute("list_triage", "{}", reader)
      configure(%{{:gaia, :triage_resident} => triage.slug, {:brain, :tool_grammar} => :nouns})
      assert move(c, %{args | decision: "revoke"}, "stop") =~ "revoked"
      assert list.() == original
      assert Kumbukumbu.letters(triage.id) == []
    end

    test "a foreign label blocks both parties until reclassified, and retagging the filing turn closes the release",
         c do
      day = Oneiroi.Sunna.today(c.id).day
      stranger = %{"person" => "resident:" <> Ecto.UUID.generate(), "domain" => "duet"}

      {:ok, _} =
        Seshat.journal_add(c.id, day, "note", "A private entry.", nil, nil, c.lily, %{
          labels: [c.recovery, stranger]
        })

      say(c, c.key, "filing", "I could not find it")
      assert file(c, miss("journal/#{day}#1"), "filing") =~ "memory report 1"
      attrs = %{"number" => 1, "decision" => "give"}

      for actor <- [c.lily, c.witness] do
        assert {:error, e} = Seshat.memory_consent(c.id, attrs, actor, nil)
        assert e.details[:named] =~ "outside this dyad"
        assert e.details[:named] =~ "journal/#{day}#1"

        assert e.details[:named] =~
                 if(actor == c.lily, do: "record_classify", else: "Propose a domain")
      end

      assert hd(Seshat.memory_filings(c.id)).consents == []
      class = {"account:" <> c.account, "recovery"}
      :ok = Kumbukumbu.classify_record(c.id, "journal", "#{day}/1", class, "corrected", c.lily)
      his_consent(c)
      assert Seshat.memory_consented?("#{c.id}:1")
      :ok = Kumbukumbu.tag_domain(c.id, c.key, "filing", "resident:" <> c.id, "duet", c.lily)
      refute Seshat.memory_consented?("#{c.id}:1")
    end

    test "a blocked ask names the turn, file and journal remedies in the calling grammar", c do
      path = "design/notes.md"
      {:ok, _} = Seshat.write(c.id, path, "Private words.", c.lily)

      {:ok, _} =
        Seshat.journal_add(c.id, nil, "note", "My notes.", nil, nil, c.lily, %{
          session_key: c.key,
          turn_ref: "old",
          labels: [c.recovery]
        })

      day = Oneiroi.Sunna.today(c.id).day
      say(c, c.key, "filing", "Filed here")
      :ok = Kumbukumbu.tag_domain(c.id, c.key, "filing", nil, "recovery", c.witness)

      attrs = Map.put(miss(nil), :looked_cited, [path, "journal/#{day}#1"])
      assert file(c, attrs, "filing") =~ "memory report 1"
      Fixtures.declare_domains!(c.id, c.account, ~w(duet))

      family = move(c, %{action: "report_consent", number: 1, decision: "ask"}, "ask")
      assert family =~ ~s|memory (action: "domain_tag"|
      assert family =~ ~s|document (action: "classify"|
      assert family =~ ~s|memory (action: "record_classify", kind: "journal", id: "#{day}/1"|

      configure(%{{:brain, :tool_grammar} => :verbs})

      {verb, _} =
        Tools.execute(
          "consent_filing",
          ~s|{"target":"filing/1","decision":"ask"}|,
          turn(c, "ask")
        )

      assert verb =~ ~s|classify(target: "transcript/|
      assert verb =~ ~s|classify(target: "journal/#{day}/1"|
      assert length(String.split(verb, "classify(target:")) == 4
      refute verb =~ "action:"
      assert consent_bell(c) == []
      assert hd(Seshat.memory_filings(c.id)).consents == []
    end

    defp his_filing(c) do
      path = "human/andrew/note.md"

      {:ok, _} =
        Seshat.write(c.id, path, "The memory (action: \"report_answer\") example.", c.witness)

      {:ok, version} = Seshat.memory_subject_version(c.id, path)

      assert {:ok, %{filed: true}} =
               his(c, %{
                 "subject" => path,
                 "version" => version,
                 "old" => ~s|memory (action: "report_answer")|,
                 "new" => "new example",
                 "reason" => "name",
                 "account" => "I mixed up a name."
               })
    end

    for grammar <- [:nouns, :verbs] do
      @grammar grammar
      test "#{grammar} consent answers an ask without moving an effect and previews stored words unchanged",
           c do
        his_filing(c)
        ask = %{"decision" => "ask", "number" => 1}
        assert {:ok, _} = Seshat.memory_consent(c.id, ask, c.witness, nil)
        assert [%{about: %{filing: 1}}] = consent_waiting(c)
        assert {notice, through} = WaitingOnHer.untold(c.id, nil)
        assert notice =~ "report_consent"
        assert Tools.respell(notice) =~ "consent_filing"
        assert WaitingOnHer.untold(c.id, through) == nil

        configure(%{{:brain, :tool_grammar} => @grammar})

        call = fn decision, extra ->
          {name, args} =
            case @grammar do
              :nouns -> {"memory", %{action: "report_consent", number: 1}}
              :verbs -> {"consent_filing", %{target: "filing/1"}}
            end

          args = args |> Map.put(:decision, decision) |> Map.merge(extra)
          {answer, _} = Tools.execute(name, Jason.encode!(args), turn(c, decision))
          answer
        end

        assert call.("decline", %{confirm: "bad"}) =~ "confirm"
        assert call.("withdrawal", %{}) =~ "decision"
        assert call.("give", %{extra: "bad"}) =~ "extra"
        assert call.("decline", %{}) =~ "said no"
        assert consent_waiting(c) == []
        assert run(c, "memory_report_list", %{number: 1}, "list") =~ "said no"
        preview = call.("give", %{})
        assert preview =~ ~s|memory (action: "report_answer")|
        [_, code] = Regex.run(~r/confirm: "([^"]+)"/, preview)
        assert call.("give", %{confirm: code}) =~ "consented"
        assert call.("withdraw", %{}) =~ "decision"
        assert call.("revoke", %{}) =~ "revoked"
        assert events(c) == []
      end
    end

    defp consent_waiting(c),
      do: Enum.filter(WaitingOnHer.list(c.id), &(&1.kind == "memory_consent"))
  end
end
