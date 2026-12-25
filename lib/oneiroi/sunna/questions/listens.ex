defmodule Oneiroi.Sunna.Questions.Listens do
  @moduledoc """
  A step listening for named arrivals, and the answers nobody listens
  for (sunna#216).

  **The listen.** `listen/5`: her own active step in her household's
  queue, she herself and never her Claude Code, names what it waits for
  (research and oracle questions by number, an external source with a
  fetch outstanding, a reply to a letter of hers) and a deadline from an
  hour to a week, or `SUNNA_LISTEN_HOURS`. A listen that could never be
  satisfied is refused naming why, one bad event refusing it all. The
  caller reads the requests' state, which lives in Seshat, and passes it
  in (`events`); this module reads the letters.

  **An arrival** (`landed/2`, a job a few seconds after a letter is
  written): the first letter after the listen began, by its deadline,
  that one of its events names. It ends the listen (`EndListen`, the
  aggregate's one end), and `ListenWakes` delivers it by sunna#189's one
  destination.

  **The deadline** (`deadline/2`, a job at the deadline, and `sweep/0`,
  at boot and on each tick): an arrival sent by the deadline that no
  job has folded yet still wins; otherwise the step is blocked with the
  platform's reason, and `ListenWakes` writes the one timeout notice.

  **The fallback** (`landed/2` again): an answer of the four kinds
  (kumbukumbu#140) that no listen names, landing at a house task's open
  work session with no live run, goes to her actionable step there (a run
  now, or waiting in the session) with no notice; with none, its one
  late-answer notice goes to her chat as it lands (kumbukumbu#141's key,
  so the release writes no second).
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Assignee
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Questions.LateAnswers
  alias Oneiroi.Sunna.Queue.Task.Listening
  alias Oneiroi.Sunna.QueueCommands, as: C
  alias Oneiroi.Sunna.QueueReads
  alias Oneiroi.Sunna.QueueRules, as: R
  alias Oneiroi.Sunna.QueueStore, as: S
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.TaskMoves
  alias Oneiroi.Sunna.WakeCall
  alias Oneiroi.Sunna.Wakes.TaskWakes

  @actor Actor.platform()
  @kinds %{
    "research" => "research",
    "oracle" => "oracle question",
    "external" => "external source"
  }

  # ---- the listen ----

  @doc """
  Sets her step listening (sunna#216). `attrs`: `events`, each
  `%{kind, number, request}` with `request` the asked question's or
  source's row as the caller read it (`status`, `reason`, `asked_at`),
  nil when she has none of that number; `hours` the deadline, or nil for
  `SUNNA_LISTEN_HOURS`. `on_task` dispatches the command as the queue's
  other moves do. Returns `{:ok, listen}` with its id and deadline.
  """
  def listen(household_id, task, act, attrs, %Actor{} = actor, on_task) do
    now = Clock.now()

    with :ok <- house(household_id, actor),
         {:ok, seconds} <- seconds(Map.get(attrs, :hours)),
         {:ok, events} <- events(actor.id, List.wrap(Map.get(attrs, :events))) do
      id = Ecto.UUID.generate()
      deadline = DateTime.add(now, seconds, :second)

      command = %C.ListenActivity{
        actor: actor,
        at: now,
        id: household_id,
        task: task,
        act: act,
        listen: id,
        events: events,
        deadline_at: deadline
      }

      with :ok <- on_task.(command), do: {:ok, %{id: id, deadline_at: deadline, events: events}}
    end
  end

  # Her household's queue alone: a succession workspace's queue, and any
  # other, has no listening (sunna#216).
  defp house(household_id, %Actor{kind: :resident, id: id}) do
    case Gaia.resident_household(id) do
      %{id: ^household_id} -> :ok
      _other -> {:error, Error.new(:sunna_queue_listen_not_house, :sunna_queue_listen_not_house)}
    end
  end

  defp house(_household_id, _actor),
    do: {:error, Error.new(:sunna_queue_listen_not_hers, :sunna_queue_listen_not_resident)}

  # An hour to a week; none named, the setting.
  defp seconds(nil), do: {:ok, Config.fetch!(:sunna, :listen_hours) * 3_600}

  defp seconds(hours) when is_number(hours) do
    {shortest, longest} = Listening.bounds()
    s = round(hours * 3_600)

    if s >= shortest and s <= longest,
      do: {:ok, s},
      else: {:error, Error.new(:sunna_queue_listen_deadline, :sunna_queue_listen_hours_bounds)}
  end

  defp seconds(_other),
    do: {:error, Error.new(:sunna_queue_listen_deadline, :sunna_queue_listen_hours_shape)}

  # Each event checked in order, the first refusal refusing the listen
  # whole, naming it (sunna#216).
  defp events(_resident_id, []),
    do: {:error, Error.new(:sunna_queue_listen_event, :sunna_queue_listen_none_named)}

  defp events(resident_id, given) do
    letters = Kumbukumbu.envelopes(resident_id)

    Enum.reduce_while(given, {:ok, []}, fn e, {:ok, acc} ->
      case event(resident_id, e, letters) do
        {:ok, recorded} -> {:cont, {:ok, acc ++ [recorded]}}
        {:error, _} = refused -> {:halt, refused}
      end
    end)
  end

  defp event(_resident_id, e, letters) do
    kind = R.get(e, :kind)
    n = R.get(e, :number)

    cond do
      kind == "digest" ->
        {:error,
         Error.new(:sunna_queue_listen_event, :sunna_queue_listen_digest, named: "a digest")}

      kind not in ["research", "oracle", "external", "reply"] or not is_integer(n) ->
        {:error,
         Error.new(:sunna_queue_listen_event, :sunna_queue_listen_event_shape,
           named: inspect(kind)
         )}

      kind == "reply" ->
        reply(n, letters)

      true ->
        request(kind, n, R.get(e, :request), letters)
    end
  end

  defp request(kind, n, nil, _letters),
    do:
      {:error,
       Error.new(:sunna_queue_listen_no_request, :sunna_queue_listen_no_request,
         named: what(kind, n)
       )}

  defp request("external", n, req, _letters) do
    if R.get(req, :status) == "asked",
      do: {:ok, %{"kind" => "external", "number" => n, "asked_at" => iso(R.get(req, :asked_at))}},
      else:
        {:error,
         Error.new(:sunna_queue_listen_no_fetch, :sunna_queue_listen_no_fetch,
           named: what("external", n)
         )}
  end

  # A question already settled, answered or failed, or whose answer
  # letter has landed at any key, read or unread, is never an arrival:
  # refused naming the settlement and the letter.
  defp request(kind, n, req, letters) do
    status = R.get(req, :status)
    landed = answer_letter(letters, kind, n)

    cond do
      status in ["answered", "failed"] ->
        {:error,
         Error.new(:sunna_queue_listen_settled, :sunna_queue_listen_settled,
           named:
             "#{what(kind, n)} is already #{status}#{reason_words(R.get(req, :reason))}#{letter_words(landed)}"
         )}

      landed ->
        {:error,
         Error.new(:sunna_queue_listen_settled, :sunna_queue_listen_landed,
           named: "#{what(kind, n)}'s answer is already here, letter ##{landed.number}"
         )}

      true ->
        {:ok, %{"kind" => kind, "number" => n}}
    end
  end

  defp reason_words(reason) when is_binary(reason) and reason != "", do: ": " <> reason
  defp reason_words(_none), do: ""

  defp letter_words(%{number: k}), do: "; its answer is letter ##{k}"
  defp letter_words(nil), do: ""

  defp reply(n, letters) do
    case Enum.find(letters, &(&1.number == n)) do
      nil ->
        {:error,
         Error.new(:sunna_queue_listen_no_letter, :sunna_queue_listen_no_letter,
           named: "letter ##{n}"
         )}

      _letter ->
        parents = parents(letters)

        {:ok,
         %{
           "kind" => "reply",
           "number" => n,
           "root" => root(n, parents),
           "watermark" => letters |> Enum.map(& &1.number) |> Enum.max(fn -> 0 end)
         }}
    end
  end

  defp answer_letter(letters, kind, n),
    do:
      Enum.find(letters, fn l ->
        match?(%{"kind" => ^kind, "number" => ^n}, l.answer) and is_nil(l.from_session)
      end)

  defp what("reply", n), do: "a reply to letter ##{n}"
  defp what(kind, n), do: "#{Map.get(@kinds, kind, kind)} ##{n}"

  defp iso(%DateTime{} = at), do: DateTime.to_iso8601(at)
  defp iso(other), do: other

  # ---- an arrival, or the fallback ----

  @doc """
  A letter written to her store (sunna#216): the first open listen of
  hers that it is an arrival for ends as one; with none, an answer of the
  four kinds at a house task's open session with no live run goes by the
  fallback.
  """
  def landed(resident_id, number) do
    case Kumbukumbu.letter(resident_id, number) do
      %{} = letter ->
        parents = parents(Kumbukumbu.envelopes(resident_id))

        cond do
          # Already a listen's arrival (its deadline's job found it first):
          # delivered by that listen, never by the fallback beside it.
          QueueReads.arrived?(resident_id, letter.number) ->
            :ok

          l = Enum.find(QueueReads.listens(resident: resident_id), &arrival?(&1, letter, parents)) ->
            arrive(l, letter.number)

          true ->
            fallback(resident_id, letter)
        end

      nil ->
        :ok
    end
  end

  @doc "Whether `letter` is an arrival for listen `l` (sunna#216): sent after it began, by its deadline, and named by one of its events."
  def arrival?(%S.Listen{} = l, letter, parents) do
    sent = letter.sent_at

    is_struct(sent, DateTime) and DateTime.compare(sent, l.started_at) == :gt and
      DateTime.compare(sent, l.deadline_at) != :gt and
      Enum.any?(l.events, &names?(&1, letter, parents))
  end

  # A research, oracle or external answer by its recorded kind and
  # number (kumbukumbu#140), a failure alike; a reply by the watermark and
  # its thread's root, from anyone but her own conversations.
  defp names?(%{"kind" => "reply", "root" => root, "watermark" => mark}, letter, parents),
    do:
      letter.number > mark and root(letter.number, parents) == root and
        elem(Kumbukumbu.letter_origin(letter), 0) != "own"

  defp names?(%{"kind" => kind, "number" => n}, letter, _parents),
    do: match?(%{"kind" => ^kind, "number" => ^n}, letter.answer) and is_nil(letter.from_session)

  defp names?(_event, _letter, _parents), do: false

  defp arrive(%S.Listen{} = l, letter) do
    end_listen(l, %{cause: "arrival", letter: letter})
  end

  # The fallback (sunna#216): an answer of the four kinds, at a house
  # task's open session of hers, with no live run at its key.
  defp fallback(resident_id, %{to_session: key, answer: %{"kind" => kind}} = letter)
       when is_binary(key) and is_binary(kind) do
    with true <- is_nil(letter.from_session),
         %{released_at: nil, space: h, task: task} <- session(resident_id, key),
         true <- house?(resident_id, h),
         false <- live?(resident_id, key) do
      if actionable?(resident_id, h, task),
        do: TaskWakes.answer(h, task, resident_id, letter),
        else: LateAnswers.landing(resident_id, letter, key)
    end

    :ok
  end

  defp fallback(_resident_id, _letter), do: :ok

  defp session(resident_id, key),
    do: Scope.resident(resident_id, fn -> Store.work_session_by_key(key) end)

  defp house?(resident_id, h), do: match?(%{id: ^h}, Gaia.resident_household(resident_id))

  defp live?(resident_id, key),
    do: Enum.any?(Scope.resident(resident_id, fn -> Store.work_runs() end), &(&1.key == key))

  # Her own ready or active step in the task's open layer, by sunna#191's
  # first group; her Claude Code's counts while it is not yet handed off
  # (her line runs its handoff), never once it is.
  defp actionable?(resident_id, h, task) do
    her = Assignee.print(Assignee.resident(resident_id))
    code = Assignee.print(Assignee.coder(resident_id))

    h
    |> TaskWakes.first_group(task)
    |> Enum.any?(&(&1.assignee == her or (&1.assignee == code and &1.handed_off != true)))
  end

  # ---- the deadline ----

  @doc """
  A listen's deadline (sunna#216): nothing if it has ended; an arrival
  sent by the deadline, found now, ends it as one; otherwise, once the
  deadline has passed, the step is blocked.
  """
  def deadline(household_id, listen_id) do
    case QueueReads.listen(household_id, listen_id) do
      %S.Listen{ended_at: nil} = l -> decide(l)
      _ended_or_none -> :ok
    end
  end

  @doc "Every open listen past its deadline decided (sunna#216): at boot and on each tick."
  def sweep do
    for l <- QueueReads.listens(due: Clock.now()), do: decide(l)
    :ok
  end

  defp decide(%S.Listen{} = l) do
    letters = Kumbukumbu.envelopes(l.resident_id)
    parents = parents(letters)

    case Enum.find(letters, &arrival?(l, &1, parents)) do
      %{number: n} ->
        arrive(l, n)

      nil ->
        if DateTime.compare(Clock.now(), l.deadline_at) == :lt,
          do: :ok,
          else: end_listen(l, %{cause: "deadline", reason: reason(l)})
    end
  end

  defp end_listen(%S.Listen{} = l, how) do
    command = %C.EndListen{
      actor: @actor,
      at: Clock.now(),
      id: l.household_id,
      task: l.task,
      act: l.act_id,
      listen: l.listen_id,
      cause: how.cause,
      letter: Map.get(how, :letter),
      reason: Map.get(how, :reason)
    }

    case TaskMoves.dispatch_move(command) do
      {:ok, _events} ->
        :ok

      failed ->
        Logger.warning("listen #{l.listen_id} not ended (#{how.cause}): #{inspect(failed)}")
        :ok
    end
  end

  # The block's reason, the platform's words (sunna#216): what was
  # awaited, since when, and for how long.
  @doc false
  def reason(%S.Listen{} = l) do
    zone = AgathosDaimon.local_zone(l.resident_id)
    hours = DateTime.diff(l.deadline_at, l.started_at, :second) / 3_600

    "listened for #{R.listen_words(l.events)} from #{short(zone, l.started_at)} for " <>
      "#{span(hours)}; it never came"
  end

  defp short(zone, at) do
    local =
      case DateTime.shift_zone(at, zone) do
        {:ok, local} -> local
        {:error, _unknown} -> at
      end

    Calendar.strftime(local, "%a %H:%M")
  end

  defp span(hours) when hours == trunc(hours), do: "#{trunc(hours)}h"
  defp span(hours), do: "#{round(hours * 60)}m"

  # ---- the timeout notice ----

  @doc """
  The one timeout notice of a listen that reached its deadline
  (sunna#216): a house letter to her Oneiroi chat from no conversation,
  naming the task, the step, what it listened for and its deadline, so her
  chat's letter wake takes it as any platform letter (sunna#62, #168).
  """
  def timeout_notice(household_id, listen_id) do
    with %S.Listen{cause: "deadline"} = l <- QueueReads.listen(household_id, listen_id),
         {:ok, row} <- WakeCall.resident(l.resident_id),
         {:ok, chat} <- Kumbukumbu.main_session(l.resident_id, row.account_id, @actor),
         {:ok, _} <- Kumbukumbu.letter_to_session(l.resident_id, chat, timeout_text(l), @actor) do
      :ok
    else
      %S.Listen{} -> :ok
      nil -> :ok
      other -> Logger.warning("listen #{listen_id}'s timeout not noticed: #{inspect(other)}")
    end
  end

  @doc false
  def timeout_text(%S.Listen{} = l) do
    zone = AgathosDaimon.local_zone(l.resident_id)

    title =
      case QueueReads.task(l.household_id, l.task) do
        %{task: %{title: t}} -> " “#{t}”"
        _none -> ""
      end

    "A listen's timeout: your step #{l.act_id} on task ##{l.task}#{title} listened for " <>
      "#{R.listen_words(l.events)} from #{AgathosDaimon.local_stamp(zone, l.started_at)} until its deadline, " <>
      "#{AgathosDaimon.local_stamp(zone, l.deadline_at)}, and nothing came. #{l.act_id} is blocked now; a reopen " <>
      "clears it. What you need from your witness, ask by a queue question."
  end

  # ---- threads ----

  # Each letter's parent, by number.
  defp parents(letters), do: Map.new(letters, &{&1.number, &1.in_reply_to})

  # A letter's thread, by its root: the letter it answers, and so on up.
  defp root(n, parents, seen \\ MapSet.new()) do
    case Map.get(parents, n) do
      parent when is_integer(parent) ->
        if MapSet.member?(seen, parent),
          do: n,
          else: root(parent, parents, MapSet.put(seen, n))

      _none ->
        n
    end
  end
end
