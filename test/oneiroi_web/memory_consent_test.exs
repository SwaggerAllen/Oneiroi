defmodule OneiroiWeb.MemoryConsentTest do
  @moduledoc "The release boundary on both operator payloads (seshat/memory_reports#11, gaia#91)."
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat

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
    refute Jason.encode!(read(c.witness, "/v1/me/feedback")) =~ "marigold"
  end

  test "2 unconsented operator JSON has only the report", c do
    recovery(c)
    refute Map.has_key?(hidden(c), "consent")
  end

  test "3 withdrawal closes the shown period and stale retries never reopen it", c do
    recovery(c)
    p = give(c)
    from = DateTime.to_iso8601(Clock.now())
    Clock.Fake.advance(86_400)
    decide(c, %{decision: "withdraw"})
    decide(c, %{decision: "withdraw"})
    decide(c, %{decision: "give", confirm: p["confirm"]})
    assert hidden(c)["consent"]["text"] =~ "withdrawn on"
    assert page(c)["text"] =~ "Shown from #{from} to #{DateTime.to_iso8601(Clock.now())}"
    assert length(hd(Seshat.memory_filings(c.id)).consents) == 2
  end

  test "a late projection cannot return a withdrawn snapshot on either operator route", c do
    recovery(c)
    give(c)
    [before] = Seshat.memory_filings(c.id)
    decide(c, %{decision: "withdraw"})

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

  test "5 duet and secrets need both owners, her withdrawal stops both operator payloads", c do
    file(c, [cite(c, "place", "duet"), journal(c, "secrets")])
    give(c)
    hidden(c)
    hers(c)
    assert operator(c)["consent"]["body"] =~ "journal/"
    {:ok, _} = her(c, "withdraw")
    hidden(c)
  end

  test "5a three domains, two people, one grant each and the other grant survives withdrawal",
       c do
    file(c, [book(c, "duet"), cite(c, "turn", "recovery"), journal(c, "secrets")])
    give(c)
    assert hidden(c)["consent"]["text"] =~ "outstanding"
    assert page(c)["text"] =~ "Andrew — consented"
    hers(c)
    body = operator(c)["consent"]["body"]
    assert body =~ "bookmark/1"
    decide(c, %{decision: "withdraw"})
    assert hidden(c)["consent"]["text"] =~ "Andrew — withdrawn"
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
    decide(c, %{decision: "give", confirm: "wrong"}, 422)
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
    decide(c, %{decision: "withdraw"})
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

  test "11 withdrawing an effect and withdrawing consent are independent", c do
    recovery(c)
    add_found(c)
    give(c)
    hers(c)
    row = operator(c)
    assert row["consent"]["body"]
    {:ok, _} = move(c, "withdraw", %{})
    assert operator(c) == row
    effect = read(c.witness, c.page)["effect"]
    decide(c, %{decision: "withdraw"})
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

    for piece <- ["filing turn", "secrets", "domain_tag", path, "unclassified", "classify"],
        do: assert(refusal =~ piece)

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
    hidden(c)
    assert page(c)["text"] =~ "Currently withheld"
    hers(c)
    assert operator(c)["consent"]["body"] =~ path
    Fixtures.declare_domains!(c.id, c.him.id, ~w(recovery))
    hidden(c)
  end
end
