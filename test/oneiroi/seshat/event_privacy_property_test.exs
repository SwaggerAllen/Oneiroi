defmodule Oneiroi.Seshat.EventPrivacyPropertyTest do
  @moduledoc """
  Non-interference for event memory (kumbukumbu/memory#19): for random
  sequences of event acts, each common or private, the household reads
  the same event page and the same by-time recall as it reads for the
  same sequence with every private act left out. A common act the
  sequence without its private acts refuses is left out of both, so it
  too must leave no trace the household reads. Ids are compared by the
  order they first appear, so two runs compare whatever ids they drew.
  """
  use Oneiroi.DataCase, async: true
  use ExUnitProperties

  alias Oneiroi.{Actor, AgathosDaimon, Fixtures, Kumbukumbu, Seshat, SimaQian}
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Clock.Fake, as: FakeClock
  alias Oneiroi.Seshat.Library.EventRecall
  alias Oneiroi.Seshat.Library.EventTime
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.Seshat.Library.NounView

  @runs String.to_integer(System.get_env("EVENT_PRIVACY_RUNS", "25"))

  setup do
    FakeClock.put(~U[2026-12-01 12:00:00.000000Z])
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    Process.put(Oneiroi.Gaia.Feedbacks, "feedback-test-#{System.unique_integer([:positive])}")
    :ok
  end

  # A resident of her own for each sequence, so each reads only its rows.
  defp resident! do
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
      msg = %{role: :assistant, content: "Heard about the group #{ref}", sent_at: at, actor: lily}
      :ok = Kumbukumbu.capture(r.id, key, ref, at, [msg], lily)
    end

    %{
      id: r.id,
      actor: lily,
      house: Kumbukumbu.audience("household", a.id),
      common: "transcript/#{key}/start",
      private: "transcript/#{key}/recovery"
    }
  end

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

  # ---- the acts ----

  @thursdays ~w(2026-12-03 2026-12-10 2026-12-17 2026-12-24 2026-12-31)
  @others ~w(2026-12-07 2026-12-08 2026-12-09 2026-12-11 2026-12-14 2026-12-15 2026-12-16 2026-12-18 2026-12-22)

  defp day, do: member_of(@thursdays ++ @others)
  defp private?, do: boolean()

  defp act do
    one_of([
      tuple(
        {constant(:change), member_of(~w(mon tue wed fri)),
         member_of(~w(2026-11-24 2026-12-08 2026-12-15 2026-12-22)), private?()}
      ),
      tuple({constant(:correct), integer(-1..7), member_of(~w(mon wed fri)), private?()}),
      tuple({constant(:time), member_of(~w(2026-12-12 2026-12-20 2026-12-27)), private?()}),
      tuple(
        {constant(:correct_time), integer(0..7), member_of(~w(2026-12-13 2026-12-26)), private?()}
      ),
      tuple({constant(:status), member_of(~w(cancelled postponed moved)), day(), private?()}),
      tuple({constant(:reinstate), integer(0..7), private?()}),
      tuple({constant(:cite), day()}),
      tuple({constant(:observe), member_of(~w(today tomorrow)), day(), private?()}),
      tuple({constant(:remap), integer(0..7), day()}),
      tuple({constant(:propose), member_of([:time, :pattern]), private?()}),
      tuple({constant(:accept), integer(0..7)}),
      tuple({constant(:decline), integer(0..7)}),
      tuple({constant(:join), integer(0..7), integer(0..7)}),
      tuple({constant(:propose_join), integer(0..7), integer(0..7)}),
      tuple({constant(:end), member_of(~w(2026-12-09 2026-12-20))}),
      tuple({constant(:detach), integer(0..7)}),
      constant(:merge),
      constant(:split)
    ])
  end

  defp private_act?(act) when is_tuple(act), do: elem(act, tuple_size(act) - 1) == true
  defp private_act?(_), do: false

  # The fields an act writes; :skip where what it names did not happen in
  # this run (a reinstatement of a status that was never recorded).
  defp fields(:merge, s), do: %{"op" => "merge", "noun" => s.n, "other" => s.b}
  defp fields(:split, s), do: %{"op" => "split", "noun" => s.n}

  defp fields({:change, wd, from, p}, s),
    do: pattern(s, wd, from, p, %{})

  # A correction names the first version (-1) or an earlier change or
  # correction, over the validity it corrects. Of an act this reading
  # does not hold because it was private, it is recorded as the plain
  # change the household should read in its place (kumbukumbu/memory#19).
  defp fields({:correct, i, wd, p}, s) do
    from = from_of(s, i)

    case version_of(s, i) do
      {:ok, v} -> pattern(s, wd, from, p, %{"supersedes" => v})
      :hidden -> pattern(s, wd, from, p, %{})
      :skip -> :skip
    end
  end

  defp fields({:time, d, p}, s),
    do: %{
      "op" => "time",
      "noun" => s.n,
      "when" => %{"at" => d <> "T15:00"},
      "source" => src(s, p)
    }

  # A correction of a time a private act recorded is, without it, a time
  # standing alone, as the household reads it (kumbukumbu/memory#19).
  defp fields({:correct_time, i, d, p}, s) do
    plain = %{
      "op" => "time",
      "noun" => s.n,
      "when" => %{"at" => d <> "T15:00"},
      "source" => src(s, p)
    }

    case target(s, i, [:time, :correct_time]) do
      {:ok, rows} -> Map.put(plain, "supersedes", id(rows, "time"))
      :hidden -> plain
      :skip -> :skip
    end
  end

  defp fields({:status, st, d, p}, s) do
    base = %{
      "op" => "status",
      "noun" => s.n,
      "at" => d <> "T19:00",
      "status" => st,
      "source" => src(s, p)
    }

    if st == "moved", do: Map.put(base, "when", %{"at" => next_day(d) <> "T19:00"}), else: base
  end

  defp fields({:reinstate, i, p}, s) do
    with {:ok, rows} <- done(s, i, :status) do
      st = Enum.find(rows, &(&1["op"] == "status"))

      %{
        "op" => "status",
        "noun" => s.n,
        "occurrence" => st["occurrence"],
        "status" => "reinstated",
        "supersedes" => st["id"],
        "source" => src(s, p)
      }
    end
  end

  defp fields({:cite, d}, s), do: %{"op" => "cite", "noun" => s.n, "at" => d <> "T19:00"}

  defp fields({:observe, words, d, p}, s),
    do: %{
      "op" => "observe",
      "noun" => s.n,
      "text" => "Said of it",
      "refers" => words,
      "observed" => d <> "T08:00:00Z",
      "source" => src(s, p)
    }

  defp fields({:remap, i, d}, s) do
    with {:ok, rows} <- done(s, i, :cite) do
      %{
        "op" => "remap",
        "noun" => s.n,
        "occurrence" => hd(rows)["citation"],
        "at" => d <> "T19:00"
      }
    end
  end

  defp fields({:propose, :time, p}, s),
    do: %{
      "op" => "time",
      "noun" => s.n,
      "when" => %{"at" => "2026-12-19T15:00"},
      "source" => src(s, p),
      "evidence" => [src(s, p)],
      :pass => true
    }

  defp fields({:propose, :pattern, p}, s),
    do: Map.merge(pattern(s, "sat", "2026-12-12", p, %{"evidence" => [src(s, p)]}), %{pass: true})

  defp fields({op, i, j}, s) when op in [:join, :propose_join] do
    with {:ok, one} <- done(s, i, :cite), {:ok, other} <- done(s, j, :cite) do
      f = %{
        "op" => Atom.to_string(op),
        "noun" => s.n,
        "occurrence" => hd(one)["citation"],
        "with" => hd(other)["citation"]
      }

      if op == :propose_join, do: Map.put(f, :pass, true), else: f
    end
  end

  # Her detach of an observation an earlier act wrote: always common, it
  # rests on what it takes off (kumbukumbu/memory#16, #19).
  defp fields({:detach, i}, s) do
    with {:ok, rows} <- done(s, i, :observe) do
      %{"op" => "attach", "noun" => s.n, "part" => id(rows, "observe"), "occurrences" => []}
    end
  end

  defp fields({:end, d}, s), do: %{"op" => "end", "noun" => s.n, "part" => s.v1, "at" => d}

  defp fields({op, i}, s) when op in [:accept, :decline] do
    with {:ok, rows} <- done(s, i, :propose) do
      %{"op" => Atom.to_string(op), "noun" => s.n, "proposal" => hd(rows)["id"]}
    end
  end

  defp pattern(s, wd, from, p, extra) do
    Map.merge(
      %{
        "op" => "pattern",
        "noun" => s.n,
        "rule" => %{"every" => "week", "weekdays" => [wd], "times" => ["19:00"]},
        "from" => from,
        "source" => src(s, p)
      },
      extra
    )
  end

  defp src(s, true), do: s.private
  defp src(s, false), do: s.common

  defp next_day(d), do: d |> Date.from_iso8601!() |> Date.add(1) |> Date.to_iso8601()

  defp id(rows, op), do: Enum.find(rows, &(&1["op"] == op))["id"]

  # What act i wrote in this run, if it ran and was of that kind.
  defp done(s, i, kind) do
    case s.done[i] do
      {^kind, rows} -> {:ok, rows}
      _ -> :skip
    end
  end

  # As done/3, of any of the kinds, and :hidden where act i is one of the
  # private acts this run leaves out and was of one of them.
  defp target(s, i, kinds) do
    case s.done[i] do
      {kind, rows} ->
        if kind in kinds, do: {:ok, rows}, else: :skip

      nil ->
        if i in s.hidden and kind(s.acts[i]) in kinds, do: :hidden, else: :skip
    end
  end

  # The version a correction names: the first, or the one act i wrote.
  defp version_of(s, -1), do: {:ok, s.v1}

  defp version_of(s, i) do
    case target(s, i, [:change, :correct]) do
      {:ok, rows} -> {:ok, id(rows, "pattern")}
      other -> other
    end
  end

  # The start of the version a correction names, from the acts as drawn.
  defp from_of(_s, -1), do: "2026-11-01"

  defp from_of(s, i) do
    case s.acts[i] do
      {:change, _, from, _} -> from
      {:correct, j, _, _} when j < i -> from_of(s, j)
      _ -> "2026-11-01"
    end
  end

  defp kind(act) when is_tuple(act), do: elem(act, 0)
  defp kind(act), do: act

  @t0 ~U[2026-12-01 12:00:00.000000Z]

  # The clock for act i, the same in both runs, so a row's recorded time
  # names the act that wrote it and nothing else; the base rows before.
  defp tick(i), do: FakeClock.put(DateTime.add(@t0, (i + 1) * 60, :second))

  # Runs the acts in order on a fresh pair of events, returning the
  # indices that wrote something and the run's state. `all` is every act
  # as drawn, `hidden` the indices of the private acts this run leaves
  # out.
  defp run(c, acts, all, hidden) do
    FakeClock.put(@t0)

    {n, r1} =
      write!(c, %{"op" => "create", "text" => "Thursday group", "kind" => "event"}, "create")

    {v1, r2} =
      write!(c, pattern(%{n: n, common: c.common}, "thu", "2026-11-01", false, %{}), "pattern")

    {b, r3} =
      write!(c, %{"op" => "create", "text" => "Tuesday group", "kind" => "event"}, "create")

    {_, r4} =
      write!(
        c,
        %{pattern(%{n: b, common: c.common}, "tue", "2026-12-08", false, %{}) | "noun" => b},
        "pattern"
      )

    s = %{
      n: n,
      b: b,
      v1: v1,
      base: r1 ++ r2 ++ r3 ++ r4,
      common: c.common,
      private: c.private,
      done: %{},
      acts: all,
      hidden: hidden
    }

    Enum.reduce(acts, {s, []}, fn {act, i}, {s, ran} ->
      tick(i)

      with %{} = f <- fields(act, s),
           {:ok, rows} <- noun_write(c, f) do
        {%{s | done: Map.put(s.done, i, {kind(act), rows})}, ran ++ [i]}
      else
        _ -> {s, ran}
      end
    end)
  end

  defp write!(c, f, op) do
    {:ok, rows} = noun_write(c, Map.put_new(f, "source", c.common))
    {id(rows, op), rows}
  end

  defp noun_write(c, f) do
    {pass, f} = Map.pop(f, :pass)
    Seshat.noun_write(c.id, f, c.actor, if(pass, do: "people"))
  end

  # Every id a run wrote, named by the act that wrote it, so the two runs
  # name the same act's rows alike: the base rows by what they are, an
  # act's k-th row a<i>.<k>, an occurrence it minted o<i>.<k>.
  #
  # A mint is named by its slot instead, and its occurrence with it: the
  # slot as the acts name its version, or once, with its ordinal among
  # the mints of that slot this reading shows, since a slot remapped away
  # can be minted again. Which act wrote a mint is the run's business: a
  # private act may write it first, and a common one after it holds it.
  defp names(s, history) do
    base =
      Enum.with_index(s.base, &{&1["id"], "base#{&2}." <> &1["op"]}) ++
        [{s.n, "N"}, {s.b, "B"}, {s.v1, "V1"}]

    # Her own rows by their place among the act's; the platform's
    # consequences of it, whose count turns on what the run holds, below.
    acts =
      for {i, {_kind, rows}} <- s.done,
          {r, k} <-
            Enum.with_index(Enum.reject(rows, &(&1["op"] == "mint" or &1["actor"] == "platform"))),
          pair <- [{r["id"], "a#{i}.#{k}"}] ++ occurrence_name(r, i, k),
          do: pair

    names = Map.new(base ++ acts)

    {mints, _} =
      for %{"op" => "mint"} = r <- history, reduce: {[], %{}} do
        {pairs, seen} ->
          slot = slot_name(r["slot"], names)
          n = Map.get(seen, slot, 0) + 1
          name = "mint(#{slot})##{n}"
          {pairs ++ [{r["id"], name}, {r["occurrence"], "o:" <> name}], Map.put(seen, slot, n)}
      end

    names = Map.merge(names, Map.new(mints))

    # A platform row an act wrote: by the act, its op and what it is of.
    platform =
      for {i, {_kind, rows}} <- s.done,
          {r, n} <-
            Enum.with_index(
              Enum.filter(rows, &(&1["actor"] == "platform" and &1["op"] != "mint"))
            ),
          do: {r["id"], "a#{i}.#{r["op"]}(#{names[r["occurrence"]] || names[r["part"]] || n})"}

    Map.merge(names, Map.new(platform))
  end

  defp slot_name(%{"once" => true}, _names), do: "once"

  defp slot_name(%{"version" => v, "start" => at}, names),
    do: Map.get(names, v, "UNNAMED") <> "@" <> at

  defp occurrence_name(%{"op" => "extra", "occurrence" => o}, i, k), do: [{o, "o#{i}.#{k}"}]
  defp occurrence_name(_, _, _), do: []

  @id ~r/(?:[a-z_]+\/)?[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/

  defp named(term, names) do
    Regex.replace(@id, Jason.encode!(term), fn id -> Map.get(names, id, "UNNAMED") end)
  end

  # The household's reading of the event: its history row by row, and its
  # fold and by-time recall over December, every id named as above.
  defp household(c, s) do
    docs = elem(NounBook.read(c.id, c.house), 0)
    doc = NounView.find(docs, s.n)
    names = names(s, doc.history)
    {a, _} = EventTime.day_span(~D[2026-12-01], "Etc/UTC")
    {_, b} = EventTime.day_span(~D[2027-01-05], "Etc/UTC")

    recall =
      for e <- EventRecall.by_time(Enum.filter(docs, &(&1.noun in [s.n, s.b])), "Etc/UTC", a, b),
          do: named(e.line, names)

    # Two events at one instant come in no set order.
    recall = Enum.sort(recall)

    rows = Map.new(doc.history, &{decode(named(&1["id"], names)), decode(named(&1, names))})

    %{
      rows: rows,
      view: decode(named(Map.drop(doc, [:noun, :history, :sides, :backlinks]), names)),
      recall: recall,
      names: names
    }
  end

  defp decode(json), do: Jason.decode!(json)

  @tag timeout: 600_000
  property "the household reads an event as if her private acts were never recorded" do
    check all(acts <- list_of(act(), min_length: 1, max_length: 8), max_runs: @runs) do
      noninterference(acts)
    end
  end

  # The sequences 65.10 named, each once, beside the property: a common
  # correction of a private time (a); a private hold, then a common one,
  # of one slot (b); a common remap resting on a mint only a private act
  # wrote (c); and a common act between the two holds, so the mint's
  # place among the rows differs between the runs (d).
  @fixed [
    a: [{:time, "2026-12-12", true}, {:correct_time, 0, "2026-12-26", false}],
    b: [{:status, "cancelled", "2026-12-10", true}, {:status, "cancelled", "2026-12-10", false}],
    c: [
      {:status, "cancelled", "2026-12-10", true},
      {:cite, "2026-12-10"},
      {:remap, 1, "2026-12-17"}
    ],
    d: [
      {:status, "cancelled", "2026-12-10", true},
      {:cite, "2026-12-17"},
      {:status, "cancelled", "2026-12-10", false}
    ],
    # A common correction of a private correction of a common time: the
    # household keeps the original and reads the new row as a plain time.
    chain: [
      {:time, "2026-12-12", false},
      {:correct_time, 0, "2026-12-26", true},
      {:correct_time, 1, "2026-12-13", false}
    ],
    # A common correction of a private change, and of a common one.
    pattern_private: [{:change, "tue", "2026-12-15", true}, {:correct, 0, "wed", false}],
    pattern_common: [{:change, "tue", "2026-12-15", false}, {:correct, 0, "wed", false}],
    # A placement her private change keeps from being made: the household
    # reads the observation as one of the event as a whole, and nothing more.
    unplaced: [{:change, "mon", "2026-11-24", true}, {:observe, "today", "2026-12-03", false}],
    # A detach of a placement both readers see, and of one her private
    # change keeps from being made, so it rests on the observation alone.
    detach_placed: [{:observe, "today", "2026-12-10", false}, {:detach, 0}],
    detach_unplaced: [
      {:change, "mon", "2026-11-24", true},
      {:observe, "today", "2026-12-03", false},
      {:detach, 1}
    ],
    # A detach of a placement on an occurrence a private status holds.
    detach_held: [
      {:status, "cancelled", "2026-12-10", true},
      {:observe, "today", "2026-12-10", false},
      {:detach, 1}
    ]
  ]

  for {name, acts} <- @fixed do
    test "non-interference holds on fixed sequence #{name}" do
      noninterference(unquote(Macro.escape(acts)))
    end
  end

  defp noninterference(acts) do
    c = resident!()
    indexed = Enum.with_index(acts)
    all = Map.new(indexed, fn {act, i} -> {i, act} end)
    {full, ran} = run(c, indexed, all, MapSet.new())

    hidden = MapSet.new(for {act, i} <- indexed, i in ran, private_act?(act), do: i)
    common = for {act, i} <- indexed, i in ran, not private_act?(act), do: {act, i}
    {filtered, _} = run(c, common, all, hidden)
    # A common act the private-free record refuses is left out of it
    # here, so the comparison holds it to no trace for the household.
    kept = for {act, i} <- common, Map.has_key?(filtered.done, i), do: {act, i}

    filtered =
      if length(kept) == length(common),
        do: filtered,
        else: elem(run(c, kept, all, hidden), 0)

    seen = household(c, full)
    want = household(c, filtered)
    compare(acts, ran, want, seen, excused(full, hidden, seen.names))
  end

  # The occurrences whose mint a private act wrote first: in the full run
  # it was written then, for the private holder; without it, later, for
  # the common one. Only on these may the two readings differ, and only
  # in the mint's `for` and recorded time and the occurrence's place in
  # the order of the rows (kumbukumbu/memory#19, a named limit).
  defp excused(full, hidden, names) do
    for i <- hidden,
        {_, rows} <- [full.done[i]],
        %{"op" => "mint"} = r <- rows,
        names[r["occurrence"]] != nil,
        into: MapSet.new(),
        do: names[r["occurrence"]]
  end

  # No row the household reads may be extra or read differently (but for
  # naming, among what it requires, a missing row allowed as below), and its
  # fold and recall must be the same. A row may be missing only where the
  # private acts kept one of the platform's own consequences from being
  # written at all (a row the platform wrote, or a mint), or where it
  # rests, through `requires` at any depth, on a missing row allowed so:
  # those show the household less, never more. The fold and recall are
  # compared even then, leaving out only the occurrences and proposals
  # the missing rows account for. Missing rows are listed when
  # EVENT_PRIVACY_LESS names a file.
  defp compare(acts, ran, want, seen, excused) do
    extra = Map.keys(seen.rows) -- Map.keys(want.rows)
    missing = Map.keys(want.rows) -- Map.keys(seen.rows)

    allowed = allowed(missing, want.rows)

    changed =
      for {k, row} <- seen.rows,
          Map.has_key?(want.rows, k),
          same(want.rows[k], excused, allowed) != same(row, excused, allowed),
          do: k

    unexplained = missing -- allowed
    accounted = accounted(missing, want.rows)
    file = System.get_env("EVENT_PRIVACY_LESS")

    if missing != [] and file,
      do:
        File.write!(file, inspect({acts, Enum.map(missing, &want.rows[&1]["op"])}) <> "\n", [
          :append
        ])

    report =
      "acts: #{inspect(acts)}\nran: #{inspect(ran)}\nextra: #{inspect(extra)}\nmissing: #{inspect(missing)}\nchanged: #{inspect(changed)}\nexcused: #{inspect(MapSet.to_list(excused))}\n"

    assert extra == [], report <> Enum.map_join(extra, "\n", &pretty(seen.rows[&1]))

    assert changed == [],
           report <>
             Enum.map_join(
               changed,
               "\n",
               &diff(
                 pretty(same(want.rows[&1], excused, allowed)),
                 pretty(same(seen.rows[&1], excused, allowed))
               )
             )

    assert unexplained == [], report <> Enum.map_join(unexplained, "\n", &pretty(want.rows[&1]))

    {want_view, seen_view} =
      {view(want.view, accounted, excused), view(seen.view, accounted, excused)}

    assert seen_view == want_view,
           report <> "view:\n" <> diff(pretty(want_view), pretty(seen_view))

    times = accounted_times(missing, want.rows)
    {want_recall, seen_recall} = {recall(want.recall, times), recall(seen.recall, times)}

    assert seen_recall == want_recall,
           report <> "recall:\n" <> inspect({want_recall, seen_recall}, pretty: true)
  end

  # A row as compared: excused as below, and without the missing rows the
  # comparison allows among what it requires, since a row resting on a
  # platform consequence the private acts kept from being written (a
  # detach of a placement never made) rests on less, and shows no more.
  defp same(row, excused, allowed) do
    row = excuse(row, excused)

    case row["requires"] do
      list when is_list(list) -> Map.put(row, "requires", list -- allowed)
      _ -> row
    end
  end

  # A mint a private act wrote first, without its `for` and recorded time.
  defp excuse(%{"op" => "mint"} = row, excused) do
    if row["occurrence"] in excused, do: Map.drop(row, ~w(for recorded)), else: row
  end

  defp excuse(row, _), do: row

  # The missing rows the comparison allows: the platform's consequences,
  # then whatever rests on one of them, to any depth.
  defp allowed(missing, rows) do
    base = for k <- missing, rows[k]["actor"] == "platform" or rows[k]["op"] == "mint", do: k
    grow(MapSet.new(base), missing, rows)
  end

  defp grow(allowed, missing, rows) do
    more =
      for k <- missing,
          k not in allowed,
          Enum.any?(rows[k]["requires"] || [], &(&1 in allowed)),
          do: k

    if more == [],
      do: MapSet.to_list(allowed),
      else: grow(MapSet.union(allowed, MapSet.new(more)), missing, rows)
  end

  # What the missing rows account for: each row, the occurrence it mints,
  # remaps or proposes for, and the proposal it is.
  defp accounted(missing, rows) do
    for k <- missing,
        name <- [k, rows[k]["occurrence"]],
        is_binary(name),
        into: MapSet.new(),
        do: name
  end

  # The fold without what the missing rows account for; an occurrence's
  # place in the rows compared as its place in the list, and the excused
  # ones as a set.
  defp view(view, accounted, excused) do
    view = without(view, accounted)

    update_in(view, [Access.key("event", %{}), Access.key("occurrences", [])], fn occs ->
      occs = Enum.map(occs, &Map.delete(&1, "order"))
      {late, kept} = Enum.split_with(occs, &(&1["id"] in excused))
      kept ++ Enum.sort_by(late, & &1["id"])
    end)
  end

  defp without(map, names) when is_map(map) do
    for {k, v} <- map,
        k not in names,
        not mentions?(v, names),
        into: %{},
        do: {k, without(v, names)}
  end

  defp without(list, names) when is_list(list) do
    for v <- list, not mentions?(v, names), do: without(v, names)
  end

  defp without(v, _), do: v

  defp mentions?(v, names) when is_binary(v), do: v in names

  defp mentions?(%{} = v, names),
    do: Enum.any?(~w(id occurrence by placement), &(is_binary(v[&1]) and v[&1] in names))

  defp mentions?(_, _), do: false

  # A recall line names no occurrence, only its time: the lines left out
  # are those at a time a missing row names, a slot it mints or remaps
  # onto or a time it gives.
  defp accounted_times(missing, rows) do
    for k <- missing,
        at <- [get_in(rows[k], ["slot", "start"]), get_in(rows[k], ["when", "at"])],
        is_binary(at),
        {:ok, t} <- [NaiveDateTime.from_iso8601(String.pad_trailing(at, 19, ":00"))],
        uniq: true,
        do: Calendar.strftime(t, "%Y-%m-%d %H:%M")
  end

  defp recall(lines, times),
    do: Enum.reject(lines, fn l -> Enum.any?(times, &String.contains?(l, &1)) end)

  defp pretty(term), do: Jason.encode!(term, pretty: true)

  defp diff(want, seen) do
    w = String.split(want, "\n")
    s = String.split(seen, "\n")

    List.myers_difference(w, s)
    |> Enum.flat_map(fn
      {:eq, l} -> if length(l) > 4, do: ["  …"], else: Enum.map(l, &("  " <> &1))
      {:del, l} -> Enum.map(l, &("- " <> &1))
      {:ins, l} -> Enum.map(l, &("+ " <> &1))
    end)
    |> Enum.take(200)
    |> Enum.join("\n")
  end
end
