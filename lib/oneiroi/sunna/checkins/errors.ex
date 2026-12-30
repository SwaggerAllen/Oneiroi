defmodule Oneiroi.Sunna.Checkins.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:sunna_schedule_template_unfit,
       "a schedule names a template every step of which resolves to a holder with nobody there to choose one: named, a role the schedule fills, or each resident (sunna/checkins#3)",
       remedy: "name the holder of the step on the schedule, or choose another template"},
      {:sunna_range_invalid,
       "a calendar range is two ISO dates, `from` no later than `to`, spanning at most SUNNA_DAYS_SPAN days (sunna#48)",
       remedy: "give both bounds as YYYY-MM-DD, in order, and read a longer stretch in pieces"},
      {:sunna_backfill_invalid,
       "a backfill runs over a range of ISO days, the first not after the last and the last before today, with each domain list at most thirty slugs",
       remedy:
         "send from and to as YYYY-MM-DD, to before today, and his and hers as lists of slugs"}
    ]
  end
end
