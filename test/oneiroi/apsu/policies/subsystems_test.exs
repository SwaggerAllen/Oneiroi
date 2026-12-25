defmodule Oneiroi.Apsu.Policies.SubsystemsTest do
  @moduledoc "apsu#95: every nested boundary under a system's directory is a subsystem, or says why not."
  use ExUnit.Case, async: true

  alias Oneiroi.Apsu.Policies.Subsystems

  setup do
    dir = Path.join(System.tmp_dir!(), "oneiroi-subsystems-#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(dir, "lib/oneiroi/x"))
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, dir: dir, scope: Path.join(dir, "lib/oneiroi/*/**/*.ex")}
  end

  defp lib(dir, body), do: File.write!(Path.join(dir, "lib/oneiroi/x/s.ex"), body)

  test "a nested boundary with no subsystem is reported; a subsystem and a plain module are not",
       ctx do
    lib(ctx.dir, """
    defmodule Oneiroi.X.Part do
      use Boundary, deps: []
    end
    defmodule Oneiroi.X.Facade do
      use Boundary, deps: []
      use Oneiroi.Subsystem, system: :x, slug: :facade
    end
    defmodule Oneiroi.X.Plain do
      @moduledoc "names use Boundary in prose only"
      def f, do: :ok
    end
    """)

    assert [problem] = Subsystems.run(ctx.scope)
    assert problem =~ "s.ex:2: subsystems: Oneiroi.X.Part is a boundary inside its system"
  end

  test "a struct namespace is held to it too", ctx do
    lib(ctx.dir, """
    defmodule Oneiroi.X.Events do
      use Boundary, deps: [], exports: :all
      defmodule Made do
        defstruct [:at]
      end
    end
    """)

    assert [problem] = Subsystems.run(ctx.scope)
    assert problem =~ "Oneiroi.X.Events is a boundary"
  end

  test "an escape with its reason keeps a boundary; one with none, or excusing nothing, is reported",
       ctx do
    lib(ctx.dir, """
    defmodule Oneiroi.X.Leaf do
      # oneiroi:allow not_a_subsystem a top-level leaf another system shares
      use Boundary, top_level?: true, deps: []
    end
    defmodule Oneiroi.X.Bare do
      # oneiroi:allow not_a_subsystem
      use Boundary, deps: []
    end
    defmodule Oneiroi.X.Idle do
      # oneiroi:allow not_a_subsystem nothing here
      def f, do: :ok
    end
    """)

    problems = Subsystems.run(ctx.scope)

    assert Enum.any?(
             problems,
             &(&1 =~ "s.ex:6: subsystems: oneiroi:allow not_a_subsystem gives no reason")
           )

    assert Enum.any?(problems, &(&1 =~ "s.ex:10: oneiroi:allow not_a_subsystem excuses nothing"))
    refute Enum.any?(problems, &(&1 =~ "Leaf"))
    assert length(problems) == 2
  end

  test "the tree is clean" do
    assert Subsystems.run("lib/oneiroi/*/**/*.ex") == []
  end
end
