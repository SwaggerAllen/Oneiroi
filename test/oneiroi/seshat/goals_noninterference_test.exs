defmodule Oneiroi.Seshat.GoalsNonInterferenceTest do
  @moduledoc """
  Non-interference for his goals' privacy (kumbukumbu/memory#9,
  kumbukumbu/memory#5, kumbukumbu/traversal#5): for random sequences of
  his noun acts, what the household reads (the GOALS.md rendering, the
  noun documents its page reads, a household splat from each goal, and
  recall by the private words themselves) is what it reads after the same
  sequence with every recovery act taken out, and no word or id of a
  recovery act reaches it. Invented residents only; bounded for CI.

  Weakenings, by design: the reads are compared as sets (a part widened
  later stands where he first wrote it, where the sequence without it
  would place it last); a recovery goal is private whole and nothing
  public cites it (a public part citing an unreachable noun is G11's own
  test, in goals_privacy_test).
  """
  # Sync: the splat tool's turn reads live in one shared ETS table.
  use Oneiroi.DataCase, async: false
  use ExUnitProperties

  alias Oneiroi.{Actor, Fixtures, Kumbukumbu, SimaQian}
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Plugins.Recall
  alias Oneiroi.Brain.Plugins.SplatTool
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Kumbukumbu.Retrieval.RecordChunks
  alias Oneiroi.Seshat.Library.{Goals, NounBook, Nouns}

  @goals 3
  # His captured words a candidate may quote: two in the common room, one in recovery.
  @turns %{
    "c1" => {nil, "I want the tokcandc1 lamp lit by spring."},
    "c2" => {nil, "I want the tokcandc2 roof mended soon."},
    "r1" => {"recovery", "I want tokcandr1 meetings kept quiet."}
  }

  # ---- the acts, abstract ----

  defp act_gen do
    one_of([
      tuple({constant(:start), integer(0..(@goals - 1)), boolean()}),
      tuple(
        {constant(:state), integer(0..(@goals - 1)), boolean(),
         member_of([:none, :goal, :missing]), integer(0..9)}
      ),
      tuple({constant(:rewrite), integer(0..9), member_of([:none, :goal])}),
      tuple({constant(:narrow), integer(0..9)}),
      tuple({constant(:widen), integer(0..9)}),
      tuple({constant(:withdraw), integer(0..9)}),
      tuple({constant(:framing), boolean()}),
      tuple({constant(:candidate), integer(0..(@goals - 1)), member_of(Map.keys(@turns))}),
      tuple({constant(:answer), integer(0..9), member_of([:confirm, :dismiss])})
    ])
  end

  # Resolves the indices against what exists, numbering every part (a
  # slot), and says which slots and goals end private. Each resolved act
  # names its slot; a slot is private while its current domain is
  # recovery, and whole goals started in recovery are private whole.
  defp resolve(acts) do
    init = %{goals: %{}, slots: %{}, n: 0, out: [], cands: %{}}

    acts
    |> Enum.reduce(init, &step/2)
    |> then(fn s -> %{s | out: Enum.reverse(s.out)} end)
  end

  defp public_goals(s), do: for({g, %{private: false}} <- s.goals, do: g) |> Enum.sort()

  defp live_slots(s, pred \\ fn _ -> true end),
    do: for({k, v} <- s.slots, v.live and pred.(v), do: k) |> Enum.sort()

  defp pick([], _i), do: nil
  defp pick(list, i), do: Enum.at(list, rem(i, length(list)))

  defp step({:start, g, private}, s) do
    if Map.has_key?(s.goals, g) do
      s
    else
      slot = s.n
      s = %{s | n: s.n + 1, goals: Map.put(s.goals, g, %{private: private})}
      s = put_in(s.slots[slot], %{goal: g, private: private, live: true, ever_private: private})
      %{s | out: [{:start, g, slot, private} | s.out]}
    end
  end

  defp step({:state, g, private, cite, i}, s) do
    case s.goals[g] do
      nil ->
        s

      goal ->
        cited = if cite == :goal, do: pick(public_goals(s) -- [g], i), else: nil
        cite = if cite == :goal and is_nil(cited), do: :none, else: cite
        slot = s.n
        private = private or goal.private
        s = %{s | n: s.n + 1}

        s =
          put_in(s.slots[slot], %{
            goal: g,
            private: private,
            live: cite != :missing,
            ever_private: private
          })

        %{s | out: [{:state, g, slot, private, cite, cited} | s.out]}
    end
  end

  defp step({:rewrite, i, cite}, s) do
    case pick(live_slots(s), i) do
      nil ->
        s

      slot ->
        cited = if cite == :goal, do: pick(public_goals(s) -- [s.slots[slot].goal], i)
        s = update_in(s.slots[slot], &Map.update(&1, :tokens, [s.n], fn t -> [s.n | t] end))
        %{s | out: [{:rewrite, slot, s.n, cited} | s.out], n: s.n + 1}
    end
  end

  defp step({:narrow, i}, s) do
    case pick(live_slots(s, &(not &1.private)), i) do
      nil ->
        s

      slot ->
        s = update_in(s.slots[slot], &%{&1 | private: true, ever_private: true})
        %{s | out: [{:narrow, slot} | s.out]}
    end
  end

  defp step({:widen, i}, s) do
    case pick(live_slots(s, &(&1.private and not s.goals[&1.goal].private)), i) do
      nil ->
        s

      slot ->
        s = update_in(s.slots[slot], &%{&1 | private: false})
        %{s | out: [{:widen, slot} | s.out]}
    end
  end

  defp step({:withdraw, i}, s) do
    case pick(live_slots(s), i) do
      nil ->
        s

      slot ->
        s = update_in(s.slots[slot], &%{&1 | live: false})
        %{s | out: [{:withdraw, slot} | s.out]}
    end
  end

  defp step({:framing, private}, s) do
    slot = s.n
    s = %{s | n: s.n + 1}
    s = put_in(s.slots[slot], %{goal: nil, private: private, live: false, ever_private: private})
    %{s | out: [{:framing, slot, private} | s.out]}
  end

  defp step({:candidate, g, turn}, s) do
    case s.goals[g] do
      nil ->
        s

      goal ->
        private = goal.private or elem(@turns[turn], 0) == "recovery"
        c = map_size(s.cands)

        s = %{
          s
          | cands: Map.put(s.cands, c, %{goal: g, private: private, open: true, turn: turn})
        }

        %{s | out: [{:candidate, g, c, turn, private} | s.out]}
    end
  end

  defp step({:answer, i, how}, s) do
    open = for {c, %{open: true}} <- s.cands, do: c

    case pick(Enum.sort(open), i) do
      nil ->
        s

      c ->
        cand = s.cands[c]
        s = put_in(s.cands[c].open, false)
        slot = s.n
        s = %{s | n: s.n + 1}

        s =
          if how == :confirm,
            do:
              put_in(s.slots[slot], %{
                goal: cand.goal,
                private: cand.private,
                live: true,
                ever_private: cand.private
              }),
            else: s

        %{s | out: [{:answer, c, how, slot} | s.out]}
    end
  end

  # The sequence with every recovery act taken out: a goal started in
  # recovery and all that touches it; a part that ends in recovery and
  # all that touches it; a part written in recovery and widened later,
  # written instead where he widened it, in the words it had then; a
  # candidate from a recovery turn and his answer to it; framing in
  # recovery.
  defp public(s) do
    private_goal = fn g -> s.goals[g] && s.goals[g].private end
    ends_private = fn slot -> s.slots[slot] && s.slots[slot].private end
    widened = for {:widen, slot} <- s.out, into: MapSet.new(), do: slot
    private_cand = fn c -> s.cands[c].private end

    # A part written private and widened later waits, as the words it has,
    # until the widening writes it.
    pend = fn acc, slot, g, words -> Map.put(acc, slot, {g, words}) end

    {out, _} =
      Enum.flat_map_reduce(s.out, %{}, fn
        {:start, g, slot, _p} = a, acc ->
          cond do
            private_goal.(g) -> {[], acc}
            # He cannot start a goal without a part: written, then withdrawn.
            ends_private.(slot) -> {[a, {:withdraw, slot}], acc}
            true -> {[a], acc}
          end

        {:state, g, slot, p, cite, cited} = a, acc ->
          cond do
            private_goal.(g) or ends_private.(slot) ->
              {[], acc}

            p and MapSet.member?(widened, slot) ->
              {[], pend.(acc, slot, g, {:slot, slot, cite, cited})}

            true ->
              {[a], acc}
          end

        {:rewrite, slot, n, cited} = a, acc ->
          cond do
            ends_private.(slot) ->
              {[], acc}

            Map.has_key?(acc, slot) ->
              {[],
               pend.(
                 acc,
                 slot,
                 elem(acc[slot], 0),
                 {:slot, n, if(cited, do: :goal, else: :none), cited}
               )}

            true ->
              {[a], acc}
          end

        # A narrowing he later undid is as if never made.
        {:narrow, _slot}, acc ->
          {[], acc}

        {:widen, slot}, acc ->
          case Map.pop(acc, slot) do
            {nil, acc} -> {[], acc}
            {{g, words}, acc} -> {[{:state_words, g, slot, words}], acc}
          end

        {:withdraw, slot} = a, acc ->
          cond do
            ends_private.(slot) or private_goal.(s.slots[slot].goal) -> {[], acc}
            Map.has_key?(acc, slot) -> {[], Map.delete(acc, slot)}
            true -> {[a], acc}
          end

        {:framing, _slot, true}, acc ->
          {[], acc}

        {:framing, _, false} = a, acc ->
          {[a], acc}

        {:candidate, _g, c, _t, _p} = a, acc ->
          if private_cand.(c), do: {[], acc}, else: {[a], acc}

        {:answer, c, how, slot} = a, acc ->
          cond do
            # His confirmed part he then narrowed: confirmed, then withdrawn.
            not private_cand.(c) and how == :confirm and ends_private.(slot) ->
              {[a, {:withdraw, slot}], acc}

            not private_cand.(c) ->
              {[a], acc}

            how == :confirm and MapSet.member?(widened, slot) and not ends_private.(slot) ->
              {[], pend.(acc, slot, s.cands[c].goal, {:quote, s.cands[c].turn})}

            true ->
              {[], acc}
          end
      end)

    out
  end

  # ---- running them ----

  defp resident! do
    a = Fixtures.account!()
    w = Actor.new(:witness, a.id)
    r = Fixtures.resident!(a)
    Fixtures.declare_domains!(r.id, a.id, ~w(recovery))
    her = Actor.new(:resident, r.id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(a.id, "sk-or-test", w)
    {:ok, key} = Kumbukumbu.main_session(r.id, a.id, w)
    {:ok, dir} = SimaQian.repository_dir(r.id)
    on_exit(fn -> File.rm_rf!(dir) end)

    for {ref, {domain, said}} <- @turns do
      :ok = Kumbukumbu.tag_domain(r.id, key, ref, nil, domain, w)
      at = Clock.now()

      :ok =
        Kumbukumbu.capture(
          r.id,
          key,
          ref,
          at,
          [
            %{role: :user, content: said, sent_at: at, actor: w},
            %{role: :assistant, content: "Heard.", sent_at: at, actor: her}
          ],
          her
        )
    end

    # Back in the common room for her writes and the turns that read.
    :ok = Kumbukumbu.tag_domain(r.id, key, "now", nil, nil, w)

    %{
      id: r.id,
      slug: r.slug,
      w: w,
      her: her,
      key: key,
      house: Kumbukumbu.audience("household", a.id),
      nouns: %{},
      roots: %{},
      cands: %{}
    }
  end

  defp text(slot), do: "words tok#{slot}x"
  defp domain(true), do: %{"domain" => "recovery"}
  defp domain(false), do: %{}
  defp cite(_c, :none, _), do: ""
  defp cite(_c, :missing, _), do: " see noun/00000000-0000-4000-8000-000000000000"
  defp cite(c, :goal, g), do: " serves #{c.slug}:#{c.nouns[g]}"
  defp cites(_c, nil), do: ""
  defp cites(c, g), do: " serves #{c.slug}:#{c.nouns[g]}"

  defp his(c, fields), do: Nouns.write(c.id, fields, c.w)

  defp current(c, slot) do
    root = c.roots[slot]
    {docs, _} = NounBook.read(c.id, :resident)
    Enum.find_value(docs, fn d -> Enum.find(d.statement, &(&1["statement"] == root)) end)
  end

  defp run(c, out), do: Enum.reduce(out, c, &exec/2)

  defp exec({:start, g, slot, private}, c) do
    case his(
           c,
           Map.merge(
             %{
               "op" => "create",
               "name" => "Goal #{g}",
               "kind" => "goal",
               "part" => "what",
               "text" => text(slot)
             },
             domain(private)
           )
         ) do
      {:ok, rows} ->
        part = Enum.find(rows, &(&1["op"] == "state"))

        %{
          c
          | nouns: Map.put(c.nouns, g, part["noun"]),
            roots: Map.put(c.roots, slot, part["statement"])
        }

      _ ->
        c
    end
  end

  defp exec({:state, g, slot, private, cite, cited}, c) do
    with n when is_binary(n) <- c.nouns[g],
         {:ok, rows} <-
           his(
             c,
             Map.merge(
               %{
                 "op" => "state",
                 "noun" => n,
                 "part" => "why",
                 "text" => text(slot) <> cite(c, cite, cited)
               },
               domain(private)
             )
           ) do
      %{c | roots: Map.put(c.roots, slot, List.last(rows)["statement"])}
    else
      _ -> c
    end
  end

  # The words a widened part had when he widened it, written fresh.
  defp exec({:state_words, g, slot, words}, c) do
    text =
      case words do
        {:slot, n, cite, cited} -> text(n) <> cite(c, cite, cited)
        {:quote, turn} -> elem(@turns[turn], 1)
      end

    with n_id when is_binary(n_id) <- c.nouns[g],
         {:ok, rows} <-
           his(c, %{"op" => "state", "noun" => n_id, "part" => "why", "text" => text}) do
      %{c | roots: Map.put(c.roots, slot, List.last(rows)["statement"])}
    else
      _ -> c
    end
  end

  defp exec({:rewrite, slot, n, cited}, c) do
    with %{} = v <- current(c, slot) do
      _ =
        his(c, %{
          "op" => "state",
          "noun" => v["noun"],
          "part" => v["part"],
          "revises" => v["id"],
          "text" => text(n) <> cites(c, cited)
        })
    end

    c
  end

  defp exec({kind, slot}, c) when kind in [:narrow, :widen] do
    with %{} = v <- current(c, slot) do
      d = if kind == :narrow, do: "recovery", else: "common_room"
      _ = his(c, %{"op" => "domain", "noun" => v["noun"], "part" => v["id"], "domain" => d})
    end

    c
  end

  defp exec({:withdraw, slot}, c) do
    with %{} = v <- current(c, slot),
         do: his(c, %{"op" => "withdraw", "noun" => v["noun"], "part" => v["id"]})

    c
  end

  defp exec({:framing, slot, private}, c) do
    _ = his(c, Map.merge(%{"op" => "framing", "text" => text(slot)}, domain(private)))
    c
  end

  defp exec({:candidate, g, cand, turn, _private}, c) do
    with n when is_binary(n) <- c.nouns[g],
         {:ok, rows} <-
           Nouns.write(
             c.id,
             %{
               "op" => "candidate",
               "noun" => n,
               "text" => elem(@turns[turn], 1),
               "source" => "transcript/#{c.key}/#{turn}"
             },
             c.her
           ) do
      %{c | cands: Map.put(c.cands, cand, List.last(rows))}
    else
      _ -> c
    end
  end

  defp exec({:answer, cand, how, slot}, c) do
    with %{} = row <- c.cands[cand],
         {:ok, rows} <-
           his(c, %{"op" => Atom.to_string(how), "noun" => row["noun"], "part" => row["id"]}) do
      case Enum.find(rows, &(&1["op"] == "state")) do
        nil -> c
        part -> %{c | roots: Map.put(c.roots, slot, part["statement"])}
      end
    else
      _ -> c
    end
  end

  # ---- what the household reads, as comparable sets ----

  defp reads(c) do
    {docs, _} = NounBook.read(c.id, c.house)
    {mine, _} = NounBook.read(c.id, :resident)
    label = labels(mine)
    canon = &canonical(&1, c.slug, label)

    page =
      for d <- docs, into: MapSet.new() do
        words =
          for k <- [:statement, :candidates, :observations],
              r <- Map.get(d, k, []),
              do: {k, canon.(r["text"]), r["state"]}

        backlinks =
          for b <- List.wrap(d.backlinks), do: b |> Map.values() |> Enum.map(label) |> Enum.sort()

        {d.name, Enum.sort(words), Enum.sort(backlinks)}
      end

    splats =
      for %{noun: n} <- docs, into: MapSet.new() do
        anchor = %{citation: "#{c.slug}:#{n}", why: "similar", similarity: 0.7, paragraph: 1}

        placed =
          Kumbukumbu.memory_splat(c.id, c.key, [anchor], audience: c.house, room: :all).placed

        {label.(n),
         placed
         |> Enum.map(&label.(String.replace_prefix(&1.citation, c.slug <> ":", "")))
         |> Enum.sort()}
      end

    render = c.id |> Goals.render(c.house) |> canon.() |> String.split("\n") |> MapSet.new()
    %{render: render, page: page, splats: splats}
  end

  # Ids differ between the two residents: each is named by what it is
  # and the token its words carry.
  defp labels(docs) do
    names =
      for d <- docs,
          row <- d.names ++ d.observations ++ d.statement_versions ++ d.candidates,
          into: %{} do
        token = Regex.run(~r/tok\w+x|tokcand\w+/, row["text"] || "") || [row["text"]]
        {row["id"], "#{String.split(row["id"], "/") |> hd()}:#{hd(token)}"}
      end

    nouns = for d <- docs, into: %{}, do: {d.noun, "noun:" <> (d.name || "")}
    fn id -> Map.get(nouns, id) || Map.get(names, id) || id end
  end

  defp canonical(nil, _slug, _label), do: nil

  defp canonical(text, slug, label),
    do:
      Regex.replace(
        ~r/#{Regex.escape(slug)}:((?:noun|statement|candidate|observation)\/[0-9a-f-]+)/,
        text,
        fn _, id -> label.(id) end
      )

  # The quotes he confirmed into a part he then widened are his public words.
  defp widened_quotes(s),
    do:
      for(
        {:answer, c, :confirm, slot} <- s.out,
        s.slots[slot] && not s.slots[slot].private,
        do: s.cands[c].turn
      )

  defp diff(a, b), do: Map.new(a, fn {k, v} -> {k, MapSet.difference(v, b[k])} end)

  # Every word and id a recovery act left, in the run with them.
  defp secrets(c, s) do
    {mine, _} = NounBook.read(c.id, :resident)

    tokens =
      (for(
         {slot, %{private: true} = v} <- s.slots,
         n <- [slot | Map.get(v, :tokens, [])],
         do: "tok#{n}x"
       ) ++
         for(
           {_, %{private: true, turn: t}} <- s.cands,
           t not in widened_quotes(s),
           do: "tokcand#{t}"
         ))
      |> Enum.uniq()

    ids =
      for d <- mine,
          row <- d.statement_versions ++ d.candidates,
          Enum.any?(tokens, &String.contains?(row["text"] || "", &1)),
          do: row["id"]

    {tokens, ids}
  end

  # Ten sequences, two residents each: about twenty seconds.
  @tag timeout: :timer.minutes(3)
  property "the household reads the same with every recovery act taken out, and none of its words or ids" do
    check all(acts <- list_of(act_gen(), min_length: 4, max_length: 12), max_runs: 10) do
      s = resolve([{:start, 0, false}, {:start, 1, false} | acts])
      full = run(resident!(), s.out)
      bare = run(resident!(), public(s))

      seen = reads(full)
      other = reads(bare)

      assert seen == other,
             "acts: #{inspect(s.out)}\nwith: #{inspect(diff(seen, other))}\nwithout: #{inspect(diff(other, seen))}"

      {tokens, ids} = secrets(full, s)
      raw = inspect(seen, limit: :infinity, printable_limit: :infinity)

      for t <- tokens ++ ids,
          do: refute(raw =~ t, "#{t} reached the household; acts: #{inspect(s.out)}")

      # Recall by the recovery words themselves, as the household's splat.
      :ok = NounBook.import_history(full.id)

      {:ok, _} =
        RecordChunks.refresh(
          full.id,
          Recall.embeddable(full.id),
          Actor.new(:job, "brain_record_chunks")
        )

      for t <- tokens do
        turn = %{resident_id: full.id, session_key: full.key, turn_ref: "now", resident: full.her}
        out = SplatTool.deliver(%{"words" => "words #{t}", "audience" => "household"}, turn)
        [answer | _withheld] = String.split(Toolkit.delivery_text(out), "\nWithheld")

        for leak <- tokens ++ ids,
            do:
              refute(
                answer =~ leak,
                "#{leak} anchored or arrived for the household; acts: #{inspect(s.out)}"
              )
      end
    end
  end
end
