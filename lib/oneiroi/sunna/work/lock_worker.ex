defmodule Oneiroi.Sunna.Work.LockWorker do
  @moduledoc """
  The release's one-time record of the yes already given
  (`GivenConsents`), then its one-time lock of the work sessions opened
  before her yes
  (sunna/work#3): every house task's work session still open to her
  witness that opened before she agreed to his reading her work sessions
  is made private (kumbukumbu#28), what it captured keyed to her. Run by
  the cron at every boot (`@reboot`), as her coder's sweep is: a session
  already private, or one she has shared, records nothing, so a second run
  and a replay add nothing. A succession workspace's runs open no task
  session and are not touched.
  """
  use Oneiroi.Worker, queue: :sunna_work

  alias Oneiroi.Sunna.Work.Consent
  alias Oneiroi.Sunna.Work.GivenConsents

  # The yes already given first (`GivenConsents`), so the sessions opened
  # after the release open to her witness; the lock reads the yes at its
  # own instant, so every session opened before stays locked.
  def run(_args) do
    with :ok <- GivenConsents.record(), do: Consent.lock_earlier()
  end
end
