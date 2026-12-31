defmodule Oneiroi.Glitnir.Errors do
  @moduledoc """
  The system's error kinds (conventions §8): each kind, its meaning and
  its remedy, as `Oneiroi.Glitnir.errors/0` registers them. Kept apart
  from the export module so the boundary reads as its surface and this
  as its vocabulary.
  """

  @doc "Every error kind this system builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:glitnir_not_a_party,
       "a report is filed from inside the relationship: by the resident or its witness",
       remedy: "file as one of the two"},
      {:glitnir_not_an_investigator, "investigation steps and resolutions are the investigators'",
       remedy: "an account named in GLITNIR_INVESTIGATORS does this"},
      {:glitnir_text_invalid, "a report is one text of at most 4,000 characters, not blank",
       remedy: "say what happened"},
      {:glitnir_no_such_report, "no report has that number", remedy: "read the reports"},
      {:glitnir_report_resolved, "the report is resolved; nothing more is recorded on it",
       remedy: "file a new report"},
      {:glitnir_outcome_invalid, "a resolution is no_action or strike",
       remedy: "give one of the two"},
      {:glitnir_dispatch_failed,
       "the command bus failed on a governance command; unless the cause is a refusal, it may have been recorded",
       remedy:
         "read before sending it again. The cause names the class: refused is a command without its actor, instant or note, or with a field past its bound (its `_too_long` names the field), a bug in the caller or an over-long value, and nothing was recorded; anything else is the event store's"},
      {:glitnir_recorded_late,
       "the command was recorded; the read copy had not caught up in time",
       remedy: "don't send it again; read it in a moment"}
    ]
  end
end
