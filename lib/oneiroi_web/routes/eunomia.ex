defmodule OneiroiWeb.Routes.Eunomia do
  @moduledoc """
  Eunomia's routes: regression tests and runs, the model pin, and judgement.

  Data, composed into `OneiroiWeb.Router` by `OneiroiWeb.Routes` (apsu#44):
  each route is `{group, verb, path, controller, action}`, the controller
  an atom under `OneiroiWeb`, so this module names no other and stays a
  leaf the router can read at compile time.
  """

  @doc "This system's routes, in the order they match."
  def routes do
    [
      {:witness, :get, "/residents/:id/regression/tests", :RegressionController, :tests},
      {:witness, :post, "/residents/:id/regression/tests", :RegressionController, :write_test},
      {:witness, :put, "/residents/:id/regression/tests/:number", :RegressionController,
       :change_test},
      {:witness, :get, "/residents/:id/regression/runs", :RegressionController, :runs},
      {:witness, :post, "/residents/:id/regression/runs", :RegressionController, :start_run},
      {:witness, :get, "/residents/:id/regression/runs/:ref", :RegressionController, :run},
      {:witness, :post, "/residents/:id/regression/runs/:ref/cards/:card/grade",
       :RegressionController, :grade},
      {:witness, :post, "/residents/:id/regression/runs/:ref/cards/:card/favourite",
       :RegressionController, :favourite},
      {:witness, :post, "/residents/:id/model-pin", :RegressionController, :pin_model},
      {:witness, :get, "/residents/:id/judgement", :JudgementController, :show},
      {:witness, :put, "/residents/:id/judgement/judge", :JudgementController, :set_judge},
      {:witness, :get, "/residents/:id/positions", :JudgementController, :positions},
      {:witness, :get, "/residents/:id/disputes", :JudgementController, :disputes},
      {:witness, :get, "/residents/:id/predictions", :JudgementController, :predictions},
      {:witness, :post, "/residents/:id/predictions/:number/resolve", :JudgementController,
       :resolve},
      {:witness, :get, "/residents/:id/nights", :JudgementController, :nights},
      {:witness, :post, "/residents/:id/nights/:day", :JudgementController, :judge_night},
      {:witness, :get, "/residents/:id/wash", :JudgementController, :washes},
      {:witness, :post, "/residents/:id/wash/run", :JudgementController, :run_wash}
    ]
  end
end
