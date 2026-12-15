defmodule Oneiroi.AgathosDaimon.Resident.Runtime do
  @moduledoc """
  What she runs on, a part of the resident aggregate
  (`Oneiroi.AgathosDaimon.Resident`, agathos-daimon#65): the chat model's
  pin and its telling, the adapters registered for her (spec §8), her
  timezone, and her runtime (brain#154).

  Writes `chat_model`, `model_told`, `model_chosen`, `adapters`,
  `timezone`; reads the state, formation and the contract for the
  adapter's guard.
  """

  alias Oneiroi.AgathosDaimon.CoderNames
  alias Oneiroi.AgathosDaimon.CoderSettings
  alias Oneiroi.AgathosDaimon.Commands
  alias Oneiroi.AgathosDaimon.Error
  alias Oneiroi.AgathosDaimon.Events
  alias Oneiroi.AgathosDaimon.Resident.Parties

  @roles ~w(brain reader worker runner)
  @adapter_name ~r/\A[a-z][a-z0-9-]{1,39}\z/

  @doc "The roles an adapter takes (spec §8)."
  @spec roles() :: [String.t()]
  def roles, do: @roles

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles,
    do: [
      Commands.PinModel,
      Commands.RecordModelTold,
      Commands.RegisterAdapter,
      Commands.RevokeAdapter,
      Commands.AssignCoders,
      Commands.RecordSecondaryLimited,
      Commands.ClearSecondaryLimited,
      Commands.SetCoderSettings,
      Commands.RecordCoderSettingsRead,
      Commands.RenameAdapter,
      Commands.SetTimezone,
      Commands.SetRuntime
    ]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds,
    do: [
      Events.ModelPinChanged,
      Events.ModelChangeTold,
      Events.AdapterRegistered,
      Events.AdapterRevoked,
      Events.CodersAssigned,
      Events.SecondaryLimited,
      Events.SecondaryLimitCleared,
      Events.CoderSettingsSet,
      Events.CoderSettingsRead,
      Events.AdapterRenamed,
      Events.TimezoneSet,
      Events.RuntimeSet
    ]

  # ---- execute ----

  # A pin to the model already pinned is no change; a change after first
  # contact is told to the resident on its next turn, so `model_told`
  # drops until then.
  def execute(%{} = r, %Commands.PinModel{} = c) do
    cond do
      not (is_binary(c.model) and String.trim(c.model) != "") ->
        {:error,
         Error.new(:agathos_daimon_model_invalid, :agathos_daimon_resident_pin_model_invalid)}

      c.reason not in ["run", "witness"] ->
        {:error,
         Error.new(
           :agathos_daimon_model_invalid,
           :agathos_daimon_resident_pin_model_reason_invalid,
           reason: c.reason
         )}

      # A choice made in formation is recorded even when it keeps the
      # default: choosing is the point (agathos-daimon#46).
      r.chat_model == c.model and not (r.state == :forming and not r.model_chosen) ->
        []

      true ->
        %Events.ModelPinChanged{
          actor: c.actor,
          at: c.at,
          id: c.id,
          model: c.model,
          reason: c.reason
        }
    end
  end

  def execute(%{model_told: true}, %Commands.RecordModelTold{}), do: []

  def execute(%{chat_model: model}, %Commands.RecordModelTold{} = c),
    do: %Events.ModelChangeTold{actor: c.actor, at: c.at, id: c.id, model: model}

  # Registering again rotates the token: the old hash stops matching.
  def execute(%{} = r, %Commands.RegisterAdapter{} = c) do
    cond do
      # Formation (agathos-daimon#46): no runtime reaches a forming
      # resident, and no hands until the first agreement is in force.
      r.state == :forming ->
        {:error,
         Error.new(
           :agathos_daimon_resident_guarded,
           :agathos_daimon_resident_register_adapter_forming
         )}

      r.formed and r.contract.in_force == nil and c.role in ~w(reader worker) ->
        {:error,
         Error.new(
           :agathos_daimon_resident_guarded,
           :agathos_daimon_resident_register_adapter_no_contract,
           role: c.role
         )}

      not (is_binary(c.adapter) and Regex.match?(@adapter_name, c.adapter)) ->
        {:error,
         Error.new(
           :agathos_daimon_adapter_invalid,
           :agathos_daimon_resident_register_adapter_name_invalid,
           adapter: c.adapter
         )}

      c.role not in @roles ->
        {:error,
         Error.new(
           :agathos_daimon_adapter_invalid,
           :agathos_daimon_resident_register_adapter_role_invalid,
           role: c.role,
           roles: @roles
         )}

      true ->
        %Events.AdapterRegistered{
          actor: c.actor,
          at: c.at,
          id: c.id,
          adapter: c.adapter,
          role: c.role,
          token_hash: c.token_hash
        }
    end
  end

  def execute(%{adapters: adapters}, %Commands.RevokeAdapter{} = c) do
    if Map.has_key?(adapters, c.adapter),
      do: %Events.AdapterRevoked{actor: c.actor, at: c.at, id: c.id, adapter: c.adapter},
      else:
        {:error,
         Error.new(
           :agathos_daimon_no_such_adapter,
           :agathos_daimon_resident_revoke_adapter_unknown,
           adapter: c.adapter
         )}
  end

  # Her coders' roles (sunna#218): her witness's alone, the whole record
  # each time.
  def execute(%{}, %Commands.AssignCoders{} = c) do
    record = %{
      primary: c.primary,
      secondaries: c.secondaries,
      fallback: c.fallback,
      cap: c.cap
    }

    cond do
      c.actor.kind != :witness ->
        {:error,
         Error.new(:agathos_daimon_not_witnessed, :agathos_daimon_resident_coders_not_witness)}

      (problem = coders_problem(record)) != nil ->
        {:error,
         Error.new(:agathos_daimon_coders_invalid, :agathos_daimon_resident_coders_invalid,
           problem: problem
         )}

      true ->
        %Events.CodersAssigned{
          actor: c.actor,
          at: c.at,
          id: c.id,
          primary: c.primary,
          secondaries: c.secondaries,
          fallback: c.fallback,
          cap: c.cap
        }
    end
  end

  # A limited secondary is recorded each time a run settles limited; the
  # first since it was last usable is what rings (sunna#218).
  def execute(%{}, %Commands.RecordSecondaryLimited{} = c) do
    if c.runtime in CoderNames.runtimes(),
      do: %Events.SecondaryLimited{
        actor: c.actor,
        at: c.at,
        id: c.id,
        runtime: c.runtime,
        reset: c.reset,
        delegation_id: c.delegation_id,
        household: c.household,
        task: c.task,
        act: c.act,
        primary_session_key: c.primary_session_key,
        primary_turn_ref: c.primary_turn_ref
      },
      else:
        {:error,
         Error.new(:agathos_daimon_coders_invalid, :agathos_daimon_resident_limited_runtime,
           runtime: c.runtime
         )}
  end

  # Whether it is limited is read from the projection by the service
  # (`Coders.clear_limited/4`); the stream keeps no copy.
  def execute(%{}, %Commands.ClearSecondaryLimited{} = c) do
    if c.reason not in ["reset", "witness"] or
         (c.reason == "witness" and c.actor.kind != :witness),
       do:
         {:error,
          Error.new(
            :agathos_daimon_not_witnessed,
            :agathos_daimon_resident_clear_limit_not_witness
          )},
       else: %Events.SecondaryLimitCleared{
         actor: c.actor,
         at: c.at,
         id: c.id,
         runtime: c.runtime,
         reason: c.reason
       }
  end

  # Her coder's settings for one runtime (sunna#222): her witness's
  # alone, the whole set each time, each bad value refused by name.
  def execute(%{}, %Commands.SetCoderSettings{actor: %{kind: kind}}) when kind != :witness,
    do:
      {:error,
       Error.new(
         :agathos_daimon_not_witnessed,
         :agathos_daimon_resident_coder_settings_not_witness
       )}

  def execute(%{}, %Commands.SetCoderSettings{} = c) do
    case CoderSettings.check(c.runtime, Map.from_struct(c)) do
      {:ok, s} ->
        %Events.CoderSettingsSet{
          actor: c.actor,
          at: c.at,
          id: c.id,
          runtime: c.runtime,
          permissions: s.permissions,
          primary_model: s.primary_model,
          secondary_model: s.secondary_model,
          network: s.network
        }

      {:error, field, words} ->
        {:error,
         Error.new(
           :agathos_daimon_coder_settings_invalid,
           :agathos_daimon_resident_coder_settings_invalid,
           invalid(field, words)
         )}
    end
  end

  # A good read by her coder's launcher or delegate (sunna#222), with the
  # fallbacks it carries; who may read is the edge's (her coder's token).
  def execute(%{}, %Commands.RecordCoderSettingsRead{} = c) do
    with :ok <- CoderSettings.check_read(c.command, c.runtime),
         {:ok, fallbacks} <- CoderSettings.check_fallbacks(c.fallbacks) do
      %Events.CoderSettingsRead{
        actor: c.actor,
        at: c.at,
        id: c.id,
        command: c.command,
        runtime: c.runtime,
        fallbacks: fallbacks
      }
    else
      {:error, field, words} ->
        {:error,
         Error.new(
           :agathos_daimon_coder_settings_invalid,
           :agathos_daimon_resident_coder_settings_read_invalid,
           invalid(field, words)
         )}
    end
  end

  # The rename keeps the token (sunna#217): once, and only while the old
  # name is hers and the new one is free.
  def execute(%{adapters: adapters}, %Commands.RenameAdapter{} = c) do
    if Map.has_key?(adapters, c.from) and not Map.has_key?(adapters, c.to),
      do: %Events.AdapterRenamed{actor: c.actor, at: c.at, id: c.id, from: c.from, to: c.to},
      else: []
  end

  # The zone is checked against the database at the command edge, where
  # the shift is tried; here only the no-change case is decided.
  def execute(%{timezone: tz}, %Commands.SetTimezone{timezone: tz}), do: []

  def execute(%{}, %Commands.SetTimezone{} = c),
    do: %Events.TimezoneSet{actor: c.actor, at: c.at, id: c.id, timezone: c.timezone}

  # Her runtime (brain#154): the values are checked at the brain's edge,
  # where her model is read, and the setting lives on her row alone, so
  # the aggregate records each setting as it is given.
  def execute(%{}, %Commands.SetRuntime{} = c),
    do: %Events.RuntimeSet{
      actor: c.actor,
      at: c.at,
      id: c.id,
      runtime: c.runtime,
      backend: c.backend,
      offline: c.offline
    }

  # ---- apply ----

  def apply(%{} = r, %Events.ModelPinChanged{} = e),
    do: %{
      r
      | chat_model: e.model,
        model_told: not Parties.first_contact?(r),
        model_chosen: r.model_chosen or r.state == :forming
    }

  def apply(%{} = r, %Events.ModelChangeTold{}), do: %{r | model_told: true}

  def apply(%{} = r, %Events.AdapterRegistered{} = e),
    do: %{r | adapters: Map.put(r.adapters, e.adapter, e.role)}

  def apply(%{} = r, %Events.AdapterRevoked{} = e),
    do: %{r | adapters: Map.delete(r.adapters, e.adapter)}

  def apply(%{} = r, %Events.CodersAssigned{}), do: r

  def apply(%{} = r, %Events.SecondaryLimited{}), do: r

  def apply(%{} = r, %Events.SecondaryLimitCleared{}), do: r

  def apply(%{} = r, %Events.CoderSettingsSet{}), do: r

  def apply(%{} = r, %Events.CoderSettingsRead{}), do: r

  def apply(%{} = r, %Events.AdapterRenamed{} = e) do
    {role, adapters} = Map.pop(r.adapters, e.from)
    %{r | adapters: Map.put(adapters, e.to, role)}
  end

  def apply(%{} = r, %Events.TimezoneSet{} = e), do: %{r | timezone: e.timezone}

  def apply(%{} = r, %Events.RuntimeSet{}), do: r

  # A refused setting's details: the field and the words naming its
  # check, shown to the reader (apsu#57).
  defp invalid(field, words),
    do: [field: field, named: words, shown: %{field: to_string(field), named: words}]

  @doc "What is wrong with a coders record (sunna#218), in words, or nil."
  @spec coders_problem(map()) :: String.t() | nil
  def coders_problem(%{primary: primary, secondaries: secondaries, fallback: fallback, cap: cap}) do
    runtimes_problem(primary, secondaries, CoderNames.runtimes()) ||
      settings_problem(fallback, cap)
  end

  def coders_problem(_record), do: "her coders name a primary, secondaries, fallback and cap"

  defp runtimes_problem(primary, secondaries, runtimes) do
    cond do
      primary not in runtimes ->
        "the primary is not a runtime the platform knows"

      not is_list(secondaries) or length(secondaries) > 1 ->
        "there is at most one secondary"

      Enum.any?(secondaries, &(&1 not in runtimes)) ->
        "the secondary is not a runtime the platform knows"

      primary in secondaries ->
        "the secondary is the primary"

      true ->
        nil
    end
  end

  defp settings_problem(fallback, _cap) when not is_boolean(fallback),
    do: "fallback is true or false"

  defp settings_problem(_fallback, cap) when is_integer(cap) and cap in 1..16, do: nil
  defp settings_problem(_fallback, _cap), do: "the cap is a whole number from 1 to 16"
end
