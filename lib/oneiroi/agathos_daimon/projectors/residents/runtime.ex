defmodule Oneiroi.AgathosDaimon.Projectors.Residents.Runtime do
  @moduledoc """
  What she runs on, a part of the residents projection
  (`Oneiroi.AgathosDaimon.Projectors.Residents`, agathos-daimon#66): the
  chat model's pin and its telling, her timezone, and her adapters'
  rows (spec §8).
  """

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.AgathosDaimon.CoderSettings
  alias Oneiroi.AgathosDaimon.Events
  alias Oneiroi.AgathosDaimon.Projectors.Residents.Rows
  alias Oneiroi.AgathosDaimon.Store.Adapter
  alias Oneiroi.AgathosDaimon.Store.CoderFallback
  alias Oneiroi.AgathosDaimon.Store.CoderLimit
  alias Oneiroi.AgathosDaimon.Store.CoderSetting
  alias Oneiroi.AgathosDaimon.Store.Resident

  @doc "The event's rows, added to the projection's multi."
  @spec fold(Multi.t(), struct(), map()) :: Multi.t()
  def fold(multi, event, metadata)

  # Told already when there is nobody to tell: before first contact the
  # pin changes freely (spec §6.4).
  def fold(multi, %Events.ModelPinChanged{} = e, _metadata) do
    query =
      from(r in Resident,
        where: r.id == ^e.id,
        update: [
          set: [
            chat_model: ^e.model,
            model_pinned_at: ^e.at,
            model_told: is_nil(r.first_contact_at)
          ]
        ]
      )

    Multi.update_all(multi, {:pin, e.id}, query, [])
  end

  def fold(multi, %Events.ModelChangeTold{} = e, _metadata),
    do: Rows.set(multi, e.id, model_told: true)

  def fold(multi, %Events.TimezoneSet{} = e, _metadata),
    do: Rows.set(multi, e.id, timezone: e.timezone)

  def fold(multi, %Events.RuntimeSet{} = e, _metadata),
    do:
      Rows.set(multi, e.id,
        runtime: e.runtime,
        runtime_backend: e.backend,
        runtime_offline: e.offline
      )

  def fold(multi, %Events.AdapterRegistered{} = e, _metadata) do
    Multi.insert(
      multi,
      {:adapter, e.adapter},
      %Adapter{
        resident_id: e.id,
        adapter: e.adapter,
        role: e.role,
        token_hash: e.token_hash,
        registered_at: e.at,
        first_registered_at: e.at
      },
      on_conflict: [
        set: [role: e.role, token_hash: e.token_hash, registered_at: e.at, revoked_at: nil]
      ],
      conflict_target: [:resident_id, :adapter]
    )
  end

  # The row keeps its token hash and when it was first registered.
  def fold(multi, %Events.AdapterRenamed{} = e, _metadata) do
    Multi.update_all(
      multi,
      {:adapter_renamed, e.from},
      from(a in Adapter, where: a.resident_id == ^e.id and a.adapter == ^e.from),
      set: [adapter: e.to]
    )
  end

  def fold(multi, %Events.CodersAssigned{} = e, _metadata),
    do:
      Rows.set(multi, e.id,
        coders_primary: e.primary,
        coders_secondaries: e.secondaries,
        coders_fallback: e.fallback,
        coders_cap: e.cap,
        coders_set_at: e.at
      )

  # Limited since the first record after it was last usable; a later one
  # updates the reset and the run (sunna#218).
  def fold(multi, %Events.SecondaryLimited{} = e, _metadata) do
    Multi.insert(
      multi,
      {:coder_limit, e.runtime},
      %CoderLimit{
        resident_id: e.id,
        runtime: e.runtime,
        reset: e.reset,
        since: e.at,
        delegation_id: e.delegation_id,
        household_id: e.household,
        task: e.task,
        act: e.act
      },
      # Limited since the first record after it was last usable.
      on_conflict:
        from(l in CoderLimit,
          update: [
            set: [
              since:
                fragment(
                  "CASE WHEN ? IS NULL THEN ? ELSE EXCLUDED.since END",
                  l.cleared_at,
                  l.since
                ),
              reset: fragment("EXCLUDED.reset"),
              delegation_id: fragment("EXCLUDED.delegation_id"),
              household_id: fragment("EXCLUDED.household_id"),
              task: fragment("EXCLUDED.task"),
              act: fragment("EXCLUDED.act"),
              cleared_at: nil,
              cleared_reason: nil
            ]
          ]
        ),
      conflict_target: [:resident_id, :runtime]
    )
  end

  # Kept once cleared, for the bell's "usable again" (sunna#218).
  def fold(multi, %Events.SecondaryLimitCleared{} = e, _metadata) do
    Multi.update_all(
      multi,
      {:coder_limit_cleared, e.runtime},
      from(l in CoderLimit, where: l.resident_id == ^e.id and l.runtime == ^e.runtime),
      set: [cleared_at: e.at, cleared_reason: e.reason]
    )
  end

  # Her coder's settings for a runtime (sunna#222): the set replaces the
  # last, its read kept.
  def fold(multi, %Events.CoderSettingsSet{} = e, _metadata) do
    Multi.insert(
      multi,
      {:coder_setting, e.runtime},
      %CoderSetting{
        resident_id: e.id,
        runtime: e.runtime,
        permissions: e.permissions,
        primary_model: e.primary_model,
        secondary_model: e.secondary_model,
        network: e.network,
        set_at: e.at
      },
      on_conflict:
        {:replace, [:permissions, :primary_model, :secondary_model, :network, :set_at]},
      conflict_target: [:resident_id, :runtime]
    )
  end

  # A good read (sunna#222): the runtime's last read, by which command
  # and when, a never-set runtime's row made with its defaults; each
  # fallback it carried kept once, reported at this read.
  def fold(multi, %Events.CoderSettingsRead{} = e, _metadata) do
    d = CoderSettings.defaults(e.runtime)

    multi =
      Multi.insert(
        multi,
        {:coder_setting_read, e.runtime},
        %CoderSetting{
          resident_id: e.id,
          runtime: e.runtime,
          permissions: d.permissions,
          network: d.network,
          last_read_at: e.at,
          last_read_by: e.command
        },
        on_conflict: {:replace, [:last_read_at, :last_read_by]},
        conflict_target: [:resident_id, :runtime]
      )

    Enum.reduce(e.fallbacks || [], multi, fn f, acc ->
      Multi.insert(
        acc,
        {:coder_fallback, key(f, :id)},
        %CoderFallback{
          resident_id: e.id,
          fallback_id: key(f, :id),
          runtime: key(f, :runtime),
          at: key(f, :at),
          command: key(f, :command),
          used: key(f, :used),
          reason: key(f, :reason),
          mode: key(f, :mode),
          reported_at: e.at
        },
        on_conflict: :nothing,
        conflict_target: [:resident_id, :fallback_id]
      )
    end)
  end

  def fold(multi, %Events.AdapterRevoked{} = e, _metadata) do
    Multi.update_all(
      multi,
      {:adapter, e.adapter},
      from(a in Adapter, where: a.resident_id == ^e.id and a.adapter == ^e.adapter),
      set: [revoked_at: e.at]
    )
  end

  # A fallback record's field, its keys strings as written or atoms as
  # the event store reads them back.
  defp key(f, k), do: Map.get(f, Atom.to_string(k), Map.get(f, k))
end
