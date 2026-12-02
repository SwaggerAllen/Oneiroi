defmodule OneiroiWeb.Routes.SimaQian do
  @moduledoc """
  Sima Qian's routes: Gitea's webhook and the ChatGPT import.

  Data, composed into `OneiroiWeb.Router` by `OneiroiWeb.Routes` (apsu#44):
  each route is `{group, verb, path, controller, action}`, the controller
  an atom under `OneiroiWeb`, so this module names no other and stays a
  leaf the router can read at compile time.
  """

  @doc "This system's routes, in the order they match."
  def routes do
    [
      {:webhook, :post, "/repos/gitea", :ReposController, :gitea},
      {:witness, :post, "/residents/:id/imports/chatgpt", :ImportController, :chatgpt}
    ]
  end
end
