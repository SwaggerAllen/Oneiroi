defmodule Oneiroi.Seshat.Library.EventRecall do
  @moduledoc """
  Recalling events (kumbukumbu/memory#17, #18, #20): by time, by a
  linked noun, one occurrence directly, and the come-round notice, each
  read from the documents a reading reaches and counted on the read,
  never written. An occurrence is shown in the reader's zone with the
  event's own local time beside it when the zones differ; a past
  occurrence reads as due, never as happened (kumbukumbu/memory#15).
  """
  alias Oneiroi.Seshat.Library.EventTime, as: T
  alias Oneiroi.Seshat.Library.EventView

  # The page's words for a version ended at or before its own start.
  @never_in_force "never in force: ended before it took force"

  @doc "The event documents among `docs`."
  def events(docs), do: Enum.filter(docs, &(&1.kind == "event" and Map.has_key?(&1, :event)))

  @doc """
  The occurrences of every event whose time meets `[a, b)`, each once
  (kumbukumbu/memory#17); retired events only for a span before their
  retirement (kumbukumbu/memory#18). Each entry is
  `%{doc, occurrence, line, why}`, `why` naming the time it matched.
  """
  def by_time(docs, home, a, b, opts \\ []) do
    by_day = Keyword.get(opts, :by_day, false)

    for doc <- events(docs),
        zone = doc.event.zone || home,
        o <- EventView.within(doc.event, zone, a, b) do
      %{
        doc: doc,
        occurrence: o,
        line: line(doc, o, zone, home, if(by_day, do: {a, b})),
        why: %{origin: "time", target: target(doc, o), path: []}
      }
    end
    |> Enum.sort_by(&DateTime.to_unix(&1.occurrence.interval.from))
  end

  @doc """
  An event's page as the reader's view reaches it (screen:next-records):
  its form, each pattern version or time in plain words with its
  validity, and each occurrence read as a direct read reads it
  (kumbukumbu/memory#14 to #19). Any other document is as it was.
  """
  def page(%{event: event} = doc, home) do
    versions =
      for v <- event.versions,
          do:
            v
            |> Map.take([
              :id,
              :words,
              :from,
              :to,
              :superseded_by,
              :in_force,
              :proposed,
              :inference
            ])
            |> Map.put(:never_in_force, never_in_force?(v))

    times =
      for t <- event.times, do: Map.take(t, [:id, :words, :superseded_by, :proposed, :inference])

    zone = event.zone || home

    # In time order, an occurrence whose time is not known last.
    occurrences =
      event.occurrences
      |> Enum.sort_by(&page_order(event, &1, zone))
      |> Enum.map(&occurrence(doc, &1.id, home))
      |> Enum.reject(&is_nil/1)

    Map.put(doc, :event_page, %{
      form: event.form,
      zone: event.zone || home,
      quiet: event.quiet,
      versions: versions,
      times: times,
      occurrences: occurrences
    })
  end

  def page(doc, _home), do: doc

  # A version ended at or before its own start never took force: the page
  # says so rather than a range running backwards (kumbukumbu/memory#13).
  defp never_in_force?(%{from: from, to: to}) when is_binary(from) and is_binary(to) do
    case {T.bound(from), T.bound(to)} do
      {%NaiveDateTime{} = a, %NaiveDateTime{} = b} -> NaiveDateTime.compare(b, a) != :gt
      _ -> false
    end
  end

  defp never_in_force?(_), do: false

  defp page_order(event, occ, zone) do
    case EventView.derive(event, occ, zone).interval do
      %{from: from} -> {0, DateTime.to_unix(from)}
      _ -> {1, occ.order}
    end
  end

  @doc "The events citing a noun (kumbukumbu/memory#17), retired ones only when asked for (kumbukumbu/memory#18)."
  def by_linked(docs, noun, retired? \\ false) do
    for doc <- events(docs),
        retired? or not doc.retired,
        Enum.any?(doc.history, &(noun in (&1["links"] || []))),
        do: doc
  end

  @doc """
  What a recall shows of an event: what it is, when it falls, its next
  and last occurrences (kumbukumbu/memory#17), and her witness's dates it
  cites, each as his with its countdown from his row, apart from the
  event's own (kumbukumbu/memory#21). ¤dates¤ are his rows with their
  countdowns, as the schedule counts them on this read.
  """
  def summary(doc, home, now, dates \\ []) do
    e = doc.event
    zone = e.zone || home

    {next, cancelled} = EventView.next_from(e, zone, now, cancelled: true)
    last = EventView.last_before(e, zone, now)

    linked = linked_dates(doc, dates)

    [
      "[#{doc.noun}] #{doc.name} (event#{if doc.retired, do: ", retired", else: ""}): #{when_text(e)}.",
      next && "Next: " <> shown(next, zone, home) <> passed(cancelled, zone, home) <> ".",
      if(is_nil(next) and cancelled != [],
        do: "Next: none due" <> passed(cancelled, zone, home) <> "."
      ),
      last && "Last: " <> shown(last, zone, home) <> ", due."
    ]
    |> Kernel.++(linked)
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  # A cancelled occurrence before the next one is named, marked cancelled,
  # never shown as next (kumbukumbu/memory#14).
  defp passed([], _zone, _home), do: ""

  defp passed(cancelled, zone, home),
    do: " (before it, " <> Enum.map_join(cancelled, ", ", &shown(&1, zone, home)) <> " cancelled)"

  # A version never in force is left out rather than read as a range
  # running backwards; when nothing else is in force, it is named as the
  # page names it (kumbukumbu/memory#13).
  defp when_text(%{form: "recurring"} = e) do
    in_force = Enum.filter(e.versions, & &1.in_force)

    case Enum.reject(in_force, &never_in_force?/1) do
      [] -> Enum.map_join(in_force, "; ", &"#{&1.words} (#{@never_in_force})")
      took -> Enum.map_join(took, "; ", &"#{&1.words} (from #{&1.from}#{until(&1.to)})")
    end
  end

  defp when_text(%{form: "one_off"} = e) do
    case EventView.current_time(e) do
      nil -> "time not known"
      t -> t.words
    end
  end

  defp when_text(%{form: "irregular"}), do: "irregular: only the occurrences recorded"
  defp when_text(%{form: nil}), do: "no time recorded"

  defp linked_dates(doc, dates) do
    for o <- doc.observations,
        "date/" <> n <- o["dates"] || [],
        d <- dates,
        to_string(d.number) == n,
        uniq: true,
        do: "His date, #{d.title}: in #{d.days_to} day(s), counted from his row."
  end

  defp until(nil), do: ""
  defp until(to), do: " until #{to}"

  @doc """
  One occurrence read directly: its time in the reader's zone (and the
  event's own beside it), its status, and what is known about it in
  before, during and after order (kumbukumbu/memory#14, #16).
  """
  def occurrence(doc, id, home) do
    e = doc.event
    zone = e.zone || home

    case EventView.occurrence(e, id) do
      nil ->
        nil

      occ ->
        d = EventView.derive(e, occ, zone)
        held = id in e.held

        %{
          citation: occ.citation,
          event: doc.noun,
          name: doc.name,
          time:
            if(d.interval, do: shown_interval(d.interval, zone, home), else: "time not known"),
          due: if(held, do: "under report", else: status_words(d)),
          moved_from: Map.get(d, :moved_from) && shown_interval(d.moved_from, zone, home),
          not_generated_since: not d.generated,
          remap_proposed: Enum.find(e.proposals, &(&1.kind == "remap" and &1.occurrence == id)),
          joined: occ.joined,
          retired: doc.retired,
          observations:
            for(
              x <- EventView.observations_of(e, doc.observations, id, d.interval, zone),
              do: %{
                id: x.observation["id"],
                text: x.observation["text"],
                position: x.position,
                how: x.how,
                placement: x.placement,
                set: x.set
              }
            )
        }
    end
  end

  # Every fact on it said together (kumbukumbu/memory#14): a cancellation
  # after a move, and a moved occurrence its slot no longer generates.
  defp status_words(%{generated: false, status: nil}),
    do: "due under an earlier pattern, not generated since"

  defp status_words(%{generated: false} = d),
    do: status_word(d) <> "; under an earlier pattern, not generated since"

  defp status_words(d), do: status_word(d)

  defp status_word(%{status: "cancelled", moved: true}), do: "cancelled, after being moved"
  defp status_word(%{status: "cancelled"}), do: "cancelled"
  defp status_word(%{status: "moved"}), do: "due, moved"
  defp status_word(%{status: "postponed", interval: nil}), do: "postponed, new time not known"
  defp status_word(%{status: "postponed"}), do: "due, postponed"
  defp status_word(_), do: "due"

  @doc """
  The come-round notice (kumbukumbu/memory#20): today's occurrences and
  the one-offs starting within `days`, today being her own zone's day;
  a recurring one links its last earlier occurrence that is not
  cancelled and what was said after it. Nothing from a retired or
  quieted event, a cancelled occurrence or one a report holds out.
  """
  def notice(docs, home, now, days) do
    today = T.local_day(now, home)
    {a, b} = T.day_span(today, home)
    {_, horizon} = T.day_span(Date.add(today, days), home)

    for doc <- events(docs), not doc.retired, not doc.event.quiet do
      zone = doc.event.zone || home
      todays = EventView.within(doc.event, zone, a, b, uncancelled: true)

      soon =
        if doc.event.form == "one_off",
          do:
            doc.event
            |> EventView.within(zone, b, horizon, uncancelled: true)
            |> Enum.filter(&(DateTime.compare(&1.interval.from, b) != :lt)),
          else: []

      Enum.map(todays, &today_line(doc, &1, zone, home)) ++
        Enum.map(soon, &soon_line(doc, &1, zone, home, today))
    end
    |> List.flatten()
  end

  # An approximate time possibly falls within today, never certainly
  # (kumbukumbu/memory#17).
  defp today_line(doc, o, zone, home) do
    head =
      if o.approximate,
        do:
          "#{doc.name} [#{doc.noun}] possibly within today, approximately: #{shown(o, zone, home)}.",
        else: "#{doc.name} [#{doc.noun}] falls today: #{shown(o, zone, home)}."

    case doc.event.form do
      "recurring" -> head <> last_time(doc, o, zone, home)
      _ -> head
    end
  end

  defp soon_line(doc, o, zone, home, today) do
    first = T.local_day(o.interval.from, home)
    n = Date.diff(first, today)
    approx = if o.approximate, do: " at the earliest", else: ""
    "#{doc.name} [#{doc.noun}] starts in #{n} day(s)#{approx}: #{shown(o, zone, home)}."
  end

  defp last_time(doc, o, zone, home) do
    case EventView.last_before(doc.event, zone, o.interval.from) do
      nil ->
        ""

      last ->
        said = said_after(doc, last, zone)

        " Last time, #{shown(last, zone, home)}" <>
          if(said == [], do: ".", else: ": " <> Enum.join(said, "; ") <> ".")
    end
  end

  defp said_after(_doc, %{occurrence: nil}, _zone), do: []

  defp said_after(doc, last, zone) do
    for x <-
          EventView.observations_of(
            doc.event,
            doc.observations,
            last.occurrence,
            last.interval,
            zone
          ),
        x.position == "after",
        do: "#{x.observation["text"]} (#{x.observation["id"]})"
  end

  @doc "An occurrence's line in a by-time recall."
  def line(doc, o, zone, home, span \\ nil) do
    cite = if o.occurrence, do: " (#{doc.noun}##{o.occurrence}#{joined(doc, o)})", else: ""
    approx = if o.approximate, do: ", approximately: possibly within", else: ""
    retired = if doc.retired, do: ", retired", else: ""

    "[#{doc.noun}] #{doc.name}: #{shown(o, zone, home)}#{cite}, #{status_words(o)}#{approx}#{retired}#{continuing(o, home, span)}."
  end

  # A joined pair is listed once, naming both halves (kumbukumbu/memory#14).
  defp joined(doc, o) do
    with %{joined: %{with: other}} <- EventView.occurrence(doc.event, o.occurrence),
         %{citation: citation} <- EventView.occurrence(doc.event, other) do
      ", joined with " <> citation
    else
      _ -> ""
    end
  end

  defp continuing(_o, _home, nil), do: ""

  defp continuing(%{interval: %{from: s, to: e}}, home, {a, _b}) do
    first = T.local_day(s, home)
    last = T.local_day(DateTime.add(e, -1, :second), home)
    total = Date.diff(last, first) + 1

    if total > 1,
      do: ", continuing (day #{Date.diff(T.local_day(a, home), first) + 1} of #{total})",
      else: ""
  end

  defp target(doc, %{occurrence: nil}), do: doc.noun
  defp target(doc, %{occurrence: id}), do: doc.noun <> "#" <> id

  @doc "An occurrence's time in the reader's zone, the event's own beside it when they differ."
  def shown(%{interval: interval, approximate: true}, zone, home),
    do: "sometime " <> shown_interval(interval, zone, home)

  def shown(%{interval: interval}, zone, home), do: shown_interval(interval, zone, home)

  defp shown_interval(%{day: true, from: s, to: e}, zone, _home) do
    first = T.local_day(s, zone)
    last = T.local_day(DateTime.add(e, -1, :second), zone)

    if first == last,
      do: T.shown_day(first),
      else: "#{T.shown_day(first)} to #{T.shown_day(last)}"
  end

  defp shown_interval(%{approximate: true, from: s, to: e}, zone, _home),
    do:
      "#{T.shown_day(T.local_day(s, zone))} to #{T.shown_day(T.local_day(DateTime.add(e, -1, :second), zone))}"

  defp shown_interval(%{from: s, to: e}, zone, home) do
    here = T.shown(s, home)
    here = if DateTime.compare(s, e) == :eq, do: here, else: here <> " to " <> T.shown(e, home)

    if zone == home,
      do: here,
      else: here <> " here, " <> T.shown(s, zone) <> " at the event (#{zone})"
  end
end
