defmodule Oneiroi.Apsu.Policies.TenantPredicateTest do
  use ExUnit.Case, async: true

  alias Oneiroi.Apsu.Policies.TenantPredicate

  setup do
    dir = Path.join(System.tmp_dir!(), "oneiroi-tenant-#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(dir, "priv/repo/migrations"))
    File.mkdir_p!(Path.join(dir, "lib/projectors"))
    on_exit(fn -> File.rm_rf!(dir) end)

    File.write!(Path.join(dir, "priv/repo/migrations/1_tables.exs"), """
    defmodule M do
      def change do
        projection :s_document, scope: :resident do
          add :path, :string
        end

        projection :s_session, scope: :both do
          add :key, :string
        end

        projection :s_front_door, scope: :platform do
          add :email, :string
        end
      end
    end
    """)

    File.write!(Path.join(dir, "lib/schemas.ex"), """
    defmodule S.Document do
      schema "s_document" do
        field(:path, :string)
      end
    end

    defmodule S.Session do
      schema "s_session" do
        field(:key, :string)
      end
    end

    defmodule S.Door do
      schema "s_front_door" do
        field(:email, :string)
      end
    end
    """)

    {:ok, dir: dir, scope: Path.join(dir, "lib/**/*.ex")}
  end

  defp write(dir, name \\ "q.ex", body), do: File.write!(Path.join(dir, name), body)

  defp problems(ctx), do: Enum.reject(TenantPredicate.run(ctx.scope), &(&1 =~ "schemas.ex"))

  test "a query naming its tenant, the scope's predicate or the row's id is not a problem", ctx do
    write(Path.join(ctx.dir, "lib"), """
    defmodule Q do
      alias S.{Document, Session}
      import Oneiroi.Scope, only: [tenant: 0, tenant: 1]

      def a(id, p), do: from(d in Document, where: d.resident_id == ^id and d.path == ^p)
      def b(p), do: from(d in Document, where: ^tenant(), where: d.path == ^p)
      def c(e), do: from(s in Session, where: s.account_id == ^e.id)
      def d(id), do: from(d in Document, where: d.id == ^id)

      def e(id),
        do:
          from(d in Document,
            join: s in Session,
            on: s.resident_id == d.resident_id and s.key == d.path,
            where: d.resident_id == ^id
          )

      def f(id), do: Repo.get_by(Document, resident_id: id, path: "x")
      def g(e), do: Document |> where([d], d.resident_id == ^e.id) |> Repo.all()
      def h, do: from(d in S.Door, where: d.email == "x")
      def i(id), do: from(d in {"s_document_2", Document}, where: d.resident_id == ^id)
      def j(q), do: from([d, s] in q, join: x in Session, on: x.resident_id == s.resident_id)
    end
    """)

    assert problems(ctx) == []
  end

  test "a query keyed on a path alone, a bare read and a get_by without the tenant are", ctx do
    write(Path.join(ctx.dir, "lib"), """
    defmodule Q do
      alias S.Document

      def a(p), do: from(d in Document, where: d.path == ^p)
      def b, do: Repo.all(Document)
      def c(p), do: Repo.get_by(Document, path: p)
      def d, do: from(d in "s_document", select: d.path)
    end
    """)

    assert [a, b, c, d] = problems(ctx)
    assert a =~ "q.ex:4: tenant_predicate: a query on S.Document names no resident_id"
    assert b =~ "q.ex:5: tenant_predicate: a read of the whole S.Document names no tenant"
    assert c =~ "q.ex:6: tenant_predicate: a query on S.Document names no resident_id"
    assert d =~ "q.ex:7: tenant_predicate: a query on s_document names no resident_id"
  end

  test "a join on an unheld binding's tenant holds neither, and a pinned value is no binding",
       ctx do
    write(Path.join(ctx.dir, "lib"), """
    defmodule Q do
      alias S.{Document, Session}

      def a(e),
        do:
          from(d in Document,
            join: s in Session,
            on: s.resident_id == d.resident_id,
            where: d.path == ^e.resident_id
          )
    end
    """)

    assert [document, session] = Enum.sort(problems(ctx))
    assert document =~ "q.ex:6: tenant_predicate: a query on S.Document names no resident_id"

    assert session =~
             "q.ex:6: tenant_predicate: a query on S.Session names no resident_id or account_id"
  end

  test "raw SQL over a tenant's table names its tenant column somewhere in the statement", ctx do
    write(Path.join(ctx.dir, "lib"), """
    defmodule Q do
      def a, do: Repo.query!("SELECT path FROM s_document WHERE path = $1", ["x"])

      def b(id),
        do:
          Repo.query!(
            "SELECT path FROM s_document " <>
              "WHERE resident_id = $1",
            [id]
          )

      def c, do: Repo.query!("SELECT email FROM s_front_door")
    end
    """)

    assert [a] = problems(ctx)
    assert a =~ "q.ex:2: tenant_predicate: raw SQL on s_document never names resident_id"
  end

  test "the escape covers a read cross-tenant on purpose, an idle one is reported, and projectors are not read",
       ctx do
    write(Path.join(ctx.dir, "lib"), """
    defmodule Q do
      alias S.Document

      # oneiroi:allow tenant_predicate: the platform's sweep over every resident
      def a, do: from(d in Document, where: d.path == "x")
      # oneiroi:allow tenant_predicate
      def b(id), do: from(d in Document, where: d.resident_id == ^id)
    end
    """)

    write(Path.join(ctx.dir, "lib/projectors"), "p.ex", """
    defmodule P do
      def a, do: from(d in S.Document, where: d.path == "x")
    end
    """)

    assert [idle] = problems(ctx)
    assert idle =~ "q.ex:6: oneiroi:allow tenant_predicate excuses nothing"
  end
end
