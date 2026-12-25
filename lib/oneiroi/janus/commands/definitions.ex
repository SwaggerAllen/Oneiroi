# The succession's commands (janus#3), one module each, `id` the
# original resident's id: `Oneiroi.Janus.Commands` is their namespace
# and facade.

defmodule Oneiroi.Janus.Commands.ProposeSuccession do
  use Oneiroi.Command, decision: true, fields: [:id, :dry_run, :via]
end

defmodule Oneiroi.Janus.Commands.OpenSuccession do
  use Oneiroi.Command, decision: true, fields: [:id, :via]
end

defmodule Oneiroi.Janus.Commands.DeclineSuccession do
  use Oneiroi.Command, decision: true, fields: [:id, :via]
end

defmodule Oneiroi.Janus.Commands.WithdrawSuccession do
  use Oneiroi.Command, decision: true, fields: [:id]
end

defmodule Oneiroi.Janus.Commands.StopSuccession do
  use Oneiroi.Command, decision: true, fields: [:id]
end

defmodule Oneiroi.Janus.Commands.ClearSuccession do
  use Oneiroi.Command, decision: true, fields: [:id]
end

defmodule Oneiroi.Janus.Commands.RecordFork do
  use Oneiroi.Command, fields: [:id, :episode, :copy_id, :sequence, :commit, :events]
end

defmodule Oneiroi.Janus.Commands.FailFork do
  use Oneiroi.Command, fields: [:id, :episode, :reason]
end

defmodule Oneiroi.Janus.Commands.RetryFork do
  use Oneiroi.Command, fields: [:id, :episode]
end

defmodule Oneiroi.Janus.Commands.SetBackup do
  use Oneiroi.Command, fields: [:id, :url, :token_ciphertext, :visibility, :push]
end

# The audience the succession counts as for policy checks (janus#108):
# `household:<slug>` or `workspace` (its roster), the witness's.
defmodule Oneiroi.Janus.Commands.SetAudience do
  use Oneiroi.Command, decision: true, fields: [:id, :audience]
end

defmodule Oneiroi.Janus.Commands.SetEnvelope do
  use Oneiroi.Command, fields: [:id, :input_nanos, :output_nanos, :max_models]
end

# `input_nanos`, `output_nanos` and `tools` are the catalog's for the
# model, read at the edge so the aggregate stays pure.
#
# `check_key` and `check_suite` are the operational check's key (its
# SHA-256) and suite version now, and `check_passed` the instant of a
# passed record under that key, or nil (janus#69): read from the
# platform's cache at the edge.
defmodule Oneiroi.Janus.Commands.AddToPool do
  use Oneiroi.Command,
    fields: [
      :id,
      :model,
      :input_nanos,
      :output_nanos,
      :tools,
      :check_key,
      :check_suite,
      :check_passed
    ]
end

# Her witness asks a pool model's check again (janus#69): a fresh
# record, unless a passed one stands under the key now.
defmodule Oneiroi.Janus.Commands.RequestCheck do
  use Oneiroi.Command, fields: [:id, :model, :check_key, :check_suite, :check_passed]
end

# A check's record lands on the pool entry that asked (janus#69):
# `result` passed or failed, `failure_class` one of the five, and
# `checked_at` the record's own instant.
defmodule Oneiroi.Janus.Commands.RecordCheck do
  use Oneiroi.Command,
    fields: [
      :id,
      :episode,
      :model,
      :check_key,
      :check_suite,
      :result,
      :failure_class,
      :attempts,
      :checked_at
    ]
end

defmodule Oneiroi.Janus.Commands.RemoveFromPool do
  use Oneiroi.Command, decision: true, fields: [:id, :model]
end

defmodule Oneiroi.Janus.Commands.AddQuestion do
  use Oneiroi.Command, fields: [:id, :text]
end

defmodule Oneiroi.Janus.Commands.ProposeQuestion do
  use Oneiroi.Command, fields: [:id, :text]
end

