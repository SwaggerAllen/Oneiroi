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
  Each independent component's own role and pool (kvasir#17, #33;
  db-access-consent §4.2, §4.4, §5.2). Andrew's ruling, 2026-12-03 (q2):
  "I don't think this needs a separate deployable per component, at
  least for now. Eventually there could be an argument for separate
  components to keep the credentials apart." So these are kept apart:
  - custody
  - the gate
  - the mailbox
  - the mint authority
  - the credential registry

  Kvasir's tables are walled off from the application role (kvasir#33):
  only these five roles and `kvasir_reader` reach them.

  Andrew revised it (2026-12-03): "yeah, lets do that, I'd wondered if
  that was overkill". So there are no logins of their own: one
  credential, `DATABASE_URL`, and a NOLOGIN role a component, taken by
  `SET ROLE` on connect of the component's own one-connection pool, the
  way `Oneiroi.Repo` takes `oneiroi_app`. `as/2` points the process at
  the pool. Separate pools are separate transactions, so a component's
  write-ahead receipt commits on its own.

  The suite cannot span pools (its sandbox is one transaction a test), so
  under it (`kvasir_pools: false`) a component takes its role with a
  local `SET ROLE` on the test's own connection instead.

  The conversation machinery's and the emergency path's table work runs
  as custody. Their own writes outside Kvasir run as the application
  again through `as(:app, fun)`: her repository, her letters, her
  sessions.

  """

  alias Oneiroi.Repo

  @components [:custody, :gate, :mailbox, :mint, :registry]

  @type component ::
          :custody | :mint | :machinery | :gate | :mailbox | :registry | :emergency | :app

  @doc "The components with a role and pool of their own."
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

  @doc """
  The pools to start: one `Oneiroi.Repo` a component, on the one
  credential with its role taken on connect (kvasir#17). None under the
  suite (`kvasir_pools: false`), whose sandbox cannot span pools.
  """
  @spec children() :: [Supervisor.child_spec()]
  def children,
    do: if(Application.get_env(:oneiroi, :kvasir_pools, true), do: pool_specs(), else: [])

  @doc "One pool spec a component."
  @spec pool_specs() :: [Supervisor.child_spec()]
  def pool_specs,
    do:
      for(
        c <- @components,
        do: Supervisor.child_spec({Repo, name: name(c), kvasir_role: role(c)}, id: name(c))
      )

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
