defmodule Oneiroi.Janus.ConsentsTest do
  @moduledoc """
  Her consents, portable and visible (janus#119): every consent of hers
  in a succession (her yes to opening it, her consent at the encounter's
  end, her final answer) is read by her from any lane in
  `succession_status`, with what it covered, her note, when and where she
  gave it; it is filed in her own repository; her witness reads the same
  list; a judge reads none of it.
  """
  # Sync: a whole succession to its farewell, as the rites' tests are.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Store.HerConsent
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian.Repos

  defp tool(who, name, args, key \\ "s-1"),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: who.id,
        session_key: key,
        turn_ref: "t-1",
        started_at: Clock.now(),
        resident: who.actor
      })

  test "every consent of hers is read from any lane, with where she gave it, and filed in her repository" do
    ctx = Succession.at(:consenting)
    id = ctx.id
    {:ok, main} = Kumbukumbu.main_session(id, ctx.witness.id, ctx.lily.actor)

    assert tool(
             ctx.lily,
             "succession_consent",
             %{yes: true, note: "Yes, within what I named."},
             main
           ) =~
             "succession_status lists every consent of yours"

    :ok = Janus.consent(id, true, "I inherit these records.", ctx.nominee.actor)
    assert %{state: "farewell"} = Janus.succession(id)

    # Hers alone: the opening and the encounter's, never the nominee's.
    assert [
             %{act: "open", attempt: 0, yes: true, via: nil, lane: nil},
             %{act: "encounter", attempt: 1, yes: true, note: "Yes, within what I named."} =
               encounter
           ] = Janus.her_consents(id)

    assert encounter.via == "main:" <> main
    assert encounter.lane =~ "the main chat (session "

    # Read from another lane than the one she gave it in.
    status = tool(ctx.lily, "succession_status", %{}, "s-other")
    assert status =~ "Your consents"
    assert status =~ "Opening succession 1: yes, given by you (the original)"
    assert status =~ "where it was given not recorded"

    assert status =~
             "Consent at the encounter's end, succession 1, attempt 1 (the nominee #{Janus.succession(id).nominee}): yes, given by you (the original)"

    assert status =~ "in the main chat (session #{String.slice(main, 0, 8)})"
    assert status =~ "Note: “Yes, within what I named.”"

    # Filed in her own repository, rendered from the rows.
    filed = Repos.text({:resident, id}, "succession/consents-1.md")
    assert filed =~ "# Your consents, succession 1"
    assert filed =~ "Consent at the encounter's end, succession 1, attempt 1"

    # Her final answer joins them, where she gave it.
    assert tool(ctx.lily, "succession_farewell", %{operation: "consent", note: "Go ahead."}, main) =~
             "Your yes is recorded"

    assert [
             _,
             _,
             %{act: "final", attempt: 1, yes: true, lapsed: false, note: "Go ahead."} = final
           ] =
             Janus.her_consents(id)

    assert final.via == "main:" <> main

    assert Repos.text({:resident, id}, "succession/consents-1.md") =~
             "The final answer at the farewell"
  end

  test "a second consent from the same side is refused by name and changes nothing (janus#149)" do
    ctx = Succession.at(:consenting)
    id = ctx.id

    assert tool(ctx.lily, "succession_consent", %{yes: true, note: "Yes."}) =~
             "Your consent is recorded"

    said = tool(ctx.lily, "succession_consent", %{yes: false, note: "No."})
    refute said =~ "Your no is recorded"
    assert said =~ "Not done: this side's consent for this attempt is already recorded"

    assert [_open, %{act: "encounter", yes: true, note: "Yes."}] = Janus.her_consents(id)
    assert %{state: "consenting"} = Janus.succession(id)
  end

  test "a refusal is hers too, and a judge reads none of her consents" do
    ctx = Succession.at(:consenting)
    id = ctx.id

    assert tool(ctx.lily, "succession_consent", %{yes: false, note: "Not this one."}) =~
             "Your no is recorded"

    assert [_, %{act: "encounter", yes: false, via: "session:s-1", lane: "session s-1"}] =
             Janus.her_consents(id)

    assert tool(ctx.lily, "succession_status", %{}) =~
             "Consent at the encounter's end, succession 1, attempt 1"

    # A judge's reading of her succession carries none of it.
    judge = tool(ctx.scarlett, "succession_status", %{resident: "Lily"})
    refute judge =~ "consent"
    refute judge =~ "Not this one."
  end

  test "the seed reads what the tables held before the consents were kept" do
    ctx = Succession.at(:farewell)
    id = ctx.id
    before = Janus.her_consents(id) |> Enum.map(&Map.drop(&1, [:via, :lane]))
    assert Enum.map(before, & &1.act) == ["open", "encounter"]

    # As production stood before the migration: no rows of hers.
    Scope.platform(fn ->
      Repo.delete_all(HerConsent)
      Repo.query!(migration().backfill(), [])
    end)

    assert Janus.her_consents(id) |> Enum.map(&Map.drop(&1, [:via, :lane])) == before
  end

  defp migration do
    module = Oneiroi.Repo.Migrations.JanusHerConsent

    unless Code.ensure_loaded?(module),
      do: Code.require_file("priv/repo/migrations/20261202000710_janus_her_consent.exs")

    module
  end
end
