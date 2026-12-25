defmodule Oneiroi.Seshat.HouseModelTest do
  @moduledoc """
  The house's read model's tables and schemas (seshat#162): a row of
  each table written and read back whole, and the frozen reads answering
  from rows alone. The events' folds, the write side and the import are
  built and tested on their own (task #162, C1 and C2).
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Store.HouseCommit
  alias Oneiroi.Seshat.Store.HouseFile
  alias Oneiroi.Seshat.Store.HousePost
  alias Oneiroi.Seshat.Store.HouseReactsRev
  alias Oneiroi.Seshat.Store.HouseSpace
  alias Oneiroi.Seshat.Store.HouseThread
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.Model

  @at ~U[2026-12-13 10:00:00.000000Z]
  @later ~U[2026-12-13 11:00:00.000000Z]

  setup do
    household = Ecto.UUID.generate()
    w = Workspace.house(household, [], nil, %{})
    {:ok, w: w, space: Model.space(w)}
  end

  defp put(row), do: Scope.platform(fn -> Repo.insert!(row) end)

  defp back(schema, clauses),
    do: Scope.platform(fn -> Repo.get_by!(schema, clauses) end)

  defp text(meta, body),
    do:
      "---\n" <> Enum.map_join(meta, "\n", fn {k, v} -> "#{k}: #{v}" end) <> "\n---\n\n#{body}\n"

  test "a row of each table round-trips whole", %{space: {kind, id}} do
    key = [space_kind: kind, space_id: id]
    alice = Ecto.UUID.generate()

    rows = [
      struct(HouseSpace, key ++ [head_sha: "abc1234", head_seq: 2, imported_at: @at]),
      struct(HouseCommit, key ++ [seq: 2, sha: "abc1234", at: @at, paths: ["CONTRACT.md"]]),
      struct(
        HouseThread,
        key ++
          [
            path: "threads/t",
            title: "T",
            by: "Alice",
            by_id: alice,
            posted_at: "2026-12-13T10:00:00Z",
            thread_kind: "house",
            replies: 1,
            last_reply_at: "2026-12-13T11:00:00Z",
            last_reply_number: 1,
            posters: [alice],
            sort_at: @later,
            seq: 2
          ]
      ),
      struct(
        HousePost,
        key ++
          [
            path: "threads/t/trunk.md",
            thread: "threads/t",
            number: 0,
            blob_sha: "b0",
            meta: %{"title" => "T"},
            text: "---\ntitle: T\n---\n\nhello\n",
            by: "Alice",
            by_id: alice,
            by_kind: "witness",
            at: @at,
            seq: 1
          ]
      ),
      struct(
        HouseFile,
        key ++
          [
            path: "CONTRACT.md",
            kind: "house",
            blob_sha: "b1",
            meta: %{},
            text: "# Contract\n",
            posted_at: @at,
            last_commit: "abc1234",
            seq: 2
          ]
      ),
      struct(HouseReactsRev, key ++ [thread: "threads/t", seq: 2, text: "- trunk 👍\n"])
    ]

    for row <- rows do
      put(row)
      %schema{} = row
      pk = for f <- schema.__schema__(:primary_key), do: {f, Map.fetch!(row, f)}
      read = back(schema, pk)
      assert Map.delete(read, :__meta__) == Map.delete(row, :__meta__)
    end
  end

  test "the reads answer from the rows", %{w: w, space: {kind, id}} do
    key = [space_kind: kind, space_id: id]
    alice = Ecto.UUID.generate()
    bob = Ecto.UUID.generate()
    sha = "0123456789abcdef0123456789abcdef01234567"

    refute Model.imported?(w)
    assert Model.head(w) == {:ok, nil}

    put(struct(HouseSpace, key ++ [head_sha: sha, head_seq: 3, imported_at: @at]))

    for {seq, s} <- [{1, "aaaaaaa1"}, {2, "aaaaaaa2"}, {3, sha}],
        do: put(struct(HouseCommit, key ++ [seq: seq, sha: s, at: @at]))

    trunk_meta = %{
      "title" => "T",
      "by" => "Alice",
      "by_id" => alice,
      "posted_at" => "2026-12-13T10:00:00Z"
    }

    reply_meta = %{"by" => "Bob", "by_id" => bob, "at" => "2026-12-13T11:00:00Z", "reply" => "1"}

    put(
      struct(HouseThread,
        space_kind: kind,
        space_id: id,
        path: "threads/t",
        title: "T",
        by: "Alice",
        by_id: alice,
        posted_at: trunk_meta["posted_at"],
        thread_kind: "house",
        doc: "notes/a.md",
        replies: 1,
        last_reply_at: reply_meta["at"],
        last_reply_number: 1,
        posters: [alice, bob],
        sort_at: @later,
        seq: 3
      )
    )

    put(
      struct(HousePost,
        space_kind: kind,
        space_id: id,
        path: "threads/t/trunk.md",
        thread: "threads/t",
        number: 0,
        blob_sha: "b0",
        meta: trunk_meta,
        text: text(trunk_meta, "hello"),
        by: "Alice",
        by_id: alice,
        at: @at,
        seq: 1
      )
    )

    put(
      struct(HousePost,
        space_kind: kind,
        space_id: id,
        path: "threads/t/replies/0001-bob.md",
        thread: "threads/t",
        number: 1,
        blob_sha: "b1",
        meta: reply_meta,
        text: text(reply_meta, "hi back"),
        by: "Bob",
        by_id: bob,
        at: @later,
        seq: 3
      )
    )

    assert Model.imported?(w)
    assert Model.head(w) == {:ok, %{sha: sha, seq: 3}}
    assert Model.commit_seq(w, sha) == {:ok, 3}
    assert Model.commit_seq(w, "0123456") == {:ok, 3}
    # Two commits begin with it: ambiguous, so unknown here.
    assert Model.commit_seq(w, "aaaaaaa") == :unknown
    assert Model.commit_seq(w, "fffffff") == :unknown
    assert Model.commit_seq(w, "xyz") == :unknown

    assert [%{path: "threads/t", posters: [^alice, ^bob], replies: 1, thread_kind: "house"}] =
             Model.threads(w, :house)

    assert Model.threads(w, :work) == []

    assert {:ok, %{trunk: %{meta: ^trunk_meta, body: "hello\n"}, replies: [%{body: "hi back\n"}]}} =
             Model.thread(w, "threads/t")

    assert {:ok, %{replies: []}} = Model.thread(w, "threads/t", at_seq: 2)
    assert {:error, _} = Model.thread(w, "threads/none")

    assert [%{path: "threads/t", replies: 1}] = Model.discussed(w, "notes/a.md")

    assert [
             %{kind: "thread", path: "threads/t", by_id: ^alice, at: @at},
             %{kind: "reply", path: "threads/t/replies/0001-bob.md", by_id: ^bob, number: "1"}
           ] = Model.writes(w)

    assert Model.work_writes(w) == []
    assert Model.file(w, "threads/t/trunk.md") == text(trunk_meta, "hello")
    refute Model.file_changed_since?(w, "threads/t/trunk.md", 1)
    assert Model.file_changed_since?(w, "threads/t/replies/0001-bob.md", 2)
    assert Model.file_changed_since?(w, "gone.md", 3)

    assert [%{type: "thread", text: "hello\n\n\nhi back\n", at: "2026-12-13T11:00:00Z"}] =
             Model.search_rows(w, "threads")

    doc_meta = %{
      "title" => "A",
      "by" => "Alice",
      "by_id" => alice,
      "posted_at" => "2026-12-13T10:00:00Z"
    }

    put(
      struct(HouseFile,
        space_kind: kind,
        space_id: id,
        path: "notes/a.md",
        kind: "notes",
        blob_sha: "b2",
        meta: doc_meta,
        text: text(doc_meta, "the doc"),
        by_id: alice,
        posted_at: @at,
        seq: 2
      )
    )

    put(
      struct(HouseReactsRev,
        space_kind: kind,
        space_id: id,
        thread: "threads/t",
        seq: 2,
        text: "r2"
      )
    )

    assert [
             %{
               kind: "notes",
               path: "notes/a.md",
               title: "A",
               by_id: ^alice,
               posted_at: "2026-12-13T10:00:00Z"
             }
           ] =
             Model.documents(w)

    assert %{kind: "document", path: "notes/a.md", at: @at} = List.last(Model.writes(w))

    assert [%{type: "document", text: "the doc\n", by_ids: [^alice]}] =
             Model.search_rows(w, "records")

    assert Model.reacts_text(w, "threads/t", 3) == "r2"
    assert Model.reacts_text(w, "threads/t", 1) == nil
    assert Model.reacts_text(w, "threads/t", nil) == nil
  end
end
