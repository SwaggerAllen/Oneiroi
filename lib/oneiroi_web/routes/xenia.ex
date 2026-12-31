defmodule OneiroiWeb.Routes.Xenia do
  @moduledoc """
  Xenia's routes: correspondence, blocks and replies, presence, the reader's sites, research, externals and digests, and the route registry.

  Data, composed into `OneiroiWeb.Router` by `OneiroiWeb.Routes` (apsu#44):
  each route is `{group, verb, path, controller, action}`, the controller
  an atom under `OneiroiWeb`, so this module names no other and stays a
  leaf the router can read at compile time.
  """

  @doc "This system's routes, in the order they match."
  def routes do
    [
      {:witness, :get, "/residents/:id/reader/routes", :RouteController, :reader},
      {:witness, :post, "/residents/:id/reader/routes/runs/:number/landed", :RouteController,
       :landed},
      {:witness, :post, "/residents/:id/reader/routes/runs/:number/failed", :RouteController,
       :failed},
      {:witness, :get, "/residents/:id/routes", :RouteController, :index},
      {:witness, :post, "/residents/:id/routes", :RouteController, :define},
      {:witness, :post, "/residents/:id/routes/:key/ask", :RouteController, :ask},
      {:witness, :post, "/residents/:id/profiles", :RouteController, :set_profile},
      {:witness, :post, "/residents/:id/profiles/:key/revoke", :RouteController, :revoke},
      {:witness, :post, "/residents/:id/profiles/:key/restore", :RouteController, :restore},
      {:witness, :get, "/residents/:id/reader", :ReaderController, :sites},
      {:witness, :get, "/residents/:id/presence", :PresenceController, :show},
      {:witness, :put, "/residents/:id/presence", :PresenceController, :set},
      {:witness, :post, "/residents/:id/presence/follows", :PresenceController, :refresh},
      {:witness, :post, "/residents/:id/presence/accounts/:key/exclude", :PresenceController,
       :exclude},
      {:witness, :post, "/residents/:id/presence/accounts/:key/include", :PresenceController,
       :include},
      {:witness, :post, "/residents/:id/presence/interactions/:number/decision",
       :PresenceController, :decide},
      {:witness, :post, "/residents/:id/presence/attest", :PresenceController, :attest},
      {:witness, :post, "/residents/:id/presence/passes/:pass/close", :PresenceController,
       :close_day},
      {:witness, :post, "/residents/:id/presence/interactions/:number/retry", :PresenceController,
       :retry},
      {:witness, :post, "/residents/:id/presence/interactions/:number/settle",
       :PresenceController, :settle},
      {:witness, :get, "/residents/:id/reader/presence", :PresenceController, :due},
      {:witness, :post, "/residents/:id/reader/presence/:number/claim", :PresenceController,
       :claim},
      {:witness, :post, "/residents/:id/reader/presence/:number/sent", :PresenceController,
       :sent},
      {:witness, :post, "/residents/:id/reader/presence/:number/failed", :PresenceController,
       :failed},
      {:witness, :put, "/residents/:id/reader", :ReaderController, :set_sites},
      {:witness, :get, "/residents/:id/research", :ReaderController, :research},
      {:witness, :post, "/residents/:id/research", :ReaderController, :ask},
      {:witness, :post, "/residents/:id/research/:number/answer", :ReaderController, :answer},
      {:witness, :post, "/residents/:id/research/:number/failed", :ReaderController, :failed},
      {:witness, :get, "/residents/:id/externals", :ReaderController, :externals},
      {:witness, :post, "/residents/:id/externals", :ReaderController, :commission_external},
      {:witness, :post, "/residents/:id/externals/:number/fetch", :ReaderController,
       :fetch_external},
      {:witness, :post, "/residents/:id/externals/:number/fetched", :ReaderController,
       :external_fetched},
      {:witness, :post, "/residents/:id/externals/:number/failed", :ReaderController,
       :external_failed},
      {:witness, :get, "/residents/:id/digests", :ReaderController, :digests},
      {:witness, :post, "/residents/:id/digests", :ReaderController, :ask_digest},
      {:witness, :post, "/residents/:id/digests/:number/answer", :ReaderController,
       :answer_digest},
      {:witness, :post, "/residents/:id/digests/:number/failed", :ReaderController, :fail_digest},
      {:witness, :get, "/residents/:id/correspondence", :CorrespondenceController, :index},
      {:witness, :post, "/residents/:id/correspondence", :CorrespondenceController, :receive},
      {:witness, :get, "/residents/:id/blocks", :CorrespondenceController, :blocks},
      {:witness, :post, "/residents/:id/blocks", :CorrespondenceController, :block},
      {:witness, :post, "/residents/:id/blocks/lift", :CorrespondenceController, :unblock},
      {:witness, :get, "/residents/:id/replies", :CorrespondenceController, :replies},
      {:witness, :post, "/residents/:id/replies/:number/decision", :CorrespondenceController,
       :decide_reply},
      {:witness, :post, "/residents/:id/replies/:number/sent", :CorrespondenceController, :sent},
      {:witness, :get, "/residents/:id/reader/pieces", :ReaderController, :pieces},
      {:witness, :post, "/residents/:id/reader/pieces/failed", :ReaderController, :piece_failed},
      {:witness, :post, "/residents/:id/reader/pieces/drafted", :ReaderController,
       :piece_drafted},
      {:witness, :post, "/residents/:id/reader/pieces/published", :ReaderController,
       :piece_published}
    ]
  end
end
