defmodule Oneiroi.Sunna.Questions.Routes do
  @moduledoc """
  Where a question and its answer go (sunna#157, #197).

  A question added wakes its answerer: a resident in her task session on
  the task, opened for it if she has none (sunna/questions#6), by a
  manifested wake (sunna#71, channel `question`) whose note carries the
  question with its task, step, lean and subject (`queue_question`), her quiet hours
  aside as a house check-in's are (sunna#65); a witness by his bell, where
  the question is a question of his (brain#112), refreshed at once by
  the queue's own notice (brain#94), and pushed for by the bell's push
  for every new entry (brain#77), once: this route sends no push of its
  own, which would be his second for one question. A question its
  resident answerer passed to a witness (sunna#178) wakes him the same
  way, read off its holder now.

  An answer goes back to the asking step's holder by the same channels
  (`queue_answer`): her Claude Code by a letter from the house queue to
  its conversation; a resident by the same wake of her task session; a witness by his
  bell's notice, the answer on the step's record. The record itself is
  the projection's (`Projectors.Queue`), which writes the answer onto
  the asking step's history.

  Run by `QuestionWorker`, which `QuestionWakes` enqueues for each event,
  once per question and direction.
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.Config
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Sunna.Coder
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Rules.Assignee
  alias Oneiroi.Sunna.Wake
  alias Oneiroi.Sunna.Wakes
  alias Oneiroi.Sunna.Work

  @actor Actor.new(:job, "house_queue")

  @doc "Wakes a question's answerer (sunna#157, #197): `{:ok, how}` or the reason it could not."
  @spec asked(String.t(), pos_integer(), String.t()) ::
          {:ok, atom()} | {:snooze, pos_integer()} | {:error, term()}
  def asked(household_id, task, question) do
    with {:ok, page, q} <- question(household_id, task, question) do
      names = names(household_id)
      asking = act(page, q.asks)

      case {q.status, Rules.assignee_parse(q.answerer)} do
        # Closed before its wake ran: nobody is left woken for it.
        {status, _answerer} when status != "open" ->
          {:ok, :nobody}

        {_open, {:ok, %Assignee{kind: :resident, id: id}}} ->
          note =
            Nisaba.render_prompt!("queue_question", %{
              name: names[q.answerer] || "you",
              question: q.citation,
              task: task,
              title: page.task.title,
              project: page.task.project,
              asks: q.asks,
              asker: name_of(asking && asking.assignee, names),
              decision: q.decision,
              lean: q.lean || "not recorded",
              subject: subject_line(q.subject),
              owner: owner_line(page.task.owner, q.answerer, names),
              witnesses: witnesses(household_id)
            })

          wake(household_id, id, note, %{
            kind: "question",
            task: task,
            act: q.citation,
            asks: q.asks,
            recall: recall([page.task.title, q.decision])
          })

        # His bell lists it and pushes for it (brain#77); a push here too
        # would be a second for the same question.
        {_open, {:ok, %Assignee{kind: :witness}}} ->
          {:ok, :bell}

        _other ->
          {:ok, :nobody}
      end
    end
  end

  @doc """
  Tells the asking step's holder a question's wake never reached its
  answerer (sunna/questions#3): its last attempt's turn crashed or never
  ran too. Named by the question, its answerer and the failure, by the
  channel an answer takes. Only a question's wake (`asked`, `routed`)
  tells anyone; a question closed meanwhile tells nobody.
  """
  @spec undelivered(String.t(), pos_integer(), String.t(), String.t(), term()) ::
          {:ok, atom()} | {:snooze, pos_integer()} | {:error, term()}
  def undelivered(household_id, task, question, direction, reason)
      when direction in ["asked", "routed"] do
    with {:ok, page, q} <- question(household_id, task, question),
         "open" <- q.status,
         %{} = asking <- act(page, q.asks) do
      names = names(household_id)

      text =
        Nisaba.render_prompt!("queue_question_undelivered", %{
          question: q.citation,
          task: task,
          title: page.task.title,
          asks: q.asks,
          answerer: name_of(q.answerer, names),
          decision: q.decision,
          lean: q.lean || "not recorded",
          tries: Config.fetch!(:sunna, :question_wake_retries) + 1,
          failure: failure_words(reason)
        })

      deliver(household_id, asking.assignee, text, %{
        kind: "question_undelivered",
        task: task,
        act: q.citation,
        asks: q.asks,
        recall: recall([page.task.title, q.decision])
      })
    else
      {:error, _} = failed -> failed
      _closed_or_nobody -> {:ok, :nobody}
    end
  end

  def undelivered(_household_id, _task, _question, _direction, _reason), do: {:ok, :nobody}

  defp failure_words(%{kind: kind, meaning: meaning}) when is_binary(meaning),
    do: "#{meaning} (#{kind})"

  defp failure_words(%{kind: kind}), do: to_string(kind)
  defp failure_words(other), do: inspect(other, limit: 5, printable_limit: 200)

  @doc "Carries a question's answer to its asking step's holder (sunna#157, #197): `{:ok, how}` or the reason it could not."
  @spec answered(String.t(), pos_integer(), String.t()) ::
          {:ok, atom()} | {:snooze, pos_integer()} | {:error, term()}
  def answered(household_id, task, question) do
    with {:ok, page, q} <- question(household_id, task, question),
         %{} = asking <- act(page, q.asks) do
      names = names(household_id)

      text =
        Nisaba.render_prompt!("queue_answer", %{
          question: q.citation,
          task: task,
          title: page.task.title,
          asks: q.asks,
          answerer: name_of(q.answered_by || q.answerer, names),
          decision: q.decision,
          answer: q.answer || "(no words)"
        })

      deliver(household_id, asking.assignee, text, %{
        kind: "answer",
        task: task,
        act: q.citation,
        asks: q.asks,
        recall: recall([page.task.title, q.decision, q.answer])
      })
    else
      nil -> {:ok, :nobody}
      other -> other
    end
  end

  @doc """
  Carries a question's withdrawal to its asking step's holder (sunna#225),
  by the same channels as an answer, so a step resting on it is told:
  unless the holder withdrew it. `by` the withdrawer as an assignee.
  `{:ok, how}`.
  """
  @spec withdrawn(String.t(), pos_integer(), String.t(), String.t() | nil) ::
          {:ok, atom()} | {:snooze, pos_integer()} | {:error, term()}
  def withdrawn(household_id, task, question, by) do
    with {:ok, page, q} <- question(household_id, task, question),
         %{} = asking <- act(page, q.asks),
         true <- asking.assignee != by do
      names = names(household_id)

      text =
        Nisaba.render_prompt!("queue_withdrawn", %{
          question: q.citation,
          task: task,
          title: page.task.title,
          asks: q.asks,
          by: name_of(by, names),
          decision: q.decision,
          note: q.note || "(no words)",
          lean: q.lean || "not recorded"
        })

      deliver(household_id, asking.assignee, text, %{
        kind: "withdrawn",
        task: task,
        act: q.citation,
        asks: q.asks,
        recall: recall([page.task.title, q.decision, q.note])
      })
    else
      nil -> {:ok, :nobody}
      false -> {:ok, :nobody}
      other -> other
    end
  end

  @doc """
  Tells a step's former holder that a document reset cancelled it
  (sunna#206): her Claude Code by letter, a resident by her chat's wake,
  a witness by his bell; `{:ok, how}`.
  """
  @spec cancelled(String.t(), pos_integer(), String.t(), String.t() | nil, String.t() | nil) ::
          {:ok, atom()} | {:snooze, pos_integer()} | {:error, term()}
  def cancelled(household_id, task, act, holder, reason) do
    text =
      Nisaba.render_prompt!("queue_reset_told", %{
        what: "Step #{act}",
        task: task,
        title: title(household_id, task),
        reason: reason_words(reason),
        after:
          "It is cancelled: it no longer waits on you, and a later move on #{act} is refused, naming the reset. Anything you wrote stays in your library; none of it is attached to the rebuilt task."
      })

    deliver(household_id, holder, text, %{kind: "cancelled", task: task, act: act})
  end

  @doc """
  Tells a question's answerer that a document reset withdrew it
  (sunna#206, as the platform: sunna#197): it no longer waits on them;
  `{:ok, how}`.
  """
  @spec closed(String.t(), pos_integer(), String.t(), String.t() | nil, String.t() | nil) ::
          {:ok, atom()} | {:snooze, pos_integer()} | {:error, term()}
  def closed(household_id, task, act, answerer, reason) do
    text =
      Nisaba.render_prompt!("queue_reset_told", %{
        what: "Question #{act}",
        task: task,
        title: title(household_id, task),
        reason: reason_words(reason),
        after:
          "The platform withdrew it: it no longer waits on you, and the asker's lean stands as the decision."
      })

    deliver(household_id, answerer, text, %{kind: "closed", task: task, act: act})
  end

  def changed(h, task, act, holder, how, reason) do
    text =
      case how do
        "outcome_cancelled" ->
          "Your run on #{act} was cancelled. The task restarts with its holders and documents. #{reason}"

        "outcome_closed" ->
          "The outcome of ##{task} changed. #{act} closed unanswered and no longer waits on you. #{reason}"

        "mark_referred" ->
          "The mark on ##{task} was referred to you. #{reason}"

        "mark_closed" ->
          "The questionable mark on ##{task} was #{reason}. It no longer waits on you."
      end

    deliver(h, holder, text, %{kind: how, task: task, act: act})
  end

  defp title(household_id, task) do
    case Queue.task(household_id, task) do
      %{task: %{title: title}} -> title
      _none -> "a task"
    end
  end

  # A queue wake's recall text (kumbukumbu#249): the task's and the
  # question's own words, each its own paragraph, never the note's.
  defp recall(parts) do
    case Enum.reject(parts, &(&1 in [nil, ""])) do
      [] -> :none
      kept -> Enum.join(kept, "\n\n")
    end
  end

  defp reason_words(r) when is_binary(r) and r != "", do: " (#{r})"
  defp reason_words(_none), do: ""

  # Her coder: a letter from the house queue to the conversation the step
  # is bound to (sunna#219), or held for the step while its binding is
  # pending; a step never bound goes to the conversation most recently
  # opened, as before; with none, her wake. A resident's is her task
  # session's wake (sunna/questions#6).
  defp deliver(household_id, holder, text, cause) do
    case Rules.assignee_parse(holder) do
      {:ok, %Assignee{kind: :coder, id: id}} ->
        to_coder(household_id, id, text, cause)

      {:ok, %Assignee{kind: :resident, id: id}} ->
        wake(household_id, id, text, cause)

      {:ok, %Assignee{kind: :witness, id: id}} ->
        Gaia.notify(id)
        {:ok, :bell}

      _nobody ->
        {:ok, :nobody}
    end
  end

  defp to_coder(household_id, id, text, cause) do
    case {bound(household_id, cause), claude_code_conversation(id)} do
      {%{state: state} = b, _newest} when state in [:live, :ended, :pending] ->
        step_letter(id, household_id, cause, b, text)

      {nil, nil} ->
        wake(household_id, id, text, cause)

      {nil, to} ->
        letter(id, to, text)
    end
  end

  defp bound(household_id, cause) do
    case step_of(cause) do
      {task, act} -> Coder.binding(household_id, task, act)
      nil -> nil
    end
  end

  # The step a letter is for: an answer's asking step, else the cause's act.
  defp step_of(%{task: task, asks: act}) when is_integer(task) and is_binary(act), do: {task, act}
  defp step_of(%{task: task, act: act}) when is_integer(task) and is_binary(act), do: {task, act}
  defp step_of(_cause), do: nil

  defp step_letter(resident_id, household_id, cause, binding, text) do
    {task, act} = step_of(cause)

    attrs = %{
      to: "coder",
      text: text,
      to_session: binding.session_key,
      step: %{"household" => household_id, "task" => task, "act" => act}
    }

    case Kumbukumbu.send_letter(resident_id, nil, attrs, @actor) do
      {:ok, _sent} -> {:ok, :letter}
      {:error, _} = failed -> failed
    end
  end

  defp letter(resident_id, to, text) do
    case Kumbukumbu.send_letter(resident_id, nil, %{to: to, text: text}, @actor) do
      {:ok, _sent} -> {:ok, :letter}
      {:error, _} = failed -> failed
    end
  end

  # A manifested wake (sunna#71) of her task session on the task, opened
  # for it if she has none (sunna/questions#6), quiet hours aside as a
  # house check-in's are (sunna#65): the house is asking. A turn running
  # there is waited for. Only a resident not active or not open to the
  # house, or a task no longer open, whose sessions are read and never
  # written to, goes to her chat's wake as before, which declines the first.
  defp wake(household_id, resident_id, note, %{task: task} = cause) when is_integer(task) do
    case session(household_id, task, resident_id) do
      {:ok, key} -> session_wake(household_id, resident_id, key, note, cause)
      :chat -> chat_wake(household_id, resident_id, note, cause)
      other -> other
    end
  end

  defp wake(household_id, resident_id, note, cause),
    do: chat_wake(household_id, resident_id, note, cause)

  defp session(household_id, task, resident_id) do
    case Wake.wake_resident(resident_id) do
      {:ok, %{state: "active", admission: admission}} when admission in ["open", nil] ->
        case Work.task_queue_session(household_id, task, resident_id) do
          :closed -> :chat
          other -> other
        end

      _declined ->
        :chat
    end
  end

  defp session_wake(household_id, resident_id, key, note, cause) do
    {recall, cause} = Map.pop(cause, :recall, :none)

    with {:ok, wake_id} <-
           Wake.log_manifest(resident_id, "question", [cause], household_id: household_id),
         _ <- Wake.log_read(resident_id, wake_id),
         {:ok, _answer} <-
           Wake.log_fail(
             resident_id,
             wake_id,
             Work.task_queue_turn(household_id, cause.task, resident_id, key, note, recall)
           ) do
      {:ok, :session}
    end
  end

  defp chat_wake(household_id, resident_id, note, cause) do
    {recall, cause} = Map.pop(cause, :recall, :none)

    with {:ok, wake_id} <-
           Wake.log_manifest(resident_id, "question", [cause], household_id: household_id),
         do: Wakes.wake_for_house(resident_id, note, @actor, wake_id, recall: recall)
  end

  # The conversation her Claude Code's letters go to: the newest of hers
  # whose runtime is Claude Code, as letters address it (kumbukumbu#40).
  defp claude_code_conversation(resident_id) do
    resident_id
    |> Kumbukumbu.letter_addresses()
    |> Enum.find(&String.starts_with?(&1, "Claude Code"))
  end

  # The question by its citation or an old alias (sunna#197), with its
  # task's page.
  defp question(household_id, task, question) do
    with %{layers: _layers} = page <- Queue.task(household_id, task),
         %{} = q <- Queue.question(household_id, task, question) do
      {:ok, page, q}
    else
      _none ->
        {:error,
         Error.new(:sunna_queue_no_such_activity, :sunna_question_route_absent,
           named: "task ##{task} has no question #{question}"
         )}
    end
  end

  defp subject_line(nil), do: ""
  defp subject_line(subject), do: "\n\n**Its subject.** #{subject}"

  defp act(%{layers: layers}, id), do: Enum.find(List.flatten(layers), &(&1.act_id == id))

  # The house's witnesses, to whom she may pass a question that is his
  # decision (sunna#178), by name and as she names them in the move.
  defp witnesses(household_id) do
    case for(m <- Queue.reads_members(household_id), to_string(m.kind) == "witness", do: m) do
      [] -> "no witness"
      ws -> Enum.map_join(ws, " or ", &"#{&1.name} (`#{&1.assignee}`)")
    end
  end

  defp names(household_id),
    do: Map.new(Queue.reads_members(household_id), &{&1.assignee, &1.name})

  defp name_of("coder:" <> id = a, names), do: coder_name(id, a, names)
  defp name_of("claude-code:" <> id = a, names), do: coder_name(id, a, names)

  defp name_of(nil, _names), do: "nobody yet"
  defp name_of(a, names), do: Map.get(names, a, a)

  defp owner_line(owner, answerer, _names) when owner == answerer, do: ""
  defp owner_line(owner, _answerer, names), do: " The task's owner is #{name_of(owner, names)}."

  # Her coder by her name, never a runtime (sunna#217).
  defp coder_name(id, a, names) do
    case names["resident:" <> id] do
      nil -> a
      hers -> "#{hers}'s coder"
    end
  end
end
