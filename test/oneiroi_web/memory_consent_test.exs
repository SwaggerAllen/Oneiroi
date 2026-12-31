defmodule OneiroiWeb.MemoryConsentTest do
  @moduledoc "The release boundary on both operator payloads (seshat/memory_reports#11, gaia#91)."
  use OneiroiWeb.ConnCase, async: true

  use ExUnitProperties

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian.Repos

  setup do
    Process.put(Gaia.Door, "consent-door-#{System.unique_integer([:positive])}")
    Process.put(Gaia.Feedbacks, "consent-reports-#{System.unique_integer([:positive])}")
    operator = Fixtures.account!()
    assert Gaia.operator?(operator.id)
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    id = resident.id
    him = Actor.new(:witness, account.id)
    :ok = Gaia.name_witness(account.id, "Andrew", him)
    Fixtures.declare_domains!(id, account.id, ~w(recovery duet secrets))
    {:ok, key} = Kumbukumbu.main_session(id, account.id, him)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(id)
    on_exit(fn -> File.rm_rf!(dir) end)

    {:ok,
     id: id,
     slug: resident.slug,
     him: him,
     her: Actor.new(:resident, id, "fake/model"),
     key: key,
     witness: token(him),
     op: token(Actor.new(:witness, operator.id)),
     page: "/v1/residents/#{id}/memory-reports/1"}
  end

  defp token(actor) do
    {:ok, token, _} = Gaia.issue_token(actor.id, "consent", actor)
    token
  end

  defp as(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)
  defp read(token, path), do: as(token) |> get(path) |> json_response(200)
  defp page(c), do: read(c.witness, c.page)["filing"]["consent"]
  defp turn(c), do: %{session_key: c.key, turn_ref: "filed"}

  defp cite(c, ref, domain) do
    tag(c, ref, domain)
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        c.id,
        c.key,
        ref,
        at,
        [%{role: :assistant, content: "behind the citation #{ref}", sent_at: at, actor: c.her}],
        c.her
      )

    "transcript/#{c.key}##{ref}"
  end

  defp tag(c, ref, domain) do
    person = if domain == "duet", do: "resident:" <> c.id
    :ok = Kumbukumbu.tag_domain(c.id, c.key, ref, person, domain, c.him)
  end

  defp book(c, domain) do
    cite(c, "anchor", domain)

    {:ok, 1} =
      Kumbukumbu.add_bookmark(
        c.id,
        %{
          session_key: c.key,
          anchor_ref: "anchor",
          line: "a bookmark",
          summary: "a summary",
          turns_back: 1,
          anchor_at: Clock.now()
        },
        c.her
      )

    "bookmark/1"
  end

  defp journal(c, domain) do
    label = %{"person" => "account:" <> c.him.id, "domain" => domain}

    {:ok, _} =
      Seshat.journal_add(c.id, nil, "note", "private entry", nil, nil, c.her, %{labels: [label]})

    "journal/#{Oneiroi.Sunna.today(c.id).day}#1"
  end

  defp attrs(places),
    do: %{
      kind: "not_found",
      what: "missing marigold",
      looked_named: ["my handwritten search"],
      looked_cited: places,
      reason: "never_found",
      account: "I missed a detail."
    }

  defp file(c, places, domain \\ nil) do
    tag(c, "filed", domain)
    args = attrs(places)
    {:ok, %{preview: p}} = Seshat.memory_report(c.id, args, c.her, turn(c))

    {:ok, %{filed: true}} =
      Seshat.memory_report(c.id, Map.put(args, :confirm, p.confirm), c.her, turn(c))
  end

  defp recovery(c), do: file(c, [cite(c, "place", "recovery")], "recovery")

  defp decide(c, args, status \\ 200),
    do: as(c.witness) |> post(c.page <> "/consent", args) |> json_response(status)

  defp give(c) do
    preview = decide(c, %{decision: "give"})
    decide(c, %{decision: "give", confirm: preview["confirm"]})
    preview
  end

  defp her(c, decision, extra \\ %{}),
    do:
      Seshat.memory_consent(
        c.id,
        Map.merge(%{"number" => 1, "decision" => decision}, extra),
        c.her,
        turn(c)
      )

  defp hers(c) do
    {:ok, p} = her(c, "give")
    {:ok, _} = her(c, "give", %{"confirm" => p.confirm})
  end

  defp operator(c) do
    [row] = read(c.op, "/v1/platform/feedback")
    opened = read(c.op, "/v1/platform/feedback/#{row["number"]}")
    assert Map.delete(opened, "failures") == row
    refute Jason.encode!(opened) =~ "behind the citation"
    row
  end

  defp hidden(c) do
    row = operator(c)
    refute get_in(row, ["consent", "body"])

    for word <- [
          "missing marigold",
          "handwritten",
          "transcript/",
          "bookmark/",
          "journal/",
          "recovery",
          "secrets",
          "duet"
        ] do
      refute Jason.encode!(row) =~ word
    end

    row
  end

  @domains ~w(recovery secrets duet)
  @parties [:resident, :witness]

  property "only matching live grants release a preview, and private decisions cannot change the operator view",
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

    check all(
            domains <- list_of(member_of([nil | @domains]), min_length: 1, max_length: 4),
            blocked <- frequency([{4, constant(false)}, {1, constant(true)}]),
            acts <- consent_acts(),
            max_runs: 20
          ) do
      domains = if blocked, do: ["retired" | domains], else: domains
      model = paired_filings(c, Enum.uniq(domains))
      check_views(c, reader, model)

      acts
      |> Enum.with_index()
      |> Enum.reduce(model, fn {act, i}, model ->
        next = perform(c, model, act, %{turn(c) | turn_ref: "decision-#{i}"})
        check_views(c, reader, next)
        next
      end)
    end
  end

  defp consent_acts do
    party = member_of(@parties)
    domain = member_of([nil, "retired" | @domains])

    act =
      frequency([
        {4, tuple({constant(:give), party})},
        {4, tuple({member_of([:revoke, :ask, :decline, :bad_confirm]), party})},
        {2, tuple({constant(:tag), integer(0..4), domain})}
      ])

    gen all(
          acts <- list_of(act, min_length: 4, max_length: 7),
          extra <- member_of([nil | @domains]),
          at <- integer(0..length(acts))
        ) do
      List.insert_at(acts, at, {:found, extra})
    end
  end

  # A fresh feedback stream bounds the list reads across runs and shrinks.
  # The pair shares its citations. Distinct search words prevent filing deduplication.
  defp paired_filings(c, domains) do
    run = System.unique_integer([:positive])
    Process.put(Gaia.Feedbacks, "consent-pair-#{run}")
    refs = Enum.with_index(domains, fn _, i -> "place-#{run}-#{i}" end)

    places =
      with_domains(c, domains, fn ->
        Enum.zip_with(refs, domains, &cite(c, &1, &2))
      end)

    # Capturing the places changed the session’s current domain.
    tag(c, "filed", nil)

    numbers =
      for suffix <- ["full", "filtered"] do
        args = %{attrs(places) | what: "missing marigold #{suffix}"}
        {:ok, %{preview: p}} = Seshat.memory_report(c.id, args, c.her, turn(c))

        {:ok, %{filing: f}} =
          Seshat.memory_report(c.id, Map.put(args, :confirm, p.confirm), c.her, turn(c))

        f.number
      end

    [filtered, full] = read(c.op, "/v1/platform/feedback")
    assert Map.delete(full, "number") == Map.delete(filtered, "number")
    refute Map.has_key?(full, "consent")

    %{
      numbers: numbers,
      refs: refs,
      domains: domains,
      addition: [],
      grants: %{},
      rows: [filtered, full]
    }
  end

  # A tag must be declared when written. Retire its declaration before any read.
  defp with_domains(c, domains, fun) do
    if "retired" in domains, do: Fixtures.declare_domains!(c.id, c.him.id, ["retired" | @domains])
    result = fun.()
    if "retired" in domains, do: Fixtures.declare_domains!(c.id, c.him.id, @domains)
    result
  end

  defp perform(c, m, {:tag, index, domain}, _) do
    index = rem(index, length(m.refs))
    with_domains(c, [domain], fn -> tag(c, Enum.at(m.refs, index), domain) end)
    %{m | domains: List.replace_at(m.domains, index, domain)}
  end

  defp perform(c, m, {:found, domain}, t) do
    found = cite(c, "found-#{hd(m.numbers)}", domain)

    for n <- m.numbers do
      args = %{"number" => n, "move" => "report_found", "found" => found}
      {:ok, p} = Seshat.memory_move(c.id, args, c.her, t)
      {:ok, _} = Seshat.memory_move(c.id, Map.put(args, "confirm", p.confirm), c.her, t)
    end

    %{m | addition: [domain]}
  end

  defp perform(c, m, {action, party}, t) do
    actor = if party == :resident, do: c.her, else: c.him

    decide = fn n, args ->
      Seshat.memory_consent(c.id, Map.put(args, "number", n), actor, t)
    end

    [full, _] = m.numbers
    domains = m.domains ++ m.addition

    case action do
      :give ->
        if "retired" not in domains and party in owners(domains) do
          grant_preview(m, party, decide)
        else
          assert {:error, %{kind: :seshat_memory_consent_refused}} =
                   decide.(full, %{"decision" => "give"})

          m
        end

      :revoke ->
        for n <- m.numbers, do: decision_result(decide.(n, %{"decision" => "revoke"}))
        %{m | grants: Map.drop(m.grants, [{0, party}, {1, party}])}

      :bad_confirm ->
        assert {:error, %{kind: :seshat_memory_consent_refused}} =
                 decide.(full, %{"decision" => "give", "confirm" => "wrong"})

        m

      _ ->
        decision_result(decide.(full, %{"decision" => Atom.to_string(action)}))
        m
    end
  end

  defp decision_result({:ok, _}), do: :ok
  defp decision_result({:error, %{kind: :seshat_memory_consent_refused}}), do: :ok

  defp grant_preview(m, party, decide) do
    previews =
      for n <- m.numbers do
        {:ok, preview} = decide.(n, %{"decision" => "give"})
        assert preview.body =~ "missing marigold"
        refute preview.body =~ "behind the citation"
        assert String.contains?(preview.body, "Where it turned up:") == (m.addition != [])
        {:ok, _} = decide.(n, %{"decision" => "give", "confirm" => preview.confirm})
        preview.body
      end

    %{m | grants: Map.put_new(m.grants, {length(m.addition), party}, previews)}
  end

  defp owners(domains) do
    case Enum.reject(domains, &is_nil/1) do
      [] ->
        @parties

      private ->
        for domain <- private, uniq: true, do: if(domain == "duet", do: :resident, else: :witness)
    end
  end

  # Recount each revision independently. A partial addition leaves the
  # original eligible, and a revocation removed both grants.
  defp expected_bodies(m) do
    Enum.find_value(length(m.addition)..0//-1, fn revision ->
      domains = m.domains ++ Enum.take(m.addition, revision)

      unless "retired" in domains, do: unanimous_preview(m.grants, revision, owners(domains))
    end)
  end

  defp unanimous_preview(grants, revision, owners) do
    case Enum.uniq(Enum.map(owners, &grants[{revision, &1}])) do
      [previews] -> previews
      _ -> nil
    end
  end

  defp check_views(c, reader, m) do
    bodies = expected_bodies(m)
    [filtered, full] = rows = read(c.op, "/v1/platform/feedback")

    for {row, base, body} <- Enum.zip([rows, m.rows, Enum.reverse(bodies || [nil, nil])]) do
      detail = read(c.op, "/v1/platform/feedback/#{row["number"]}")
      assert detail == Map.put(row, "failures", [])
      assert Map.delete(row, "consent") == base
      assert row["consent"]["body"] == body
      public = Jason.encode!(update_in(detail, ["consent"], &Map.delete(&1 || %{}, "body")))

      refute String.contains?(public, [
               "marigold",
               "handwritten",
               "transcript/",
               c.key,
               "behind the citation"
             ])
    end

    assert comparable(full) == comparable(filtered)
    line = if bodies, do: "\nA consented private part is on the operator's screen.", else: ""

    expected =
      Enum.map_join(m.rows, "\n\n", fn row ->
        "##{row["number"]} memory_report, #{row["status"]}, from resident #{c.id}:\n" <>
          row["memory"]["text"] <> line
      end)

    assert Tools.run("triage_list", "{}", reader) == expected
  end

  # Normalize only the pair’s filing identifiers, after checking the raw snapshots.
  defp comparable(row) do
    row = Map.delete(row, "number")

    if row["consent"]["body"] do
      update_in(
        row,
        ["consent", "body"],
        &String.replace(&1, "marigold full", "marigold filtered")
      )
    else
      row
    end
  end

  test "1 recovery owner consents from Records, operator list and detail carry the labelled snapshot",
       c do
    recovery(c)
    before = hidden(c)
    p = give(c)
    row = operator(c)
    assert Map.delete(row, "consent") == before
    assert row["consent"]["text"] =~ "Andrew — consented since"
    assert row["consent"]["body"] == p["body"]
    assert p["body"] =~ "missing marigold"
    assert p["body"] =~ "Reason: never found"
    refute Jason.encode!(read(c.witness, "/v1/me/feedback")) =~ "marigold"
  end

  test "2 unconsented operator JSON has only the report", c do
    recovery(c)
    refute Map.has_key?(hidden(c), "consent")
  end

  test "3 revocation closes the shown period and stale retries never reopen it", c do
    recovery(c)
    p = give(c)
    from = DateTime.to_iso8601(Clock.now())
    Clock.Fake.advance(86_400)
    decide(c, %{decision: "revoke"})
    decide(c, %{decision: "revoke"})
    decide(c, %{decision: "give", confirm: p["confirm"]})
    assert hidden(c)["consent"]["text"] =~ "revoked on"
    assert page(c)["text"] =~ "Shown from #{from} to #{DateTime.to_iso8601(Clock.now())}"
    assert length(hd(Seshat.memory_filings(c.id)).consents) == 2
  end

  @dates "Dates follow consent decisions, but changes in classification, domain or owner can start or stop showing in between without a recorded date."

  defp histories(c) do
    reader =
      Map.merge(turn(c), %{resident_id: c.id, resident: c.her, slug: c.slug, audience: nil})

    hers = Tools.run("memory_report_list", ~s({"number":1}), reader)
    assert hers =~ "Consent:"
    Oban.drain_queue(queue: :sima_qian_records)
    copy = Repos.text({:resident, c.id}, "records/memory-consents/1.md")
    assert copy =~ "witness consented"
    refute copy =~ "marigold"
    [hers, page(c)["text"], copy]
  end

  defp shown_after_reclassification(c) do
    file(c, [cite(c, "place", "duet")], "recovery")
    give(c)
    hidden(c)
    Clock.Fake.advance(86_400)
    tag(c, "place", "recovery")
    assert operator(c)["consent"]["body"] =~ "marigold"
    assert page(c)["text"] =~ "Shown under the current classifications"
    Clock.Fake.advance(86_400)
  end

  @tag :periods
  test "revoking after reclassification keeps the showing with an unknown start", c do
    shown_after_reclassification(c)
    decide(c, %{decision: "revoke"})
    hidden(c)

    for text <- histories(c) do
      assert text =~
               "Shown until #{DateTime.to_iso8601(Clock.now())}. The start date was not kept."

      assert text =~ @dates
    end
  end

  @tag :periods
  test "restoring an undeclared domain qualifies the consent dates", c do
    recovery(c)
    give(c)
    assert operator(c)["consent"]["body"]
    Fixtures.declare_domains!(c.id, c.him.id, ~w(duet))
    assert hidden(c)["consent"]["text"] =~ "Withheld:"
    Fixtures.declare_domains!(c.id, c.him.id, ~w(recovery duet))
    assert operator(c)["consent"]["body"]

    for text <- histories(c) do
      assert text =~ @dates
      assert text =~ "Shown"
      refute text =~ "Currently withheld"
    end
  end

  @tag :periods
  test "reclassifying back between decisions makes no claim the part was never shown", c do
    shown_after_reclassification(c)
    tag(c, "place", "duet")
    hidden(c)

    for text <- histories(c) do
      refute text =~ ~r/never shown|never been shown|was not shown|has not been shown/i
    end
  end

  test "a late projection cannot return a revoked snapshot on either operator route", c do
    recovery(c)
    give(c)
    [before] = Seshat.memory_filings(c.id)
    decide(c, %{decision: "revoke"})

    # Reproduce the interval between an append and the eventual fold.
    [afterwards] = Seshat.memory_filings(c.id)

    Oneiroi.Scope.resident(c.id, fn ->
      afterwards
      |> Ecto.Changeset.change(consents: before.consents)
      |> Oneiroi.Repo.update!()
    end)

    hidden(c)
    refute Seshat.memory_consented?("#{c.id}:1")
  end

  test "4 non-owner refused by name and nothing recorded", c do
    recovery(c)
    assert {:error, e} = her(c, "give")
    assert e.details[:named] =~ "Andrew"
    assert hd(Seshat.memory_filings(c.id)).consents == []
  end

  test "5 duet and secrets need both owners, her revocation stops both operator payloads", c do
    file(c, [cite(c, "place", "duet"), journal(c, "secrets")])
    give(c)
    hidden(c)
    hers(c)
    assert operator(c)["consent"]["body"] =~ "journal/"
    {:ok, _} = her(c, "revoke")
    hidden(c)
  end

  test "5a three domains, two people, one grant each and the other grant survives revocation",
       c do
    file(c, [book(c, "duet"), cite(c, "turn", "recovery"), journal(c, "secrets")])
    give(c)
    assert hidden(c)["consent"]["text"] =~ "outstanding"
    assert page(c)["text"] =~ "Andrew — consented"
    hers(c)
    body = operator(c)["consent"]["body"]
    assert body =~ "bookmark/1"
    decide(c, %{decision: "revoke"})
    assert hidden(c)["consent"]["text"] =~ "Andrew — revoked"
    assert page(c)["text"] =~ "consented since"
    give(c)
    assert operator(c)["consent"]["body"] == body
  end

  test "5b a housemate’s citation cannot be filed or asked about", c do
    assert {:error, e} = Seshat.memory_report(c.id, attrs(["iris:bookmark/1"]), c.her, turn(c))
    assert e.details[:named] =~ "another resident"
    assert Seshat.memory_filings(c.id) == []
    assert Seshat.memory_consent_asks(c.id, "witness") == []
  end

  test "6 preview warns before confirmation and only the exact body travels", c do
    recovery(c)
    p = decide(c, %{decision: "give"})
    assert p["text"] =~ "cannot unread"
    assert p["text"] =~ "name and state"
    error = decide(c, %{decision: "give", confirm: "wrong"}, 422)["error"]
    assert error["remedy"] =~ "consent"
    refute error["remedy"] =~ "filed"
    hidden(c)
    decide(c, %{decision: "give", confirm: p["confirm"]})
    assert operator(c)["consent"]["body"] == p["body"]
  end

  test "7 the common room requires both parties", c do
    file(c, [])
    hers(c)
    hidden(c)
    give(c)
    assert operator(c)["consent"]["body"] =~ "handwritten"
  end

  test "8 asking a non-owner names the owner and rings no bell", c do
    file(c, [cite(c, "place", "duet")])
    assert {:error, e} = her(c, "ask")
    assert e.details[:named] =~ "Consent needed from"
    assert Seshat.memory_consent_asks(c.id, "witness") == []
    assert hd(Seshat.memory_filings(c.id)).consents == []
  end

  test "9 report, triage letters, domain policy and audience delivery never change", c do
    triage = Fixtures.resident!(Fixtures.account!())
    configure(%{{:gaia, :triage_resident} => triage.slug})
    recovery(c)
    audience = Kumbukumbu.audience("household", c.him.id)

    snapshot = fn ->
      {Gaia.memory_report("#{c.id}:1"), Kumbukumbu.letters(triage.id),
       AgathosDaimon.contract(c.id), Kumbukumbu.delivery_check(c.id, c.key, "filed", audience)}
    end

    before = snapshot.()
    give(c)
    operator(c)
    assert snapshot.() == before
    decide(c, %{decision: "revoke"})
    assert snapshot.() == before
  end

  defp move(c, move, extra) do
    Seshat.memory_move(c.id, Map.merge(%{"number" => 1, "move" => move}, extra), c.her, turn(c))
  end

  defp add_found(c) do
    args = %{"found" => book(c, "duet")}
    {:ok, p} = move(c, "report_found", args)
    {:ok, _} = move(c, "report_found", Map.put(args, "confirm", p.confirm))
  end

  test "10 the old snapshot stays shown and the addition needs fresh grants", c do
    recovery(c)
    p = give(c)
    add_found(c)
    assert operator(c)["consent"]["body"] == p["body"]
    assert page(c)["text"] =~ "separate consent"
    give(c)
    assert operator(c)["consent"]["body"] == p["body"]
    hers(c)
    assert operator(c)["consent"]["body"] =~ "bookmark/1"
  end

  test "an addition invalidates a pending preview and allows exactly one new ask", c do
    recovery(c)
    assert {:ok, original} = her(c, "ask")
    assert [%{ref: ref}] = Seshat.memory_consent_asks(c.id, "witness")
    decide(c, %{decision: "decline"})
    assert Seshat.memory_consent_asks(c.id, "witness") == []
    assert {:ok, ^original} = her(c, "ask")
    assert page(c)["text"] =~ "said no"
    p = decide(c, %{decision: "give"})
    add_found(c)
    decide(c, %{decision: "give", confirm: p["confirm"]}, 422)
    assert {:ok, second} = her(c, "ask")
    assert {:ok, ^second} = her(c, "ask")
    assert [%{ref: other}] = Seshat.memory_consent_asks(c.id, "witness")
    refute ref == other
    hidden(c)
    give(c)
    hidden(c)
    assert Seshat.memory_consent_asks(c.id, "witness") == []
  end

  test "the platform cannot ask or grant and a foreign actor is refused", c do
    recovery(c)

    for actor <- [Actor.platform(), Actor.new(:resident, c.him.id), Actor.new(:witness, c.id)],
        decision <- ~w(ask give) do
      assert {:error, _} =
               Seshat.memory_consent(c.id, %{"number" => 1, "decision" => decision}, actor, nil)
    end

    assert hd(Seshat.memory_filings(c.id)).consents == []
  end

  test "11 withdrawing an effect and revoking consent are independent", c do
    recovery(c)
    add_found(c)
    give(c)
    hers(c)
    row = operator(c)
    assert row["consent"]["body"]
    assert decide(c, %{decision: "withdraw"}, 422)["error"]["meaning"] =~ "revoke"
    assert operator(c) == row
    {:ok, _} = move(c, "withdraw", %{})
    assert operator(c) == row
    effect = read(c.witness, c.page)["effect"]
    decide(c, %{decision: "revoke"})
    hidden(c)
    assert read(c.witness, c.page)["effect"] == effect
  end

  test "12 a cited recovery turn in the common room travels literally and never opens", c do
    citation = cite(c, "turn", "recovery")
    file(c, [citation])
    give(c)
    assert operator(c)["consent"]["body"] =~ citation
  end

  test "12a all blockers named at once and cleared by tagging and classification", c do
    path = "design/notes.md"
    {:ok, _} = Seshat.write(c.id, path, "a document", c.her)
    file(c, [path, cite(c, "place", "recovery")], "secrets")
    Fixtures.declare_domains!(c.id, c.him.id, ~w(recovery duet))
    refusal = decide(c, %{decision: "give"}, 422) |> Jason.encode!()

    for text <- [refusal, page(c)["text"]] do
      for piece <- [
            "filing turn",
            "secrets",
            "ask her to tag",
            path,
            "unclassified",
            "Propose a domain"
          ],
          do: assert(text =~ piece)

      refute text =~ "domain_tag"
      refute text =~ "use classify"
    end

    refute refusal =~ "#place"
    assert {:error, _} = her(c, "ask")
    assert hd(Seshat.memory_filings(c.id)).consents == []
    tag(c, "filed", "recovery")
    {:ok, _} = Seshat.classify(c.id, path, "account:" <> c.him.id, "recovery", "mine", c.her)
    give(c)
    assert operator(c)["consent"]["body"] =~ path
  end

  test "reclassification after consent closes list and detail, undeclared domains fail closed",
       c do
    path = "design/notes.md"
    {:ok, _} = Seshat.write(c.id, path, "a document", c.her)
    {:ok, _} = Seshat.classify(c.id, path, "account:" <> c.him.id, "recovery", "his", c.her)
    file(c, [path])
    give(c)
    assert operator(c)["consent"]["body"] =~ path
    {:ok, _} = Seshat.classify(c.id, path, "resident:" <> c.id, "duet", "hers", c.her)
    assert hidden(c)["consent"]["text"] =~ "Withheld:"
    assert page(c)["text"] =~ "Currently withheld"
    hers(c)
    assert operator(c)["consent"]["body"] =~ path
    Fixtures.declare_domains!(c.id, c.him.id, ~w(recovery))
    assert hidden(c)["consent"]["text"] =~ "Withheld:"
  end

  test "a change of owners can also withhold a partial grant before the first showing", c do
    file(c, [])
    give(c)
    refute hidden(c)["consent"]["text"] =~ "Withheld:"
    tag(c, "filed", "duet")
    assert hidden(c)["consent"]["text"] =~ "Withheld:"
  end

  test "both operator routes explain a block even when all remaining owners consented", c do
    file(c, [cite(c, "place", "duet")], "recovery")
    give(c)
    hers(c)
    assert operator(c)["consent"]["body"]
    Fixtures.declare_domains!(c.id, c.him.id, ~w(duet))
    text = hidden(c)["consent"]["text"]
    assert text =~ "consented since"
    assert text =~ "Withheld:"
    refute text =~ "duet"
  end
end
