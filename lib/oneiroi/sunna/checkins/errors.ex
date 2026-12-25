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
