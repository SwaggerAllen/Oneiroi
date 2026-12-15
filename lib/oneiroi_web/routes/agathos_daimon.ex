defmodule OneiroiWeb.Routes.AgathosDaimon do
  @moduledoc """
  Agathos Daimon's routes: residents, their files and soul edits, the agreement and custody, asks, plugins and the creation flow.

  Data, composed into `OneiroiWeb.Router` by `OneiroiWeb.Routes` (apsu#44):
  each route is `{group, verb, path, controller, action}`, the controller
  an atom under `OneiroiWeb`, so this module names no other and stays a
  leaf the router can read at compile time.
  """

  @doc "This system's routes, in the order they match."
  def routes do
    [
      {:witness, :get, "/creation/gifts", :CreationController, :gifts},
      {:witness, :get, "/creation/examples", :CreationController, :examples},
      {:witness, :get, "/residents", :ResidentController, :index},
      {:witness, :post, "/residents", :ResidentController, :create},
      {:witness, :get, "/residents/:id", :ResidentController, :show},
      {:witness, :post, "/residents/:id/awaken", :ResidentController, :awaken},
      {:witness, :delete, "/residents/:id", :ResidentController, :discard},
      {:witness, :post, "/residents/import", :ResidentController, :import_resident},
      {:witness, :put, "/residents/:id/remote", :ResidentController, :remote},
      {:witness, :post, "/residents/:id/originals", :ResidentController, :originals},
      {:witness, :post, "/residents/:id/backup", :ResidentController, :backup},
      {:witness, :get, "/residents/:id/files", :FileController, :index},
      {:witness, :get, "/residents/:id/files/:name", :FileController, :show},
      {:witness, :put, "/residents/:id/files/:name", :FileController, :write},
      {:witness, :post, "/residents/:id/files/:name/draft", :FileController, :draft},
      {:witness, :post, "/residents/:id/files/:name/read", :FileController, :read},
      {:witness, :get, "/residents/:id/files/:name/reads", :FileController, :reads},
      {:witness, :post, "/residents/:id/creation/drafts", :FileController, :generate},
      {:witness, :post, "/residents/:id/creation/trials", :FileController, :trials},
      {:witness, :get, "/residents/:id/soul-edits", :FileController, :proposals},
      {:witness, :post, "/residents/:id/soul-edits/:ref/withdraw", :FileController, :withdraw},
      {:witness, :get, "/residents/:id/soul-lines", :FileController, :soul_lines},
      {:witness, :get, "/residents/:id/self-letters", :FileController, :self_letters},
      {:witness, :get, "/residents/:id/adapters", :ResidentController, :adapters},
      {:witness, :post, "/residents/:id/adapters", :ResidentController, :register_adapter},
      {:witness, :delete, "/residents/:id/adapters/:adapter", :ResidentController,
       :revoke_adapter},
      {:witness, :put, "/residents/:id/timezone", :ResidentController, :timezone},
      # Her coders' roles (sunna#218).
      {:witness, :get, "/residents/:id/coders", :CoderController, :show},
      {:witness, :put, "/residents/:id/coders", :CoderController, :update},
      {:witness, :post, "/residents/:id/coders/clear-limit", :CoderController, :clear_limit},
      # Her coder's settings per runtime (sunna#222): her witness sets
      # them; her coder's commands read them, one read a start.
      {:witness, :put, "/residents/:id/coders/settings/:runtime", :CoderController, :settings},
      {:witness, :post, "/residents/:id/coders/settings/read", :CoderController, :read_settings},
      {:witness, :get, "/me/custody-proposals", :AgreementController, :proposals},
      {:witness, :get, "/residents/:id/plugins", :PluginController, :index},
      {:witness, :post, "/residents/:id/plugins/proposals", :PluginController, :propose},
      {:witness, :post, "/residents/:id/plugins/proposals/:number/answer", :PluginController,
       :answer},
      {:witness, :post, "/residents/:id/plugins/:key/off", :PluginController, :off},
      {:witness, :get, "/residents/:id/asks", :AskController, :index},
      {:witness, :post, "/residents/:id/asks/:number/answer", :AskController, :answer},
      {:witness, :get, "/residents/:id/agreement", :AgreementController, :show},
      {:witness, :post, "/residents/:id/agreement/proposals", :AgreementController, :propose},
      {:witness, :post, "/residents/:id/agreement/proposals/:version/decision",
       :AgreementController, :decide},
      {:witness, :post, "/residents/:id/agreement/renewal", :AgreementController, :renew},
      {:witness, :post, "/residents/:id/agreement/switches/:key/safe", :AgreementController,
       :safe},
      {:witness, :put, "/residents/:id/export-wall", :AgreementController, :set_wall},
      {:witness, :post, "/residents/:id/custody/proposals", :AgreementController,
       :propose_custody},
      {:witness, :post, "/residents/:id/custody/decision", :AgreementController, :decide_custody}
    ]
  end
end