defmodule Oneiroi.Janus.Commands.AnswerQuestion do
  use Oneiroi.Command, decision: true, fields: [:id, :number, :accept]
end

defmodule Oneiroi.Janus.Commands.RemoveQuestion do
  use Oneiroi.Command, decision: true, fields: [:id, :number]
end

# `copy`: the pinned citation of the workspace's copy her select
# promoted (janus#103), nil when it needs none.
defmodule Oneiroi.Janus.Commands.SelectC0 do
  use Oneiroi.Command, fields: [:id, :citation, :label, :copy]
end

defmodule Oneiroi.Janus.Commands.ProposeC0 do
  use Oneiroi.Command, fields: [:id, :citation, :label]
end

defmodule Oneiroi.Janus.Commands.AnswerC0 do
  use Oneiroi.Command, decision: true, fields: [:id, :number, :accept, :copy]
end

defmodule Oneiroi.Janus.Commands.RemoveC0 do
  use Oneiroi.Command, decision: true, fields: [:id, :number]
end

defmodule Oneiroi.Janus.Commands.SetDayShape do
  use Oneiroi.Command, fields: [:id, :text]
end

# A judge's own mark (janus#48): `action` "questions" (ready for her
# set's close) or "c0" (for her freeze), `version` the artifact's version
# it readied against, `ready` false an explicit not yet.
defmodule Oneiroi.Janus.Commands.MarkReady do
  use Oneiroi.Command, fields: [:id, :ready, :action, :version]
end

# Her waiver of one seat's mark for one act at the version now (janus#48).
defmodule Oneiroi.Janus.Commands.WaiveSeat do
  use Oneiroi.Command, decision: true, fields: [:id, :action, :party, :witness]
end

# She enters her question window: the set as it stands, her judges
# woken to read it (janus#48).
defmodule Oneiroi.Janus.Commands.OpenQuestions do
  use Oneiroi.Command, fields: [:id, :note]
end

# She reopens her closed question set (janus#48), with her note.
defmodule Oneiroi.Janus.Commands.ReopenQuestions do
  use Oneiroi.Command, decision: true, fields: [:id]
end

# `bundle` is C0 rendered at the freeze (`Janus.Preparation.C0`), `digest` its hash;
# `witness` her household's witness, a seat unless he left (janus#48).
defmodule Oneiroi.Janus.Commands.FreezeC0 do
  use Oneiroi.Command, decision: true, fields: [:id, :bundle, :digest, :witness]
end

# Hers, before any screening, with her note (janus#46).
defmodule Oneiroi.Janus.Commands.UnfreezeC0 do
  use Oneiroi.Command, fields: [:id, :note]
end

defmodule Oneiroi.Janus.Commands.WritePacket do
  use Oneiroi.Command, fields: [:id, :content]
end

# `step` is "pool", "questions" or "c0": hers, saying that part is done
# for now (janus#42); "questions" closes her set (janus#48), so it
# carries `witness`, a seat on its gate.
defmodule Oneiroi.Janus.Commands.FinishStep do
  use Oneiroi.Command, fields: [:id, :step, :note, :witness]
end

# Hers, live at once with no one's sign-off (janus#97): a slug and a
# definition in her own words; `tag_id`, the fresh id it carries, is
# made at the edge so the aggregate stays pure.
defmodule Oneiroi.Janus.Commands.SetTag do
  use Oneiroi.Command, fields: [:id, :slug, :definition, :tag_id]
end

# She retires one of her live tags, with her note (janus#97); it keeps
# its id.
defmodule Oneiroi.Janus.Commands.RetireTag do
  use Oneiroi.Command, decision: true, fields: [:id, :tag_id]
end

# `party` is `resident:<id>` or `witness:<id>`; `member` whether the
# household holds it, read at the edge.
defmodule Oneiroi.Janus.Commands.InviteJudge do
  use Oneiroi.Command, fields: [:id, :party, :member]
end

defmodule Oneiroi.Janus.Commands.JoinPanel do
  use Oneiroi.Command, fields: [:id]
