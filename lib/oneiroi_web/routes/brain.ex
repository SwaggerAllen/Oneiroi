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
      {:witness, :get, "/residents/:id/tool-use", :ToolUseController, :show},
      {:witness, :get, "/household/tool-use", :ToolUseController, :household},
      {:witness, :get, "/ops/tool-use", :ToolUseController, :platform},
      {:witness, :get, "/residents/:id/needs_you", :NeedsYouController, :index},
      {:witness, :get, "/residents/:id/waiting_on_her", :NeedsYouController, :waiting_on_her},
      # The runner's contract (brain#154 to #160), 501 until built.
      {:witness, :get, "/residents/:id/runtime", :RunnerController, :runtime},
      {:witness, :put, "/residents/:id/runtime", :RunnerController, :set_runtime},
      {:witness, :get, "/residents/:id/runner/next", :RunnerController, :next},
      {:witness, :post, "/residents/:id/runner/heartbeat", :RunnerController, :heartbeat},
      {:witness, :post, "/residents/:id/runner/turns/:ref/start", :RunnerController, :start},
      {:witness, :post, "/residents/:id/runner/turns/:ref/status", :RunnerController, :status},
      {:witness, :post, "/residents/:id/runner/turns/:ref/complete", :RunnerController,
       :complete},
      {:witness, :post, "/residents/:id/runner/turns/:ref/failed", :RunnerController, :failed}
    ]
  end
end
