defmodule Oneiroi.Sunna.Work.LockWorker do
  @moduledoc """
  The release's one-time lock of the work sessions opened before her yes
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

  def run(_args), do: Consent.lock_earlier()
end
