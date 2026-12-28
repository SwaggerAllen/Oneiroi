defmodule Oneiroi.Brain.Plugins do
  @moduledoc """
  The plugins a turn's context is assembled from (brain#68;
  `systems/brain/plugins.md`): their layout, their sections, the
  installable catalog and its consent. This module is the subsystem's
  facade; the layout is `Oneiroi.Brain.Plugins.Layout`.
  """
  use Boundary,
    deps: [
      Oneiroi.Brain.Error,
      Oneiroi.Brain.Toolkit,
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
      # oneiroi:allow unwrapped_export a legacy Oban shim (lib/oneiroi/brain/legacy_workers.ex) runs it under its old name until the release after PR #436
      RecordChunkWorker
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
      # The record chunks (kumbukumbu/retrieval#4), one resident's bounded pass at a time.
      {:brain_record_chunks,
       concurrency: 1, cron: [{"*/10 * * * *", Oneiroi.Brain.Plugins.RecordChunkWorker}]}
    ]

  @doc false
  def tool_families,
    do: [
      {Oneiroi.Brain.Plugins.Plugins, 13},
      {Oneiroi.Brain.Plugins.Contract, 14},
      {Oneiroi.Brain.Plugins.SplatTool, 28}
    ]

  defp on_off("on"), do: {:ok, true}
  defp on_off("off"), do: {:ok, false}
  # oneiroi:allow error_site: a config cast's contract is Oneiroi.Config's {:error, message}
  defp on_off(other), do: {:error, "is #{inspect(other)}, expected on or off"}

  alias Oneiroi.Brain.Plugins.Index
  alias Oneiroi.Brain.Plugins.Layout
  alias Oneiroi.Brain.Plugins.Pieces
  alias Oneiroi.Brain.Plugins.Plugin
  alias Oneiroi.Brain.Plugins.PluginConsent
  alias Oneiroi.Brain.Plugins.Recall
  alias Oneiroi.Brain.Plugins.Timeline

  @doc "See `Oneiroi.Brain.Plugins.PluginConsent.list/1`."
  defexport(plugins(resident_id), do: PluginConsent.list(resident_id))

  @doc "See `Oneiroi.Brain.Plugins.PluginConsent.list/2`."
  defexport(plugins(resident_id, opts), do: PluginConsent.list(resident_id, opts))

  @doc "Proposes a change to a plugin in the catalog; the other party is told. The proposal's number."
  defexport(propose_plugin(resident_id, key, change, note, actor),
    do: PluginConsent.propose(resident_id, key, change, note, actor)
  )

  @doc "The other party answers a proposal; the proposer is told. An agreed install or removal of an installable plugin writes or removes its files."
  defexport(answer_plugin(resident_id, number, agree, note, actor),
    do: PluginConsent.answer(resident_id, number, agree, note, actor)
  )

  @doc "Switches an installable plugin off at once (position #68); the other party is told."
  defexport(switch_plugin_off(resident_id, key, note, actor),
    do: PluginConsent.switch_off(resident_id, key, note, actor)
  )

  @doc "See `Oneiroi.Brain.Plugins.Layout.active/2`."
  defexport(active(plugins, turn), do: Layout.active(plugins, turn))

  @doc "See `Oneiroi.Brain.Plugins.Layout.prefix/0`."
  defexport(prefix(), do: Layout.prefix())

  @doc "See `Oneiroi.Brain.Plugins.Layout.layout/0`."
  defexport(layout(), do: Layout.layout())

  @doc "A plugin's sections for the turn."
  defexport(sections(arg1, turn, ctx), do: Layout.sections(arg1, turn, ctx))

  @doc "The near-misses as injection rows: considered, never injected."
  defexport(near_misses(index, slug), do: Index.near_misses(index, slug))

  @doc "See `Oneiroi.Brain.Plugins.Plugin.tokens/1`."
  defexport(tokens(text), span: false, do: Plugin.tokens(text))

  @doc "See `Oneiroi.Brain.Plugins.Plugin.fit/1`."
  defexport(fit(reason), span: false, do: Plugin.fit(reason))

  @doc "A section of the context: its system message and its injection row; nothing when the text is empty."
  defexport(section(label, text, reason), span: false, do: Plugin.section(label, text, reason))

  @doc "A section of the context: its system message and its injection row; nothing when the text is empty."
  defexport(section(label, text, reason, extra),
    span: false,
    do: Plugin.section(label, text, reason, extra)
  )

  @doc "See `Oneiroi.Brain.Plugins.Plugin.trial_reads/1`."
  defexport(trial_reads(turn), span: false, do: Plugin.trial_reads(turn))

  @doc "See `Oneiroi.Brain.Plugins.Timeline.sections/2`."
  defexport(timeline_sections(turn, ctx), do: Timeline.sections(turn, ctx))

  @doc "See `Oneiroi.Brain.Plugins.Recall.assemble/5`."
  defexport(recall(turn, slug, text, arg1, carried),
    do: Recall.assemble(turn, slug, text, arg1, carried)
  )

  @doc "See `Oneiroi.Brain.Plugins.Recall.no_anchors/4`."
  defexport(no_anchors(turn, slug, carried, reason),
    do: Recall.no_anchors(turn, slug, carried, reason)
  )

  @doc "A section with its pieces, so the turn's ledger and its audience read them (kumbukumbu/domains#12)."
  defexport(put_pieces(arg1, pieces), span: false, do: Pieces.put(arg1, pieces))

  @doc "Pieces of bookmark lines: `[{number, text}]`, each labelled by its bookmark's anchor turn."
  defexport(piece_bookmarks(resident_id, arg2),
    span: false,
    do: Pieces.bookmarks(resident_id, arg2)
  )

  @doc "A section's bookmark lines, those that open `#<number> `: `[{number, line}]`."
  defexport(numbered_lines(text), span: false, do: Pieces.numbered_lines(text))
end
