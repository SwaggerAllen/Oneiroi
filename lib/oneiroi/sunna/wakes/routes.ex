defmodule Oneiroi.Sunna.Wakes.Routes do
  @moduledoc """
  Where a wake goes (sunna#24, #44, #51, #65): the Oneiroi chat woken for
  the letters her other conversations, her housemates and the platform
  sent it, and its answer sent as the thread's reply; free time woken for
  the letters that answer it; and the chat woken for her household's
  beats and for a house check-in.
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.FreeTime
  alias Oneiroi.Sunna.Schedules
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.Wake
  alias Oneiroi.Sunna.Work

  @doc """
  Wakes the Oneiroi chat for the letters another of the resident's
  conversations sent it (sunna#24): each once, at most
  `SUNNA_LETTER_WAKES_PER_HOUR` wakes an hour, never inside quiet hours
  (the tick asks again after them). The note names each letter's number
  and sender, never its words. A letter from the witness wakes nothing:
  the witness is in that conversation already.
  """
  def wake_for_letters(resident_id, local, quiet, %Actor{} = actor) do
    with false <- Oneiroi.Sunna.Clock.quiet?(local, quiet),
         true <- letter_waits?(resident_id),
         {:ok, row} <- Wake.wake_resident(resident_id),
         {:ok, key} <- Kumbukumbu.main_session(resident_id, row.account_id, actor),
         name = Kumbukumbu.conversation_name(resident_id, key),
         [_ | _] = letters <-
           resident_id
           |> Kumbukumbu.inbox(key)
           |> Enum.filter(&(&1.to_name == name and wakes?(&1))),
         {:ok, [%Events.LettersWoke{numbers: numbers} | _]} <-
           letters_woke(resident_id, letters, actor),
         # What was delivered, held work letters that joined included and
         # any the fallback left held excluded (sunna#168): the note, the
         # reply target and the seal are read over it alone.
         logged <- Wake.log_run(resident_id, "letter", letter_causes(numbers)),
         # Decided once, here (sunna#185): a replay of the same sends,
         # ends and ticks gives the same target.
         answerable = answerable(resident_id, letters, numbers),
         target = reply_target(resident_id, answerable),
         since = Clock.now(),
         # An answer that outlasts the wait answers the letter when its
         # turn ends (brain#166), by the same rule.
         # A turn that failed is recorded failed on the log (sunna/wake#3),
         # and one that crashed or never ran wakes her again (sunna/wakes#4).
         {:ok, answer} <-
           resident_id
           |> Wake.log_fail(
             logged_id(logged),
             Wake.wake(
               resident_id,
               key,
               letters_note(letters, numbers, answerable, target),
               :chat,
               surface_kind: :letters,
               wake_refs: if(target, do: %{letter: target.letter.number}, else: %{}),
               sealed: sealed_parties(letters, numbers),
               recall: letters_recall(letters, numbers),
               late: &answer_letters(resident_id, key, target, &1, since)
             )
           )
           |> retry_letters(resident_id, logged_id(logged), letters, numbers, actor) do
      _ = answer_letters(resident_id, key, target, {:ok, answer}, since)
      :ok
    else
      {:error, _} = failed -> failed
      _nothing_to_wake_for -> :ok
    end
  end

  @doc """
  Wakes free time for the letters addressed to it (sunna#44; the witness,
  2026-11-09: "when you fire off something async, free time queues up
  immediately for the follow up"). The letter's own record names the
  session it answers (`to_session`, a platform answer), or, for a reply,
  the session that sent what it answers (`from_session` of its
  `in_reply_to`); when that is a free-time session, the woken run resumes
  it. A letter with no free-time origin (a brief from the chat, his
  answer to an ask) waits for the next slot as it always has: where those
  go is the witness's open call. Beside the slots, never
  one of them; one run for every letter waiting (the chat's woken set and
  its hourly cap); none inside quiet hours, none while a free-time pass
  runs (its next turn reads them), none when the free-time line is spent.
  """
  def wake_free_time(resident_id, local, quiet, %Actor{} = actor) do
    with false <- Oneiroi.Sunna.Clock.quiet?(local, quiet),
         [_ | _] = letters <- free_time_letters(resident_id),
         {key, [_ | _] = owed} <- origin(resident_id, letters),
         false <- FreeTime.spent?(resident_id),
         false <- pass_underway?(resident_id),
         command = %Commands.WakeForLetters{
           actor: actor,
           at: Clock.now(),
           id: resident_id,
           numbers: Enum.map(owed, & &1.number),
           limit: Config.fetch!(:sunna, :letter_wakes_per_hour)
         },
         {:ok, [%Events.LettersWoke{numbers: numbers} | _]} <-
           Commands.schedule_dispatch_sited(command) do
      woken = Enum.filter(owed, &(&1.number in numbers))
      label = "woken " <> Oneiroi.Sunna.Clock.now_hhmm(local)

      resume_free_time(
        resident_id,
        Oneiroi.Sunna.Clock.local_day(local),
        label,
        key,
        woken,
        actor
      )
    else
      {:error, _} = failed -> failed
      _nothing_to_wake_for -> :ok
    end
  end

  # Letters to Free time no free-time conversation has read yet.
  defp free_time_letters(resident_id) do
    resident_id
    |> Kumbukumbu.envelopes()
    |> Enum.filter(&(&1.to_name == "Free time" and "Free time" not in (&1.read_by || [])))
    |> Enum.sort_by(& &1.number)
  end

  # A free-time pass still going (sunna#96: live, not merely unclosed):
  # the letter joins it, read on its next turn, rather than a second run.
  defp pass_underway?(resident_id),
    do: FreeTime.live?(resident_id, DateTime.add(Clock.now(), -6 * 3600, :second))

  # The free-time session the oldest owed letter belongs to (sunna#44),
  # with every waiting letter that belongs to it; nil when none has a
  # free-time origin.
  defp origin(resident_id, letters) do
    by_number = Map.new(Kumbukumbu.envelopes(resident_id), &{&1.number, &1})

    session = fn l ->
      key = l.to_session || (by_number[l.in_reply_to] && by_number[l.in_reply_to].from_session)
      if key && free_time_session?(resident_id, key), do: key
    end

    case Enum.find_value(letters, session) do
      nil -> nil
      key -> {key, Enum.filter(letters, &(session.(&1) == key))}
    end
  end

  defp free_time_session?(resident_id, key),
    do: Scope.resident(resident_id, fn -> Store.free_time_session?(key) end)

  defp resume_free_time(resident_id, day, label, key, letters, actor) do
    numbers = Enum.map(letters, & &1.number)

    _ =
      Wake.log_run(resident_id, "free_time", [
        %{kind: "run", day: day, label: label} | letter_causes(numbers)
      ])

    additions = Schedules.free_time_surface_additions(resident_id, day, label)

    case Wake.wake(
           resident_id,
           key,
           letters_note(letters, Enum.map(letters, & &1.number)),
           :free_time,
           surface_kind: :free_time,
           surface_additions: additions,
           recall:
             letters_recall(
               Enum.map(letters, &(Kumbukumbu.letter(resident_id, &1.number) || &1)),
               numbers
             )
         ) do
      {:ok, result} ->
        recorded = FreeTime.record_free_time(resident_id, {day, label}, key, nil, actor)
        FreeTime.carry_on(resident_id, key, result, 2, FreeTime.run_of(day, label), additions)
        recorded

      {:error, %{site: _} = e} ->
        FreeTime.record_free_time(resident_id, {day, label}, nil, e, actor)

      {:error, reason} ->
        failure = Error.caught(:sunna_free_time_failed, :sunna_free_time_wake_failed, reason)
        FreeTime.record_free_time(resident_id, {day, label}, nil, failure, actor)
    end
  end

  # The letters' wake recorded (sunna#24, #72): the hourly bound counts
  # a wake carrying a letter from another of her conversations, the only
  # kind that can loop; held by it, the platform's and the house's
  # letters among them still wake her on their own. Her work runs' held
  # letters (sunna#168) join the set by the batch rule, in the schedule's
  # one evaluation; they name a sending conversation, so the fallback,
  # which goes by `from_session` as before, never takes one.
  defp letters_woke(resident_id, letters, actor) do
    {held, today} = Enum.split_with(letters, &Work.letters_held?/1)
    {conversations, others} = Enum.split_with(today, &is_binary(&1.from_session))
    command = letters_command(resident_id, today, conversations != [], actor)

    command =
      if held == [],
        do: command,
        else: %{
          command
          | held: Enum.map(held, &%{number: &1.number, at: &1.sent_at}),
            quiet_line: not Work.letters_turn_running?(resident_id),
            bound: Config.fetch!(:sunna, :work_letter_batch_seconds)
        }

    case Commands.schedule_dispatch_sited(command) do
      {:ok, [%Events.LettersWoke{} | _]} = woke ->
        woke

      _held when others != [] ->
        Commands.schedule_dispatch_sited(letters_command(resident_id, others, false, actor))

      held ->
        held
    end
  end

  defp letters_command(resident_id, letters, capped, actor),
    do: %Commands.WakeForLetters{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      numbers: Enum.map(letters, & &1.number),
      limit: Config.fetch!(:sunna, :letter_wakes_per_hour),
      capped: capped,
      spacing: Config.fetch!(:sunna, :letter_spacing_seconds)
    }

  # Whether any letter a conversation sent waits unread for the one it
  # names, the house and Free time aside (neither is woken): read every
  # minute before anything opens the chat, so a resident with no letters
  # costs one read and opens nothing.
  defp letter_waits?(resident_id) do
    resident_id
    |> Kumbukumbu.envelopes()
    |> Enum.any?(&letter_waiting?/1)
  end

  # One letter, as the pre-check counts it: it wakes, it is addressed
  # somewhere the tick wakes, its addressee's name has not read it, it is
  # not her own copy of a letter to a housemate, and the inbox of the
  # conversation it names would return it by kumbukumbu#44's sender test,
  # read from kumbukumbu's one definition (sunna#211): a conversation's
  # letter to its own name never counts, since no inbox returns it and
  # nothing would ever mark it read.
  @doc false
  # A letter to `coder` is never the chat's: it is held at its step's
  # key and woken by its coder's own watch or the daemon (kumbukumbu#48,
  # #169), and read by that key, so by name it would wait for ever.
  def letter_waiting?(letter),
    do:
      wakes?(letter) and letter.to_name not in ["house", "Free time", "coder"] and
        letter.to_name not in letter.read_by and not Kumbukumbu.sent_to_sibling?(letter) and
        not Kumbukumbu.sent_by?(letter, letter.to_name)

  # A letter another conversation sent wakes the chat (#24), and so does a
  # household watch's poke (sunna#49), and her witness's words in her own
  # threads (seshat#108): the resident asked for it, for a
  # term it set, so a reply in that thread reaches her as one from her
  # own conversations does. A sibling's letter wakes it too (sunna#50):
  # waking is what a letter is for, where a thread mostly does not. And so
  # does the platform's answer to what a conversation asked (sunna#62):
  # research, the oracle, an external copy, a digest the chat asked, each
  # addressed back to its session (`to_session`), as free time's wake
  # already reads them (#44). Before, only a conversation's letter woke
  # the chat, and research #35's answer (2026-11-15) sat unread until the
  # witness asked.
  # A quiet letter wakes nobody (kumbukumbu#98): a forward's receipt is
  # read when she next reads her letters.
  defp wakes?(%{quiet: true}), do: false

  defp wakes?(letter),
    do:
      is_binary(letter.from_session) or is_binary(letter.to_session) or
        letter.from_name in [Kumbukumbu.household_sender(), Kumbukumbu.threads_sender()] or
        Kumbukumbu.from_sibling?(letter)

  defp letter_causes(numbers), do: for(n <- numbers, do: %{kind: "letter", number: n})

  # The witness's call, 2026-11-21 (kumbukumbu#95): a sealed letter
  # between residents still wakes her main chat, but the turn that reads
  # and answers it is captured sealed to the letter's parties, so he sees
  # that it ran, never its words. The parties of the first sealed letter
  # it carries; nil when none is sealed.
  defp sealed_parties(letters, numbers) do
    Enum.find_value(letters, fn l ->
      l.number in numbers and Map.get(l, :sealed) == true and Map.get(l, :parties)
    end)
  end

  # The mail thread a letter wake answers (kumbukumbu#77; the witness,
  # 2026-11-19: "the final message becomes the next mail message's
  # content"): when the letters it carries are one thread's, and its newest
  # came from another of her conversations or from a housemate, the newest
  # is what her answer replies to. Letters of several threads, or from the
  # house, the platform or her witness (who is in this chat already), are
  # answered by her own letter_send or here.
  defp answerable(resident_id, letters, numbers) do
    all = Map.new(Kumbukumbu.envelopes(resident_id), &{&1.number, &1})
    woke = Enum.filter(letters, &(&1.number in numbers))
    roots = woke |> Enum.map(&thread_root(&1, all)) |> Enum.uniq()
    newest = Enum.max_by(woke, & &1.number, fn -> nil end)

    with [root] <- roots,
         %{} <- newest,
         {kind, _words} when kind in ["own", "housemate"] <- Kumbukumbu.letter_origin(newest) do
      %{letter: newest, kind: kind, root: root}
    else
      _no_single_answerable_thread -> nil
    end
  end

  # The reply target (sunna#74, as sunna#185 amends it): the answerable
  # letter, unless a work run sent it and that run has ended, read
  # against her live runs as the port kumbukumbu#136's routing reads
  # answers them (`KUMBUKUMBU_WORK_RUNS`, `Oneiroi.Sunna.work_runs/1`),
  # from its service module: a call to the export from inside is a cycle.
  # A paused or quiet-held run is live. A letter with no run recorded,
  # from any other sender or written before runs were recorded, is a
  # target as before.
  defp reply_target(_resident_id, nil), do: nil

  defp reply_target(resident_id, %{letter: %{run: %{"key" => key}}} = answerable)
       when is_binary(key) do
    if Enum.any?(Work.runs(resident_id), &(&1.key == key)), do: answerable
  end

  defp reply_target(_resident_id, answerable), do: answerable

  defp thread_root(%{in_reply_to: n} = l, all) when is_integer(n) do
    case Map.get(all, n) do
      nil -> l.number
      parent -> thread_root(parent, all)
    end
  end

  defp thread_root(l, _all), do: l.number

  # Her closing message, sent as the reply, unless she replied in the
  # thread herself during the wake; a send refused comes back to her
  # chat with her words and why, never lost. The one closing-text rule
  # (sunna#137), mail's target its own.
  defp answer_letters(_resident_id, _key, nil, _answer, _since), do: :ok

  defp answer_letters(resident_id, key, target, answer, since) do
    # The wake's own turn (kumbukumbu#134): its ledger, reads included, is
    # what the delivery check reads, and its labels are the letter's.
    ref = wake_turn(answer)

    _ =
      Wake.closing_settle(answer, %{
        already?: fn ->
          replied_in_thread?(resident_id, key, target, since) or
            rested_in_thread?(resident_id, key, target, since)
        end,
        post: &send_reply(resident_id, key, target, written(resident_id, key, ref, &1)),
        refused: &reply_refused(resident_id, key, target, written(resident_id, key, ref, &1), &2)
      })

    :ok
  end

  defp wake_turn({:ok, %{turn_ref: ref}}) when is_binary(ref), do: ref
  defp wake_turn(_answer), do: nil

  # Her words with the labels her turn writes them under (kumbukumbu#112,
  # #134), by the wake port's reading of the turn; a port that cannot
  # read it leaves them to the write's default, her conversation's
  # current domain or the common room. Never none.
  defp written(resident_id, key, ref, text) do
    port = Config.fetch!(:sunna, :wake)

    labels =
      if is_binary(ref) and Code.ensure_loaded?(port) and
           function_exported?(port, :written_labels, 4),
         do: port.written_labels(resident_id, key, ref, text)

    %{text: text, turn_ref: ref, labels: labels}
  end

  defp replied_in_thread?(resident_id, key, target, since) do
    all = Map.new(Kumbukumbu.envelopes(resident_id), &{&1.number, &1})

    Enum.any?(Map.values(all), fn l ->
      l.from_session == key and DateTime.compare(l.sent_at, since) != :lt and
        is_integer(l.in_reply_to) and thread_root(l, all) == target.root
    end)
  end

  # She read and left the thread without a reply (kumbukumbu#78; Lily's
  # letter #1383): a letter_rest in this wake on a letter of the thread.
  defp rested_in_thread?(resident_id, key, target, since) do
    all = Map.new(Kumbukumbu.envelopes(resident_id), &{&1.number, &1})

    ["letter_rest", "letter"]
    |> Enum.flat_map(&Kumbukumbu.tool_calls_after(resident_id, key, &1, since))
    |> Enum.any?(fn call ->
      with [args, result] <- String.split(call, " -> ", parts: 2),
           true <- rest_call?(args),
           true <- String.starts_with?(result, "Rested"),
           [_, n] <- Regex.run(~r/"in_reply_to"\s*:\s*(\d+)/, args),
           %{} = l <- all[String.to_integer(n)] do
        thread_root(l, all) == target.root
      else
        _other -> false
      end
    end)
  end

  defp rest_call?("letter_rest(" <> _args), do: true
  defp rest_call?("letter(" <> args), do: Regex.match?(~r/"action"\s*:\s*"rest"/, args)
  defp rest_call?(_other), do: false

  defp send_reply(resident_id, key, %{kind: "own", letter: l}, words),
    do:
      Kumbukumbu.send_letter(
        resident_id,
        key,
        Map.merge(words, %{to: l.from_name, in_reply_to: l.number}),
        Actor.new(:resident, resident_id)
      )

  defp send_reply(resident_id, key, %{kind: "housemate", letter: l}, %{text: text} = words) do
    with {:ok, me} <- AgathosDaimon.fetch(resident_id),
         {:ok, sibling} <- AgathosDaimon.fetch(l.link["resident_id"]),
         # Her answer leaves the dyad: the turn's context is asked first
         # (kumbukumbu/domains#14), and a refusal comes back to her as reply_refused.
         {:ok, _decision} <-
           Kumbukumbu.delivery_check(
             resident_id,
             key,
             words.turn_ref,
             Kumbukumbu.audience("person", "resident:" <> sibling.id),
             # Held back, her words are reviewed (kumbukumbu#82).
             text
           ) do
      Kumbukumbu.send_sibling_letter(
        me,
        key,
        sibling,
        Map.put(words, :in_reply_to, l.number),
        Actor.new(:resident, resident_id)
      )
    else
      {:error, %{kind: :kumbukumbu_withheld_by_policy}} = withheld -> withheld
      _gone -> {:error, Error.new(:sunna_letter_reply_failed, :sunna_letter_reply_no_housemate)}
    end
  end

  defp reply_refused(resident_id, key, %{letter: l}, %{text: text} = words, error) do
    # The kind's meaning says what a letter must be. A remedy is about
    # addressing, which a reply's refusal is not, except a reply refused
    # because its run ended (kumbukumbu#145): that refusal is about where
    # the letter is addressed, so its head gives the kind's remedy, read
    # from the error as the meaning is, in place of advice to make the
    # send just refused (sunna#185).
    why = Map.get(error, :meaning) || Map.get(error, :remedy) || "it was refused"

    head =
      "Your answer to letter ##{l.number} could not be sent as its reply: #{String.trim_trailing(why, ".")}. " <>
        advice(error, l.number)

    # Her words ride along, with their labels (kumbukumbu#134); words too
    # long for a letter (the likeliest refusal) would sink it too, so then
    # it names where they are kept. A reply refused because its run had
    # ended (kumbukumbu#145) comes back quiet (sunna#185): her own words
    # would otherwise wake her. Every other refusal wakes as it did.
    provenance =
      words
      |> Map.take([:turn_ref, :labels])
      |> Map.merge(quiet_return(error))

    with {:error, _} <-
           Kumbukumbu.letter_to_session(
             resident_id,
             key,
             head <> " What you said, kept here so it is not lost:\n\n" <> text,
             Actor.platform(),
             provenance
           ),
         do:
           Kumbukumbu.letter_to_session(
             resident_id,
             key,
             head <>
               " What you said is too long to copy here; it is your last message in this chat.",
             Actor.platform(),
             provenance
           )
  end

  @doc false
  def advice(%{kind: :kumbukumbu_letter_run_ended, remedy: remedy}, _number)
      when is_binary(remedy),
      do: sentence(remedy)

  def advice(_error, number),
    do: "letter (action: send) with in_reply_to: #{number} sends it yourself."

  # The registry's words as a sentence: first letter up, one full stop.
  defp sentence(words) do
    {first, rest} = words |> String.trim() |> String.trim_trailing(".") |> String.split_at(1)
    String.upcase(first) <> rest <> "."
  end

  defp quiet_return(%{kind: :kumbukumbu_letter_run_ended}), do: %{quiet: true}
  defp quiet_return(_error), do: %{}

  defp letters_note(letters, numbers, answerable, target),
    do: letters_note(letters, numbers) <> reply_line(target) <> ended_line(answerable, target)

  # The letter whose run has ended (sunna#185): named, with no reply line
  # and no promise of a send.
  defp ended_line(%{letter: l}, nil) do
    {_kind, from} = Kumbukumbu.letter_origin(l)

    "\n\nLetter ##{l.number} (from #{from}) came from a work run that has ended: your answer stays in this chat, and nothing you say here is sent to it."
  end

  defp ended_line(_answerable, _target), do: ""

  @doc false
  def reply_line(nil), do: ""

  def reply_line(%{letter: l}) do
    {_kind, from} = Kumbukumbu.letter_origin(l)

    "\n\nYour answer here is your reply to letter ##{l.number} (from #{from}), sent in its thread under your name: your last message of this wake, and only it. Not sent by this: anything before it, what you write while calling tools, tools' output. A letter (action: send) of your own goes as you send it; send one in this thread yourself and nothing here is sent. To leave the thread without a reply, letter (action: rest) with in_reply_to: #{l.number}: nothing is sent, and what you say stays here."
  end

  # A letter to a run that had ended, delivered here (kumbukumbu#138),
  # cites the task and activity it was meant for.
  defp meant_for(l) do
    case Kumbukumbu.letter_meant_for(l) do
      nil -> ""
      words -> ", " <> words
    end
  end

  # A letter wake's recall text (kumbukumbu#249): the woken letters' own
  # words, never the note's; a sealed letter's are left out, since the
  # turn's retrieval record carries what each paragraph queried.
  defp letters_recall(letters, numbers) do
    letters
    |> Enum.filter(&(&1.number in numbers and Map.get(&1, :sealed) != true))
    |> Enum.map(&Map.get(&1, :text))
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n\n")
  end

  defp letters_note(letters, numbers) do
    listed =
      letters
      |> Enum.filter(&(&1.number in numbers))
      |> Enum.map_join(", ", fn l ->
        "##{l.number} from #{elem(Kumbukumbu.letter_origin(l), 1)}" <>
          if(l.in_reply_to, do: " (in reply to ##{l.in_reply_to})", else: "") <>
          meant_for(l)
      end)

    Nisaba.render_prompt!("letters_wake", %{letters: listed})
  end

  @doc """
  Wakes a resident's Oneiroi chat for her household (sunna#51): a sheet
  turn, a mention on the sheet or the sheet's digest, with the
  household's note, billed as the chat is. Declined, with nothing called,
  for a resident who is not active or is inside her quiet hours: the
  household's clock does not override her own. Answers the wake's
  captured turn. `opts`: `late:` and `answer_by:`, as `Call.wake/5`
  takes them (brain#166), and `before_read:`, a function called after
  the declines and before the read mark, whose refusal stops the wake
  unread (a sheet turn's delivery, gaia#73).
  """
  def wake_for_household(resident_id, note, %Actor{} = actor, wake_id \\ nil, opts \\ []) do
    {before_read, opts} = Keyword.pop(opts, :before_read)

    with {:ok, %{state: "active", admission: admission}} when admission in ["open", nil] <-
           Wake.wake_resident(resident_id),
         false <-
           Oneiroi.Sunna.Clock.quiet?(
             Schedules.local_now(resident_id),
             household_quiet(resident_id)
           ),
         :ok <- before_read(before_read),
         # Its note goes into her turn now: the wake's read mark (sunna#71).
         _ <- Wake.log_read(resident_id, wake_id),
         # Failed past the read mark: recorded failed (sunna/wake#3).
         {:ok, answer} <-
           Wake.log_fail(resident_id, wake_id, wake_main_answer(resident_id, note, actor, opts)) do
      {:ok, answer}
    else
      {:error, _} = failed ->
        failed

      true ->
        {:error,
         Error.new(:sunna_household_wake_declined, :sunna_household_wake_quiet,
           resident_id: resident_id
         )}

      _not_active ->
        {:error,
         Error.new(:sunna_household_wake_declined, :sunna_household_wake_inactive,
           resident_id: resident_id
         )}
    end
  end

  defp before_read(nil), do: :ok
  defp before_read(fun) when is_function(fun, 0), do: fun.()

  @doc """
  Wakes a resident's main chat for her turn in a succession's workspace
  thread (sunna/wakes#3): a round's turn or a single turn on a step thread,
  billed as a succession's wake is, her context assembled whole and her
  words to the workspace's `audience` decided as written. Her quiet hours do not hold it, as no
  succession's wake was ever held by them; a resident not active or not
  open is declined by name. Answers the wake's captured turn. `opts` as
  `wake_for_household/5`'s.
  """
  def wake_for_succession(
        resident_id,
        note,
        audience,
        %Actor{} = actor,
        wake_id \\ nil,
        opts \\ []
      ) do
    with {:ok, %{state: "active", admission: admission}} when admission in ["open", nil] <-
           Wake.wake_resident(resident_id),
         _ <- Wake.log_read(resident_id, wake_id),
         {:ok, row} <- Wake.wake_resident(resident_id),
         {:ok, key} <- Kumbukumbu.main_session(resident_id, row.account_id, actor) do
      Wake.log_fail(
        resident_id,
        wake_id,
        Wake.wake(
          resident_id,
          key,
          note,
          :succession,
          [audience: audience, surface_kind: :succession] ++ opts
        )
      )
    else
      {:error, _} = failed ->
        failed

      _not_active ->
        {:error,
         Error.new(:sunna_household_wake_declined, :sunna_succession_wake_inactive,
           resident_id: resident_id
         )}
    end
  end

  @doc """
  Wakes a resident's Oneiroi chat for a house check-in (sunna#65): the
  shared workspace's, so her quiet hours, which keep what reaches her
  witness, do not hold it (the witness, 2026-11-16). Declined only for a
  resident not active, or not yet open to the house (agathos-daimon#46).
  `opts`: `before_read:`, as `wake_for_household/5` takes it.
  """
  def wake_for_house(resident_id, note, %Actor{} = actor, wake_id \\ nil, opts \\ []) do
    with {:ok, %{state: "active", admission: admission}} when admission in ["open", nil] <-
           Wake.wake_resident(resident_id),
         :ok <- before_read(Keyword.get(opts, :before_read)),
         _ <- Wake.log_read(resident_id, wake_id),
         # Failed past the read mark: recorded failed (sunna/wake#3).
         :ok <-
           Wake.log_fail(
             resident_id,
             wake_id,
             Wake.wake_main(
               resident_id,
               note,
               actor,
               [surface_kind: :checkin] ++ Keyword.take(opts, [:wake_refs, :recall])
             )
           ) do
      {:ok, :woken}
    else
      {:error, _} = failed ->
        failed

      _not_active ->
        {:error,
         Error.new(:sunna_household_wake_declined, :sunna_house_wake_inactive,
           resident_id: resident_id
         )}
    end
  end

  # A letter wake whose turn crashed or never ran (sunna/wakes#4): its
  # letters with a retry left wake her again once their wait is out; one
  # whose last try this was stays woken, and the conversation that sent
  # it is told. Answers the wake's result as it was given.
  defp retry_letters({:error, reason} = failed, resident_id, wake_id, letters, numbers, actor) do
    if Wake.retry?(reason) do
      retries = Config.fetch!(:sunna, :letter_wake_retries)

      command = %Commands.FailLettersWake{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        wake_id: wake_id,
        numbers: numbers,
        delays: for(n <- 1..retries//1, do: Wake.retry_seconds(n))
      }

      case Commands.schedule_dispatch_sited(command) do
        {:ok, [%Events.LettersWakeFailed{numbers: all, retried: retried} | _]} ->
          given_up = Enum.filter(letters, &(&1.number in all and &1.number not in retried))
          _ = undelivered(resident_id, given_up, retries + 1, reason)
          failed

        _nothing ->
          failed
      end
    else
      failed
    end
  end

  defp retry_letters(woken, _resident_id, _wake_id, _letters, _numbers, _actor), do: woken

  # Each conversation that sent a letter whose last try failed is told
  # (sunna/wakes#4), once for its letters, by a platform letter: one of
  # hers, or a housemate's under her own numbers. The platform's, the
  # household watch's and her threads' letters have no conversation to
  # tell; the failed wakes on the log are their record.
  defp undelivered(_resident_id, [], _tries, _reason), do: :ok

  defp undelivered(resident_id, letters, tries, reason) do
    letters
    |> Enum.map(&sender(resident_id, &1))
    |> Enum.reject(&is_nil/1)
    |> Enum.group_by(fn {to, key, _number, _whose} -> {to, key} end)
    |> Enum.each(fn {{to, key}, sent} ->
      {_, _, _, whose} = hd(sent)

      text =
        Nisaba.render_prompt!("letters_wake_undelivered", %{
          letters: Enum.map_join(sent, ", ", fn {_, _, n, _} -> "##{n}" end),
          chat: whose,
          tries: tries,
          failure: failure_words(reason)
        })

      case Kumbukumbu.letter_to_session(to, key, text, Actor.platform()) do
        {:ok, _} -> :ok
        {:error, e} -> Logger.warning("letter wake's sender not told: #{inspect(e)}")
      end
    end)
  end

  # Who sent a letter, as the conversation to tell: her own, or a
  # housemate's, by the number her copy of it carries.
  defp sender(resident_id, %{from_session: key} = l) when is_binary(key),
    do: {resident_id, key, l.number, "your Oneiroi chat"}

  defp sender(resident_id, %{link: %{"direction" => "from", "resident_id" => from, "number" => n}})
       when is_binary(from) and is_integer(n) do
    with %{from_session: key} when is_binary(key) <- Kumbukumbu.letter(from, n),
         {:ok, %{name: name}} <- AgathosDaimon.fetch(resident_id) do
      {from, key, n, "#{name}'s Oneiroi chat"}
    else
      _no_conversation -> nil
    end
  end

  defp sender(_resident_id, _letter), do: nil

  defp failure_words(%{kind: kind, meaning: meaning}) when is_binary(meaning),
    do: "#{meaning} (#{kind})"

  defp failure_words(%{kind: kind}), do: to_string(kind)
  defp failure_words(other), do: inspect(other, limit: 5, printable_limit: 200)

  defp logged_id({:ok, wake_id}), do: wake_id
  defp logged_id(_unlogged), do: nil

  defp household_quiet(resident_id) do
    case Schedules.settings(resident_id) do
      %{quiet_from: from, quiet_to: to} when is_binary(from) and is_binary(to) ->
        %{from: from, to: to}

      _none ->
        nil
    end
  end

  # The wake and what it answered (the captured turn): a beat's turn
  # reads it to see whether she said or did anything (seshat#88).
  defp wake_main_answer(resident_id, note, actor, opts) do
    with {:ok, row} <- Wake.wake_resident(resident_id),
         {:ok, key} <- Kumbukumbu.main_session(resident_id, row.account_id, actor) do
      # Its answer goes to the house: her context is assembled whole and
      # her words to the house are decided as written (kumbukumbu/domains#16).
      # The brain resolves which house; this system does not know it.
      Wake.wake(resident_id, key, note, :chat, [audience: :household] ++ opts)
    end
  end
end
