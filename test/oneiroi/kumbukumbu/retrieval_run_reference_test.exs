defmodule Oneiroi.Kumbukumbu.RetrievalRunReferenceTest do
  @moduledoc """
  A turn's retrieval run is kept once, by reference (kumbukumbu#250): the
  event and the injection row carry its digest and its paragraphs'
  digests, never a paragraph's words or a record's excerpt; the body and
  the words are stored texts; inspection reads it back whole; a run
  recorded inline before still reads as it was.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Plugins.Index
  alias Oneiroi.Brain.Plugins.Recall
  alias Oneiroi.Brain.Toolkit.Uses
  alias Oneiroi.Brain.Turn.Assembly
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.ConversationStore.ContextInjection
  alias Oneiroi.Kumbukumbu.ConversationStore.ContextRecord
  alias Oneiroi.Kumbukumbu.ConversationStore.ContextTexts
  alias Oneiroi.Kumbukumbu.Events.ContextAssembled
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.ContextFiles

  @first "quietly unrelated opening words"
  @second "a different paragraph entirely"

  setup do
    witness = Fixtures.account!()
    row = Fixtures.resident!(witness)
    id = row.id
    actor = Actor.new(:resident, id, "fake/model")
    user = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", user)
    {:ok, key} = Kumbukumbu.main_session(id, witness.id, user)
    {:ok, dir} = SimaQian.repository_dir(id)
    on_exit(fn -> File.rm_rf!(dir) end)
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        id,
        key,
        "older",
        at,
        [%{role: :user, content: "alpha\n\nbeta", sent_at: at, actor: user}],
        actor
      )

    {:ok, _} = Kumbukumbu.refresh_passages(id, actor)
    {:ok, _} = Seshat.write(id, "wiki/test.md", "gamma\n\ndelta", actor)
    {:ok, _} = Seshat.classify(id, "wiki/test.md", nil, nil, "common", actor)

    turn = %{
      resident_id: id,
      slug: row.slug,
      resident: actor,
      session_key: "receiving",
      turn_ref: "now"
    }

    {:ok, row: row, turn: turn, key: key, actor: actor, id: id, witness: witness.id}
  end

  defp context_event(id, key) do
    {:ok, events} = Oneiroi.EventStore.read_stream_forward("conversation-#{id}-#{key}", 0, 50)
    Enum.find(events, &match?(%ContextAssembled{}, &1.data))
  end

  defp stored_run(id) do
    %{rows: [[run]]} =
      Scope.platform(fn ->
        Repo.query!(
          "SELECT retrieval_run FROM kumbukumbu_context_injection " <>
            "WHERE resident_id = $1::text::uuid AND turn_ref = 'now' AND label = 'index'",
          [id]
        )
      end)

    run
  end

  test "the event and the row carry the run by reference; inspection reads its words back", c do
    opening = Kumbukumbu.memory_query(c.id, "beta\n\ngamma", c.actor, paragraphs: true)
    [{"beta", b}, {"gamma", g}] = opening.queries
    index = Recall.assemble(c.turn, c.row.slug, "", %{queries: [{@first, b}, {@second, g}]}, [])
    assert [_turn, _doc] = index.common
    [section] = Index.sections(c.turn, %{index: index})
    injection = Assembly.record_injection(section, c.row.slug)
    facts = Uses.from_injections([injection | Index.near_misses(index, c.row.slug)])
    :ok = Kumbukumbu.record_context(c.id, c.key, "now", [injection], c.actor)
    :ok = Kumbukumbu.record_retrieval(c.id, c.key, "now", facts, c.actor)

    # The appended event: the run is a reference, no paragraph's words
    # and no record's excerpt anywhere in it.
    event = context_event(c.id, c.key)
    assert event.data.__struct__.__version__() == 4
    wire = Jason.encode!(event.data)

    for words <- [@first, @second, "beta", "gamma", "delta"],
        do: refute(wire =~ words, "the event carries #{inspect(words)}")

    [%{"retrieval_run" => reference}] =
      Jason.decode!(wire)["injections"] |> Enum.filter(&(&1["label"] == "index"))

    assert %{"digest" => digest, "texts" => [_, _] = paragraphs} = reference
    refute Map.has_key?(reference, "paragraphs")

    # The projection's row holds the same reference and nothing more.
    stored = stored_run(c.id)
    assert stored == reference
    refute Jason.encode!(stored) =~ @first

    # The stored body names each paragraph's words by digest alone.
    body =
      Scope.resident(c.id, fn ->
        ContextTexts.fetch(Repo, c.id, [digest])
      end)[digest]

    refute body =~ @first or body =~ @second
    assert body =~ ContextRecord.hash(@first)

    # The export names the body and both paragraphs' words (sima-qian#92).
    references = ContextFiles.references(event.data)
    assert digest in references
    assert Enum.all?(paragraphs, &(&1 in references))

    # Inspection resolves the words, for her and for her witness alike.
    assert {:ok, %{retrieval_run: run}} = Kumbukumbu.turn_learning({:resident, c.id}, c.id, "now")
    assert run["query_count"] == 2
    assert Enum.map(run["paragraphs"], & &1["text"]) == [@first, @second]

    assert Enum.map(run["paragraphs"], & &1["digest"]) ==
             Enum.map([@first, @second], &ContextRecord.hash/1)

    assert length(run["placed"]) == 2

    assert {:ok, %{retrieval_run: ^run}} =
             Kumbukumbu.turn_learning({:account, c.witness}, c.id, "now")
  end

  test "a run recorded inline before the reference still reads, words and all", c do
    run = %{
      query_count: 1,
      fallback: false,
      paragraphs: [%{paragraph: 1, text: "the old inline words", placed: 0}],
      candidates: [],
      placed: [],
      unplaced: [%{paragraph: 1, candidates: []}]
    }

    # A row its fold wrote before the reference: the run inline, as the
    # version 3 event carried it. No row is rewritten (kumbukumbu#250).
    Scope.platform(fn ->
      Repo.insert!(%ContextInjection{
        resident_id: c.id,
        turn_ref: "now",
        position: 0,
        account_id: c.id,
        session_key: c.key,
        label: "index",
        tokens: 0,
        chars: 0,
        digest: ContextRecord.hash(""),
        retrieval_run: run,
        at: Clock.now()
      })
    end)

    assert {:ok, %{retrieval_run: read}} =
             Kumbukumbu.turn_learning({:resident, c.id}, c.id, "now")

    assert [%{"text" => "the old inline words", "placed" => 0}] = read["paragraphs"]
    assert read["query_count"] == 1
  end

  test "a reference whose body is not stored reads as missing, never as words", c do
    reference = %{"digest" => String.duplicate("c", 64), "texts" => []}

    assert %{"status" => "missing", "digest" => _} =
             Scope.resident(c.id, fn ->
               ContextTexts.retrieval_run(Repo, c.id, reference)
             end)

    # A reference is kept as it is; an inline run becomes one.
    assert {^reference, empty} = ContextRecord.stored_run(reference)
    assert empty == %{}

    {made, texts} = ContextRecord.stored_run(%{query_count: 1, paragraphs: [%{text: "x"}]})
    assert ContextRecord.reference?(made)
    assert map_size(texts) == 2
    refute Map.has_key?(made, :paragraphs)
  end
end
