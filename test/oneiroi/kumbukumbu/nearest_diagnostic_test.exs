defmodule Oneiroi.Kumbukumbu.NearestDiagnosticTest do
  @moduledoc """
  Why a nearest read is slow, answered without guessing (apsu#84,
  apsu#85): each statement of recall's transcript read names the path it
  took on the span row, the read plans every statement for its own
  values, and the operator's diagnostic explains the read's statements
  with her own latest vector and returns their plans and the facts they
  depend on, never a vector, a parameter or a row's content.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.{Config, Fixtures, Kumbukumbu, Repo, Scope}
  alias Oneiroi.Kumbukumbu.ConversationStore.{Message, Session}
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Kumbukumbu.RetrievalStore.Passage

  @width 1536
  # Every component of every vector seeded here carries this mark, so a
  # vector written out anywhere in the answer is found by it.
  @mark 0.0123456789

  setup do
    witness = Fixtures.account!()
    row = Fixtures.resident!(witness)
    {:ok, id: row.id, witness: witness.id, model: Config.fetch!(:kumbukumbu, :embedding_model)}
  end

  defp vector(angle),
    do: [:math.cos(angle), :math.sin(angle)] ++ List.duplicate(@mark, @width - 2)

  defp seed(c) do
    t0 = ~U[2026-01-01 00:00:00.000000Z]

    Scope.resident(c.id, fn ->
      Repo.insert_all(Session, [
        %{
          resident_id: c.id,
          key: "diag-session",
          account_id: c.witness,
          kind: "main",
          private: false,
          opened_at: t0
        }
      ])

      messages =
        for n <- 1..6 do
          %{
            resident_id: c.id,
            session_key: "diag-session",
            sent_at: DateTime.add(t0, n, :second),
            hash: "diag-hash-#{n}",
            account_id: c.witness,
            turn_ref: "diag-turn-#{div(n + 1, 2)}",
            sequence: n,
            position: 0,
            role: if(rem(n, 2) == 1, do: "user", else: "assistant"),
            content: "diag-content-words",
            sealed: false
          }
        end

      Repo.insert_all(Message, messages)

      Repo.insert_all(
        Passage,
        for {m, n} <- Enum.with_index(messages), part <- 0..1 do
          %{
            resident_id: c.id,
            session_key: m.session_key,
            sent_at: m.sent_at,
            hash: m.hash,
            part: part,
            turn_ref: m.turn_ref,
            role: m.role,
            text: "diag-passage-text-#{n}-#{part}",
            model: c.model,
            paragraph: true,
            embedding: Pgvector.new(vector(0.1 * n + 0.01 * part)),
            at: m.sent_at
          }
        end
      )
    end)
  end

  # The statement path each of the read's statements carried on the
  # process's log metadata when its telemetry arrived.
  defp paths(fun) do
    me = self()
    ref = make_ref()

    :telemetry.attach(
      {__MODULE__, ref},
      [:oneiroi, :apsu, :repo, :query],
      fn _e, _m, _meta, _ ->
        if self() == me, do: send(me, {:path, ref, Logger.metadata()[:statement_path]})
      end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach({__MODULE__, ref})
    end

    collect(ref, [])
  end

  defp collect(ref, acc) do
    receive do
      {:path, ^ref, path} -> collect(ref, [path | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  test "each statement of the read carries the path it took, and the metadata is put back (apsu#84)",
       c do
    seed(c)
    query = Pgvector.new(vector(0.0))

    for {approximate, path} <- [{false, "exact"}, {true, "approximate"}] do
      seen = paths(fn -> CommonRecall.passage_page(c.id, query, 3, nil, approximate) end)
      tagged = Enum.filter(seen, &(&1 == path))
      # The candidates and the doors.
      assert length(tagged) >= 2
      assert Enum.all?(seen, &(&1 in [nil, path]))
      assert Logger.metadata()[:statement_path] == nil
    end
  end

  test "the read plans its statements for their own values, and puts the setting back (kumbukumbu#248)",
       c do
    Scope.resident(c.id, fn ->
      %{rows: [[before]]} = Repo.query!("SELECT current_setting('plan_cache_mode')")

      inside =
        RetrievalStore.passage_bounded(1_000, false, 10, fn ->
          %{rows: [[mode]]} = Repo.query!("SELECT current_setting('plan_cache_mode')")
          mode
        end)

      assert inside == "force_custom_plan"
      assert %{rows: [[^before]]} = Repo.query!("SELECT current_setting('plan_cache_mode')")
    end)
  end

  test "the diagnostic explains the read's statements with her latest vector and returns plans and facts alone (apsu#85)",
       c do
    seed(c)

    assert {:ok, report} = Kumbukumbu.nearest_diagnostic(c.id, "passage")

    assert report.kind == "passage"
    assert report.path in ["approximate", "exact"]
    assert report.passages == 12
    assert report.fetch > 0
    assert %{name: "kumbukumbu_passage", heap_bytes: heap} = report.table
    assert is_integer(heap)
    assert %{name: "kumbukumbu_passage_paragraph_hnsw"} = report.index
    assert report.settings["plan_cache_mode"] == "force_custom_plan"

    %{candidates: first, candidates_generic: generic, doors: doors} = report.plans
    assert %{"Execution Time" => ms, "plan" => %{"Node Type" => _, "plans" => [_ | _]}} = first
    assert is_number(ms)
    assert %{"plan" => %{"Node Type" => _}} = generic
    refute Map.has_key?(generic, "Execution Time")
    assert %{"plan" => %{"Node Type" => _}} = doors
    assert report.plans.candidates_read > 0

    # Every node keeps its allowlisted keys alone: no filter, sort key,
    # order or condition, where a custom plan writes its values out.
    encoded = Jason.encode!(report)

    for word <- [
          "Filter",
          "Order By",
          "Sort Key",
          "Index Cond",
          "Recheck Cond",
          "Hash Cond",
          "Output"
        ] do
      refute encoded =~ "\"#{word}\"", word
    end

    # No vector, parameter, text, key or id of hers.
    refute encoded =~ "0.01234"
    refute encoded =~ "diag-"
    refute encoded =~ c.id
    refute encoded =~ c.model
  end

  test "a resident with no passage has no plans, and another kind is refused", c do
    assert {:ok, %{plans: plans, passages: 0}} = Kumbukumbu.nearest_diagnostic(c.id, "passage")
    assert plans == %{}

    assert {:error, %{kind: :kumbukumbu_diagnostic_kind_unknown}} =
             Kumbukumbu.nearest_diagnostic(c.id, "record")
  end
end
