defmodule Oneiroi.Apsu.Policies.VectorIndexTest do
  use ExUnit.Case, async: true

  alias Oneiroi.Apsu.Policies.VectorIndex

  setup do
    dir = Path.join(System.tmp_dir!(), "oneiroi-vector-#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(dir, "priv/repo/migrations"))
    File.mkdir_p!(Path.join(dir, "lib"))
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, dir: dir, scope: Path.join(dir, "lib/**/*.ex")}
  end

  defp migration(dir, body),
    do: File.write!(Path.join(dir, "priv/repo/migrations/1_vectors.exs"), body)

  defp code(dir, body), do: File.write!(Path.join(dir, "lib/q.ex"), body)

  test "an embedding column the registry declares is no problem; one it does not is", ctx do
    migration(ctx.dir, """
    defmodule M do
      def change do
        projection :kumbukumbu_record_chunk, scope: :resident do
          add :embedding, :vector, size: 1536
        end

        create table(:s_unindexed) do
          add :text, :string
          add :embedding, :vector, size: 1536
        end

        alter table(:seshat_chunk) do
          add :other_embedding, :vector, size: 1536
        end
      end
    end
    """)

    code(ctx.dir, "defmodule Q, do: nil\n")

    assert [unindexed, other] = VectorIndex.run(ctx.scope)
    assert unindexed =~ "1_vectors.exs:9: vector_index: s_unindexed.embedding"
    assert other =~ "1_vectors.exs:13: vector_index: seshat_chunk.other_embedding"
  end

  test "the escape excuses a column searched by no nearest read", ctx do
    migration(ctx.dir, """
    defmodule M do
      def change do
        create table(:s_unindexed) do
          # oneiroi:allow vector_index kept for its words alone, never searched by nearness
          add :embedding, :vector, size: 1536
        end
      end
    end
    """)

    code(ctx.dir, "defmodule Q, do: nil\n")
    assert VectorIndex.run(ctx.scope) == []
  end

  test "a read ordered by the index's expression on its table alone is no problem", ctx do
    code(ctx.dir, """
    defmodule Q do
      require Oneiroi.Apsu.Nearest.Order
      alias Oneiroi.Apsu.Nearest

      def a(v), do: from(c in Chunk, where: c.resident_id == ^1, order_by: Nearest.Order.distance(c.embedding, ^v), limit: 10)
      def b(q), do: from(c in subquery(q), join: d in Doc, on: d.path == c.path, order_by: [c.distance, c.ordinal])
    end
    """)

    assert VectorIndex.run(ctx.scope) == []
  end

  test "an exact ordering, and any vector ordering over a join, are problems", ctx do
    code(ctx.dir, """
    defmodule Q do
      alias Oneiroi.Apsu.Nearest

      def a(v), do: from(c in Chunk, order_by: cosine_distance(c.embedding, ^v), limit: 10)

      def b(v),
        do:
          from(c in Chunk,
            join: d in Doc,
            on: d.path == c.path,
            order_by: Nearest.Order.distance(c.embedding, ^v)
          )

      def c(v),
        do:
          from(c in Chunk,
            join: d in Doc,
            on: d.path == c.path,
            order_by: fragment("? <=> ?", c.embedding, ^v)
          )
    end
    """)

    assert [a, b, c] = VectorIndex.run(ctx.scope)
    assert a =~ "q.ex:4: vector_index: a nearest read orders by the exact distance"
    assert b =~ "q.ex:11: vector_index: a query that joins orders by a vector distance"
    assert c =~ "q.ex:19: vector_index: a query that joins orders by a vector distance"
  end

  test "the escape lets a deliberate search read exactly, and an idle one is reported", ctx do
    code(ctx.dir, """
    defmodule Q do
      def a(v),
        do:
          from(c in Chunk,
            # oneiroi:allow vector_index a search she asks for reads exactly within its bound
            order_by: [cosine_distance(c.embedding, ^v), c.path],
            limit: 10
          )

      # oneiroi:allow vector_index nothing here
      def b, do: :ok
    end
    """)

    assert [idle] = VectorIndex.run(ctx.scope)
    assert idle =~ "q.ex:10: oneiroi:allow vector_index excuses nothing"
  end
end
