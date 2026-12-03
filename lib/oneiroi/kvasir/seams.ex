defmodule Oneiroi.Kvasir.ConsentSet do
  @moduledoc """
  The consent set (db-access-consent §5.4, kvasir#18, #29): the residents
  of the request's one scope, read from the scope's metadata alone and
  never from the rows the request matched (T-C3).

  Andrew's ruling, 2026-12-03 (q4): "we should only ask residents for
  consent. They reply more or less immediately, humans slow down the
  process." So:
  - her main chat, or any session of hers alone: her;
  - a house thread's turns: her and every resident the session names
    among its participants;
  - mail: her and the other resident.

  Witnesses and other humans are never asked.
  """

  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kvasir.Independence

  @doc "The residents whose unanimous consent a request on `session` of `resident` needs."
  @spec parties(String.t(), String.t()) :: [String.t()]
  def parties(resident, session) do
    others = Independence.as(:app, fn -> named(resident, session) end)

    ["resident:#{resident}" | others |> Enum.uniq() |> Enum.sort() |> Enum.map(&"resident:#{&1}")]
  end

  # The other residents her session names among its participants.
  defp named(resident, session) do
    case Enum.find(Kumbukumbu.sessions({:resident, resident}), &(&1.key == session)) do
      %{participants: ps} when is_list(ps) -> for "resident:" <> id <- ps, id != resident, do: id
      _none -> []
    end
  end
end

