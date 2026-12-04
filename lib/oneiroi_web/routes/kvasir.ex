defmodule OneiroiWeb.Routes.Kvasir do
  @moduledoc """
  Kvasir's routes: a witness's investigator keys, from Settings
  (kvasir#25).

  Data, composed into `OneiroiWeb.Router` by `OneiroiWeb.Routes` (apsu#44):
  each route is `{group, verb, path, controller, action}`, the controller
  an atom under `OneiroiWeb`, so this module names no other and stays a
  leaf the router can read at compile time.
  """

  @doc "This system's routes, in the order they match."
  def routes do
    [
      {:witness, :get, "/investigator-keys", :InvestigatorKeyController, :index},
      {:witness, :post, "/investigator-keys", :InvestigatorKeyController, :create},
      {:witness, :delete, "/investigator-keys/:id", :InvestigatorKeyController, :delete}
    ]
  end
end
