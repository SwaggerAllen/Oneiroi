defmodule Oneiroi.Kumbukumbu.Error do
  @moduledoc "Memory's boundary failure vocabulary, built from its `errors/0`."
  use Boundary, deps: []
  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :error

  use Oneiroi.Error, component: __MODULE__ |> Module.split() |> Enum.drop(-1) |> Module.concat()
end
