defmodule Oneiroi.Kumbukumbu.LetterEnvelopesTest do
  # Every house letter's envelope, derived (kumbukumbu/letters#2, apsu#79):
  # the letters without their words, folded by the transform the rows are
  # written with, read by the inbox, the answers and the tick at a cost
  # that does not grow with her letters, and a letter read by its key.
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo
  use ExUnitProperties

  import Ecto.Query, only: [from: 2]
  import Oneiroi.StatementBudget

  alias Ecto.Multi
  alias Oneiroi.{Actor, Fixtures, Kumbukumbu, Repo, Scope}
  alias Oneiroi.Apsu.DerivedSeedWorker
  alias Oneiroi.Derived.Head
  alias Oneiroi.Kumbukumbu.Events.Memory, as: Events
  alias Oneiroi.Kumbukumbu.Letters.LetterEnvelopes
  alias Oneiroi.Kumbukumbu.Memory.Projectors.Memory, as: Projector
  alias Oneiroi.Kumbukumbu.MemoryStore.HouseLetter

  setup do
    a = Fixtures.account!()
    w = Actor.new(:witness, a.id)
    r = Fixtures.resident!(a)
    :ok = Oneiroi.Gaia.store_key(a.id, "sk-or-test", w)
    {:ok, chat} = Kumbukumbu.main_session(r.id, a.id, w)
    {:ok, free} = Kumbukumbu.open_session(r.id, "free_time", "brain", [a.id], Actor.platform())
    %{id: r.id, witness: w, chat: chat, free: free, platform: Actor.platform()}
  end

  defp from_free(c, text, to \\ "Oneiroi chat") do
    {:ok, %{number: n}} = Kumbukumbu.send_letter(c.id, c.free, %{to: to, text: text}, c.platform)
    n
  end

  defp answer(c, n) do
    {:ok, %{number: k}} =
      Kumbukumbu.letter_to_session(c.id, c.chat, "research ##{n}: secret words", c.platform, %{
        answer: %{kind: "research", number: n, path: "research/#{n}.md"}
      })

    k
  end

  defp head(c),
    do:
      Scope.resident(c.id, fn ->
        Repo.get_by(Head, model: LetterEnvelopes.name(), resident_id: c.id)
      end)

  defp numbers(letters), do: Enum.map(letters, & &1.number)

  defp warm, do: configure(%{{:apsu, :derived_cache_bytes} => 67_108_864})

  test "an envelope is its letter without the words, and a letter by number is the letter", c do
    one = from_free(c, "the first, secret words")
    two = from_free(c, "the second", "house")
    k = answer(c, 7)

    {:ok, %{number: _notice}} =
      Kumbukumbu.letter_to_session(c.id, c.chat, "noticed", c.platform, %{notice_of: k})

    :ok = Kumbukumbu.read_letters(c.id, c.chat, [one], c.platform)
    letters = Kumbukumbu.letters(c.id)
    envelopes = Kumbukumbu.envelopes(c.id)

    assert numbers(envelopes) == numbers(letters)
    assert Enum.all?(envelopes, &(not Map.has_key?(&1, :text) and not Map.has_key?(&1, :labels)))

    for {l, e} <- Enum.zip(letters, envelopes) do
      for field <- [
            :from_name,
            :to_name,
            :read_by,
            :read_sessions,
            :answer,
            :noticed_as,
            :sent_at
          ],
          do: assert(Map.get(l, field) == Map.get(e, field), "#{field} of ##{l.number}")
    end

    assert Enum.find(envelopes, &(&1.number == k)).noticed_as != nil
    assert Enum.find(envelopes, &(&1.number == one)).read_by == ["Oneiroi chat"]

    for l <- letters, do: assert(Kumbukumbu.letter(c.id, l.number) == l)
    assert Kumbukumbu.letter(c.id, two + 100) == nil
    assert Kumbukumbu.letter(c.id, "1") == nil
  end

  test "the inbox reads envelopes and the words of its own letters alone, fresh after each read",
       c do
    warm()
    a = from_free(c, "a, secret words")
    b = from_free(c, "b")
    h = from_free(c, "to the house", "house")
    _theirs = from_free(c, "to free time", "Free time")

    assert numbers(Kumbukumbu.inbox(c.id, c.chat)) == [a, b, h]
    assert Enum.find(Kumbukumbu.inbox(c.id, c.chat), &(&1.number == a)).text =~ "secret words"

    :ok = Kumbukumbu.read_letters(c.id, c.chat, [a], c.platform)
    assert numbers(Kumbukumbu.inbox(c.id, c.chat)) == [b, h]

    late = from_free(c, "late")

    # The commit left its mark: the next read is one statement, its head
    # joined to her rows, and the one after it none.
    {envelopes, [read]} = statements(fn -> Kumbukumbu.envelopes(c.id) end)
    assert read =~ "kumbukumbu_house_letter" and read =~ "apsu_derived_head"
    assert late in numbers(envelopes)
    assert {^envelopes, []} = statements(fn -> Kumbukumbu.envelopes(c.id) end)
    assert numbers(Kumbukumbu.inbox(c.id, c.chat)) == [b, h, late]
    assert %Head{version: version, dirty_at: nil} = head(c)
    assert version >= 6
  end

  test "the inbox, the answers and the tick's reads cost the same at N letters and at 2N", c do
    for n <- 1..8, do: from_free(c, "letter #{n}")
    :ok = Kumbukumbu.read_letters(c.id, c.chat, numbers(Kumbukumbu.envelopes(c.id)), c.platform)

    cost = fn ->
      [
        elem(count_statements(fn -> Kumbukumbu.envelopes(c.id) end), 1),
        elem(count_statements(fn -> Kumbukumbu.inbox(c.id, c.chat) end), 1),
        elem(count_statements(fn -> Kumbukumbu.waiting_answers(c.id, c.chat) end), 1),
        elem(count_statements(fn -> Kumbukumbu.late_answers(c.id, c.chat) end), 1)
      ]
    end

    cold_n = cost.()

    for n <- 9..16, do: from_free(c, "letter #{n}")
    :ok = Kumbukumbu.read_letters(c.id, c.chat, numbers(Kumbukumbu.envelopes(c.id)), c.platform)
    assert length(Kumbukumbu.envelopes(c.id)) == 16
    assert Kumbukumbu.inbox(c.id, c.chat) == []
    assert cost.() == cold_n

    # Warm, the envelopes and the late answers cost nothing; the inbox and
    # the waiting answers read no envelopes, their membership a predicate
    # of their one statement (kumbukumbu/letters#2), so they cost warm what
    # they cost cold.
    warm()
    Kumbukumbu.envelopes(c.id)
    [_envelopes, cold_inbox, cold_waiting, _] = cold_n
    assert [0, ^cold_inbox, ^cold_waiting, 0] = cost.()
  end

  test "a rebuild of her letters reads them live until reseeded, and then from memory", c do
    one = from_free(c, "one")
    assert {:ok, %{matches: true}} = Kumbukumbu.rebuild_letters(c.id)
    assert %Head{dirty_at: %DateTime{}} = head(c)
    assert numbers(Kumbukumbu.envelopes(c.id)) == [one]

    assert_enqueued(worker: DerivedSeedWorker, args: %{"resident_id" => c.id})
    perform_job(DerivedSeedWorker, %{"model" => inspect(LetterEnvelopes), "resident_id" => c.id})
    assert %Head{dirty_at: nil, seeded_at: %DateTime{}} = head(c)

    warm()
    assert numbers(Kumbukumbu.envelopes(c.id)) == [one]
    assert {_, 0} = count_statements(fn -> Kumbukumbu.envelopes(c.id) end)
  end

  @at ~U[2026-12-01 00:00:00.000000Z]

  defp sent(c, n, to, notice_of) do
    Map.merge(Events.HouseLetterSent.__struct__(), %{
      id: c.id,
      number: n,
      from: "Free time",
      from_session: c.free,
      to: to,
      to_session: nil,
      in_reply_to: nil,
      text: "words #{n}",
      sealed: false,
      quiet: false,
      notice_of: notice_of,
      actor: c.witness,
      at: DateTime.add(@at, n, :second)
    })
  end

  defp event(c, {:read, numbers, by, session, s}),
    do:
      Map.merge(Events.HouseLettersRead.__struct__(), %{
        id: c.id,
        numbers: numbers,
        by: by,
        session: session,
        actor: c.platform,
        at: DateTime.add(@at, 1000 + s, :second)
      })

  defp event(c, {:route, n, key, s}),
    do:
      Map.merge(Events.LetterRouted.__struct__(), %{
        id: c.id,
        number: n,
        to_session: key,
        step: %{"household" => "h", "task" => s, "act" => "#{s}.1"},
        actor: c.platform,
        at: DateTime.add(@at, 1000 + s, :second)
      })

  defp project(%Events.HouseLetterSent{} = e), do: Projector.letter_sent(Multi.new(), e)
  defp project(%Events.HouseLettersRead{} = e), do: Projector.letters_read(Multi.new(), e)
  defp project(%Events.LetterRouted{} = e), do: Projector.letter_routed(Multi.new(), e)

  defp op do
    one_of([
      tuple(
        {constant(:read), list_of(integer(1..4), min_length: 1, max_length: 5),
         member_of(["Oneiroi chat", "Work"]), one_of([constant(nil), member_of(["k1", "k2"])]),
         integer(1..500)}
      ),
      tuple({constant(:route), integer(1..7), member_of(["k1", "k2", "k3"]), integer(1..500)})
    ])
  end

  property "the read's one statement, and every step, fold as the transform does", c do
    check all(
            count <- integer(1..6),
            tos <- list_of(member_of(["Oneiroi chat", "house", "Free time"]), length: count),
            notices <- list_of(boolean(), length: count),
            ops <- list_of(op(), min_length: 2, max_length: 12),
            max_runs: 60
          ) do
      Scope.platform(fn ->
        Repo.delete_all(from(l in HouseLetter, where: l.resident_id == ^c.id))
      end)

      sends =
        for {{to, notice?}, n} <- Enum.with_index(Enum.zip(tos, notices), 1),
            do: sent(c, n, to, if(notice? and n > 1, do: n - 1))

      events = sends ++ Enum.map(ops, &event(c, &1))

      for e <- events do
        {:ok, _} = Scope.platform(fn -> Repo.transaction(project(e)) end)
      end

      folded =
        events |> Enum.reduce(%{}, &LetterEnvelopes.fold(&2, &1)) |> LetterEnvelopes.to_list()

      written = Scope.resident(c.id, fn -> LetterEnvelopes.load(c.id, Repo) end)

      assert written == folded
    end
  end

  test "every write of a letter's row is the memory projection's, folded into the envelopes" do
    inputs = LetterEnvelopes.inputs()
    source = File.read!("lib/oneiroi/kumbukumbu/memory/projectors/memory.ex")

    clauses =
      for {:fold, _, [{:=, _, [{:%, _, [{:__aliases__, _, [:Events, event]}, _]}, _]} | _] = args} <-
            collect(Code.string_to_quoted!(source)),
          writes_letter?(args),
          do: Module.concat(Events, event)

    assert clauses != []
    assert clauses -- inputs == []

    writers =
      for path <- Path.wildcard("lib/**/*.ex"),
          text = File.read!(path),
          String.contains?(text, "HouseLetter"),
          writes_row?(Code.string_to_quoted!(text)),
          do: path

    assert Enum.sort(writers) == [
             "lib/oneiroi/kumbukumbu/memory/letter_repair.ex",
             "lib/oneiroi/kumbukumbu/memory/projectors/memory.ex"
           ]
  end

  defp collect(ast) do
    {_, acc} =
      Macro.prewalk(ast, [], fn
        {:fold, meta, args} = node, acc when is_list(args) -> {node, [{:fold, meta, args} | acc]}
        node, acc -> {node, acc}
      end)

    acc
  end

  defp writes_letter?(ast) do
    {_, found} =
      Macro.prewalk(ast, false, fn
        {name, _, _} = node, _acc when name in [:letter_sent, :letters_read, :letter_routed] ->
          {node, true}

        {:__aliases__, _, [:HouseLetter]} = node, _acc ->
          {node, true}

        node, acc ->
          {node, acc}
      end)

    found
  end

  @writes [:insert, :insert_all, :update, :update_all, :delete, :delete_all, :insert_or_update]

  defp writes_row?(ast) do
    {_, found} =
      Macro.prewalk(ast, false, fn
        {{:., _, [{:__aliases__, _, [m]}, f]}, _, args} = node, acc
        when m in [:Multi, :Repo] and f in @writes ->
          {node, acc or names_letter?(args)}

        node, acc ->
          {node, acc}
      end)

    found
  end

  defp names_letter?(ast) do
    {_, found} =
      Macro.prewalk(ast, false, fn
        {:__aliases__, _, parts} = node, acc when is_list(parts) ->
          {node, acc or List.last(parts) == :HouseLetter}

        node, acc ->
          {node, acc}
      end)

    found
  end
end
