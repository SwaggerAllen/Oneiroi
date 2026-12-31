defmodule Oneiroi.Seshat.Library.EventPlace do
  @moduledoc """
  What a stated reference resolves to over an event's record as one
  reading reaches it (kumbukumbu/memory#16, #19): the platform's
  placement when an observation is written, and each other reader's
  check of that placement on the read, over the rows they reach that
  were written before it.
  """
  alias Oneiroi.Seshat.Library.EventTime, as: T
  alias Oneiroi.Seshat.Library.EventView

  @doc """
  The words resolved against an observation's source time in `zone`:
  `{:ok, entries, version}`, the entries in time order and the versions
  (or moves) their times derive from, or `:none`.
  """
  def resolve(event, zone, words, observed) when is_binary(words) do
    words = String.downcase(String.trim(words))
    resolve_span(event, zone, words, EventView.source_span(observed, zone))
  end

  def resolve(_event, _zone, _words, _observed), do: :none

  @doc "Each entry's slot, the one-off or an occurrence's own time: what a placement is compared by."
  def keys(entries), do: Enum.map(entries, & &1.key)

  # The words a placement resolves, against the source time, never the
  # recording time: today, tonight, tomorrow, yesterday, this, next or
  # last with a weekday, last time, next time, the last n, and a day. A
  # source time given as a day is that local day in the event's zone;
  # words it cannot settle alone (the last time, on a day the event also
  # fell) resolve to nothing (kumbukumbu/memory#16).
  defp resolve_span(_event, _zone, _words, nil), do: :none

  defp resolve_span(event, zone, words, {at, at}),
    do: resolve_words(words, event, zone, at, T.local_day(at, zone))

  defp resolve_span(event, zone, words, {first, next}) do
    day = T.local_day(first, zone)
    early = resolve_words(words, event, zone, first, day)
    if early == resolve_words(words, event, zone, next, day), do: early, else: :none
  end

  defp resolve_words(words, event, zone, _at, day)
       when words in ["today", "tonight", "this evening"],
       do: on_day(event, zone, day)

  defp resolve_words("tomorrow", event, zone, _at, day), do: on_day(event, zone, Date.add(day, 1))

  defp resolve_words("yesterday", event, zone, _at, day),
    do: on_day(event, zone, Date.add(day, -1))

  defp resolve_words(words, event, zone, at, _day) when words in ["last time", "the last one"],
    do: one(EventView.last_before(event, zone, at))

  defp resolve_words(words, event, zone, at, _day) when words in ["next time", "the next one"],
    do: one(EventView.next_from(event, zone, at))

  defp resolve_words(words, event, zone, at, day) do
    cond do
      match = Regex.run(~r/^(this|next|last) (mon|tue|wed|thu|fri|sat|sun)[a-z]*$/, words) ->
        weekday(event, zone, day, match)

      match = Regex.run(~r/^(?:the )?last (\d+|two|three|four|five|six)(?: times)?$/, words) ->
        last_n(event, zone, at, match)

      match?({:ok, _}, Date.from_iso8601(words)) ->
        on_day(event, zone, Date.from_iso8601!(words))

      true ->
        :none
    end
  end

  defp weekday(event, zone, day, [_, which, wd]) do
    target = Enum.find_index(T.weekdays(), &(&1 == wd)) + 1
    dow = Date.day_of_week(day)

    date =
      case which do
        "this" -> Date.add(day, target - dow)
        "next" -> Date.add(day, 7 - dow + target)
        "last" -> Date.add(day, -(rem(dow - target + 6, 7) + 1))
      end

    on_day(event, zone, date)
  end

  defp last_n(event, zone, at, [_, n]) do
    n =
      Map.get(%{"two" => 2, "three" => 3, "four" => 4, "five" => 5, "six" => 6}, n) ||
        String.to_integer(n)

    found =
      event
      |> EventView.within(zone, DateTime.add(at, -400, :day), at, uncancelled: true)
      |> Enum.filter(&(DateTime.compare(&1.interval.from, at) == :lt))
      |> Enum.take(-n)

    if length(found) == n, do: {:ok, found, versions(found)}, else: :none
  end

  defp on_day(event, zone, day) do
    {a, b} = T.day_span(day, zone)

    case EventView.within(event, zone, a, b) do
      [one] -> {:ok, [one], versions([one])}
      _ -> :none
    end
  end

  defp one(nil), do: :none
  defp one(entry), do: {:ok, [entry], versions([entry])}

  defp versions(entries), do: entries |> Enum.map(& &1.source) |> Enum.uniq() |> Enum.join(", ")
end
