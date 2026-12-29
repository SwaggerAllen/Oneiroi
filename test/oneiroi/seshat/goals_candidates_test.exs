defmodule Oneiroi.Seshat.GoalsCandidatesTest do
  @moduledoc """
  Quoted candidates (kumbukumbu/memory#5, task #64 review items C.8 and
  C.9): a quote is checked against his own captured message in the turn it
  cites, and is a whole sentence of it. The open turn, a work run's prompt
  and a fragment are each refused; invented residents only.
  """
  use Oneiroi.DataCase, async: true
  alias Oneiroi.{Actor, AgathosDaimon, Fixtures, Kumbukumbu, SimaQian}
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.Seshat.Library.Nouns

  setup do
    a = Fixtures.account!()
    w = Actor.new(:witness, a.id)
    r = Fixtures.resident!(a)
    her = Actor.new(:resident, r.id, "fake/model")
    {:ok, key} = Kumbukumbu.main_session(r.id, a.id, w)
    {:ok, dir} = SimaQian.repository_dir(r.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, id: r.id, account: a.id, w: w, her: her, key: key}
  end

  defp said!(c, key, ref, messages) do
    :ok = Kumbukumbu.tag_domain(c.id, key, ref, nil, nil, c.w)
    at = Clock.now()
    messages = Enum.map(messages, &Map.put(&1, :sent_at, at))
    :ok = Kumbukumbu.capture(c.id, key, ref, at, messages, c.her)
    "transcript/#{key}/#{ref}"
  end

  defp his_turn!(c, ref, words),
    do:
      said!(c, c.key, ref, [
        %{role: :user, content: words, actor: c.w},
        %{role: :assistant, content: "Heard.", actor: c.her}
      ])

  defp quote(c, source, quote) do
    Nouns.write(
      c.id,
      %{
        "op" => "create",
        "text" => "A goal",
        "kind" => "goal",
        "source" => source,
        "quote" => quote
      },
      c.her
    )
  end

  defp refused(c, source, q) do
    before = NounBook.load(c.id)
    assert {:error, why} = quote(c, source, q)
    assert before == NounBook.load(c.id)
    inspect(why)
  end

  test "the open turn: no quote is recorded until its words are captured", c do
    ref = Kumbukumbu.turn_ref()
    :ok = Kumbukumbu.start_turn(c.id, c.key, ref, c.w)
    assert Kumbukumbu.turn_open?(c.id, c.key, ref)
    source = "transcript/#{c.key}/#{ref}"

    assert refused(c, source, "Anything at all I never said.") =~ "not captured yet"

    # Once captured, the same turn's own words go through.
    said!(c, c.key, ref, [%{role: :user, content: "I want to learn the cello.", actor: c.w}])
    assert {:ok, _} = quote(c, source, "I want to learn the cello.")
  end

  test "a platform-written prompt in the user role is not his message", c do
    source =
      said!(c, c.key, "prompt", [
        %{role: :user, content: "Finish the insurance claim this week.", actor: Actor.platform()},
        %{role: :assistant, content: "On it.", actor: c.her}
      ])

    assert refused(c, source, "Finish the insurance claim this week.") =~ "his own message"
  end

  test "a work run's prompt answering a wake, captured as the witness's role by an adapter, is not his",
       c do
    me = Actor.new(:resident, c.id)

    {:ok, _token} =
      AgathosDaimon.register_adapter(c.id, "coder-codex", "brain", c.w)

    coder = Fixtures.legacy_adapter!(c.id, "coder-codex", "codex", c.account, me)
    step = %{"household" => c.account, "task" => 123, "act" => "123.8"}

    {:ok, %{number: n}} =
      Kumbukumbu.send_letter(
        c.id,
        c.key,
        %{to: "coder", step: step, to_session: coder, text: "Build the lamp page."},
        me
      )

    {:ok, %{nonce: nonce}} = Kumbukumbu.continuation(c.id, coder, n)
    wake_ref = Kumbukumbu.turn_ref()

    {:ok, %{speaker: :platform}} =
      Kumbukumbu.start_turn(c.id, coder, wake_ref, me, %{wake_nonce: nonce})

    # An adapter captures its user messages as the witness's (no id).
    prompt = "I want the lamp page built by Friday."

    source =
      said!(c, coder, wake_ref, [
        %{role: :user, content: prompt, actor: Actor.new(:witness)},
        %{role: :assistant, content: "Building.", actor: me}
      ])

    assert refused(c, source, prompt) =~ "his own message"

    # His own turn in the same conversation, the same shape, is his words
    # (other words, since a capture keeps one copy of the same message).
    own_ref = Kumbukumbu.turn_ref()
    mine = "I want the lamp page built by Saturday."
    {:ok, %{speaker: :witness}} = Kumbukumbu.start_turn(c.id, coder, own_ref, me, %{})

    own =
      said!(c, coder, own_ref, [
        %{role: :user, content: mine, actor: Actor.new(:witness)},
        %{role: :assistant, content: "Building it.", actor: me}
      ])

    assert {:ok, _} = quote(c, own, mine)
  end

  test "a fragment of his sentence is refused; his whole sentence is recorded", c do
    source = his_turn!(c, "denver", "Work is fine. I don't want to move to Denver! Maybe Lisbon.")

    assert refused(c, source, "move to Denver") =~ "whole sentence"
    assert refused(c, source, "I don't want to move") =~ "whole sentence"
    assert refused(c, source, "Work is fine. I don't") =~ "whole sentence"

    assert {:ok, _} = quote(c, source, "I don't want to move to Denver!")
    assert {:ok, _} = quote(c, source, "I don't want to move to Denver")
    assert {:ok, _} = quote(c, source, "Work is fine. I don't want to move to Denver!")
    assert {:ok, _} = quote(c, source, "Maybe Lisbon.")
  end

  test "a sentence that opens a line or a list item is whole", c do
    source = his_turn!(c, "list", "Things for spring:\n- Learn to sail\n- Keep Sundays free")

    assert {:ok, _} = quote(c, source, "Learn to sail")
    assert {:ok, _} = quote(c, source, "Keep Sundays free")
    assert refused(c, source, "Sundays free") =~ "whole sentence"
  end
end
