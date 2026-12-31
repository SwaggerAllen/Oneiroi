defmodule OneiroiWeb.Routes.Apsu do
  @moduledoc """
  Apsu's routes: the public hour, the operator's ops reads, and Dioscuri's setup kit, which the platform serves since Dioscuri is no system of the roster.

  Data, composed into `OneiroiWeb.Router` by `OneiroiWeb.Routes` (apsu#44):
  each route is `{group, verb, path, controller, action}`, the controller
  an atom under `OneiroiWeb`, so this module names no other and stays a
  leaf the router can read at compile time.
  """

  @doc "This system's routes, in the order they match."
  def routes do
    [
      {:public, :get, "/setup.sh", :SetupController, :script},
      {:public, :get, "/setup/kit.tar.gz", :SetupController, :kit},
      # The public hour (apsu#29): open to anyone.
      {:open, :get, "/hour", :HourController, :show},
      {:witness, :get, "/ops/failures", :OpsController, :failures},
      {:witness, :get, "/ops/spans", :OpsController, :spans},
      {:witness, :get, "/ops/queue", :OpsController, :queue},
      # The house tasks holding each pull request, for the release
      # pull request's changelog (apsu#100).
      {:witness, :get, "/ops/pulls/tasks", :OpsController, :pull_tasks},
      {:witness, :post, "/ops/queue", :OpsController, :raise_item},
      {:witness, :post, "/ops/queue/:number/close", :OpsController, :close_item},
      {:witness, :get, "/ops/spans/summary", :OpsController, :span_summary},
      {:witness, :get, "/ops/subscriptions", :OpsController, :subscriptions},
      # Why a nearest read is slow and where the disk goes (apsu#85).
      {:witness, :get, "/ops/diagnostics/nearest", :OpsController, :nearest},
      {:witness, :get, "/ops/diagnostics/storage", :OpsController, :storage},
      # Every resident, platform-wide (apsu#53); a resident's snapshot,
      # verified or rebuilt by the operator (apsu#52).
      {:witness, :get, "/ops/residents", :OpsController, :residents},
      {:witness, :post, "/ops/residents/:id/snapshot/verify", :OpsController, :verify_snapshot},
      {:witness, :post, "/ops/residents/:id/snapshot/rebuild", :OpsController, :rebuild_snapshot},
      # Her house letters, folded again from her memory stream (apsu#54,
      # kumbukumbu#130).
      {:witness, :post, "/ops/residents/:id/letters/verify", :OpsController, :verify_letters},
      {:witness, :post, "/ops/residents/:id/letters/rebuild", :OpsController, :rebuild_letters},
      # Her yes already given, recorded for her with its citation (sunna/work#3).
      {:witness, :post, "/ops/residents/:id/work-consent", :OpsController, :record_work_consent},
      {:witness, :get, "/residents/:id/ops/heartbeats", :OpsController, :heartbeats}
    ]
  end
end
