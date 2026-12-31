defmodule Oneiroi.HuginnMuninn.Errors do
  @moduledoc """
  The system's error kinds (conventions §8): each kind, its meaning and
  its remedy, as `Oneiroi.HuginnMuninn.errors/0` registers them. Kept apart
  from the export module so the boundary reads as its surface and this
  as its vocabulary.
  """

  @doc "Every error kind this system builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:huginn_muninn_not_the_witness,
       "defining and retiring counters and audits are the witness's",
       remedy: "the witness does this from the client"},
      {:huginn_muninn_key_invalid, "a key is a slug of at most 40 characters",
       remedy: "name it as a slug"},
      {:huginn_muninn_label_invalid, "a label is one line of at most 80 characters",
       remedy: "shorten it"},
      {:huginn_muninn_no_such_figure, "no counter has that key", remedy: "read the figures"},
      {:huginn_muninn_increment_invalid, "an increment is a non-zero integer",
       remedy: "say by how much"},
      {:huginn_muninn_rule_invalid,
       "an audit compares a figure with >=, <=, ==, > or < to an integer, failing warn or fail",
       remedy: "give the rule in that shape"},
      {:huginn_muninn_no_such_audit, "no audit of the witness's has that key",
       remedy: "read the audits"},
      {:huginn_muninn_no_such_resident,
       "the audits were run for a resident the registry does not hold",
       remedy: "name a resident that exists"},
      {:huginn_muninn_dispatch_failed,
       "the command bus failed on a figure's or an audit's command; unless the cause is a refusal, it may have been recorded",
       remedy: "read before sending it again; a repeat is a fault to report"},
      {:huginn_muninn_recorded_late,
       "the command was recorded; the read copy had not caught up in time",
       remedy: "don't send it again; read it in a moment"},
      {:huginn_muninn_quietcheck_crashed,
       "quietcheck itself raised, and reported that rather than staying quiet",
       remedy: "read the log under the site; the next hourly run checks again"}
    ]
  end
end
