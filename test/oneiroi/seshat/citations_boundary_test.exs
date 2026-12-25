defmodule Oneiroi.Seshat.CitationsBoundaryTest do
  # Citations depends on no sibling that depends on it (plan 3.7): what it
  # reads of the library, the sources, the household and the workspace
  # goes through their ports. Boundary passes a call to a sibling the
  # parent exports, so this reads the compiled calls themselves.
  use ExUnit.Case, async: true

  @siblings ~w(Library Sources Journal MemoryReports Workspace Turns Household)

  test "no citations module calls a seshat sibling directly" do
    {:ok, modules} = :application.get_key(:oneiroi, :modules)

    citations =
      Enum.filter(modules, fn m ->
        name = Atom.to_string(m)

        name == "Elixir.Oneiroi.Seshat.Citations" or
          String.starts_with?(name, "Elixir.Oneiroi.Seshat.Citations.")
      end)

    assert Oneiroi.Seshat.Citations.Resolution in citations

    calls =
      for m <- citations,
          {:ok, {^m, [imports: imports]}} = :beam_lib.chunks(:code.which(m), [:imports]),
          {callee, _fun, _arity} <- imports,
          sibling?(callee),
          uniq: true,
          do: {m, callee}

    assert calls == []
  end

  defp sibling?(module) do
    case Module.split(module) do
      ["Oneiroi", "Seshat", part | _] -> part in @siblings
      _other -> false
    end
  rescue
    ArgumentError -> false
  end
end
