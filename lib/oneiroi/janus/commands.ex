defmodule Oneiroi.Janus.Commands do
  @moduledoc """
  The succession's commands (janus#3), `id` the original resident's id,
  its router (`Router`, `succession-<resident_id>`) and its one sited
  dispatch (`Dispatch`, janus#90).

  The subsystem's facade (apsu#93): its siblings dispatch here.
  """
  use Oneiroi.Subsystem, system: :janus, slug: :commands

  # Its command modules are exported, the namespace whole (the 12-25
  # ruling on struct namespaces): janus's subsystems build them for
  # dispatch and match them in their rules; no function can stand in for
  # a struct a pattern matches. The router and the dispatch are not: the
  # dispatch is the facade's.
  # oneiroi:allow unwrapped_export a struct namespace, as said above
  use Boundary,
    deps: [Oneiroi.Janus.Error, Commanded, Commanded.Commands.Router, Commanded.Middleware],
    exports: {:all, except: [Router, Dispatch]}

  alias Oneiroi.Janus.Commands.Dispatch
  alias Oneiroi.Janus.Commands.Errors

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Janus.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc "Dispatches `command` through the router's sited dispatch; once it succeeds, `follow` takes its events (janus#90). Answers the events."
  @spec dispatch(struct(), ([struct()] -> term())) :: {:ok, [struct()]} | {:error, term()}
  defexport(dispatch(command, follow \\ fn _events -> :ok end),
    do: Dispatch.run(command, follow)
  )
end
