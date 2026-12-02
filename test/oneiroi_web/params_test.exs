defmodule OneiroiWeb.ParamsTest do
  @moduledoc "Reading a number off a request: whole numbers in, the caller's default for anything else."
  use ExUnit.Case, async: true

  doctest OneiroiWeb.Params

  test "anything not a whole number written whole is the default" do
    for bad <- [nil, "", " 1", "1.5", "12a", 1.0, true, %{}] do
      assert OneiroiWeb.Params.integer(bad, :default) == :default
    end
  end
end
