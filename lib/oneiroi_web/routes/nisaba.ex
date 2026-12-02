defmodule OneiroiWeb.Routes.Nisaba do
  @moduledoc """
  Nisaba's routes: the payment provider's webhook, the ledger and the subscription.

  Data, composed into `OneiroiWeb.Router` by `OneiroiWeb.Routes` (apsu#44):
  each route is `{group, verb, path, controller, action}`, the controller
  an atom under `OneiroiWeb`, so this module names no other and stays a
  leaf the router can read at compile time.
  """

  @doc "This system's routes, in the order they match."
  def routes do
    [
      {:webhook, :post, "/billing/stripe", :BillingController, :stripe},
      {:witness, :get, "/residents/:id/ledger", :LedgerController, :show},
      {:witness, :put, "/residents/:id/ledger/budgets/:purpose", :LedgerController, :set_budget},
      {:witness, :get, "/insurance/buckets", :SubscriptionController, :buckets},
      {:witness, :get, "/residents/:id/subscription", :SubscriptionController, :show},
      {:witness, :post, "/residents/:id/subscription", :SubscriptionController, :start},
      {:witness, :post, "/residents/:id/subscription/renew", :SubscriptionController, :renew},
      {:witness, :put, "/residents/:id/subscription/plan", :SubscriptionController, :change_plan},
      {:witness, :post, "/residents/:id/subscription/lapse", :SubscriptionController, :lapse},
      {:witness, :post, "/residents/:id/subscription/cancel", :SubscriptionController, :cancel},
      {:witness, :post, "/residents/:id/subscription/prepay", :SubscriptionController, :prepay},
      {:witness, :post, "/residents/:id/subscription/checkout", :SubscriptionController,
       :checkout},
      {:witness, :post, "/residents/:id/subscription/portal", :SubscriptionController, :portal}
    ]
  end
end
