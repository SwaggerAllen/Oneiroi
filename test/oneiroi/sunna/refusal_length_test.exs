defmodule Oneiroi.Sunna.RefusalLengthTest do
  @moduledoc """
  A text left out and a text too long are two checks, each refused in its
  own words (sunna#130): the queue's free-text checks say a text's length
  and its bound when it is too long, and keep their words for one left
  out. The case that found it: an answer of more than 4,000 characters
  refused as if it gave no answer (12-30).
  """
  # Sync: a question's wake is enqueued by an eventual handler, which
  # outlives an async test's sandbox.
  use Oneiroi.DataCase, async: false
  use ExUnitProperties

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Rules

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)

    %{
      h: witness.id,
      andrew: Actor.new(:witness, witness.id),
      lily: Actor.new(:resident, lily.id),
      a_andrew: "witness:#{witness.id}",
      a_lily: "resident:#{lily.id}"
    }
  end

  defp x(n), do: String.duplicate("x", n)

  defp open(ctx, attrs \\ %{}) do
    case Service.open_project(ctx.h, %{slug: "q", name: "Q"}, ctx.andrew) do
      :ok -> :ok
      {:error, %{kind: :sunna_queue_project_exists}} -> :ok
    end

    Fixtures.queue_open_task(
      ctx.h,
      Map.merge(
        %{
          project: "q",
          slug: "t#{System.unique_integer([:positive])}",
          title: "Lengths",
          outcome: "refused in their own words",
          layers: [[%{name: "Draft", type: "draft", assignee: ctx.a_lily}]]
        },
        attrs
      ),
      ctx.andrew
    )
  end

  defp asked(ctx, answerer) do
    {:ok, n} = open(ctx)
    :ok = Service.take(ctx.h, n, "#{n}.1", ctx.lily)

    {:ok, q} =
      Service.add_question(
        ctx.h,
        n,
        %{asks: "#{n}.1", answerer: answerer, decision: "Which?", lean: "The first."},
        ctx.lily
      )

    {n, q}
  end

  defp named({:error, %{details: details}}), do: Keyword.get(details, :named)

  describe "the words of a text's two faults" do
    property "blank is blank, past the bound is its length, within it passes" do
      check all(
              max <- integer(1..5000),
              n <- integer(0..6000),
              pad <- member_of(["", " ", "\n"])
            ) do
        text = pad <> x(n)
        len = String.length(text)

        expected =
          cond do
            n == 0 -> :blank
            len > max -> {:long, len}
            true -> nil
          end

        assert Rules.words_fault(text, max) == expected
        assert expected == nil == Rules.words?(text, max)
      end
    end

    test "nil and what is not text are blank" do
      assert Rules.words_fault(nil, 10) == :blank
      assert Rules.words_fault(12, 10) == :blank
    end

    test "the length and the bound are written with thousands separated" do
      assert Rules.too_long_words("12.3/q1's answer", 4_312, 4_000) ==
               "12.3/q1's answer is 4,312 characters; at most 4,000: shorten it, or put the detail in a document and cite it"

      assert Rules.too_long_words("the pin", 65, 64, "give the commit") ==
               "the pin is 65 characters; at most 64: give the commit"

      assert Rules.too_long_words("a", 1_234_567, 999) =~ "1,234,567 characters; at most 999"
    end
  end

  describe "an answer (the case that found it)" do
    test "4,001 characters is refused saying its length and the bound, never as a missing answer",
         ctx do
      {n, q} = asked(ctx, ctx.a_andrew)
      refused = Service.answer_question(ctx.h, n, q, x(4_001), ctx.andrew)

      assert {:error,
              %{kind: :sunna_queue_question_refused, site: :sunna_queue_question_answer_long}} =
               refused

      assert named(refused) ==
               "#{q}'s answer is 4,001 characters; at most 4,000: shorten it, or put the detail in a document and cite it"

      refute named(refused) =~ "the decision, and the maintained documents"
    end

    test "a blank answer is refused as before", ctx do
      {n, q} = asked(ctx, ctx.a_andrew)
      refused = Service.answer_question(ctx.h, n, q, "  ", ctx.andrew)
      assert {:error, %{site: :sunna_queue_question_answer_required}} = refused

      assert named(refused) ==
               "#{q}'s answer: the decision, and the maintained documents it changes or that it changes none"
    end

    test "exactly 4,000 characters is answered", ctx do
      {n, q} = asked(ctx, ctx.a_andrew)
      assert :ok = Service.answer_question(ctx.h, n, q, x(4_000), ctx.andrew)
    end

    test "through the noun tool's facade the same", ctx do
      {n, q} = asked(ctx, ctx.a_andrew)

      assert {:error, %{site: :sunna_queue_question_answer_long}} =
               Sunna.queue_answer_question(ctx.h, n, q, x(4_312), ctx.andrew)
    end
  end

  describe "a question's other texts" do
    test "a decision and a lean too long say their length", ctx do
      {:ok, n} = open(ctx)
      :ok = Service.take(ctx.h, n, "#{n}.1", ctx.lily)
      base = %{asks: "#{n}.1", answerer: ctx.a_andrew, decision: "Which?", lean: "The first."}

      decision = Service.add_question(ctx.h, n, %{base | decision: x(4_001)}, ctx.lily)
      assert {:error, %{site: :sunna_queue_question_decision_long}} = decision
      assert named(decision) =~ "the decision is 4,001 characters; at most 4,000"

      lean = Service.add_question(ctx.h, n, %{base | lean: x(5_000)}, ctx.lily)
      assert {:error, %{site: :sunna_queue_question_lean_long}} = lean
      assert named(lean) =~ "the lean is 5,000 characters; at most 4,000"

      assert {:error, %{site: :sunna_queue_question_no_decision}} =
               Service.add_question(ctx.h, n, %{base | decision: " "}, ctx.lily)

      assert {:ok, _} = Service.add_question(ctx.h, n, %{base | decision: x(4_000)}, ctx.lily)
    end

    test "a withdrawal's note too long says its length; a blank one as before", ctx do
      {n, q} = asked(ctx, ctx.a_andrew)
      long = Service.withdraw_question(ctx.h, n, q, x(4_001), ctx.lily)
      assert {:error, %{site: :sunna_queue_question_withdraw_note_long}} = long
      assert named(long) =~ "#{q}'s withdrawal note is 4,001 characters; at most 4,000"

      assert {:error, %{site: :sunna_queue_question_withdraw_no_note}} =
               Service.withdraw_question(ctx.h, n, q, "", ctx.lily)
    end

    test "a routing note too long says its length; a blank one as before", ctx do
      {n, q} = asked(ctx, ctx.a_lily)
      long = Service.route_question(ctx.h, n, q, ctx.a_andrew, x(4_001), ctx.lily)
      assert {:error, %{site: :sunna_queue_question_route_note_long}} = long
      assert named(long) =~ "#{q}'s routing note is 4,001 characters; at most 4,000"

      assert {:error, %{site: :sunna_queue_question_route_no_note}} =
               Service.route_question(ctx.h, n, q, ctx.a_andrew, " ", ctx.lily)
    end
  end

  describe "the queue's other free-text checks" do
    test "a task's outcome too long is named with its length; left out, named so", ctx do
      long = open(ctx, %{outcome: x(4_001)})
      assert {:error, %{site: :sunna_queue_task_invalid}} = long
      assert named(long) =~ "the outcome is 4,001 characters; at most 4,000"

      blank = open(ctx, %{outcome: " "})
      assert {:error, %{site: :sunna_queue_task_invalid}} = blank
      assert named(blank) =~ "the outcome is required"

      assert {:ok, _} = open(ctx, %{outcome: x(4_000)})
    end

    test "a block's reason too long says its length; a blank one as before", ctx do
      {:ok, n} = open(ctx)
      :ok = Service.take(ctx.h, n, "#{n}.1", ctx.lily)
      long = Service.block(ctx.h, n, "#{n}.1", x(501), nil, ctx.lily)
      assert {:error, %{site: :sunna_queue_reason_long}} = long
      assert named(long) =~ "the reason is 501 characters; at most 500"

      assert {:error, %{site: :sunna_queue_reason_invalid}} =
               Service.block(ctx.h, n, "#{n}.1", " ", nil, ctx.lily)

      assert :ok = Service.block(ctx.h, n, "#{n}.1", x(500), nil, ctx.lily)
    end

    test "a task wait's reason too long says its length", ctx do
      {:ok, a} = open(ctx)
      {:ok, b} = open(ctx)
      long = Service.set_task_wait(ctx.h, b, a, x(501), ctx.andrew)
      assert {:error, %{site: :sunna_queue_wait_reason_long}} = long
      assert named(long) =~ "the wait's reason is 501 characters; at most 500"

      assert {:error, %{site: :sunna_queue_wait_reason_invalid}} =
               Service.set_task_wait(ctx.h, b, a, " ", ctx.andrew)
    end

    test "a board note too long says its length; one left out as before", ctx do
      long =
        Sunna.queue_action(
          ctx.h,
          "label_define",
          %{"name" => "lengthy", "meaning" => "Long", "note" => x(4_001)},
          ctx.andrew
        )

      assert {:error, %{site: :sunna_board_refused}} = long
      assert named(long) =~ "note for label_define is 4,001 characters; at most 4,000"

      blank =
        Sunna.queue_action(
          ctx.h,
          "label_define",
          %{"name" => "lengthy", "meaning" => "Long", "note" => " "},
          ctx.andrew
        )

      assert named(blank) == "Invalid note for label_define"
    end

    test "a mark's question too long says its length", ctx do
      {:ok, n} = open(ctx)

      long =
        Sunna.queue_action(ctx.h, "mark", %{"task" => n, "question" => x(4_001)}, ctx.andrew)

      assert {:error, %{site: :sunna_board_refused}} = long
      assert named(long) =~ "question for mark is 4,001 characters; at most 4,000"
    end
  end
end
