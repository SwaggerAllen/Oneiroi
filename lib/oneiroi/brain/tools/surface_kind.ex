defmodule Oneiroi.Brain.Tools.SurfaceKind do
  @moduledoc "An opener's surface identifier, carried beside mode and billing purpose (brain#193)."

  require Logger

  @kinds ~w(chat checkin letters household rounds free_time work_run housekeeping triage succession oracle runner unclassified)a
  @by_name Map.new(@kinds, &{Atom.to_string(&1), &1})

  def normalize(value) when value in @kinds, do: value
  def normalize(value) when is_binary(value), do: Map.get(@by_name, value, :unclassified)
  def normalize(_value), do: :unclassified

  def opened(opts, path) do
    kind = normalize(Keyword.get(opts, :surface_kind))

    if kind == :unclassified do
      Logger.warning("brain: unclassified tool surface at #{path}", component: "brain")
    end

    kind
  end

  @doc "Build the turn's surface state from its explicit opening choices."
  def state(kind, additions \\ []), do: %{kind: kind, additions: additions, opened_at: nil}

  def kind_of(%{surface: %{kind: kind}}), do: normalize(kind)
  def kind_of(turn), do: normalize(Map.get(turn, :surface_kind))

  def additions_of(%{surface: %{additions: additions}}), do: additions
  def additions_of(turn), do: Map.get(turn, :surface_additions, [])

  def opened_of(%{surface: surface}) when is_map(surface), do: Map.get(surface, :opened)
  def opened_of(turn), do: Map.get(turn, :tool_surface)

  def families_of(%{surface: surface}) when is_map(surface),
    do: Map.get(surface, :families, MapSet.new())

  def families_of(turn), do: Map.get(turn, :tool_families, MapSet.new())

  def opened_at(%{surface: %{opened_at: %DateTime{} = opened_at}}), do: opened_at
  def opened_at(turn), do: turn.started_at

  def consent_of(%{surface: surface}) when is_map(surface), do: Map.get(surface, :consent)
  def consent_of(turn), do: Map.get(turn, :surface_consent)

  def put_opened(%{surface: surface} = turn, opened) when is_map(surface),
    do: %{turn | surface: Map.put(surface, :opened, opened)}

  def put_opened(turn, opened), do: Map.put(turn, :tool_surface, opened)

  def put_consent(%{surface: surface} = turn, token),
    do: %{turn | surface: Map.put(surface, :consent, token)}

  def put_families(%{surface: surface} = turn, families) when is_map(surface),
    do: %{turn | surface: Map.put(surface, :families, families)}

  def put_families(turn, families), do: Map.put(turn, :tool_families, families)

  def add_family(turn, family), do: put_families(turn, MapSet.put(families_of(turn), family))

  @doc "The intended kind for an interactive message, from the authorized conversation and role."
  def interactive(resident_id, session_key) do
    kind = Oneiroi.Kumbukumbu.session_kind(resident_id, session_key)

    if kind == "main" and Oneiroi.Gaia.triage?(resident_id),
      do: :triage,
      else: conversation(kind)
  end

  # These are chat entry points. Only the dedicated triage conversation
  # changes their opening kind, irrespective of its ledger or wake history.
  def conversation("main"), do: :chat
  def conversation("triage"), do: :triage
  def conversation(_kind), do: :unclassified
end
