defmodule Oneiroi.Janus.Succession.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:janus_underway, "a succession is already underway for this resident",
       remedy: "finish or stop it first"},
      {:janus_not_the_witness, "the backup repository is the witness's to set",
       remedy: "the witness sets it from the client"},
      {:janus_audience_not_witness,
       "the audience a succession counts as is the witness's to name (janus#108)",
       remedy: "the witness names it beside the backup repository, before C0 holds anything"},
      {:janus_audience_invalid,
       "the audience a succession counts as is household:<a house's slug> or workspace, its roster (janus#108)",
       remedy: "name a house by its slug, or workspace"},
      {:janus_audience_fixed,
       "C0 holds an item already, and what was copied was checked against the audience it had, so the audience is fixed for this succession (janus#108)",
       remedy: "it stays as it is; a new succession names its own"},
      {:janus_cleared, "that succession is cleared from the screens already",
       remedy: "nothing to do; propose a new one when it is time"}
    ]
  end
end
