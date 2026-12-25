defmodule Oneiroi.Kumbukumbu.PlatformSenderTest do
  @moduledoc """
  A platform letter's sender says who answered (kumbukumbu#165): named
  as it is written by the kind it records, or as the platform; stored,
  never re-derived at read, and history kept. Examples 1 to 8 of #165
  here; example 9, the check-in's digest, is `OneiroiWeb.DigestRoutesTest`'s
  and `Oneiroi.Sunna.SchedulesTest`'s.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.MemoryStream.Commands, as: Commands
  alias Oneiroi.Kumbukumbu.MemoryStream.Router, as: MemoryRouter
  alias Oneiroi.Kvasir.Letters, as: Custody
  alias Oneiroi.Sunna.Work.Title

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    {:ok, chat} = Kumbukumbu.main_session(lily.id, witness.id, actor)
    {:ok, id: lily.id, h: witness.id, witness: witness, chat: chat}
  end

  defp run!(ctx, task, act) do
    {:ok, key} =
      Kumbukumbu.open_session(ctx.id, "work", "brain", [ctx.witness.id], Actor.platform(),
        label: "##{task} a task · #{act}",
        work: Title.session_work(%{task: task, act: act, household: ctx.h})
      )

    key
  end

  defp answer!(ctx, key, kind, number) do
    {:ok, %{number: n, from: from}} =
      Kumbukumbu.letter_to_session(
        ctx.id,
        key,
        "The reader, on #{kind} ##{number}: answered.",
        Actor.platform(),
        %{answer: %{kind: kind, number: number, path: nil}}
      )

    {n, from}
  end

  defp stored(ctx, n), do: Kumbukumbu.letter(ctx.id, n).from_name

  test "example 1: an oracle answer is from the oracle, and its wake note says the platform (the oracle)",
       ctx do
    {n, from} = answer!(ctx, ctx.chat, "oracle", 27)
    assert from == "the oracle"
    assert stored(ctx, n) == "the oracle"

    assert Kumbukumbu.letter_origin(Kumbukumbu.letter(ctx.id, n)) ==
             {"platform", "the platform (the oracle)"}
  end

  test "examples 2 and 3: research, external and digest answers are from their readers", ctx do
    run = run!(ctx, 38, "38.1")
    assert {_, "the research reader"} = answer!(ctx, run, "research", 12)
    assert {_, "the external reader"} = answer!(ctx, ctx.chat, "external", 3)
    assert {_, "the digest"} = answer!(ctx, ctx.chat, "digest", 5)
  end

  test "example 4: a late answer's notice is from the platform; the answer stays the research reader's",
       ctx do
    run = run!(ctx, 38, "38.1")
    {answer, "the research reader"} = answer!(ctx, run, "research", 12)

    {:ok, %{number: notice, from: from}} =
      Kumbukumbu.letter_to_session(
        ctx.id,
        ctx.chat,
        "Research #12's answer came after its run had ended.",
        Actor.platform(),
        %{notice_of: answer}
      )

    assert from == "the platform"
    assert stored(ctx, notice) == "the platform"
    assert stored(ctx, answer) == "the research reader"
  end

  test "example 5: custody's ask is from the platform, never the oracle", ctx do
    assert :ok = Custody.deliver(ctx.id, "Custody asks for access to your memory.")
    letter = ctx.id |> Kumbukumbu.letters() |> List.last()
    assert letter.text =~ "Custody asks"
    assert letter.from_name == "the platform"
    assert Kumbukumbu.letter_origin(letter) == {"platform", "the platform (the platform)"}
  end

  test "example 6: a refused reply returned quiet is from the platform", ctx do
    # sunna#185's return: the platform, the conversation it woke, quiet,
    # and no answer recorded.
    {:ok, %{number: n, from: from}} =
      Kumbukumbu.letter_to_session(
        ctx.id,
        ctx.chat,
        "Your answer to letter #4 could not be sent as its reply.",
        Actor.platform(),
        %{quiet: true}
      )

    assert from == "the platform"
    assert stored(ctx, n) == "the platform"
  end

  test "every other platform letter with no kind, or a kind not of the four, is from the platform",
       ctx do
    {:ok, %{from: plain}} =
      Kumbukumbu.letter_to_session(ctx.id, ctx.chat, "A task wakes.", Actor.platform())

    {:ok, %{from: odd}} =
      Kumbukumbu.letter_to_session(ctx.id, ctx.chat, "Odd.", Actor.platform(), %{
        answer: %{kind: "custody", number: 1}
      })

    {:ok, %{from: by_name}} =
      Kumbukumbu.send_letter(
        ctx.id,
        nil,
        %{to: "Oneiroi chat", text: "A wake."},
        Actor.platform()
      )

    assert [plain, odd, by_name] == ["the platform", "the platform", "the platform"]
  end

  test "example 7: letters written before keep the sender they were written with", ctx do
    # As the old rule wrote them: every platform letter from the oracle,
    # a research answer with its kind recorded included.
    old =
      for kind <- ["oracle", "research"] do
        {:ok, [%{number: n}]} =
          MemoryRouter.dispatch_sited(%Commands.SendHouseLetter{
            actor: Actor.platform(),
            at: Clock.now(),
            id: ctx.id,
            from: "the oracle",
            to: "Oneiroi chat",
            to_session: ctx.chat,
            text: "Written before.",
            answer: %{"kind" => kind, "number" => 1, "path" => nil}
          })

        n
      end

    for n <- old do
      letter = Kumbukumbu.letter(ctx.id, n)
      assert letter.from_name == "the oracle"
      assert Kumbukumbu.letter_origin(letter) == {"platform", "the platform (the oracle)"}
    end
  end

  test "example 8: a witness's, a work run's and a house-queue job's letters are named as before",
       ctx do
    run = run!(ctx, 38, "38.1")
    title = Kumbukumbu.conversation_name(ctx.id, run)

    {:ok, %{from: witness}} =
      Kumbukumbu.send_letter(
        ctx.id,
        nil,
        %{to: "Oneiroi chat", text: "From me."},
        Actor.new(:witness, ctx.h)
      )

    {:ok, %{from: from_run}} =
      Kumbukumbu.send_letter(
        ctx.id,
        run,
        %{to: "Oneiroi chat", text: "From the run."},
        Actor.new(:resident, ctx.id)
      )

    {:ok, %{from: queue}} =
      Kumbukumbu.send_letter(
        ctx.id,
        nil,
        %{to: "Oneiroi chat", text: "The answer to your question."},
        Actor.new(:job, "house_queue")
      )

    assert [witness, from_run, queue] == ["witness", title, "the house queue"]
  end

  test "the names stay apart from every sender name a read matches on", ctx do
    names =
      for kind <- ~w(oracle research external digest) do
        {_, from} = answer!(ctx, ctx.chat, kind, 1)
        from
      end

    {:ok, %{from: platform}} =
      Kumbukumbu.letter_to_session(ctx.id, ctx.chat, "Plain.", Actor.platform())

    names = [platform | names]
    assert length(Enum.uniq(names)) == 5

    reserved = [
      Kumbukumbu.household_sender(),
      Kumbukumbu.threads_sender(),
      "witness" | Kumbukumbu.letter_addresses(ctx.id)
    ]

    for name <- names, do: refute(name in reserved, name)

    # Each is the platform's to her: #76's origin reads them all so.
    for %{from_name: from} = letter <- Kumbukumbu.letters(ctx.id), from in names do
      assert {"platform", _} = Kumbukumbu.letter_origin(letter)
    end
  end
end