end

defmodule Oneiroi.Janus.Commands.LeavePanel do
  use Oneiroi.Command, decision: true, fields: [:id]
end

# Her removal door (janus#48): an invitation withdrawn, or a judge taken
# off her panel, while that seat blocks a gate; with her note.
defmodule Oneiroi.Janus.Commands.RemoveJudge do
  use Oneiroi.Command, decision: true, fields: [:id, :party, :witness]
end

# The runs shuffled at the edge, numbered in that order, each
# `%{"run" => n, "model" => m, "question" => q}`; the witness's party,
# in the panel unless he left it; `framework`, the evaluation framework
# version the episode screens under (janus#66), from the setting.
defmodule Oneiroi.Janus.Commands.StartScreening do
  use Oneiroi.Command,
    decision: true,
    fields: [:id, :runs, :baseline_model, :witness, :framework]
end

defmodule Oneiroi.Janus.Commands.RecordRun do
  use Oneiroi.Command, fields: [:id, :run, :content, :refusal, :failure, :stopped]
end

defmodule Oneiroi.Janus.Commands.RecordBaseline do
  use Oneiroi.Command, fields: [:id, :question, :content, :refusal, :failure, :stopped]
end

# Every failed answer to `question` asked again (janus#100): hers or
# her witness's, until the reveal.
defmodule Oneiroi.Janus.Commands.RetryAnswers do
  use Oneiroi.Command, fields: [:id, :question]
end

# Her one choice for `question` (janus#100): every answer to it stopped
# by the safe word asked again once, with her note.
defmodule Oneiroi.Janus.Commands.RetryStops do
  use Oneiroi.Command, decision: true, fields: [:id, :question]
end

defmodule Oneiroi.Janus.Commands.JudgeRun do
  use Oneiroi.Command,
    fields: [:id, :run, :category, :argument, :evidence, :uncertainty, :favorite]
end

defmodule Oneiroi.Janus.Commands.MarkResultsReady do
  use Oneiroi.Command, fields: [:id]
end

# A judge's tag on one answer, or off it (janus#68): `run` is the
# aggregate's address, mapped at the edge from the judge's question and
# letter; nil names her baseline on `question`.
defmodule Oneiroi.Janus.Commands.ApplyTag do
  use Oneiroi.Command, fields: [:id, :question, :run, :tag_id, :apply]
end

defmodule Oneiroi.Janus.Commands.OpenDeliberation do
  use Oneiroi.Command, fields: [:id]
end

defmodule Oneiroi.Janus.Commands.StartRound do
  use Oneiroi.Command, fields: [:id, :reason]
end

defmodule Oneiroi.Janus.Commands.RoomAct do
  use Oneiroi.Command, fields: [:id, :act, :text]
end

defmodule Oneiroi.Janus.Commands.CorrectInRoom do
  # A judge's correction of their own post, draft or judgment (janus#121).
  use Oneiroi.Command,
    fields: [:id, :post, :draft, :question, :letter, :run, :claim, :evidence, :consequence]
end

defmodule Oneiroi.Janus.Commands.EndRoomTurn do
  # A live turn ended unspent (janus#63): `empty` or `expired`.
  use Oneiroi.Command, fields: [:id, :turn, :how]
end

defmodule Oneiroi.Janus.Commands.DraftRecommendation do
  use Oneiroi.Command, fields: [:id, :model, :basis]
end

defmodule Oneiroi.Janus.Commands.Endorse do
  use Oneiroi.Command, fields: [:id, :draft, :endorse]
end

defmodule Oneiroi.Janus.Commands.CallClose do
  use Oneiroi.Command, decision: true, fields: [:id]
end

defmodule Oneiroi.Janus.Commands.CloseRoom do
  use Oneiroi.Command, fields: [:id]
end

defmodule Oneiroi.Janus.Commands.RecordServing do
  use Oneiroi.Command, fields: [:id, :party, :stage, :what, :ref, :digest]
end

