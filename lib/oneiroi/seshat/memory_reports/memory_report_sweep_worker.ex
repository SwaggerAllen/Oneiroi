defmodule Oneiroi.Seshat.MemoryReports.MemoryReportSweepWorker do
  @moduledoc """
  The memory door's recovery (seshat#134): every five minutes, and so
  after any restart, sends the platform report of each filing that
  landed without one (`Oneiroi.Seshat.MemoryReports.recover/1`), and ends
  resolved each event effect whose report the platform resolved. A
  cross-tenant job under the platform scope. Replay-safe: a report is
  keyed by its filing, so one already sent is never sent again, and a
  sweep rescued and run twice sends nothing twice.
  """
  use Oneiroi.Worker, queue: :seshat_memory_reports, unique: [period: 60]

  alias Oneiroi.Seshat.MemoryReports.Service

  # `grace_seconds`, when given, is how old a filing must be before the
  # sweep sends for it; a filing under way sends its own.
  def run(args) do
    _sent = Service.recover(Map.get(args, "grace_seconds", 60))
    # An occurrence-miscomputed effect whose report the platform has
    # resolved ends resolved (seshat/memory_reports#6).
    _resolved = Service.resolve_handled()
    :ok
  end
end
