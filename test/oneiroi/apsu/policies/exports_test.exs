defmodule Oneiroi.Apsu.Policies.ExportsTest do
  @moduledoc "apsu#94: a boundary exports its facade; anything else says why or is locked debt."
  use ExUnit.Case, async: true

  alias Oneiroi.Apsu.Policies.Exports

  setup do
    dir = Path.join(System.tmp_dir!(), "oneiroi-exports-#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(dir, "lib/x"))
    File.mkdir_p!(Path.join(dir, "priv"))
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, dir: dir, scope: Path.join(dir, "lib/**/*.ex")}
  end

  defp lib(dir, body), do: File.write!(Path.join(dir, "lib/x/s.ex"), body)
  defp lock(dir, body), do: File.write!(Path.join(dir, "priv/unwrapped_exports.lock"), body)

  test "a module export is reported; a facade alone is clean", ctx do
    lib(ctx.dir, """
    defmodule Oneiroi.X do
      use Boundary, deps: [], exports: [Thing, Other.Part]
    end
    defmodule Oneiroi.Y do
      use Boundary, deps: []
    end
    """)

    assert [a, b] = Exports.run(ctx.scope)
    assert a =~ "s.ex:2: exports: Thing is exported unwrapped"
    assert b =~ "Other.Part is exported unwrapped"
  end

  test "an escape with its reason keeps an entry; one with none, or excusing nothing, is reported",
       ctx do
    lib(ctx.dir, """
    defmodule Oneiroi.X do
      use Boundary,
        deps: [],
        exports: [
          # oneiroi:allow unwrapped_export a struct gaia builds
          Thing,
          # oneiroi:allow unwrapped_export
          Bare
        ]
      # oneiroi:allow unwrapped_export nothing here
      def f, do: :ok
    end
    """)

    problems = Exports.run(ctx.scope)

    assert Enum.any?(
             problems,
             &(&1 =~ "s.ex:7: exports: oneiroi:allow unwrapped_export gives no reason")
           )

    assert Enum.any?(problems, &(&1 =~ "s.ex:10: oneiroi:allow unwrapped_export excuses nothing"))
    refute Enum.any?(problems, &(&1 =~ "Thing"))
    assert length(problems) == 2
  end

  test "a mass export takes its reason from the line above, as a module export does", ctx do
    lib(ctx.dir, """
    defmodule Oneiroi.X do
      use Boundary,
        deps: [],
        exports: [
          # oneiroi:allow unwrapped_export event structs a sibling matches
          {Events, []},
          {Commands, []}
        ]
    end
    """)

    assert [problem] = Exports.run(ctx.scope)
    assert problem =~ "s.ex:7: exports: Commands is exported unwrapped"
  end

  test "a mass export is one entry at its use line, escaped like any other", ctx do
    lib(ctx.dir, """
    defmodule Oneiroi.X do
      use Boundary, deps: [], exports: :all
    end
    defmodule Oneiroi.Y do
      # oneiroi:allow unwrapped_export a struct namespace
      use Boundary,
        deps: [],
        exports: {:all, except: [Router]}
    end
    """)

    assert [all] = Exports.run(ctx.scope)
    assert all =~ "s.ex:2: exports: :all is exported unwrapped"
  end

  test "the lock covers old debt, and a lock line nothing exports is reported", ctx do
    lock(ctx.dir, "# debt\nOneiroi.X Thing\nOneiroi.X Gone\n")

    lib(ctx.dir, """
    defmodule Oneiroi.X do
      use Boundary, deps: [], exports: [Thing]
    end
    """)

    assert [stale] = Exports.run(ctx.scope)

    assert stale =~
             "unwrapped_exports.lock:3: exports: Oneiroi.X Gone is locked but no boundary exports it"
  end

  test "the root boundaries are not read", ctx do
    lib(ctx.dir, """
    defmodule Oneiroi do
      use Boundary, deps: [], exports: [Actor]
    end
    """)

    assert Exports.run(ctx.scope) == []
  end

  test "the tree is clean against its lock" do
    assert Exports.run("lib/**/*.ex") == []
  end
end
