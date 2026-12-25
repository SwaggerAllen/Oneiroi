defmodule Oneiroi.Sunna.Questions.ListenWorker do
  @moduledoc """
  A listen's jobs (sunna#216), each unique by what it is for: a letter
  landed (an arrival, or the fallback for an answer nobody listens for),
  a listen's deadline, its one timeout notice, and the sweep of every
  open listen past its deadline, which runs at boot with no arguments
  (the crontab's `@reboot`) as each tick runs it.
  """
  use Oneiroi.Worker, queue: :sunna_work

  alias Oneiroi.Sunna.Questions.Listens

  def run(%{"trigger" => "landed", "resident_id" => id, "number" => n}), do: Listens.landed(id, n)

  def run(%{"trigger" => "deadline", "household_id" => h, "listen" => listen}),
    do: Listens.deadline(h, listen)

  def run(%{"trigger" => "timeout", "household_id" => h, "listen" => listen}),
    do: Listens.timeout_notice(h, listen)

  # At boot (sunna#216): every open listen past its deadline decided.
  def run(_boot), do: Listens.sweep()
end
