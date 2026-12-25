defmodule Oneiroi.Brain.Tools.SurfaceTools do
  @moduledoc "Her surface controls (brain#195–#196)."

  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Toolkit

  alias Oneiroi.Brain.Tools.Surface

  def specs do
    families = %{type: "array", items: %{type: "string"}}
    name = %{type: "string"}
    proposal = %{type: "integer", minimum: 1}
    boolean = %{type: "boolean"}

    [
      spec(
        "read",
        "Read your saved surface, shipped fallbacks and change history.",
        %{},
        [],
        :read
      ),
      spec(
        "set_core",
        "Replace your core with whole families.",
        %{families: families},
        [:families],
        :write
      ),
      spec(
        "set_kind",
        "Set the expanded families for a kind, or clear your override. The unclassified fallback always expands your core.",
        %{kind: name, families: families, clear: boolean},
        [:kind],
        :write,
        constraints: [%{exactly_one: ~w(families clear)}]
      ),
      spec(
        "define",
        "Define a selection, or rename your existing selection by previous_name.",
        %{name: name, previous_name: name, families: families},
        [:name, :families],
        :write
      ),
      spec("remove", "Remove one of your selections.", %{name: name}, [:name], :write),
      spec("proposals", "Read selection proposals and their status.", %{}, [], :read),
      spec(
        "adopt",
        "Adopt a proposal with an optional name.",
        %{proposal: proposal, name: name},
        [:proposal],
        :write
      ),
      spec("decline", "Decline a proposal.", %{proposal: proposal}, [:proposal], :write),
      spec(
        "co_use",
        "Set your consent for aggregate co-use counts. Turning it off deletes the counts.",
        %{on: boolean},
        [:on],
        :write
      ),
      spec(
        "co_use_read",
        "Read aggregate rows from your own private free-time turn.",
        %{},
        [],
        :read
      )
    ]
  end

  def call("surface_" <> action, args, turn) do
    case Surface.execute(action, args, turn) do
      {:error, %Error{} = error} ->
        "Not done. " <> Keyword.get(error.details, :words, error.meaning)

      result ->
        Jason.encode!(result)
    end
  end

  def answered("surface_" <> action, args, turn) do
    {Jason.encode!(%{action: action, after: args, event: 1}), turn}
  end

  defp spec(name, description, params, required, kind, opts \\ []) do
    Toolkit.spec_new(
      "surface_" <> name,
      description,
      params,
      required,
      [kind: kind, needs_turn: kind == :write] ++ opts
    )
  end
end
