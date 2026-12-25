defmodule Oneiroi.Brain.ReachToolCoverageTest do
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Toolkit.ReachCapture
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    id = resident.id
    slug = resident.slug
    witness_actor = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", witness_actor)
    {:ok, key} = Kumbukumbu.main_session(id, witness.id, witness_actor)
    on_exit(fn -> Fake.clear(for: id) end)
    Fake.reply("I hear you.", for: id)

    {:ok, %{turn_ref: ref}} =
      Oneiroi.Brain.turn(id, key, "Uncommon heron at the weir.", witness_actor)

    {:ok, 1} =
      Kumbukumbu.add_bookmark(
        id,
        %{session_key: key, anchor_ref: ref, line: "Heron at the weir", summary: "Patient bird."},
        brain
      )

    {:ok, _} =
      Seshat.write(
        id,
        "writing/weir.md",
        "# The weir\n\nUncommon heron. Related evidence #{slug}:bookmark/1.",
        brain
      )

    turn = %{resident_id: id, resident: brain, slug: slug, session_key: key, turn_ref: ref}
    {:ok, turn: turn, transcript: "transcript/#{key}/#{ref}"}
  end

  test "every named reach tool records the identities its structured answer brings", ctx do
    %{turn: %{session_key: key, slug: slug, turn_ref: ref} = turn, transcript: transcript} = ctx
    {expression, _header} = traversal(turn, transcript)

    examples = [
      {"bookmark_open", %{number: 1}, ["bookmark/1"]},
      {"bookmark_list", %{}, ["bookmark/1"]},
      {"transcript_search", %{q: "Uncommon heron", by: "phrase"}, [transcript]},
      {"transcript_read", %{session: key, message: ref}, [transcript]},
      {"library_search", %{q: "Uncommon heron"}, ["writing/weir"]},
      {"library_read", %{path: "writing/weir.md"}, ["writing/weir"]},
      {"library_cited_by", %{target: "#{slug}:bookmark/1"}, ["writing/weir", "bookmark/1"]},
      {"writing_get", %{slug: "weir"}, ["writing/weir"]},
      {"memory_traverse", %{expression: expression}, ["bookmark/1", transcript]}
    ]

    assert Enum.sort(Enum.map(examples, &elem(&1, 0))) == Enum.sort(ReachCapture.tools())

    assert ReachCapture.coverage() == Map.new(examples, fn {tool, _, _} -> {tool, true} end)

    for {tool, args, targets} <- examples do
      {answer, reach} = deliver(tool, args, turn)

      refute String.starts_with?(answer, "Not done"), "#{tool}: #{answer}"
      assert is_list(reach.manifest), "#{tool}: #{answer}"
      assert Enum.map(reach.manifest, & &1.target) == targets, "#{tool}: #{answer}"
      assert Enum.map(reach.records, & &1.target) == targets, "#{tool}: #{answer}"
      assert Enum.all?(reach.records, &(&1.resolves and is_binary(&1.kind)))
    end

    {answer, reach} = deliver("memory_traverse", %{expression: expression}, turn)
    {_expression, header} = traversal(turn, transcript)
    assert answer =~ header <> "\n"
    assert answer =~ "Uncommon heron at the weir."

    assert reach.manifest == [
             %{target: "bookmark/1", kind: "bookmark"},
             %{target: transcript, kind: "transcript"}
           ]

    assert Enum.map(reach.records, &Map.take(&1, [:target, :kind])) == reach.manifest
  end

  test "a page beginning in a traversal document carries no hidden record header", ctx do
    %{turn: turn, transcript: transcript} = ctx
    {expression, header} = traversal(turn, transcript)
    {answer, _reach} = deliver("memory_traverse", %{expression: expression}, turn)
    [run] = Regex.run(~r/ · run: (\d+) · /, answer, capture: :all_but_first)
    run = String.to_integer(run)
    [prefix, _body] = String.split(answer, header <> "\n", parts: 2)
    header_start = String.length(prefix)

    {heading_page, heading_evidence} =
      deliver("memory_traverse", %{run: run, from: header_start}, turn)

    assert heading_page =~ header
    assert heading_evidence.manifest == [%{target: transcript, kind: "transcript"}]

    assert Enum.map(heading_evidence.records, &Map.take(&1, [:target, :kind])) ==
             heading_evidence.manifest

    body_start = header_start + String.length(header <> "\n")
    {page, evidence} = deliver("memory_traverse", %{run: run, from: body_start}, turn)

    assert page =~ "Uncommon heron at the weir."
    refute page =~ header
    assert evidence.manifest == []
    assert evidence.records == []
  end

  defp traversal(turn, transcript) do
    citation = "#{turn.slug}:#{transcript}"
    {"([#{turn.slug}:bookmark/1, #{citation}])", "=== #{citation} ==="}
  end

  defp deliver(tool, args, turn) do
    ReachCapture.capture(tool, fn -> Tools.run(tool, Jason.encode!(args), turn) end)
  end
end
