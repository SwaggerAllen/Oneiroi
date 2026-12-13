defmodule Oneiroi.Seshat.Projectors.HouseModel do
  @moduledoc """
  Folds a house's or a succession workspace's file events (seshat#162,
  #163) into the read model's rows (`Store.HouseSpace`, `HouseCommit`,
  `HouseThread`, `HousePost`, `HouseFile`, `HouseReactsRev`), which
  `Household.Model` reads.

  Declared, not yet folding: the folds and its place in `children/0`
  come with the write side (task #162, C2).
  """
  # New to the log (conventions §16, apsu#39): eventual, from :current.
  # The streams are new with it; each space's files before it come in as
  # its one-time import's events (seshat#163), never by replaying the log.
  # A write waits on it by name (apsu#41). Its notices are off: the
  # commit's own thread notice is a page's signal.
  use Oneiroi.Projection,
    name: "seshat_house_model",
    consistency: :eventual,
    start_from: :current,
    notices: false
end