defmodule Oneiroi.Kvasir.Independence do
  @moduledoc """
  Each independent component's own database login (kvasir#17, #33;
  db-access-consent §4.2, §4.4, §5.2). Andrew's ruling, 2026-12-03 (q2):
  "I don't think this needs a separate deployable per component, at
  least for now. Eventually there could be an argument for separate
  components to keep the credentials apart." So these get a login each:
  - custody
  - the gate
  - the mailbox
  - the mint authority
  - the credential registry

  Kvasir's tables are walled off from the application role (kvasir#33):
  only these five roles and `kvasir_reader` reach them.

  Each component runs one of two ways:
  - **Its own login:** a URL in `KVASIR_<COMPONENT>_DATABASE_URL` gives
    the component its own one-connection pool, an `Oneiroi.Repo` started
    under its name, and `as/2` points the process at it.
  - **`shared`:** the component stays on the application's pool and
    takes its role with `SET LOCAL ROLE` inside a transaction.
    `oneiroi_app` is a member of each component role with `INHERIT
    FALSE`: it can become the role, and holds none of its privileges as
    itself.

  The conversation machinery's and the emergency path's table work runs
  as custody. Their own writes outside Kvasir run as the application
  again through `as(:app, fun)`: her repository, her letters, her
  sessions.

  In `shared` mode one transaction holds a whole act, so an act that
  raises takes its intent receipt with it; real logins keep receipts
  write-ahead in their own commits.
  """

  alias Oneiroi.Config.Secret
  alias Oneiroi.Repo

  @components [:custody, :gate, :mailbox, :mint, :registry]

  @type component ::
          :custody | :mint | :machinery | :gate | :mailbox | :registry | :emergency | :app

  @doc "The components with a login of their own."
  @spec components() :: [atom()]
  def components, do: @components

  @doc "Runs `fun` as `component`: its own pool, or its role on the shared one; `:app` as the application."
  @spec as(component(), (-> result)) :: result when result: term()
  def as(component, fun)
      when component in [
             :custody,
             :mint,
             :machinery,
             :gate,
             :mailbox,
             :registry,
             :emergency,
             :app
           ] do
    c = component(component)
    outer = Process.get(:kvasir_component)
    Process.put(:kvasir_component, c)

    try do
      case pool(c) do
        Repo -> on_shared(role(c), fun)
        name -> on_pool(name, fun)
      end
    after
      if outer, do: Process.put(:kvasir_component, outer), else: Process.delete(:kvasir_component)
    end
  end

  @doc """
  Runs `fun` as the component already acting in this process, or as
  `default` when none is: what a module every component shares (the
  receipts, the buffers, the door's reads) uses, so a receipt the gate
  writes is written under the gate's role.
  """
  @spec within(component(), (-> result)) :: result when result: term()
  def within(default, fun) do
    case Process.get(:kvasir_component) do
      c when c in [nil, :app] -> as(default, fun)
      c -> as(c, fun)
    end
  end

  # A pool of its own: the process's Repo pointed at it for the call.
  defp on_pool(name, fun) do
    previous = Repo.get_dynamic_repo()
    Repo.put_dynamic_repo(name)

    try do
      fun.()
    after
      Repo.put_dynamic_repo(previous)
    end
  end

  # The shared pool: the role taken for the call, locally, and given
  # back; in a transaction of its own when none is open.
  defp on_shared(role, fun) do
    previous = Repo.get_dynamic_repo()
    Repo.put_dynamic_repo(Repo)

    try do
      if Repo.in_transaction?(), do: switched(role, fun), else: transacted(role, fun)
    after
      Repo.put_dynamic_repo(previous)
    end
  end

  defp switched(role, fun) do
    %{rows: [[before]]} = Repo.query!("SELECT current_user")
    set(role)

    try do
      fun.()
    after
      set(before)
    end
  end

  defp transacted(role, fun) do
    # Given back before the transaction ends too: under the sandbox this
    # transaction is a savepoint, and a local setting outlives a released
    # savepoint (CLAUDE.md, "Where things actually run").
    {:ok, result} = Repo.transaction(fn -> switched(role, fun) end)

    result
  end

  # Every role here is one of this module's literals or `current_user`.
  defp set(role), do: Repo.query!("SELECT set_config('role', $1, true)", [role])

  @doc "The pools to start: one `Oneiroi.Repo` under each component's login that is not shared."
  @spec children() :: [Supervisor.child_spec()]
  def children do
    for c <- @components, login = login(c), login != :shared do
      Supervisor.child_spec({Repo, name: name(c), kvasir_login: login}, id: name(c))
    end
  end

  @doc "The registered name of a component's pool."
  @spec name(atom()) :: atom()
  def name(:custody), do: :kvasir_pool_custody
  def name(:gate), do: :kvasir_pool_gate
  def name(:mailbox), do: :kvasir_pool_mailbox
  def name(:mint), do: :kvasir_pool_mint
  def name(:registry), do: :kvasir_pool_registry

  @doc "A component's database role."
  @spec role(atom()) :: String.t()
  def role(:custody), do: "kvasir_custody"
  def role(:gate), do: "kvasir_gate"
  def role(:mailbox), do: "kvasir_mailbox"
  def role(:mint), do: "kvasir_mint"
  def role(:registry), do: "kvasir_registry"
  def role(:app), do: Repo.app_role()

  # The machinery's and the emergency path's table work is custody's.
  defp component(c) when c in [:machinery, :emergency], do: :custody
  defp component(c), do: c

  defp pool(c) when c in @components do
    if Process.whereis(name(c)), do: name(c), else: Repo
  end

  defp pool(:app), do: Repo

  defp login(:custody), do: open(Oneiroi.Config.fetch!(:kvasir, :custody_database_url))
  defp login(:gate), do: open(Oneiroi.Config.fetch!(:kvasir, :gate_database_url))
  defp login(:mailbox), do: open(Oneiroi.Config.fetch!(:kvasir, :mailbox_database_url))
  defp login(:mint), do: open(Oneiroi.Config.fetch!(:kvasir, :mint_database_url))
  defp login(:registry), do: open(Oneiroi.Config.fetch!(:kvasir, :registry_database_url))

  defp open(%Secret{} = secret), do: Secret.unwrap(secret)
  defp open(plain), do: plain
end

defmodule Oneiroi.Kvasir.Letters do
  @moduledoc """
  How custody's letters reach a resident (db-access-consent §3, §8;
  kvasir#19, #27): the ask, and the emergency path's disclosure, each a
  house letter to her main conversation, which wakes her next turn.
  A resident with no main conversation is a letter undelivered, which
  the caller refuses on: an ask nobody can read is no ask, and a
  disclosure that cannot be written does not open the path.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Kvasir.Independence

  @callback deliver(String.t(), String.t()) :: :ok | {:error, Error.t()}

  @doc "Sends `text` to the resident's main conversation."
  @spec deliver(String.t(), String.t()) :: :ok | {:error, Error.t()}
  def deliver(resident, text), do: Independence.as(:app, fn -> sent(resident, text) end)

  defp sent(resident, text) do
    with %{key: key} <-
           Enum.find(Kumbukumbu.sessions({:resident, resident}), &(&1.kind == "main")),
         {:ok, letter} when letter != :no_conversation <-
           Kumbukumbu.letter_to_session(resident, key, text, Actor.platform()) do
      :ok
    else
      _ -> {:error, Error.new(:kvasir_letter_undelivered, :kvasir_letters_deliver)}
    end
  end
end