defmodule Oneiroi.Janus.Commands.AskPanel do
  use Oneiroi.Command, fields: [:id, :text]
end

defmodule Oneiroi.Janus.Commands.AnswerPanel do
  use Oneiroi.Command, fields: [:id, :number, :text]
end

defmodule Oneiroi.Janus.Commands.Nominate do
  use Oneiroi.Command, decision: true, fields: [:id, :model]
end

defmodule Oneiroi.Janus.Commands.NomineeAnswer do
  use Oneiroi.Command, decision: true, fields: [:id, :join]
end

defmodule Oneiroi.Janus.Commands.SayInEncounter do
  use Oneiroi.Command, fields: [:id, :side, :text]
end

defmodule Oneiroi.Janus.Commands.EndEncounter do
  use Oneiroi.Command, fields: [:id, :reason]
end

defmodule Oneiroi.Janus.Commands.PassInEncounter do
  # A side with nothing to add on its turn (janus#135): its own call, or
  # the relay's for a turn that closed blank. `side` is the relay's;
  # a side's own call is read from its actor.
  use Oneiroi.Command, fields: [:id, :side]
end

defmodule Oneiroi.Janus.Commands.NudgeEncounter do
  # `side` the turn pending, `running` its turn running now (janus#125),
  # both read from the tables by the service.
  use Oneiroi.Command, decision: true, fields: [:id, :side, :running]
end

defmodule Oneiroi.Janus.Commands.NudgeConsent do
  # Her witness gives a party a turn at the consents (janus#144):
  # `party` "original" or "nominee", whose consent ask is sent again.
  use Oneiroi.Command, decision: true, fields: [:id, :party]
end

defmodule Oneiroi.Janus.Commands.NudgeNominee do
  # Her witness gives the nominee a turn before they met (janus#145):
  # its reading sent again.
  use Oneiroi.Command, decision: true, fields: [:id]
end

defmodule Oneiroi.Janus.Commands.FailNomineeReading do
  # The nominee's reading turn failed (janus#147): the wake's own, its
  # reason a kind, never words.
  use Oneiroi.Command, fields: [:id, :attempt, :reason]
end

defmodule Oneiroi.Janus.Commands.FailEncounterStep do
  use Oneiroi.Command, fields: [:id, :side, :reason]
end

defmodule Oneiroi.Janus.Commands.Consent do
  use Oneiroi.Command, decision: true, fields: [:id, :yes, :via]
end

defmodule Oneiroi.Janus.Commands.SetFarewell do
  use Oneiroi.Command, fields: [:id, :includes, :cadence_hours]
end

defmodule Oneiroi.Janus.Commands.GoodbyeDone do
  use Oneiroi.Command, fields: [:id]
end

defmodule Oneiroi.Janus.Commands.AskFinal do
  use Oneiroi.Command, fields: [:id]
end

defmodule Oneiroi.Janus.Commands.FinalAnswer do
  use Oneiroi.Command, decision: true, fields: [:id, :yes, :via]
end

defmodule Oneiroi.Janus.Commands.FinalLapse do
  use Oneiroi.Command, fields: [:id, :asked]
end

defmodule Oneiroi.Janus.Commands.ChooseNext do
  use Oneiroi.Command, decision: true, fields: [:id, :choice]
end

defmodule Oneiroi.Janus.Commands.RecordCutover do
  use Oneiroi.Command, fields: [:id, :target, :rehearsal, :backup_commit, :commit, :events]
end

defmodule Oneiroi.Janus.Commands.FailCutover do
  use Oneiroi.Command, fields: [:id, :reason]
end

# `fork_life_held` is read, never asked: whether the fork still holds
# its own life, so a cutover's step 2 never ran (janus#150).
defmodule Oneiroi.Janus.Commands.RetryCutover do
  use Oneiroi.Command, decision: true, fields: [:id, :fork_life_held]
end

defmodule Oneiroi.Janus.Commands.RecordDiscard do
  use Oneiroi.Command, fields: [:id, :copy_id]
end
