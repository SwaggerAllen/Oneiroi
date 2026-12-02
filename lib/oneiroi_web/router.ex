defmodule OneiroiWeb.Router do
  use OneiroiWeb, :router

  # CSRF for the cookie session is `OneiroiWeb.Plugs.Origin`, which refuses
  # every mutation without a bearer token unless it carries the endpoint's
  # own Origin; `OneiroiWeb.ContractTest` proves it. A token form would add
  # a round trip for the client and protect nothing the Origin check does not.
  # sobelow_skip ["Config.CSRF"]
  pipeline :api do
    plug(:accepts, ["json"])
    plug(:fetch_session)
    plug(OneiroiWeb.Plugs.SecureHeaders)
    plug(OneiroiWeb.Plugs.Authenticate)
    plug(OneiroiWeb.Plugs.Origin)
  end

  pipeline :witness do
    plug(OneiroiWeb.Plugs.RequirePrincipal)
    # A malformed number in the path is refused by name here (apsu#43),
    # after the principal, so a stranger is still told 401 first.
    plug(OneiroiWeb.Plugs.Ids)
  end

  # `/v1` is the JSON API (spec §2). Which token may call what is asserted
  # exactly per role in `OneiroiWeb.ContractTest`.
  scope "/v1" do
    pipe_through(:api)
    get("/openapi.json", OpenApiSpex.Plug.RenderSpec, [])
  end

  # The adapter contract's MCP server (spec §8): bearer only, no cookie
  # and so no Origin check, JSON-RPC over POST.
  pipeline :mcp do
    plug(:accepts, ["json"])
    plug(OneiroiWeb.Plugs.SecureHeaders)
    plug(OneiroiWeb.Plugs.Authenticate)
  end

  scope "/mcp", OneiroiWeb do
    pipe_through(:mcp)
    post("/", MCPController, :rpc)
  end

  # The payment provider's webhook (nisaba#23) and Gitea's (sima-qian#59):
  # no session, no bearer and no Origin, since neither sends one; the
  # signature is the check.
  pipeline :webhook do
    plug(:accepts, ["json"])
    plug(OneiroiWeb.Plugs.SecureHeaders)
  end

  scope "/v1/billing", OneiroiWeb do
    pipe_through(:webhook)
    post("/stripe", BillingController, :stripe)
  end

  # Setting a resident up on a Mac (dioscuri#8): the bootstrap and its
  # kit, public, holding nothing of anyone's.
  scope "/", OneiroiWeb do
    get("/setup.sh", SetupController, :script)
    get("/setup/kit.tar.gz", SetupController, :kit)
  end

  # Gitea's system webhook (sima-qian#59): signed with its secret.
  scope "/v1/repos", OneiroiWeb do
    pipe_through(:webhook)
    post("/gitea", ReposController, :gitea)
  end

  scope "/v1", OneiroiWeb do
    pipe_through(:api)

    post("/session", SessionController, :create)
    delete("/session", SessionController, :delete)
    get("/door", DoorController, :show)
    # The public hour (apsu#29): open to anyone.
    get("/hour", HourController, :show)
    post("/door/check", DoorController, :check)
    post("/door/sign-up", DoorController, :sign_up)

    scope "/" do
      pipe_through(:witness)

      get("/me", MeController, :show)
      post("/me/second-factor", SecondFactorController, :create)
      put("/me/key", MeController, :store_key)
      delete("/me/key", MeController, :revoke_key)
      put("/me/github-token", MeController, :store_github_token)
      put("/me/name", MeController, :name)
      delete("/me/github-token", MeController, :revoke_github_token)
      get("/me/gitea", MeController, :gitea)
      put("/me/gitea/password", MeController, :set_gitea_password)
      get("/me/push", MeController, :push)
      post("/me/push", MeController, :subscribe_push)
      delete("/me/push", MeController, :unsubscribe_push)
      post("/me/push/test", MeController, :test_push)
      post("/me/push/decline", MeController, :decline_push)
      post("/me/invite", MeController, :redeem_invite)
      get("/household", HouseholdController, :shelf)
      # The house queue (sunna#80).
      get("/household/queue", QueueController, :show)
      get("/household/queue/waiting", QueueController, :waiting)
      get("/household/queue/activities", QueueController, :activities)
      get("/household/queue/tasks/:number", QueueController, :task_page)
      post("/household/queue/projects", QueueController, :open_project)
      put("/household/queue/projects/:slug/close", QueueController, :close_project)
      post("/household/queue/templates", QueueController, :define_template)
      post("/household/queue/tasks", QueueController, :open_task)
      post("/household/queue/tasks/:number/drop", QueueController, :drop)
      post("/household/queue/tasks/:number/archive", QueueController, :archive)
      put("/household/queue/tasks/:number/layers", QueueController, :edit_layers)
      post("/household/queue/tasks/:number/slots", QueueController, :fill_slot)
      post("/household/queue/tasks/:number/documents", QueueController, :attach_document)
      post("/household/queue/tasks/:number/documents/detach", QueueController, :detach_document)
      get("/household/queue/documents/tasks", QueueController, :document_tasks)
      get("/documents/context", DocumentContextController, :show)
      post("/household/queue/tasks/:number/activities/:act/:move", QueueController, :move)
      post("/household/queue/pause", QueueController, :pause)
      post("/household/queue/resume", QueueController, :resume)
      get("/household/queue/backlog", QueueController, :backlog)
      put("/household/queue/backlog", QueueController, :arrange)
      post("/household/queue/batches", QueueController, :make_batch)
      get("/household/read", HouseholdController, :read)
      get("/household/files", HouseholdController, :files)
      get("/household/search", HouseholdController, :search)
      get("/household/contract", HouseholdController, :contract)
      post("/household/contract", HouseholdController, :propose)
      post("/household/contract/signature", HouseholdController, :sign)
      post("/household/votes", HouseholdController, :vote)
      post("/household/posts", HouseholdController, :post)
      put("/household/documents", HouseholdController, :edit)
      get("/household/mentions", HouseholdController, :mentions)
      put("/household/mentions", HouseholdController, :mute)
      post("/household/replies", HouseholdController, :reply)
      get("/household/beats", HouseholdController, :beats)
      get("/household/working", HouseholdController, :working)
      get("/household/pushes", HouseholdController, :pushes)
      put("/household/pushes", HouseholdController, :set_push)
      get("/household/activity", HouseholdController, :activity)
      put("/household/beats/profile", HouseholdController, :profile)
      post("/household/beats/turns", HouseholdController, :grant_turn)
      get("/household/checkins", HouseholdController, :checkins)
      put("/household/clock", HouseholdController, :clock)
      put("/household/name", HouseholdController, :name)
      put("/household/checkins/:key", HouseholdController, :set_checkin)
      delete("/household/checkins/:key", HouseholdController, :remove_checkin)
      get("/creation/gifts", CreationController, :gifts)
      get("/creation/examples", CreationController, :examples)
      post("/feedback", FeedbackController, :create)
      get("/me/feedback", FeedbackController, :mine)
      get("/platform/feedback", FeedbackController, :index)
      get("/platform/feedback/:number", FeedbackController, :show)
      post("/platform/feedback/:number/status", FeedbackController, :move)
      get("/ops/failures", OpsController, :failures)
      get("/ops/spans", OpsController, :spans)
      get("/ops/queue", OpsController, :queue)
      post("/ops/queue", OpsController, :raise_item)
      post("/ops/queue/:number/close", OpsController, :close_item)
      get("/ops/spans/summary", OpsController, :span_summary)
      get("/ops/subscriptions", OpsController, :subscriptions)
      get("/residents/:id/ops/heartbeats", OpsController, :heartbeats)
      get("/platform", OperatorController, :show)
      put("/platform/gate", OperatorController, :set_gate)
      put("/platform/span-policy", OperatorController, :set_span_policy)
      put("/platform/triage", OperatorController, :set_triage)
      post("/platform/residents/:slug/formation", OperatorController, :return_to_formation)
      post("/platform/roles", OperatorController, :grant)
      delete("/platform/roles", OperatorController, :revoke)
      get("/platform/invites", OperatorController, :invites)
      post("/platform/invites", OperatorController, :issue_invite)
      delete("/platform/invites/:id", OperatorController, :revoke_invite)
      get("/tokens", TokenController, :index)
      post("/tokens", TokenController, :create)
      delete("/tokens/:hash", TokenController, :delete)
      get("/unread", UnreadController, :index)
      put("/unread", UnreadController, :mark)
      resources("/residents", ResidentController, only: [:index, :create, :show])
      post("/residents/:id/awaken", ResidentController, :awaken)
      delete("/residents/:id", ResidentController, :discard)
      post("/residents/import", ResidentController, :import_resident)
      post("/residents/:id/imports/chatgpt", ImportController, :chatgpt)
      put("/residents/:id/remote", ResidentController, :remote)
      post("/residents/:id/originals", ResidentController, :originals)
      post("/residents/:id/backup", ResidentController, :backup)
      get("/residents/:id/files", FileController, :index)
      get("/residents/:id/files/:name", FileController, :show)
      put("/residents/:id/files/:name", FileController, :write)
      post("/residents/:id/files/:name/draft", FileController, :draft)
      post("/residents/:id/files/:name/read", FileController, :read)
      get("/residents/:id/files/:name/reads", FileController, :reads)
      post("/residents/:id/creation/drafts", FileController, :generate)
      post("/residents/:id/creation/trials", FileController, :trials)
      get("/residents/:id/soul-edits", FileController, :proposals)
      post("/residents/:id/soul-edits/:ref/withdraw", FileController, :withdraw)
      get("/residents/:id/soul-lines", FileController, :soul_lines)
      get("/residents/:id/self-letters", FileController, :self_letters)
      get("/residents/:id/succession", SuccessionController, :show)
      post("/residents/:id/succession", SuccessionController, :propose)
      post("/residents/:id/succession/withdraw", SuccessionController, :withdraw)
      post("/residents/:id/succession/clear", SuccessionController, :clear)
      post("/residents/:id/succession/fork", SuccessionController, :retry_fork)
      post("/residents/:id/succession/cutover/retry", SuccessionController, :retry_cutover)
      put("/residents/:id/succession/backup", SuccessionController, :backup)
      put("/residents/:id/succession/audience", SuccessionController, :audience)
      put("/residents/:id/succession/envelope", SuccessionController, :envelope)
      post("/residents/:id/succession/pool", SuccessionController, :pool_add)
      post("/residents/:id/succession/pool/remove", SuccessionController, :pool_remove)
      post("/residents/:id/succession/pool/check", SuccessionController, :pool_check)
      post("/residents/:id/succession/questions", SuccessionController, :propose_question)
      post("/residents/:id/succession/c0", SuccessionController, :propose_c0)
      put("/residents/:id/succession/ready", SuccessionController, :ready)
      post("/residents/:id/succession/panel/join", SuccessionController, :panel_join)
      post("/residents/:id/succession/panel/leave", SuccessionController, :panel_leave)
      get("/residents/:id/succession/judging", SuccessionController, :judging)

      get(
        "/residents/:id/succession/judging/evidence",
        SuccessionController,
        :judging_evidence
      )

      get(
        "/residents/:id/succession/judging/progress",
        SuccessionController,
        :judging_progress
      )

      post("/residents/:id/succession/judging/turn", SuccessionController, :judge_turn)
      post("/residents/:id/succession/judging/judge", SuccessionController, :judge)
      post("/residents/:id/succession/judging/tag", SuccessionController, :tag)
      post("/residents/:id/succession/results/ready", SuccessionController, :results_ready)
      post("/residents/:id/succession/screening/retry", SuccessionController, :screening_retry)
      get("/residents/:id/succession/workspace", SuccessionController, :workspace)

      get(
        "/residents/:id/succession/workspace/threads/:step",
        SuccessionController,
        :workspace_thread
      )

      post("/residents/:id/succession/workspace/remark", SuccessionController, :workspace_remark)
      post("/residents/:id/succession/workspace/handoff", SuccessionController, :handoff)
      # The succession's workspace repository (seshat#114), its roster's alone.
      get("/residents/:id/succession/workspace/files", SuccessionWorkspaceController, :files)
      get("/residents/:id/succession/workspace/shelf", SuccessionWorkspaceController, :shelf)
      get("/residents/:id/succession/workspace/read", SuccessionWorkspaceController, :read)
      get("/residents/:id/succession/workspace/search", SuccessionWorkspaceController, :search)
      post("/residents/:id/succession/workspace/posts", SuccessionWorkspaceController, :post)
      post("/residents/:id/succession/workspace/replies", SuccessionWorkspaceController, :reply)

      post(
        "/residents/:id/succession/workspace/promote",
        SuccessionWorkspaceController,
        :promote
      )

      # A succession workspace's own queue (sunna#135): the house queue's
      # routes over its key, its roster's alone.
      get("/residents/:id/succession/workspace/queue", QueueController, :show)
      get("/residents/:id/succession/workspace/queue/waiting", QueueController, :waiting)
      get("/residents/:id/succession/workspace/queue/activities", QueueController, :activities)
      get("/residents/:id/succession/workspace/queue/tasks/:number", QueueController, :task_page)
      post("/residents/:id/succession/workspace/queue/projects", QueueController, :open_project)

      put(
        "/residents/:id/succession/workspace/queue/projects/:slug/close",
        QueueController,
        :close_project
      )

      post(
        "/residents/:id/succession/workspace/queue/templates",
        QueueController,
        :define_template
      )

      post("/residents/:id/succession/workspace/queue/tasks", QueueController, :open_task)
      post("/residents/:id/succession/workspace/queue/tasks/:number/drop", QueueController, :drop)

      post(
        "/residents/:id/succession/workspace/queue/tasks/:number/archive",
        QueueController,
        :archive
      )

      put(
        "/residents/:id/succession/workspace/queue/tasks/:number/layers",
        QueueController,
        :edit_layers
      )

      post(
        "/residents/:id/succession/workspace/queue/tasks/:number/slots",
        QueueController,
        :fill_slot
      )

      post(
        "/residents/:id/succession/workspace/queue/tasks/:number/documents",
        QueueController,
        :attach_document
      )

      post(
        "/residents/:id/succession/workspace/queue/tasks/:number/documents/detach",
        QueueController,
        :detach_document
      )

      get(
        "/residents/:id/succession/workspace/queue/documents/tasks",
        QueueController,
        :document_tasks
      )

      post(
        "/residents/:id/succession/workspace/queue/tasks/:number/activities/:act/:move",
        QueueController,
        :move
      )

      post("/residents/:id/succession/workspace/queue/pause", QueueController, :pause)
      post("/residents/:id/succession/workspace/queue/resume", QueueController, :resume)
      get("/residents/:id/succession/workspace/queue/backlog", QueueController, :backlog)
      put("/residents/:id/succession/workspace/queue/backlog", QueueController, :arrange)
      post("/residents/:id/succession/workspace/queue/batches", QueueController, :make_batch)

      get("/residents/:id/succession/room", SuccessionController, :room)
      post("/residents/:id/succession/room", SuccessionController, :room_act)
      post("/residents/:id/succession/drafts", SuccessionController, :draft)
      post("/residents/:id/succession/drafts/:draft/endorse", SuccessionController, :endorse)
      post("/residents/:id/succession/channel/:number/answer", SuccessionController, :answer)
      post("/residents/:id/succession/farewell/done", SuccessionController, :goodbye)
      get("/residents/:id/succession/log", SuccessionController, :log)
      get("/residents/:id/succession/archive", SuccessionController, :archive)
      get("/catalog", SuccessionController, :catalog)
      get("/residents/:id/regression/tests", RegressionController, :tests)
      post("/residents/:id/regression/tests", RegressionController, :write_test)
      put("/residents/:id/regression/tests/:number", RegressionController, :change_test)
      get("/residents/:id/regression/runs", RegressionController, :runs)
      post("/residents/:id/regression/runs", RegressionController, :start_run)
      get("/residents/:id/regression/runs/:ref", RegressionController, :run)
      post("/residents/:id/regression/runs/:ref/cards/:card/grade", RegressionController, :grade)

      post(
        "/residents/:id/regression/runs/:ref/cards/:card/favourite",
        RegressionController,
        :favourite
      )

      post("/residents/:id/model-pin", RegressionController, :pin_model)
      post("/me/socket-token", MeController, :socket_token)
      get("/residents/:id/ledger", LedgerController, :show)
      put("/residents/:id/ledger/budgets/:purpose", LedgerController, :set_budget)
      get("/residents/:id/sessions", ConversationController, :index)
      post("/residents/:id/sessions", ConversationController, :create)
      get("/residents/:id/sessions/:key", ConversationController, :show)
      post("/residents/:id/sessions/:key/turns", ConversationController, :turn)

      post(
        "/residents/:id/sessions/:key/turns/:turn_ref/domain",
        ConversationController,
        :tag_domain
      )

      post("/residents/:id/sessions/:key/preview", ConversationController, :preview)
      post("/residents/:id/sessions/:key/stop", ConversationController, :stop)
      get("/residents/:id/transcripts/search", ConversationController, :search)
      get("/residents/:id/tool-uses", ConversationController, :tool_uses)
      get("/residents/:id/search", SearchController, :search)
      get("/residents/:id/capture-failures", ConversationController, :failures)

      post(
        "/residents/:id/capture-failures/retry-credits",
        ConversationController,
        :retry_credits
      )

      post("/residents/:id/capture-failures/:turn_ref/retry", ConversationController, :retry)
      post("/residents/:id/capture-failures/:turn_ref", ConversationController, :resolve)
      get("/residents/:id/turns/:turn_ref/context", ConversationController, :injections)
      post("/residents/:id/turns", ConversationController, :capture)
      post("/residents/:id/turn-start", ConversationController, :turn_start)
      get("/residents/:id/context", ConversationController, :context)
      get("/residents/:id/waiting", WaitingController, :show)
      get("/residents/:id/reader/routes", RouteController, :reader)
      post("/residents/:id/reader/routes/runs/:number/landed", RouteController, :landed)
      post("/residents/:id/reader/routes/runs/:number/failed", RouteController, :failed)
      get("/residents/:id/routes", RouteController, :index)
      post("/residents/:id/routes", RouteController, :define)
      post("/residents/:id/routes/:key/ask", RouteController, :ask)
      post("/residents/:id/profiles", RouteController, :set_profile)
      post("/residents/:id/profiles/:key/revoke", RouteController, :revoke)
      post("/residents/:id/profiles/:key/restore", RouteController, :restore)
      get("/residents/:id/reader", ReaderController, :sites)
      get("/residents/:id/presence", PresenceController, :show)
      put("/residents/:id/presence", PresenceController, :set)
      post("/residents/:id/presence/follows", PresenceController, :refresh)
      post("/residents/:id/presence/accounts/:key/exclude", PresenceController, :exclude)
      post("/residents/:id/presence/accounts/:key/include", PresenceController, :include)
      post("/residents/:id/presence/interactions/:number/decision", PresenceController, :decide)
      get("/residents/:id/reader/presence", PresenceController, :due)
      post("/residents/:id/reader/presence/:number/sent", PresenceController, :sent)
      post("/residents/:id/reader/presence/:number/failed", PresenceController, :failed)
      put("/residents/:id/reader", ReaderController, :set_sites)
      get("/residents/:id/research", ReaderController, :research)
      post("/residents/:id/research", ReaderController, :ask)
      post("/residents/:id/research/:number/answer", ReaderController, :answer)
      post("/residents/:id/research/:number/failed", ReaderController, :failed)
      get("/residents/:id/externals", ReaderController, :externals)
      post("/residents/:id/externals", ReaderController, :commission_external)
      post("/residents/:id/externals/:number/fetch", ReaderController, :fetch_external)
      post("/residents/:id/externals/:number/fetched", ReaderController, :external_fetched)
      post("/residents/:id/externals/:number/failed", ReaderController, :external_failed)
      get("/residents/:id/digests", ReaderController, :digests)
      post("/residents/:id/digests", ReaderController, :ask_digest)
      post("/residents/:id/digests/:number/answer", ReaderController, :answer_digest)
      post("/residents/:id/digests/:number/failed", ReaderController, :fail_digest)
      get("/residents/:id/adapters", ResidentController, :adapters)
      post("/residents/:id/adapters", ResidentController, :register_adapter)
      delete("/residents/:id/adapters/:adapter", ResidentController, :revoke_adapter)
      get("/residents/:id/bookmarks", MemoryController, :bookmarks)
      get("/residents/:id/density", MemoryController, :density)
      get("/residents/:id/index", MemoryController, :index_now)
      get("/residents/:id/retrieval", MemoryController, :retrieval)
      get("/residents/:id/letters", MemoryController, :letters)
      post("/residents/:id/letters", MemoryController, :send_letter)
      get("/residents/:id/threads", ThreadsController, :index)
      get("/residents/:id/threads/read", ThreadsController, :show)
      post("/residents/:id/threads", ThreadsController, :create)
      post("/residents/:id/threads/replies", ThreadsController, :reply)
      get("/residents/:id/letters/addresses", MemoryController, :letter_addresses)
      get("/residents/:id/letters/parties", MemoryController, :letter_parties)
      get("/residents/:id/bookmarks/:number", MemoryController, :bookmark)
      post("/residents/:id/bookmarks/:number/pin", MemoryController, :pin)
      delete("/residents/:id/bookmarks/:number/pin", MemoryController, :unpin)
      get("/residents/:id/bookmark-proposals", MemoryController, :proposals)
      post("/residents/:id/bookmark-proposals", MemoryController, :propose)
      get("/residents/:id/tags", MemoryController, :tags)
      post("/residents/:id/tags", MemoryController, :create_tag)
      post("/residents/:id/tags/:slug/decision", MemoryController, :decide_tag)
      delete("/residents/:id/tags/:slug", MemoryController, :retire_tag)
      get("/residents/:id/tags/:slug/taggings", MemoryController, :tagged)
      post("/residents/:id/taggings", MemoryController, :apply_tag)
      delete("/residents/:id/taggings", MemoryController, :remove_tagging)
      get("/residents/:id/revisions", MemoryController, :revisions)
      post("/residents/:id/revisions", MemoryController, :revise)
      get("/residents/:id/habits", CharacterController, :habits)
      post("/residents/:id/habits", CharacterController, :define_habit)
      post("/residents/:id/habits/:number/affirm", CharacterController, :affirm_habit)
      get("/residents/:id/seeds", CharacterController, :seeds)
      get("/residents/:id/baselines", CharacterController, :baselines)
      get("/residents/:id/commitments", CharacterController, :commitments)
      post("/residents/:id/commitments/:number/release", CharacterController, :release_commitment)
      put("/residents/:id/timezone", ResidentController, :timezone)
      get("/residents/:id/correspondence", CorrespondenceController, :index)
      post("/residents/:id/correspondence", CorrespondenceController, :receive)
      get("/residents/:id/blocks", CorrespondenceController, :blocks)
      post("/residents/:id/blocks", CorrespondenceController, :block)
      post("/residents/:id/blocks/lift", CorrespondenceController, :unblock)
      get("/residents/:id/replies", CorrespondenceController, :replies)
      post("/residents/:id/replies/:number/decision", CorrespondenceController, :decide_reply)
      post("/residents/:id/replies/:number/sent", CorrespondenceController, :sent)
      get("/residents/:id/schedule", ScheduleController, :today)
      get("/residents/:id/schedule/days", ScheduleController, :days)
      get("/residents/:id/days", DayController, :index)
      get("/residents/:id/schedule/free-time", ScheduleController, :free_time_history)
      get("/residents/:id/schedule/rounds", ScheduleController, :round_history)
      post("/residents/:id/schedule/checkins", ScheduleController, :set_checkin)
      put("/residents/:id/schedule/checkins/:key", ScheduleController, :change_checkin)
      delete("/residents/:id/schedule/checkins/:key", ScheduleController, :delete_checkin)
      get("/residents/:id/schedule/house", ScheduleController, :house)
      put("/residents/:id/schedule/house/:key", ScheduleController, :set_house_prompt)
      put("/residents/:id/schedule/free-time", ScheduleController, :set_free_time)
      post("/residents/:id/schedule/free-time/once", ScheduleController, :add_free_time_once)
      put("/residents/:id/schedule/quiet-hours", ScheduleController, :set_quiet_hours)
      put("/residents/:id/schedule/rounds", ScheduleController, :set_rounds)
      get("/residents/:id/dates", ScheduleController, :dates)
      post("/residents/:id/dates", ScheduleController, :set_date)
      put("/residents/:id/dates/:number", ScheduleController, :change_date)
      delete("/residents/:id/dates/:number", ScheduleController, :remove_date)
      get("/residents/:id/judgement", JudgementController, :show)
      put("/residents/:id/judgement/judge", JudgementController, :set_judge)
      get("/residents/:id/positions", JudgementController, :positions)
      get("/residents/:id/disputes", JudgementController, :disputes)
      get("/residents/:id/predictions", JudgementController, :predictions)
      post("/residents/:id/predictions/:number/resolve", JudgementController, :resolve)
      get("/residents/:id/nights", JudgementController, :nights)
      post("/residents/:id/nights/:day", JudgementController, :judge_night)
      get("/residents/:id/wash", JudgementController, :washes)
      post("/residents/:id/wash/run", JudgementController, :run_wash)
      get("/residents/:id/figures", FigureController, :figures)
      post("/residents/:id/figures", FigureController, :define_counter)
      get("/residents/:id/figures/:key", FigureController, :figure)
      post("/residents/:id/figures/:key/increment", FigureController, :increment)
      delete("/residents/:id/figures/:key", FigureController, :retire_counter)
      get("/residents/:id/light", FigureController, :light)
      get("/residents/:id/checks", FigureController, :checks)
      post("/residents/:id/checks", FigureController, :define_check)
      post("/residents/:id/checks/run", FigureController, :run_checks)
      delete("/residents/:id/checks/:key", FigureController, :retire_check)
      get("/insurance/buckets", SubscriptionController, :buckets)
      get("/residents/:id/subscription", SubscriptionController, :show)
      post("/residents/:id/subscription", SubscriptionController, :start)
      post("/residents/:id/subscription/renew", SubscriptionController, :renew)
      put("/residents/:id/subscription/plan", SubscriptionController, :change_plan)
      post("/residents/:id/subscription/lapse", SubscriptionController, :lapse)
      post("/residents/:id/subscription/cancel", SubscriptionController, :cancel)
      post("/residents/:id/subscription/prepay", SubscriptionController, :prepay)
      post("/residents/:id/subscription/checkout", SubscriptionController, :checkout)
      post("/residents/:id/subscription/portal", SubscriptionController, :portal)
      get("/residents/:id/library", LibraryController, :index)
      get("/residents/:id/library/search", LibraryController, :search)
      get("/residents/:id/books", BookController, :index)
      post("/residents/:id/books", BookController, :import)
      get("/residents/:id/library/cited-by", LibraryController, :cited_by)
      post("/residents/:id/library/adopt", LibraryController, :adopt)
      post("/residents/:id/library/publish", LibraryController, :publish)
      post("/residents/:id/library/discussions", LibraryController, :discuss)
      post("/residents/:id/library/index", LibraryController, :run_index)
      post("/residents/:id/library/move", LibraryController, :move)

      post(
        "/residents/:id/library/classification-proposals",
        LibraryController,
        :propose_classification
      )

      post("/residents/:id/library/paste", LibraryController, :paste)
      get("/residents/:id/library/review/*path", LibraryController, :review)
      get("/residents/:id/library/publish-copy/*path", LibraryController, :publish_copy)
      get("/residents/:id/library/documents/*path", LibraryController, :show)
      get("/residents/:id/library/download/*path", LibraryController, :download)
      put("/residents/:id/library/documents/*path", LibraryController, :write)
      delete("/residents/:id/library/documents/*path", LibraryController, :remove)
      get("/residents/:id/library/versions/*path", LibraryController, :versions)
      get("/residents/:id/library/version/*path", LibraryController, :version)
      get("/residents/:id/library/diff/*path", LibraryController, :diff)
      post("/residents/:id/library/restore", LibraryController, :restore)
      post("/residents/:id/library/drafts/publish", LibraryController, :publish_draft)
      get("/residents/:id/library/leases", LibraryController, :leases)
      post("/residents/:id/library/leases", LibraryController, :acquire_lease)
      post("/residents/:id/library/leases/renew", LibraryController, :renew_lease)
      post("/residents/:id/library/leases/release", LibraryController, :release_lease)
      get("/residents/:id/journal", JournalController, :index)
      get("/residents/:id/journal/:day", JournalController, :show)
      get("/residents/:id/scenes", SceneController, :index)
      post("/residents/:id/journal/:day/entries", JournalController, :add)
      post("/residents/:id/journal/:day/entries/:number/done", JournalController, :done)
      get("/me/custody-proposals", AgreementController, :proposals)
      get("/residents/:id/pieces", PieceController, :index)
      post("/residents/:id/pieces/review", PieceController, :review)
      get("/residents/:id/reader/pieces", ReaderController, :pieces)
      post("/residents/:id/reader/pieces/drafted", ReaderController, :piece_drafted)
      post("/residents/:id/reader/pieces/published", ReaderController, :piece_published)
      get("/residents/:id/needs_you", NeedsYouController, :index)
      get("/residents/:id/waiting_on_her", NeedsYouController, :waiting_on_her)
      get("/residents/:id/plugins", PluginController, :index)
      post("/residents/:id/plugins/proposals", PluginController, :propose)
      post("/residents/:id/plugins/proposals/:number/answer", PluginController, :answer)
      post("/residents/:id/plugins/:key/off", PluginController, :off)
      get("/residents/:id/reacts", ReactController, :index)
      post("/residents/:id/reacts", ReactController, :react)
      get("/residents/:id/reacts/vocabulary", ReactController, :vocabulary)
      put("/residents/:id/reacts/vocabulary", ReactController, :set_vocabulary)
      get("/residents/:id/theme", ThemeController, :show)
      put("/residents/:id/theme", ThemeController, :update)
      post("/residents/:id/theme/proposals/:number/answer", ThemeController, :answer)
      get("/residents/:id/kinds", KindController, :index)
      post("/residents/:id/kinds", KindController, :define)
      post("/residents/:id/kinds/gates/:number/answer", KindController, :answer)
      post("/residents/:id/kinds/:kind/gate", KindController, :gate)
      get("/residents/:id/asks", AskController, :index)
      post("/residents/:id/asks/:number/answer", AskController, :answer)
      get("/residents/:id/work", WorkController, :index)
      get("/residents/:id/backfill", BackfillController, :show)
      post("/residents/:id/backfill", BackfillController, :start)
      delete("/residents/:id/backfill", BackfillController, :stop)
      post("/residents/:id/work/reset-runs", WorkController, :reset_runs)
      post("/residents/:id/work/skip-care", WorkController, :skip_care)
      post("/residents/:id/work/resume", WorkController, :resume)
      get("/residents/:id/agreement", AgreementController, :show)
      post("/residents/:id/agreement/proposals", AgreementController, :propose)
      post("/residents/:id/agreement/proposals/:version/decision", AgreementController, :decide)
      post("/residents/:id/agreement/renewal", AgreementController, :renew)
      post("/residents/:id/agreement/switches/:key/safe", AgreementController, :safe)
      put("/residents/:id/export-wall", AgreementController, :set_wall)
      post("/residents/:id/custody/proposals", AgreementController, :propose_custody)
      post("/residents/:id/custody/decision", AgreementController, :decide_custody)
      get("/residents/:id/reports", ReportController, :index)
      post("/residents/:id/reports", ReportController, :create)
      post("/residents/:id/reports/:number/steps", ReportController, :step)
      post("/residents/:id/reports/:number/resolve", ReportController, :resolve)
    end
  end
end
