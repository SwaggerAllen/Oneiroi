defmodule OneiroiWeb.Routes.Glitnir do
  @moduledoc """
  Glitnir's routes: reports and their steps.

  Data, composed into `OneiroiWeb.Router` by `OneiroiWeb.Routes` (apsu#44):
  each route is `{group, verb, path, controller, action}`, the controller
  an atom under `OneiroiWeb`, so this module names no other and stays a
  leaf the router can read at compile time.
  """

  @doc "This system's routes, in the order they match."
  def routes do
    [
      {:witness, :get, "/residents/:id/reports", :ReportController, :index},
      {:witness, :post, "/residents/:id/reports", :ReportController, :create},
      {:witness, :post, "/residents/:id/reports/:number/steps", :ReportController, :step},
      {:witness, :post, "/residents/:id/reports/:number/resolve", :ReportController, :resolve}
    ]
  end
end
