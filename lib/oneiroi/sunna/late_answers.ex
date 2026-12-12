defmodule Oneiroi.Sunna.LateAnswers do
  @moduledoc """
  A platform answer that came for a work run after it ended, or was left
  unread when it ended (sunna#183, kumbukumbu#140 to #142): one notice to
  her Oneiroi chat, once an answer.

  Two triggers, each a job (`LateAnswerWorker`), asked by
  `LateAnswerWakes`. A run's end looks at its key for the four kinds'
  answers still unread for it; an answer landing at a work run's key
  looks whether that run has ended. Whichever comes first writes the
  notice, and the memory stream refuses a second for the same answer, so
  the other trigger, a retry, a replay or a restart writes nothing.

  The ended run's key is the one its claim recorded for its run id (the
  end carries it from the run's start, sunna#163), never a title or a
  name. A run that has not ended (paused, sunna#165, or held for quiet
  hours, sunna#175) is live, and its answers are its own: no notice, and
  nothing here marks them read.

  The notice is a letter to her chat from no conversation, so her chat's
  letter wake takes it as it takes any platform answer (sunna#62, #168):
  nothing here wakes anyone. It carries none of the answer's words.

  A task session's answers are keyed to the session, not to a run
  (sunna#188): a run's end in her task session looks for nothing, an
  answer landing while the session is open is the session's to read,
  and the session's release at the task's close is the one trigger,
  each answer still unread at its key then noticed once; one landing
  after the release is noticed as it lands.
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon.Local
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Assignee
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.QueueReads
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.WakeCall

  @app Oneiroi.Commanded

  @kinds %{
    "research" => "research",
    "oracle" => "oracle question",
    "external" => "external source",
    "digest" => "digest"
  }

  @doc "An answer's kind as her letters name it (kumbukumbu#141, #143): research, oracle question, external source or digest."
  def kind_name(kind), do: Map.fetch!(@kinds, kind)

  @doc """
  A run's end (sunna#183): every late answer at its key gets its notice.
  `run` is the ended run as its end recorded it: `key`, `run_id`,
  `household`, `task`, `act` and `ended_at`.
  """
  def ended(resident_id, %{key: key} = run) when is_binary(key) do
    # A run in her task session: its answers are the session's (sunna#188).
    unless session(resident_id, key) do
      for letter <- Kumbukumbu.late_answers(resident_id, key),
          do: notice(resident_id, letter, run)
    end

    :ok
  end

  @doc """
  Her task session released at the task's close (sunna#188): every
  answer still unread at its key gets its notice, once an answer.
  """
  def released(resident_id, key) when is_binary(key) do
    case released_session(resident_id, key) do
      %{} = run ->
        for letter <- Kumbukumbu.late_answers(resident_id, key),
            do: notice(resident_id, letter, run)

      nil ->
        :ok
    end

    :ok
  end

  @doc """
  An answer no listen names, landing at her house task's open work session
  with no live run and no actionable step of hers there (sunna#216): its
  one notice to her chat as it lands, naming the task, where her steps on
  it stand, the letter and its path. Keyed by the answer
  (kumbukumbu#141), so the session's release writes no second.
  """
  def landing(resident_id, letter, key) when is_binary(key) do
    with %{space: h, task: task, act: act} <- session(resident_id, key),
         {:ok, row} <- WakeCall.resident(resident_id),
         {:ok, chat} <- Kumbukumbu.main_session(resident_id, row.account_id, Actor.platform()),
         {:ok, _} <-
           Kumbukumbu.letter_to_session(
             resident_id,
             chat,
             landing_text(resident_id, letter, %{key: key, household: h, task: task, act: act}),
             Actor.platform(),
             %{notice_of: letter.number}
           ) do
      :ok
    else
      other ->
        Logger.warning("answer ##{letter.number} not noticed as it landed: #{inspect(other)}")
        :ok
    end
  end

  @doc """
  The landing notice's words (sunna#216, kumbukumbu#141): which answer,
  its task's open session with no run live, where her steps on the task
  stand now, and how to read it; never the answer's words.
  """
  def landing_text(resident_id, letter, session) do
    zone = Local.zone(resident_id)
    %{"kind" => kind, "number" => n} = letter.answer
    title = Kumbukumbu.conversation_name(resident_id, session.key) || "Work · ##{session.task}"

    "An answer nobody was listening for: #{kind_name(kind)} ##{n} (letter ##{letter.number}) " <>
      "came to “#{title}” (task ##{session.task}, its work session, open with no run live); " <>
      "it landed #{Local.stamp(zone, letter.sent_at)}. " <>
      steps_now(resident_id, session) <> " Nothing of it is copied here: " <> read_words(letter)
  end

  # Her steps on the task as the notice is written, each with its status.
  defp steps_now(resident_id, %{household: h, task: task}) do
    mine = [
      Assignee.print(Assignee.resident(resident_id)),
      Assignee.print(Assignee.claude_code(resident_id))
    ]

    case QueueReads.task(h, task) do
      %{layers: layers} ->
        layers
        |> List.flatten()
        |> Enum.filter(&(&1.assignee in mine))
        |> Enum.map(&"#{&1.act_id} is #{step_words(&1)}")
        |> steps_words(task)

      nil ->
        ""
    end
  end

  defp steps_words([], task), do: "You hold no step on task ##{task} now."
  defp steps_words(steps, _task), do: "Your steps there now: #{Enum.join(steps, ", ")}."

  defp step_words(%{assignee: "claude-code:" <> _, handed_off: true} = a),
    do: "#{a.view}, handed to your Claude Code"

  defp step_words(a), do: a.view

  defp read_words(letter) do
    case letter.answer["path"] do
      path when is_binary(path) and path != "" ->
        "letter_list with number #{letter.number} reads it; it is kept at #{path}."

      _none ->
        "letter_list with number #{letter.number} reads it."
    end
  end

  defp session(resident_id, key),
    do: Scope.resident(resident_id, fn -> Store.work_session_by_key(key) end)

  # The released session as a notice names it: no run, its task, and the
  # instant it was released in place of a run's end.
  defp released_session(resident_id, key) do
    case session(resident_id, key) do
      %{released_at: %DateTime{} = at} = s ->
        %{key: key, run_id: nil, household: s.space, task: s.task, act: s.act, ended_at: at}

      _open_or_none ->
        nil
    end
  end

  @doc """
  An answer of the four kinds landed at a work run's key (sunna#183): if
  that run has ended and the answer is still unnoticed, its notice.
  """
  def landed(resident_id, number) do
    with %{to_session: key} = letter when is_binary(key) <- Kumbukumbu.letter(resident_id, number),
         true <- Kumbukumbu.late_answer?(letter, key),
         "work" <- Kumbukumbu.session_kind(resident_id, key),
         false <- live?(resident_id, key),
         %{} = run <- ended_or_released(resident_id, key) do
      notice(resident_id, letter, run)
    end

    :ok
  end

  # A task session's answer waits for its release (sunna#188); any other
  # run's, for the run's end.
  defp ended_or_released(resident_id, key) do
    case session(resident_id, key) do
      nil -> ended_run(resident_id, key)
      _session -> released_session(resident_id, key)
    end
  end

  # A run still live by its key: running, paused or held for quiet hours.
  defp live?(resident_id, key),
    do:
      Enum.any?(
        Scope.resident(resident_id, fn -> Store.work_runs() end),
        &(&1.key == key)
      )

  @doc """
  The ended run whose claim recorded `key` (sunna#163), read from her
  work stream: the start that names the key gives the run id, and the
  end that names that run id the instant it ended. Nil when no run of
  hers has that key, or it has not ended.
  """
  def ended_run(resident_id, key) do
    case Commanded.EventStore.stream_forward(@app, "work-" <> resident_id) do
      {:error, _none} -> nil
      events -> Enum.reduce(events, nil, &ended_step(&1.data, &2, key))
    end
  end

  defp ended_step(%Events.ActivityRunStarted{session_key: key} = e, _run, key),
    do: %{
      key: key,
      run_id: e.run_id || key,
      household: e.household,
      task: e.task,
      act: e.act,
      ended_at: nil
    }

  defp ended_step(%Events.ActivityRunEnded{} = e, %{ended_at: nil} = run, _key) do
    if e.run_id == run.run_id or (is_nil(e.run_id) and e.act == run.act),
      do: %{run | ended_at: e.at},
      else: run
  end

  defp ended_step(_event, run, _key), do: run

  defp ended?(%{ended_at: %DateTime{}}), do: true
  defp ended?(_run), do: false

  defp notice(resident_id, letter, run) do
    with true <- ended?(run),
         {:ok, row} <- WakeCall.resident(resident_id),
         {:ok, chat} <- Kumbukumbu.main_session(resident_id, row.account_id, Actor.platform()),
         {:ok, _} <-
           Kumbukumbu.letter_to_session(
             resident_id,
             chat,
             text(resident_id, letter, run),
             Actor.platform(),
             %{notice_of: letter.number}
           ) do
      :ok
    else
      false ->
        :ok

      other ->
        Logger.warning("late answer ##{letter.number} not noticed: #{inspect(other)}")
        :ok
    end
  end

  @doc """
  The notice's words (kumbukumbu#141): which answer, which run, when it
  ended and when the answer landed, where the task stands now and how to
  read it; never the answer's words.
  """
  def text(resident_id, letter, run) do
    zone = Local.zone(resident_id)
    %{"kind" => kind, "number" => n} = letter.answer
    title = Kumbukumbu.conversation_name(resident_id, run.key) || "Work · ##{run.task}"

    read =
      case letter.answer["path"] do
        path when is_binary(path) and path != "" ->
          "letter_list with number #{letter.number} reads it; it is kept at #{path}."

        _none ->
          "letter_list with number #{letter.number} reads it."
      end

    "A late answer: #{kind_name(kind)} ##{n} (letter ##{letter.number}) came for " <>
      "“#{title}” (#{whose(run)}#{Local.stamp(zone, run.ended_at)}; the answer landed " <>
      "#{Local.stamp(zone, letter.sent_at)}. " <>
      standing(run) <> " Nothing of it is copied here: " <> read
  end

  # A run's notice names the run; a task session's, the session released
  # at the task's close (sunna#188).
  defp whose(%{run_id: nil} = run),
    do: "task ##{run.task}, its work session), which was released as the task closed, "

  defp whose(run),
    do: "task ##{run.task}, activity #{run.act}, run #{run.run_id}), which ended "

  # Where the task stands as the notice is written: the activity's status,
  # and the task's open layer when it has moved on from the activity's.
  defp standing(%{household: h, task: task, act: nil}) when is_binary(h) and is_integer(task) do
    case QueueReads.task(h, task) do
      %{task: t} -> "Task ##{task} is #{t.status} now."
      nil -> ""
    end
  end

  defp standing(%{household: h, task: task, act: act}) when is_binary(h) and is_integer(task) do
    with %{task: t, layers: layers} <- QueueReads.task(h, task),
         %{} = a <- Enum.find(List.flatten(layers), &(&1.act_id == act)) do
      layer =
        if is_integer(t.open_layer) and t.open_layer != a.layer,
          do: ", and the task's open layer is now #{t.open_layer}",
          else: ""

      "Activity #{act} is #{a.status} now#{layer}."
    else
      _gone -> "Task ##{task} has no activity #{act} now."
    end
  end

  defp standing(_run), do: ""
end
