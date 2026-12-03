defmodule Oneiroi.Kvasir.ConsentSet do
  @moduledoc """
  The consent set (db-access-consent §5.4, kvasir#18): the protected
  parties of the request's one scope, read from the scope alone and
  never from the rows the request matched (T-C3), so the set cannot
  depend on what the request found.

  kvasir#14 open (q4): who is a protected party of a session (its
  resident; its witness's account; its `participants`; a house
  thread's members; mail's other endpoint) is not yet ruled. Until it
  is, the set is the session's resident alone, which every candidate
  answer includes. The answer plugs in here and nowhere else.
  """

  @doc "The parties whose unanimous consent a request on `session` of `resident` needs."
  @spec parties(String.t(), String.t()) :: [String.t()]
  def parties(resident, _session), do: ["resident:#{resident}"]
end

defmodule Oneiroi.Kvasir.Independence do
  @moduledoc """
  Each independent component's own database login and pool (kvasir#17;
  db-access-consent §4.2, §4.4, §5.2). Andrew's ruling, 2026-12-03 (q2):
  "I don't think this needs a separate deployable per component, at
  least for now. Eventually there could be an argument for separate
  components to keep the credentials apart." So these get a login each:
  - custody
  - the gate
  - the mailbox
  - the mint authority
  - the credential registry

  Each login is its own secret (`KVASIR_<COMPONENT>_DATABASE_URL`) and
  its own one-connection pool, an `Oneiroi.Repo` started under the
  component's name. `as/2` points the process's `Oneiroi.Repo` at that
  pool for the call (`put_dynamic_repo/1`), so every query the component
  makes runs under its own role, and row-level security still applies.

  A URL of `shared` keeps a component on the application's own pool. The
  suite does that, since the sandbox cannot span pools; so do dev and a
  self-hosted instance that chooses to. The conversation machinery and
  the emergency path stay on the application's role.
  """

  alias Oneiroi.Config.Secret

  @components [:custody, :gate, :mailbox, :mint, :registry]

  @type component :: :custody | :mint | :machinery | :gate | :mailbox | :registry | :emergency

  @doc "The components with a login of their own."
  @spec components() :: [atom()]
  def components, do: @components

  @doc "Runs `fun` as `component`: on its own pool when it has one, else the application's."
  @spec as(component(), (-> result)) :: result when result: term()
  def as(component, fun)
      when component in [:custody, :mint, :machinery, :gate, :mailbox, :registry, :emergency] do
    previous = Oneiroi.Repo.get_dynamic_repo()
    Oneiroi.Repo.put_dynamic_repo(pool(component))

    try do
      fun.()
    after
      Oneiroi.Repo.put_dynamic_repo(previous)
    end
  end

  @doc "The pools to start: one `Oneiroi.Repo` under each component's login that is not shared."
  @spec children() :: [Supervisor.child_spec()]
  def children do
    for c <- @components, login = login(c), login != :shared do
      Supervisor.child_spec({Oneiroi.Repo, name: name(c), kvasir_login: login}, id: name(c))
    end
  end

  @doc "The registered name of a component's pool."
  @spec name(atom()) :: atom()
  def name(:custody), do: :kvasir_pool_custody
  def name(:gate), do: :kvasir_pool_gate
  def name(:mailbox), do: :kvasir_pool_mailbox
  def name(:mint), do: :kvasir_pool_mint
  def name(:registry), do: :kvasir_pool_registry

  # A component with its own pool runs on it; the machinery and the
  # emergency path, and a shared component, on the application's own.
  defp pool(c) when c in @components do
    if Process.whereis(name(c)), do: name(c), else: Oneiroi.Repo
  end

  defp pool(_application), do: Oneiroi.Repo

  defp login(:custody), do: open(Oneiroi.Config.fetch!(:kvasir, :custody_database_url))
  defp login(:gate), do: open(Oneiroi.Config.fetch!(:kvasir, :gate_database_url))
  defp login(:mailbox), do: open(Oneiroi.Config.fetch!(:kvasir, :mailbox_database_url))
  defp login(:mint), do: open(Oneiroi.Config.fetch!(:kvasir, :mint_database_url))
  defp login(:registry), do: open(Oneiroi.Config.fetch!(:kvasir, :registry_database_url))

  defp open(%Secret{} = secret), do: Secret.unwrap(secret)
  defp open(plain), do: plain
end

defmodule Oneiroi.Kvasir.Annotations do
  @moduledoc """
  The resident's own notes at custody's surfaces (db-access-consent §3,
  §4.1; lily:design/tool-annotations.md, points 1–2; kvasir#25): at the
  ask, her standing notes on how she answers asks, rendered beside the
  platform's fields and marked as hers; at a validation refusal, a note
  whose trigger matches the refusal's rule. Never merged into the
  platform's own text, and never written by custody.

  kvasir#14 open (q6): the annotation layer is in review and not built,
  and its own open calls are undecided. Until it lands there are no
  notes, and the ask and the refusals carry the platform's text alone.
  The layer plugs in here.
  """

  @doc "Her notes for the ask's surface, each `%{text, by, at}`: none until the layer lands."
  @spec for_ask(String.t()) :: [map()]
  def for_ask(_resident), do: []

  @doc "Her note matching a refusal's rule, if any: none until the layer lands."
  @spec for_refusal(String.t(), atom()) :: map() | nil
  def for_refusal(_resident, _kind), do: nil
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

  @callback deliver(String.t(), String.t()) :: :ok | {:error, Error.t()}

  @doc "Sends `text` to the resident's main conversation."
  @spec deliver(String.t(), String.t()) :: :ok | {:error, Error.t()}
  def deliver(resident, text) do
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
