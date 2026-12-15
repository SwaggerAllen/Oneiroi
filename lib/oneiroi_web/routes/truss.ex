defmodule OneiroiWeb.Routes.Truss do
  @moduledoc """
  Truss's routes (truss#3, #6): the witness's registry of daemons, his
  answer to a coder's permission prompt, and the daemon's releases for
  setup. The daemon's own socket is mounted by the endpoint at
  `/truss/websocket` (`OneiroiWeb.TrussSocket`); its token opens none of
  these.

  Data, composed into `OneiroiWeb.Router` by `OneiroiWeb.Routes` (apsu#44).
  """

  @doc "This system's routes, in the order they match."
  def routes do
    [
      {:public, :get, "/setup/truss/releases.json", :TrussController, :release_manifest},
      {:public, :get, "/setup/truss/:version/:target", :TrussController, :release},
      {:witness, :get, "/truss/daemons", :TrussController, :index},
      {:witness, :post, "/truss/daemons", :TrussController, :create},
      {:witness, :delete, "/truss/daemons/:token_hash", :TrussController, :delete},
      {:witness, :post, "/truss/permissions/:request_id/answer", :TrussController, :answer},
      {:witness, :post, "/residents/:id/truss/start-needed/retry", :TrussController, :retry_start}
    ]
  end
end
