defmodule Oneiroi.Brain.SurfaceKind do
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
      Logger.warning("brain: unclassified tool surface", surface_opener: path)
    end

    kind
  end

  # These are chat entry points. Only the dedicated triage conversation
  # changes their opening kind, irrespective of its ledger or wake history.
  def conversation("main"), do: :chat
  def conversation("triage"), do: :triage
  def conversation(_kind), do: :unclassified
end
