defmodule Oneiroi.Brain.Plugins do
  @moduledoc """
  The plugins a turn's context is assembled from (brain#68), in the
  order the context gives them. The first-party plugins are every
  memory slot the platform had before plugins, carried over whole; the
  two sealed sections that sit among them, where this conversation is
  and a compaction summary, are named in the layout as `:where` and
  `:summary` and stay the turn's own.
  """
  use Boundary,
    deps: [
      Oneiroi.Brain,
      Oneiroi.Brain.Bookmarks,
      Oneiroi.Brain.Library,
      Oneiroi.Brain.Tools,
      Oneiroi.AgathosDaimon,
      Oneiroi.Ethos,
      Oneiroi.Eunomia,
      Oneiroi.Glitnir,
      Oneiroi.HuginnMuninn,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.Seshat,
      Oneiroi.Sunna
    ],
    exports: [
      Index,
      Pieces,
      Pins,
      Plugin,
      PluginConsent,
      Recall,
      RecordChunkWorker,
      Timeline
    ]

  alias Oneiroi.Brain.Plugins
  alias Oneiroi.Brain.Plugins.PluginCatalog

  @doc "The plugins of the stable prefix, after the identity files and the contract."
  @spec prefix() :: [module()]
  def prefix, do: [Plugins.Pins]

  @doc "The turn's slots in order, the sealed sections among them by name."
  @spec layout() :: [module() | :where | :summary]
  def layout do
    [
      Plugins.State,
      Plugins.Budget,
      Plugins.Timeline,
      :where,
      Plugins.FreeTimePlan,
      Plugins.Goals,
      Plugins.Letters,
      Plugins.Index,
      Plugins.Exploration,
      Plugins.Character,
      Plugins.Promised,
      Plugins.SelfConversation,
      Plugins.Movement,
      Plugins.Madeleine,
      Plugins.Dates,
      Plugins.Figures,
      Plugins.Journal,
      Plugins.Honcho
    ] ++ installable() ++ [:summary]
  end

  @doc "The installable plugins of the catalog, each as `{Plugins.Files, key}`, by key."
  @spec installable() :: [{module(), String.t()}]
  def installable, do: Enum.map(PluginCatalog.all(), &{Plugins.Files, &1.key})

  @doc "A plugin's manifest: a first-party module's, or an installable's by its key."
  @spec manifest(module() | {module(), String.t()}) :: map()
  def manifest({module, key}), do: module.manifest(key)
  def manifest(module), do: module.manifest()

  @doc "A plugin's sections for the turn."
  @spec sections(module() | {module(), String.t()}, map(), map()) :: [map()]
  def sections({module, key}, turn, ctx), do: module.sections(turn, ctx, key)
  def sections(module, turn, ctx), do: module.sections(turn, ctx)

  @doc "Every first-party plugin, prefix first."
  @spec first_party() :: [module()]
  def first_party, do: prefix() ++ (layout() -- ([:where, :summary] ++ installable()))

  @doc """
  The catalog (agathos-daimon#37): every plugin a resident may hold,
  each manifest with its tier. Today the first-party slots alone;
  installable plugins join it with their sources.
  """
  @spec catalog() :: [map()]
  def catalog do
    Enum.map(first_party(), &Map.put(&1.manifest(), :tier, "first_party")) ++
      Enum.map(PluginCatalog.all(), &Map.drop(&1, [:files]))
  end

  @doc "The catalog's entry for a key, or nil."
  @spec entry(String.t()) :: map() | nil
  def entry(key), do: Enum.find(catalog(), &(&1.key == key))

  # The memory slots that existed before plugins (brain#68), recorded as
  # carried over the first time a resident's plugins are read. Fixed: a
  # slot added after it is not carried over, and waits for both parties.
  @quiet_until_agreed ~w(budget letters)

  @carried ~w(pins state budget timeline free_time_plan goals_between letters index exploration character promised self-conversation movement madeleine dates figures journal honcho)

  @doc "The keys carried over from before plugins."
  @spec carried() :: [String.t()]
  def carried, do: @carried

  @doc """
  Which of `plugins` the turn's resident has installed and on, in their
  order; the sealed sections always. A trial or a preview reads the
  state and records nothing, the carry-over included.
  """
  @spec active([module() | atom()], map()) :: [module() | atom()]
  def active(plugins, turn) do
    read_only? = Map.get(turn, :mode) in [:trial, :preview]

    on =
      if read_only?,
        do: MapSet.new(Oneiroi.AgathosDaimon.plugins_on_read(turn.resident_id, @carried)),
        else: MapSet.new(Oneiroi.AgathosDaimon.plugins_on(turn.resident_id, @carried))

    # Nothing interjects while a formed resident awaits their first
    # agreement (agathos-daimon#46): the platform's budget and the house's
    # letters wait; their own memory rides as ever.
    quiet = if Map.get(turn, :guarded?, false), do: @quiet_until_agreed, else: []

    Enum.filter(plugins, fn
      sealed when sealed in [:where, :summary] -> true
      plugin -> MapSet.member?(on, manifest(plugin).key) and manifest(plugin).key not in quiet
    end)
  end
end
