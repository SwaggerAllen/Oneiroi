defmodule Oneiroi.Seshat.Library.EventTime do
  @moduledoc """
  When an event falls (kumbukumbu/memory#13, #17): a pattern's rule and
  a one-off's time as said, read into slots and intervals. Pure. A time
  is stored as said, a local day and time in the event's zone, and turned
  into an instant only on the read: a time a spring-forward day skips
  falls at the first valid minute after it, and a time a fall-back day
  repeats at its first occurrence.

  A rule, as stored (how a pattern is stored is the build's): `every`
  (day, week, month or year), with `interval` (every n weeks),
  `weekdays` (a week's days), `day` (a day of the month, or of the year
  with `month`), `last_day` (the month's last day), `nth` and `weekday`
  (the nth, or with -1 the last, weekday of a month), `times` (HH:MM,
  none for all day) and `minutes` (how long each lasts).

  A one-off's time, as stored: `at` (a local instant), `day`, `from` and
  `to` (a span, by days or instants, `to` inclusive for a day), or
  `approx` with `from` and `to` (days) and `as`, the precision said.
  """

  @weekdays ~w(mon tue wed thu fri sat sun)
  @names %{
    "mon" => "Monday",
    "tue" => "Tuesday",
    "wed" => "Wednesday",
    "thu" => "Thursday",
    "fri" => "Friday",
    "sat" => "Saturday",
    "sun" => "Sunday"
  }
  @months ~w(January February March April May June July August September October November December)
  @ordinals %{
    1 => "first",
    2 => "second",
    3 => "third",
    4 => "fourth",
    5 => "fifth",
    -1 => "last"
  }
  # How many days one read may walk: about ten years, so a span asked
  # for is bounded and a rule that falls nowhere ends.
  @walk 3700
  # A day's minutes, the unit an all-day pattern lasts in.
  @day 24 * 60

  # ---- checking what is said ----

  @doc "The rule, checked: `{:ok, rule}` with its keys as stored, or `{:invalid, why}`, `why` in words for the refusal."
  def rule(%{"every" => every} = r) when every in ~w(day week month year) do
    with {:ok, times} <- times(r["times"]),
         {:ok, minutes} <- minutes(r["minutes"]),
         :ok <- whole_days(times, minutes),
         {:ok, rest} <- shape(every, r) do
      {:ok,
       rest
       |> Map.merge(%{"every" => every, "times" => times})
       |> put_some("minutes", minutes)}
    end
  end

  def rule(_), do: {:invalid, "A pattern names every: day, week, month or year."}

  defp shape("day", _), do: {:ok, %{}}

  defp shape("week", r) do
    days = List.wrap(r["weekdays"])
    interval = r["interval"] || 1

    if days != [] and Enum.all?(days, &(&1 in @weekdays)) and is_integer(interval) and
         interval >= 1,
       do:
         {:ok, %{"weekdays" => Enum.sort_by(Enum.uniq(days), &index/1), "interval" => interval}},
       else:
         {:invalid, "A weekly pattern names weekdays (mon to sun) and an interval of 1 or more."}
  end

  defp shape("month", %{"last_day" => true}), do: {:ok, %{"last_day" => true}}

  defp shape("month", %{"nth" => n, "weekday" => w}) when n in [1, 2, 3, 4, 5, -1] do
    if w in @weekdays,
      do: {:ok, %{"nth" => n, "weekday" => w}},
      else: {:invalid, "Name the weekday as mon to sun."}
  end

  defp shape("month", %{"day" => d}) when is_integer(d) and d in 1..31, do: {:ok, %{"day" => d}}

  defp shape("month", _),
    do:
      {:invalid,
       "A monthly pattern names a day (1 to 31), last_day, or nth (1 to 5, or -1) and weekday."}

  defp shape("year", %{"month" => m, "day" => d})
       when is_integer(m) and m in 1..12 and is_integer(d) and d in 1..31 do
    if d <= max_day(m),
      do: {:ok, %{"month" => m, "day" => d}},
      else: {:invalid, "No year has that day."}
  end

  defp shape("year", _), do: {:invalid, "A yearly pattern names a month (1 to 12) and a day."}

  defp max_day(2), do: 29
  defp max_day(m) when m in [4, 6, 9, 11], do: 30
  defp max_day(_), do: 31

  defp times(nil), do: {:ok, []}

  defp times(list) when is_list(list) do
    if Enum.all?(list, &match?({:ok, _}, clock(&1))),
      do: {:ok, list |> Enum.map(&String.slice(&1, 0, 5)) |> Enum.uniq() |> Enum.sort()},
      else: {:invalid, "Give times of day as HH:MM."}
  end

  defp times(_), do: {:invalid, "Give times of day as a list of HH:MM."}

  defp minutes(nil), do: {:ok, nil}
  defp minutes(n) when is_integer(n) and n > 0, do: {:ok, n}
  defp minutes(_), do: {:invalid, "minutes is how long, a whole number above 0."}

  # An all-day pattern lasts whole local days (kumbukumbu/memory#13): a
  # length that is not a whole number of days is refused by name.
  defp whole_days([], m) when is_integer(m) and rem(m, @day) != 0,
    do:
      {:invalid,
       "An all-day pattern lasts whole days: give minutes as a multiple of 1440 (a day), or give times."}

  defp whole_days(_times, _minutes), do: :ok

  defp put_some(map, _key, nil), do: map
  defp put_some(map, key, value), do: Map.put(map, key, value)

  defp clock(text) when is_binary(text) do
    case Time.from_iso8601(if String.length(text) == 5, do: text <> ":00", else: text) do
      {:ok, t} -> {:ok, %{t | second: 0, microsecond: {0, 0}}}
      e -> e
    end
  end

  defp clock(_), do: :error

  @doc "A one-off's time, checked: `{:ok, when}` as stored, or `{:invalid, why}`, `why` in words for the refusal."
  def once(%{"approx" => %{"from" => from, "to" => to} = a}) do
    with {:ok, f} <- Date.from_iso8601(to_string(from)),
         {:ok, t} <- Date.from_iso8601(to_string(to)),
         true <- Date.compare(f, t) != :gt do
      {:ok,
       %{
         "approx" => %{
           "from" => Date.to_iso8601(f),
           "to" => Date.to_iso8601(t),
           "as" => a["as"] || "#{f} to #{t}"
         }
       }}
    else
      _ -> {:invalid, "An approximate time gives from and to as days, from first."}
    end
  end

  def once(%{"at" => at} = w) do
    with {:ok, n} <- local(at), {:ok, minutes} <- minutes(w["minutes"]) do
      {:ok, put_some(%{"at" => NaiveDateTime.to_iso8601(n)}, "minutes", minutes)}
    else
      _ -> {:invalid, "Give at as a local day and time, YYYY-MM-DDTHH:MM."}
    end
  end

  def once(%{"day" => day}) do
    case Date.from_iso8601(to_string(day)) do
      {:ok, d} -> {:ok, %{"day" => Date.to_iso8601(d)}}
      _ -> {:invalid, "Give day as YYYY-MM-DD."}
    end
  end

  def once(%{"from" => from, "to" => to}) do
    case {span_end(from), span_end(to)} do
      {{:ok, f}, {:ok, t}} when f.kind == t.kind ->
        if compare(f.value, t.value) != :gt,
          do: {:ok, %{"from" => f.text, "to" => t.text}},
          else: {:invalid, "A span runs from its start to its end."}

      _ ->
        {:invalid, "A span gives from and to, both days or both local instants."}
    end
  end

  def once(_), do: {:invalid, "Give the time as at, day, from and to, or approx."}

  defp span_end(text) do
    case Date.from_iso8601(to_string(text)) do
      {:ok, d} ->
        {:ok, %{kind: :day, value: d, text: Date.to_iso8601(d)}}

      _ ->
        case local(text) do
          {:ok, n} -> {:ok, %{kind: :at, value: n, text: NaiveDateTime.to_iso8601(n)}}
          e -> e
        end
    end
  end

  defp compare(%Date{} = a, %Date{} = b), do: Date.compare(a, b)
  defp compare(a, b), do: NaiveDateTime.compare(a, b)

  @doc "A local day and time as said, `YYYY-MM-DDTHH:MM` (seconds dropped)."
  def local(text) when is_binary(text) do
    text = if String.length(text) == 16, do: text <> ":00", else: text

    case NaiveDateTime.from_iso8601(text) do
      {:ok, n} -> {:ok, %{n | second: 0, microsecond: {0, 0}}}
      e -> e
    end
  end

  def local(_), do: :error

  @doc "A local bound as said: a day is its midnight; nil stays open."
  def bound(nil), do: nil

  def bound(text) do
    case Date.from_iso8601(to_string(text)) do
      {:ok, d} ->
        NaiveDateTime.new!(d, ~T[00:00:00])

      _ ->
        case local(text) do
          {:ok, n} -> n
          _ -> nil
        end
    end
  end

  # ---- plain words ----

  @doc "The rule said back in plain words, its edge cases included (kumbukumbu/memory#13)."
  def words(rule), do: String.trim(base_words(rule) <> ", " <> time_words(rule))

  defp base_words(%{"every" => "day"}), do: "Every day"

  defp base_words(%{"every" => "week", "weekdays" => days, "interval" => 1}),
    do: "Every " <> list(Enum.map(days, &@names[&1]))

  defp base_words(%{"every" => "week", "weekdays" => days, "interval" => n}),
    do: "Every #{n} weeks on " <> list(Enum.map(days, &@names[&1]))

  defp base_words(%{"every" => "month", "last_day" => true}),
    do: "On the last day of every month"

  defp base_words(%{"every" => "month", "nth" => n, "weekday" => w}),
    do: "On the #{@ordinals[n]} #{@names[w]} of every month" <> fifth(n)

  defp base_words(%{"every" => "month", "day" => d}) when d >= 29,
    do: "On the #{ordinal(d)} of every month, in months that have one" <> leap_month(d)

  defp base_words(%{"every" => "month", "day" => d}), do: "On the #{ordinal(d)} of every month"

  defp base_words(%{"every" => "year", "month" => 2, "day" => 29}),
    do: "Every year on 29 February, in leap years only"

  defp base_words(%{"every" => "year", "month" => m, "day" => d}),
    do: "Every year on #{d} #{Enum.at(@months, m - 1)}"

  defp fifth(5), do: ", in months that have one"
  defp fifth(_), do: ""

  defp leap_month(29), do: " (February only in a leap year)"
  defp leap_month(_), do: ""

  defp time_words(%{"times" => [], "minutes" => m}), do: "all day, for " <> days(div(m, @day))
  defp time_words(%{"times" => []}), do: "all day"
  defp time_words(%{"times" => times} = r), do: "at " <> list(times) <> lasting(r)

  defp lasting(%{"minutes" => m}), do: ", for #{m} minutes"
  defp lasting(_), do: ""

  defp days(1), do: "1 day"
  defp days(n), do: "#{n} days"

  @doc "A one-off's time said back as stored."
  def once_words(%{"approx" => a}),
    do: "sometime in #{a["as"]} (#{a["from"]} to #{a["to"]}), approximately"

  def once_words(%{"at" => at} = w), do: "at " <> clean(at) <> lasting(w)
  def once_words(%{"day" => d}), do: "on #{d}"
  def once_words(%{"from" => f, "to" => t}), do: "from #{clean(f)} to #{clean(t)}"
  def once_words(_), do: "time not known"

  defp clean(text),
    do: text |> String.replace("T", " ") |> String.replace(~r/(\d\d:\d\d):00$/, "\\1")

  defp list([one]), do: one
  defp list(items), do: Enum.join(Enum.drop(items, -1), ", ") <> " and " <> List.last(items)

  defp ordinal(d) when d in [11, 12, 13], do: "#{d}th"

  defp ordinal(d) do
    case rem(d, 10) do
      1 -> "#{d}st"
      2 -> "#{d}nd"
      3 -> "#{d}rd"
      _ -> "#{d}th"
    end
  end

  # ---- slots ----

  @doc "Whether the rule falls on a local day; `from` is the version's first day, which a weekly interval counts from."
  def falls?(%{"every" => "day"}, _date, _from), do: true

  def falls?(%{"every" => "week", "weekdays" => days, "interval" => n}, date, from) do
    weekday(date) in days and
      rem(div(Date.diff(monday(date), monday(from)), 7), n) == 0
  end

  def falls?(%{"every" => "month", "last_day" => true}, date, _),
    do: date.day == Date.days_in_month(date)

  def falls?(%{"every" => "month", "nth" => -1, "weekday" => w}, date, _),
    do: weekday(date) == w and date.day + 7 > Date.days_in_month(date)

  def falls?(%{"every" => "month", "nth" => n, "weekday" => w}, date, _),
    do: weekday(date) == w and div(date.day - 1, 7) + 1 == n

  def falls?(%{"every" => "month", "day" => d}, date, _), do: date.day == d

  def falls?(%{"every" => "year", "month" => m, "day" => d}, date, _),
    do: date.month == m and date.day == d

  @doc "The day's slots under a rule: each nominal local start."
  def starts(rule, date) do
    case rule["times"] do
      [] -> [NaiveDateTime.new!(date, ~T[00:00:00])]
      times -> for t <- times, {:ok, c} <- [clock(t)], do: NaiveDateTime.new!(date, c)
    end
  end

  @doc """
  The slots a version generates whose interval meets `[a, b)` (instants),
  each `%{start, interval}`: its nominal local start and its interval as
  instants in `zone`; `from` and `to` (local, `to` open) bound the
  validity.
  """
  def slots(rule, from, to, zone, a, b) do
    first =
      Enum.max([Date.add(local_day(a, zone), -back(rule)), NaiveDateTime.to_date(from)], Date)

    last = Date.add(local_day(b, zone), 1)
    last = if to, do: Enum.min([last, NaiveDateTime.to_date(to)], Date), else: last
    anchor = NaiveDateTime.to_date(from)

    if Date.compare(first, last) == :gt do
      []
    else
      first
      |> Date.range(last)
      |> Enum.take(@walk)
      |> Enum.filter(&falls?(rule, &1, anchor))
      |> Enum.flat_map(&starts(rule, &1))
      |> Enum.filter(&valid?(&1, from, to))
      |> Enum.map(&%{start: &1, interval: slot_interval(rule, &1, zone)})
      |> Enum.filter(&meets?(&1.interval, a, b))
    end
  end

  # How many days before a span a slot that meets it can start: the
  # rule's own length, and a day either side for zones and all-day slots.
  defp back(%{"minutes" => m}) when is_integer(m), do: div(m, 24 * 60) + 2
  defp back(_rule), do: 2

  @doc "Whether a nominal local start is inside a validity, `to` open."
  def valid?(start, from, to),
    do:
      NaiveDateTime.compare(start, from) != :lt and
        (is_nil(to) or NaiveDateTime.compare(start, to) == :lt)

  @doc "Whether a rule generates a slot at this nominal local start."
  def slot?(rule, start, from) do
    date = NaiveDateTime.to_date(start)
    falls?(rule, date, NaiveDateTime.to_date(from)) and start in starts(rule, date)
  end

  @doc """
  A slot's interval as instants in `zone`. An all-day slot runs whole
  local days, one unless the rule lasts more, each from local midnight,
  so a clock change inside it moves neither end (kumbukumbu/memory#13).
  """
  def slot_interval(%{"times" => []} = rule, start, zone) do
    days = max(div(rule["minutes"] || @day, @day), 1)
    to = NaiveDateTime.add(start, days, :day)
    %{from: instant(start, zone), to: instant(to, zone), day: true}
  end

  def slot_interval(rule, start, zone) do
    s = instant(start, zone)

    case rule["minutes"] do
      nil -> %{from: s, to: s}
      m -> %{from: s, to: DateTime.add(s, m * 60, :second)}
    end
  end

  @doc "A one-off's interval as instants in `zone`, marked when approximate."
  def once_interval(%{"approx" => a}, zone) do
    from = NaiveDateTime.new!(Date.from_iso8601!(a["from"]), ~T[00:00:00])
    to = NaiveDateTime.new!(Date.add(Date.from_iso8601!(a["to"]), 1), ~T[00:00:00])
    %{from: instant(from, zone), to: instant(to, zone), approximate: true}
  end

  def once_interval(%{"at" => at} = w, zone) do
    {:ok, n} = local(at)
    slot_interval(%{"times" => ["00:00"], "minutes" => w["minutes"]}, n, zone)
  end

  def once_interval(%{"day" => day}, zone),
    do:
      slot_interval(
        %{"times" => []},
        NaiveDateTime.new!(Date.from_iso8601!(day), ~T[00:00:00]),
        zone
      )

  def once_interval(%{"from" => f, "to" => t}, zone) do
    case {Date.from_iso8601(f), Date.from_iso8601(t)} do
      {{:ok, fd}, {:ok, td}} ->
        %{
          from: instant(NaiveDateTime.new!(fd, ~T[00:00:00]), zone),
          to: instant(NaiveDateTime.new!(Date.add(td, 1), ~T[00:00:00]), zone),
          day: true
        }

      _ ->
        %{from: instant(bound(f), zone), to: instant(bound(t), zone)}
    end
  end

  @doc "A one-off's local start as said: its instant, its first day, or an approximate one's earliest day."
  def once_start(%{"approx" => a}),
    do: NaiveDateTime.new!(Date.from_iso8601!(a["from"]), ~T[00:00:00])

  def once_start(%{"at" => at}), do: bound(at)
  def once_start(%{"day" => d}), do: bound(d)
  def once_start(%{"from" => f}), do: bound(f)

  @doc """
  A local time read as an instant in `zone` (kumbukumbu/memory#13): a
  time skipped by a spring-forward day falls at the first valid minute
  after it, a repeated one at its first occurrence.
  """
  def instant(%NaiveDateTime{} = n, zone) do
    case DateTime.from_naive(n, zone) do
      {:ok, dt} -> dt
      {:ambiguous, first, _second} -> first
      {:gap, _before, later} -> later
      {:error, _} -> DateTime.from_naive!(n, "Etc/UTC")
    end
  end

  @doc """
  Whether an interval meets the span `[a, b)` (kumbukumbu/memory#17): one
  that lasts meets it when it starts before b and ends after a; an
  instant t when a ≤ t < b.
  """
  def meets?(%{from: s, to: e}, a, b) do
    if DateTime.compare(s, e) == :eq,
      do: DateTime.compare(s, a) != :lt and DateTime.compare(s, b) == :lt,
      else: DateTime.compare(s, b) == :lt and DateTime.compare(e, a) == :gt
  end

  @doc "The local day an instant falls on in `zone`."
  def local_day(%DateTime{} = at, zone),
    do: at |> DateTime.shift_zone!(zone) |> DateTime.to_date()

  @doc "A local day's span as instants in `zone`, `{a, b}`."
  def day_span(%Date{} = day, zone),
    do:
      {instant(NaiveDateTime.new!(day, ~T[00:00:00]), zone),
       instant(NaiveDateTime.new!(Date.add(day, 1), ~T[00:00:00]), zone)}

  @doc "An instant shown in a zone, as `Sat 2026-01-02 23:00`."
  def shown(%DateTime{} = at, zone) do
    local = DateTime.shift_zone!(at, zone)
    shown_day(DateTime.to_date(local)) <> " " <> Calendar.strftime(local, "%H:%M")
  end

  @doc "A local day shown, as `Sat 2026-01-02`."
  def shown_day(%Date{} = d),
    do:
      "#{Enum.at(~w(Mon Tue Wed Thu Fri Sat Sun), Date.day_of_week(d) - 1)} #{Date.to_iso8601(d)}"

  @doc "The weekday's short name, mon to sun."
  def weekday(date), do: Enum.at(@weekdays, Date.day_of_week(date) - 1)

  @doc "The weekdays' short names, Monday first."
  def weekdays, do: @weekdays

  defp index(day), do: Enum.find_index(@weekdays, &(&1 == day))
  defp monday(date), do: Date.add(date, 1 - Date.day_of_week(date))
end
