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
      tuple({constant(:correct), member_of(~w(mon wed fri)), private?()}),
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

  defp fields({:correct, wd, p}, s),
    do: pattern(s, wd, "2026-11-01", p, %{"supersedes" => s.v1})

  defp fields({:time, d, p}, s),
    do: %{
      "op" => "time",
      "noun" => s.n,
      "when" => %{"at" => d <> "T15:00"},
      "source" => src(s, p)
    }

  defp fields({:correct_time, i, d, p}, s) do
    with {:ok, rows} <- done(s, i, :time) do
      %{
        "op" => "time",
        "noun" => s.n,
        "when" => %{"at" => d <> "T15:00"},
        "supersedes" => id(rows, "time"),
        "source" => src(s, p)
      }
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

  defp kind(act) when is_tuple(act), do: elem(act, 0)
  defp kind(act), do: act

  # Runs the acts in order on a fresh pair of events, returning the
  # indices that wrote something and the run's state.
  defp run(c, acts) do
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
      done: %{}
    }

    Enum.reduce(acts, {s, []}, fn {act, i}, {s, ran} ->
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
  defp names(s) do
    base =
      [{s.n, "N"}, {s.b, "B"}, {s.v1, "V1"}] ++ Enum.map(s.base, &{&1["id"], "base." <> &1["op"]})

    acts =
      for {i, {_kind, rows}} <- s.done,
          {r, k} <- Enum.with_index(rows),
          pair <- [{r["id"], "a#{i}.#{k}"}] ++ occurrence_name(r, i, k),
          do: pair

    Map.new(base ++ acts)
  end

  defp occurrence_name(%{"op" => op, "occurrence" => o}, i, k) when op in ~w(mint extra),
    do: [{o, "o#{i}.#{k}"}]

  defp occurrence_name(_, _, _), do: []

  @id ~r/(?:[a-z_]+\/)?[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/

  defp named(term, names) do
    Regex.replace(@id, Jason.encode!(term), fn id -> Map.get(names, id, "UNNAMED") end)
  end

  # The household's reading of the event: its history row by row, and its
  # fold and by-time recall over December, every id named as above.
  defp household(c, s) do
    names = names(s)
    docs = elem(NounBook.read(c.id, c.house), 0)
    doc = NounView.find(docs, s.n)
    {a, _} = EventTime.day_span(~D[2026-12-01], "Etc/UTC")
    {_, b} = EventTime.day_span(~D[2027-01-05], "Etc/UTC")

    recall =
      for e <- EventRecall.by_time(Enum.filter(docs, &(&1.noun in [s.n, s.b])), "Etc/UTC", a, b),
          do: named(e.line, names)

    # Two events at one instant come in no set order.
    recall = Enum.sort(recall)

    rows = Map.new(doc.history, &{named(&1["id"], names), named(&1, names)})

    %{
      rows: rows,
      view: named(Map.drop(doc, [:noun, :history, :sides, :backlinks]), names),
      recall: recall
    }
  end

  @tag timeout: 600_000
  property "the household reads an event as if her private acts were never recorded" do
    check all(acts <- list_of(act(), min_length: 1, max_length: 8), max_runs: @runs) do
      c = resident!()
      indexed = Enum.with_index(acts)
      FakeClock.put(~U[2026-12-01 12:00:00.000000Z])
      {full, ran} = run(c, indexed)

      common = for {act, i} <- indexed, i in ran, not private_act?(act), do: {act, i}
      {filtered, _} = run(c, common)
      # A common act the private-free record refuses is left out of it
      # here, so the comparison holds it to no trace for the household.
      {filtered_ran, _} = {filtered.done |> Map.keys(), nil}
      kept = for {act, i} <- common, i in filtered_ran, do: {act, i}
      dropped = length(common) - length(kept)

      filtered =
        if dropped == 0, do: filtered, else: elem(run(c, kept), 0)

      seen = household(c, full)
      want = household(c, filtered)
      compare(acts, ran, want, seen)
    end
  end

  # No row the household reads may be extra or read differently, and its
  # fold and recall must be the same, unless the private acts kept one of
  # the platform's own consequences from being written at all (a
  # placement, a mint, a remap proposal she would otherwise have had
  # proposed): those show the household less, never more, and are
  # listed when EVENT_PRIVACY_LESS names a file.
  defp compare(acts, ran, want, seen) do
    extra = Map.keys(seen.rows) -- Map.keys(want.rows)
    missing = Map.keys(want.rows) -- Map.keys(seen.rows)

    changed =
      for {k, row} <- seen.rows, Map.has_key?(want.rows, k), want.rows[k] != row, do: k

    less = for k <- missing, do: Jason.decode!(want.rows[k])

    accepted_less? =
      Enum.all?(
        less,
        &(&1["actor"] == "platform" or &1["op"] in ~w(mint place candidate propose_remap))
      )

    file = System.get_env("EVENT_PRIVACY_LESS")

    if less != [] and file,
      do: File.write!(file, inspect({acts, Enum.map(less, & &1["op"])}) <> "\n", [:append])

    report =
      "acts: #{inspect(acts)}\nran: #{inspect(ran)}\nextra: #{inspect(extra)}\nmissing: #{inspect(missing)}\nchanged: #{inspect(changed)}\n"

    assert extra == [], report <> Enum.map_join(extra, "\n", &seen.rows[&1])

    assert changed == [],
           report <> Enum.map_join(changed, "\n", &(want.rows[&1] <> "\n=> " <> seen.rows[&1]))

    assert missing == [] or accepted_less?, report <> Enum.map_join(missing, "\n", &want.rows[&1])

    if missing == [] do
      assert seen.view == want.view,
             report <> "view:\n" <> diff(pretty(want.view), pretty(seen.view))

      assert seen.recall == want.recall,
             report <> "recall:\n" <> inspect({want.recall, seen.recall})
    end
  end

  defp pretty(json), do: json |> Jason.decode!() |> Jason.encode!(pretty: true)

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
