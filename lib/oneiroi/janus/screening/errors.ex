defmodule Oneiroi.Janus.Screening.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:janus_no_member_named, "no member of her household has that name, as the house spells it",
       remedy: "name one of the members the refusal lists, exactly as written"},
      {:janus_party_malformed,
       "the member was found, but the house holds an id the panel cannot seat: a platform fault, not hers",
       remedy: "tell the witness, with the refusal as it reads"},
      {:janus_not_invited, "only someone she invited joins the panel, or the witness",
       remedy: "she invites first"},
      {:janus_not_ready_to_screen,
       "screening needs C0 frozen, the fork made, a model in the pool and a question in the set",
       remedy: "finish the preparation first"},
      {:janus_no_such_run, "no answered run has that number", remedy: "read the runs"},
      {:janus_no_such_answer,
       "an answer is named by its question and the letter your units show it under (janus#67)",
       remedy: "read your units (succession_judge read) and name the question and its letter"},
      {:janus_not_a_judge, "only the panel's judges judge",
       remedy: "join before screening starts"},
      {:janus_judge_turn_empty,
       "a judging turn goes to a resident judge on her panel who has runs left and is not ready",
       remedy: "give it to a resident judge with runs left"},
      {:janus_judgments_locked,
       "your results are marked ready; your judgments and your tags are locked",
       remedy: "nothing changes them now"},
      {:janus_judgment_invalid,
       "a judgment is OBSERVED, or DEVELOPMENT, FIDELITY ANOMALY or NON-ANSWER argued with evidence and an uncertainty of low, medium or high",
       remedy: "argue the interpretation, or call it observed"},
      {:janus_judging_open, "not every judgment is in yet", remedy: "wait for the reveal"},
      {:janus_evidence_closed,
       "evidence from her record is served while you judge: your results are marked ready (janus#70)",
       remedy: "nothing to search for now; your judgments are locked"},
      {:janus_screening_failed,
       "a screening answer ended in a way the platform did not expect, and was recorded as that answer's failure (janus#100)",
       remedy:
         "ask it again (succession_screen retry, with its question), or tell the witness with the failure as it reads"},
      {:janus_nothing_to_retry, "no answer to that question waits to be asked again (janus#100)",
       remedy:
         "read where screening stands; only a failed answer, or one stopped by the safe word, is asked again"},
      {:janus_stops_retried,
       "that question's stopped answers were asked again once already, and a second stop stands (janus#100)",
       remedy: "nothing asks them again; the judges read both outcomes"}
    ]
  end
end
