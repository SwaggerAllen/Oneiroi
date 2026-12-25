defmodule Oneiroi.Janus.Error do
  @moduledoc """
  Succession's boundary failure vocabulary (conventions §8), built from
  the system's `errors/0`: the struct every subsystem builds its
  refusals with, and the kinds it may build (`Kinds`).

  The subsystem's facade (apsu#93).
  """
  use Oneiroi.Error, component: __MODULE__ |> Module.split() |> Enum.drop(-1) |> Module.concat()
  use Oneiroi.Subsystem, system: :janus, slug: :error

  use Boundary, deps: [], exports: []

  alias Oneiroi.Janus.Error.Kinds

  @doc "Every error kind the system builds, with its meaning and remedy: the system's `errors/0`."
  @spec vocabulary() :: [tuple()]
  defexport(vocabulary(), span: false, do: Kinds.all())
end
