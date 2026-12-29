defmodule OneiroiWeb.RetrievalPatternsRoutesTest do
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Bookmarks.Bookmarks
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Scope

  setup do
    Process.put(Oneiroi.Gaia.Door, "reach-test-#{System.unique_integer([:positive])}")
    operator = Fixtures.account!()
    assert Oneiroi.Gaia.operator?(operator.id)
    account = Fixtures.account!()
    stranger = Fixtures.account!()
    author = Fixtures.resident!(account)
    resident = Actor.new(:resident, author.id)
    witness = Actor.new(:witness, account.id)
    {:ok, main} = Kumbukumbu.main_session(author.id, account.id, witness)

    {:ok, private} =
      Kumbukumbu.open_session(author.id, "free_time", "brain", [account.id], resident,
        private: true
      )

    {:ok,
     id: author.id,
     slug: author.slug,
     witness: witness,
     resident: resident,
     main: main,
     private: private,
     viewer: account,
     operator: operator,
     stranger: stranger}
  end

  defp capture(ctx, key, ref, words) do
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        key,
        ref,
        at,
        [%{role: :assistant, content: words, sent_at: at, actor: ctx.resident}],
        ctx.resident
      )
  end

  defp record(target, kind) do
    %{target: target, kind: kind, version: "current", grain: nil, resolves: true}
  end

  defp reach(tool, records) do
    %{tool: tool, manifest: Enum.map(records, &Map.take(&1, [:target, :kind])), records: records}
  end

  defp store_reaches(ctx, key, ref, reaches, used, opts \\ []) do
    evidence = %{
      slug: ctx.slug,
      complete: true,
      carried: [],
      doors: [],
      considered: [],
      returned: [],
      seeds: [],
      served_kinds: ["bookmark"],
      graph: [],
      reaches: reaches,
      filing_numbers: Keyword.get(opts, :filing_numbers, [])
    }

    :ok = Kumbukumbu.record_context(ctx.id, key, ref, [], ctx.resident, reach_evidence: evidence)

    uses = Enum.map(used, &%{target: &1, stage: "used", via: "feedback"})

    :ok =
      Kumbukumbu.record_retrieval(ctx.id, key, ref, uses, ctx.resident,
        feedback: %{reading: "list", used: used, refused: []}
      )
  end

  defp reach_path(ctx, ref), do: "/v1/residents/#{ctx.id}/turns/#{ref}/reaches"
  defp counts_path(ctx), do: "/v1/residents/#{ctx.id}/retrieval-patterns"
  defp ops_path(ctx), do: "/v1/ops/residents/#{ctx.id}/retrieval-patterns"

  test "17, 19 and 20 omit private targets, preserve projected counts and keep filings apart",
       ctx do
    capture(
      ctx,
      ctx.private,
      "private-reach-anchor",
      "These private words must never be on the wire."
    )

    capture(ctx, ctx.main, "visible-anchor", "The public anchor.")

    {:ok, bookmark} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: ctx.main, anchor_ref: "visible-anchor", line: "Public bookmark"},
        ctx.resident
      )

    visible = "bookmark/#{bookmark}"
    hidden = "transcript/#{ctx.private}/private-reach-anchor"
    visible_cite = "#{ctx.slug}:#{visible}"

    store_reaches(
      ctx,
      ctx.main,
      "visible-anchor",
      [
        reach("bookmark_open", [record(visible, "bookmark")]),
        reach("transcript_read", [record(hidden, "transcript")])
      ],
      [visible, hidden],
      filing_numbers: [271]
    )

    store_reaches(
      ctx,
      ctx.private,
      "private-reach-anchor",
      [reach("bookmark_open", [record(visible, "bookmark")])],
      [visible]
    )

    edges_before = Scope.resident(ctx.id, fn -> RetrievalStore.edges_from([bookmark]) end)

    assert %{rows: rows, filing_numbers: [271], misses: 2} =
             Kumbukumbu.reach_record(ctx.id, "visible-anchor", {:resident, ctx.id}, fn _, _ ->
               true
             end)

    assert Enum.any?(rows, &(&1.citation == "#{ctx.slug}:#{hidden}"))

    resident_turn = %{resident_id: ctx.id, resident: ctx.resident, session_key: ctx.main}

    assert Bookmarks.call("memory_use", %{"turn" => "visible-anchor"}, resident_turn) =~
             "Separate not-found filing #271"

    assert Bookmarks.call("memory_use", %{"patterns" => true}, resident_turn) =~
             "At least 3 retrieval misses"

    first = ctx.viewer |> login() |> get(reach_path(ctx, "visible-anchor")) |> json_response(200)

    assert %{
             "record" => %{
               "rows" => [%{"citation" => ^visible_cite}],
               "misses" => 1,
               "markers" => [],
               "filing_numbers" => []
             }
           } = first

    refute Jason.encode!(first) =~ "private-reach-anchor"
    refute Jason.encode!(first) =~ "These private words"
    # As a whole number: a random slug (lily-271429) may hold the digits.
    refute Jason.encode!(first) =~ ~r/(?<![0-9])271(?![0-9])/

    assert first ==
             ctx.viewer |> login() |> get(reach_path(ctx, "visible-anchor")) |> json_response(200)

    assert %{"summary" => %{"misses" => 1}} =
             ctx.viewer |> login() |> get(counts_path(ctx)) |> json_response(200)

    assert edges_before == Scope.resident(ctx.id, fn -> RetrievalStore.edges_from([bookmark]) end)

    assert %{"record" => nil} =
             ctx.viewer
             |> login()
             |> get(reach_path(ctx, "private-reach-anchor"))
             |> json_response(200)

    assert %{"error" => _} =
             ctx.stranger
             |> login()
             |> get(reach_path(ctx, "visible-anchor"))
             |> json_response(404)
  end

  test "16 the operator gets closed counts for a resident, and cannot use the witness's turn endpoint",
       ctx do
    capture(ctx, ctx.main, "count-anchor", "A message that must stay out of counts.")

    {:ok, bookmark} =
      Kumbukumbu.add_bookmark(
        ctx.id,
        %{session_key: ctx.main, anchor_ref: "count-anchor", line: "A target"},
        ctx.resident
      )

    target = "bookmark/#{bookmark}"

    store_reaches(
      ctx,
      ctx.main,
      "count-anchor",
      [reach("bookmark_open", [record(target, "bookmark")])],
      [target],
      filing_numbers: [272]
    )

    assert %{"counts" => [count], "summary" => %{"misses" => 1}} =
             response = ctx.operator |> login() |> get(ops_path(ctx)) |> json_response(200)

    assert Map.keys(count) |> Enum.sort() ==
             Enum.sort(
               ~w(day conversation_kind class outcome target_kind via version unknown_reason connection_type hops flag count)
             )

    assert %{"class" => "unconnected", "outcome" => "used", "count" => 1} = count
    refute Jason.encode!(response) =~ "count-anchor"
    refute Jason.encode!(response) =~ target
    refute Jason.encode!(response) =~ "272"
    refute Jason.encode!(response) =~ "A message"

    assert %{"error" => _} = ctx.viewer |> login() |> get(ops_path(ctx)) |> json_response(403)

    assert %{"error" => _} =
             ctx.operator |> login() |> get(reach_path(ctx, "count-anchor")) |> json_response(404)
  end
end
