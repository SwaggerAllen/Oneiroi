defmodule OneiroiWeb.Routes.Gaia do
  @moduledoc """
  Gaia's routes: the front door, the session, the account and its keys, tokens, unread marks, the operator's surface and the platform reports.

  Data, composed into `OneiroiWeb.Router` by `OneiroiWeb.Routes` (apsu#44):
  each route is `{group, verb, path, controller, action}`, the controller
  an atom under `OneiroiWeb`, so this module names no other and stays a
  leaf the router can read at compile time.
  """

  @doc "This system's routes, in the order they match."
  def routes do
    [
      {:open, :post, "/session", :SessionController, :create},
      {:open, :delete, "/session", :SessionController, :delete},
      {:open, :get, "/door", :DoorController, :show},
      {:open, :post, "/door/check", :DoorController, :check},
      {:open, :post, "/door/sign-up", :DoorController, :sign_up},
      {:witness, :get, "/me", :MeController, :show},
      {:witness, :post, "/me/second-factor", :SecondFactorController, :create},
      {:witness, :put, "/me/key", :MeController, :store_key},
      {:witness, :delete, "/me/key", :MeController, :revoke_key},
      {:witness, :put, "/me/github-token", :MeController, :store_github_token},
      {:witness, :put, "/me/name", :MeController, :name},
      {:witness, :delete, "/me/github-token", :MeController, :revoke_github_token},
      {:witness, :get, "/me/gitea", :MeController, :gitea},
      {:witness, :put, "/me/gitea/password", :MeController, :set_gitea_password},
      {:witness, :get, "/me/push", :MeController, :push},
      {:witness, :post, "/me/push", :MeController, :subscribe_push},
      {:witness, :delete, "/me/push", :MeController, :unsubscribe_push},
      {:witness, :post, "/me/push/test", :MeController, :test_push},
      {:witness, :post, "/me/push/decline", :MeController, :decline_push},
      {:witness, :post, "/me/invite", :MeController, :redeem_invite},
      {:witness, :post, "/feedback", :FeedbackController, :create},
      {:witness, :get, "/me/feedback", :FeedbackController, :mine},
      {:witness, :get, "/platform/feedback", :FeedbackController, :index},
      {:witness, :get, "/platform/feedback/:number", :FeedbackController, :show},
      {:witness, :post, "/platform/feedback/:number/status", :FeedbackController, :move},
      {:witness, :post, "/platform/feedback/:number/candidate", :FeedbackController, :convert},
      {:witness, :get, "/platform", :OperatorController, :show},
      {:witness, :put, "/platform/gate", :OperatorController, :set_gate},
      {:witness, :put, "/platform/span-policy", :OperatorController, :set_span_policy},
      {:witness, :put, "/platform/triage", :OperatorController, :set_triage},
      {:witness, :post, "/platform/residents/:slug/formation", :OperatorController,
       :return_to_formation},
      {:witness, :post, "/platform/roles", :OperatorController, :grant},
      {:witness, :delete, "/platform/roles", :OperatorController, :revoke},
      {:witness, :get, "/platform/invites", :OperatorController, :invites},
      {:witness, :post, "/platform/invites", :OperatorController, :issue_invite},
      {:witness, :delete, "/platform/invites/:id", :OperatorController, :revoke_invite},
      {:witness, :get, "/tokens", :TokenController, :index},
      {:witness, :post, "/tokens", :TokenController, :create},
      {:witness, :delete, "/tokens/:hash", :TokenController, :delete},
      {:witness, :get, "/unread", :UnreadController, :index},
      {:witness, :put, "/unread", :UnreadController, :mark},
      {:witness, :post, "/me/socket-token", :MeController, :socket_token}
    ]
  end
end
