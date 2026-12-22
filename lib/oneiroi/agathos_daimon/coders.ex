defmodule Oneiroi.AgathosDaimon.Coders do
  @moduledoc """
  Her coders (sunna#217, sunna#218): the runtimes a resident's coding
  agent runs on, which one is primary (the one the queue sees) and which
  secondary, the fallback switch and the cap on the secondary's runs at
  once.

  A runtime is a name with a coder adapter registered for it
  (kumbukumbu#169), `coder-<runtime>`; the adapter named `coding-agent`
  before the rename is Claude Code's. Never set, the roles are her
  registered coder adapters in registration order: the first primary, the
  later ones secondary, so one coder is primary with no secondary.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon.CoderNames
  alias Oneiroi.AgathosDaimon.CoderSettings
  alias Oneiroi.AgathosDaimon.Commands
  alias Oneiroi.AgathosDaimon.Error
  alias Oneiroi.AgathosDaimon.Residents
  alias Oneiroi.AgathosDaimon.Router
  alias Oneiroi.AgathosDaimon.Store
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @doc "The coder runtimes the platform knows (an open set: adding one is an entry in `CoderNames`)."
  @spec runtimes() :: [String.t()]
  def runtimes, do: CoderNames.runtimes()

  @doc "The runtime a coder adapter's name stands for, or nil for any other adapter."
  @spec adapter_runtime(String.t() | nil) :: String.t() | nil
  def adapter_runtime(adapter), do: CoderNames.adapter_runtime(adapter)

  @doc """
  Her live coder adapters' runtimes, in the order first registered: a
  `brain` adapter whose name is a coder's, revoked ones left out, each
  runtime once.
  """
  @spec registered(String.t()) :: [String.t()]
  def registered(resident_id) do
    resident_id
    |> Residents.adapters()
    |> Enum.filter(&(is_nil(&1.revoked_at) and &1.role == "brain"))
    |> Enum.map(&{adapter_runtime(&1.adapter), first_registered(&1)})
    |> Enum.reject(&is_nil(elem(&1, 0)))
    |> Enum.sort_by(&elem(&1, 1), &before?/2)
    |> Enum.map(&elem(&1, 0))
    |> Enum.uniq()
  end

  @doc """
  Her coders (sunna#218): as her witness set them, else derived from
  registration; with her limited secondaries, each since when, its reset
  and the run that found it.
  """
  @spec coders(String.t()) :: map()
  def coders(resident_id) do
    {row, limits} =
      Scope.resident(resident_id, fn -> {Store.get(resident_id), Store.coder_limited()} end)

    base =
      case row do
        %{coders_set_at: %DateTime{}} = r ->
          %{
            primary: r.coders_primary,
            secondaries: r.coders_secondaries || [],
            fallback: r.coders_fallback != false,
            cap: r.coders_cap || CoderNames.default_cap(),
            set: true
          }

        _never ->
          Map.delete(derived(resident_id), :limited)
      end

    Map.put(
      base,
      :limited,
      Map.new(limits, fn l ->
        {l.runtime, %{reset: l.reset, since: l.since, delegation_id: l.delegation_id}}
      end)
    )
  end

  @doc "Her coders as derived from registration, never set (sunna#218)."
  @spec derived(String.t()) :: map()
  def derived(resident_id) do
    {primary, secondaries} =
      case registered(resident_id) do
        [] -> {nil, []}
        [first | rest] -> {first, rest}
      end

    %{
      primary: primary,
      secondaries: secondaries,
      fallback: true,
      cap: CoderNames.default_cap(),
      set: false,
      limited: %{}
    }
  end

  @doc "Her witness sets her coders' roles (sunna#218): the whole record."
  @spec set(String.t(), map(), Actor.t()) :: :ok | {:error, term()}
  def set(resident_id, attrs, %Actor{} = actor) do
    command = %Commands.AssignCoders{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      primary: field(attrs, :primary),
      secondaries: field(attrs, :secondaries),
      fallback: field(attrs, :fallback),
      cap: field(attrs, :cap)
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  # How many reported fallbacks a card shows (sunna#222).
  @fallbacks_shown 10

  @doc """
  Her coder's settings (sunna#222), one entry a coder runtime in runtime
  order, the defaults filled in: the settings, when her witness last
  set them, the last good read (by which command and when), whether a
  setting changed since that read, and the fallbacks reported, newest
  first.
  """
  @spec settings(String.t()) :: [map()]
  def settings(resident_id) do
    {rows, fallbacks} =
      Scope.resident(resident_id, fn ->
        {Store.coder_settings(), Store.coder_fallbacks(@fallbacks_shown * length(runtimes()))}
      end)

    rows = Map.new(rows, &{&1.runtime, &1})

    for runtime <- runtimes() do
      row = Map.get(rows, runtime)

      runtime
      |> values(row)
      |> Map.merge(%{
        runtime: runtime,
        set_at: row && row.set_at,
        last_read: last_read(row),
        changed_since_read: changed_since_read?(row),
        fallbacks:
          fallbacks
          |> Enum.filter(&(&1.runtime == runtime))
          |> Enum.take(@fallbacks_shown)
          |> Enum.map(&fallback_view/1)
      })
    end
  end

  @doc "Her witness sets one runtime's settings (sunna#222): the whole set."
  @spec set_settings(String.t(), String.t(), map(), Actor.t()) :: :ok | {:error, term()}
  def set_settings(resident_id, runtime, attrs, %Actor{} = actor) do
    command = %Commands.SetCoderSettings{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      runtime: runtime,
      permissions: field(attrs, :permissions),
      primary_model: field(attrs, :primary_model),
      secondary_model: field(attrs, :secondary_model),
      network: field(attrs, :network)
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc """
  A read by her coder's launcher or delegate (sunna#222): recorded with
  its command and runtime and the fallback records it carries, and
  answered with every runtime's settings, the defaults filled in, and
  the ids of the records now kept.
  """
  @spec read_settings(String.t(), String.t(), String.t(), term(), Actor.t()) ::
          {:ok, map()} | {:error, term()}
  def read_settings(resident_id, command, runtime, fallbacks, %Actor{} = actor) do
    {kept, acknowledged} = CoderSettings.take_fallbacks(fallbacks)
    at = Clock.now()

    record = %Commands.RecordCoderSettingsRead{
      actor: actor,
      at: at,
      id: resident_id,
      command: command,
      runtime: runtime,
      fallbacks: kept
    }

    with {:ok, _} <- Router.dispatch_sited(record) do
      {:ok,
       %{
         settings:
           resident_id |> settings() |> Map.new(&{&1.runtime, Map.take(&1, setting_keys())}),
         acknowledged: acknowledged,
         read_at: at
       }}
    end
  end

  defp setting_keys, do: [:permissions, :primary_model, :secondary_model, :network]

  defp values(runtime, nil), do: CoderSettings.defaults(runtime)

  defp values(runtime, row) do
    if row.set_at,
      do: Map.put(Map.take(row, setting_keys()), :permissions, "auto"),
      else: CoderSettings.defaults(runtime)
  end

  defp last_read(%{last_read_at: %DateTime{} = at, last_read_by: by}), do: %{by: by, at: at}
  defp last_read(_row), do: nil

  defp changed_since_read?(%{set_at: %DateTime{} = set, last_read_at: %DateTime{} = read}),
    do: DateTime.compare(set, read) == :gt

  defp changed_since_read?(%{set_at: %DateTime{}}), do: true
  defp changed_since_read?(_row), do: false

  defp fallback_view(f),
    do: %{
      id: f.fallback_id,
      at: f.at,
      command: f.command,
      used: f.used,
      reason: f.reason,
      mode: f.mode,
      reported_at: f.reported_at
    }

  @doc "Records a secondary limited (sunna#218), from a run that settled `limited`."
  @spec record_limited(String.t(), map(), Actor.t()) :: :ok | {:error, term()}
  def record_limited(resident_id, attrs, %Actor{} = actor) do
    command = %Commands.RecordSecondaryLimited{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      runtime: field(attrs, :runtime),
      reset: field(attrs, :reset),
      delegation_id: field(attrs, :delegation_id),
      household: field(attrs, :household),
      task: field(attrs, :task),
      act: field(attrs, :act),
      primary_session_key: field(attrs, :primary_session_key),
      primary_turn_ref: field(attrs, :primary_turn_ref)
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc "Clears a limited secondary (sunna#218): `reset` when its time came, `witness` by her witness."
  @spec clear_limited(String.t(), String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def clear_limited(resident_id, runtime, reason, %Actor{} = actor) do
    if Map.has_key?(coders(resident_id).limited, runtime),
      do: clear(resident_id, runtime, reason, actor),
      else:
        {:error,
         Error.new(:agathos_daimon_coders_not_limited, :agathos_daimon_coders_clear_limit_none,
           runtime: runtime
         )}
  end

  defp clear(resident_id, runtime, reason, actor) do
    command = %Commands.ClearSecondaryLimited{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      runtime: runtime,
      reason: reason
    }

    with {:ok, _} <- Router.dispatch_sited(command), do: :ok
  end

  @doc """
  Renames `coding-agent` to `coder-claude-code`, keeping its token
  (sunna#217), for every resident holding one; idempotent. The answer is
  the residents renamed.
  """
  @spec rename_coding_agents() :: [String.t()]
  def rename_coding_agents do
    holders =
      Scope.platform(fn ->
        Repo.all(
          # oneiroi:allow tenant_predicate: a platform pass renaming every resident's coding agents
          from(a in Store.Adapter,
            where: a.adapter == "coding-agent" and is_nil(a.revoked_at),
            select: a.resident_id
          )
        )
      end)

    for id <- holders,
        {:ok, _} <-
          [
            Router.dispatch_sited(%Commands.RenameAdapter{
              actor: Actor.platform(),
              at: Clock.now(),
              id: id,
              from: "coding-agent",
              to: CoderNames.adapter_name("claude-code")
            })
          ],
        do: id
  end

  @doc "Her secondaries limited and cleared, each with since, reset and how it was cleared (the bell's)."
  @spec limits(String.t()) :: [Store.CoderLimit.t()]
  def limits(resident_id), do: Scope.resident(resident_id, fn -> Store.coder_limits() end)

  @doc "Every limited secondary whose reset time has passed, across residents (the sweep's, by name)."
  @spec due(DateTime.t()) :: [Store.CoderLimit.t()]
  def due(now), do: Scope.platform(fn -> Store.coder_limits_due(now) end)

  defp field(attrs, key), do: Map.get(attrs, key, Map.get(attrs, Atom.to_string(key)))

  defp first_registered(adapter),
    do: Map.get(adapter, :first_registered_at) || adapter.registered_at

  defp before?(nil, _b), do: false
  defp before?(_a, nil), do: true
  defp before?(a, b), do: DateTime.compare(a, b) != :gt
end
