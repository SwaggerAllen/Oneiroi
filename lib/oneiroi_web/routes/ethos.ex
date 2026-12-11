defmodule OneiroiWeb.Routes.Ethos do
  @moduledoc """
  Ethos's routes: habits, seeds, change intentions, baselines and commitments.

  Data, composed into `OneiroiWeb.Router` by `OneiroiWeb.Routes` (apsu#44):
  each route is `{group, verb, path, controller, action}`, the controller
  an atom under `OneiroiWeb`, so this module names no other and stays a
  leaf the router can read at compile time.
  """

  @doc "This system's routes, in the order they match."
  def routes do
    [
      {:witness, :get, "/residents/:id/habits", :CharacterController, :habits},
      {:witness, :post, "/residents/:id/habits", :CharacterController, :define_habit},
      {:witness, :post, "/residents/:id/habits/:number/affirm", :CharacterController,
       :affirm_habit},
      {:witness, :get, "/residents/:id/seeds", :CharacterController, :seeds},
      {:witness, :get, "/residents/:id/intentions", :CharacterController, :intentions},
      {:witness, :get, "/residents/:id/baselines", :CharacterController, :baselines},
      {:witness, :get, "/residents/:id/commitments", :CharacterController, :commitments},
      {:witness, :post, "/residents/:id/commitments/:number/release", :CharacterController,
       :release_commitment}
    ]
  end
end
