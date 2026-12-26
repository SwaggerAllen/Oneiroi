defmodule Oneiroi.Kumbukumbu.SealedFailureTest do
  @moduledoc """
  A sealed turn that fails stays sealed (kumbukumbu#258; task #250's
  acceptance examples 12 and 18): a letter between residents wakes her
  chat sealed, and the turn fails, with its calls kept, with none run,
  on a crash or with its records missing. A failed wake has no message
  to carry the seal, so its failure carries it, and her witness is told
  the turn is sealed with no calls, count or words; she opens it whole.
  An unsealed failed wake still opens to him.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna.Wakes.Routes

  import Ecto.Query, only: [from: 2]

  @sealed %{state: :sealed, message: "This turn is sealed."}

  setup do
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    lily = resident!(witness, "Lily")
    iris = resident!(witness, "Iris")
    configure(%{{:brain, :tool_rounds} => 3})

    on_exit(fn ->
      Fake.clear(for: iris.id)
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [lily, iris], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok, witness: witness, andrew: andrew, lily: lily, iris: iris}
  end

  defp resident!(witness, name) do
    slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
    actor = Actor.new(:witness, witness.id)
    {:ok, id} = AgathosDaimon.create(name, slug, witness.id, actor)
    Fixtures.agreed!(id, witness.id)
    {:ok, chat} = Kumbukumbu.main_session(id, witness.id, actor)
    %{id: id, name: name, actor: Actor.new(:resident, id), chat: chat}
  end

  defp his(ctx), do: {:account, ctx.witness.id}
  defp her(ctx), do: {:resident, ctx.iris.id}

  # Lily writes to Iris (sealed unless open); Iris's chat is woken by it
  # and answers by the script, one answer a request, across processes.
  defp wake_iris(ctx, script, opts \\ []) do
    Tools.run(
      "letter_send",
      Jason.encode!(%{
        to: "Iris",
        text: "The sealed question.",
        open: Keyword.get(opts, :open, false)
      }),
      %{
        resident_id: ctx.lily.id,
        session_key: ctx.lily.chat,
        turn_ref: "t-lily",
        resident: ctx.lily.actor
      }
    )

    {:ok, answers} = Agent.start_link(fn -> script end)

    Fake.script(fn _request -> answer(answers) end, for: ctx.iris.id)

    Routes.wake_for_letters(ctx.iris.id, Clock.now(), nil, Actor.new(:job, "t"))

    [%{turn_ref: ref}] =
      eventually(fn -> Kumbukumbu.failures(her(ctx)) end, &(length(&1) == 1))

    ref
  end

  defp answer(answers) do
    case Agent.get_and_update(answers, fn [a | rest] -> {a, rest} end) do
      {:raise, why} -> raise why
      answer -> answer
    end
  end

  @read_letter {:calls, [%{name: "letter", arguments: ~s({"action":"inbox"})}]}
  @fails {:error, {:transport, :closed}}

  defp sealed_to_him!(ctx, ref) do
    assert {:ok, list} = Brain.tool_calls(his(ctx), ctx.iris.id, ref)
    assert list == @sealed
    assert {:ok, call} = Brain.tool_call(his(ctx), ctx.iris.id, ref, 1)
    assert call == @sealed
  end

  test "a sealed letter wake that reads the letter, then fails: sealed to him, whole to her, dismissed or not",
       ctx do
    ref = wake_iris(ctx, [@read_letter, @fails])

    # No message of the failed wake carries the seal: its failure does.
    {:ok, _s, hers} = Kumbukumbu.transcript(her(ctx), ctx.iris.chat)
    refute Enum.any?(hers, &(&1.turn_ref == ref))

    sealed_to_him!(ctx, ref)

    assert {:ok, %{state: :open, record: :kept, calls: [%{tool: "letter"}]}} =
             Brain.tool_calls(her(ctx), ctx.iris.id, ref)

    assert {:ok, mine} = Brain.tool_call(her(ctx), ctx.iris.id, ref, 1)
    assert mine.result.text =~ "The sealed question."

    # A later failure of the same turn recorded without the seal (the
    # feedback settlement's) keeps it.
    :ok =
      Kumbukumbu.fail_capture(ctx.iris.id, ctx.iris.chat, ref, "later", ctx.iris.actor)

    sealed_to_him!(ctx, ref)

    # Dismissed, it stays sealed.
    :ok =
      Kumbukumbu.resolve_failure(
        ctx.iris.id,
        ctx.iris.chat,
        ref,
        "marked_lost",
        "lost",
        ctx.andrew
      )

    assert [] = Kumbukumbu.failures(her(ctx))
    sealed_to_him!(ctx, ref)
    assert {:ok, %{state: :open}} = Brain.tool_calls(her(ctx), ctx.iris.id, ref)
  end

  test "a sealed wake that fails before any call says sealed to him, not that no calls ran",
       ctx do
    ref = wake_iris(ctx, [@fails])
    sealed_to_him!(ctx, ref)
    assert {:ok, %{state: :open, calls: []}} = Brain.tool_calls(her(ctx), ctx.iris.id, ref)
  end

  test "a sealed wake that crashes says sealed to him", ctx do
    ref = wake_iris(ctx, [{:raise, "the provider's client fell over"}])
    assert [%{reason: reason}] = Kumbukumbu.failures(her(ctx))
    assert reason =~ "fault"
    sealed_to_him!(ctx, ref)
  end

  test "a failed sealed wake whose records could not be kept says sealed to him, not missing",
       ctx do
    ref = wake_iris(ctx, [@read_letter, @fails])

    # The records lost and the turn marked as having none kept, as a
    # record that could not be kept leaves it.
    Oneiroi.Scope.resident(ctx.iris.id, fn ->
      Oneiroi.Repo.delete_all(
        from(c in Kumbukumbu.ConversationStore.ToolCall,
          where: c.resident_id == ^ctx.iris.id and c.turn_ref == ^ref
        )
      )
    end)

    :ok = Kumbukumbu.tool_calls_missing(ctx.iris.id, ctx.iris.chat, ref)

    assert {:ok, %{state: :open, record: :missing}} =
             Brain.tool_calls(her(ctx), ctx.iris.id, ref)

    sealed_to_him!(ctx, ref)
  end

  test "an open letter's failed wake still opens to him", ctx do
    ref = wake_iris(ctx, [@read_letter, @fails], open: true)

    assert {:ok, %{state: :open, record: :kept, calls: [%{tool: "letter"}]}} =
             Brain.tool_calls(his(ctx), ctx.iris.id, ref)

    assert {:ok, %{state: :open}} = Brain.tool_call(his(ctx), ctx.iris.id, ref, 1)
  end
end
