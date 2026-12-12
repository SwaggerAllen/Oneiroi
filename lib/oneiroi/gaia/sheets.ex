defmodule Oneiroi.Gaia.Sheets do
  @moduledoc """
  The service over a house's sign-up sheet (gaia#70 to #76) and each
  resident's delivered coverage and change sets (seshat#154, #155,
  #157): the commands, answered with the events they recorded so the
  caller wakes whoever a turn was issued to, and the reads.

  **Reads are the aggregates' own state** (gaia#76): the sheet and her
  coverage are read off their streams, so a restart reads them back by
  replay and no projection can lag behind a write the caller has just
  made. `SHEET.md` is their rendering in the house's repository.

  Every command that can issue a turn carries `window` (the turn's
  seconds, gaia#72) and `posted` (gaia#70's order), which the caller
  reads from the house.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Coverage
  alias Oneiroi.Gaia.CoverageRouter
  alias Oneiroi.Gaia.Sheet
  alias Oneiroi.Gaia.SheetRouter

  @type issue :: %{window: pos_integer(), posted: %{String.t() => integer() | nil}}

  @doc "Her signup, naming nothing (gaia#70): queued, or nothing when queued already."
  def sign_up(household_id, resident_id, via, issue, %Actor{} = actor),
    do:
      SheetRouter.dispatch_sited(%Commands.SignUpOnSheet{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        resident_id: resident_id,
        via: via,
        window: issue.window,
        posted: issue.posted
      })

  @doc "Her close of her live turn (gaia#71), `again` signing her up for her next."
  def close(household_id, turn_id, resident_id, again, issue, %Actor{} = actor),
    do:
      SheetRouter.dispatch_sited(%Commands.CloseSheetTurn{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        turn_id: turn_id,
        resident_id: resident_id,
        again: again == true,
        window: issue.window,
        posted: issue.posted
      })

  @doc "The platform's end of a turn: `ended` (her wake's end), `expired` (its window) or `void` (a flip)."
  def end_turn(household_id, turn_id, ending, reason, issue, %Actor{} = actor),
    do:
      SheetRouter.dispatch_sited(%Commands.EndSheetTurn{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        turn_id: turn_id,
        ending: ending,
        reason: reason,
        window: issue.window,
        posted: issue.posted
      })

  @doc "A turn's delivery outcome (gaia#73): `delivered` or `undelivered`, the first to record winning."
  def delivery(household_id, turn_id, outcome, reason, issue, %Actor{} = actor),
    do:
      SheetRouter.dispatch_sited(%Commands.RecordSheetDelivery{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        turn_id: turn_id,
        outcome: outcome,
        reason: reason,
        window: issue.window,
        posted: issue.posted
      })

  @doc "A hold on her (gaia#74): her live turn ended, her demand cancelled."
  def hold(household_id, resident_id, issue, %Actor{} = actor),
    do:
      SheetRouter.dispatch_sited(%Commands.ApplySheetHold{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        resident_id: resident_id,
        window: issue.window,
        posted: issue.posted
      })

  @doc "A write in her live turn (gaia#71): `reply`, `edit`, `new_doc` or `new_thread`, once a target."
  def claim(household_id, resident_id, kind, target, %Actor{} = actor),
    do:
      SheetRouter.dispatch_sited(%Commands.ClaimSheetWrite{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        resident_id: resident_id,
        kind: kind,
        target: target
      })

  @doc "A write the window closed under, kept on her turn (seshat#158), or her closing words as a draft (sunna#213)."
  def keep(household_id, turn_id, resident_id, item, %Actor{} = actor),
    do:
      SheetRouter.dispatch_sited(%Commands.KeepSheetWrite{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        turn_id: turn_id,
        resident_id: resident_id,
        kind: item.kind,
        target: item[:target],
        title: item[:title],
        content: item[:content],
        ref: item[:ref],
        base: item[:base]
      })

  @doc "A kept item posted by her (seshat#158), as what it became."
  def kept_posted(household_id, turn_id, resident_id, key, posted_as, %Actor{} = actor),
    do:
      SheetRouter.dispatch_sited(%Commands.MarkSheetKeptPosted{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        turn_id: turn_id,
        resident_id: resident_id,
        key: key,
        posted_as: posted_as
      })

  @doc "Fences the sheet at a flip to round-robin (gaia#75), or opens it at a flip back."
  def fence(household_id, fenced, note, %Actor{} = actor),
    do:
      SheetRouter.dispatch_sited(%Commands.FenceSheet{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        fenced: fenced,
        note: note
      })

  @doc "The house's sheet as its stream holds it (gaia#76)."
  @spec sheet(String.t()) :: Sheet.t()
  def sheet(household_id) do
    case Commanded.aggregate_state(
           Oneiroi.Commanded,
           :"Elixir.Oneiroi.Gaia.Sheet",
           "sheet-" <> household_id
         ) do
      %Sheet{} = s -> s
      _none -> %Sheet{}
    end
  end

  # ---- her coverage and change sets ----

  @doc "A change set snapshotted for her index (seshat#154): `turn`, `digest` or `mention`, owned by what it lives for."
  def take_set(household_id, resident_id, kind, owner, items, %Actor{} = actor),
    do:
      CoverageRouter.dispatch_sited(%Commands.TakeChangeSet{
        actor: actor,
        at: Clock.now(),
        id: coverage_id(household_id, resident_id),
        household_id: household_id,
        resident_id: resident_id,
        kind: kind,
        owner: owner,
        items: items
      })

  @doc "A change set's turn, digest or mention wake ended: nothing is read against it after."
  def close_set(household_id, resident_id, set_id, reason, %Actor{} = actor),
    do:
      CoverageRouter.dispatch_sited(%Commands.CloseChangeSet{
        actor: actor,
        at: Clock.now(),
        id: coverage_id(household_id, resident_id),
        set_id: set_id,
        reason: reason
      })

  @doc "Items delivered into her running wake or turn (seshat#155): `inline` or `read`."
  def grow(household_id, resident_id, set_id, items, via, %Actor{} = actor),
    do:
      CoverageRouter.dispatch_sited(%Commands.GrowCoverage{
        actor: actor,
        at: Clock.now(),
        id: coverage_id(household_id, resident_id),
        set_id: set_id,
        items: items,
        via: via
      })

  @doc "She opts out of her digest, or back in (seshat#157)."
  def digest_opt(household_id, resident_id, out, %Actor{} = actor),
    do:
      CoverageRouter.dispatch_sited(%Commands.SetDigestOptOut{
        actor: actor,
        at: Clock.now(),
        id: coverage_id(household_id, resident_id),
        out: out
      })

  @doc "Her coverage and change sets as her stream holds them (seshat#155)."
  @spec coverage(String.t(), String.t()) :: Coverage.t()
  def coverage(household_id, resident_id) do
    case Commanded.aggregate_state(
           Oneiroi.Commanded,
           :"Elixir.Oneiroi.Gaia.Coverage",
           "coverage-" <> coverage_id(household_id, resident_id)
         ) do
      %Coverage{} = c -> c
      _none -> %Coverage{}
    end
  end

  defp coverage_id(household_id, resident_id), do: household_id <> "-" <> resident_id
end
