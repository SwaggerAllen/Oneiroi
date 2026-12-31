defmodule Oneiroi.Gaia do
  @moduledoc """
  Accounts, authentication, sessions, witnessing (spec §6.1).

  A password and, once enrolled, a TOTP second factor; sessions as random
  ids with only the hash stored, thirty days; API tokens the same way;
  witnessing as a relation from an account to a resident with a start
  and an end, written by this system when a resident is created or custody
  moves. Failed logins slow down rather than lock out.

  Two reads here take the platform scope by name (conventions §12),
  because the principal is not known until they answer: the lookup of an
  account by email at login, and of a session or token by its hash on a
  request. Everything after runs under the account's own scope.
  """
  use Oneiroi.System, slug: :gaia

  use Boundary,
    top_level?: true,
    deps: [
      Oneiroi,
      Commanded,
      Commanded.Commands.Router,
      Commanded.Event.Handler,
      Commanded.Middleware,
      Commanded.Projections.Ecto,
      Commanded.Serialization.JsonDecoder,
      Ecto,
      Ecto.Changeset,
      Ecto.Multi,
      Ecto.Query,
      Ecto.Schema,
      Jason,
      Oneiroi.AgathosDaimon,
      Argon2,
      NimbleTOTP,
      Req,
      Req.Response
    ],
    exports: [
      # oneiroi:allow unwrapped_export the system's failure struct: the web layer matches its kind
      Error,
      # oneiroi:allow unwrapped_export the session principal struct the web layer assigns and matches
      Principal,
      # oneiroi:allow unwrapped_export event structs other systems subscribe to and match; their names are stored types
      {Events, []}
    ]

  alias Oneiroi.Gaia.Accounts
  alias Oneiroi.Gaia.Boots
  alias Oneiroi.Gaia.Coverage
  alias Oneiroi.Gaia.Door
  alias Oneiroi.Gaia.Feedbacks
  alias Oneiroi.Gaia.HouseDomains
  alias Oneiroi.Gaia.Households
  alias Oneiroi.Gaia.HouseSettings
  alias Oneiroi.Gaia.Invites
  alias Oneiroi.Gaia.Push
  alias Oneiroi.Gaia.RoundRobin
  alias Oneiroi.Gaia.Sheet
  alias Oneiroi.Gaia.Sheets
  alias Oneiroi.Gaia.Signup
  alias Oneiroi.Gaia.Workspaces

  @impl Oneiroi.Component
  def licensing, do: [distribution: :service, license: "AGPL-3.0-or-later"]

  @impl Oneiroi.Component
  def config do
    [
      {:record_boots, "GAIA_RECORD_BOOTS",
       cast: &__MODULE__.cast_on_off/1,
       default: "on",
       usage:
         "whether each start of the platform is recorded with the commit it runs (gaia#21), so every conversation is told of a restart; off in the suite, whose boots are not the platform's"},
      {:commit, "RENDER_GIT_COMMIT",
       required: false,
       external: true,
       usage:
         "the commit this build runs, which Render sets on every deploy; a boot records it (gaia#21), and nil reads as unknown"},
      {:source_url, "GAIA_SOURCE_URL",
       default: "https://github.com/SwaggerAllen/Oneiroi",
       usage:
         "the repository a restart notice links its diff to (gaia#21): <url>/compare/<before>...<after>"},
      {:login_delay_ms, "GAIA_LOGIN_DELAY_MS",
       cast: :integer,
       default: "200",
       tag: :bound,
       usage:
         "the base delay after a failed login, doubled per failure up to five seconds (Oneiroi.Gaia.Throttle)"},
      {:session_ttl_days, "GAIA_SESSION_TTL_DAYS",
       cast: :integer,
       default: "30",
       tag: :bound,
       usage: "how long a session lives from its opening, as the owner UI does today (spec §6.1)"},
      {:totp_issuer, "GAIA_TOTP_ISSUER",
       default: "Oneiroi",
       usage: "the issuer an authenticator app shows for an enrolled second factor"},
      {:push_client, "GAIA_PUSH_CLIENT",
       cast: &__MODULE__.cast_push_client/1,
       default: "web_push",
       usage:
         "which push port answers (gaia#15): web_push (Web Push with VAPID) in every real build, fake in test (conventions §9)"},
      {:vapid_private_key, "GAIA_VAPID_PRIVATE_KEY",
       secret: true,
       required: false,
       usage:
         "the platform's VAPID private key, the 32-byte P-256 scalar as base64url (gaia#15); unset, nothing is pushed and the client says notifications are not set up"},
      {:triage_resident, "GAIA_TRIAGE_RESIDENT",
       required: false,
       usage:
         "the slug of the resident who triages platform reports (gaia#20), read only until the operator first sets the desk on the Operator screen (gaia#23), which then decides: each report is a letter to their chat, and they may move a report's status; unset, reports wait for the operator alone"},
      # No written default (gaia#80): unset, the subject is the primary
      # origin's URL (apsu#72), read where the token is signed, so it
      # follows the primary and no host is written into the code.
      {:vapid_subject, "GAIA_VAPID_SUBJECT",
       required: false,
       usage:
         "the contact a push service may reach the sender at, carried in every VAPID JWT (RFC 8292, gaia#80): the operator's to set, a mailto: URL under the operator's control preferred, or an https: URL; unset, the primary origin's URL (apsu#72); changing it leaves GAIA_VAPID_PRIVATE_KEY, and so every subscription, as it is"}
    ]
  end

  @impl Oneiroi.Component
  defdelegate errors, to: Oneiroi.Gaia.Errors, as: :all

  @impl Oneiroi.Component
  def feature_flags, do: [:gaia_push_off]

  @impl Oneiroi.Component
  def externals do
    [
      {:web_push,
       adapter: Oneiroi.Gaia.Push.WebPush,
       fake: Oneiroi.Gaia.Push.Fake,
       kill_switch: :gaia_push_off,
       classification: :operational}
    ]
  end

  @doc false
  def cast_push_client("web_push"), do: {:ok, :"Elixir.Oneiroi.Gaia.Push.WebPush"}
  def cast_push_client("fake"), do: {:ok, :"Elixir.Oneiroi.Gaia.Push.Fake"}

  def cast_push_client(other) do
    # oneiroi:allow error_site: Oneiroi.Config's cast contract, a report line at boot
    {:error, "is #{inspect(other)}, expected web_push or fake"}
  end

  @doc false
  def cast_on_off("on"), do: {:ok, true}
  def cast_on_off("off"), do: {:ok, false}

  def cast_on_off(other) do
    # oneiroi:allow error_site: Oneiroi.Config's cast contract, a report line at boot
    {:error, "is #{inspect(other)}, expected on or off"}
  end

  @impl Oneiroi.Component
  def processes do
    [{:gaia_throttle, :local}, {:gaia_push, :local}]
  end

  @impl Oneiroi.Component
  def children do
    [
      # The throttle takes the component as an option rather than naming
      # it, so the guardrail lookup does not close a cycle with this list.
      {Oneiroi.Gaia.Throttle, component: __MODULE__},
      Oneiroi.Gaia.Projectors.Accounts,
      Oneiroi.Gaia.Projectors.Platform,
      Oneiroi.Gaia.Handlers.Witnessing,
      Oneiroi.Gaia.Projectors.Household,
      Oneiroi.Gaia.Handlers.Household,
      Oneiroi.Gaia.Projectors.Invite,
      Oneiroi.Gaia.Projectors.Feedback,
      Oneiroi.Gaia.Projectors.Rounds,
      Oneiroi.Gaia.Projectors.Workspace,
      {Task.Supervisor, name: :gaia_push},
      # The boot (gaia#21): recorded once, after the platform projector is
      # up; a task that ends, never restarted.
      Supervisor.child_spec({Task, &Boots.record_now/0}, restart: :temporary)
    ]
  end

  @doc "Creates an account with a password; the setup task's and, later, sign-up's door."
  @spec create_account(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(create_account(email, password, actor), do: Accounts.create(email, password, actor))

  @doc "Verifies credentials and opens a session; the raw session id is returned once."
  @spec login(String.t(), String.t(), String.t() | nil) ::
          {:ok, String.t(), Oneiroi.Gaia.Principal.t()} | {:error, term()}
  defexport(login(email, password, code), do: Accounts.login(email, password, code))

  @doc "Closes the session the raw id names."
  @spec logout(String.t()) :: :ok | {:error, term()}
  defexport(logout(raw_session), do: Accounts.logout(raw_session))

  @doc "The principal a raw session id resolves to, if it is live."
  @spec authenticate_session(String.t()) :: {:ok, Oneiroi.Gaia.Principal.t()} | :error
  defexport(authenticate_session(raw), do: Accounts.authenticate_session(raw))

  @doc "The principal a raw API token resolves to, if it is live."
  @spec authenticate_token(String.t()) :: {:ok, Oneiroi.Gaia.Principal.t()} | :error
  defexport(authenticate_token(raw), do: Accounts.authenticate_token(raw))

  @doc "Enrolls a TOTP second factor; the secret and its otpauth URI are returned once."
  @spec enroll_second_factor(String.t(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(enroll_second_factor(account_id, actor),
    do: Accounts.enroll_second_factor(account_id, actor)
  )

  @doc """
  Issues an API token for scripts; the raw token is returned once. Recorded
  with the read copy late, it is returned all the same, marked
  `:not_ready_yet`: it works once the copy catches up (conventions §8).
  """
  @spec issue_token(String.t(), String.t(), Oneiroi.Actor.t(), keyword()) ::
          {:ok, String.t(), String.t()}
          | {:ok, String.t(), String.t(), :not_ready_yet}
          | {:error, term()}
  defexport(issue_token(account_id, label, actor, opts \\ []),
    do: Accounts.issue_token(account_id, label, actor, opts)
  )

  @doc "The account's tokens, newest first: label, hash, scope, issued and revoked (gaia#40); never the token."
  @spec tokens(String.t()) :: [map()]
  defexport(tokens(account_id), do: Accounts.tokens(account_id))

  @doc "Revokes a token by its hash."
  @spec revoke_token(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(revoke_token(account_id, token_hash, actor),
    do: Accounts.revoke_token(account_id, token_hash, actor)
  )

  @doc "Stores the witness's OpenRouter key, encrypted; storing again rotates it."
  @spec store_key(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(store_key(account_id, raw_key, actor),
    do: Accounts.store_key(account_id, raw_key, actor)
  )

  @doc "Revokes the stored key."
  @spec revoke_key(String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(revoke_key(account_id, actor), do: Accounts.revoke_key(account_id, actor))

  @doc "The witness's key, wrapped as a secret, for the provider port."
  @spec key_for(String.t()) :: {:ok, Oneiroi.Config.Secret.t()} | {:error, Oneiroi.Gaia.Error.t()}
  defexport(key_for(account_id), do: Accounts.key_for(account_id))

  @doc "Whether a key is stored and since when."
  @spec key_status(String.t()) :: %{present: boolean(), stored_at: DateTime.t() | nil}
  defexport(key_status(account_id), do: Accounts.key_status(account_id))

  @doc "Stores the witness's GitHub read token (gaia#24), encrypted; storing again rotates it."
  @spec store_github_token(String.t(), term(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(store_github_token(account_id, raw, actor),
    do: Accounts.store_github_token(account_id, raw, actor)
  )

  @doc "Names the witness (gaia#45): the name the household and the records use, and its name-folder's."
  @spec name_witness(String.t(), term(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(name_witness(account_id, name, actor),
    do: Accounts.name_witness(account_id, name, actor)
  )

  @doc "The witness's name, or nil before one is given (gaia#45)."
  @spec witness_name(String.t()) :: String.t() | nil
  defexport(witness_name(account_id), do: Accounts.witness_name(account_id))

  @doc "The witness's name-folder segment (gaia#45): the name, lowered and hyphenated; nil before a name."
  @spec witness_folder(String.t()) :: String.t() | nil
  defexport(witness_folder(account_id), do: Accounts.witness_folder(account_id))

  @doc "Revokes the stored GitHub read token."
  @spec revoke_github_token(String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(revoke_github_token(account_id, actor),
    do: Accounts.revoke_github_token(account_id, actor)
  )

  @doc "The witness's GitHub read token, wrapped, for the pull requests port; nil when none."
  @spec github_token_for(String.t()) :: Oneiroi.Config.Secret.t() | nil
  defexport(github_token_for(account_id), do: Accounts.github_token_for(account_id))

  @doc "Whether a GitHub read token is stored and since when."
  @spec github_token_status(String.t()) :: %{present: boolean(), stored_at: DateTime.t() | nil}
  defexport(github_token_status(account_id), do: Accounts.github_token_status(account_id))

  @doc "The resident ids an account currently witnesses."
  @spec witnessed_residents(String.t()) :: [String.t()]
  defexport(witnessed_residents(account_id), do: Accounts.witnessed_residents(account_id))

  @doc "An account's email by id, under the platform scope by name (conventions §12): what names an investigator (glitnir#8) and a proposed witness."
  @spec account_email(String.t()) :: String.t() | nil
  defexport(account_email(account_id), do: Accounts.email(account_id))

  @doc "An account's id by email, case-insensitively, under the platform scope by name; nil when none."
  @spec account_id_for(String.t()) :: String.t() | nil
  defexport(account_id_for(email), do: Accounts.id_for(email))

  @doc "Whether pushes can be sent, and the VAPID public key the client subscribes with (gaia#15)."
  @spec push_config() :: %{enabled: boolean(), public_key: String.t() | nil}
  defexport(push_config(), do: %{enabled: Push.configured?(), public_key: Push.public_key()})

  @doc "Subscribes a device of the account's to content-free pushes (gaia#15), its origin not recorded."
  @spec subscribe_push(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(subscribe_push(account_id, endpoint, actor),
    do: Push.subscribe(account_id, endpoint, nil, actor)
  )

  @doc "Subscribes a device of the account's to content-free pushes (gaia#15), recording the accepted origin its request carried (gaia#81)."
  @spec subscribe_push(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(subscribe_push(account_id, endpoint, origin, actor),
    do: Push.subscribe(account_id, endpoint, origin, actor)
  )

  @doc "Unsubscribes a device of the account's."
  @spec unsubscribe_push(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(unsubscribe_push(account_id, endpoint, actor),
    do: Push.unsubscribe(account_id, endpoint, "unsubscribed", actor)
  )

  @doc "The account's subscriptions for its own reader (gaia#81): each one's endpoint, origin (nil, not recorded) and when, oldest first."
  @spec push_devices(String.t()) :: [map()]
  defexport(push_devices(account_id), do: Push.devices(account_id))

  @doc "The account's subscribed devices, by endpoint."
  @spec push_subscriptions(String.t()) :: [String.t()]
  defexport(push_subscriptions(account_id), do: Push.subscriptions(account_id))

  @doc "Pushes to every device of the account's, in the background; nothing is said in the push."
  @spec notify(String.t()) :: :ok
  defexport(notify(account_id), do: Push.notify(account_id))

  @doc "Records the witness's \"No thanks\" to the notifications question (gaia#25)."
  @spec decline_push(String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(decline_push(account_id, actor), do: Push.decline(account_id, actor))

  @doc "The account's answer to the notifications question (gaia#25): `%{answer: subscribed or declined, answered_at}`, or nil while unanswered."
  @spec push_answer(String.t()) :: %{answer: String.t(), answered_at: DateTime.t() | nil} | nil
  defexport(push_answer(account_id), do: Push.answer(account_id))

  @doc "Pushes, content-free, for the needs-you entries of a resident's never pushed before (gaia#26): `{:ok, pushed}`, the entries recorded and pushed for, none when every one was."
  @spec push_needs_you(String.t(), String.t(), [map()]) :: {:ok, [map()]} | {:error, term()}
  defexport(push_needs_you(account_id, resident_id, entries),
    do: Push.needs_you(account_id, resident_id, entries)
  )

  @doc "Pushes to every device now and says how each went; the test button's."
  @spec push_now(String.t()) :: [{String.t(), term()}]
  defexport(push_now(account_id), do: Push.deliver_all(account_id))

  @doc "The latest restarts (gaia#21), newest first, each as its line in UTC."
  @spec restarts(pos_integer()) :: [map()]
  defexport(restarts(limit),
    do:
      for(
        b <- Boots.latest(limit),
        do: %{
          number: b.number,
          commit: b.commit,
          previous: b.previous,
          changed: b.changed,
          booted_at: b.booted_at,
          line:
            Boots.line(
              b,
              Calendar.strftime(b.booted_at, "%Y-%m-%d %H:%M UTC")
            )
        }
      )
  )

  @doc "The front door (gaia#16): closed, invite or open, with when and by whom."
  @spec gate() :: map()
  defexport(gate(), do: Door.gate())

  @doc "Sets the front door; a super admin's alone, with a note."
  @spec set_gate(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(set_gate(state, note, actor), do: Door.set_gate(state, note, actor))

  @doc "Every platform role held, oldest first; the founding account's super admin is recorded the first time this is asked."
  @spec roles() :: [map()]
  defexport(roles(), do: Door.roles())

  @doc "The platform roles one account holds."
  @spec roles_of(String.t()) :: [String.t()]
  defexport(roles_of(account_id), do: Door.roles_of(account_id))

  @doc "Whether the account is a super admin, the operator."
  @spec operator?(String.t()) :: boolean()
  defexport(operator?(account_id), do: Door.operator?(account_id))

  @doc """
  Makes the account with `email` the only operator, from a shell on the
  running server (gaia#22):

      bin/oneiroi rpc 'IO.inspect(Oneiroi.Gaia.console_operator("you@example.com"))'
  """
  @spec console_operator(String.t()) :: {:ok, String.t()} | {:error, term()}
  defexport(console_operator(email), do: Door.console_operator(email))

  @doc "Grants a platform role (super_admin or admin); a super admin's alone, with a note."
  @spec grant_role(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(grant_role(account_id, role, note, actor),
    do: Door.grant(account_id, role, note, actor)
  )

  @doc "Revokes a platform role; never the last super admin."
  @spec revoke_role(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(revoke_role(account_id, role, note, actor),
    do: Door.revoke(account_id, role, note, actor)
  )

  @doc "The workspace (gaia#61): its kind, parent household, resident, episode, dry run and state; nil when there is none."
  @spec workspace(String.t()) :: map() | nil
  defexport(workspace(workspace_id), do: Workspaces.workspace(workspace_id))

  @doc "Every succession's workspace not removed, by id (gaia#61): the house's read model imports each once (seshat#163)."
  @spec succession_workspace_ids() :: [String.t()]
  defexport(succession_workspace_ids(), do: Workspaces.succession_ids())

  @doc "A workspace's roster, oldest first: each a resident or a witness, with when it joined (gaia#61)."
  @spec workspace_members(String.t()) :: [map()]
  defexport(workspace_members(workspace_id), do: Workspaces.members(workspace_id))

  @doc "The workspaces a member is on, newest first, read from its own membership rows (gaia#61)."
  @spec workspaces_of(Oneiroi.Actor.t()) :: [map()]
  defexport(workspaces_of(actor), do: Workspaces.of(actor))

  @doc "Opens a succession's workspace, the platform's alone; answers its id (gaia#61)."
  @spec open_workspace(map(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(open_workspace(attrs, note, actor), do: Workspaces.open(attrs, note, actor))

  @doc "Admits `{:resident, id}` or `{:witness, account_id}` to a workspace's roster (gaia#61)."
  @spec admit(String.t(), {:resident | :witness, String.t()}, String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(admit(workspace_id, member, note, actor),
    do: Workspaces.admit(workspace_id, member, note, actor)
  )

  @doc "A member leaves a workspace's roster (gaia#61)."
  @spec leave(String.t(), {:resident | :witness, String.t()}, String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(leave(workspace_id, member, note, actor),
    do: Workspaces.leave(workspace_id, member, note, actor)
  )

  @doc "Closes a workspace, `:archive` (a real succession) or `:remove` (a dry run); its events stay (gaia#61)."
  @spec close_workspace(String.t(), :archive | :remove, String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(close_workspace(workspace_id, outcome, note, actor),
    do: Workspaces.close(workspace_id, outcome, note, actor)
  )

  @doc "Every resident in a household, by id, with that household's name or nil: the operator's platform-wide list (apsu#53), under the platform scope by name."
  @spec resident_households() :: %{String.t() => String.t() | nil}
  defexport(resident_households(), do: Households.resident_households())

  @doc "A witness's display name as the house uses it (gaia#45): the name they gave, else whose witness they are, from `named` (resident id to name)."
  @spec witness_display_name(String.t(), %{String.t() => String.t()}) :: String.t()
  defexport(witness_display_name(account_id, named),
    do: Households.witness_name(account_id, named)
  )

  @doc "The account's household (gaia#17): its members and its terms, or nil before it is founded."
  @spec household(String.t()) :: map() | nil
  defexport(household(account_id), do: Households.household(account_id))

  @doc "The id of the household the account is in (gaia#17)."
  @spec household_id(String.t()) :: String.t()
  defexport(household_id(account_id), do: Households.household_id(account_id))

  @doc "The household a member is in, by its actor (gaia#27): a resident's, or a witness's; nil for anyone else."
  @spec household_of(Oneiroi.Actor.t()) :: String.t() | nil
  defexport(household_of(actor), do: Households.household_of(actor))

  @doc "The household a resident is in, with its members by name, or nil (gaia#27)."
  @spec resident_household(String.t()) :: map() | nil
  defexport(resident_household(resident_id), do: Households.resident_household(resident_id))

  @doc "The Gitea instance a household's repositories are on (gaia#43, sima-qian#60), or nil for the primary."
  @spec household_gitea_instance(String.t()) :: String.t() | nil
  defexport(household_gitea_instance(household_id),
    do: Households.gitea_instance(household_id)
  )

  @doc "The household's members by the names the house uses, each with what it signed (gaia#28)."
  @spec household_members(String.t()) :: [map()]
  defexport(household_members(household_id), do: Households.members(household_id))

  @doc """
  Each member's handles (gaia#89), `%{id => [handle]}`: the words a
  mention of them may use, in order of preference, a resident's slug then
  her name, a witness's name as the house calls him then his name-folder
  once he has given a name. The one source for the contract read and both
  mention readers (seshat/turns#4).
  """
  @spec household_member_handles([map()]) :: %{String.t() => [String.t()]}
  defexport(household_member_handles(members), do: Households.handles(members))

  @doc "The household's members (`household_members/1`) and its name (`household_slug/1`), read together: `{members, slug}`."
  @spec household_roster(String.t()) :: {[map()], String.t() | nil}
  defexport(household_roster(household_id), do: Households.roster(household_id))

  @doc "Whether the actor is a witness or a resident in the household."
  @spec household_member?(String.t(), Oneiroi.Actor.t()) :: boolean()
  defexport(household_member?(household_id, actor), do: Households.member?(household_id, actor))

  @doc "The name the house uses for a member actor, or nil."
  @spec household_member_name(String.t(), Oneiroi.Actor.t()) :: String.t() | nil
  defexport(household_member_name(household_id, actor),
    do: Households.member_name(household_id, actor)
  )

  @doc "Only the house contract in force supplies these policies."
  defexport(house_domains(id), do: HouseDomains.catalogue(Households.contract(id).in_force))

  @doc "The household contract (gaia#27 to #31): the version in force, every version, the members' signatures and the ballots."
  @spec household_contract(String.t()) :: map()
  defexport(household_contract(household_id), do: Households.contract(household_id))

  @doc "`household_contract/1` with the members the caller read already (`household_members/1`'s)."
  @spec household_contract(String.t(), [map()]) :: map()
  defexport(household_contract(household_id, members),
    do: Households.contract(household_id, members)
  )

  @doc "Each household ballot's thread, number, close and outcome, newest first, with no votes."
  @spec household_ballots(String.t()) :: [map()]
  defexport(household_ballots(household_id), do: Households.ballots(household_id))

  @doc "The founding witness proposes the household contract's version 1, prose alone (gaia#27)."
  @spec propose_household_contract(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(propose_household_contract(household_id, prose, note, actor),
    do: Households.propose_contract(household_id, prose, note, actor)
  )

  @doc "The founding witness proposes version 1 with its own rules and settings, a ballot's bundle (gaia#50)."
  @spec propose_household_contract(String.t(), String.t(), String.t(), Oneiroi.Actor.t(), list()) ::
          :ok | {:error, term()}
  defexport(propose_household_contract(household_id, prose, note, actor, bundle),
    do: Households.propose_contract(household_id, prose, note, actor, bundle)
  )

  @doc "A member signs the household contract's version in force (gaia#28)."
  @spec sign_household_contract(String.t(), integer(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(sign_household_contract(household_id, version, actor),
    do: Households.sign_contract(household_id, version, actor)
  )

  @doc "Opens a ballot on a thread with its bundle fixed and its term set by the proposer (gaia#29)."
  @spec open_household_ballot(
          String.t(),
          String.t(),
          list(),
          integer(),
          String.t(),
          Oneiroi.Actor.t()
        ) ::
          {:ok, map()} | {:error, term()}
  defexport(open_household_ballot(household_id, thread, bundle, term_days, note, actor),
    do: Households.open_ballot(household_id, thread, bundle, term_days, note, actor)
  )

  @doc "Whether a bundle is one or more rules or settings as the contract holds them (gaia#29)."
  @spec household_bundle?(term()) :: boolean()
  defexport(household_bundle?(bundle),
    do: Oneiroi.Gaia.Household.bundle?(Households.normalize_bundle(bundle))
  )

  @doc "The ballot a household thread holds, or nil."
  @spec household_ballot_for_thread(String.t(), String.t()) :: map() | nil
  defexport(household_ballot_for_thread(household_id, thread),
    do: Households.ballot_for_thread(household_id, thread)
  )

  @doc "`household_ballot_for_thread/2` with the members the caller read already."
  @spec household_ballot_for_thread(String.t(), String.t(), [map()]) :: map() | nil
  defexport(household_ballot_for_thread(household_id, thread, members),
    do: Households.ballot_for_thread(household_id, thread, members)
  )

  @doc "A member's one vote, yes or no, on an open ballot (gaia#30)."
  @spec vote_household_ballot(String.t(), integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(vote_household_ballot(household_id, ballot, vote, actor),
    do: Households.vote(household_id, ballot, vote, actor)
  )

  @doc "Closes a ballot whose term has run, recording a carried bundle as the contract's next version (gaia#30, #31)."
  @spec close_household_ballot(String.t(), integer(), Oneiroi.Actor.t()) ::
          {:ok, map() | :closed} | {:error, term()}
  defexport(close_household_ballot(household_id, ballot, actor),
    do: Households.close_ballot(household_id, ballot, actor)
  )

  @doc "A member mutes or hears their mentions in the house (gaia#46): the whole house (thread nil) or one thread."
  @spec set_household_mentions(String.t(), String.t() | nil, boolean(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_household_mentions(household_id, thread, muted, actor),
    do: Households.set_mentions(household_id, thread, muted, actor)
  )

  @doc "A witness has read a conversation or thread up to an instant (gaia#58); an older mark is nothing."
  @spec mark_seen(String.t(), String.t(), String.t(), DateTime.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(mark_seen(account_id, subject, key, seen_at, actor),
    do: Accounts.mark_seen(account_id, subject, key, seen_at, actor)
  )

  @doc "A witness's seen marks for one subject (gaia#58): `%{key => seen_at}`."
  @spec seen(String.t(), String.t()) :: %{String.t() => DateTime.t()}
  defexport(seen(account_id, subject), do: Accounts.seen(account_id, subject))

  @doc "A witness's seen marks for each of several subjects at once: `%{subject => %{key => seen_at}}`."
  @spec seen_of(String.t(), [String.t()]) :: %{String.t() => %{String.t() => DateTime.t()}}
  defexport(seen_of(account_id, subjects), do: Accounts.seen_of(account_id, subjects))

  @doc "A witness sets a push for the house on or off (gaia#57): round_end, rounds_stopped or wakes_failing (gaia#78)."
  @spec set_household_push(String.t(), String.t(), boolean(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_household_push(household_id, kind, on, actor),
    do: Households.set_push(household_id, kind, on, actor)
  )

  @doc "A witness's pushes for the house (gaia#57): on unless set off."
  @spec household_pushes(String.t(), String.t()) :: map()
  defexport(household_pushes(household_id, member_id),
    do: Households.pushes(household_id, member_id)
  )

  @doc "Whether a member's mentions in a thread are muted (gaia#46): the thread's setting, else the house's, else heard."
  @spec household_muted?(String.t(), String.t(), String.t() | nil) :: boolean()
  defexport(household_muted?(household_id, member_id, thread),
    do: Households.muted?(household_id, member_id, thread)
  )

  @doc "A member's mention settings in the house (gaia#46): `%{thread or \"\" => muted}`."
  @spec household_mutes(String.t(), String.t()) :: %{String.t() => boolean()}
  defexport(household_mutes(household_id, member_id),
    do: Households.mutes(household_id, member_id)
  )

  @doc "A resident watches one household thread for the hours it states (gaia#32)."
  @spec watch_household_thread(String.t(), String.t(), integer(), Oneiroi.Actor.t()) ::
          {:ok, DateTime.t()} | {:error, term()}
  defexport(watch_household_thread(household_id, thread, hours, actor),
    do: Households.watch(household_id, thread, hours, actor)
  )

  @doc "The residents whose watch on a thread runs past `at` (gaia#32)."
  @spec household_watchers(String.t(), String.t(), DateTime.t()) :: [String.t()]
  defexport(household_watchers(household_id, thread, at),
    do: Households.watchers(household_id, thread, at)
  )

  @doc "Every household's id: the minute's look at every house's sheet (gaia#72)."
  @spec household_ids() :: [String.t()]
  defexport(household_ids(), do: Households.all_ids())

  @doc "Records, as the platform and once, that the household's witnesses' reads widened from the retired `own` to whole (seshat#170): `{:ok, :widened}` or `{:ok, :already}`."
  @spec widen_witness_reads(String.t()) ::
          {:ok, :widened | :already} | {:error, term()}
  defexport(widen_witness_reads(household_id),
    do: Households.widen_witness_reads(household_id)
  )

  @doc "The house's settings in force, every setting defaulted (gaia#69): `turn`, `quota`, `window`, `resident_profile`, `witnesses_read`, `witnesses_post`, `witnesses_vote`, `conversation`, `digest`."
  @spec household_shape(String.t()) :: map()
  defexport(household_shape(household_id), do: Households.settings(household_id))

  @doc "The household's clock and its check-ins (gaia#41)."
  @spec house_checkins(String.t()) :: %{
          zone: String.t(),
          checkins: [Oneiroi.Gaia.Store.HouseCheckin.t()]
        }
  defexport(house_checkins(household_id), do: Households.house_checkins(household_id))

  @doc "A witness names the house for citations (gaia#44): a slug, set once, unique among houses."
  @spec name_household(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(name_household(household_id, slug, actor),
    do: Households.name(household_id, slug, actor)
  )

  @doc "The house's slug for citations (gaia#44), or nil while it is unnamed."
  @spec household_slug(String.t()) :: String.t() | nil
  defexport(household_slug(household_id), do: Households.slug(household_id))

  @doc "The house a citation's slug names (gaia#44), or nil."
  @spec household_by_slug(String.t()) :: String.t() | nil
  defexport(household_by_slug(slug), do: Households.by_slug(slug))

  @doc "A witness sets the workspace's own clock (gaia#41)."
  @spec set_household_clock(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(set_household_clock(household_id, zone, actor),
    do: Households.set_clock(household_id, zone, actor)
  )

  @doc "A thread's rounds begin, or begin again when stopped (gaia#53); answers the events, a turn issued among them. `first`: the residents a post @mentioned, who take that round's first turns (gaia#59)."
  @spec start_rounds(
          String.t(),
          String.t(),
          [String.t()],
          String.t() | nil,
          pos_integer(),
          String.t() | nil,
          Oneiroi.Actor.t(),
          [String.t()]
        ) ::
          {:ok, list()} | {:error, term()}
  defexport(
    start_rounds(household_id, thread, residents, starter, timeout, order, actor, first \\ []),
    do: RoundRobin.start(household_id, thread, residents, starter, timeout, order, actor, first)
  )

  @doc "Her post or skip in her turn, by its live token (gaia#53); answers the events."
  @spec spend_round_turn(String.t(), String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, list()} | {:error, term()}
  defexport(spend_round_turn(household_id, thread, resident_id, how, actor),
    do: RoundRobin.spend(household_id, thread, resident_id, how, actor)
  )

  @doc "Ends a round turn: empty, expired or wake_failed with its failure (gaia#53, #78); nothing when already spent."
  @spec end_round_turn(String.t(), String.t(), String.t(), Oneiroi.Actor.t(), map() | nil) ::
          {:ok, list()} | {:error, term()}
  defexport(end_round_turn(household_id, turn_id, outcome, actor, failed \\ nil),
    do: RoundRobin.end_turn(household_id, turn_id, outcome, actor, failed)
  )

  @doc "Her failed round turns in a space stop counting and her suspension ends (gaia#78): `completed` or `cleared`; answers the events."
  @spec reset_round_failures(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, list()} | {:error, term()}
  defexport(reset_round_failures(household_id, resident_id, how, actor),
    do: RoundRobin.reset_failures(household_id, resident_id, how, actor)
  )

  @doc "The space's residents with failed round turns counted, the suspended among them (gaia#78)."
  @spec round_failing(String.t()) :: [map()]
  defexport(round_failing(household_id), do: RoundRobin.failing(household_id))

  @doc "Every space where a resident has failed round turns counted (gaia#78)."
  @spec round_failing_of(String.t()) :: [map()]
  defexport(round_failing_of(resident_id), do: RoundRobin.failing_of(resident_id))

  @doc "A thread's round turns, newest first (gaia#78)."
  @spec round_thread_turns(String.t(), String.t()) :: [map()]
  defexport(round_thread_turns(household_id, thread),
    do: RoundRobin.thread_turns(household_id, thread)
  )

  @doc "Her turn's wake ended after the window closed it `expired` (brain#149): `kept` the answer it composed, or nil; nothing for a turn the window did not close."
  @spec round_wake_late(
          String.t(),
          String.t(),
          String.t() | nil,
          String.t() | nil,
          Oneiroi.Actor.t(),
          map() | nil
        ) ::
          {:ok, list()} | {:error, term()}
  defexport(round_wake_late(household_id, turn_id, kept, ref, actor, failed \\ nil),
    do: RoundRobin.wake_late(household_id, turn_id, kept, ref, actor, failed)
  )

  @doc "Her kept answer posted by her as reply `number` (brain#149); refused by name when none is kept, it is not hers, or it was posted."
  @spec round_kept_posted(String.t(), String.t(), String.t(), integer(), Oneiroi.Actor.t()) ::
          {:ok, list()} | {:error, term()}
  defexport(round_kept_posted(household_id, turn_id, resident_id, number, actor),
    do: RoundRobin.kept_posted(household_id, turn_id, resident_id, number, actor)
  )

  @doc "Her answers kept from turns the window closed (brain#149), newest first."
  @spec round_kept_answers(String.t(), String.t()) :: [map()]
  defexport(round_kept_answers(household_id, resident_id),
    do: RoundRobin.kept(household_id, resident_id)
  )

  @doc "A single turn (gaia#65): one resident's token on one thread of a space, outside its rounds; answers the events."
  @spec issue_direct_turn(String.t(), String.t(), String.t(), pos_integer(), Oneiroi.Actor.t()) ::
          {:ok, list()} | {:error, term()}
  defexport(issue_direct_turn(space_id, thread, resident_id, timeout, actor),
    do: RoundRobin.direct(space_id, thread, resident_id, timeout, actor)
  )

  @doc "Her live single turn on a thread of a space (gaia#65), or nil."
  @spec round_direct_turn(String.t(), String.t(), String.t()) :: map() | nil
  defexport(round_direct_turn(space_id, thread, resident_id),
    do: RoundRobin.direct_live(space_id, thread, resident_id)
  )

  @doc "A resident opts out of a thread's rounds (gaia#53)."
  @spec opt_out_of_rounds(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, list()} | {:error, term()}
  defexport(opt_out_of_rounds(household_id, thread, resident_id, actor),
    do: RoundRobin.opt_out(household_id, thread, resident_id, actor)
  )

  @doc "A resident opts back into a thread's rounds (gaia#53)."
  @spec opt_into_rounds(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, list()} | {:error, term()}
  defexport(opt_into_rounds(household_id, thread, resident_id, actor),
    do: RoundRobin.opt_in(household_id, thread, resident_id, actor)
  )

  @doc "A thread's rounds as read (gaia#53), or nil."
  @spec round_thread(String.t(), String.t()) :: map() | nil
  defexport(round_thread(household_id, thread), do: RoundRobin.thread(household_id, thread))

  @doc "A round turn by its id (gaia#53), or nil."
  @spec round_turn(String.t(), String.t()) :: map() | nil
  defexport(round_turn(household_id, turn_id), do: RoundRobin.turn(household_id, turn_id))

  @doc "Every round turn, any house, still live past its window (gaia#55): the sweep's work."
  @spec round_turns_overdue(DateTime.t()) :: [map()]
  defexport(round_turns_overdue(now), do: RoundRobin.overdue(now))

  @doc "Every thread's rounds in a house, latest changed first (gaia#55)."
  @spec round_threads(String.t()) :: [map()]
  defexport(round_threads(household_id), do: RoundRobin.threads(household_id))

  @doc "The house's round turns, newest first: the visible queue (gaia#53)."
  @spec round_turns(String.t()) :: [map()]
  defexport(round_turns(household_id), do: RoundRobin.turns(household_id))

  @doc "Every house setting with its meaning, default and what it takes (gaia#49, #69)."
  @spec household_settings_catalog() :: [map()]
  defexport(household_settings_catalog(), do: HouseSettings.catalog())

  @doc "A witness sets a house check-in (gaia#41)."
  @spec set_house_checkin(String.t(), String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_house_checkin(household_id, key, label, time, actor),
    do: Households.set_house_checkin(household_id, key, label, time, actor)
  )

  @doc "A witness sets a house check-in and the schedule it is (sunna/checkins#3): `template:`, `project:`, `roles:`."
  @spec set_house_checkin(
          String.t(),
          String.t(),
          String.t(),
          String.t(),
          Oneiroi.Actor.t(),
          keyword()
        ) ::
          :ok | {:error, term()}
  defexport(set_house_checkin(household_id, key, label, time, actor, opts),
    do: Households.set_house_checkin(household_id, key, label, time, actor, opts)
  )

  @doc "Makes each house check-in a schedule, once (sunna/checkins#9)."
  @spec convert_house_checkins(String.t(), [map()]) :: {:ok, list()} | {:error, term()}
  defexport(convert_house_checkins(household_id, schedules),
    do: Households.convert_house_checkins(household_id, schedules)
  )

  @doc "The house check-ins as the household holds them, key to schedule."
  @spec house_schedules(String.t()) :: map()
  defexport(house_schedules(household_id), do: Households.house_schedules(household_id))

  @doc "A witness removes a house check-in, with a note (gaia#41)."
  @spec remove_house_checkin(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(remove_house_checkin(household_id, key, note, actor),
    do: Households.remove_house_checkin(household_id, key, note, actor)
  )

  @doc "The house schedule's cutover, claim or miss (gaia#41)."
  @spec schedule_house_checkin(String.t(), term(), term(), term(), String.t()) :: tuple()
  defexport(schedule_house_checkin(id, key, day, snapshot, outcome),
    do: Households.schedule_house_checkin(id, key, day, snapshot, outcome)
  )

  @doc "Last claim per house schedule, for recovery."
  @spec house_claims(String.t()) :: map()
  defexport(house_claims(id), do: Households.house_claims(id))

  @doc "Records a house check-in fired for a day, once (gaia#41)."
  @spec house_checkin_fired(String.t(), String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(house_checkin_fired(household_id, key, day, thread, actor),
    do: Households.house_checkin_fired(household_id, key, day, thread, actor)
  )

  @doc "A member's wake profile, her own or the default (gaia#37, #74): on_turn or self."
  @spec household_wake_profile(String.t(), String.t(), String.t()) :: String.t()
  defexport(household_wake_profile(household_id, kind, id),
    do: Households.wake_profile(household_id, kind, id)
  )

  @doc "Each member's wake profile by `{kind, id}`, the members the caller read already (`household_members/1`'s)."
  @spec household_wake_profiles(String.t(), [map()]) :: %{{String.t(), String.t()} => String.t()}
  defexport(household_wake_profiles(household_id, members),
    do: Households.wake_profiles(household_id, members)
  )

  @doc "`household_wake_profiles/2` with the house's default resident profile the caller read already (`household_shape/1`'s)."
  @spec household_wake_profiles(String.t(), [map()], String.t()) ::
          %{{String.t(), String.t()} => String.t()}
  defexport(household_wake_profiles(household_id, members, default),
    do: Households.wake_profiles(household_id, members, default)
  )

  @doc "A member sets her own wake profile (gaia#37)."
  @spec set_household_wake_profile(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_household_wake_profile(household_id, profile, note, actor),
    do: Households.set_wake_profile(household_id, profile, note, actor)
  )

  # ---- the sign-up sheet (gaia#70 to #76) and her coverage (seshat#154, #155) ----

  @doc "Her signup on the house's sheet, naming nothing (gaia#70); `issue` carries the window and the order's inputs."
  @spec sheet_sign_up(String.t(), String.t(), String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, [struct()]} | {:error, term()}
  defexport(sheet_sign_up(household_id, resident_id, via, issue, actor),
    do: Sheets.sign_up(household_id, resident_id, via, issue, actor)
  )

  @doc "Her close of her live sheet turn (gaia#71), `again` signing her up for her next."
  @spec sheet_close(String.t(), String.t(), String.t(), boolean(), map(), Oneiroi.Actor.t()) ::
          {:ok, [struct()]} | {:error, term()}
  defexport(sheet_close(household_id, turn_id, resident_id, again, issue, actor),
    do: Sheets.close(household_id, turn_id, resident_id, again, issue, actor)
  )

  @doc "The platform's end of a sheet turn: ended, expired or void (gaia#71, #72, #75)."
  @spec sheet_end_turn(
          String.t(),
          String.t(),
          String.t(),
          String.t() | nil,
          map(),
          Oneiroi.Actor.t()
        ) ::
          {:ok, [struct()]} | {:error, term()}
  defexport(sheet_end_turn(household_id, turn_id, ending, reason, issue, actor),
    do: Sheets.end_turn(household_id, turn_id, ending, reason, issue, actor)
  )

  @doc "A sheet turn's delivery outcome, the first to record winning (gaia#73)."
  @spec sheet_delivery(
          String.t(),
          String.t(),
          String.t(),
          String.t() | nil,
          map(),
          Oneiroi.Actor.t()
        ) ::
          {:ok, [struct()]} | {:error, term()}
  defexport(sheet_delivery(household_id, turn_id, outcome, reason, issue, actor),
    do: Sheets.delivery(household_id, turn_id, outcome, reason, issue, actor)
  )

  @doc "A hold on a resident, on the sheet (gaia#74)."
  @spec sheet_hold(String.t(), String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, [struct()]} | {:error, term()}
  defexport(sheet_hold(household_id, resident_id, issue, actor),
    do: Sheets.hold(household_id, resident_id, issue, actor)
  )

  @doc "A write in her live sheet turn, once a target (gaia#71)."
  @spec sheet_claim(String.t(), String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, [struct()]} | {:error, term()}
  defexport(sheet_claim(household_id, resident_id, kind, target, actor),
    do: Sheets.claim(household_id, resident_id, kind, target, actor)
  )

  @doc "A late write or her closing words kept on her turn (seshat#158, sunna#213)."
  @spec sheet_keep(String.t(), String.t(), String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, [struct()]} | {:error, term()}
  defexport(sheet_keep(household_id, turn_id, resident_id, item, actor),
    do: Sheets.keep(household_id, turn_id, resident_id, item, actor)
  )

  @doc "A kept item posted by her (seshat#158)."
  @spec sheet_kept_posted(
          String.t(),
          String.t(),
          String.t(),
          String.t(),
          String.t(),
          Oneiroi.Actor.t()
        ) ::
          {:ok, [struct()]} | {:error, term()}
  defexport(sheet_kept_posted(household_id, turn_id, resident_id, key, posted_as, actor),
    do: Sheets.kept_posted(household_id, turn_id, resident_id, key, posted_as, actor)
  )

  @doc "The sheet fenced at a flip to round-robin, or opened at a flip back (gaia#75)."
  @spec sheet_fence(String.t(), boolean(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, [struct()]} | {:error, term()}
  defexport(sheet_fence(household_id, fenced, note, actor),
    do: Sheets.fence(household_id, fenced, note, actor)
  )

  @doc "The house's sheet, read off its stream (gaia#76)."
  @spec sheet(String.t()) :: struct()
  defexport(sheet(household_id), do: Sheets.sheet(household_id))

  @doc "A change set snapshotted for her index (seshat#154)."
  @spec change_set_take(
          String.t(),
          String.t(),
          String.t(),
          String.t(),
          [map()],
          Oneiroi.Actor.t()
        ) ::
          {:ok, [struct()]} | {:error, term()}
  defexport(change_set_take(household_id, resident_id, kind, owner, items, actor),
    do: Sheets.take_set(household_id, resident_id, kind, owner, items, actor)
  )

  @doc "A change set closed with its turn, digest or mention wake (seshat#154)."
  @spec change_set_close(String.t(), String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, [struct()]} | {:error, term()}
  defexport(change_set_close(household_id, resident_id, set_id, reason, actor),
    do: Sheets.close_set(household_id, resident_id, set_id, reason, actor)
  )

  @doc "Items delivered into her running wake or turn, added to her coverage (seshat#155)."
  @spec coverage_grow(String.t(), String.t(), String.t(), [map()], String.t(), Oneiroi.Actor.t()) ::
          {:ok, [struct()]} | {:error, term()}
  defexport(coverage_grow(household_id, resident_id, set_id, items, via, actor),
    do: Sheets.grow(household_id, resident_id, set_id, items, via, actor)
  )

  @doc "She opts out of her digest, or back in (seshat#157)."
  @spec digest_opt(String.t(), String.t(), boolean(), Oneiroi.Actor.t()) ::
          {:ok, [struct()]} | {:error, term()}
  defexport(digest_opt(household_id, resident_id, out, actor),
    do: Sheets.digest_opt(household_id, resident_id, out, actor)
  )

  @doc "Her coverage and change sets, read off her stream (seshat#155)."
  @spec coverage(String.t(), String.t()) :: struct()
  defexport(coverage(household_id, resident_id), do: Sheets.coverage(household_id, resident_id))

  @doc "Grants a household its subscription terms (gaia#17): the platform's, on an invite redeemed, or a super admin's."
  @spec grant_household_terms(String.t(), map(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(grant_household_terms(household_id, terms, note, actor),
    do: Households.grant_terms(household_id, terms, note, actor)
  )

  @doc "The SKU an invite is issued with when the operator names nothing else (gaia#18)."
  @spec invite_defaults() :: map()
  defexport(invite_defaults(), do: Invites.defaults())

  @doc "Issues an invite code; a super admin's alone, with a note. The code is answered once and never stored."
  @spec issue_invite(map(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, %{id: String.t(), code: String.t()}} | {:error, term()}
  defexport(issue_invite(sku, note, actor), do: Invites.issue(sku, note, actor))

  @doc "Revokes an invite; a super admin's alone, with a note."
  @spec revoke_invite(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(revoke_invite(id, note, actor), do: Invites.revoke(id, note, actor))

  @doc "What a code would grant, or why not (unknown, revoked, expired, spent), without spending it."
  @spec check_invite(String.t()) :: {:ok, map()} | {:error, term()}
  defexport(check_invite(code), do: Invites.check(code))

  @doc "Redeems a code onto a household, granting it the code's terms."
  @spec redeem_invite(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(redeem_invite(code, household_id, actor),
    do: Invites.redeem(code, household_id, actor)
  )

  @doc "Every invite issued, newest first, with its standing; never the code."
  @spec invites() :: [map()]
  defexport(invites(), do: Invites.list())

  @doc "Signs up behind the front door (gaia#19): closed refuses, invite takes a code, open takes anyone."
  @spec sign_up(String.t(), Oneiroi.Config.Secret.t(), String.t() | nil) ::
          {:ok, String.t()} | {:error, term()}
  defexport(sign_up(email, password, code), do: Signup.sign_up(email, password, code))

  @doc "Files a platform report (gaia#20): a bug or a feature request, from a person or a resident."
  @spec file_feedback(map(), Oneiroi.Actor.t()) :: {:ok, pos_integer()} | {:error, term()}
  defexport(file_feedback(attrs, actor), do: Feedbacks.file(attrs, actor))

  @doc "Files a memory report (gaia#67, #68), the memory door's alone (seshat#134): keyed by its filing, so one filing is one report."
  @spec file_memory_report(map(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer() | nil} | {:error, term()}
  defexport(file_memory_report(attrs, actor), do: Feedbacks.file_memory_report(attrs, actor))

  @doc "A memory report as the platform reads it (gaia#67, #68): the one text the preview, the readback and the triage list show."
  @spec memory_report_text(map()) :: String.t()
  defexport(memory_report_text(report), do: Feedbacks.memory_text(report))

  @doc "The memory report a filing was sent as (gaia#67), or nil."
  @spec memory_report(String.t()) :: map() | nil
  defexport(memory_report(key), do: Feedbacks.memory_report(key))

  @doc "Which of the keys a memory report has been filed under (gaia#67), for the door's recovery (seshat#134)."
  @spec memory_report_keys([String.t()]) :: MapSet.t(String.t())
  defexport(memory_report_keys(keys), do: Feedbacks.memory_report_keys(keys))

  @doc "Moves a platform report's status, with a note; the operator's or the triage resident's."
  @spec move_feedback(pos_integer(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(move_feedback(number, status, note, actor),
    do: Feedbacks.move(number, status, note, actor)
  )

  @doc "Converts a report into a triage candidate with its disposition (gaia#66): the operator's or the triage resident's."
  @spec convert_feedback(pos_integer(), map(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(convert_feedback(number, attrs, actor), do: Feedbacks.convert(number, attrs, actor))

  @doc "Every platform report, newest first, narrowed by kind and status."
  @spec feedback(map()) :: [map()]
  defexport(feedback(filters), do: Feedbacks.list(filters))

  @doc "One platform report, or nil."
  @spec feedback_report(pos_integer()) :: map() | nil
  defexport(feedback_report(number), do: Feedbacks.get(number))

  @doc "The reports an account filed or its residents did."
  @spec feedback_for_account(String.t()) :: [map()]
  defexport(feedback_for_account(account_id), do: Feedbacks.for_account(account_id))

  @doc "The reports a resident filed."
  @spec feedback_for_resident(String.t()) :: [map()]
  defexport(feedback_for_resident(resident_id), do: Feedbacks.for_resident(resident_id))

  @doc "Whether the resident triages platform reports."
  @spec triage?(String.t()) :: boolean()
  defexport(triage?(resident_id), do: Feedbacks.triage?(resident_id))

  @doc "The triage resident's id, or nil."
  @spec triage_resident() :: String.t() | nil
  defexport(triage_resident(), do: Feedbacks.triage_resident())

  @doc "The triage desk as the Operator screen shows it (gaia#23): the slug, where it came from (`setting`, `environment` or nil), and who set it, when and why."
  @spec triage_desk() :: map()
  defexport(triage_desk(), do: Feedbacks.triage_desk())

  @doc "Sets the triage desk to a resident by slug, or to nobody (nil), with a note; the operator's or the console's (gaia#23)."
  @spec set_triage_resident(String.t() | nil, String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_triage_resident(slug, note, actor),
    do: Feedbacks.set_triage_resident(slug, note, actor)
  )

  @doc "The platform's boots since `at`, oldest first."
  defexport(boots_since(at), do: Boots.since(at))

  @doc "A boot's line for a notice, stamped `stamp`."
  defexport(boot_line(boot, stamp), span: false, do: Boots.line(boot, stamp))

  @doc "Whether a coverage state covers an item."
  defexport(coverage_covered?(state, item), span: false, do: Coverage.covered?(state, item))

  @doc "A sheet's demands in their order, `posted` marked."
  defexport(sheet_ordered(demands, posted), span: false, do: Sheet.ordered(demands, posted))

  @doc "A sheet item's key, from its kind and target."
  defexport(sheet_key(kind, target), span: false, do: Sheet.key(kind, target))
end
