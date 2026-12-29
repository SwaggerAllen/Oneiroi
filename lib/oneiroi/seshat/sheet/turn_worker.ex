defmodule Oneiroi.Seshat.Sheet.TurnWorker do
  @moduledoc """
  The house's wakes: a sign-up sheet turn's wake and expiry, a mention's
  wake and a digest on the sheet, and the sheet's record (seshat#153 to
  #159); a round-robin turn's wake and expiry (seshat#89); a check-in's
  wake (seshat#75). Each wakes its resident's Oneiroi chat (sunna#51).
  Run once: a wake is a paid turn, so a job orphaned mid-run is not
  retried, and a turn ended already wakes nobody. Each wake marks its
  resident as working in the house while it runs, in the thread it
  names (seshat#90).
  """
  use Oneiroi.Worker, queue: :seshat_household_turns, max_attempts: 1

  alias Oneiroi.Seshat.Household
  alias Oneiroi.Seshat.Sheet.Service
  alias Oneiroi.Seshat.Turns
  alias Oneiroi.Seshat.Workspace

  # A scheduled step queued here before the work line's worker took every
  # one (one release).
  def run(%{"checkin_step" => _} = args), do: Oneiroi.Sunna.scheduled_step(args)

  # A house check-in's wake, the witness's reply in one (seshat#75), or a
  # mention (seshat#86).
  def run(%{"house_wake" => resident_id, "note" => note} = args) do
    Turns.house_working_during(args["household_id"], resident_id, args["thread"], fn ->
      case Oneiroi.Sunna.wake_for_house(
             resident_id,
             note,
             Oneiroi.Actor.new(:job, "house_checkins"),
             args["wake_id"],
             wake_refs: %{thread: args["thread"], reply: args["reply"]}
           ) do
        {:ok, :woken} -> :ok
        {:error, _} = declined -> declined
      end
    end)
  end

  # A round-robin turn's wake and its expiry (seshat#89), a round's or a
  # single turn's, in any space (seshat#122, #124): `household_id` is the
  # space's id.
  def run(%{"household_id" => household_id, "round_turn" => turn_id} = args) do
    turn = Oneiroi.Gaia.round_turn(household_id, turn_id)

    Turns.house_working_during(household_id, turn && turn.resident_id, turn && turn.thread, fn ->
      case Turns.household_rounds_run_turn(household_id, turn_id, args["wake_id"], %{
             post: &post_answer(household_id, &1, &2, &3),
             refused: &refused(household_id, &1, &2, &3, &4),
             # An answer kept after the wait (brain#166) is told the same way.
             kept: &Household.answer_kept(household_id, &1, &2)
           }) do
        # The window closed under her answer (brain#149): kept, and she is told.
        {:kept, turn, text} -> Household.answer_kept(household_id, turn, text)
        other -> other
      end
    end)
  end

  def run(%{"household_id" => household_id, "round_expire" => turn_id}),
    do: Turns.household_rounds_expire(household_id, turn_id)

  # A sheet turn's wake, its expiry, a mention's wake and a digest
  # (gaia#71 to #73, seshat#156, #157), and the sheet's record (seshat#159).
  def run(%{"household_id" => household_id, "sheet_turn" => turn_id} = args) do
    t = Map.get(Oneiroi.Gaia.sheet(household_id).turns, turn_id)

    Turns.house_working_during(household_id, t && t.resident_id, nil, fn ->
      Service.run_turn(household_id, turn_id, args["wake_id"])
    end)
  end

  def run(%{"household_id" => household_id, "sheet_expire" => turn_id}),
    do: Service.expire(household_id, turn_id)

  def run(%{"household_id" => household_id, "sheet_mention" => resident_id} = args) do
    Turns.house_working_during(household_id, resident_id, args["thread"], fn ->
      Service.run_mention(
        household_id,
        resident_id,
        args["thread"],
        args["reply"],
        args["wake_id"]
      )
    end)
  end

  def run(%{"household_id" => household_id, "sheet_digest" => resident_id}) do
    Turns.house_working_during(household_id, resident_id, nil, fn ->
      Service.run_digest(household_id, resident_id)
    end)
  end

  def run(%{"household_id" => household_id, "sheet_render" => _}),
    do: Service.render(household_id)

  # Her turn's answer is her reply (seshat#94, sunna#137): posted under
  # her name in the turn's space, spending the token, as household_reply
  # would have.
  defp post_answer(household_id, turn, text, ref) do
    space = Workspace.space(Workspace.keyed(household_id))

    with {:ok, _decision} <- answer_allowed(household_id, turn, ref, text),
         {:ok, _} = posted <-
           Household.reply(
             Oneiroi.Actor.new(:resident, turn.resident_id),
             turn.thread,
             %{"content" => text},
             space: space,
             turn_ref: ref
           ) do
      _ = Turns.household_rounds_settle(household_id, turn.turn_id)
      _ = Turns.household_rounds_mark_threaded(turn.resident_id, ref, posted)
      posted
    end
  end

  # A post refused (the quota, Scarlett's report #21) is never silence:
  # the turn stays live to its window and she is told, her words with it.
  # The window closed between her answer and its post (brain#149): kept
  # for her, never refused as if the turn were still hers.
  defp refused(household_id, turn, text, %{site: :gaia_rounds_spend_expired}, ref) do
    case Turns.household_rounds_keep_closed(household_id, turn, text, ref) do
      {:kept, turn, kept} -> Household.answer_kept(household_id, turn, kept)
      other -> other
    end
  end

  defp refused(_household_id, turn, text, error, _ref),
    do: Household.answer_refused(turn, text, error)

  defp answer_allowed(household_id, turn, ref, text),
    do: Turns.household_rounds_answer_allowed(household_id, turn.resident_id, ref, text)
end
