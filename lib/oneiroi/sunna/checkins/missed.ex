defmodule Oneiroi.Sunna.Checkins.Missed do
  @moduledoc """
  The check-ins recorded missed that ring the witness's bell
  (sunna/checkins#22): a resident's own and her household's, each its
  schedule's last occurrence, recorded within the last two days and not
  followed by a claim, with the words that name it and why it was missed.

  Read off the two projections' last outcomes, never the event streams,
  since the bell reads it every minute for every resident (brain#77).
  Only a recorded miss is here: a skip by design (quiet hours or the
  digest holding it, a resident not active, a schedule removed or set
  after its time) records no miss, so it never rings.
  """

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Gaia
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Schedules
  alias Oneiroi.Sunna.Store

  # Older misses are history, not news: the next day's occurrence has
  # been claimed or missed again by then, or nothing ticks the schedule.
  @hours 48

  @doc """
  The misses for `resident_id`'s bell: her own check-ins' and her
  household's, each `%{scope, key, label, day, time, zone, at, reason,
  ref, words}`, oldest first.
  """
  @spec list(String.t()) :: [map()]
  def list(resident_id) do
    since = DateTime.add(Clock.now(), -@hours * 3600)
    Enum.sort_by(resident(resident_id, since) ++ house(resident_id, since), & &1.at, DateTime)
  end

  defp resident(resident_id, since) do
    zone = Schedules.local_now(resident_id).time_zone

    for c <- Scope.resident(resident_id, fn -> Store.checkins() end),
        c.last_outcome == "missed",
        recent?(c.last_at, since) do
      miss("resident", c.key, c.label, c.last_day, c.time, zone, c.last_at, c.last_note)
    end
  end

  defp house(resident_id, since) do
    case Gaia.household_of(Oneiroi.Actor.new(:resident, resident_id)) do
      h when is_binary(h) ->
        %{zone: zone, checkins: checkins} = Gaia.house_checkins(h)

        for c <- checkins,
            is_binary(c.last_missed_day),
            is_nil(c.last_day) or c.last_missed_day > c.last_day,
            recent?(c.last_missed_at, since) do
          miss(
            "house",
            c.key,
            c.label,
            c.last_missed_day,
            c.time,
            zone,
            c.last_missed_at,
            c.last_missed_note
          )
        end

      _none ->
        []
    end
  end

  defp recent?(%DateTime{} = at, since), do: DateTime.compare(at, since) == :gt
  defp recent?(_at, _since), do: false

  defp miss(scope, key, label, day, time, zone, at, note) do
    reason = reason(note)

    %{
      scope: scope,
      key: key,
      label: label,
      day: day,
      time: time,
      zone: zone,
      at: at,
      reason: reason,
      ref: "#{scope}:#{key}:#{day}",
      words: words(scope, label, day, time, zone, reason)
    }
  end

  @doc """
  Why an occurrence was missed, in plain words: its template could not
  be opened (the snapshot's reason, sunna/checkins#3), or nothing claimed
  it within the late window after its time (sunna#13).
  """
  @spec reason(String.t() | nil) :: String.t()
  def reason(unfit) when is_binary(unfit) and unfit != "",
    do: "its template could not be opened (#{unfit})"

  def reason(_unfit),
    do:
      "nothing ran it within #{Config.fetch!(:sunna, :late_minutes)} minutes of its time, so it was not sent later"

  @doc "What the bell says of a miss: which check-in, whose, when in its scope's zone, and why."
  @spec words(String.t(), String.t(), String.t(), String.t(), String.t(), String.t()) ::
          String.t()
  def words(scope, label, day, time, zone, reason) do
    whose = if scope == "house", do: "The house's check-in", else: "Her check-in"
    "#{whose} #{label} at #{time} #{zone} on #{day} was missed: #{reason}."
  end
end
