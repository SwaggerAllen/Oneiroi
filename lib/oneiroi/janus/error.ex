defmodule Oneiroi.Janus.Error do
  @moduledoc """
  Succession's boundary failure vocabulary (conventions §8), built from
  the system's `errors/0`: the struct every subsystem builds its
  refusals with. It holds no kinds of its own: each subsystem's facade
  declares the kinds it builds (apsu#93).

  The subsystem's facade (apsu#93).
  """
  use Oneiroi.Error, component: __MODULE__ |> Module.split() |> Enum.drop(-1) |> Module.concat()
  use Oneiroi.Subsystem, system: :janus, slug: :error

  use Boundary, deps: [], exports: []
end
