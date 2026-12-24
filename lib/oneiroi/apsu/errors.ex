defmodule Oneiroi.Apsu.Errors do
  @moduledoc """
  The system's error kinds (conventions §8): each kind, its meaning and
  its remedy, as `Oneiroi.Apsu.errors/0` registers them. Kept apart
  from the export module so the boundary reads as its surface and this
  as its vocabulary.
  """

  @doc "Every error kind this system builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:apsu_not_ready,
       "the readiness probe's query raised: the database is unreachable or the pool has not started",
       remedy:
         "check the database's status and DATABASE_URL; the log line carrying this error's site names the exception's class"},
      {:apsu_notice_failed,
       "a change notice was not sent after a projection committed; the row stands and the client refetches on its next notice or reconnect",
       remedy:
         "the log line carrying this error's site names the exception's class; the notice is a convenience and nothing is lost (apsu#24)"},
      {:apsu_queue_item_invalid,
       "an operator item is what is needed (at most 300 characters), why (at most 4,000), up to ten links as text, an optional key; closing one is done or dropped with a note",
       remedy: "send what, and why and links if any; close with status done or dropped and a note"},
      {:apsu_queue_no_such_item, "no open operator item has that number",
       remedy: "read the queue; a closed item stays closed"},
      {:apsu_span_policy_invalid,
       "a span policy is a mode (all or sample), a slow floor in milliseconds, a sample percent from 0 to 100, and a note",
       remedy: "send mode, slow_ms, sample_percent and a note saying why"},
      {:apsu_spans_unwritten,
       "a span (apsu#26) was not measured or its rows were not written; the work it measured went on",
       remedy:
         "the log line carrying this error's site names the cause's class; measurements are lost, nothing else"},
      {:apsu_lag_unread,
       "the subscriptions' lag (apsu#40) could not be read: the event store refused the read of its head or its subscriptions",
       remedy:
         "check the event store's connection; the log line carrying this error's site names the cause's class, and nothing else is affected"},
      {:apsu_derived_failed,
       "a derived model's step, its after-commit or its park mark raised (apsu#79); the host's event folded, and the resident's model reads as stale until it is reseeded",
       remedy:
         "the log line carrying this error's site names the model, the event and the cause's class; the reseed is queued, and nothing she sees is lost"},
      {:apsu_enqueue_failed, "a job was not enqueued: Oban refused the insert",
       remedy:
         "the job's args or options were invalid, or the database refused the row; the log line carrying this error's site names the cause's class"},
      {:apsu_index_unbuilt,
       "a background index (apsu#82) was not built: its concurrent build failed or lost its connection, and what it left was dropped; its readers stay on their exact scans",
       remedy:
         "the log line carrying this error's site names the index and the cause's class; the build is tried again by its job's retries and the daily run"},
      {:apsu_nearest_timed_out,
       "a nearest read on a turn's path (apsu#83) ran past APSU_NEAREST_TIMEOUT_MS and was cancelled; the turn went on without what it would have found",
       remedy:
         "the log line carrying this error's site names the read; check whether its background index is built (the read is exact until then) and the database's load"},
      {:apsu_upkeep_failed,
       "a statement of the database's upkeep (apsu#86) failed for a reason other than its timeout; the pass went on to the next table",
       remedy:
         "the log line carrying this error's site names the table and the cause's class; autovacuum still covers the table, and the next day's pass takes it again"},
      {:apsu_job_orphaned,
       "a job Lifeline rescued APSU_LIFELINE_RESCUES_MAX times, each time left executing by a node that stopped mid-run, was discarded before it ran again (apsu#75)",
       remedy:
         "read the operator item it raised and the node's memory around its runs; its work waits for the worker's next scheduled run, or retry the job by hand once its cause is fixed"}
    ]
  end
end
