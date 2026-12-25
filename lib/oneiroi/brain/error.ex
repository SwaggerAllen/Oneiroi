defmodule Oneiroi.Brain.Error do
  @moduledoc """
  The brain's boundary failure vocabulary, built from its `errors/0`
  (`systems/brain/error.md`). The struct is the subsystem's root: its
  constructors are `Oneiroi.Error`'s, so it carries no `defexport`s, and
  each subsystem declares its own kinds in its facade's `errors/0`.
  """
  use Boundary, deps: [], exports: []
  use Oneiroi.Subsystem, system: :brain, slug: :error
  use Oneiroi.Error, component: __MODULE__ |> Module.split() |> Enum.drop(-1) |> Module.concat()
end
