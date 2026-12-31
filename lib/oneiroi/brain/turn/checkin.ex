defmodule Oneiroi.Brain.Turn.Checkin do
  @moduledoc """
  The parts of a check-in's note the brain reads (sunna#28): each a short
  section from records, read when the check-in fires, with no model call.
  A part with nothing to report says so in a line, so a checked box is
  never silently empty. The words are the records' own (the plan rows are
  hers, a letter is named by number and sender, never quoted).
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Bookmarks
  alias Oneiroi.Brain.NeedsYou
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.Sunna

  @row_chars 300

  @doc "The text of one part, or nil for a key the brain does not read."
  @spec part(String.t(), String.t()) :: String.t() | nil
  def part(resident_id, "plan"), do: plan(resident_id)
  def part(resident_id, "free_time"), do: free_time(resident_id)
  def part(resident_id, "research"), do: research(resident_id)
  def part(resident_id, "letters"), do: letters(resident_id)
  def part(resident_id, "needs_you"), do: needs_you(resident_id)
  def part(resident_id, "digest"), do: digest(resident_id)
  def part(_resident_id, _key), do: nil

  @doc "As part/2, with the tool names that write, for the parts that read receipts (rounds, sunna#39)."
  @spec part(String.t(), String.t(), (String.t(), String.t() -> String.t() | nil)) ::
          String.t() | nil
  def part(resident_id, "rounds", writes), do: rounds(resident_id, writes)
  def part(resident_id, key, _writes), do: part(resident_id, key)

  # The rounds of the last day (sunna#39): when each fired and what left
  # it, in the platform's words, never the round's own.
  defp rounds(resident_id, writes) do
    since = DateTime.add(Clock.now(), -1, :day)

    case Bookmarks.rounds_since(resident_id, since, writes) do
      [] ->
        "# Rounds\n\nNo round in the last day."

      rounds ->
        lines =
          Enum.map(rounds, fn
            %{outcome: "ran", did: []} = r ->
              "- #{r.day} #{r.slot}: ran; nothing left it"

            %{outcome: "ran"} = r ->
              "- #{r.day} #{r.slot}: ran; left it: " <> Enum.map_join(r.did, "; ", & &1.tool)

            r ->
              "- #{r.day} #{r.slot}: #{r.outcome}"
          end)

        Enum.join(["# Rounds\n\nThe last day's rounds:" | lines], "\n")
    end
  end

  defp plan(resident_id) do
    %{day: day} = Sunna.today(resident_id)

    rows =
      case Seshat.journal_day(resident_id, day) do
        %{entries: entries} -> entries
        nil -> []
      end

    plans = Enum.filter(rows, &(&1.kind == "plan"))
    todos = Enum.filter(rows, &(&1.kind == "todo" and is_nil(&1.done_at)))

    if plans == [] and todos == [] do
      "# Today's plan\n\nNo plan written for #{day}, and no open todos."
    else
      lines =
        Enum.map(plans ++ todos, &"- #{&1.kind} ##{&1.number}: #{cut(&1.summary || &1.text)}")

      Enum.join(["# Today's plan\n\nFrom your journal for #{day}:" | lines], "\n")
    end
  end

  # Today's standing slots, a line each, then the slots missed since
  # yesterday that no line above shows (sunna/free_time#3). A slot whose
  # due instant has come with nothing recorded is never called missed:
  # only a row is a miss.
  defp free_time(resident_id) do
    today = Sunna.today(resident_id)
    now = Clock.now()

    slots =
      case today.free_times do
        [] ->
          "# Free time\n\nNo free time is set."

        slots ->
          Enum.join(
            ["# Free time\n\nToday's slots:" | Enum.map(slots, &slot_line(&1, now))],
            "\n"
          )
      end

    shown = MapSet.new(today.free_times, &{today.day, &1.time})

    case resident_id
         |> Sunna.free_time_missed(2)
         |> Enum.reject(&MapSet.member?(shown, {&1.day, &1.slot}))
         |> Enum.sort_by(&{DateTime.to_unix(&1.at, :microsecond), &1.slot}) do
      [] ->
        slots

      missed ->
        slots <>
          "\n\nMissed since yesterday: " <> Enum.map_join(missed, "; ", &missed_item/1) <> "."
    end
  end

  defp slot_line(%{time: time, today: nil, due: due}, now) do
    if DateTime.compare(due, now) == :gt,
      do: "- #{time}: still ahead",
      else: "- #{time}: due, nothing recorded yet"
  end

  defp slot_line(%{time: time, today: outcome}, _now), do: "- #{time}: #{outcome}"

  # `2026-12-25 16:00 (one-off; it began, and no end was recorded)`.
  defp missed_item(%{day: day, slot: slot, outcome: outcome}) do
    {time, once} =
      case slot do
        "once " <> time -> {time, ["one-off"]}
        time -> {time, []}
      end

    why =
      case outcome do
        "missed: " <> reason -> [reason]
        _missed -> []
      end

    case once ++ why do
      [] -> "#{day} #{time}"
      notes -> "#{day} #{time} (#{Enum.join(notes, "; ")})"
    end
  end

  defp research(resident_id) do
    since = DateTime.add(Clock.now(), -1, :day)
    rows = Seshat.researches(resident_id, [])
    open = Enum.count(rows, &(&1.status == "open"))

    settled =
      Enum.filter(rows, &(&1.settled_at && DateTime.compare(&1.settled_at, since) == :gt))

    lines =
      Enum.map(settled, fn r ->
        where = if r.path, do: " (#{r.path})", else: ""
        "- ##{r.number} #{r.status}#{where}: #{cut(r.question)}"
      end)

    head =
      "# Research\n\n#{open} open. Settled since yesterday: #{if lines == [], do: "none", else: length(lines)}."

    Enum.join([head | lines], "\n")
  end

  @doc false
  # The letters part: who wrote, by number, and how to read them.
  def letters_words(waiting) do
    lines = Enum.map(waiting, &"- ##{&1.number} from #{&1.from_name}")

    Enum.join(
      [
        "# Letters\n\n#{length(waiting)} waiting for this chat; letter (action: \"inbox\") reads them."
        | lines
      ],
      "\n"
    )
  end

  defp letters(resident_id) do
    with {:ok, row} <- Oneiroi.AgathosDaimon.fetch(resident_id),
         {:ok, key} <-
           Kumbukumbu.main_session(resident_id, row.account_id, Actor.platform()) do
      case Kumbukumbu.inbox(resident_id, key) do
        [] ->
          "# Letters\n\nNone waiting for this chat."

        waiting ->
          letters_words(waiting)
      end
    else
      _absent -> nil
    end
  end

  # The same list the Inbox reads (brain#65), counted by kind; the
  # notifications question is his devices', not hers to count (brain#76).
  defp needs_you(resident_id) do
    head = "# Waiting on the person who looks after you\n\n"

    # A backlog step is counted once in the house (brain#161); a task's
    # notice is never counted (brain#174).
    case Enum.filter(
           NeedsYou.list(resident_id),
           &(&1.kind != NeedsYou.notifications_kind() and NeedsYou.queue_rings?(&1) and
               &1.counted != false)
         ) do
      [] ->
        head <> "Nothing."

      entries ->
        lines =
          entries
          |> Enum.frequencies_by(& &1.kind)
          |> Enum.sort()
          |> Enum.map_join("\n", fn {kind, n} -> "- #{n} #{waiting_label(kind)}" end)

        head <> lines
    end
  end

  defp waiting_label("provider_credits"), do: "OpenRouter top-up (turns refused for credit)"
  defp waiting_label("turn_failed"), do: "failed turn(s) to look at"
  defp waiting_label("reply_to_approve"), do: "reply draft(s) to approve"
  defp waiting_label("reply_to_send"), do: "approved reply(s) to send"
  defp waiting_label("ask"), do: "ask(s) to answer"
  defp waiting_label("piece_to_review"), do: "piece(s) to review"
  defp waiting_label("piece_not_drafted"), do: "piece(s) the reader couldn't draft"
  defp waiting_label("piece_to_publish"), do: "drafted piece(s) to publish"
  defp waiting_label("plugin_proposal"), do: "plugin proposal(s) of hers to answer"
  defp waiting_label("kind_gate_proposal"), do: "kind gate proposal(s) of hers to answer"
  defp waiting_label("theme_proposal"), do: "theme proposal(s) of hers to answer"
  defp waiting_label("activity"), do: "house queue step(s) of his ready"
  defp waiting_label("contract_to_answer"), do: "agreement version(s) to answer"
  defp waiting_label("checkin_missed"), do: "missed check-in(s) to look at"
  defp waiting_label("remote_public"), do: "public remote(s) to look at"
  # A kind added to his list after this line was written is named by its
  # kind, never a crash (brain#115; the witness, 2026-11-24: three house
  # check-ins in a row reached neither resident, the note raising on
  # "activity" before either wake was sent).
  defp waiting_label(kind), do: "#{String.replace(kind, "_", " ")}(s)"

  # The one part that does something: it asks the reader for a digest
  # from the chat (seshat#40), whose letter wakes the chat when it lands.
  @doc "Whether a digest is open: asked and neither compiled nor failed (sunna#61)."
  @spec digest_pending?(String.t()) :: boolean()
  def digest_pending?(resident_id), do: Seshat.digests(resident_id, status: "open") != []

  # The check-in waited on its digest (sunna#61): one the check-in asked
  # and that settled within the wait is what the note carries, path and
  # count, for her to open when she chooses; otherwise it asks, as before.
  @settled_within_s 3_600

  defp digest(resident_id) do
    if Oneiroi.AgathosDaimon.switch_on?(resident_id, "digests"),
      do: settled_digest(resident_id) || ask_digest(resident_id),
      else:
        "# Digest\n\nDigests are switched off in your agreement with your witness, so none was asked."
  end

  defp settled_digest(resident_id) do
    case Seshat.digests(resident_id, []) do
      [%{asked_by: "job", settled_at: %DateTime{} = at} = d | _]
      when d.status in ["answered", "failed"] ->
        if DateTime.diff(Clock.now(), at, :second) <= @settled_within_s, do: settled(d)

      _none ->
        nil
    end
  end

  @doc false
  def settled(%{status: "answered"} = d),
    do:
      "# Digest\n\nDigest ##{d.number} is in: #{d.path}, #{d.items || 0} item(s). library (action: \"read\") opens it when you choose to."

  def settled(%{status: "failed"} = d),
    do:
      "# Digest\n\nDigest ##{d.number} failed: #{cut(d.reason)}. digest (action: \"ask\") asks again."

  defp ask_digest(resident_id) do
    with {:ok, row} <- Oneiroi.AgathosDaimon.fetch(resident_id),
         {:ok, key} <- Kumbukumbu.main_session(resident_id, row.account_id, Actor.platform()),
         {:ok, n, state} <-
           Seshat.ask_digest(resident_id, key, Actor.new(:job, "sunna_checkin")) do
      said =
        if state == :asked,
          do: "Asked of the reader as digest ##{n}",
          else: "Digest ##{n} was already asked and is not compiled yet"

      "# Digest\n\n#{said}; it lands under feeds/digests/ and a letter waits in your free time's inbox when it is compiled." <>
        stalled(resident_id, n)
    else
      _failed -> ask_again()
    end
  end

  @doc false
  def ask_again,
    do:
      "# Digest\n\nCould not be asked of the reader just now; digest (action: \"ask\") asks again."

  # A digest open past a day is stuck, not slow (seshat#73): the reader
  # answers within minutes when it runs. Said as a line both of them read,
  # so nobody has to trip over it, as digest #7 was, five days on.
  defp stalled(resident_id, n) do
    case Enum.find(Seshat.digests(resident_id, status: "open"), &(&1.number == n)) do
      %{asked_at: %DateTime{} = at} ->
        days = DateTime.diff(Clock.now(), at, :day)

        if days >= 1,
          do:
            "\n\nDigest ##{n} has been open since #{Date.to_iso8601(DateTime.to_date(at))}, #{days} day(s): the reader has not compiled it. That is a stall, not a delay; the reader on your witness's machine needs looking at.",
          else: ""

      _not_open ->
        ""
    end
  end

  defp cut(text) do
    text = text |> to_string() |> String.replace(~r/\s+/, " ") |> String.trim()
    if String.length(text) > @row_chars, do: String.slice(text, 0, @row_chars) <> "…", else: text
  end
end
