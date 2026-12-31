defmodule Oneiroi.Seshat.EventMemoryTest do
  @moduledoc """
  Event memory's thirty acceptance examples (kumbukumbu/memory#24), each
  a named test, and the memory-surface gate they ship behind
  (kumbukumbu/memory#23). The names are invented.
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.{Actor, AgathosDaimon, Fixtures, Kumbukumbu, Seshat, SimaQian}
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Clock.Fake, as: FakeClock
  alias Oneiroi.Brain.Plugins.Dates
  alias Oneiroi.Brain.Toolkit.Delivery
  alias Oneiroi.Seshat.Library.EventRecall
  alias Oneiroi.Seshat.Library.EventTime
  alias Oneiroi.Seshat.Library.EventView
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.Seshat.Library.Nouns
  alias Oneiroi.Seshat.Library.NounView

  setup do
    FakeClock.put(~U[2026-12-01 12:00:00.000000Z])
    # Her witness is the platform's first account here: its operator.
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    Process.put(Oneiroi.Gaia.Feedbacks, "feedback-test-#{System.unique_integer([:positive])}")
    a = Fixtures.account!()
    w = Actor.new(:witness, a.id)
    r = Fixtures.resident!(a)
    declare!(r.id, a.id)
    lily = Actor.new(:resident, r.id, "fake/model")
    {:ok, key} = Kumbukumbu.main_session(r.id, a.id, w)
    {:ok, dir} = SimaQian.repository_dir(r.id)
    on_exit(fn -> File.rm_rf!(dir) end)

    for {ref, domain} <- [{"start", nil}, {"recovery", "recovery"}] do
      :ok = Kumbukumbu.tag_domain(r.id, key, ref, nil, domain, w)
      at = Clock.now()

      :ok =
        Kumbukumbu.capture(
          r.id,
          key,
          ref,
          at,
          [
            %{role: :assistant, content: "Heard about the group #{ref}", sent_at: at, actor: lily}
          ],
          lily
        )
    end

    {:ok,
     id: r.id,
     account: a,
     slug: r.slug,
     actor: lily,
     w: w,
     key: key,
     house: Kumbukumbu.audience("household", a.id),
     sponsor: Kumbukumbu.audience("person", "sponsor"),
     source: "transcript/#{key}/start",
     private: "transcript/#{key}/recovery"}
  end

  # Recovery is declared for both of them and reaches one named person,
  # the sponsor: the audience a recovery part reaches.
  defp declare!(id, account) do
    w = Actor.new(:witness, account)

    policies =
      for person <- ["account:" <> account, "resident:" <> id],
          do: %{
            "domain" => %{"person" => person, "domain" => "recovery"},
            "default" => "deny",
            "allow" => [%{"kind" => "person", "id" => "sponsor"}]
          }

    {:ok, v} =
      AgathosDaimon.propose_contract(id, %{"domain_policies" => policies}, "", "declared", w)

    :ok = AgathosDaimon.agree_contract(id, v, "yes", Actor.new(:resident, id))
  end

  # ---- helpers ----

  defp write(c, op, fields, pass \\ nil) do
    a = Map.merge(%{"op" => op, "source" => c.source}, fields)
    assert {:ok, rows} = Seshat.noun_write(c.id, a, c.actor, pass)
    rows
  end

  defp row(rows, op), do: Enum.find(rows, &(&1["op"] == op))
  defp id(rows, op), do: row(rows, op)["id"]

  defp noun(c, name, kind, fields \\ %{}),
    do: c |> write("create", Map.merge(%{"text" => name, "kind" => kind}, fields)) |> id("create")

  defp event(c, name, fields \\ %{}), do: noun(c, name, "event", fields)

  defp weekly(c, n, days, times, from, fields \\ %{}) do
    rule = %{"every" => "week", "weekdays" => days, "times" => times}

    c
    |> write("pattern", Map.merge(%{"noun" => n, "rule" => rule, "from" => from}, fields))
    |> id("pattern")
  end

  defp observe(c, n, text, fields \\ %{}),
    do: write(c, "observe", Map.merge(%{"noun" => n, "text" => text}, fields))

  defp docs(c, reader \\ :resident), do: elem(NounBook.read(c.id, reader), 0)
  defp doc(c, n, reader \\ :resident), do: NounView.find(docs(c, reader), n)
  defp witness(c), do: {:witness, c.w.id}

  defp history(c), do: elem(NounBook.load(c.id), 0)
  defp minted(c), do: for(r <- history(c), r["op"] in ~w(mint extra), do: r)

  defp on(c, day, reader \\ :resident, zone \\ "Etc/UTC") do
    {a, b} = EventTime.day_span(Date.from_iso8601!(day), zone)
    EventRecall.by_time(docs(c, reader), zone, a, b)
  end

  defp span(c, from, to, reader \\ :resident, zone \\ "Etc/UTC", opts \\ []) do
    {a, _} = EventTime.day_span(Date.from_iso8601!(from), zone)
    {_, b} = EventTime.day_span(Date.from_iso8601!(to), zone)
    EventRecall.by_time(docs(c, reader), zone, a, b, opts)
  end

  defp cite(c, n, at) do
    rows = write(c, "cite", %{"noun" => n, "at" => at})
    hd(rows)["citation"]
  end

  defp occ_id(citation), do: citation |> String.split("#") |> List.last()

  defp read(c, n, citation, reader \\ :resident),
    do: EventRecall.occurrence(doc(c, n, reader), occ_id(citation), "Etc/UTC")

  # Through the read her turn makes (kumbukumbu/memory#20): her event
  # nouns alone, her zone, the notice window as configured.
  defp notice(c, reader \\ :resident), do: Seshat.event_notice(c.id, reader, [])

  defp turn(c),
    do: %{resident_id: c.id, resident: c.actor, session_key: c.key, turn_ref: "start"}

  defp file(c, reason, subject) do
    a = %{
      "kind" => "handling",
      "reason" => reason,
      "subject" => subject,
      "account" => "The derivation looked wrong to me."
    }

    # Filed from the common room, so its hold reaches every read.
    t = %{turn(c) | session_key: nil}
    assert {:ok, %{filed: false, preview: p}} = Seshat.memory_report(c.id, a, c.actor, t)

    assert {:ok, %{filed: true, filing: f}} =
             Seshat.memory_report(c.id, Map.put(a, "confirm", p.confirm), c.actor, t)

    f
  end

  defp move(c, f, move) do
    assert {:ok, _} =
             Seshat.memory_move(c.id, %{"number" => f.number, "move" => move}, c.actor, %{
               turn(c)
               | turn_ref: move,
                 session_key: nil
             })
  end

  defp group(c, fields \\ %{}) do
    n = event(c, "Thursday group")
    v = weekly(c, n, ["thu"], ["19:00"], "2026-11-01", fields)
    {n, v}
  end

  # ---- the thirty examples (kumbukumbu/memory#24) ----

  test "01 a placeholder recurring weekly, citing Sam and the hall, recalled by Thursday and minting nothing",
       c do
    sam = noun(c, "Sam", "person")
    hall = noun(c, "Church hall", "place")
    n = event(c, "Thursday group")
    observe(c, n, "Sam goes, at the church hall", %{"links" => [sam, hall]})
    weekly(c, n, ["thu"], ["19:00"], "2026-11-01")

    assert [%{occurrence: %{occurrence: nil}, line: line}] = on(c, "2026-12-03")
    assert line =~ "Thursday group"
    assert line =~ "19:00"
    assert hd(doc(c, n).history)["op"] == "create"
    assert Enum.any?(doc(c, n).history, &(&1["op"] == "first" and &1["text"] == "First seen"))
    assert minted(c) == []
    assert [%{noun: ^n}] = EventRecall.by_linked(docs(c), sam)
  end

  test "02 tomorrow resolves against Wednesday, the source time, and places on Thursday's occurrence",
       c do
    {n, v} = group(c)
    FakeClock.put(~U[2026-12-11 10:00:00.000000Z])

    rows =
      observe(c, n, "Not sure he will go tomorrow", %{
        "refers" => "tomorrow",
        "observed" => "2026-12-09T21:00:00Z"
      })

    place = row(rows, "place")
    assert place["actor"] == "platform"
    assert place["reason"]["words"] == "tomorrow"
    assert place["reason"]["source_time"] == "2026-12-09T21:00:00Z"
    assert place["reason"]["version"] == v
    assert [%{"slot" => %{"start" => "2026-12-10T19:00:00"}}] = minted(c)

    went =
      observe(c, n, "Went, glad I did", %{
        "refers" => "yesterday",
        "observed" => "2026-12-11T10:00:00Z"
      })

    assert row(went, "place")

    [occ] = doc(c, n).event.occurrences
    read = EventRecall.occurrence(doc(c, n), occ.id, "Etc/UTC")

    assert [%{position: "before", how: "placed"}, %{position: "after", how: "placed"}] =
             read.observations

    assert Enum.map(read.observations, & &1.text) == [
             "Not sure he will go tomorrow",
             "Went, glad I did"
           ]

    assert read.due == "due"
  end

  test "03 the next Thursday her context notes it falls today and links last week's went, glad I did",
       c do
    {n, _} = group(c)

    observe(c, n, "Went, glad I did", %{
      "about" => ["2026-12-10"],
      "observed" => "2026-12-10T21:30:00Z"
    })

    FakeClock.put(~U[2026-12-17 08:00:00.000000Z])

    assert [line] = notice(c)
    assert line =~ "Thursday group"
    assert line =~ "falls today"
    assert line =~ "Last time, Thu 2026-12-10 19:00: Went, glad I did"
    # A display and nothing more: no job, wake or push, and nothing written.
    jobs = all_enqueued()
    book = NounBook.load(c.id)
    assert [^line] = notice(c)
    assert all_enqueued() == jobs
    assert NounBook.load(c.id) == book
  end

  test "04 a Thursday passes with nothing said: it reads due, never happened or attended", c do
    {n, _} = group(c)
    FakeClock.put(~U[2026-12-20 08:00:00.000000Z])
    [%{line: line}] = on(c, "2026-12-17")
    assert line =~ "due"
    refute line =~ ~r/happened|attended|went/
    citation = cite(c, n, "2026-12-17T19:00")
    assert read(c, n, citation).due == "due"
  end

  test "05 cancel keeps identity: a journal row's citation still opens the same occurrence, cancelled",
       c do
    {n, _} = group(c)
    citation = cite(c, n, "2026-12-24T19:00")
    assert [_] = minted(c)

    assert {:ok, _} =
             Seshat.journal_add(
               c.id,
               "2026-12-01",
               "note",
               "No group on #{c.slug}:#{citation}",
               c.actor
             )

    write(c, "status", %{"noun" => n, "occurrence" => citation, "status" => "cancelled"})
    assert {:ok, opened} = Seshat.follow(c.actor, c.slug <> ":" <> citation, [])
    assert opened.label =~ "cancelled"
    assert read(c, n, citation).due == "cancelled"
    assert [%{line: _}] = on(c, "2026-12-31")
    FakeClock.put(~U[2026-12-24 08:00:00.000000Z])
    assert notice(c) == []
  end

  test "06 a pattern change with an exception: the moved occurrence is not generated since, and a declined remap leaves it",
       c do
    n = event(c, "Thursday group")
    thu = weekly(c, n, ["thu"], ["19:00"], "2026-11-01")
    citation = cite(c, n, "2027-01-14T19:00")

    write(c, "status", %{
      "noun" => n,
      "occurrence" => citation,
      "status" => "moved",
      "when" => %{"at" => "2027-01-15T19:00"}
    })

    tue = weekly(c, n, ["tue"], ["19:00"], "2027-01-05")

    versions = doc(c, n).event.versions
    assert %{to: "2027-01-05T00:00:00", in_force: true} = Enum.find(versions, &(&1.id == thu))
    assert %{changes: ^thu} = Enum.find(versions, &(&1.id == tue))
    assert [%{line: before}] = on(c, "2026-12-31")
    assert before =~ "Thu"

    read = read(c, n, citation)
    assert read.not_generated_since
    assert read.time =~ "Fri 2027-01-15"
    assert read.moved_from =~ "Thu 2027-01-14"

    assert %{slot: %{"start" => "2027-01-12T19:00:00", "version" => ^tue}, id: proposal} =
             read.remap_proposed

    write(c, "decline", %{"noun" => n, "part" => proposal})
    after_decline = read(c, n, citation)
    assert after_decline.remap_proposed == nil
    assert Map.delete(after_decline, :remap_proposed) == Map.delete(read, :remap_proposed)
  end

  test "07 a move keeps identity: the letter's citation opens the same occurrence on the 19th, moved from the 12th",
       c do
    n = event(c, "Visa deadline")
    write(c, "time", %{"noun" => n, "when" => %{"day" => "2027-02-12"}})
    citation = cite(c, n, "2027-02-12")

    write(c, "status", %{
      "noun" => n,
      "occurrence" => citation,
      "status" => "moved",
      "when" => %{"day" => "2027-02-19"},
      "source" => c.private
    })

    read = read(c, n, citation)
    assert read.time =~ "2027-02-19"
    assert read.moved_from =~ "2027-02-12"
    assert read.due == "due, moved"
    sources = for r <- doc(c, n).history, r["op"] in ~w(time status), do: r["source"]
    assert sources == [c.source, c.private]
  end

  test "08 a conference sometime in March is recalled approximately, no day invented", c do
    n = event(c, "Conference")

    write(c, "time", %{
      "noun" => n,
      "when" => %{"approx" => %{"from" => "2027-03-01", "to" => "2027-03-31", "as" => "March"}}
    })

    assert [%{line: line}] = span(c, "2027-03-01", "2027-03-31")
    assert line =~ "approximately: possibly within"
    refute line =~ ~r/\d\d:\d\d/
    assert [%{line: _}] = on(c, "2027-03-17")
  end

  test "09 an observation or a pattern with no source is refused, and nothing is written", c do
    n = event(c, "Thursday group")
    before = NounBook.load(c.id)
    rule = %{"every" => "week", "weekdays" => ["thu"], "times" => ["19:00"]}

    assert {:error, e} =
             Nouns.write(c.id, %{"op" => "pattern", "noun" => n, "rule" => rule}, c.actor)

    assert inspect(e) =~ "source"

    assert {:error, _} =
             Nouns.write(c.id, %{"op" => "observe", "noun" => n, "text" => "x"}, c.actor)

    assert NounBook.load(c.id) == before
  end

  test "10 a pass proposes a weekly Monday pattern as an inference that generates nothing until she accepts",
       c do
    n = event(c, "The call")
    rule = %{"every" => "week", "weekdays" => ["mon"], "times" => ["18:00"]}
    evidence = ["transcript/a/1", "transcript/a/2", "transcript/a/3"]

    rows =
      write(
        c,
        "pattern",
        %{"noun" => n, "rule" => rule, "from" => "2026-11-01", "evidence" => evidence},
        "people"
      )

    p = row(rows, "pattern")
    assert p["proposed"] and p["inference"] and p["evidence"] == evidence
    assert p["actor"] == "pass:people"
    assert on(c, "2026-12-07") == []
    assert [%{kind: "pattern", inference: true}] = doc(c, n).event.proposals

    assert {:error, _} =
             Nouns.write(
               c.id,
               %{"op" => "accept", "noun" => n, "part" => p["id"]},
               c.actor,
               "people"
             )

    accepted = write(c, "accept", %{"noun" => n, "part" => p["id"]})
    assert row(accepted, "accept")["actor"] == "resident:" <> c.id
    assert [_] = on(c, "2026-12-07")
  end

  test "11 two occurrences on one day: a note on the 15:00 one shows on it alone", c do
    n = event(c, "Clinic")
    weekly(c, n, ["wed"], ["09:00", "15:00"], "2026-11-01")
    assert [_, _] = on(c, "2026-12-09")

    assert {:error, _} =
             Nouns.write(
               c.id,
               %{"op" => "cite", "noun" => n, "at" => "2026-12-09", "source" => c.source},
               c.actor
             )

    observe(c, n, "Bring the forms", %{"about" => ["2026-12-09T15:00"]})
    morning = cite(c, n, "2026-12-09T09:00")
    afternoon = cite(c, n, "2026-12-09T15:00")
    assert occ_id(morning) != occ_id(afternoon)
    assert read(c, n, morning).observations == []
    assert [%{text: "Bring the forms"}] = read(c, n, afternoon).observations
    assert [_, _] = on(c, "2026-12-09")
  end

  test "12 a short month: the 31st only in months that have one, and the last day its own pattern",
       c do
    n = event(c, "Rent")

    write(c, "pattern", %{
      "noun" => n,
      "rule" => %{"every" => "month", "day" => 31},
      "from" => "2027-01-01"
    })

    last = event(c, "Accounts")

    write(c, "pattern", %{
      "noun" => last,
      "rule" => %{"every" => "month", "last_day" => true},
      "from" => "2027-01-01"
    })

    [v] = doc(c, n).event.versions
    assert v.words =~ "on the 31st of every month, in months that have one" |> String.capitalize()
    rent = fn list -> Enum.filter(list, &(&1.doc.noun == n)) end
    assert rent.(span(c, "2027-04-01", "2027-04-30")) == []
    assert rent.(on(c, "2027-04-30")) == []
    assert [%{doc: %{noun: ^last}}] = on(c, "2027-04-30")
    assert [_] = rent.(on(c, "2027-05-31"))
  end

  test "13 a correction, not a change: Thursdays corrected to Tuesdays over the whole validity",
       c do
    {n, thu} = group(c)
    held = cite(c, n, "2026-12-10T19:00")
    observe(c, n, "Packed hall", %{"about" => [held]})
    rule = %{"every" => "week", "weekdays" => ["tue"], "times" => ["19:00"]}

    tue =
      c
      |> write("pattern", %{
        "noun" => n,
        "rule" => rule,
        "from" => "2026-11-01",
        "supersedes" => thu
      })
      |> id("pattern")

    versions = doc(c, n).event.versions
    assert %{superseded_by: ^tue, in_force: false} = Enum.find(versions, &(&1.id == thu))
    assert %{from: "2026-11-01", to: nil} = Enum.find(versions, &(&1.id == tue))
    read = read(c, n, held)
    assert read.not_generated_since
    assert [%{text: "Packed hall"}] = read.observations
    assert [%{occurrence: %{occurrence: id}}] = on(c, "2026-12-10")
    assert id == occ_id(held)
    assert on(c, "2026-12-17") == []
    assert [_] = on(c, "2026-12-15")
  end

  test "14 a kind change: the one-off launch review binds to the first Monday slot with the same identity",
       c do
    n = event(c, "Launch review")
    write(c, "time", %{"noun" => n, "when" => %{"at" => "2026-03-02T10:00"}})
    citation = cite(c, n, "2026-03-02T10:00")
    v = weekly(c, n, ["mon"], ["10:00"], "2026-03-02")
    e = doc(c, n).event
    assert e.form == "recurring"

    assert %{slot: %{"version" => ^v, "start" => "2026-03-02T10:00:00"}} =
             EventView.occurrence(e, occ_id(citation))

    assert [%{occurrence: %{occurrence: id}}] = on(c, "2026-03-02")
    assert id == occ_id(citation)
    assert {:ok, opened} = Seshat.follow(c.actor, c.slug <> ":" <> citation, [])
    assert opened.label =~ "Mon 2026-03-02 10:00"
    assert [_] = on(c, "2026-03-09")
  end

  test "15 merge and join: a citation of either opens the joined occurrence, and a split unjoins",
       c do
    one = event(c, "Planning meeting")
    other = event(c, "Friday sync")
    weekly(c, one, ["fri"], ["10:00"], "2026-01-01")
    weekly(c, other, ["fri"], ["10:00"], "2026-01-01")
    a = cite(c, one, "2026-02-06T10:00")
    b = cite(c, other, "2026-02-06T10:00")
    write(c, "merge", %{"noun" => one, "other" => other})
    assert length(doc(c, one).event.versions) == 2
    refute read(c, one, a).not_generated_since
    refute read(c, other, b).not_generated_since
    write(c, "join", %{"noun" => one, "occurrence" => a, "with" => b})

    for citation <- [a, b] do
      assert {:ok, opened} = Seshat.follow(c.actor, c.slug <> ":" <> citation, [])
      assert opened.label =~ "joined"
      body = Jason.decode!(opened.content)
      assert body["joined"]["by"] == "resident:" <> c.id
      assert body["joined"]["at"]
    end

    assert [_] = on(c, "2026-02-06")
    write(c, "split", %{"noun" => one})
    refute read(c, one, a).joined
    refute read(c, other, b).joined
    assert read(c, other, b).citation == b
    assert [_, _] = on(c, "2026-02-06")
  end

  test "16 no confident occurrence: always awkward belongs to the event as a whole, nothing minted",
       c do
    {n, _} = group(c)
    rows = observe(c, n, "These meetings are always awkward")
    refute row(rows, "place")
    assert minted(c) == []

    assert [%{"text" => "These meetings are always awkward"} | _] =
             EventView.of_the_whole(doc(c, n).event, doc(c, n).observations) |> Enum.reverse()
  end

  test "17 a tie places nothing, and a pass's candidate listing both places nothing until she picks one",
       c do
    {n, _} = group(c)

    rows =
      observe(c, n, "Rough, the one before the holiday", %{
        "refers" => "the one before the holiday",
        "observed" => "2026-12-28T10:00:00Z"
      })

    refute row(rows, "place")
    obs = id(rows, "observe")

    candidate =
      write(
        c,
        "placement_candidate",
        %{"noun" => n, "part" => obs, "considered" => ["2026-12-17T19:00", "2026-12-24T19:00"]},
        "people"
      )

    assert row(candidate, "placement_candidate")["actor"] == "pass:people"
    assert minted(c) == []
    assert [%{part: ^obs}] = doc(c, n).event.candidates
    refute Map.has_key?(doc(c, n).event.attachments, obs)

    assert {:error, _} =
             Nouns.write(
               c.id,
               %{
                 "op" => "attach",
                 "noun" => n,
                 "part" => obs,
                 "occurrences" => ["2026-12-17T19:00"]
               },
               c.actor,
               "people"
             )

    write(c, "attach", %{"noun" => n, "part" => obs, "occurrences" => ["2026-12-17T19:00"]})
    assert doc(c, n).event.candidates == []
    assert %{how: "explicit"} = doc(c, n).event.attachments[obs]
  end

  test "18 a set: the last three were rough attaches to the last three as one observation", c do
    {n, _} = group(c)

    rows =
      observe(c, n, "The last three were rough", %{
        "refers" => "the last three",
        "observed" => "2026-12-26T10:00:00Z"
      })

    place = row(rows, "place")
    assert length(place["occurrences"]) == 3
    assert [_, _, _] = minted(c)
    obs = id(rows, "observe")

    for day <- ~w(2026-12-10 2026-12-17 2026-12-24) do
      [%{occurrence: %{occurrence: occ}}] = on(c, day)
      read = EventRecall.occurrence(doc(c, n), occ, "Etc/UTC")
      assert [%{id: ^obs, set: true, position: "after"}] = read.observations
    end

    assert Enum.count(doc(c, n).observations, &(&1["id"] == obs)) == 1
  end

  test "19 a misplacement reported reads as the whole until she reattaches, which ends it lapsed",
       c do
    {n, _} = group(c)

    rows =
      observe(c, n, "Dreading next Thursday", %{
        "refers" => "next thursday",
        "observed" => "2026-12-08T10:00:00Z"
      })

    place = row(rows, "place")
    obs = id(rows, "observe")
    assert [%{"slot" => %{"start" => "2026-12-17T19:00:00"}}] = minted(c)

    f = file(c, "observation_misplaced", place["id"])
    refute Map.has_key?(doc(c, n).event.attachments, obs)

    assert Enum.any?(
             EventView.of_the_whole(doc(c, n).event, doc(c, n).observations),
             &(&1["id"] == obs)
           )

    write(c, "attach", %{"noun" => n, "part" => obs, "occurrences" => ["2026-12-10T19:00"]})
    back = Seshat.memory_readback(c.id, filing(c, f.number), turn(c))
    assert back.effect.state == "lapsed"
    assert back.effect.text =~ "overtaken"
    assert back.report_status
    assert %{how: "explicit"} = doc(c, n).event.attachments[obs]
  end

  test "20 a pattern and link in recovery: for an audience it does not reach there is no Thursday 19:00 event",
       c do
    hall = noun(c, "Church hall", "place")
    n = event(c, "Thursday group")
    observe(c, n, "At the church hall", %{"links" => [hall], "source" => c.private})
    weekly(c, n, ["thu"], ["19:00"], "2026-11-01", %{"source" => c.private})

    assert [_] = on(c, "2026-12-10")
    assert on(c, "2026-12-10", c.house) == []
    seen = doc(c, n, c.house)
    assert seen.event.versions == []
    refute Jason.encode!(seen) =~ "19:00"
    assert [_] = on(c, "2026-12-10", c.sponsor)
  end

  test "21 a common-room name with a private time: the name and its common observations, and no time or notice",
       c do
    {n, _} = group(c, %{"source" => c.private})
    observe(c, n, "Sam likes it")
    seen = doc(c, n, c.house)
    assert seen.name == "Thursday group"
    assert Enum.map(seen.observations, & &1["text"]) == ["First seen", "Sam likes it"]
    assert seen.event.versions == [] and seen.event.occurrences == []
    FakeClock.put(~U[2026-12-10 08:00:00.000000Z])
    assert [_] = notice(c)
    assert EventRecall.notice(docs(c, c.house), "Etc/UTC", Clock.now(), 7) == []
  end

  test "22 a common-room observation attached to a private occurrence reads as of the event as a whole for that audience",
       c do
    {n, _} = group(c, %{"source" => c.private})

    rows =
      observe(c, n, "Went, glad I did", %{
        "about" => ["2026-12-10"],
        "observed" => "2026-12-11T09:00:00Z"
      })

    obs = id(rows, "observe")
    [mint] = minted(c)
    citation = n <> "#" <> mint["occurrence"]

    seen = doc(c, n, c.house)
    refute Map.has_key?(Enum.find(seen.observations, &(&1["id"] == obs)), "about")
    assert seen.event.occurrences == []
    refute Jason.encode!(seen) =~ mint["occurrence"]
    refute Jason.encode!(seen) =~ "2026-12-10"

    for reader <- [:resident, witness(c)] do
      assert [%{id: ^obs, position: "after"}] = read(c, n, citation, reader).observations
    end

    assert {:ok, opened} = Seshat.follow(c.actor, c.slug <> ":" <> citation, audience: c.house)
    refute opened.content =~ "2026-12-10"
    refute opened.content =~ mint["occurrence"]
  end

  test "23 a mixed-domain occurrence: each audience its own parts in order; her notice whole, a named-audience one filtered",
       c do
    n = event(c, "Thursday group")
    weekly(c, n, ["thu"], ["19:00"], "2026-11-01")

    observe(c, n, "Dreading it", %{
      "about" => ["2027-01-07"],
      "observed" => "2027-01-07T12:00:00Z"
    })

    observe(c, n, "Talked about his sponsor", %{
      "about" => ["2027-01-07"],
      "observed" => "2027-01-07T22:00:00Z",
      "source" => c.private
    })

    observe(c, n, "Fine, home early", %{
      "about" => ["2027-01-07"],
      "observed" => "2027-01-07T22:30:00Z"
    })

    [mint] = minted(c)
    citation = n <> "#" <> mint["occurrence"]

    common = read(c, n, citation, c.house)

    assert [{"before", "Dreading it"}, {"after", "Fine, home early"}] =
             Enum.map(common.observations, &{&1.position, &1.text})

    refute Jason.encode!(common) =~ ~r/\b3\b|count/
    assert [_, _, _] = read(c, n, citation, c.sponsor).observations

    FakeClock.put(~U[2027-01-14 08:00:00.000000Z])
    [hers] = notice(c)
    assert hers =~ "Last time, Thu 2027-01-07 19:00: Talked about his sponsor"
    assert hers =~ "Fine, home early"
    [theirs] = EventRecall.notice(docs(c, c.house), "Etc/UTC", Clock.now(), 7)
    assert theirs =~ "Fine, home early"
    refute theirs =~ "sponsor"

    # The section her turn carries: whole in an ordinary turn, whatever
    # its room; filtered only for a composition made for an audience.
    section = fn turn ->
      turn
      |> Dates.sections(%{})
      |> Enum.find(&(&1.label == "events"))
      |> Map.fetch!(:message)
      |> Map.fetch!(:content)
    end

    assert section.(%{resident_id: c.id, session_key: c.key}) =~ "Talked about his sponsor"
    composed = section.(%{resident_id: c.id, session_key: c.key, composed_for: c.house})
    assert composed =~ "Fine, home early"
    refute composed =~ "sponsor"
  end

  test "24 a private status: a common audience reads 1-14 as due and its last-time link points there",
       c do
    {n, _} = group(c)
    citation = cite(c, n, "2027-01-14T19:00")

    write(c, "status", %{
      "noun" => n,
      "occurrence" => citation,
      "status" => "cancelled",
      "source" => c.private
    })

    FakeClock.put(~U[2027-01-21 08:00:00.000000Z])

    assert read(c, n, citation, c.house).due == "due"
    [theirs] = EventRecall.notice(docs(c, c.house), "Etc/UTC", Clock.now(), 7)
    assert theirs =~ "Last time, Thu 2027-01-14"
    refute theirs =~ ~r/cancel|missing|skipp/

    assert read(c, n, citation, c.sponsor).due == "cancelled"
    [hers] = notice(c)
    assert hers =~ "Last time, Thu 2027-01-07"
  end

  test "25 a retired event keeps its history for deliberate lookups and nothing unsolicited", c do
    sam = noun(c, "Sam", "person")
    n = event(c, "Weekly call")
    observe(c, n, "Sam runs it", %{"links" => [sam]})
    weekly(c, n, ["tue"], ["18:00"], "2026-10-01")
    citation = cite(c, n, "2026-11-03T18:00")

    {:ok, _} =
      Seshat.journal_add(c.id, "2026-11-03", "note", "The call #{c.slug}:#{citation}", c.actor)

    FakeClock.put(~U[2026-11-20 12:00:00.000000Z])
    write(c, "retire", %{"noun" => n})

    FakeClock.put(~U[2026-11-24 08:00:00.000000Z])
    assert notice(c) == []
    assert NounView.matches(docs(c), "Weekly") == []
    assert {:ok, opened} = Seshat.follow(c.actor, c.slug <> ":" <> citation, [])
    assert opened.label =~ "retired"
    assert [%{line: line}] = on(c, "2026-11-03")
    assert line =~ "retired"
    assert span(c, "2026-11-23", "2026-11-29") == []
    assert EventRecall.by_linked(docs(c), sam) == []
    assert [%{noun: ^n}] = EventRecall.by_linked(docs(c), sam, true)
    assert [%{noun: ^n}] = doc(c, sam).backlinks
  end

  test "26 a date link: his date shows with its countdown beside the event's own, and neither converts",
       c do
    {:ok, number} =
      Oneiroi.Sunna.set_date(
        c.id,
        nil,
        %{title: "Alex's birthday", on: ~U[2026-12-13 12:00:00Z], kind: "anniversary"},
        c.w
      )

    n = event(c, "Alex's birthday")

    write(c, "pattern", %{
      "noun" => n,
      "rule" => %{"every" => "year", "month" => 12, "day" => 13},
      "from" => "2020-01-01"
    })

    observe(c, n, "His date is #{c.slug}:date/#{number}")
    dates = Oneiroi.Sunna.today(c.id).dates

    text = EventRecall.summary(doc(c, n), "Etc/UTC", Clock.now(), dates)
    assert text =~ "Next: Sun 2026-12-13"
    assert text =~ "His date, Alex's birthday: in 12 day(s)"
    assert Oneiroi.Sunna.today(c.id).dates == dates
    assert minted(c) == []

    {:ok, ^number} =
      Oneiroi.Sunna.set_date(
        c.id,
        number,
        %{title: "Alex's birthday", on: ~U[2026-12-14 12:00:00Z], kind: "anniversary"},
        c.w
      )

    moved =
      EventRecall.summary(doc(c, n), "Etc/UTC", Clock.now(), Oneiroi.Sunna.today(c.id).dates)

    assert moved =~ "in 13 day(s)"
    assert moved =~ "Next: Sun 2026-12-13"
    refute Jason.encode!(doc(c, n, c.house)) =~ "date/#{number}"
    assert doc(c, n, c.house).name == "Alex's birthday"
  end

  test "27 occurrence miscomputed: held out of by-time recall and notices, under report directly, back on withdrawal",
       c do
    n = event(c, "Book club")

    write(c, "pattern", %{
      "noun" => n,
      "rule" => %{"every" => "month", "nth" => -1, "weekday" => "fri"},
      "from" => "2026-11-01"
    })

    citation = cite(c, n, "2026-12-25")
    f = file(c, "occurrence_miscomputed", citation)
    assert on(c, "2026-12-25") == []
    FakeClock.put(~U[2026-12-25 08:00:00.000000Z])
    assert notice(c) == []
    assert read(c, n, citation).due == "under report"
    move(c, f, "withdraw")
    assert [_] = on(c, "2026-12-25")
    assert [_] = notice(c)
  end

  test "28 overtaken: recording the correct time as a move ends the effect lapsed, the filing still open",
       c do
    n = event(c, "Book club")

    write(c, "pattern", %{
      "noun" => n,
      "rule" => %{"every" => "month", "nth" => -1, "weekday" => "fri"},
      "from" => "2026-11-01"
    })

    citation = cite(c, n, "2026-12-25")
    f = file(c, "occurrence_miscomputed", citation)

    write(c, "status", %{
      "noun" => n,
      "occurrence" => citation,
      "status" => "moved",
      "when" => %{"day" => "2026-12-18"}
    })

    back = Seshat.memory_readback(c.id, filing(c, f.number), turn(c))
    assert back.effect.state == "lapsed"
    assert back.effect.text =~ "overtaken"
    assert back.report_status != "closed"

    assert {:error, e} =
             Seshat.memory_move(c.id, %{"number" => f.number, "move" => "restore"}, c.actor, %{
               turn(c)
               | turn_ref: "again"
             })

    assert inspect(e) =~ "lapsed"
    assert [_] = on(c, "2026-12-18")
  end

  test "29 zones and spans: a trip abroad and its flight, each once, projected into her zone",
       c do
    trip = event(c, "Trip")
    write(c, "zone", %{"noun" => trip, "zone" => "Asia/Bangkok"})
    write(c, "time", %{"noun" => trip, "when" => %{"from" => "2026-05-03", "to" => "2026-05-09"}})
    flight = event(c, "Flight")
    write(c, "zone", %{"noun" => flight, "zone" => "Asia/Bangkok"})
    write(c, "time", %{"noun" => flight, "when" => %{"at" => "2026-05-03T06:00"}})

    assert [%{line: line}] = on(c, "2026-05-02") |> Enum.filter(&(&1.doc.noun == flight))
    assert line =~ "Sat 2026-05-02 23:00 here, Sun 2026-05-03 06:00 at the event (Asia/Bangkok)"
    assert [_] = span(c, "2026-05-01", "2026-05-07") |> Enum.filter(&(&1.doc.noun == trip))
    {a, b} = EventTime.day_span(~D[2026-05-05], "Etc/UTC")

    assert [%{line: day}] =
             EventRecall.by_time(docs(c), "Etc/UTC", a, b, by_day: true)
             |> Enum.filter(&(&1.doc.noun == trip))

    assert day =~ "continuing (day"
    assert [_] = span(c, "2026-05-08", "2026-05-15") |> Enum.filter(&(&1.doc.noun == trip))
    FakeClock.put(~U[2026-05-02 23:30:00.000000Z])
    assert Enum.any?(notice(c), &(&1 =~ "Flight"))
  end

  test "30 her exported repository holds each event's versions, occurrences, exceptions, attachments and history as readable files",
       c do
    {n, _} = group(c)
    citation = cite(c, n, "2026-12-24T19:00")
    write(c, "status", %{"noun" => n, "occurrence" => citation, "status" => "cancelled"})
    observe(c, n, "Went", %{"about" => ["2026-12-10"]})
    body = SimaQian.repo_text({:resident, c.id}, String.replace(n, "noun/", "nouns/") <> ".json")

    for word <- [
          "versions",
          "occurrences",
          occ_id(citation),
          "cancelled",
          "attachments",
          "history",
          "Every Thursday"
        ],
        do: assert(body =~ word)

    history = SimaQian.repo_text({:resident, c.id}, "nouns/history.json")
    assert history =~ "\"op\": \"mint\""
  end

  # ---- the memory-surface gate (kumbukumbu/memory#23) ----

  test "why it came back: a time recall's retrieval record names the time it matched", c do
    {n, _} = group(c)

    result =
      Oneiroi.Brain.Bookmarks.Nouns.call(
        "noun_search",
        %{"from" => "2026-12-10", "to" => "2026-12-10"},
        turn(c)
      )

    assert Delivery.text(result) =~ "Thursday group"
    [fact | _] = Delivery.facts(result, "noun_search")
    assert inspect(fact) =~ "time"
    assert inspect(fact) =~ n
  end

  test "a memory report on an event's handling carries its reason and the noun document, nothing of the occurrence (gaia#87)",
       c do
    {n, _} = group(c)
    citation = cite(c, n, "2026-12-10T19:00")
    f = file(c, "occurrence_miscomputed", citation)
    text = Oneiroi.Gaia.memory_report_text(f.report)
    assert text =~ "reason occurrence miscomputed"
    assert text =~ "a noun document"
    refute text =~ occ_id(citation)
    refute text =~ ~r/19:00|2026-12-10|Thursday/
  end

  test "resolved: the platform's handling of the filing ends the effect resolved, and nothing moves it after",
       c do
    {n, _} = group(c)
    citation = cite(c, n, "2026-12-10T19:00")
    f = file(c, "occurrence_miscomputed", citation)
    %{number: report} = Oneiroi.Gaia.memory_report("#{c.id}:#{f.number}")
    :ok = Oneiroi.Gaia.move_feedback(report, "resolved", "Fixed the derivation.", c.w)
    assert f.number in Seshat.memory_resolve_handled()
    back = Seshat.memory_readback(c.id, filing(c, f.number), turn(c))
    assert back.effect.state == "resolved"

    assert {:error, e} =
             Seshat.memory_move(c.id, %{"number" => f.number, "move" => "withdraw"}, c.actor, %{
               turn(c)
               | turn_ref: "w"
             })

    assert inspect(e) =~ "resolved"
    assert [_] = on(c, "2026-12-10")

    assert {:error, _} =
             Seshat.memory_move(c.id, %{"number" => f.number, "move" => "lapse"}, c.actor, %{
               turn(c)
               | turn_ref: "l"
             })
  end

  test "event is a starting kind: an event kind already approved carries over with no duplicate",
       c do
    assert "event" in Nouns.kinds([])
    assert {:error, _} = Nouns.write(c.id, %{"op" => "propose_kind", "kind" => "event"}, c.actor)

    assert Nouns.kinds([%{"op" => "approve_kind", "kind" => "event"}])
           |> Enum.count(&(&1 == "event")) == 1
  end

  test "her witness writes no part of an event", c do
    {n, _} = group(c)
    assert {:error, _} = Nouns.write(c.id, %{"op" => "quiet", "noun" => n}, c.w)

    assert {:error, _} =
             Nouns.write(c.id, %{"op" => "cite", "noun" => n, "at" => "2026-12-10T19:00"}, c.w)
  end

  test "a read, a recall or the notice mints nothing and writes nothing", c do
    {n, _} = group(c)
    book = NounBook.load(c.id)
    FakeClock.put(~U[2026-12-10 08:00:00.000000Z])
    _ = notice(c)
    _ = on(c, "2026-12-10")
    _ = EventRecall.summary(doc(c, n), "Etc/UTC", Clock.now())
    _ = Oneiroi.Brain.Bookmarks.Nouns.call("noun_search", %{"day" => "2026-12-10"}, turn(c))
    _ = Oneiroi.Brain.Bookmarks.Nouns.call("noun_read", %{"noun" => n}, turn(c))
    assert NounBook.load(c.id) == book
    assert minted(c) == []
  end

  test "a citation asked again returns the same identity and writes nothing", c do
    {n, _} = group(c)
    first = cite(c, n, "2026-12-10T19:00")
    book = NounBook.load(c.id)
    assert cite(c, n, "2026-12-10T19:00") == first
    assert NounBook.load(c.id) == book
    refute first =~ "2026-12-10"
  end

  test "plain words say a pattern's edge cases", _c do
    words = fn rule -> rule |> EventTime.rule() |> elem(1) |> EventTime.words() end
    assert words.(%{"every" => "year", "month" => 2, "day" => 29}) =~ "in leap years only"

    assert words.(%{"every" => "month", "nth" => 5, "weekday" => "fri"}) =~
             "in months that have one"

    assert words.(%{
             "every" => "week",
             "weekdays" => ["mon", "thu"],
             "interval" => 2,
             "times" => ["09:00"]
           }) == "Every 2 weeks on Monday and Thursday, at 09:00"
  end

  test "a clock change: a skipped time falls at the first valid minute after, a repeated one at its first",
       _c do
    gap = EventTime.instant(~N[2026-03-29 01:30:00], "Europe/London")
    assert DateTime.to_naive(gap) == ~N[2026-03-29 02:00:00]
    twice = EventTime.instant(~N[2026-10-25 01:30:00], "Europe/London")
    assert twice.std_offset == 3600
  end

  test "the records page: an event's card reads its occurrences as the reader reaches them, and nothing unreachable shows",
       c do
    {n, _} = group(c)
    private = cite(c, n, "2026-12-17T19:00")

    write(c, "status", %{
      "noun" => n,
      "occurrence" => private,
      "status" => "cancelled",
      "source" => c.private
    })

    common = cite(c, n, "2026-12-10T19:00")

    observe(c, n, "Went, glad I did", %{"about" => [common], "observed" => "2026-12-11T09:00:00Z"})

    hers = EventRecall.page(doc(c, n), "Etc/UTC").event_page
    assert hers.form == "recurring"
    assert [%{words: "Every Thursday, at 19:00", from: "2026-11-01", to: nil}] = hers.versions
    assert Enum.map(hers.occurrences, & &1.due) == ["due", "cancelled"]

    theirs = EventRecall.page(doc(c, n, c.house), "Etc/UTC").event_page
    assert Enum.map(theirs.occurrences, & &1.due) == ["due", "due"]
    assert [%{position: "after", text: "Went, glad I did"}] = hd(theirs.occurrences).observations
    refute Jason.encode!(theirs) =~ ~r/cancel/
  end

  # ---- the as-built review's thirteen (65.10), each failing on 56d771b5 ----

  defp tool(c, name, args, how \\ :hers) do
    t =
      case how do
        :hers -> turn(c)
        :pass -> Map.put(turn(c), :mode, :housekeeping)
        %{} = audience -> Map.put(turn(c), :composed_for, audience)
      end

    Oneiroi.Brain.Bookmarks.Nouns.call(name, args, t)
  end

  defp tool_text(out) when is_binary(out), do: out
  defp tool_text(out), do: Delivery.text(out)

  test "review 1: a candidate carries and requires what it considered, so a common reader finds no trace of a private time",
       c do
    {n, _} = group(c, %{"source" => c.private})

    rows =
      observe(c, n, "Rough, the one before the holiday", %{
        "refers" => "the one before the holiday",
        "observed" => "2026-12-28T10:00:00Z"
      })

    obs = id(rows, "observe")

    write(
      c,
      "placement_candidate",
      %{"noun" => n, "part" => obs, "considered" => ["2026-12-17T19:00", "2026-12-24T19:00"]},
      "people"
    )

    assert [%{part: ^obs}] = doc(c, n).event.candidates
    seen = doc(c, n, c.house)
    assert Enum.any?(seen.observations, &(&1["id"] == obs))
    assert seen.event.candidates == []
    refute Enum.any?(seen.history, &(&1["op"] == "placement_candidate"))
    refute Jason.encode!(seen) =~ "2026-12-17"
    refute Jason.encode!(seen) =~ "19:00"
  end

  test "review 2: an observation attached to an unreachable occurrence looks like one of the event as a whole, no about key and no attach row",
       c do
    {n, _} = group(c, %{"source" => c.private})
    plain = observe(c, n, "Sam likes it") |> id("observe")

    attached =
      observe(c, n, "Went, glad I did", %{"observed" => "2026-12-11T09:00:00Z"}) |> id("observe")

    write(c, "attach", %{"noun" => n, "part" => attached, "occurrences" => ["2026-12-10T19:00"]})

    about =
      observe(c, n, "Long one", %{"about" => ["2026-12-17"], "observed" => "2026-12-18T09:00:00Z"})
      |> id("observe")

    seen = doc(c, n, c.house)
    keys = fn part -> seen.observations |> Enum.find(&(&1["id"] == part)) |> Map.keys() end
    assert keys.(attached) == keys.(plain)
    assert keys.(about) == keys.(plain)
    refute Enum.any?(seen.history, &(&1["op"] in ~w(attach mint)))
    refute Jason.encode!(seen) =~ "occurrences\": []"
  end

  test "review 3: a day-only source time is a local day in the event's zone, west of UTC, with no before or after the day cannot settle",
       c do
    {n, _} = group(c)
    write(c, "zone", %{"noun" => n, "zone" => "America/Los_Angeles"})

    tomorrow =
      observe(c, n, "Not sure he will go tomorrow", %{
        "refers" => "tomorrow",
        "observed" => "2026-12-09"
      })

    assert row(tomorrow, "place")
    assert [%{"slot" => %{"start" => "2026-12-10T19:00:00"}}] = minted(c)

    went =
      observe(c, n, "Went, glad I did", %{"about" => ["2026-12-10"], "observed" => "2026-12-10"})

    [occ] = doc(c, n).event.occurrences
    read = EventRecall.occurrence(doc(c, n), occ.id, "Etc/UTC")
    assert %{position: nil} = Enum.find(read.observations, &(&1.id == id(went, "observe")))
    assert %{position: "before"} = Enum.find(read.observations, &(&1.text =~ "tomorrow"))

    last = observe(c, n, "That was rough", %{"refers" => "last time", "observed" => "2026-12-10"})
    refute row(last, "place")
  end

  test "review 4: a long recurring occurrence is found by its rule's own length, minting nothing",
       c do
    n = event(c, "Festival week")

    write(c, "pattern", %{
      "noun" => n,
      "rule" => %{
        "every" => "year",
        "month" => 7,
        "day" => 3,
        "times" => ["09:00"],
        "minutes" => 7 * 24 * 60
      },
      "from" => "2026-01-01"
    })

    assert [%{occurrence: %{occurrence: nil}}] = on(c, "2027-07-08")
    assert minted(c) == []
  end

  test "review 5: the notice says an approximate time possibly falls within today, never that it falls today",
       c do
    n = event(c, "Conference")

    write(c, "time", %{
      "noun" => n,
      "when" => %{"approx" => %{"from" => "2027-03-01", "to" => "2027-03-31", "as" => "March"}}
    })

    FakeClock.put(~U[2027-03-10 08:00:00.000000Z])
    assert [line] = notice(c)
    assert line =~ "possibly within"
    refute line =~ "falls today"
  end

  test "review 6: moved then cancelled reads cancelled at the moved-to time with the move kept; a moved occurrence not generated since says both",
       c do
    {n, _} = group(c)
    citation = cite(c, n, "2026-12-17T19:00")

    write(c, "status", %{
      "noun" => n,
      "occurrence" => citation,
      "status" => "moved",
      "when" => %{"at" => "2026-12-18T19:00"}
    })

    write(c, "status", %{"noun" => n, "occurrence" => citation, "status" => "cancelled"})
    read = read(c, n, citation)
    assert read.due =~ "cancelled"
    assert read.due =~ "moved"
    assert read.time =~ "Fri 2026-12-18"
    assert read.moved_from =~ "Thu 2026-12-17"
    assert [%{line: line}] = on(c, "2026-12-18")
    assert line =~ "cancelled"

    m = event(c, "Thursday club")
    weekly(c, m, ["thu"], ["19:00"], "2026-11-01")
    moved = cite(c, m, "2027-01-14T19:00")

    write(c, "status", %{
      "noun" => m,
      "occurrence" => moved,
      "status" => "moved",
      "when" => %{"at" => "2027-01-15T19:00"}
    })

    weekly(c, m, ["tue"], ["19:00"], "2027-01-05")
    assert read(c, m, moved).due =~ "moved"
    assert read(c, m, moved).due =~ "not generated since"
    assert {:ok, opened} = Seshat.follow(c.actor, c.slug <> ":" <> moved, [])
    assert opened.label =~ "moved"
    assert opened.label =~ "not generated since"
  end

  test "review 7: accept and decline take proposal, as the tool's schema names it", c do
    n = event(c, "The call")
    rule = %{"every" => "week", "weekdays" => ["mon"], "times" => ["18:00"]}

    p =
      write(
        c,
        "pattern",
        %{"noun" => n, "rule" => rule, "from" => "2026-11-01", "evidence" => [c.source]},
        "people"
      )
      |> row("pattern")

    out = tool(c, "noun_record", %{"op" => "accept", "noun" => n, "proposal" => p["id"]})
    assert [%{"op" => "accept", "part" => part}] = Jason.decode!(out)
    assert part == p["id"]

    m = event(c, "Thursday group")
    weekly(c, m, ["thu"], ["19:00"], "2026-11-01")
    citation = cite(c, m, "2027-01-14T19:00")
    weekly(c, m, ["tue"], ["19:00"], "2027-01-05")
    %{id: proposal} = read(c, m, citation).remap_proposed
    out = tool(c, "noun_record", %{"op" => "decline", "noun" => m, "proposal" => proposal})
    assert [%{"op" => "decline_remap"}] = Jason.decode!(out)
    assert read(c, m, citation).remap_proposed == nil
  end

  test "review 8: accepting a pass's proposal does what recording it does, both ways and with the remap proposed",
       c do
    {n, _} = group(c)

    t =
      write(
        c,
        "time",
        %{"noun" => n, "when" => %{"at" => "2026-12-20T15:00"}, "evidence" => [c.source]},
        "people"
      )
      |> row("time")

    write(c, "accept", %{"noun" => n, "proposal" => t["id"]})
    assert doc(c, n).event.form == "one_off"
    assert on(c, "2026-12-10") == []
    assert [_] = on(c, "2026-12-20")

    launch = event(c, "Launch review")
    write(c, "time", %{"noun" => launch, "when" => %{"at" => "2026-03-02T10:00"}})
    held = cite(c, launch, "2026-03-02T10:00")

    p =
      write(
        c,
        "pattern",
        %{
          "noun" => launch,
          "rule" => %{"every" => "week", "weekdays" => ["mon"], "times" => ["10:00"]},
          "from" => "2026-03-02",
          "evidence" => [c.source]
        },
        "people"
      )
      |> row("pattern")

    write(c, "accept", %{"noun" => launch, "proposal" => p["id"]})
    e = doc(c, launch).event
    assert e.form == "recurring"
    pid = p["id"]
    assert %{slot: %{"version" => ^pid}} = EventView.occurrence(e, occ_id(held))
    assert [%{occurrence: %{occurrence: once}}] = on(c, "2026-03-02")
    assert once == occ_id(held)

    m = event(c, "Thursday club")
    weekly(c, m, ["thu"], ["19:00"], "2026-11-01")
    minted = cite(c, m, "2027-01-14T19:00")

    q =
      write(
        c,
        "pattern",
        %{
          "noun" => m,
          "rule" => %{"every" => "week", "weekdays" => ["tue"], "times" => ["19:00"]},
          "from" => "2027-01-05",
          "evidence" => [c.source]
        },
        "people"
      )
      |> row("pattern")

    write(c, "accept", %{"noun" => m, "proposal" => q["id"]})
    qid = q["id"]
    assert %{slot: %{"version" => ^qid}} = read(c, m, minted).remap_proposed
  end

  test "review 9: her own inference is kept and shown; a pass names its evidence or its proposal is refused",
       c do
    n = event(c, "The call")
    rule = %{"every" => "week", "weekdays" => ["mon"], "times" => ["18:00"]}
    args = %{"op" => "pattern", "noun" => n, "rule" => rule, "from" => "2026-11-01"}

    out = tool(c, "noun_record", Map.merge(args, %{"source" => c.source, "inference" => true}))
    assert row(Jason.decode!(out), "pattern")["inference"] == true
    assert [%{inference: true}] = doc(c, n).event.versions
    assert [%{inference: true}] = EventRecall.page(doc(c, n), "Etc/UTC").event_page.versions

    m = event(c, "Other call")
    pass = Map.merge(args, %{"noun" => m, "source" => c.source})
    refused = tool(c, "noun_record", pass, :pass)
    assert {:error, _} = refused
    assert inspect(refused) =~ "names its evidence"
    assert doc(c, m).event.proposals == []
    assert inspect(Oneiroi.Brain.Bookmarks.Nouns.specs()) =~ "evidence"

    out = tool(c, "noun_record", Map.put(pass, "evidence", [c.source]), :pass)
    assert row(Jason.decode!(out), "pattern")["evidence"] == [c.source]
  end

  test "review 10: a cancellation or a move is corrected through the tool, the earlier status kept in history",
       c do
    {n, _} = group(c)
    citation = cite(c, n, "2026-12-17T19:00")

    wrong =
      write(c, "status", %{"noun" => n, "occurrence" => citation, "status" => "cancelled"})
      |> row("status")

    out =
      tool(c, "noun_record", %{
        "op" => "status",
        "noun" => n,
        "occurrence" => citation,
        "status" => "moved",
        "when" => %{"at" => "2026-12-18T19:00"},
        "supersedes" => wrong["id"],
        "source" => c.source
      })

    moved = row(Jason.decode!(out), "status")
    assert moved["supersedes"] == wrong["id"]
    assert read(c, n, citation).due == "due, moved"
    assert Enum.any?(doc(c, n).history, &(&1["id"] == wrong["id"]))

    out =
      tool(c, "noun_record", %{
        "op" => "status",
        "noun" => n,
        "occurrence" => citation,
        "status" => "reinstated",
        "supersedes" => moved["id"],
        "source" => c.source
      })

    assert row(Jason.decode!(out), "status")["supersedes"] == moved["id"]
    assert read(c, n, citation).due == "due"
    assert read(c, n, citation).time =~ "Thu 2026-12-17"
  end

  test "review 11: correcting the version an occurrence came from and an accepted time lapse a report; a later change does not",
       c do
    n = event(c, "Book club")
    rule = %{"every" => "month", "nth" => -1, "weekday" => "fri"}

    v =
      write(c, "pattern", %{"noun" => n, "rule" => rule, "from" => "2026-11-01"}) |> id("pattern")

    corrected = file(c, "occurrence_miscomputed", cite(c, n, "2026-12-25"))

    write(c, "pattern", %{
      "noun" => n,
      "rule" => %{"every" => "month", "nth" => -1, "weekday" => "thu"},
      "from" => "2026-11-01",
      "supersedes" => v
    })

    assert Seshat.memory_readback(c.id, filing(c, corrected.number), turn(c)).effect.state ==
             "lapsed"

    visa = event(c, "Visa deadline")
    write(c, "time", %{"noun" => visa, "when" => %{"day" => "2027-02-12"}})
    accepted = file(c, "occurrence_miscomputed", cite(c, visa, "2027-02-12"))

    t =
      write(
        c,
        "time",
        %{"noun" => visa, "when" => %{"day" => "2027-02-19"}, "evidence" => [c.source]},
        "people"
      )
      |> row("time")

    assert Seshat.memory_readback(c.id, filing(c, accepted.number), turn(c)).effect.state ==
             "active"

    write(c, "accept", %{"noun" => visa, "proposal" => t["id"]})

    assert Seshat.memory_readback(c.id, filing(c, accepted.number), turn(c)).effect.state ==
             "lapsed"

    {g, _} = group(c)
    earlier = file(c, "occurrence_miscomputed", cite(c, g, "2026-12-10T19:00"))
    weekly(c, g, ["tue"], ["19:00"], "2027-01-05")

    assert Seshat.memory_readback(c.id, filing(c, earlier.number), turn(c)).effect.state ==
             "active"
  end

  test "review 12: noun_read and the linked search carry the summary with his dates; an audience never sees the date link",
       c do
    {:ok, number} =
      Oneiroi.Sunna.set_date(
        c.id,
        nil,
        %{title: "Alex's birthday", on: ~U[2026-12-13 12:00:00Z], kind: "anniversary"},
        c.w
      )

    alex = noun(c, "Alex", "person")
    n = event(c, "Alex's birthday")

    write(c, "pattern", %{
      "noun" => n,
      "rule" => %{"every" => "year", "month" => 12, "day" => 13},
      "from" => "2020-01-01"
    })

    observe(c, n, "His date is #{c.slug}:date/#{number}")
    observe(c, n, "For Alex", %{"links" => [alex]})

    read = tool(c, "noun_read", %{"noun" => n}) |> tool_text()
    assert read =~ "Next: Sun 2026-12-13"
    assert read =~ "His date, Alex's birthday: in 12 day(s)"

    linked = tool(c, "noun_search", %{"linked" => alex}) |> tool_text()
    assert linked =~ "Next: Sun 2026-12-13"
    assert linked =~ "His date, Alex's birthday: in 12 day(s)"

    theirs = tool(c, "noun_read", %{"noun" => n}, c.house) |> tool_text()
    assert theirs =~ "Next: Sun 2026-12-13"
    refute theirs =~ "His date"
    refute theirs =~ "date/#{number}"
    refute tool(c, "noun_search", %{"linked" => alex}, c.house) |> tool_text() =~ "His date"
  end

  test "review 13: a join shows both halves' observations, by either citation, by time and in the last-time link",
       c do
    one = event(c, "Planning meeting")
    other = event(c, "Friday sync")
    weekly(c, one, ["fri"], ["10:00"], "2026-01-01")
    weekly(c, other, ["fri"], ["10:00"], "2026-01-01")
    a = cite(c, one, "2026-02-06T10:00")
    b = cite(c, other, "2026-02-06T10:00")
    observe(c, one, "Long agenda", %{"about" => [a], "observed" => "2026-02-06T12:00:00Z"})
    observe(c, other, "Ran over", %{"about" => [b], "observed" => "2026-02-06T12:00:00Z"})
    write(c, "merge", %{"noun" => one, "other" => other})
    write(c, "join", %{"noun" => one, "occurrence" => a, "with" => b})

    for citation <- [a, b] do
      assert {:ok, opened} = Seshat.follow(c.actor, c.slug <> ":" <> citation, [])
      assert opened.content =~ "Long agenda"
      assert opened.content =~ "Ran over"
      text = tool(c, "noun_read", %{"noun" => citation}) |> tool_text()
      assert text =~ "Long agenda" and text =~ "Ran over"
    end

    assert [%{line: line, occurrence: %{occurrence: kept}}] = on(c, "2026-02-06")
    assert line =~ occ_id(a) and line =~ occ_id(b)
    texts = Enum.map(EventRecall.occurrence(doc(c, one), kept, "Etc/UTC").observations, & &1.text)
    assert Enum.sort(texts) == ["Long agenda", "Ran over"]

    FakeClock.put(~U[2026-02-13 08:00:00.000000Z])
    assert [_ | _] = lines = notice(c)
    assert Enum.all?(lines, &(&1 =~ "Long agenda" and &1 =~ "Ran over"))

    write(c, "split", %{"noun" => one})
    assert Enum.map(read(c, one, a).observations, & &1.text) == ["Long agenda"]
  end

  test "65.8/q1 2: reinstated takes away only the status it names", c do
    {n, _} = group(c)
    citation = cite(c, n, "2026-12-17T19:00")

    move =
      write(c, "status", %{
        "noun" => n,
        "occurrence" => citation,
        "status" => "moved",
        "when" => %{"at" => "2026-12-22T19:00"}
      })
      |> row("status")

    cancel =
      write(c, "status", %{"noun" => n, "occurrence" => citation, "status" => "cancelled"})
      |> row("status")

    reinstated =
      write(c, "status", %{
        "noun" => n,
        "occurrence" => citation,
        "status" => "reinstated",
        "supersedes" => cancel["id"]
      })
      |> row("status")

    refute reinstated["text"] =~ ~r/wrong|mistake/i
    assert read(c, n, citation).due == "due, moved"
    assert read(c, n, citation).time =~ "Tue 2026-12-22"
    ids = Enum.map(doc(c, n).history, & &1["id"])
    assert cancel["id"] in ids and reinstated["id"] in ids

    other = cite(c, n, "2026-12-24T19:00")

    moved =
      write(c, "status", %{
        "noun" => n,
        "occurrence" => other,
        "status" => "moved",
        "when" => %{"at" => "2026-12-29T19:00"}
      })
      |> row("status")

    write(c, "status", %{"noun" => n, "occurrence" => other, "status" => "cancelled"})

    write(c, "status", %{
      "noun" => n,
      "occurrence" => other,
      "status" => "reinstated",
      "supersedes" => moved["id"]
    })

    assert read(c, n, other).due == "cancelled"
    assert read(c, n, other).time =~ "Thu 2026-12-24"
    assert move["id"]
  end

  test "65.8/q1 3: reinstated names a standing status of the same occurrence, else it is refused by name",
       c do
    {n, _} = group(c)
    citation = cite(c, n, "2026-12-17T19:00")
    elsewhere = cite(c, n, "2026-12-24T19:00")

    cancel =
      write(c, "status", %{"noun" => n, "occurrence" => citation, "status" => "cancelled"})
      |> row("status")

    reinstate = fn occurrence, supersedes ->
      Nouns.write(
        c.id,
        %{
          "op" => "status",
          "noun" => n,
          "occurrence" => occurrence,
          "status" => "reinstated",
          "supersedes" => supersedes,
          "source" => c.source
        },
        c.actor
      )
    end

    assert {:error, e} = reinstate.(citation, nil)
    assert inspect(e) =~ "supersedes"
    assert {:error, e} = reinstate.(elsewhere, cancel["id"])
    assert inspect(e) =~ "this occurrence"
    assert {:ok, _} = reinstate.(citation, cancel["id"])
    assert {:error, e} = reinstate.(citation, cancel["id"])
    assert inspect(e) =~ "already"

    write(c, "status", %{"noun" => n, "occurrence" => citation, "status" => "cancelled"})
    assert read(c, n, citation).due == "cancelled"
  end

  test "65.8/q1 4: a reinstatement carries the cancellation's domain; one a reader cannot reach leaves it cancelled",
       c do
    {n, _} = group(c)
    private = cite(c, n, "2026-12-17T19:00")

    hidden =
      write(c, "status", %{
        "noun" => n,
        "occurrence" => private,
        "status" => "cancelled",
        "source" => c.private
      })
      |> row("status")

    write(c, "status", %{
      "noun" => n,
      "occurrence" => private,
      "status" => "reinstated",
      "supersedes" => hidden["id"]
    })

    seen = doc(c, n, c.house)
    refute Enum.any?(seen.history, &(&1["status"] == "reinstated"))
    refute Jason.encode!(seen) =~ hidden["id"]
    assert read(c, n, private).due == "due"

    common = cite(c, n, "2026-12-24T19:00")

    cancel =
      write(c, "status", %{"noun" => n, "occurrence" => common, "status" => "cancelled"})
      |> row("status")

    write(c, "status", %{
      "noun" => n,
      "occurrence" => common,
      "status" => "reinstated",
      "supersedes" => cancel["id"],
      "source" => c.private
    })

    assert read(c, n, common).due == "due"
    assert read(c, n, common, c.house).due == "cancelled"
  end

  # ---- 65.10, third round ----

  defp placed(c, n, obs, reader \\ :resident), do: doc(c, n, reader).event.attachments[obs]

  defp hidden_placement?(c, n, obs) do
    seen = doc(c, n, c.house)
    assert Enum.any?(seen.observations, &(&1["id"] == obs))

    not Map.has_key?(seen.event.attachments, obs) and
      not Enum.any?(seen.history, &(&1["op"] == "place"))
  end

  test "65.10 1a: a placement carries a private move it relied on; the household reads the observation as one of the event as a whole",
       c do
    {n, _} = group(c)

    moved =
      write(c, "status", %{
        "noun" => n,
        "at" => "2026-12-17T19:00",
        "status" => "moved",
        "when" => %{"at" => "2026-12-15T19:00"},
        "source" => c.private
      })
      |> row("status")

    obs =
      observe(c, n, "Good one tonight", %{
        "refers" => "today",
        "observed" => "2026-12-15T21:00:00Z"
      })
      |> id("observe")

    occ = moved["occurrence"]
    assert %{how: "placed", occurrences: [^occ]} = placed(c, n, obs)
    assert %{how: "placed", occurrences: [^occ]} = placed(c, n, obs, c.sponsor)

    assert hidden_placement?(c, n, obs)
    seen = doc(c, n, c.house)
    refute Enum.any?(seen.history, &(&1["op"] == "mint"))
    refute Jason.encode!(seen) =~ moved["id"]
    refute Jason.encode!(seen) =~ occ
  end

  test "65.10 1b: a placement carries a private cancellation it passed over, and its mint shows nobody who cannot see it",
       c do
    {n, _} = group(c)

    write(c, "status", %{
      "noun" => n,
      "at" => "2026-12-17T19:00",
      "status" => "cancelled",
      "source" => c.private
    })

    rows =
      observe(c, n, "Better than the week before", %{
        "refers" => "last time",
        "observed" => "2026-12-18T10:00:00Z"
      })

    obs = id(rows, "observe")
    mint = row(rows, "mint")
    assert %{"slot" => %{"start" => "2026-12-10T19:00:00"}} = mint
    occ = mint["occurrence"]
    assert %{how: "placed", occurrences: [^occ]} = placed(c, n, obs)
    assert %{how: "placed", occurrences: [^occ]} = placed(c, n, obs, c.sponsor)

    assert hidden_placement?(c, n, obs)
    seen = doc(c, n, c.house)
    refute Enum.any?(seen.history, &(&1["op"] == "mint"))
    refute Jason.encode!(seen) =~ occ
    assert [%{line: line}] = on(c, "2026-12-10", c.house)
    refute line =~ occ
    assert [%{line: due}] = on(c, "2026-12-17", c.house)
    assert due =~ "due"
  end

  test "65.10 1c: a private status that made no difference hides nothing, and the reason names no row the reader cannot reach",
       c do
    {n, v} = group(c)

    write(c, "status", %{
      "noun" => n,
      "at" => "2026-12-03T19:00",
      "status" => "cancelled",
      "source" => c.private
    })

    shifted =
      write(c, "status", %{
        "noun" => n,
        "at" => "2026-12-10T19:00",
        "status" => "moved",
        "when" => %{"at" => "2026-12-10T20:00"},
        "source" => c.private
      })
      |> row("status")

    obs =
      observe(c, n, "Short one", %{"refers" => "last time", "observed" => "2026-12-11T10:00:00Z"})
      |> id("observe")

    occ = shifted["occurrence"]
    assert %{occurrences: [^occ]} = placed(c, n, obs)
    seen = doc(c, n, c.house)

    assert %{how: "placed", occurrences: [^occ], reason: %{"version" => ^v}} =
             seen.event.attachments[obs]

    refute Jason.encode!(seen) =~ shifted["id"]
  end

  test "65.10 1d: an occurrence privately moved away from a day leaves one there for her and two for the household",
       c do
    n = event(c, "Clinic")
    weekly(c, n, ["thu"], ["15:00", "19:00"], "2026-11-01")

    write(c, "status", %{
      "noun" => n,
      "at" => "2026-12-17T19:00",
      "status" => "moved",
      "when" => %{"at" => "2026-12-18T19:00"},
      "source" => c.private
    })

    obs =
      observe(c, n, "Long wait today", %{
        "refers" => "today",
        "observed" => "2026-12-17T21:00:00Z"
      })
      |> id("observe")

    assert %{how: "placed", occurrences: [_]} = placed(c, n, obs)
    assert hidden_placement?(c, n, obs)
  end

  test "65.10 1e: next time, the last n and a weekday carry the private statuses they relied on",
       c do
    {n, _} = group(c)

    cancel =
      write(c, "status", %{
        "noun" => n,
        "at" => "2026-12-17T19:00",
        "status" => "cancelled",
        "source" => c.private
      })
      |> row("status")

    next =
      observe(c, n, "Looking forward to it", %{
        "refers" => "next time",
        "observed" => "2026-12-15T10:00:00Z"
      })

    obs = id(next, "observe")
    assert %{how: "placed", occurrences: [skipped_to]} = placed(c, n, obs)
    refute skipped_to == cancel["occurrence"]
    assert row(next, "mint")["slot"]["start"] == "2026-12-24T19:00:00"
    assert hidden_placement?(c, n, obs)

    two =
      observe(c, n, "The last two were rough", %{
        "refers" => "the last two",
        "observed" => "2026-12-18T10:00:00Z"
      })
      |> id("observe")

    assert %{how: "placed", occurrences: [_, _]} = placed(c, n, two)
    assert hidden_placement?(c, n, two)

    m = event(c, "Choir")
    weekly(c, m, ["thu"], ["19:00"], "2026-11-01")

    write(c, "status", %{
      "noun" => m,
      "at" => "2026-12-17T19:00",
      "status" => "moved",
      "when" => %{"at" => "2026-12-18T19:00"},
      "source" => c.private
    })

    friday =
      observe(c, m, "Friday's was fine", %{
        "refers" => "last friday",
        "observed" => "2026-12-19T10:00:00Z"
      })
      |> id("observe")

    assert %{how: "placed"} = placed(c, m, friday)
    assert hidden_placement?(c, m, friday)
  end

  test "65.10 1f: a private pattern version or a private end that decided the answer hides the placement",
       c do
    {n, _} = group(c)
    tue = %{"every" => "week", "weekdays" => ["tue"], "times" => ["19:00"]}

    write(c, "pattern", %{
      "noun" => n,
      "rule" => tue,
      "from" => "2026-12-08",
      "source" => c.private
    })

    obs =
      observe(c, n, "Tuesdays suit me", %{
        "refers" => "last time",
        "observed" => "2026-12-18T10:00:00Z"
      })
      |> id("observe")

    assert %{how: "placed"} = placed(c, n, obs)
    assert hidden_placement?(c, n, obs)

    {m, v} = group(c)
    ended = write(c, "end", %{"noun" => m, "part" => v, "at" => "2026-12-12"}) |> id("end")
    write(c, "narrow", %{"noun" => m, "part" => ended, "domain" => "recovery"})

    last =
      observe(c, m, "The last one", %{
        "refers" => "last time",
        "observed" => "2026-12-18T10:00:00Z"
      })
      |> id("observe")

    assert %{how: "placed"} = placed(c, m, last)
    assert hidden_placement?(c, m, last)
  end

  # ---- 65.10, fourth round: a placement checked on each reader's read ----

  test "65.10r4 1a: a common cancellation narrowed after a placement passed over it hides the placement from the household",
       c do
    {n, _} = group(c)

    cancel =
      write(c, "status", %{"noun" => n, "at" => "2026-12-17T19:00", "status" => "cancelled"})
      |> row("status")

    rows =
      observe(c, n, "Better than the week before", %{
        "refers" => "last time",
        "observed" => "2026-12-18T10:00:00Z"
      })

    obs = id(rows, "observe")
    mint = row(rows, "mint")
    assert mint["slot"]["start"] == "2026-12-10T19:00:00"
    occ = mint["occurrence"]
    assert %{how: "placed", occurrences: [^occ]} = placed(c, n, obs, c.house)

    write(c, "narrow", %{"noun" => n, "part" => cancel["id"], "domain" => "recovery"})

    assert %{how: "placed", occurrences: [^occ]} = placed(c, n, obs)
    assert %{how: "placed", occurrences: [^occ]} = placed(c, n, obs, c.sponsor)
    assert hidden_placement?(c, n, obs)
    seen = doc(c, n, c.house)
    refute Jason.encode!(seen) =~ occ
    refute Jason.encode!(seen) =~ cancel["id"]
    refute Jason.encode!(seen) =~ "local_zone"
    assert [%{line: due}] = on(c, "2026-12-17", c.house)
    assert due =~ "due"
  end

  test "65.10r4 1b: a common move narrowed after a placement relied on it hides the placement and the move's id",
       c do
    {n, _} = group(c)

    moved =
      write(c, "status", %{
        "noun" => n,
        "at" => "2026-12-17T19:00",
        "status" => "moved",
        "when" => %{"at" => "2026-12-16T19:00"}
      })
      |> row("status")

    obs =
      observe(c, n, "Good one tonight", %{
        "refers" => "today",
        "observed" => "2026-12-16T21:00:00Z"
      })
      |> id("observe")

    occ = moved["occurrence"]
    mine = moved["id"]

    assert %{how: "placed", occurrences: [^occ], reason: %{"version" => ^mine}} =
             placed(c, n, obs)

    write(c, "narrow", %{"noun" => n, "part" => mine, "domain" => "recovery"})

    assert %{how: "placed", occurrences: [^occ], reason: %{"version" => ^mine}} =
             placed(c, n, obs)

    assert %{how: "placed", occurrences: [^occ]} = placed(c, n, obs, c.sponsor)
    assert hidden_placement?(c, n, obs)
    seen = doc(c, n, c.house)
    refute Jason.encode!(seen) =~ mine
    refute Jason.encode!(seen) =~ occ
  end

  defp reinstated_thursday(c, source) do
    {n, _} = group(c)

    cancel =
      write(c, "status", %{"noun" => n, "at" => "2026-12-17T19:00", "status" => "cancelled"})
      |> row("status")

    back =
      write(c, "status", %{
        "noun" => n,
        "at" => "2026-12-17T19:00",
        "status" => "reinstated",
        "supersedes" => cancel["id"],
        "source" => source
      })
      |> row("status")

    obs =
      observe(c, n, "Looking forward to it", %{
        "refers" => "next time",
        "observed" => "2026-12-15T10:00:00Z"
      })
      |> id("observe")

    {n, cancel, back, obs}
  end

  test "65.10r4 1c: a common cancellation and its reinstatement, the reinstatement narrowed later: the household reads 12-17 cancelled with no placement on it",
       c do
    {n, cancel, back, obs} = reinstated_thursday(c, c.source)
    occ = cancel["occurrence"]
    assert %{how: "placed", occurrences: [^occ]} = placed(c, n, obs, c.house)

    write(c, "narrow", %{"noun" => n, "part" => back["id"], "domain" => "recovery"})

    assert %{how: "placed", occurrences: [^occ]} = placed(c, n, obs)
    assert %{how: "placed", occurrences: [^occ]} = placed(c, n, obs, c.sponsor)
    assert hidden_placement?(c, n, obs)
    assert [%{line: line}] = on(c, "2026-12-17", c.house)
    assert line =~ "cancelled"
    refute Jason.encode!(doc(c, n, c.house)) =~ back["id"]
  end

  test "65.10r4 1d: a common cancellation and a reinstatement private from the start: the household reads 12-17 cancelled with no placement on it",
       c do
    {n, cancel, back, obs} = reinstated_thursday(c, c.private)
    occ = cancel["occurrence"]

    assert %{how: "placed", occurrences: [^occ]} = placed(c, n, obs)
    assert %{how: "placed", occurrences: [^occ]} = placed(c, n, obs, c.sponsor)
    assert hidden_placement?(c, n, obs)
    assert [%{line: line}] = on(c, "2026-12-17", c.house)
    assert line =~ "cancelled"
    refute Jason.encode!(doc(c, n, c.house)) =~ back["id"]
  end

  test "65.10r4 1e: acts that made no difference, narrowed after the placement, hide nothing, and the reason names the version the household resolves",
       c do
    {n, v} = group(c)

    early =
      write(c, "status", %{"noun" => n, "at" => "2026-12-03T19:00", "status" => "cancelled"})
      |> row("status")

    shifted =
      write(c, "status", %{
        "noun" => n,
        "at" => "2026-12-10T19:00",
        "status" => "moved",
        "when" => %{"at" => "2026-12-10T20:00"}
      })
      |> row("status")

    obs =
      observe(c, n, "Short one", %{"refers" => "last time", "observed" => "2026-12-11T10:00:00Z"})
      |> id("observe")

    occ = shifted["occurrence"]
    mine = shifted["id"]

    for part <- [early["id"], mine],
        do: write(c, "narrow", %{"noun" => n, "part" => part, "domain" => "recovery"})

    assert %{how: "placed", occurrences: [^occ], reason: %{"version" => ^mine}} =
             placed(c, n, obs)

    seen = doc(c, n, c.house)

    assert %{how: "placed", occurrences: [^occ], reason: %{"version" => ^v}} =
             seen.event.attachments[obs]

    refute Jason.encode!(seen) =~ mine
    refute Jason.encode!(seen) =~ early["id"]
  end

  test "65.10r4 1f: acts recorded after a placement never count against it", c do
    {n, _} = group(c)

    # Something before it the household cannot reach, so its read checks.
    write(c, "status", %{
      "noun" => n,
      "at" => "2026-12-03T19:00",
      "status" => "cancelled",
      "source" => c.private
    })

    obs =
      observe(c, n, "Better than the week before", %{
        "refers" => "last time",
        "observed" => "2026-12-18T10:00:00Z"
      })
      |> id("observe")

    assert %{how: "placed", occurrences: [occ]} = placed(c, n, obs, c.house)

    # A cancellation recorded after it, which the household reaches.
    write(c, "status", %{"noun" => n, "at" => "2026-12-17T19:00", "status" => "cancelled"})

    assert %{how: "placed", occurrences: [^occ]} = placed(c, n, obs)
    assert %{how: "placed", occurrences: [^occ]} = placed(c, n, obs, c.house)
  end

  test "65.10 2: a cancelled occurrence is never Next: noun_read and the linked search name the next one due, the cancelled one marked",
       c do
    sam = noun(c, "Sam", "person")
    {n, _} = group(c)
    observe(c, n, "Sam runs it", %{"links" => [sam]})
    write(c, "status", %{"noun" => n, "at" => "2026-12-03T19:00", "status" => "cancelled"})
    said = "Next: Thu 2026-12-10 19:00 (before it, Thu 2026-12-03 19:00 cancelled)."

    read = tool(c, "noun_read", %{"noun" => n}) |> tool_text()
    assert read =~ said
    refute read =~ "Next: Thu 2026-12-03"

    linked = tool(c, "noun_search", %{"linked" => sam}) |> tool_text()
    assert linked =~ said
    refute linked =~ "Next: Thu 2026-12-03"
  end

  test "65.10 3: an all-day pattern lasting days runs whole local days, said in days; a part day is refused by name",
       c do
    n = event(c, "Summer week")
    rule = %{"every" => "year", "month" => 7, "day" => 3, "minutes" => 10_080}

    args = %{
      "op" => "pattern",
      "noun" => n,
      "rule" => rule,
      "from" => "2026-01-01",
      "source" => c.source
    }

    out = tool(c, "noun_record", args)

    assert row(Jason.decode!(out), "pattern")["text"] ==
             "Every year on 3 July, all day, for 7 days"

    assert [_] = on(c, "2027-07-08")
    assert [_] = on(c, "2027-07-09")
    assert [] = on(c, "2027-07-10")

    refused = tool(c, "noun_record", put_in(args, ["rule", "minutes"], 90))
    assert {:error, _} = refused
    assert inspect(refused) =~ "whole days"

    across =
      EventTime.slot_interval(
        %{"times" => [], "minutes" => 10_080},
        ~N[2027-03-25 00:00:00],
        "Europe/London"
      )

    assert DateTime.compare(across.from, ~U[2027-03-25 00:00:00Z]) == :eq
    assert DateTime.compare(across.to, ~U[2027-03-31 23:00:00Z]) == :eq
  end

  test "65.10 4: accepting works out again what a proposal changes from what is in force, and refuses a stale correction, one-off time included",
       c do
    mon = %{"every" => "week", "weekdays" => ["mon"], "times" => ["19:00"]}
    {n, v1} = group(c)

    p =
      write(
        c,
        "pattern",
        %{"noun" => n, "rule" => mon, "from" => "2027-01-04", "evidence" => [c.source]},
        "people"
      )
      |> row("pattern")

    assert p["changes"] == v1
    v2 = weekly(c, n, ["tue"], ["19:00"], "2026-12-15")
    out = tool(c, "noun_record", %{"op" => "accept", "noun" => n, "proposal" => p["id"]})
    assert row(Jason.decode!(out), "accept")["changes"] == v2
    assert for(x <- doc(c, n).event.versions, x.in_force, is_nil(x.to), do: x.id) == [p["id"]]
    assert [_] = on(c, "2027-01-11")
    assert [] = on(c, "2027-01-12")
    assert Enum.find(doc(c, n).history, &(&1["id"] == p["id"]))["changes"] == v1

    {m, w1} = group(c)

    q =
      write(
        c,
        "pattern",
        %{
          "noun" => m,
          "rule" => mon,
          "from" => "2026-11-01",
          "supersedes" => w1,
          "evidence" => [c.source]
        },
        "people"
      )
      |> row("pattern")

    weekly(c, m, ["wed"], ["19:00"], "2026-11-01", %{"supersedes" => w1})
    refused = tool(c, "noun_record", %{"op" => "accept", "noun" => m, "proposal" => q["id"]})
    assert {:error, _} = refused
    assert inspect(refused) =~ "no longer in force"

    t = event(c, "Interview")
    t1 = write(c, "time", %{"noun" => t, "when" => %{"at" => "2027-02-01T10:00"}}) |> id("time")

    tp =
      write(
        c,
        "time",
        %{
          "noun" => t,
          "when" => %{"at" => "2027-02-02T10:00"},
          "supersedes" => t1,
          "evidence" => [c.source]
        },
        "people"
      )
      |> row("time")

    write(c, "time", %{"noun" => t, "when" => %{"at" => "2027-02-03T10:00"}, "supersedes" => t1})
    refused = tool(c, "noun_record", %{"op" => "accept", "noun" => t, "proposal" => tp["id"]})
    assert {:error, _} = refused
    assert inspect(refused) =~ "no longer in force"
    interview = fn day -> Enum.filter(on(c, day), &(&1.doc.noun == t)) end
    assert [_] = interview.("2027-02-03")
    assert [] = interview.("2027-02-02")
  end

  test "65.10 5: she declines a pass's pattern or time, a joined pair's proposal leaves pending, and a declined proposal is refused by name",
       c do
    mon = %{"every" => "week", "weekdays" => ["mon"], "times" => ["18:00"]}
    n = event(c, "The call")

    p =
      write(
        c,
        "pattern",
        %{"noun" => n, "rule" => mon, "from" => "2026-11-01", "evidence" => [c.source]},
        "people"
      )
      |> row("pattern")

    out = tool(c, "noun_record", %{"op" => "decline", "noun" => n, "proposal" => p["id"]})
    pid = p["id"]
    assert [%{"op" => "decline", "part" => ^pid}] = Jason.decode!(out)
    assert doc(c, n).event.proposals == []
    assert Enum.any?(doc(c, n).history, &(&1["id"] == pid))
    assert on(c, "2026-12-07") == []
    refused = tool(c, "noun_record", %{"op" => "accept", "noun" => n, "proposal" => pid})
    assert {:error, _} = refused
    assert inspect(refused) =~ "declined"

    t = event(c, "Dentist")

    tp =
      write(
        c,
        "time",
        %{"noun" => t, "when" => %{"at" => "2026-12-20T15:00"}, "evidence" => [c.source]},
        "people"
      )
      |> row("time")

    tool(c, "noun_record", %{"op" => "decline", "noun" => t, "proposal" => tp["id"]})
    assert doc(c, t).event.proposals == []
    assert on(c, "2026-12-20") == []
    refused = tool(c, "noun_record", %{"op" => "accept", "noun" => t, "proposal" => tp["id"]})
    assert inspect(refused) =~ "declined"

    {g, _} = group(c)

    propose = fn a, b ->
      write(
        c,
        "propose_join",
        %{"noun" => g, "occurrence" => a, "with" => b, "text" => "One meeting, run long"},
        "people"
      )
      |> row("propose_join")
    end

    j = propose.(cite(c, g, "2026-12-03T19:00"), cite(c, g, "2026-12-10T19:00"))
    tool(c, "noun_record", %{"op" => "accept", "noun" => g, "proposal" => j["id"]})
    assert doc(c, g).event.proposals == []

    a = cite(c, g, "2026-12-17T19:00")
    b = cite(c, g, "2026-12-24T19:00")
    propose.(a, b)
    write(c, "join", %{"noun" => g, "occurrence" => a, "with" => b})
    assert doc(c, g).event.proposals == []

    a = cite(c, g, "2026-12-31T19:00")
    b = cite(c, g, "2027-01-07T19:00")
    j = propose.(a, b)
    tool(c, "noun_record", %{"op" => "decline", "noun" => g, "proposal" => j["id"]})
    refused = tool(c, "noun_record", %{"op" => "accept", "noun" => g, "proposal" => j["id"]})
    assert {:error, _} = refused
    assert inspect(refused) =~ "declined"
    write(c, "join", %{"noun" => g, "occurrence" => a, "with" => b})

    m = event(c, "Thursday club")
    weekly(c, m, ["thu"], ["19:00"], "2026-11-01")
    citation = cite(c, m, "2027-01-14T19:00")
    weekly(c, m, ["tue"], ["19:00"], "2027-01-05")
    %{id: remap} = read(c, m, citation).remap_proposed
    tool(c, "noun_record", %{"op" => "decline", "noun" => m, "proposal" => remap})
    refused = tool(c, "noun_record", %{"op" => "accept", "noun" => m, "proposal" => remap})
    assert {:error, _} = refused
    assert inspect(refused) =~ "declined"
  end

  # ---- 65.10, fourth round: every row rests on what it rests on ----

  defp narrow(c, n, part),
    do: write(c, "narrow", %{"noun" => n, "part" => part, "domain" => "recovery"})

  defp proposal(c, n, op, fields) do
    c
    |> write(op, Map.merge(%{"noun" => n, "evidence" => [c.source]}, fields), "people")
    |> row(op)
  end

  defp accept(c, n, p), do: c |> write("accept", %{"noun" => n, "proposal" => p}) |> id("accept")

  defp ops(seen), do: Enum.map(seen.history, & &1["op"])

  test "65.10r4 2a: a private one-off time ends a common pattern only where the time is reached, recorded or accepted",
       c do
    {n, _} = group(c)

    t =
      write(c, "time", %{
        "noun" => n,
        "when" => %{"at" => "2026-12-20T15:00"},
        "source" => c.private
      })
      |> id("time")

    assert doc(c, n).event.form == "one_off"
    assert on(c, "2026-12-10") == []
    seen = doc(c, n, c.house)
    assert seen.event.form == "recurring"
    refute "end" in ops(seen)
    refute Jason.encode!(seen) =~ t
    assert [_] = on(c, "2026-12-10", c.house)

    {m, _} = group(c)

    p =
      proposal(c, m, "time", %{
        "when" => %{"at" => "2026-12-20T15:00"},
        "source" => c.private,
        "evidence" => [c.private]
      })

    accept(c, m, p["id"])
    assert doc(c, m).event.form == "one_off"
    seen = doc(c, m, c.house)
    assert seen.event.form == "recurring"
    refute "end" in ops(seen)
    assert [_] = on(c, "2026-12-10", c.house) |> Enum.filter(&(&1.doc.noun == m))
  end

  test "65.10r4 2b: a remap proposal rests on the accept that stopped the occurrence, so a narrowed accept hides it",
       c do
    {n, _} = group(c)
    held = cite(c, n, "2026-12-17T19:00")
    fri = %{"every" => "week", "weekdays" => ["fri"], "times" => ["19:00"]}
    p = proposal(c, n, "pattern", %{"rule" => fri, "from" => "2026-12-16"})
    a = accept(c, n, p["id"])
    pid = p["id"]

    assert %{slot: %{"version" => ^pid, "start" => "2026-12-18T19:00:00"}} =
             read(c, n, held).remap_proposed

    narrow(c, n, a)
    assert %{slot: %{"version" => ^pid}} = read(c, n, held).remap_proposed
    assert read(c, n, held, c.sponsor).remap_proposed
    seen = doc(c, n, c.house)
    refute "propose_remap" in ops(seen)
    assert read(c, n, held, c.house).remap_proposed == nil
    assert read(c, n, held, c.house).due == "due"
  end

  test "65.10r4 2c: a remap is proposed only to a slot from where the change takes effect, else nothing",
       c do
    {n, _} = group(c)
    held = cite(c, n, "2026-12-17T19:00")
    write(c, "status", %{"noun" => n, "occurrence" => held, "status" => "cancelled"})

    write(c, "pattern", %{
      "noun" => n,
      "rule" => %{"every" => "month", "day" => 28, "times" => ["19:00"]},
      "from" => "2026-12-16",
      "source" => c.private
    })

    assert read(c, n, held).remap_proposed == nil
    assert read(c, n, held, c.house).remap_proposed == nil
    refute "propose_remap" in ops(doc(c, n))
    refute "propose_remap" in ops(doc(c, n, c.house))
    assert read(c, n, held, c.house).due == "cancelled"

    {m, _} = group(c)
    moved = cite(c, m, "2026-12-17T19:00")
    weekly(c, m, ["fri"], ["19:00"], "2026-12-16")

    assert %{slot: %{"start" => "2026-12-18T19:00:00"}} = read(c, m, moved).remap_proposed
    refute proposed_text(c, m) =~ "now in force"
  end

  defp proposed_text(c, n),
    do: Enum.find(doc(c, n).history, &(&1["op"] == "propose_remap"))["text"]

  test "65.10r4 2: binding a one-off's occurrence on accepting rests on the accept, so a narrowed accept hides the remap",
       c do
    n = event(c, "Launch review")
    write(c, "time", %{"noun" => n, "when" => %{"at" => "2026-12-03T10:00"}})
    held = cite(c, n, "2026-12-03T10:00")
    thu = %{"every" => "week", "weekdays" => ["thu"], "times" => ["10:00"]}
    p = proposal(c, n, "pattern", %{"rule" => thu, "from" => "2026-12-03"})
    a = accept(c, n, p["id"])
    pid = p["id"]
    assert %{slot: %{"version" => ^pid}} = EventView.occurrence(doc(c, n).event, occ_id(held))

    narrow(c, n, a)
    assert %{slot: %{"version" => ^pid}} = EventView.occurrence(doc(c, n).event, occ_id(held))
    seen = doc(c, n, c.house)
    assert seen.event.form == "one_off"
    refute "remap" in ops(seen)
    assert %{slot: %{"once" => true}} = EventView.occurrence(seen.event, occ_id(held))
  end

  test "65.10r4 2: a mint, a candidate and a remap on an accepted proposal's slot rest on its accept",
       c do
    n = event(c, "Thursday group")
    thu = %{"every" => "week", "weekdays" => ["thu"], "times" => ["19:00"]}
    p = proposal(c, n, "pattern", %{"rule" => thu, "from" => "2026-11-01"})
    a = accept(c, n, p["id"])
    narrow(c, n, a)

    write(c, "status", %{"noun" => n, "at" => "2026-12-17T19:00", "status" => "cancelled"})
    assert [%{line: line}] = on(c, "2026-12-17")
    assert line =~ "cancelled"
    seen = doc(c, n, c.house)
    refute Enum.any?(ops(seen), &(&1 in ~w(mint status)))
    assert on(c, "2026-12-17", c.house) == []

    obs =
      observe(c, n, "Rough, the one before the holiday", %{
        "refers" => "the one before the holiday",
        "observed" => "2026-12-28T10:00:00Z"
      })
      |> id("observe")

    write(
      c,
      "placement_candidate",
      %{"noun" => n, "part" => obs, "considered" => ["2026-12-10T19:00", "2026-12-24T19:00"]},
      "people"
    )

    assert [%{part: ^obs}] = doc(c, n).event.candidates
    refute "placement_candidate" in ops(doc(c, n, c.house))

    {m, _} = group(c)
    early = cite(c, m, "2026-12-10T19:00")
    fri = %{"every" => "week", "weekdays" => ["fri"], "times" => ["19:00"]}
    q = proposal(c, m, "pattern", %{"rule" => fri, "from" => "2027-01-01"})
    narrow(c, m, accept(c, m, q["id"]))

    write(c, "remap", %{
      "noun" => m,
      "occurrence" => early,
      "slot" => %{"version" => q["id"], "start" => "2027-01-01T19:00:00"}
    })

    assert read(c, m, early).time =~ "2027-01-01"
    refute "remap" in ops(doc(c, m, c.house))
    assert read(c, m, early, c.house).time =~ "2026-12-10"
  end

  test "65.10r4 2: a remap made by accepting rests on the proposal, and no row names one the reader cannot reach",
       c do
    {n, _} = group(c)
    held = cite(c, n, "2027-01-14T19:00")
    weekly(c, n, ["tue"], ["19:00"], "2027-01-05")
    %{id: proposal} = read(c, n, held).remap_proposed
    narrow(c, n, proposal)
    accept(c, n, proposal)
    assert read(c, n, held).time =~ "Tue 2027-01-12"
    seen = doc(c, n, c.house)
    refute "remap" in ops(seen)
    refute Jason.encode!(seen) =~ proposal

    t = event(c, "Interview")

    t1 =
      write(c, "time", %{
        "noun" => t,
        "when" => %{"at" => "2027-02-01T10:00"},
        "source" => c.private
      })
      |> id("time")

    write(c, "time", %{"noun" => t, "when" => %{"at" => "2027-02-03T10:00"}, "supersedes" => t1})
    seen = doc(c, t, c.house)
    refute Jason.encode!(seen) =~ t1
    assert [%{superseded_by: nil}] = seen.event.times

    {g, v} = group(c, %{"source" => c.private})
    weekly(c, g, ["wed"], ["19:00"], "2026-11-01", %{"supersedes" => v})
    seen = doc(c, g, c.house)
    refute Jason.encode!(seen) =~ v
    assert [%{in_force: true, supersedes: nil}] = seen.event.versions
  end

  test "65.10r4 3: a candidate that considered an occurrence held only by something private stays, naming no hidden mint",
       c do
    {n, _} = group(c)

    write(c, "status", %{
      "noun" => n,
      "at" => "2026-12-17T19:00",
      "status" => "cancelled",
      "source" => c.private
    })

    [mint] = minted(c)

    obs =
      observe(c, n, "Rough, the one before the holiday", %{
        "refers" => "the one before the holiday",
        "observed" => "2026-12-28T10:00:00Z"
      })
      |> id("observe")

    write(
      c,
      "placement_candidate",
      %{"noun" => n, "part" => obs, "considered" => ["2026-12-17T19:00", "2026-12-24T19:00"]},
      "people"
    )

    assert [%{part: ^obs}] = doc(c, n).event.candidates
    assert mint["id"] in row(doc(c, n).history, "placement_candidate")["requires"]
    seen = doc(c, n, c.house)
    assert [%{part: ^obs}] = seen.event.candidates
    refute "mint" in ops(seen)
    refute Jason.encode!(seen) =~ mint["id"]
    refute Jason.encode!(seen) =~ mint["occurrence"]
  end

  defp running(c, n, reader \\ :resident) do
    for day <- ~w(2026-12-10 2026-12-14 2026-12-15 2026-12-17 2026-12-21 2026-12-22 2026-12-24),
        do: {day, length(Enum.filter(on(c, day, reader), &(&1.doc.noun == n)))}
  end

  @mondays [
    {"2026-12-10", 0},
    {"2026-12-14", 1},
    {"2026-12-15", 0},
    {"2026-12-17", 0},
    {"2026-12-21", 1},
    {"2026-12-22", 0},
    {"2026-12-24", 0}
  ]

  test "65.10r4 4: a change from a day ends every version in force then or after, accepted or recorded, named or not",
       c do
    mon = %{"every" => "week", "weekdays" => ["mon"], "times" => ["19:00"]}
    {n, _} = group(c)
    p = proposal(c, n, "pattern", %{"rule" => mon, "from" => "2026-12-08"})
    weekly(c, n, ["tue"], ["19:00"], "2026-12-15")
    accept(c, n, p["id"])
    assert running(c, n) == @mondays

    {m, _} = group(c)
    weekly(c, m, ["tue"], ["19:00"], "2026-12-15")
    weekly(c, m, ["mon"], ["19:00"], "2026-12-08")
    assert running(c, m) == @mondays

    {g, v1} = group(c)
    weekly(c, g, ["tue"], ["19:00"], "2026-12-15")
    weekly(c, g, ["mon"], ["19:00"], "2026-12-08", %{"changes" => v1})
    assert running(c, g) == @mondays
  end

  test "65.10r4 4: a common change ending a private version names it to nobody, and each reader has one pattern at a time",
       c do
    mon = %{"every" => "week", "weekdays" => ["mon"], "times" => ["19:00"]}
    {n, _} = group(c)
    p = proposal(c, n, "pattern", %{"rule" => mon, "from" => "2026-12-08"})

    v2 =
      weekly(c, n, ["tue"], ["19:00"], "2026-12-15", %{"source" => c.private})

    accept(c, n, p["id"])
    assert running(c, n) == @mondays
    assert running(c, n, c.house) == @mondays
    refute Jason.encode!(doc(c, n, c.house)) =~ v2

    {m, _} = group(c)
    w2 = weekly(c, m, ["tue"], ["19:00"], "2026-12-15", %{"source" => c.private})
    weekly(c, m, ["mon"], ["19:00"], "2026-12-08")
    assert running(c, m) == @mondays
    assert running(c, m, c.house) == @mondays
    refute Jason.encode!(doc(c, m, c.house)) =~ w2
  end

  # ---- 65.10, fifth round ----

  defp count(c, n, day, reader \\ :resident),
    do: length(Enum.filter(on(c, day, reader), &(&1.doc.noun == n)))

  defp week(c, n, reader \\ :resident) do
    for day <- ~w(2026-12-15 2026-12-17 2026-12-21 2026-12-22 2026-12-24 2026-12-29),
        do: {day, count(c, n, day, reader)}
  end

  test "65.10r5 1: merged events keep both patterns, a change after the merge ends both, and a split gives each its own back",
       c do
    {a, _} = group(c)
    held = cite(c, a, "2026-12-24T19:00")
    b = event(c, "Tuesday group")
    weekly(c, b, ["tue"], ["19:00"], "2026-12-08")
    write(c, "merge", %{"noun" => a, "other" => b})

    assert week(c, a) == [
             {"2026-12-15", 1},
             {"2026-12-17", 1},
             {"2026-12-21", 0},
             {"2026-12-22", 1},
             {"2026-12-24", 1},
             {"2026-12-29", 1}
           ]

    refute read(c, a, held).not_generated_since
    assert for(v <- doc(c, a).event.versions, do: v.to) == [nil, nil]

    weekly(c, a, ["mon"], ["19:00"], "2026-12-20")

    assert week(c, a) == [
             {"2026-12-15", 1},
             {"2026-12-17", 1},
             {"2026-12-21", 1},
             {"2026-12-22", 0},
             {"2026-12-24", 1},
             {"2026-12-29", 0}
           ]

    assert read(c, a, held).not_generated_since
    ended = [{"2026-12-22", 0}, {"2026-12-24", 1}, {"2026-12-29", 0}]

    write(c, "split", %{"noun" => a})

    assert week(c, a) == [
             {"2026-12-15", 0},
             {"2026-12-17", 1},
             {"2026-12-21", 1},
             {"2026-12-22", 0},
             {"2026-12-24", 1},
             {"2026-12-29", 0}
           ]

    assert week(c, b) == [
             {"2026-12-15", 1},
             {"2026-12-17", 0},
             {"2026-12-21", 0},
             {"2026-12-22", 1},
             {"2026-12-24", 0},
             {"2026-12-29", 1}
           ]

    # A change recorded while they were apart ends its own side alone,
    # even read after they are merged again: B's Fridays leave A's Mondays.
    weekly(c, b, ["fri"], ["19:00"], "2026-12-26")
    write(c, "merge", %{"noun" => a, "other" => b})
    assert week(c, a) == [{"2026-12-15", 1}, {"2026-12-17", 1}, {"2026-12-21", 1}] ++ ended

    assert count(c, a, "2027-01-01") == 1
    assert count(c, a, "2027-01-04") == 1
  end

  test "65.10r5 1: a proposal made before a merge and accepted after it ends both sides; a reader who cannot reach the merge reads each event alone",
       c do
    mon = %{"every" => "week", "weekdays" => ["mon"], "times" => ["19:00"]}
    {a, _} = group(c)
    b = event(c, "Tuesday group")
    weekly(c, b, ["tue"], ["19:00"], "2026-12-08")
    p = proposal(c, b, "pattern", %{"rule" => mon, "from" => "2026-12-20"})
    write(c, "merge", %{"noun" => a, "other" => b})
    accept(c, b, p["id"])

    assert week(c, a) == [
             {"2026-12-15", 1},
             {"2026-12-17", 1},
             {"2026-12-21", 1},
             {"2026-12-22", 0},
             {"2026-12-24", 0},
             {"2026-12-29", 0}
           ]

    {x, _} = group(c)
    y = event(c, "Tuesday group")
    weekly(c, y, ["tue"], ["19:00"], "2026-12-08")
    merge = c |> write("merge", %{"noun" => x, "other" => y}) |> id("merge")
    narrow(c, x, merge)

    assert week(c, x) == [
             {"2026-12-15", 1},
             {"2026-12-17", 1},
             {"2026-12-21", 0},
             {"2026-12-22", 1},
             {"2026-12-24", 1},
             {"2026-12-29", 1}
           ]

    assert doc(c, x, c.house).sides == [x]
    assert [{_, 0}, {_, 1}, {_, 0}, {_, 0}, {_, 1}, {_, 0}] = week(c, x, c.house)
    assert [{_, 1}, {_, 0}, {_, 0}, {_, 1}, {_, 0}, {_, 1}] = week(c, y, c.house)
  end

  test "65.10r5 2: a pattern change over an occurrence postponed with no new time is recorded, reads postponed and not generated since, and its remap is measured from where it was",
       c do
    {n, _} = group(c)
    held = cite(c, n, "2026-12-17T19:00")
    write(c, "status", %{"noun" => n, "occurrence" => held, "status" => "postponed"})
    weekly(c, n, ["tue"], ["19:00"], "2026-12-15")

    read = read(c, n, held)
    assert read.not_generated_since
    assert read.due =~ "postponed, new time not known"

    assert %{slot: %{"start" => "2026-12-15T19:00:00"}, id: remap} = read.remap_proposed
    accept(c, n, remap)
    remapped = read(c, n, held)
    refute remapped.not_generated_since
    assert remapped.due =~ "postponed, new time not known"

    {m, _} = group(c)
    later = cite(c, m, "2026-12-17T19:00")
    write(c, "status", %{"noun" => m, "occurrence" => later, "status" => "postponed"})
    fri = %{"every" => "week", "weekdays" => ["fri"], "times" => ["19:00"]}
    p = proposal(c, m, "pattern", %{"rule" => fri, "from" => "2026-12-16"})
    accept(c, m, p["id"])
    read = read(c, m, later)
    assert read.not_generated_since
    assert read.due =~ "postponed, new time not known"
    assert %{slot: %{"start" => "2026-12-18T19:00:00"}} = read.remap_proposed
  end

  defp corrected_privately(c, from, correction_from) do
    {n, _} = group(c)
    tue = weekly(c, n, ["tue"], ["19:00"], from, %{"source" => c.private})
    wed = %{"every" => "week", "weekdays" => ["wed"], "times" => ["19:00"]}

    write(c, "pattern", %{
      "noun" => n,
      "rule" => wed,
      "from" => correction_from,
      "supersedes" => tue
    })

    n
  end

  test "65.10r5 3: a common correction of a private change cuts in the placement check as on the household's page, so a placement it ends is not shown",
       c do
    n = corrected_privately(c, "2026-12-29", "2026-12-01")

    rows =
      observe(c, n, "Good one today", %{"refers" => "today", "observed" => "2026-12-17T21:00:00Z"})

    obs = id(rows, "observe")
    assert row(rows, "mint")["slot"]["start"] == "2026-12-17T19:00:00"
    assert %{how: "placed", occurrences: [_]} = placed(c, n, obs)
    assert [_] = on(c, "2026-12-17")
    assert hidden_placement?(c, n, obs)
    assert on(c, "2026-12-17", c.house) == []
    refute Enum.any?(doc(c, n, c.house).history, &(&1["op"] == "mint"))
  end

  test "65.10r5 3: a common correction of a private change cuts in the placement check as on the household's page, so a placement it agrees with is shown",
       c do
    n = corrected_privately(c, "2026-12-15", "2026-12-15")

    rows =
      observe(c, n, "Better than the week before", %{
        "refers" => "last time",
        "observed" => "2026-12-18T10:00:00Z"
      })

    obs = id(rows, "observe")
    assert row(rows, "mint")["slot"]["start"] == "2026-12-16T19:00:00"
    occ = row(rows, "mint")["occurrence"]
    assert %{how: "placed", occurrences: [^occ]} = placed(c, n, obs)
    assert %{how: "placed", occurrences: [^occ]} = placed(c, n, obs, c.house)
    assert count(c, n, "2026-12-17", c.house) == 0
  end

  test "65.10r6 1A: a second placement on a mint only a placement the household loses held is not shown to it",
       c do
    n = corrected_privately(c, "2026-12-29", "2026-12-01")

    first =
      observe(c, n, "Good one today", %{"refers" => "today", "observed" => "2026-12-17T21:00:00Z"})

    m = row(first, "mint")["occurrence"]

    second =
      observe(c, n, "Still thinking about today", %{
        "refers" => "today",
        "observed" => "2026-12-17T22:00:00Z"
      })

    refute row(second, "mint")
    {o1, o2} = {id(first, "observe"), id(second, "observe")}
    assert %{how: "placed", occurrences: [^m]} = placed(c, n, o1)
    assert %{how: "placed", occurrences: [^m]} = placed(c, n, o2)
    assert [_] = on(c, "2026-12-17")

    assert hidden_placement?(c, n, o1)
    assert hidden_placement?(c, n, o2)
    seen = doc(c, n, c.house)
    refute Enum.any?(seen.history, &(&1["op"] == "mint"))
    refute Jason.encode!(seen) =~ m
    assert on(c, "2026-12-17", c.house) == []
  end

  test "65.10r6 1B: a placement on a mint only a private cancellation held is not shown to the household",
       c do
    n = corrected_privately(c, "2026-12-29", "2026-12-01")

    m =
      write(c, "status", %{
        "noun" => n,
        "at" => "2026-12-17T19:00",
        "status" => "cancelled",
        "source" => c.private
      })
      |> row("mint")
      |> Map.fetch!("occurrence")

    rows =
      observe(c, n, "Quiet evening today", %{
        "refers" => "today",
        "observed" => "2026-12-17T21:00:00Z"
      })

    refute row(rows, "mint")
    obs = id(rows, "observe")
    assert %{how: "placed", occurrences: [^m]} = placed(c, n, obs)
    assert [_] = on(c, "2026-12-17")

    assert hidden_placement?(c, n, obs)
    seen = doc(c, n, c.house)
    refute Enum.any?(seen.history, &(&1["op"] == "mint"))
    refute Jason.encode!(seen) =~ m
    assert on(c, "2026-12-17", c.house) == []
  end

  test "65.10r6 1 guard: a placement on a mint a private cancellation held, on a day the household's own pattern falls, is still shown, due",
       c do
    {n, _} = group(c)

    m =
      write(c, "status", %{
        "noun" => n,
        "at" => "2026-12-17T19:00",
        "status" => "cancelled",
        "source" => c.private
      })
      |> row("mint")
      |> Map.fetch!("occurrence")

    rows =
      observe(c, n, "Good one today", %{"refers" => "today", "observed" => "2026-12-17T21:00:00Z"})

    refute row(rows, "mint")
    obs = id(rows, "observe")
    assert %{how: "placed", occurrences: [^m]} = placed(c, n, obs)
    assert %{how: "placed", occurrences: [^m]} = placed(c, n, obs, c.house)
    assert [%{line: due}] = on(c, "2026-12-17", c.house)
    assert due =~ "due"
    refute due =~ "ancel"
  end

  # ---- 65.10r7 1: a remap, a join or a proposal of either never holds an occurrence ----

  # Common Thursdays; a private cancellation of 12-17, which mints M;
  # then a common change to Tuesdays from 12-15.
  defp privately_cancelled(c) do
    {n, _} = group(c)

    m =
      write(c, "status", %{
        "noun" => n,
        "at" => "2026-12-17T19:00",
        "status" => "cancelled",
        "source" => c.private
      })
      |> row("mint")
      |> Map.fetch!("occurrence")

    tue = weekly(c, n, ["tue"], ["19:00"], "2026-12-15")
    {n, m, tue}
  end

  defp citation_of(n, m), do: n <> "#" <> m

  defp nowhere?(c, n, m, reader) do
    seen = doc(c, n, reader)

    not Enum.any?(
      seen.history,
      &(&1["op"] in ~w(mint remap join propose_remap propose_join decline_remap decline_join))
    ) and
      not (Jason.encode!(seen) =~ m)
  end

  test "65.10r7 1A: a remap the platform proposes for an occurrence only a private cancellation held is not shown to the household, nor its mint",
       c do
    {n, m, tue} = privately_cancelled(c)

    assert %{slot: %{"version" => ^tue, "start" => "2026-12-15T19:00:00"}} =
             read(c, n, citation_of(n, m)).remap_proposed

    assert "propose_remap" in ops(doc(c, n))
    assert read(c, n, citation_of(n, m)).not_generated_since

    assert nowhere?(c, n, m, c.house)
    assert read(c, n, citation_of(n, m), c.house) == nil
    assert doc(c, n, c.house).event.proposals == []
    assert on(c, "2026-12-17", c.house) == []
    assert [%{line: due}] = on(c, "2026-12-15", c.house)
    assert due =~ "due"
  end

  test "65.10r7 1B: the remap binding a one-off writes for an occurrence only a private observation held is not shown to the household, and the slot reads due and unheld",
       c do
    n = event(c, "Launch review")
    write(c, "time", %{"noun" => n, "when" => %{"at" => "2026-12-21T10:00"}})

    rows =
      observe(c, n, "Nervous about it", %{"about" => ["2026-12-21T10:00"], "source" => c.private})

    m = row(rows, "mint")["occurrence"]
    v = weekly(c, n, ["mon"], ["10:00"], "2026-12-14")

    assert %{slot: %{"version" => ^v, "start" => "2026-12-21T10:00:00"}} =
             EventView.occurrence(doc(c, n).event, m)

    assert "remap" in ops(doc(c, n))

    assert nowhere?(c, n, m, c.house)
    assert [%{line: due, occurrence: occ}] = on(c, "2026-12-21", c.house)
    assert due =~ "due"
    refute Jason.encode!(occ) =~ m
    assert doc(c, n, c.house).event.occurrences == []
  end

  test "65.10r7 1: her own remap of an occurrence only a private cancellation held is not shown to the household; the slot it moves to reads due",
       c do
    {n, m, tue} = privately_cancelled(c)

    write(c, "remap", %{
      "noun" => n,
      "occurrence" => m,
      "slot" => %{"version" => tue, "start" => "2026-12-15T19:00:00"}
    })

    assert read(c, n, citation_of(n, m)).due == "cancelled"
    assert [_] = on(c, "2026-12-15")

    assert nowhere?(c, n, m, c.house)
    assert [%{line: due}] = on(c, "2026-12-15", c.house)
    assert due =~ "due"
    refute due =~ "ancel"
  end

  test "65.10r7 1: accepting the proposal, or declining it, is not shown to the household either",
       c do
    {n, m, _} = privately_cancelled(c)
    p = read(c, n, citation_of(n, m)).remap_proposed
    write(c, "decline", %{"noun" => n, "part" => p.id})
    assert "decline_remap" in ops(doc(c, n))
    assert nowhere?(c, n, m, c.house)

    {x, y, _} = privately_cancelled(c)
    q = read(c, x, citation_of(x, y)).remap_proposed
    accept(c, x, q.id)
    assert "remap" in ops(doc(c, x))
    assert nowhere?(c, x, y, c.house)
    assert [%{line: due}] = on(c, "2026-12-15", c.house) |> Enum.filter(&(&1.line =~ x))
    assert due =~ "due"
  end

  test "65.10r7 1: a join of an occurrence only a private cancellation held with one something common holds goes with the first; the second reads not joined",
       c do
    {n, _} = group(c)

    m =
      write(c, "status", %{
        "noun" => n,
        "at" => "2026-12-17T19:00",
        "status" => "cancelled",
        "source" => c.private
      })
      |> row("mint")
      |> Map.fetch!("occurrence")

    other = cite(c, n, "2026-12-24T19:00")
    write(c, "join", %{"noun" => n, "occurrence" => m, "with" => other})
    assert read(c, n, other).joined.with == m

    seen = doc(c, n, c.house)
    refute "join" in ops(seen)
    refute Jason.encode!(seen) =~ m
    assert [%{"op" => "mint"}] = Enum.filter(seen.history, &(&1["op"] == "mint"))
    assert %{joined: nil, due: "due"} = read(c, n, other, c.house)
    assert [%{line: due}] = on(c, "2026-12-17", c.house)
    refute due =~ "ancel"
  end

  test "65.10r7 1: a proposed join of two occurrences only private acts held is not shown to the household, nor either mint",
       c do
    {n, _} = group(c)

    [m1, m2] =
      for day <- ~w(2026-12-17 2026-12-24) do
        write(c, "status", %{
          "noun" => n,
          "at" => day <> "T19:00",
          "status" => "cancelled",
          "source" => c.private
        })
        |> row("mint")
        |> Map.fetch!("occurrence")
      end

    write(c, "propose_join", %{
      "noun" => n,
      "occurrence" => m1,
      "with" => m2,
      "text" => "Same evening?"
    })

    assert "propose_join" in ops(doc(c, n))
    assert nowhere?(c, n, m1, c.house)
    assert nowhere?(c, n, m2, c.house)
  end

  test "65.10r7 1 guard: once a common status holds the occurrence, the household sees it and the remap proposed for it",
       c do
    {n, m, _} = privately_cancelled(c)
    write(c, "status", %{"noun" => n, "occurrence" => m, "status" => "postponed"})

    seen = doc(c, n, c.house)
    assert Enum.any?(seen.history, &(&1["op"] == "mint" and &1["occurrence"] == m))
    assert "propose_remap" in ops(seen)
    assert read(c, n, citation_of(n, m), c.house).remap_proposed
    assert read(c, n, citation_of(n, m), c.house).due =~ "postponed"
  end

  defp filing(c, number), do: Enum.find(Seshat.memory_filings(c.id), &(&1.number == number))

  # ---- 65.10r6 2: after a split, rows go with their thing's side ----

  defp merged(c) do
    {a, _} = group(c)
    b = event(c, "Tuesday group")
    bv = weekly(c, b, ["tue"], ["19:00"], "2026-12-08")
    {a, b, bv}
  end

  defp held_in?(c, n, citation), do: read(c, n, citation) != nil

  test "65.10r6 2: naming one event, a citation of the other's slot mints on that side and names it; a split leaves it there",
       c do
    {a, b, _} = merged(c)
    write(c, "merge", %{"noun" => a, "other" => b})
    rows = write(c, "cite", %{"noun" => a, "at" => "2026-12-22T19:00"})
    assert row(rows, "mint")["noun"] == b
    citation = hd(rows)["citation"]
    assert citation == b <> "#" <> row(rows, "mint")["occurrence"]
    assert cite(c, a, "2026-12-22T19:00") == citation

    write(c, "split", %{"noun" => a})
    refute held_in?(c, a, citation)
    assert held_in?(c, b, citation)
    refute read(c, b, citation).not_generated_since
    assert cite(c, b, "2026-12-22T19:00") == citation
    assert for(r <- minted(c), do: r["occurrence"]) == [occ_id(citation)]
  end

  test "65.10r6 2: naming one event, a cancellation of the other's held occurrence goes with it, and a split keeps it cancelled",
       c do
    {a, b, _} = merged(c)
    held = cite(c, b, "2026-12-22T19:00")
    write(c, "merge", %{"noun" => a, "other" => b})
    rows = write(c, "status", %{"noun" => a, "occurrence" => held, "status" => "cancelled"})
    assert row(rows, "status")["noun"] == b
    assert read(c, a, held).due == "cancelled"

    write(c, "split", %{"noun" => a})
    assert read(c, b, held).due == "cancelled"
    refute Enum.any?(doc(c, a).history, &(&1["op"] == "status"))
  end

  test "65.10r6 2: naming one event, accepting the other's pending pattern goes with it, and a split keeps it in force",
       c do
    tue = %{"every" => "week", "weekdays" => ["tue"], "times" => ["19:00"]}
    {a, _} = group(c)
    b = event(c, "Tuesday group")
    p = proposal(c, b, "pattern", %{"rule" => tue, "from" => "2026-12-08"})
    write(c, "merge", %{"noun" => a, "other" => b})
    acc = accept(c, a, p["id"])
    assert Enum.find(history(c), &(&1["id"] == acc))["noun"] == b

    write(c, "split", %{"noun" => a})
    assert [{_, 1}, {_, 0}, {_, 0}, {_, 1}, {_, 0}, {_, 1}] = week(c, b)
    assert doc(c, b).event.proposals == []
    assert [{_, 0}, {_, 1}, {_, 0}, {_, 0}, {_, 1}, {_, 0}] = week(c, a)
  end

  test "65.10r6 2: a pattern recorded while merged belongs to the event she named",
       c do
    {a, b, _} = merged(c)
    write(c, "merge", %{"noun" => a, "other" => b})
    weekly(c, b, ["mon"], ["19:00"], "2026-12-20")
    write(c, "split", %{"noun" => a})
    assert count(c, b, "2026-12-21") == 1
    assert count(c, a, "2026-12-21") == 0
    assert count(c, a, "2026-12-24") == 1
  end

  test "65.10r6 2: an end she makes goes with its version; an end a change writes stays on the change's side, so a split gives the other its pattern back",
       c do
    {a, b, bv} = merged(c)
    write(c, "merge", %{"noun" => a, "other" => b})
    ended = write(c, "end", %{"noun" => a, "part" => bv, "at" => "2026-12-20"})
    assert row(ended, "end")["noun"] == b
    write(c, "split", %{"noun" => a})
    assert [{_, 1}, {_, 0}, {_, 0}, {_, 0}, {_, 0}, {_, 0}] = week(c, b)

    {x, y, _} = merged(c)
    write(c, "merge", %{"noun" => x, "other" => y})
    rows = write(c, "time", %{"noun" => x, "when" => %{"at" => "2026-12-20T15:00"}})
    assert Enum.filter(rows, &(&1["op"] == "end")) == []
    assert %{"noun" => ^x, "ends_at" => "2026-12-01T12:00:00"} = row(rows, "time")
    assert week(c, x) |> Enum.map(&elem(&1, 1)) |> Enum.sum() == 0
    write(c, "split", %{"noun" => x})
    assert [{_, 1}, {_, 0}, {_, 0}, {_, 1}, {_, 0}, {_, 1}] = week(c, y)
    assert [{_, 0}, {_, 0}, {_, 0}, {_, 0}, {_, 0}, {_, 0}] = week(c, x)
    assert count(c, x, "2026-12-20") == 1
  end

  test "65.10r6 2: a row given the other side's noun reaches the same readers: none where its version is out of reach, and a reader who cannot reach the merge finds it on that side",
       c do
    {a, _} = group(c)
    b = event(c, "Tuesday group")
    weekly(c, b, ["tue"], ["19:00"], "2026-12-08", %{"source" => c.private})
    write(c, "merge", %{"noun" => a, "other" => b})
    mint = c |> write("cite", %{"noun" => a, "at" => "2026-12-22T19:00"}) |> id("mint")

    reached = fn reader ->
      Enum.any?(docs(c, reader), &Enum.any?(&1.history, fn r -> r["id"] == mint end))
    end

    assert reached.(:resident)
    assert reached.(c.sponsor)
    refute reached.(c.house)

    {x, _} = group(c)
    y = event(c, "Tuesday group")
    weekly(c, y, ["tue"], ["19:00"], "2026-12-08")
    merge = c |> write("merge", %{"noun" => x, "other" => y}) |> id("merge")
    held = cite(c, x, "2026-12-22T19:00")
    narrow(c, x, merge)
    assert doc(c, x, c.house).sides == [x]
    assert read(c, x, held, c.house) == nil
    assert read(c, y, held, c.house).due == "due"
    assert read(c, x, held).due == "due"
  end

  test "65.10r6 2: naming one event, a correction of the other's version goes with it, and a split keeps it corrected",
       c do
    {a, b, bv} = merged(c)
    write(c, "merge", %{"noun" => a, "other" => b})
    rows = weekly(c, a, ["wed"], ["19:00"], "2026-12-08", %{"supersedes" => bv})
    assert Enum.find(history(c), &(&1["id"] == rows))["noun"] == b
    write(c, "split", %{"noun" => a})
    assert count(c, b, "2026-12-23") == 1
    assert count(c, b, "2026-12-22") == 0
    assert count(c, a, "2026-12-23") == 0
    assert count(c, a, "2026-12-24") == 1
  end

  test "65.10r6 2: a remap of one side's occurrence onto the other side's slot stays with the occurrence; after the split it reads not generated since",
       c do
    {a, b, bv} = merged(c)
    held = cite(c, a, "2026-12-24T19:00")
    write(c, "merge", %{"noun" => a, "other" => b})

    rows =
      write(c, "remap", %{
        "noun" => b,
        "occurrence" => held,
        "slot" => %{"version" => bv, "start" => "2026-12-22T19:00:00"}
      })

    assert row(rows, "remap")["noun"] == a
    assert count(c, a, "2026-12-22") == 1
    write(c, "split", %{"noun" => a})
    assert read(c, a, held).not_generated_since
    assert read(c, b, held) == nil
    assert count(c, b, "2026-12-22") == 1
  end

  # ---- 65.10r7 2: a mint and a placement take their side's labels ----

  # A's name private, B's name and pattern common: naming A while merged
  # mints on B, and the mint carries B's create labels, not A's.
  defp private_merged(c) do
    a = event(c, "Thursday group", %{"source" => c.private})
    weekly(c, a, ["thu"], ["19:00"], "2026-11-01")
    b = event(c, "Tuesday group")
    weekly(c, b, ["tue"], ["19:00"], "2026-12-08")
    write(c, "merge", %{"noun" => a, "other" => b})
    {a, b}
  end

  defp create_labels(c, n), do: Enum.find(history(c), &(&1["id"] == n))["labels"]

  defp household_held?(c, n, citation, mint) do
    seen = doc(c, n, c.house)

    seen != nil and read(c, n, citation, c.house) != nil and
      Enum.any?(seen.history, &(&1["id"] == mint))
  end

  test "65.10r7 2: naming the event with a private name, a citation of the other's slot mints with the other's labels; after a split the household reads it there",
       c do
    {a, b} = private_merged(c)
    rows = write(c, "cite", %{"noun" => a, "at" => "2026-12-22T19:00"})
    mint = row(rows, "mint")
    assert mint["noun"] == b
    citation = hd(rows)["citation"]

    write(c, "split", %{"noun" => a})
    assert household_held?(c, b, citation, mint["id"])
    assert read(c, b, citation, c.house).due == "due"
    assert mint["labels"] == create_labels(c, b)
    refute mint["labels"] == create_labels(c, a)
  end

  test "65.10r7 2 guard: naming the event with a common name, a citation of its own slot mints with its labels; after a split the household reads it there",
       c do
    {a, b} = private_merged(c)
    rows = write(c, "cite", %{"noun" => b, "at" => "2026-12-22T19:00"})
    mint = row(rows, "mint")
    assert mint["noun"] == b
    assert mint["labels"] == create_labels(c, b)
    citation = hd(rows)["citation"]

    write(c, "split", %{"noun" => a})
    assert household_held?(c, b, citation, mint["id"])
    assert read(c, b, citation, c.house).due == "due"
  end

  test "65.10r7 2: naming the event with a private name, an observation placed on the other's slot mints with the other's labels, and the placement with its own side's",
       c do
    {a, b} = private_merged(c)

    rows =
      observe(c, a, "Good one tonight", %{
        "refers" => "today",
        "observed" => "2026-12-22T21:00:00Z"
      })

    obs = row(rows, "observe")
    place = row(rows, "place")
    mint = row(rows, "mint")
    assert place["noun"] == a
    assert mint["noun"] == b
    assert mint["for"] == place["id"]
    assert mint["labels"] == create_labels(c, b)
    assert Enum.all?(create_labels(c, a), &(&1 in place["labels"]))
    assert %{how: "placed", occurrences: [occ]} = placed(c, a, obs["id"])
    assert occ == mint["occurrence"]

    write(c, "split", %{"noun" => a})
    # What holds it is A's private placement, so the household still
    # reaches no trace of it in B.
    refute Enum.any?(doc(c, b, c.house).history, &(&1["id"] == mint["id"]))
  end

  test "65.10r7 2: naming the event with a private name, placing an observation of the other's side gives the placement that side's labels; after a split the household reads it placed there",
       c do
    a = event(c, "Thursday group", %{"source" => c.private})
    weekly(c, a, ["thu"], ["19:00"], "2026-11-01")
    b = event(c, "Tuesday group")
    weekly(c, b, ["tue"], ["19:00"], "2026-12-08")

    obs =
      c
      |> observe(b, "Good one tonight", %{"observed" => "2026-12-22T21:00:00Z"})
      |> id("observe")

    write(c, "merge", %{"noun" => a, "other" => b})

    rows = write(c, "place", %{"noun" => a, "part" => obs, "refers" => "today"}, "nightly")
    place = row(rows, "place")
    assert place["noun"] == b
    assert place["labels"] == create_labels(c, b)
    assert %{how: "placed", occurrences: [occ]} = placed(c, a, obs)

    write(c, "split", %{"noun" => a})
    assert %{how: "placed", occurrences: [^occ]} = placed(c, b, obs, c.house)
  end

  # ---- 65.10, eighth round ----

  defp tue_change(c, n, fields \\ %{}), do: weekly(c, n, ["tue"], ["19:00"], "2026-12-15", fields)

  defp proposed_start(c, n, citation, reader) do
    case read(c, n, citation, reader).remap_proposed do
      %{slot: %{"start" => start}} -> start
      nil -> nil
    end
  end

  test "65.10r8 1: a private move of a held occurrence does not move the remap proposed; both readers get the slot nearest its own",
       c do
    {n, _} = group(c)
    held = cite(c, n, "2026-12-17T19:00")

    write(c, "status", %{
      "noun" => n,
      "occurrence" => held,
      "status" => "moved",
      "when" => %{"at" => "2026-12-21T19:00"},
      "source" => c.private
    })

    tue_change(c, n)
    assert proposed_start(c, n, held, :resident) == "2026-12-15T19:00:00"
    assert proposed_start(c, n, held, c.house) == "2026-12-15T19:00:00"
    refute read(c, n, held, c.house).due =~ "moved"
  end

  test "65.10r8 1: a private reinstatement of a common move: both readers get the slot nearest the occurrence's own",
       c do
    {n, _} = group(c)
    held = cite(c, n, "2026-12-17T19:00")

    moved =
      write(c, "status", %{
        "noun" => n,
        "occurrence" => held,
        "status" => "moved",
        "when" => %{"at" => "2026-12-21T19:00"}
      })
      |> id("status")

    write(c, "status", %{
      "noun" => n,
      "occurrence" => held,
      "status" => "reinstated",
      "supersedes" => moved,
      "source" => c.private
    })

    tue_change(c, n)
    assert proposed_start(c, n, held, :resident) == "2026-12-15T19:00:00"
    assert proposed_start(c, n, held, c.house) == "2026-12-15T19:00:00"
    assert read(c, n, held, c.house).due =~ "due, moved"
    refute read(c, n, held).due =~ "moved"
  end

  test "65.10r8 1: a common move: the remap is proposed from the slot, and accepting it keeps the move",
       c do
    {n, _} = group(c)
    held = cite(c, n, "2026-12-17T19:00")

    write(c, "status", %{
      "noun" => n,
      "occurrence" => held,
      "status" => "moved",
      "when" => %{"at" => "2026-12-21T19:00"}
    })

    tue = tue_change(c, n)
    assert proposed_start(c, n, held, :resident) == "2026-12-15T19:00:00"
    assert proposed_start(c, n, held, c.house) == "2026-12-15T19:00:00"
    accept(c, n, read(c, n, held).remap_proposed.id)

    assert %{slot: %{"version" => ^tue, "start" => "2026-12-15T19:00:00"}} =
             EventView.occurrence(doc(c, n).event, occ_id(held))

    for reader <- [:resident, c.house] do
      seen = read(c, n, held, reader)
      refute seen.not_generated_since
      assert seen.due == "due, moved"
      assert seen.time =~ "2026-12-21"
    end
  end

  test "65.10r8 1: a slot a private remap gave the occurrence: the proposal rests on the remap, so the household gets none",
       c do
    {n, _} = group(c)
    held = cite(c, n, "2026-12-17T19:00")
    remap = write(c, "remap", %{"noun" => n, "occurrence" => held, "at" => "2026-12-24T19:00"})
    narrow(c, n, id(remap, "remap"))
    tue_change(c, n)

    assert proposed_start(c, n, held, :resident) == "2026-12-22T19:00:00"
    seen = doc(c, n, c.house)
    refute "propose_remap" in ops(seen)
    refute "remap" in ops(seen)
    assert proposed_start(c, n, held, c.house) == nil
    assert read(c, n, held, c.house).not_generated_since
  end

  # Thursdays to Tuesdays and Wednesdays from 12-15; 12-10 held; then a
  # correction of the Thursdays to the first of the month, so 12-10 is
  # no longer generated and its nearest slot is Tuesday 12-15, the
  # Wednesday after it a day further.
  defp held_nearest(c, hold) do
    {n, v1} = group(c)
    weekly(c, n, ["tue", "wed"], ["19:00"], "2026-12-15")
    held = cite(c, n, "2026-12-10T19:00")
    hold.(n)

    write(c, "pattern", %{
      "noun" => n,
      "rule" => %{"every" => "month", "day" => 1, "times" => ["19:00"]},
      "from" => "2026-11-01",
      "supersedes" => v1
    })

    {n, held}
  end

  test "65.10r8 1: the nearest slot privately held is proposed nothing, never passed over for the next",
       c do
    {n, held} =
      held_nearest(c, fn n ->
        write(c, "status", %{
          "noun" => n,
          "at" => "2026-12-15T19:00",
          "status" => "cancelled",
          "source" => c.private
        })
      end)

    assert read(c, n, held).not_generated_since
    assert proposed_start(c, n, held, :resident) == nil
    assert proposed_start(c, n, held, c.house) == nil
    refute "propose_remap" in ops(doc(c, n))
  end

  test "65.10r8 1 guard: the nearest slot unheld is proposed to both readers", c do
    {n, held} = held_nearest(c, fn _ -> :ok end)
    assert proposed_start(c, n, held, :resident) == "2026-12-15T19:00:00"
    assert proposed_start(c, n, held, c.house) == "2026-12-15T19:00:00"
  end

  defp thursdays(c, n, reader) do
    for day <- ~w(2026-12-03 2026-12-10 2026-12-17 2026-12-24 2026-12-31),
        do: count(c, n, day, reader)
  end

  defp one_off(c, n, at, how, fields \\ %{}) do
    when_ = %{"when" => %{"at" => at}}

    case how do
      :recorded ->
        c |> write("time", Map.merge(Map.put(when_, "noun", n), fields)) |> id("time")

      :accepted ->
        p = proposal(c, n, "time", Map.merge(when_, fields))
        accept(c, n, p["id"])
        p["id"]
    end
  end

  # For every reader who reaches the time: no Thursday after it, the
  # one-off on its day, nothing private named, no end row written.
  defp ended_for_both(c, n, at_day, private) do
    for reader <- [:resident, c.house] do
      assert thursdays(c, n, reader) == [0, 0, 0, 0, 0]
      assert count(c, n, at_day, reader) == 1
      assert doc(c, n, reader).event.form == "one_off"
      refute "end" in ops(doc(c, n, reader))
    end

    seen = Jason.encode!(doc(c, n, c.house))
    for p <- private, do: refute(seen =~ p)
  end

  test "65.10r8 2A: a common one-off time after a private change already past ends the Thursdays for both, recorded or accepted",
       c do
    for how <- [:recorded, :accepted] do
      {n, _} = group(c)
      tue = weekly(c, n, ["tue"], ["19:00"], "2026-12-01", %{"source" => c.private})
      one_off(c, n, "2026-12-20T15:00", how)
      ended_for_both(c, n, "2026-12-20", [tue])
      assert count(c, n, "2026-12-15", :resident) == 0
    end
  end

  test "65.10r8 2B: a second one-off time, common, after a private one ends the Thursdays for both, recorded or accepted",
       c do
    for how <- [:recorded, :accepted] do
      {n, _} = group(c)
      first = one_off(c, n, "2026-12-20T15:00", :recorded, %{"source" => c.private})
      one_off(c, n, "2026-12-27T15:00", how)
      ended_for_both(c, n, "2026-12-27", [first])
    end
  end

  test "65.10r8 2C: a common one-off time after a private correction of the Thursdays ends them for both, recorded or accepted",
       c do
    for how <- [:recorded, :accepted] do
      {n, v1} = group(c)

      wed =
        weekly(c, n, ["wed"], ["19:00"], "2026-11-01", %{
          "supersedes" => v1,
          "source" => c.private
        })

      one_off(c, n, "2026-12-20T15:00", how)
      ended_for_both(c, n, "2026-12-20", [wed])
      assert count(c, n, "2026-12-16", :resident) == 0
    end
  end

  test "65.10r8 2D: a common correction of a private one-off time ends the Thursdays for the household too",
       c do
    {n, _} = group(c)
    first = one_off(c, n, "2026-12-20T15:00", :recorded, %{"source" => c.private})
    one_off(c, n, "2026-12-27T15:00", :recorded, %{"supersedes" => first})
    ended_for_both(c, n, "2026-12-27", [first])
    assert count(c, n, "2026-12-20", :resident) == 0

    # Accepting a pass's correction rests on the time it corrects
    # (kumbukumbu/memory#19): the household reaches neither, so for it
    # the Thursdays run on, as for any time it cannot reach.
    {m, _} = group(c)
    first = one_off(c, m, "2026-12-20T15:00", :recorded, %{"source" => c.private})
    one_off(c, m, "2026-12-27T15:00", :accepted, %{"supersedes" => first})
    assert thursdays(c, m, :resident) == [0, 0, 0, 0, 0]
    assert count(c, m, "2026-12-27", :resident) == 1
    assert thursdays(c, m, c.house) == [1, 1, 1, 1, 1]
    assert doc(c, m, c.house).event.form == "recurring"
    refute Jason.encode!(doc(c, m, c.house)) =~ first
  end

  test "65.10r8 2: a one-off time ends what took force before it on its own side; a pattern after it, or the other side of a later merge, runs",
       c do
    {n, _} = group(c)
    one_off(c, n, "2026-12-20T15:00", :recorded)
    later = weekly(c, n, ["fri"], ["19:00"], "2026-12-10")
    assert thursdays(c, n, :resident) == [0, 0, 0, 0, 0]
    assert count(c, n, "2026-12-18", :resident) == 1
    assert EventView.version(doc(c, n).event, later).to == nil

    {x, _} = group(c)
    y = event(c, "Tuesday group")
    weekly(c, y, ["tue"], ["19:00"], "2026-12-08")
    one_off(c, x, "2026-12-20T15:00", :recorded)
    write(c, "merge", %{"noun" => x, "other" => y})
    assert thursdays(c, x, :resident) == [0, 0, 0, 0, 0]
    assert count(c, x, "2026-12-15", :resident) == 1
    assert count(c, x, "2026-12-22", :resident) == 1
  end

  test "65.10r8 4: a time, a pattern or an end the platform dates in a narrowed zone rests on the zone row",
       c do
    {n, _} = group(c)
    zone = write(c, "zone", %{"noun" => n, "zone" => "America/Los_Angeles"}) |> id("zone")
    narrow(c, n, zone)
    rows = write(c, "time", %{"noun" => n, "when" => %{"at" => "2026-12-20T15:00"}})
    assert %{"ends_at" => "2026-12-01T04:00:00"} = time = row(rows, "time")
    assert zone in time["requires"]
    seen = doc(c, n, c.house)
    refute "time" in ops(seen)
    refute Jason.encode!(seen) =~ "04:00"
    assert thursdays(c, n, c.house) == [1, 1, 1, 1, 1]

    {m, _} = group(c)
    zone = write(c, "zone", %{"noun" => m, "zone" => "America/Los_Angeles"}) |> id("zone")
    narrow(c, m, zone)

    p =
      write(c, "pattern", %{
        "noun" => m,
        "rule" => %{"every" => "week", "weekdays" => ["fri"], "times" => ["19:00"]}
      })
      |> row("pattern")

    assert zone in p["requires"]
    given = weekly(c, m, ["sat"], ["19:00"], "2026-12-12")
    refute zone in Enum.find(history(c), &(&1["id"] == given))["requires"]
    ended = write(c, "end", %{"noun" => m, "part" => given}) |> row("end")
    assert zone in ended["requires"]
  end

  # ---- found by the non-interference property (event_privacy_property_test) ----

  defp named_change(c, n, change, reader) do
    seen = doc(c, n, reader)

    {Enum.find(seen.history, &(&1["id"] == change))["changes"],
     EventView.version(seen.event, change).changes}
  end

  test "65.10r8 property 1: a common change after a private correction names, for the household, the version it reads",
       c do
    {n, v1} = group(c)

    wed =
      weekly(c, n, ["wed"], ["19:00"], "2026-11-01", %{"supersedes" => v1, "source" => c.private})

    tue = tue_change(c, n)
    assert named_change(c, n, tue, :resident) == {wed, wed}
    assert named_change(c, n, tue, c.house) == {v1, v1}
    refute Jason.encode!(doc(c, n, c.house)) =~ wed

    # Naming the private version herself: the household reads its own.
    {m, w1} = group(c)

    wed =
      weekly(c, m, ["wed"], ["19:00"], "2026-11-01", %{"supersedes" => w1, "source" => c.private})

    fri = weekly(c, m, ["fri"], ["19:00"], "2026-12-15", %{"changes" => wed})
    assert named_change(c, m, fri, :resident) == {wed, wed}
    assert named_change(c, m, fri, c.house) == {w1, w1}
  end

  test "65.10r8 property 2: a common change after a private one-off time names, for the household, the pattern it reads still running",
       c do
    {n, v1} = group(c)
    one_off(c, n, "2026-12-12T15:00", :recorded, %{"source" => c.private})
    tue = tue_change(c, n)
    assert named_change(c, n, tue, :resident) == {nil, nil}
    assert named_change(c, n, tue, c.house) == {v1, v1}

    {m, w1} = group(c)
    one_off(c, m, "2026-12-12T15:00", :recorded, %{"source" => c.private})

    p =
      proposal(c, m, "pattern", %{
        "rule" => %{"every" => "week", "weekdays" => ["tue"], "times" => ["19:00"]},
        "from" => "2026-12-15"
      })

    a = accept(c, m, p["id"])
    seen = doc(c, m, c.house)
    assert Enum.find(seen.history, &(&1["id"] == a))["changes"] == w1
    assert EventView.version(seen.event, p["id"]).changes == w1
  end

  # ---- round 8, the run by hand: a remap proposal lapses on read ----

  # Thursdays, a common citation of 12-17, a private postponement of it,
  # then Tuesdays from 12-15: a remap onto Tuesday 12-15 is proposed.
  defp by_hand(c) do
    {n, thu} = group(c)
    held = cite(c, n, "2026-12-17T19:00")

    write(c, "status", %{
      "noun" => n,
      "occurrence" => held,
      "status" => "moved",
      "when" => %{"at" => "2026-12-21T19:00"},
      "source" => c.private
    })

    tue = tue_change(c, n)
    {n, held, thu, tue}
  end

  defp remap_lapsed(c, n, held, reader), do: read(c, n, held, reader).remap_proposed.lapsed

  defp page_version(c, n, id, reader) do
    EventRecall.page(doc(c, n, reader), "Etc/UTC").event_page.versions
    |> Enum.find(&(&1.id == id))
  end

  test "65.10r8 lapse: after a common one-off ends its slot, the remap proposal reads lapsed for both readers and nothing accepts or declines it",
       c do
    {n, held, thu, tue} = by_hand(c)

    for reader <- [:resident, c.house] do
      assert proposed_start(c, n, held, reader) == "2026-12-15T19:00:00"
      refute remap_lapsed(c, n, held, reader)
      refute page_version(c, n, tue, reader).never_in_force
    end

    one_off(c, n, "2026-12-20T15:00", :recorded)
    proposal = read(c, n, held).remap_proposed.id
    before = length(doc(c, n).history)

    for reader <- [:resident, c.house] do
      assert proposed_start(c, n, held, reader) == "2026-12-15T19:00:00"
      assert remap_lapsed(c, n, held, reader)
      assert page_version(c, n, tue, reader).never_in_force
      refute page_version(c, n, thu, reader).never_in_force
    end

    for op <- ~w(accept decline) do
      assert {:error, e} =
               Nouns.write(
                 c.id,
                 %{"op" => op, "noun" => n, "proposal" => proposal, "source" => c.source},
                 c.actor
               )

      assert inspect(e) =~ "lapsed"
    end

    assert {:error, e} =
             Nouns.write(
               c.id,
               %{
                 "op" => "remap",
                 "noun" => n,
                 "occurrence" => held,
                 "slot" => %{"version" => tue, "start" => "2026-12-15T19:00:00"},
                 "source" => c.source
               },
               c.actor
             )

    assert inspect(e) =~ "version in force"
    assert length(doc(c, n).history) == before
    refute "remap" in ops(doc(c, n))

    # Through the page's own route, as her witness opens it.
    page =
      c.account
      |> OneiroiWeb.ConnCase.login()
      |> Phoenix.ConnTest.dispatch(OneiroiWeb.Endpoint, :get, "/v1/residents/#{c.id}/nouns")
      |> Phoenix.ConnTest.json_response(200)
      |> Map.fetch!("documents")
      |> Enum.find(&(&1["noun"] == n))
      |> Map.fetch!("event_page")

    assert %{"never_in_force" => true} = Enum.find(page["versions"], &(&1["id"] == tue))
    assert %{"never_in_force" => false} = Enum.find(page["versions"], &(&1["id"] == thu))
  end

  test "65.10r8 lapse: a private one-off lapses the proposal for her alone; the household still reads it open",
       c do
    {n, held, _thu, tue} = by_hand(c)
    one_off(c, n, "2026-12-20T15:00", :recorded, %{"source" => c.private})

    assert remap_lapsed(c, n, held, :resident)
    assert page_version(c, n, tue, :resident).never_in_force
    refute remap_lapsed(c, n, held, c.house)
    refute page_version(c, n, tue, c.house).never_in_force
  end

  test "65.10r8 lapse guard: a one-off after the slot leaves the proposal open, and accepting it remaps",
       c do
    {n, held, _thu, tue} = by_hand(c)
    FakeClock.put(~U[2026-12-16 12:00:00.000000Z])
    one_off(c, n, "2026-12-20T15:00", :recorded)

    for reader <- [:resident, c.house] do
      refute remap_lapsed(c, n, held, reader)
      refute page_version(c, n, tue, reader).never_in_force
    end

    accept(c, n, read(c, n, held).remap_proposed.id)

    assert %{slot: %{"version" => ^tue, "start" => "2026-12-15T19:00:00"}} =
             EventView.occurrence(doc(c, n).event, occ_id(held))
  end

  # ---- 65.10r9: recall and slots (kumbukumbu/memory#13, #14) ----

  defp considered(c, n, obs, considered) do
    Nouns.write(
      c.id,
      %{
        "op" => "placement_candidate",
        "noun" => n,
        "part" => obs,
        "considered" => considered,
        "source" => c.source
      },
      c.actor,
      "people"
    )
  end

  defp holiday(c, n),
    do:
      observe(c, n, "Rough, the one before the holiday", %{
        "refers" => "the one before the holiday",
        "observed" => "2026-12-28T10:00:00Z"
      })
      |> id("observe")

  defp pass_remap(c, n, held, slot) do
    Seshat.noun_write(
      c.id,
      %{
        "op" => "propose_remap",
        "noun" => n,
        "occurrence" => held,
        "slot" => slot,
        "evidence" => [c.source],
        "source" => c.source
      },
      c.actor,
      "people"
    )
  end

  test "65.10r9 3: the recall summary leaves out a version never in force, in the module and in her noun_read",
       c do
    {n, _thu} = group(c)
    tue_change(c, n)
    weekly(c, n, ["wed"], ["19:00"], "2026-12-08")

    text = EventRecall.summary(doc(c, n), "Etc/UTC", Clock.now())
    refute text =~ "Tuesday"
    refute text =~ "from 2026-12-15"
    assert text =~ "Every Thursday, at 19:00 (from 2026-11-01 until 2026-12-08T00:00:00)"
    assert text =~ "Every Wednesday, at 19:00 (from 2026-12-08)"

    read = tool(c, "noun_read", %{"noun" => n}) |> tool_text()
    refute read =~ "Tuesday, at 19:00 (from"
    assert read =~ "Every Wednesday, at 19:00 (from 2026-12-08)"
  end

  test "65.10r9 3: a recurring event whose only version never took force says so, in the module and in her noun_read",
       c do
    n = event(c, "Late group")
    weekly(c, n, ["thu"], ["19:00"], "2026-12-15", %{"until" => "2026-12-08"})
    assert doc(c, n).event.form == "recurring"

    words = "Every Thursday, at 19:00 (never in force: ended before it took force)."
    assert EventRecall.summary(doc(c, n), "Etc/UTC", Clock.now()) =~ "(event): " <> words
    assert tool(c, "noun_read", %{"noun" => n}) |> tool_text() =~ "(event): " <> words
  end

  test "65.10r9 4: a pass's remap onto a slot of an unknown version or an ended one is refused, writing nothing",
       c do
    {n, thu} = group(c)
    held = cite(c, n, "2026-12-17T19:00")
    tue_change(c, n)
    before = length(history(c))

    for slot <- [
          %{"version" => thu, "start" => "2026-12-24T19:00:00"},
          %{"version" => "pattern/none", "start" => "2026-12-22T19:00:00"}
        ] do
      assert {:error, e} = pass_remap(c, n, held, slot)
      assert inspect(e) =~ "Name a slot of a pattern version in force."
    end

    assert length(history(c)) == before
    assert read(c, n, held).remap_proposed.slot["start"] == "2026-12-15T19:00:00"
    refute read(c, n, held).remap_proposed.lapsed
  end

  test "65.10r9 4: a candidate considering an unknown version's slot or an ended, unheld one is refused",
       c do
    {n, thu} = group(c)
    tue_change(c, n)
    obs = holiday(c, n)
    before = length(history(c))

    for slot <- [
          %{"version" => thu, "start" => "2026-12-24T19:00:00"},
          %{"version" => "pattern/none", "start" => "2026-12-17T19:00:00"}
        ] do
      assert {:error, e} = considered(c, n, obs, [slot, "2026-12-22T19:00"])
      assert inspect(e) =~ "one a pattern version in force generates, or one already held"
    end

    assert length(history(c)) == before
    assert doc(c, n).event.candidates == []
  end

  test "65.10r9 4: a candidate considering a held occurrence no longer generated is kept, and she sees it",
       c do
    {n, thu} = group(c)
    held = cite(c, n, "2026-12-24T19:00")
    tue_change(c, n)
    obs = holiday(c, n)
    slot = %{"version" => thu, "start" => "2026-12-24T19:00:00"}
    refute EventView.generated?(doc(c, n).event.versions, slot)
    assert %{slot: ^slot} = EventView.occurrence(doc(c, n).event, occ_id(held))

    assert {:ok, _} = considered(c, n, obs, [slot, "2026-12-22T19:00"])
    assert [%{part: ^obs}] = doc(c, n).event.candidates
    assert "placement_candidate" in ops(doc(c, n))
  end

  test "65.10r9 4 class: an occurrence named by anything but words is refused by name, never raised",
       c do
    {n, thu} = group(c)
    slot = %{"version" => thu, "start" => "2026-12-17T19:00:00"}
    obs = holiday(c, n)
    held = cite(c, n, "2026-12-24T19:00")
    before = length(history(c))

    for {op, fields} <- [
          {"cite", %{"at" => slot}},
          {"status", %{"at" => slot, "status" => "cancelled"}},
          {"attach", %{"part" => obs, "occurrences" => [slot]}},
          {"remap", %{"occurrence" => held, "slot" => %{"version" => thu}}}
        ] do
      a = Map.merge(%{"op" => op, "noun" => n, "source" => c.source}, fields)
      assert {:error, e} = Nouns.write(c.id, a, c.actor, nil), op
      assert inspect(e) =~ "Name the occurrence by its citation, or its local day and time.", op
    end

    assert length(history(c)) == before
  end

  # ---- round 9, 2: a dropped pointer on a pattern reads as a plain change ----

  defp pointers(c, n, id, reader) do
    seen = doc(c, n, reader)
    row = Enum.find(seen.history, &(&1["id"] == id))
    {Map.take(row, ~w(changes implied supersedes)), EventView.version(seen.event, id).changes}
  end

  # The same change recorded plainly on an event with no private rows, as
  # the household reads it, the first version standing in for its own.
  defp plain(c, days, from, fields \\ %{}, pass \\ false) do
    {m, w1} = group(c)

    id =
      if pass,
        do:
          proposal(c, m, "pattern", Map.merge(%{"rule" => rule(days), "from" => from}, fields))[
            "id"
          ],
        else: weekly(c, m, days, ["19:00"], from, fields)

    {pointers(c, m, id, c.house), w1}
  end

  defp rule(days), do: %{"every" => "week", "weekdays" => days, "times" => ["19:00"]}

  defp as_first({{row, changes}, w1}, v1) do
    swap = &if(&1 == w1, do: v1, else: &1)
    {Map.new(row, fn {k, v} -> {k, swap.(v)} end), swap.(changes)}
  end

  test "65.10r9 2: a common correction of a private pattern version reads, for the household, as a plain change recorded then",
       c do
    {n, v1} = group(c)
    tue = tue_change(c, n, %{"source" => c.private})
    wed = weekly(c, n, ["wed"], ["19:00"], "2026-12-15", %{"supersedes" => tue})

    assert pointers(c, n, wed, :resident) == {%{"supersedes" => tue}, nil}

    seen = pointers(c, n, wed, c.house)
    assert seen == {%{"changes" => v1, "implied" => true}, v1}
    assert seen == as_first(plain(c, ["wed"], "2026-12-15"), v1)
    refute Jason.encode!(doc(c, n, c.house)) =~ tue

    # Her witness's own route reaches the private version, so it reads her
    # row as she does: the rewrite is the unreaching reader's alone.
    row =
      c.account
      |> OneiroiWeb.ConnCase.login()
      |> Phoenix.ConnTest.dispatch(OneiroiWeb.Endpoint, :get, "/v1/residents/#{c.id}/nouns")
      |> Phoenix.ConnTest.json_response(200)
      |> Map.fetch!("documents")
      |> Enum.find(&(&1["noun"] == n))
      |> Map.fetch!("history")
      |> Enum.find(&(&1["id"] == wed))

    assert Map.take(row, ~w(changes implied supersedes)) == %{"supersedes" => tue}
  end

  test "65.10r9 2, neighbour: a common change naming a private version reads, for the household, as a plain change",
       c do
    {n, v1} = group(c)
    tue = tue_change(c, n, %{"source" => c.private})
    fri = weekly(c, n, ["fri"], ["19:00"], "2026-12-22", %{"changes" => tue})

    assert pointers(c, n, fri, :resident) == {%{"changes" => tue}, tue}

    seen = pointers(c, n, fri, c.house)
    assert seen == {%{"changes" => v1, "implied" => true}, v1}
    assert seen == as_first(plain(c, ["fri"], "2026-12-22"), v1)
  end

  test "65.10r9 2, neighbour: a pass's proposed correction of a private version reads, for the household, as a plain proposal",
       c do
    {n, v1} = group(c)
    tue = tue_change(c, n, %{"source" => c.private})

    p =
      proposal(c, n, "pattern", %{
        "rule" => rule(["wed"]),
        "from" => "2026-12-15",
        "supersedes" => tue
      })

    assert pointers(c, n, p["id"], :resident) == {%{"supersedes" => tue}, nil}

    seen = pointers(c, n, p["id"], c.house)
    assert elem(seen, 0)["implied"] == true
    assert seen == as_first(plain(c, ["wed"], "2026-12-15", %{}, true), v1)
  end

  test "65.10r9 2 guard: a common correction of a common version keeps its pointer for the household",
       c do
    {n, _v1} = group(c)
    tue = tue_change(c, n)
    wed = weekly(c, n, ["wed"], ["19:00"], "2026-12-15", %{"supersedes" => tue})
    assert pointers(c, n, wed, c.house) == {%{"supersedes" => tue}, nil}
  end

  # ---- 65.9: beside T64's goals, the ops both name (kumbukumbu/memory#5, #19) ----

  defp placed_tomorrow(c) do
    {n, _} = group(c)
    FakeClock.put(~U[2026-12-11 10:00:00.000000Z])

    rows =
      observe(c, n, "Not sure he will go tomorrow", %{
        "refers" => "tomorrow",
        "observed" => "2026-12-09T21:00:00Z"
      })

    {n, id(rows, "observe"), id(rows, "place")}
  end

  test "65.9 1: her confirm on an event confirms its placement; on a goal it stays his alone",
       c do
    {n, obs, place} = placed_tomorrow(c)

    assert {:error, his} =
             Seshat.noun_write(
               c.id,
               %{"op" => "confirm_placement", "noun" => n, "part" => place},
               c.w
             )

    refute inspect(his) =~ "quoted candidate"

    confirm = write(c, "confirm_placement", %{"noun" => n, "part" => place})
    assert row(confirm, "confirm_placement")["part"] == place
    assert %{how: "explicit"} = placed(c, n, obs)

    goal = noun(c, "Lantern", "goal")

    assert {:error, e} =
             Nouns.write(
               c.id,
               %{"op" => "confirm", "noun" => goal, "part" => "candidate/x"},
               c.actor
             )

    assert inspect(e) =~ "Only he confirms a quoted candidate."
  end

  test "65.9 2: a retired event refuses her confirm until she restores it", c do
    {n, _obs, place} = placed_tomorrow(c)
    write(c, "retire", %{"noun" => n})

    assert {:error, e} =
             Nouns.write(
               c.id,
               %{"op" => "confirm_placement", "noun" => n, "part" => place},
               c.actor
             )

    assert inspect(e) =~ "Restore this retired noun first."
  end

  test "65.9 3: an event's candidate is no quoted candidate of his, on the page, the tool or a report",
       c do
    {n, _} = group(c)

    obs =
      c
      |> observe(n, "Rough, the one before the holiday", %{
        "refers" => "the one before the holiday",
        "observed" => "2026-12-28T10:00:00Z"
      })
      |> id("observe")

    cand =
      c
      |> write(
        "placement_candidate",
        %{"noun" => n, "part" => obs, "considered" => ["2026-12-17T19:00", "2026-12-24T19:00"]},
        "people"
      )
      |> id("placement_candidate")

    assert [%{id: ^cand}] = doc(c, n).event.candidates
    assert doc(c, n).candidates == []
    refute tool_text(tool(c, "noun_read", %{"noun" => n})) =~ "Quoted from his words"

    a = %{
      "kind" => "handling",
      "reason" => "wrong_match",
      "subject" => cand,
      "account" => "Not his words."
    }

    assert {:error, e} = Seshat.memory_report(c.id, a, c.actor, %{turn(c) | session_key: nil})
    assert inspect(e) =~ "Name the noun part"
  end

  # ---- 65.10r10: confirm, slots given without seconds, detach, her attachment first ----

  defp readback(c, f), do: Seshat.memory_readback(c.id, filing(c, f.number), turn(c))

  defp route_history(c, n) do
    c.account
    |> OneiroiWeb.ConnCase.login()
    |> Phoenix.ConnTest.dispatch(OneiroiWeb.Endpoint, :get, "/v1/residents/#{c.id}/nouns")
    |> Phoenix.ConnTest.json_response(200)
    |> Map.fetch!("documents")
    |> Enum.find(&(&1["noun"] == n))
    |> Map.fetch!("history")
  end

  defp whole?(c, n, obs, reader \\ :resident) do
    d = doc(c, n, reader)
    Enum.any?(EventView.of_the_whole(d.event, d.observations), &(&1["id"] == obs))
  end

  defp detach(c, n, obs),
    do: c |> write("attach", %{"noun" => n, "part" => obs, "occurrences" => []}) |> id("attach")

  defp pass_place(c, n, obs, words),
    do: write(c, "place", %{"noun" => n, "part" => obs, "refers" => words}, "people")

  test "65.10r10 1: confirming a placement she reported misplaced ends the report lapsed, through noun_write",
       c do
    {n, obs, place} = placed_tomorrow(c)
    f = file(c, "observation_misplaced", place)
    assert readback(c, f).effect.state == "active"

    write(c, "confirm_placement", %{"noun" => n, "part" => place})

    back = readback(c, f)
    assert back.effect.state == "lapsed"
    assert back.effect.text =~ "overtaken"
    assert %{how: "explicit"} = placed(c, n, obs)
    refute whole?(c, n, obs)
  end

  test "65.10r10 2: a remap to a slot given without seconds is stored with them, and the day lists one entry",
       c do
    {n, _thu} = group(c)
    held = cite(c, n, "2026-12-17T19:00")
    tue = tue_change(c, n)

    rows =
      write(c, "remap", %{
        "noun" => n,
        "occurrence" => held,
        "slot" => %{"version" => tue, "start" => "2026-12-15T19:00"}
      })

    occ = occ_id(held)
    assert [%{occurrence: %{occurrence: ^occ}}] = on(c, "2026-12-15")
    assert row(rows, "remap")["slot"] == %{"version" => tue, "start" => "2026-12-15T19:00:00"}
    assert read(c, n, held).citation == held
    assert read(c, n, held).time =~ "2026-12-15"
  end

  test "65.10r10 2: a pass's remap proposal given without seconds is stored with them, and accepting it lists the day once",
       c do
    {n, _thu} = group(c)
    held = cite(c, n, "2026-12-17T19:00")
    tue = tue_change(c, n)

    assert {:ok, rows} =
             pass_remap(c, n, held, %{"version" => tue, "start" => "2026-12-22T19:00"})

    proposal = row(rows, "propose_remap")
    write(c, "accept", %{"noun" => n, "proposal" => proposal["id"]})
    occ = occ_id(held)
    assert [%{occurrence: %{occurrence: ^occ}}] = on(c, "2026-12-22")
    assert proposal["slot"] == %{"version" => tue, "start" => "2026-12-22T19:00:00"}
  end

  test "65.10r10 2: a candidate considering a held slot no longer generated, given without seconds, is kept",
       c do
    {n, thu} = group(c)
    held = cite(c, n, "2026-12-24T19:00")
    tue_change(c, n)
    obs = holiday(c, n)

    assert {:ok, rows} =
             considered(c, n, obs, [
               %{"version" => thu, "start" => "2026-12-24T19:00"},
               "2026-12-22T19:00"
             ])

    cand = row(rows, "placement_candidate")
    assert "#{thu}@2026-12-24T19:00:00" in cand["considered"]
    assert [%{part: ^obs}] = doc(c, n).event.candidates
    assert EventView.occurrence(doc(c, n).event, occ_id(held))
  end

  test "65.10r10 2: an unreadable start or a version that is no id is refused by name, writing nothing",
       c do
    {n, thu} = group(c)
    held = cite(c, n, "2026-12-17T19:00")
    tue = tue_change(c, n)
    obs = holiday(c, n)
    before = length(history(c))

    for {slot, words} <- [
          {%{"version" => tue, "start" => "next tuesday"},
           "A slot's start is its local day and time"},
          {%{"version" => tue, "start" => 7}, "A slot's start is its local day and time"},
          {%{"version" => %{"id" => tue}, "start" => "2026-12-22T19:00"},
           "A slot's version is a pattern version's id."},
          {%{"version" => 3, "start" => "2026-12-22T19:00"},
           "A slot's version is a pattern version's id."}
        ] do
      for {op, fields} <- [
            {"remap", %{"occurrence" => held, "slot" => slot}},
            {"propose_remap", %{"occurrence" => held, "slot" => slot, "evidence" => [c.source]}},
            {"placement_candidate", %{"part" => obs, "considered" => [slot, "2026-12-22T19:00"]}}
          ] do
        a = Map.merge(%{"op" => op, "noun" => n, "source" => c.source}, fields)
        pass = if op == "remap", do: nil, else: "people"
        assert {:error, e} = Seshat.noun_write(c.id, a, c.actor, pass), op
        assert inspect(e) =~ words, op
      end
    end

    assert length(history(c)) == before
    assert thu
  end

  test "65.10r10 4: a detach after a placement reads as the whole, shows in the history and ends a misplaced report lapsed",
       c do
    {n, obs, place} = placed_tomorrow(c)
    f = file(c, "observation_misplaced", place)
    [occ] = doc(c, n).event.occurrences

    d = detach(c, n, obs)

    assert placed(c, n, obs) == nil
    assert whole?(c, n, obs)

    assert %{"op" => "attach", "occurrences" => []} =
             Enum.find(doc(c, n).history, &(&1["id"] == d))

    # The report holds the placement out, so the detach takes nothing
    # off and rests on the observation alone (65.10r11).
    assert Enum.find(history(c), &(&1["id"] == d))["requires"] == [obs]
    assert Enum.any?(route_history(c, n), &(&1["id"] == d))
    assert EventRecall.occurrence(doc(c, n), occ.id, "Etc/UTC").observations == []

    back = readback(c, f)
    assert back.effect.state == "lapsed"
  end

  test "65.10r10 4: a detach after her attachment or her about reads as the whole", c do
    {n, _} = group(c)
    attached = observe(c, n, "Went") |> id("observe")
    write(c, "attach", %{"noun" => n, "part" => attached, "occurrences" => ["2026-12-10T19:00"]})

    about =
      c
      |> observe(n, "Went again", %{"about" => ["2026-12-10T19:00"]})
      |> id("observe")

    for obs <- [attached, about] do
      assert %{how: "explicit"} = placed(c, n, obs)
      d = detach(c, n, obs)
      assert placed(c, n, obs) == nil
      assert whole?(c, n, obs)
      assert Enum.any?(doc(c, n).history, &(&1["id"] == d))
    end

    [occ] = doc(c, n).event.occurrences
    assert EventRecall.occurrence(doc(c, n), occ.id, "Etc/UTC").observations == []
  end

  test "65.10r10 4: a detach closes a candidate", c do
    {n, _} = group(c)
    obs = holiday(c, n)
    assert {:ok, _} = considered(c, n, obs, ["2026-12-17T19:00", "2026-12-24T19:00"])
    assert [_] = doc(c, n).event.candidates

    detach(c, n, obs)
    assert doc(c, n).event.candidates == []
  end

  test "65.10r10 4: a detach rests on what it takes off: the household sees none of a private attachment's, and does of a common one's",
       c do
    n = event(c, "Thursday group")
    weekly(c, n, ["thu"], ["19:00"], "2026-11-01", %{"source" => c.private})
    obs = observe(c, n, "Went") |> id("observe")
    write(c, "attach", %{"noun" => n, "part" => obs, "occurrences" => ["2026-12-10T19:00"]})
    d = detach(c, n, obs)

    assert whole?(c, n, obs)
    assert Enum.any?(doc(c, n).history, &(&1["id"] == d))
    assert whole?(c, n, obs, c.house)
    refute Enum.any?(doc(c, n, c.house).history, &(&1["op"] == "attach"))
    refute Jason.encode!(doc(c, n, c.house)) =~ d

    # Nothing attached: the detach rests on the observation alone.
    m = event(c, "Tuesday group")
    weekly(c, m, ["tue"], ["19:00"], "2026-11-01")
    bare = observe(c, m, "Said of it") |> id("observe")
    e = detach(c, m, bare)
    assert Enum.find(history(c), &(&1["id"] == e))["requires"] == [bare]
    assert Enum.any?(doc(c, m, c.house).history, &(&1["id"] == e))

    # A common attachment: the household sees the detach.
    other = observe(c, m, "Went") |> id("observe")
    write(c, "attach", %{"noun" => m, "part" => other, "occurrences" => ["2026-12-08T19:00"]})
    f = detach(c, m, other)
    assert Enum.any?(doc(c, m, c.house).history, &(&1["id"] == f))
    assert whole?(c, m, other, c.house)
  end

  test "65.10r10 5: a pass's later placement never overrides her about, attachment, confirmation or detach",
       c do
    {n, _} = group(c)
    write(c, "grow", %{"noun" => n})
    said = "2026-12-18T10:00:00Z"
    ten = "2026-12-10T19:00"

    about =
      observe(c, n, "About the tenth", %{"about" => [ten], "observed" => said}) |> id("observe")

    attached = observe(c, n, "Attached to the tenth", %{"observed" => said}) |> id("observe")
    write(c, "attach", %{"noun" => n, "part" => attached, "occurrences" => [ten]})

    rows = observe(c, n, "The last one", %{"refers" => "last time", "observed" => said})
    confirmed = id(rows, "observe")
    write(c, "confirm_placement", %{"noun" => n, "part" => id(rows, "place")})

    detached =
      observe(c, n, "The last one, again", %{"refers" => "last time", "observed" => said})
      |> id("observe")

    detach(c, n, detached)

    before =
      for o <- [about, attached, confirmed], into: %{}, do: {o, placed(c, n, o).occurrences}

    for obs <- [about, attached, confirmed, detached] do
      assert row(pass_place(c, n, obs, "the last three"), "place")
    end

    for obs <- [about, attached, confirmed] do
      assert %{how: "explicit", occurrences: occs} = placed(c, n, obs)
      assert occs == before[obs]
    end

    assert placed(c, n, detached) == nil
    assert whole?(c, n, detached)

    [tenth] = for o <- doc(c, n).event.occurrences, o.slot["start"] == ten <> ":00", do: o.id
    seen = EventRecall.occurrence(doc(c, n), tenth, "Etc/UTC").observations
    assert Enum.all?(seen, &(&1.how == "explicit"))
    refute Enum.any?(seen, &(&1.id == detached))
  end

  test "65.10r10 5: a reader who cannot reach her attachment reads the pass's placement, where its own check lets it",
       c do
    {n, _} = group(c)
    obs = observe(c, n, "Said of it", %{"observed" => "2026-12-18T10:00:00Z"}) |> id("observe")

    extra =
      write(c, "extra", %{
        "noun" => n,
        "when" => %{"at" => "2026-12-16T19:00"},
        "source" => c.private
      })
      |> row("extra")

    write(c, "attach", %{
      "noun" => n,
      "part" => obs,
      "occurrences" => [n <> "#" <> extra["occurrence"]]
    })

    pass_place(c, n, obs, "last time")

    assert %{how: "explicit", occurrences: [x]} = placed(c, n, obs)
    assert x == extra["occurrence"]

    assert %{how: "placed", occurrences: [seventeenth]} = placed(c, n, obs, c.house)

    assert EventView.occurrence(doc(c, n, c.house).event, seventeenth).slot["start"] ==
             "2026-12-17T19:00:00"
  end

  # ---- 65.10r11: a held placement gives way to the whole, not to an older one ----

  defp occ_at(c, n, start, reader \\ :resident),
    do: Enum.find(doc(c, n, reader).event.occurrences, &(&1.slot["start"] == start)).id

  defp said_of(c, n, start, reader \\ :resident) do
    occ = occ_at(c, n, start, reader)
    for o <- EventRecall.occurrence(doc(c, n, reader), occ, "Etc/UTC").observations, do: o.id
  end

  # P1, the platform's placement on 12-10, then P2, a pass's on 12-17.
  defp placed_twice(c) do
    {n, obs, p1} = placed_tomorrow(c)
    p2 = c |> pass_place(n, obs, "next thursday") |> id("place")
    assert [o2] = placed(c, n, obs).occurrences
    assert o2 == occ_at(c, n, "2026-12-17T19:00:00")
    {n, obs, p1, p2}
  end

  test "65.10r11 1: a report on the later placement reads as the whole, in neither occurrence's recall; withdrawn, it stands again",
       c do
    {n, obs, _p1, p2} = placed_twice(c)
    f = file(c, "observation_misplaced", p2)

    assert placed(c, n, obs) == nil
    assert whole?(c, n, obs)
    refute obs in said_of(c, n, "2026-12-10T19:00:00")
    refute obs in said_of(c, n, "2026-12-17T19:00:00")
    assert readback(c, f).effect.state == "active"

    move(c, f, "withdraw")
    assert %{how: "placed", placement: ^p2} = placed(c, n, obs)
    assert obs in said_of(c, n, "2026-12-17T19:00:00")
    refute obs in said_of(c, n, "2026-12-10T19:00:00")
  end

  test "65.10r11 2: the household reads the case as if nothing was filed", c do
    {n, obs, _p1, p2} = placed_twice(c)
    before = {placed(c, n, obs, c.house), doc(c, n, c.house).event.attachments}
    assert %{placement: ^p2} = elem(before, 0)

    file(c, "observation_misplaced", p2)

    assert {placed(c, n, obs, c.house), doc(c, n, c.house).event.attachments} == before
    assert obs in said_of(c, n, "2026-12-17T19:00:00", c.house)
  end

  test "65.10r11 3 guard: a report on the older placement leaves the later one standing", c do
    {n, obs, p1, p2} = placed_twice(c)
    file(c, "observation_misplaced", p1)

    assert %{how: "placed", placement: ^p2} = placed(c, n, obs)
    assert obs in said_of(c, n, "2026-12-17T19:00:00")
  end

  test "65.10r11 4: her attachment, a pass's placement, a report on it: her attachment stands, and the active line says so",
       c do
    {n, _} = group(c)
    obs = observe(c, n, "Said of it", %{"observed" => "2026-12-18T10:00:00Z"}) |> id("observe")
    write(c, "attach", %{"noun" => n, "part" => obs, "occurrences" => ["2026-12-10T19:00"]})
    place = c |> pass_place(n, obs, "last time") |> id("place")
    f = file(c, "observation_misplaced", place)

    assert %{how: "explicit", occurrences: [ten]} = placed(c, n, obs)
    assert ten == occ_at(c, n, "2026-12-10T19:00:00")
    back = readback(c, f)
    assert back.effect.state == "active"

    assert back.effect.text =~
             "its observation reads as one of the event as a whole, unless your own attachment or a later placement says where it goes, until withdrawal."
  end

  test "65.10r11 5 guard: a detach of a placement nobody reported rests on it and its occurrence",
       c do
    {n, obs, place} = placed_tomorrow(c)
    d = detach(c, n, obs)
    requires = Enum.find(history(c), &(&1["id"] == d))["requires"]
    assert obs in requires
    assert place in requires
    assert Enum.any?(requires, &String.starts_with?(&1, "mint/"))
  end

  test "65.10r11 5: a detach while the later placement is held rests on the observation alone, and ends the report lapsed",
       c do
    {n, obs, p1, p2} = placed_twice(c)
    f = file(c, "observation_misplaced", p2)
    d = detach(c, n, obs)

    assert Enum.find(history(c), &(&1["id"] == d))["requires"] == [obs],
           inspect(%{p1: p1, p2: p2})

    assert whole?(c, n, obs)
    assert readback(c, f).effect.state == "lapsed"
  end

  test "65.9 q1: every search hit an event adds is a noun path, which the citation picker leaves out (client#46)",
       c do
    n = event(c, "Thursday group")
    weekly(c, n, ["thu"], ["19:00"], "2026-11-01")
    observe(c, n, "The group met on a Thursday")
    cite = cite(c, n, "2026-12-03T19:00")

    hits =
      for q <- [
            "thursday group",
            "met on a thursday",
            "weekly",
            "thu",
            "19:00",
            cite,
            occ_id(cite)
          ],
          hit <- Seshat.noun_matches(docs(c), q),
          do: hit

    assert hits != []
    assert Enum.all?(hits, &String.starts_with?(&1.noun, "noun/"))
  end
end
