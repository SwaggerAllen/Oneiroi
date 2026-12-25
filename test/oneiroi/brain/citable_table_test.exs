defmodule Oneiroi.Brain.CitableTableTest do
  @moduledoc """
  The citable table (brain#215): every string parameter of every write
  action is classified, citable or not with its reason, so the next text
  action is classified the day it is registered; and no action's `from`
  means both a paging offset and a source.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Brain.Toolkit.Action
  alias Oneiroi.Brain.Toolkit.Citable
  alias Oneiroi.Brain.Tools

  defp spec(%{key: key}), do: Tools.Runtime.spec(key)

  defp strings(spec) do
    for {name, %{type: "string"}} <- spec.params, do: to_string(name)
  end

  test "every string parameter of every registered write action is in the table" do
    missing =
      for a <- Action.all(),
          %{kind: :write} = spec <- [spec(a)],
          param <- strings(spec),
          Citable.reason(a.family, a.action, param) == nil,
          do: "#{a.family} #{a.action}: #{param}"

    assert missing == [], "unclassified string parameters: #{Enum.join(missing, ", ")}"
  end

  test "the table names only registered actions and their own parameters" do
    registered = Map.new(Action.all(), &{{&1.family, &1.action}, &1})

    for {{family, action} = key, reasons} <- Citable.table() do
      assert %{} = a = registered[key], "#{family} #{action} is not a registered action"
      known = strings(spec(a))

      for {why, params} <- reasons, param <- params do
        assert Map.has_key?(Citable.reasons(), why)
        assert param in known, "#{family} #{action}: #{param} is no string parameter of it"
      end
    end
  end

  test "a from is a source only on a write action, and never also an offset" do
    for a <- Action.all(), spec = spec(a), Map.has_key?(spec.params, :from) do
      source? = Citable.reason(a.family, a.action, "from") == :source

      if source? do
        assert spec.kind == :write, "#{a.key}: a source from on a read"
        assert %{type: "string"} = spec.params.from
        assert inspect(spec.constraints) =~ "content", "#{a.key}: from without its content rule"
      end

      # An offset from is a read's paging integer: never a source too.
      if match?(%{type: "integer"}, spec.params.from), do: refute(source?)
    end
  end

  test "the three citable actions take from, and no other does" do
    citable = for {{f, a}, _} <- Citable.table(), Citable.citable?(f, a), do: "#{f} #{a}"
    assert Enum.sort(citable) == ["document write", "household edit", "household post"]
  end

  test "a noun observation names its own source and records a statement" do
    assert Citable.reason("noun", "record", "source") == :name
    assert Citable.reason("noun", "record", "text") == :statement
  end

  test "an unclassified parameter fails the walk" do
    refute Citable.reason("document", "write", "zz_new_words")
    assert Citable.reason("document", "write", "from") == :source
    assert Citable.reason("letter", "send", "text") == :composition
  end
end
