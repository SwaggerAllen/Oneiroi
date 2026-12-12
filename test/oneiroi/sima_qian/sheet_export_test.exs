defmodule Oneiroi.SimaQian.SheetExportTest do
  @moduledoc """
  Her house's sign-up sheet travels with her (gaia#75, seshat#158, B17
  of house/strut:doc/shared/lily/design/signup-sheet-behavior.md@33bf38c):
  her export carries the sheet's stream as `sheet-house`, her kept words
  in it and another member's redacted; an import and a fork restore it
  as a record of her own that issues nothing; her coverage, the house's,
  travels in neither.
  """
  # Sync: reads and writes the event store across streams.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Sheet
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Export
  alias Oneiroi.SimaQian.Rebuild

  setup do
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    Clock.Fake.put(~U[2026-11-11 09:00:00.000000Z])
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "the founding version")

    resident = fn name ->
      slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
      {:ok, id} = AgathosDaimon.create(name, slug, witness.id, andrew)
      Fixtures.agreed!(id, witness.id)
      {:ok, _chat} = Kumbukumbu.main_session(id, witness.id, andrew)
      Clock.Fake.advance(1)
      %{id: id, name: name, actor: Actor.new(:resident, id)}
    end

    mira = resident.("Mira")
    jun = resident.("Jun")
    household = Gaia.household_of(andrew)
    dir = Path.join(System.tmp_dir!(), "sheet-export-#{System.unique_integer([:positive])}")

    on_exit(fn ->
      File.rm_rf!(dir)
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [mira, jun], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok, %{path: thread}} =
      Seshat.household_post(andrew, %{"title" => "Winter rota", "content" => "Who's on?"})

    # Each one's turn closes under a late reply, kept for her.
    for r <- [mira, jun] do
      {:ok, _} = Seshat.household_register(r.actor)
      Clock.Fake.advance(11 * 60)

      {:error, _} =
        Seshat.household_reply(r.actor, thread, %{"content" => "Kept words of #{r.name}."})
    end

    # Her coverage exists, the house's record of what reached her.
    {:ok, [_]} = Gaia.change_set_take(household, mira.id, "digest", "digest:suite", [], andrew)
    Clock.Fake.advance(600)

    {:ok, andrew: andrew, mira: mira, jun: jun, household: household, dir: dir, thread: thread}
  end

  defp fold(uuid),
    do: uuid |> Export.stream() |> Enum.reduce(%Sheet{}, &Sheet.apply(&2, &1.data))

  defp kept(%Sheet{} = s),
    do: for(t <- Map.values(s.turns), {_key, k} <- t.kept, do: {t.resident_id, k.content})

  test "her export carries the sheet with her kept words, another's redacted, and no coverage",
       ctx do
    assert {:ok, _} = Export.write(ctx.mira.id, ctx.dir)
    {:ok, lines} = Rebuild.read_lines(ctx.dir)

    sheet = Enum.filter(lines, &(&1["stream"] == "sheet-house"))
    assert sheet != []
    refute Enum.any?(lines, &String.starts_with?(&1["stream"] || "", "coverage"))

    kept =
      for l <- sheet,
          l["type"] == "Oneiroi.Gaia.Events.SheetWriteKept",
          do: {l["data"]["resident_id"], l["data"]["content"]}

    assert {"$self", "Kept words of Mira."} in kept
    assert {ctx.jun.id, nil} in kept
  end

  test "an import restores the sheet as her own record, kept words in it, issuing nothing",
       ctx do
    {:ok, _} = Export.write(ctx.mira.id, ctx.dir)
    {:ok, lines} = Rebuild.read_lines(ctx.dir)
    copy = Ecto.UUID.generate()
    house_before = fold("sheet-" <> ctx.household)

    assert :ok = Rebuild.append(copy, lines)

    restored = fold("sheet-" <> copy <> "-house")
    assert {copy, "Kept words of Mira."} in kept(restored)
    assert {ctx.jun.id, nil} in kept(restored)
    assert fold("sheet-" <> ctx.household) == house_before

    # The record is hers, by her id, and names the stream as the export did.
    assert ("sheet-" <> copy <> "-house") in Export.stream_uuids(copy)
    assert Export.name("sheet-" <> copy <> "-house", copy) == "sheet-house"
    refute Enum.any?(Export.stream_uuids(copy), &String.starts_with?(&1, "coverage"))
  end

  test "a fork carries the sheet as the copy's record and never the house's stream or her coverage",
       ctx do
    house_before = fold("sheet-" <> ctx.household)

    assert {:ok, %{copy_id: copy}} =
             SimaQian.succession_fork(ctx.mira.id, ctx.andrew, "succession:#{ctx.mira.id}:1")

    record = "sheet-" <> copy <> "-house"
    assert record in Export.stream_uuids(copy)
    assert {copy, "Kept words of Mira."} in kept(fold(record))
    assert fold("sheet-" <> ctx.household) == house_before
    refute Enum.any?(Export.stream_uuids(copy), &String.starts_with?(&1, "coverage"))
  end

  # The copy's rows as the database holds them, never through a fold.
  defp rows(uuid) do
    conn = Keyword.fetch!(EventStore.Config.lookup(Oneiroi.EventStore), :conn)

    Postgrex.query!(
      conn,
      """
      SELECT e.event_type, e.data::text FROM eventstore.streams st
      JOIN eventstore.stream_events se ON se.stream_id = st.stream_id AND se.original_stream_id = st.stream_id
      JOIN eventstore.events e ON e.event_id = se.event_id
      WHERE st.stream_uuid = $1
      """,
      [uuid]
    ).rows
  end

  test "the fork's copy holds another member's kept words nowhere, hers in place (seshat#158)",
       ctx do
    assert {:ok, %{copy_id: copy}} =
             SimaQian.succession_fork(ctx.mira.id, ctx.andrew, "succession:#{ctx.mira.id}:2")

    rows = rows("sheet-" <> copy <> "-house")
    kept = for [type, data] <- rows, type =~ "SheetWriteKept", do: data

    assert length(kept) == 2
    assert Enum.any?(kept, &(&1 =~ "Kept words of Mira."))
    refute Enum.any?(rows, fn [_type, data] -> data =~ "Kept words of Jun." end)

    # The house's own stream still holds both.
    house = rows("sheet-" <> ctx.household)
    assert Enum.any?(house, fn [_type, data] -> data =~ "Kept words of Jun." end)
  end
end
