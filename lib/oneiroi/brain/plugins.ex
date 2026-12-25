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
      Oneiroi.Brain.Error,
      Oneiroi.Brain.Toolkit,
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

  use Oneiroi.Subsystem, system: :brain, slug: :plugins

  # What this subsystem declares to the system's registries (apsu#93),
  # gathered by Oneiroi.Brain's own callbacks.

  @doc false
  def config,
    do: [
      {:resident_private_memory_enabled, "BRAIN_RESIDENT_PRIVATE_MEMORY_ENABLED",
       cast: &on_off/1,
       default: "off",
       usage: "disabled agreement gate for protected local recall"},
      {:resident_private_memory_lines, "BRAIN_RESIDENT_PRIVATE_MEMORY_LINES",
       cast: :integer,
       tag: :bound,
       default: "2",
       usage: "maximum protected lines inside the context ceiling"},
      {:resident_private_memory_tokens, "BRAIN_RESIDENT_PRIVATE_MEMORY_TOKENS",
       cast: :integer,
       tag: :bound,
       default: "300",
       usage: "maximum estimated tokens inside remaining context"},
      {:timeline_lines, "BRAIN_TIMELINE_LINES",
       cast: :integer,
       default: "12",
       tag: :bound,
       usage:
         "how many lines each layer of the timeline shows (brain#67): today's journal rows, the last 30 days' weighed moments, and her life so far past her pins, which always show; the newest kept, a guess"},
      {:plugin_catalog, "BRAIN_PLUGIN_CATALOG",
       default: "",
       usage:
         "the folder of the installable plugins' catalog (brain#68), each a folder with plugin.json and files/; empty, the release's priv/plugins"}
    ]

  @doc false
  def errors,
    do: [
      {:brain_no_such_plugin, "no plugin in the catalog has that key",
       remedy: "plugin_list names every plugin and its key"}
    ]

  @doc false
  def oban_queues,
    do: [
      # The record chunks (kumbukumbu#246), one resident's bounded pass at a time.
      {:brain_record_chunks,
       concurrency: 1, cron: [{"*/10 * * * *", Oneiroi.Brain.Plugins.RecordChunkWorker}]}
    ]

  @doc false
  def tool_families,
    do: [
      {Oneiroi.Brain.Plugins.Plugins, 13},
      {Oneiroi.Brain.Plugins.Contract, 14}
    ]

  defp on_off("on"), do: {:ok, true}
  defp on_off("off"), do: {:ok, false}
  # oneiroi:allow error_site: a config cast's contract is Oneiroi.Config's {:error, message}
  defp on_off(other), do: {:error, "is #{inspect(other)}, expected on or off"}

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
