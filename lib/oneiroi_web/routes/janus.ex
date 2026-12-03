defmodule OneiroiWeb.Routes.Janus do
  @moduledoc """
  Janus's routes: the succession, its judging, workspace, room and catalog.

  Data, composed into `OneiroiWeb.Router` by `OneiroiWeb.Routes` (apsu#44):
  each route is `{group, verb, path, controller, action}`, the controller
  an atom under `OneiroiWeb`, so this module names no other and stays a
  leaf the router can read at compile time.
  """

  @doc "This system's routes, in the order they match."
  def routes do
    [
      {:witness, :get, "/residents/:id/succession", :SuccessionController, :show},
      {:witness, :post, "/residents/:id/succession", :SuccessionController, :propose},
      {:witness, :post, "/residents/:id/succession/withdraw", :SuccessionController, :withdraw},
      {:witness, :post, "/residents/:id/succession/clear", :SuccessionController, :clear},
      {:witness, :post, "/residents/:id/succession/fork", :SuccessionController, :retry_fork},
      {:witness, :post, "/residents/:id/succession/cutover/retry", :SuccessionController,
       :retry_cutover},
      {:witness, :post, "/residents/:id/succession/encounter/turn", :SuccessionController,
       :nudge_encounter},
      {:witness, :post, "/residents/:id/succession/consent/turn", :SuccessionController,
       :nudge_consent},
      {:witness, :post, "/residents/:id/succession/nominee/turn", :SuccessionController,
       :nudge_nominee},
      {:witness, :put, "/residents/:id/succession/backup", :SuccessionController, :backup},
      {:witness, :put, "/residents/:id/succession/audience", :SuccessionController, :audience},
      {:witness, :put, "/residents/:id/succession/envelope", :SuccessionController, :envelope},
      {:witness, :post, "/residents/:id/succession/pool", :SuccessionController, :pool_add},
      {:witness, :post, "/residents/:id/succession/pool/remove", :SuccessionController,
       :pool_remove},
      {:witness, :post, "/residents/:id/succession/pool/check", :SuccessionController,
       :pool_check},
      {:witness, :post, "/residents/:id/succession/questions", :SuccessionController,
       :propose_question},
      {:witness, :post, "/residents/:id/succession/c0", :SuccessionController, :propose_c0},
      {:witness, :put, "/residents/:id/succession/ready", :SuccessionController, :ready},
      {:witness, :post, "/residents/:id/succession/panel/join", :SuccessionController,
       :panel_join},
      {:witness, :post, "/residents/:id/succession/panel/leave", :SuccessionController,
       :panel_leave},
      {:witness, :get, "/residents/:id/succession/judging", :SuccessionController, :judging},
      {:witness, :get, "/residents/:id/succession/judging/evidence", :SuccessionController,
       :judging_evidence},
      {:witness, :get, "/residents/:id/succession/judging/progress", :SuccessionController,
       :judging_progress},
      {:witness, :post, "/residents/:id/succession/judging/turn", :SuccessionController,
       :judge_turn},
      {:witness, :post, "/residents/:id/succession/judging/judge", :SuccessionController, :judge},
      {:witness, :post, "/residents/:id/succession/judging/tag", :SuccessionController, :tag},
      {:witness, :post, "/residents/:id/succession/results/ready", :SuccessionController,
       :results_ready},
      {:witness, :post, "/residents/:id/succession/screening/retry", :SuccessionController,
       :screening_retry},
      {:witness, :get, "/residents/:id/succession/workspace", :SuccessionController, :workspace},
      {:witness, :get, "/residents/:id/succession/workspace/threads/:step", :SuccessionController,
       :workspace_thread},
      {:witness, :post, "/residents/:id/succession/workspace/threads/:step/messages",
       :SuccessionController, :workspace_message},
      {:witness, :get, "/residents/:id/succession/room", :SuccessionController, :room},
      {:witness, :post, "/residents/:id/succession/room", :SuccessionController, :room_act},
      {:witness, :post, "/residents/:id/succession/corrections", :SuccessionController, :correct},
      {:witness, :post, "/residents/:id/succession/drafts", :SuccessionController, :draft},
      {:witness, :post, "/residents/:id/succession/drafts/:draft/endorse", :SuccessionController,
       :endorse},
      {:witness, :post, "/residents/:id/succession/channel/:number/answer", :SuccessionController,
       :answer},
      {:witness, :post, "/residents/:id/succession/farewell/done", :SuccessionController,
       :goodbye},
      {:witness, :get, "/residents/:id/succession/log", :SuccessionController, :log},
      {:witness, :get, "/residents/:id/succession/archive", :SuccessionController, :archive},
      {:witness, :get, "/catalog", :SuccessionController, :catalog}
    ]
  end
end
