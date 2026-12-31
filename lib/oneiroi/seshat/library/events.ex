defmodule Oneiroi.Seshat.Library.Events do
  @moduledoc """
  Her events as the reads that reach them (kumbukumbu/memory#17 to #20,
  #23): recall by time and by a linked noun, an occurrence read
  directly, the come-round notice, and what the memory door needs to
  know about an occurrence or a placement it holds (its derivation, and
  whether what was filed has been overtaken, seshat/memory_reports#5,
  #6). Reads only: nothing here writes, mints, wakes or schedules.
  """
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Seshat.Library.EventRecall
  alias Oneiroi.Seshat.Library.EventView
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.Seshat.Library.NounView

  @doc "Her zone, the one her schedule uses: today and every reader's projection count from it."
  def home(id), do: AgathosDaimon.local_zone(id)

  @doc "How many days ahead the notice names a one-off (kumbukumbu/memory#20)."
  def notice_days, do: Config.fetch!(:kumbukumbu, :event_notice_days)

  @doc """
  The notice's lines for a reader of her book (kumbukumbu/memory#20):
  hers whole in an ordinary turn, an audience's for a composition made
  for it on purpose.
  """
  def notice(id, reader, room \\ :outside) do
    # Her event nouns alone, by their recorded entries, never the book
    # whole (the turn's bounded reads); the whole book only before her
    # import lands, as every read of it then is.
    docs =
      case NounBook.event_nouns(id) do
        [] -> []
        :unrecorded -> elem(NounBook.read(id, reader, room), 0)
        nouns -> elem(NounBook.read_named(id, reader, room, nouns), 0)
      end

    if EventRecall.events(docs) == [],
      do: [],
      else: EventRecall.notice(docs, home(id), Clock.now(), notice_days())
  end

  @doc """
  Where an occurrence's time comes from now (seshat/memory_reports#5):
  the row it derives from, its local start and the zone, or nil when it
  is not one of hers.
  """
  def derivation(id, noun, occurrence) do
    {docs, _} = NounBook.read(id, :resident, :outside)

    with %{event: event} <- NounView.find(docs, noun),
         %{} = occ <- EventView.occurrence(event, occurrence) do
      zone = event.zone || home(id)
      d = EventView.derive(event, occ, zone)

      %{
        "source" => d.source,
        "start" => d.start && NaiveDateTime.to_iso8601(d.start),
        "zone" => zone,
        "corrected" => corrected?(event, d.source)
      }
    else
      _ -> nil
    end
  end

  # Whether what the occurrence derives from has been corrected since: a
  # version or a one-off time superseded (seshat/memory_reports#6).
  defp corrected?(event, source) do
    Enum.any?(event.versions ++ event.times, &(&1.id == source and &1.superseded_by != nil))
  end

  @doc "Whether her own act has settled a placement since it was made: confirmed, reattached or detached (seshat/memory_reports#6)."
  def settled?(id, noun, placement) do
    {docs, _} = NounBook.read(id, :resident, :outside)

    case NounView.find(docs, noun) do
      %{history: rows} ->
        place = Enum.find(rows, &(&1["id"] == placement))

        place != nil and
          rows
          |> Enum.drop_while(&(&1["id"] != placement))
          |> Enum.any?(fn r ->
            (r["op"] == "attach" and r["part"] == place["part"]) or
              (r["op"] == "confirm_placement" and r["part"] == placement)
          end)

      nil ->
        false
    end
  end
end
