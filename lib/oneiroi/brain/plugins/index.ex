defmodule Oneiroi.Brain.Plugins.Index do
  @moduledoc """
  Default context's recall part: the splat's anchors, its reached room
  and its cut line (kumbukumbu/retrieval#11), or the reason there were
  no anchors. A first-party plugin (brain#68): code that entered by review,
  under the same manifest as every plugin.
  """
  @behaviour Oneiroi.Brain.Plugins.Plugin

  import Oneiroi.Brain.Plugins.Plugin, only: [section: 4]

  alias Oneiroi.Brain.Plugins.Pieces
  alias Oneiroi.Kumbukumbu

  @impl Oneiroi.Brain.Plugins.Plugin
  def manifest,
    do: %{
      key: "index",
      name: "The bookmark index",
      about: "your bookmarks, ranked against the turn's words",
      place: :turn,
      reads: ~w(bookmarks retrieval)
    }

  @impl Oneiroi.Brain.Plugins.Plugin
  def sections(%{mode: :preview} = turn, %{index: index, text: text}) do
    reason = preview_reason(Map.get(turn, :recall), length(Kumbukumbu.paragraphs_split(text)))

    sections(Map.delete(turn, :mode), %{index: index})
    |> Enum.map(fn section -> put_in(section.injection.reason, reason) end)
  end

  def sections(_turn, %{index: %{common: common} = index}) do
    semantic =
      if index.semantic,
        do: "with existing vectors",
        else: "direct only, semantic unavailable"

    reason =
      case index[:splat] do
        %{reason: why} when not is_nil(why) ->
          "The splat (kumbukumbu/retrieval#11): no anchors (#{why}), #{index.considered} considered, #{index.tokens} tokens"

        %{placed: placed} = splat ->
          "The splat (kumbukumbu/retrieval#11, #{semantic}): #{index.considered} considered, #{length(common) - placed} anchors, #{placed} reached, #{splat.cut} left out#{if splat.time_cut, do: ", cut short by time", else: ""}, #{index.tokens} tokens"

        nil ->
          "Common recall (#{semantic}): #{index.considered} considered, #{length(common)} returned, #{index.tokens} tokens"
      end

    "index"
    |> section(index.text, reason, %{
      retrieval_run: index[:retrieval_run],
      common: common,
      noun_holds: index[:noun_holds] || [],
      reports: index[:reports] || %{},
      source_refs: Enum.map(common, & &1.target),
      refs: index.included -- index.explored,
      seeds: index.seeds,
      traversal: index[:traversal]
    })
    |> Pieces.put(index.pieces)
  end

  def sections(turn, %{index: index}) do
    "index"
    |> section(
      index.text,
      index_reason(index),
      %{
        retrieval_run: index[:retrieval_run],
        tokens: index.tokens,
        text: index.text,
        # The ranked alone: the exploration's draws are its own slot.
        refs: index.included -- index.explored,
        seeds: index.seeds,
        # Each ranked line some connection brought, with the paths it came
        # along (kumbukumbu#159); a line it does not name came by
        # similarity.
        paths: index[:paths] || %{},
        reports: index[:reports] || %{},
        # Default context's run (kumbukumbu#154, brain#178): recorded on
        # the turn beside this injection, never on its row.
        traversal: index[:traversal]
      }
    )
    # Each line its own piece, by its bookmark's domain (kumbukumbu/domains#12).
    |> Pieces.put(Pieces.bookmarks(turn.resident_id, Pieces.numbered_lines(index.text)))
  end

  # The near-miss record (spec §5, P6): the bookmarks the index ranked
  # and did not inject, each with the reason it lost, as injection rows
  # that carry no message and no `refs`, so a near-miss never counts as
  # indexed. Max: "the near-misses are where a character quietly bends."
  defp index_reason(%{considered: nil} = index),
    do:
      "the bookmark index by recency, no vector this turn: #{length(index.included)} listed, #{index.left_out} left out" <>
        further(Map.get(index, :further, 0))

  defp index_reason(index),
    do:
      "the ranked index (kumbukumbu#46): #{index.considered} considered, #{length(index.included) - length(index.explored)} returned by rank, #{length(index.near_misses)} considered and not returned"

  # The left-out past its near-misses, counted and never listed
  # (kumbukumbu/retrieval#7).
  defp further(0), do: ""
  defp further(n), do: ", #{n} of them past the near-misses and only counted"

  @doc "The near-misses as injection rows: considered, never injected."
  def near_misses(%{common: common} = index, slug) do
    misses =
      for m <- index.near_misses,
          do: %{
            label: "near-miss",
            tokens: 0,
            reason: "Common recall: #{m.reason}",
            cites: [
              if(String.starts_with?(m.target, "house/"),
                do: m.target,
                else: "#{slug}:#{m.target}"
              )
            ],
            text: m.target
          }

    empty = if common == [], do: "No suitable candidate. ", else: ""

    mode =
      if index.semantic, do: "Existing semantic evidence", else: "Semantic evidence unavailable"

    [
      %{
        label: "near-miss",
        tokens: 0,
        reason: empty <> mode,
        scored: index.scored,
        cites: [],
        text: ""
      }
      | misses
    ]
  end

  def near_misses(index, slug) do
    Enum.map(index.near_misses, fn m ->
      %{
        label: "near-miss",
        # Not `refs`, which would mark it indexed; read for what the
        # memory agent considered (`Oneiroi.Brain.Toolkit.Uses`) and not recorded
        # on the row.
        considered: [m.number],
        tokens: 0,
        reason: "considered and not injected: bookmark ##{m.number}, #{m.reason}",
        cites: ["#{slug}:bookmark/#{m.number}"],
        text: m.line
      }
    end)
  end

  # What the preview says of the turn's recall text (kumbukumbu#249,
  # brain#41): whose words it is and how many paragraphs it queries.
  defp preview_reason(:none, _count),
    do:
      "Recall text: none, the opening is the platform's own wording; no anchors, nothing to compare (kumbukumbu/retrieval#11)"

  defp preview_reason(recall, count) do
    words =
      if is_binary(recall) or is_list(recall),
        do: "the opening's own part",
        else: "the opening's words, whole"

    unit = if count == 1, do: "paragraph", else: "paragraphs"

    "Recall text: #{words}; #{count} #{unit}, queried at the turn, where the splat runs (kumbukumbu/retrieval#11)"
  end
end
