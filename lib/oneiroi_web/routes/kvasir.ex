defmodule OneiroiWeb.Routes.Kvasir do
  @moduledoc """
  Kvasir's routes: a witness's investigator keys, from Settings
  (kvasir#25), and the investigator's own surface (kvasir#37), in the
  `webhook` group: no session and no bearer, the registered key's
  signature the check.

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
      {:witness, :delete, "/investigator-keys/:id", :InvestigatorKeyController, :delete},
      {:webhook, :post, "/kvasir/submissions", :KvasirController, :submit},
      {:webhook, :post, "/kvasir/submissions/batch", :KvasirController, :submit_batch},
      {:webhook, :post, "/kvasir/submissions/status", :KvasirController, :status},
      {:webhook, :post, "/kvasir/buffers/:buffer_id/release", :KvasirController, :release},
      {:webhook, :post, "/kvasir/mailbox/read", :KvasirController, :read}
    ]
  end
end
