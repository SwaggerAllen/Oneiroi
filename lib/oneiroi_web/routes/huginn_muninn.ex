defmodule OneiroiWeb.Routes.HuginnMuninn do
  @moduledoc """
  Huginn and Muninn's routes: figures, the light and the checks.

  Data, composed into `OneiroiWeb.Router` by `OneiroiWeb.Routes` (apsu#44):
  each route is `{group, verb, path, controller, action}`, the controller
  an atom under `OneiroiWeb`, so this module names no other and stays a
  leaf the router can read at compile time.
  """

  @doc "This system's routes, in the order they match."
  def routes do
    [
      {:witness, :get, "/residents/:id/figures", :FigureController, :figures},
      {:witness, :post, "/residents/:id/figures", :FigureController, :define_counter},
      {:witness, :get, "/residents/:id/figures/:key", :FigureController, :figure},
      {:witness, :post, "/residents/:id/figures/:key/increment", :FigureController, :increment},
      {:witness, :delete, "/residents/:id/figures/:key", :FigureController, :retire_counter},
      {:witness, :get, "/residents/:id/light", :FigureController, :light},
      {:witness, :get, "/residents/:id/checks", :FigureController, :checks},
      {:witness, :post, "/residents/:id/checks", :FigureController, :define_check},
      {:witness, :post, "/residents/:id/checks/run", :FigureController, :run_checks},
      {:witness, :delete, "/residents/:id/checks/:key", :FigureController, :retire_check}
    ]
  end
end
