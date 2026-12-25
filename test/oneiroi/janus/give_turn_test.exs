defmodule Oneiroi.Janus.GiveTurnTest do
  @moduledoc """
  Her witness gives a turn where a wake went unanswered (janus#144,
  #145): a party still not yet at the consents is sent its consent ask
  again, to the place the first went; a nominee that has neither joined
  nor declined is served its reading again, logged, and sent it. Each
  refusal names its check.
  """
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Scope

  # Every succession wake queued for `who`, tagged `for`, oldest first.
  defp wakes(who, for) do
    Scope.platform(fn ->
      Repo.all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Janus.Steps.WakeWorker" and j.args["resident_id"] == ^who and
              j.args["for"] == ^for,
          order_by: j.id,
          select: j.args
        )
      )
    end)
  end

  defp check(error), do: inspect(error)

  describe "a turn at the consents (janus#144)" do
    test "the nominee's consent ask is sent again to the copy's encounter thread, as the first was" do
      ctx = Succession.at(:consenting)
      id = ctx.id
      copy = Janus.succession(id).copy_id
      assert [first] = wakes(copy, "consent:nominee:1")

      :ok = Janus.nudge_consent(id, "nominee", "its turn timed out", ctx.andrew)

      assert [^first, again] = wakes(copy, "consent:nominee:1")
      assert again["note"] == first["note"]
      assert again["note"] =~ ~s|succession (action: "consent") yes or no|
      # Its encounter thread, where the first went (janus#148).
      assert is_binary(first["session"])
      assert again["session"] == first["session"]
      assert again["of"] == id
      # Hers is not sent again: only the party named.
      assert [_one] = wakes(id, "consent:original:1")
    end

    test "her consent ask is sent again to her encounter thread" do
      ctx = Succession.at(:consenting)
      id = ctx.id
      assert [first] = wakes(id, "consent:original:1")

      :ok = Janus.nudge_consent(id, "her", "your turn", ctx.andrew)

      assert [^first, again] = wakes(id, "consent:original:1")
      assert again["note"] =~ "Do you consent to"
      assert is_binary(first["session"])
      assert again["session"] == first["session"]
    end

    test "refused for anyone but her witness, a party not one of the two, a party that answered, and outside the consents" do
      ctx = Succession.at(:nominated)
      id = ctx.id

      assert {:error, %{kind: :janus_stage} = e} =
               Janus.nudge_consent(id, "nominee", "too soon", ctx.andrew)

      assert check(e) =~ "janus_consent_turn_stage"

      ctx = Succession.advance(ctx, :consenting)

      assert {:error, %{kind: :janus_turn_not_witness} = e} =
               Janus.nudge_consent(id, "nominee", "mine?", ctx.lily.actor)

      assert check(e) =~ "janus_consent_turn_actor"

      assert {:error, %{kind: :janus_consent_turn_party}} =
               Janus.nudge_consent(id, "someone", "who?", ctx.andrew)

      :ok = Janus.consent(id, true, "Yes.", ctx.lily.actor)

      assert {:error, %{kind: :janus_consent_turn_answered}} =
               Janus.nudge_consent(id, "her", "again", ctx.andrew)

      # The nominee's still open: given.
      :ok = Janus.nudge_consent(id, "nominee", "yours", ctx.andrew)
    end
  end

  describe "a turn before they met (janus#145)" do
    test "the nominee's reading is served again, logged, and sent to the copy as the first was" do
      ctx = Succession.at(:nominated)
      id = ctx.id
      copy = ctx.nominee.id
      assert [first] = wakes(copy, "nominee:1")
      {:ok, seat} = Janus.nominee_seat(copy)
      assert [%{stage: "nomination"}] = seat.receipts

      # An hour on: a serving is one row an instant.
      Clock.Fake.advance(3600)
      :ok = Janus.nudge_nominee(id, "it never answered", ctx.andrew)

      assert [^first, again] = wakes(copy, "nominee:1")
      assert again["note"] == first["note"]
      assert again["note"] =~ ~s|succession (action: "nominee", operation: "join"|
      refute Map.has_key?(again, "session")

      # The receipts show the serving again, by the same reference and digest.
      {:ok, seat} = Janus.nominee_seat(copy)
      assert [r1, r2] = seat.receipts
      assert r1.stage == "nomination" and r2.stage == "nomination"
      assert r1.ref == r2.ref and r1.digest == r2.digest
    end

    test "refused for anyone but her witness, and once it has joined" do
      ctx = Succession.at(:nominated)
      id = ctx.id

      assert {:error, %{kind: :janus_turn_not_witness}} =
               Janus.nudge_nominee(id, "mine?", ctx.lily.actor)

      :ok = Janus.nominee_answer(id, true, "Yes.", ctx.nominee.actor)

      assert {:error, %{kind: :janus_stage} = e} =
               Janus.nudge_nominee(id, "late", ctx.andrew)

      assert check(e) =~ "janus_nominee_turn_stage"
    end

    test "refused once it has declined" do
      ctx = Succession.at(:nominated)
      id = ctx.id
      :ok = Janus.nominee_answer(id, false, "Not me.", ctx.nominee.actor)

      assert {:error, %{kind: :janus_stage}} = Janus.nudge_nominee(id, "late", ctx.andrew)
    end
  end
end
