defmodule OneiroiWeb.Routes.Brain do
  @moduledoc """
  Brain's routes: what needs the witness and what waits on her.

  Data, composed into `OneiroiWeb.Router` by `OneiroiWeb.Routes` (apsu#44):
  each route is `{group, verb, path, controller, action}`, the controller
  an atom under `OneiroiWeb`, so this module names no other and stays a
  leaf the router can read at compile time.
  """

  @doc "This system's routes, in the order they match."
  def routes do
    [
      {:witness, :get, "/residents/:id/needs_you", :NeedsYouController, :index},
      {:witness, :get, "/residents/:id/waiting_on_her", :NeedsYouController, :waiting_on_her}
    ]
  end
end
