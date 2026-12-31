defmodule OneiroiWeb.LearningShapesTest do
  @moduledoc """
  The learning record's and the cutover record's witness routes answer
  in their published shapes (kumbukumbu/edges#4; client#57 example 24):
  each response the routes give is read through the route as the
  witness and held to its named schema, which declares every field the
  route sends and no other. The resident's read of the same turn is the
  check that each answer is the one named: what the witness does not get
  is withheld, not missing.
  """
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.ConversationStore.ContextInjection
  alias Oneiroi.Kumbukumbu.ConversationStore.ContextRecord
  alias Oneiroi.Kumbukumbu.RetrievalStore.EdgeTables
  alias Oneiroi.Kumbukumbu.RetrievalStore.LearnedEdge
  alias Oneiroi.Kumbukumbu.RetrievalStore.TurnLearning
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Store.JournalEntry

  @day "2020-02-01"
  # A record the witness cannot read: in a domain of hers he is not in.
  @hidden "journal/#{@day}/2"

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    witness = Actor.new(:witness, account.id)
    brain = Actor.new(:resident, resident.id, "fake/model")
    {:ok, key} = Kumbukumbu.main_session(resident.id, account.id, witness)
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        resident.id,
        key,
        "anchor",
        at,
        [%{role: :user, content: "a moment", sent_at: at, actor: witness}],
        brain
      )

    for n <- 1..2 do
      {:ok, ^n} =
        Kumbukumbu.add_bookmark(
          resident.id,
          %{session_key: key, anchor_ref: "anchor", line: "memory #{n}", summary: "memory #{n}"},
          brain
        )
    end

    Scope.resident(resident.id, fn ->
      Repo.insert!(%JournalEntry{
        resident_id: resident.id,
        day: @day,
        number: 2,
        kind: "note",
        at: at,
        text: "hidden",
        labels: [%{"person" => "owner", "domain" => "narrow"}]
      })
    end)

    {:ok,
     conn: login(account), id: resident.id, account: account.id, key: key, brain: brain, at: at}
  end

  # A turn her conversation holds.
  defp spoken(c, turn) do
    at = Clock.now()
    message = %{role: :assistant, content: "turn #{turn}", sent_at: at, actor: c.brain}
    :ok = Kumbukumbu.capture(c.id, c.key, turn, at, [message], c.brain)
  end

  defp use(target, stage, via), do: %{target: target, stage: stage, via: via}

  defp recorded(c, turn, uses, opts \\ []),
    do: :ok = Kumbukumbu.record_retrieval(c.id, c.key, turn, uses, c.brain, opts)

  defp listed(c, turn, targets, refused \\ []),
    do:
      recorded(c, turn, Enum.map(targets, &use(&1, "used", "feedback")),
        feedback: %{reading: "list", used: targets, refused: refused},
        feedback_record: %{
          # As the pins section records them: each pin by its number.
          present: [%{section: "pins", citations: ["bookmark/1"], records: [1]}],
          outputs: [%{kind: "reply", ref: turn}]
        }
      )

  # The turn's learning row, as the refold writes it (kumbukumbu#162).
  defp learned(c, turn, changes) do
    Scope.platform(fn ->
      Repo.insert!(%TurnLearning{
        resident_id: c.id,
        turn_ref: turn,
        session_key: c.key,
        identity: "transcript/#{c.key}/#{turn}",
        reading: "list",
        provenance: "live",
        list_used: ["bookmark/1"],
        returned: %{"bookmark/1" => "reached"},
        paths: %{
          "bookmark/1" => [
            [
              %{
                "from" => "bookmark/2",
                "to" => "bookmark/1",
                "type" => "memory",
                "label" => "learned"
              }
            ]
          ]
        },
        changes: changes,
        duplicates: 2,
        at: c.at
      })
    end)
  end

  # The turn's retrieval run, recorded inline on its index section.
  defp ran(c, turn, candidates) do
    Scope.platform(fn ->
      Repo.insert!(%ContextInjection{
        resident_id: c.id,
        turn_ref: turn,
        position: 0,
        account_id: c.account,
        session_key: c.key,
        label: "index",
        tokens: 0,
        chars: 0,
        digest: ContextRecord.hash(""),
        retrieval_run: %{query_count: 1, candidates: candidates, placed: [], paragraphs: []},
        at: c.at
      })
    end)
  end

  defp read(c, turn), do: c.conn |> get(route(c, turn)) |> json_response(200)
  defp route(c, turn), do: "/v1/residents/#{c.id}/retrieval/turns/#{turn}"

  defp shaped(body, name),
    do: OpenApiSpex.TestAssertions.assert_schema(body, name, OneiroiWeb.ApiSpec.spec())

  defp hers(c, turn), do: Kumbukumbu.turn_learning({:resident, c.id}, c.id, turn)

  test "a list turn's record with a weight change, its refusals, feedback record and run", c do
    listed(c, "list", ["bookmark/1"], [%{name: "bookmark/99", reason: "no such bookmark"}])

    learned(c, "list", [
      %{"from" => 1, "to" => 2, "step" => "co-use", "before" => 0.2, "after" => 0.3}
    ])

    ran(c, "list", [%{"target" => "bookmark/1"}])
    body = read(c, "list")

    assert %{
             "reading" => "list",
             "provenance" => "live",
             "feedback_given" => true,
             "duplicates" => 2,
             "refused" => [%{"name" => "bookmark/99", "reason" => "no such bookmark"}],
             "changes" => [%{"from" => 1, "to" => 2, "before" => 0.2, "after" => 0.3}],
             "present" => [%{"section" => "pins"}],
             "outputs" => [%{"kind" => "reply", "ref" => "list"}],
             "returned_records" => [],
             "retrieval_run" => %{"query_count" => 1}
           } = body

    shaped(body, "TurnLearning")
  end

  # What was present, as the brain records it (kumbukumbu/edges#4): the
  # pins and the promises name their records by number, state by its key.
  test "a turn run through the brain: its present records, refusals and outputs as written", c do
    witness = Actor.new(:witness, c.account)
    :ok = Oneiroi.Gaia.store_key(c.account, "sk-or-test", witness)
    on_exit(fn -> Fake.clear(for: c.id) end)
    :ok = Kumbukumbu.pin_bookmark(c.id, 1, c.brain)
    {:ok, 1} = Oneiroi.Ethos.make_commitment(c.id, "witness", "I will water the garden.", c.brain)
    :ok = AgathosDaimon.set_state_line(c.id, "where", "the garden", c.brain)
    {:ok, %{slug: slug}} = AgathosDaimon.fetch(c.id)

    Fake.script(
      fn _request ->
        {:calls,
         [%{name: "memory", arguments: %{action: "feedback", used: ["#{slug}:bookmark/1", 99]}}],
         "A reply."}
      end,
      for: c.id
    )

    assert {:ok, %{turn_ref: ref}} = Oneiroi.Brain.turn(c.id, c.key, "Hello", witness)
    body = read(c, ref)

    assert %{"reading" => "list", "present" => present, "refused" => [%{"name" => "99"}]} = body
    assert %{"records" => [1]} = Enum.find(present, &(&1["section"] == "pins"))
    assert %{"records" => [1]} = Enum.find(present, &(&1["section"] == "promised"))
    assert %{"records" => ["where"]} = Enum.find(present, &(&1["section"] == "state"))
    assert [%{"kind" => "reply", "ref" => ^ref} | _] = body["outputs"]
    shaped(body, "TurnLearning")
  end

  test "a record holding only a settlement failure", c do
    ref = "failed"
    spoken(c, ref)

    opts = [
      feedback: %{reading: "list", used: ["bookmark/1"], refused: []},
      feedback_record: %{present: [], outputs: [%{kind: "reply", ref: ref}]}
    ]

    assert {:error, _} =
             Kumbukumbu.Conversations.record_retrieval(
               c.id,
               c.key,
               ref,
               [use("bookmark/1", "used", "feedback")],
               c.brain,
               opts,
               fn _command -> {:error, :forced_failure} end
             )

    body = read(c, ref)

    assert %{"facts" => [], "settlement_failure" => %{"reason" => reason, "resolved_at" => nil}} =
             body

    assert reason =~ "could not be settled"
    refute Map.has_key?(body, "reading")
    shaped(body, "TurnLearning")
  end

  test "a facts-only answer, with its run", c do
    recorded(c, "facts", [use("bookmark/1", "returned", "index")])
    ran(c, "facts", [%{"target" => "bookmark/1"}])
    body = read(c, "facts")

    assert %{"facts" => [%{"target" => "bookmark/1", "stage" => "returned"}]} = body
    assert %{"retrieval_run" => %{"query_count" => 1}} = body
    refute Map.has_key?(body, "reading")
    shaped(body, "TurnLearning")
  end

  test "a reduced answer with its run: a record withheld whole never falls back to its facts",
       c do
    listed(c, "reduced", ["bookmark/1"])

    learned(c, "reduced", [
      %{"from" => @hidden, "to" => 1, "step" => "co-use", "before" => nil, "after" => 0.1}
    ])

    ran(c, "reduced", [%{"target" => "bookmark/1"}])

    # Hers whole; his the turn's ref, no fact and the run.
    assert {:ok, %{reading: "list", facts: [_ | _]}} = hers(c, "reduced")
    body = read(c, "reduced")
    assert %{"turn_ref" => "reduced", "facts" => [], "retrieval_run" => %{}} = body
    assert body |> Map.keys() |> Enum.sort() == ["facts", "retrieval_run", "turn_ref"]
    shaped(body, "TurnLearning")
  end

  test "an answer whose run is left out because a route in it is unreadable", c do
    recorded(c, "hidden-run", [use("bookmark/1", "returned", "index")])
    ran(c, "hidden-run", [%{"target" => "bookmark/1"}, %{"target" => @hidden}])

    assert {:ok, %{retrieval_run: %{}}} = hers(c, "hidden-run")
    body = read(c, "hidden-run")
    assert %{"facts" => [%{"target" => "bookmark/1"}]} = body
    refute Map.has_key?(body, "retrieval_run")
    shaped(body, "TurnLearning")
  end

  test "the cutover record, with a weight not reconstructed", c do
    old = EdgeTables.of(EdgeTables.read_generation()).edge

    Scope.platform(fn ->
      Repo.insert_all({old, LearnedEdge}, [
        %{resident_id: c.id, from_number: 1, to_number: 2, w: 0.31, touched_at: c.at}
      ])
    end)

    learned(c, "folded", [])
    body = c.conn |> get("/v1/residents/#{c.id}/retrieval/cutover") |> json_response(200)

    assert %{
             "turns" => 1,
             "set_aside" => 1,
             "not_reconstructed" => [%{"from" => 1, "to" => 2, "w" => 0.31}]
           } = body

    shaped(body, "CutoverRecord")
  end
end
