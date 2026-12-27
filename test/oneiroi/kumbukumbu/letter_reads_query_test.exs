defmodule Oneiroi.Kumbukumbu.LetterReadsQueryTest do
  # The inbox's membership and the waiting answers' as predicates of
  # their statements (kumbukumbu/letters#2): over a generated mailbox,
  # every reader's unread letters and every key's waiting answers are the
  # ones the rules as they were written over her envelopes give, each with
  # the notice the envelopes give it.
  use Oneiroi.DataCase, async: true

  alias Oneiroi.{Actor, Fixtures, Kumbukumbu, Repo, Scope}
  alias Oneiroi.Kumbukumbu.Letters.LetterEnvelopes
  alias Oneiroi.Kumbukumbu.MemoryStore
  alias Oneiroi.Kumbukumbu.MemoryStore.HouseLetter

  @work "Work"
  @kinds ~w(research oracle external digest)

  setup do
    a = Fixtures.account!()
    w = Actor.new(:witness, a.id)
    r = Fixtures.resident!(a)
    :ok = Oneiroi.Gaia.store_key(a.id, "sk-or-test", w)
    %{id: r.id}
  end

  # The rules as the inbox and the waiting answers read them over her
  # envelopes until kumbukumbu/letters#2, kept here as the reference.
  defp unread_by?(letter, {:work, key, _title}) do
    cond do
      letter.from_session == key -> false
      letter.to_session == key -> key not in (Map.get(letter, :read_sessions) || [])
      work_house?(letter) -> @work not in letter.read_by
      true -> false
    end
  end

  defp unread_by?(%{to_name: "coder"} = letter, {:coder, key, _title}),
    do:
      letter.to_session == key and letter.from_session != key and
        key not in (Map.get(letter, :read_sessions) || [])

  defp unread_by?(%{to_name: "coder"}, _reader), do: false
  defp unread_by?(letter, {:coder, _key, title}), do: unread_by?(letter, title)

  defp unread_by?(letter, name),
    do:
      (letter.to_name == name or letter.to_name == "house") and letter.from_name != name and
        name not in letter.read_by

  defp work_house?(letter),
    do:
      (letter.to_name == "house" or (letter.to_name == @work and is_nil(letter.to_session))) and
        letter.from_name != @work and is_nil(Map.get(letter, :run))

  defp waiting?(letter, key) do
    letter.to_session == key and is_nil(letter.from_session) and
      match?(%{"kind" => kind} when kind in @kinds, letter.answer) and
      key not in (letter.read_sessions || [])
  end

  defp pick(list), do: Enum.at(list, :rand.uniform(length(list)) - 1)

  # Every field the rules read, drawn from the values that tell them
  # apart: names that are readers and senders, keys that are and are not
  # the reader's, read marks by name and by key, a run, recorded answers
  # of the four kinds and of another, and notices of earlier letters.
  defp mailbox(c, count) do
    :rand.seed(:exsss, {7, 11, 13})
    at = ~U[2026-12-01 00:00:00.000000Z]
    names = ["Oneiroi chat", "Free time", @work, "coder", "house", "Claude Code · x"]

    rows =
      for n <- 1..count do
        %{
          resident_id: c.id,
          number: n,
          from_name: pick(["Oneiroi chat", "Free time", @work, "Claude Code · x"]),
          from_session: pick([nil, nil, "k1", "k2"]),
          to_name: pick(names),
          to_session: pick([nil, nil, "k1", "k2"]),
          read_by: pick([[], [], ["Oneiroi chat"], [@work], ["Free time", "Claude Code · x"]]),
          read_sessions: pick([[], [], ["k1"], ["k2"]]),
          run: pick([nil, nil, %{"key" => "k9"}]),
          answer:
            pick([nil, nil, %{"kind" => "research", "number" => n}, %{"kind" => "chat"}, %{}]),
          notice_of: if(n > 10 and :rand.uniform(6) == 1, do: :rand.uniform(n - 1)),
          text: "words #{n}",
          sent_at: DateTime.add(at, n, :second),
          by_kind: "resident"
        }
      end

    Scope.resident(c.id, fn -> Repo.insert_all(HouseLetter, rows) end)
  end

  test "every reader's unread letters are the inbox's rules over her envelopes, with their notices",
       c do
    mailbox(c, 600)
    envelopes = Kumbukumbu.envelopes(c.id)
    assert length(envelopes) == 600
    assert Enum.any?(envelopes, & &1.noticed_as)

    readers = [
      "Oneiroi chat",
      "Free time",
      @work,
      "coder",
      "Claude Code · x",
      nil,
      {:work, "k1", "Work · #1"},
      {:work, "k2", "Work · #2"},
      {:coder, "k1", "Claude Code · x"},
      {:coder, "k2", nil}
    ]

    for reader <- readers do
      expected = for e <- envelopes, unread_by?(e, reader), do: {e.number, e.noticed_as}

      read =
        Scope.resident(c.id, fn -> MemoryStore.house_letters_unread(c.id, reader) end)

      assert Enum.map(read, &{&1.number, &1.noticed_as}) == expected, inspect(reader)
      assert expected != [], "#{inspect(reader)} has nothing unread to tell the rules apart"
      assert Enum.all?(read, &(&1.text == "words #{&1.number}"))
    end
  end

  test "every key's waiting answers are the waiting rule over her envelopes, as envelopes", c do
    mailbox(c, 600)
    envelopes = Kumbukumbu.envelopes(c.id)

    for key <- ["k1", "k2", "k9"] do
      expected = Enum.filter(envelopes, &waiting?(&1, key))
      assert Kumbukumbu.waiting_answers(c.id, key) == expected
      if key != "k9", do: assert(expected != [])

      waiting =
        Scope.resident(c.id, fn -> LetterEnvelopes.waiting(c.id, key, @kinds, Repo) end)

      refute Enum.any?(waiting, &Map.has_key?(&1, :text))
    end
  end

  test "a letter by number carries the notice its envelope does", c do
    mailbox(c, 200)

    for e <- Kumbukumbu.envelopes(c.id) do
      assert %{number: n, noticed_as: noticed} = Kumbukumbu.letter(c.id, e.number)
      assert {n, noticed} == {e.number, e.noticed_as}
    end

    assert Kumbukumbu.letter(c.id, 999) == nil
  end
end
