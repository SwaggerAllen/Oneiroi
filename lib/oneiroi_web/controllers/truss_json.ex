defmodule OneiroiWeb.TrussJSON do
  @moduledoc "Truss's JSON: a daemon's registration as the witness reads it."

  @doc "A registration: machine, pinned daemon id, online or offline since when, version."
  @spec registration(map()) :: map()
  def registration(r) do
    %{
      token_hash: r.token_hash,
      machine: r.machine,
      daemon_id: r.daemon_id,
      online: r.online,
      since: r.since,
      version: r.version
    }
  end
end
