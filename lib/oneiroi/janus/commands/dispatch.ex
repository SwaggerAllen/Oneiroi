defmodule Oneiroi.Janus.Commands.Dispatch do
  @moduledoc """
  The one dispatch of Janus's commands (janus#90): the router's sited
  dispatch (`Oneiroi.Router`, its `janus_dispatch_failed` built once),
  then what the caller says its events bring with them. `Successions`
  asks the judges whose marks lapsed to look again; `Rites` follows each
  event through its declared steps; the rest bring nothing.
  """

  alias Oneiroi.Janus.Commands.Router

  @doc "Dispatches `command`; once it succeeds, `follow` takes its events. Answers the events."
  @spec run(struct(), ([struct()] -> term())) :: {:ok, [struct()]} | {:error, term()}
  def run(command, follow \\ fn _events -> :ok end) do
    with {:ok, events} <- Router.dispatch_sited(command) do
      _ = follow.(events)
      {:ok, events}
    end
  end
end
