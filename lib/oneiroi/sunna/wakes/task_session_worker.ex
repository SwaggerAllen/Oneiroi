defmodule Oneiroi.Sunna.Wakes.TaskSessionWorker do
  @moduledoc """
  What a task's moves owe its members' sessions, asked by `TaskSessions`.

  - **A task's close** releases every work session open on it
    (sunna#188), each once with how the task closed; a release is its
    session's late answers' one trigger (sunna#183, #188).
  - **A platform line notifies only whom it concerns** (sunna#190), by
    sunna#189's one destination (`TaskWakes.line/5`): a review's changes
    asked, the step it returns to; a review approved, the steps it opens;
    a merge, the review waiting on it, ready now; and a step done that a
    review had returned changes to, that review once it is ready again.
    Triage's (sunna/queue#9, #11): a fold, the step it held and the step
    that owes its work; a held close returned, its step; a spin-off
    dropped, the source's steps. A wait set (sunna/queue#55): each holder
    of a started step, once, naming her started steps.
    Read off the task as it stands once the move is folded, so a review
    in a later layer, or one that has returned changes and waits, is
    told nothing until its own step reopens.
  """
  use Oneiroi.Worker, queue: :sunna_work

  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Wakes.TaskWakes

  def run(%{"step" => "release", "household_id" => h, "task" => task, "reason" => reason}),
    do: TaskWakes.release(h, task, reason)

  # Changes asked: the step it returns to, open again.
  def run(%{"step" => "decided", "outcome" => "changes", "to" => to} = a) when is_binary(to) do
    concerned = for c <- steps(a), c.act == to, do: c

    words =
      "review #{a["act"]} asked for changes#{at_pin(a["pin"])}; your step #{to} is open again"

    TaskWakes.line(a["household_id"], a["task"], ref(a), recipients(concerned, a), words)
  end

  # Approved: the steps its decision opened.
  def run(%{"step" => "decided", "outcome" => "approved"} = a) do
    opened = opened(a)
    words = "review #{a["act"]} approved#{at_pin(a["pin"])}; your step is ready now"
    TaskWakes.line(a["household_id"], a["task"], ref(a), recipients(opened, a), words)
  end

  # A merge: the review waiting on it, ready now.
  def run(%{"step" => "merged"} = a) do
    reviews = for c <- opened(a), c.type == "review", do: c
    words = "the pull request merged#{at_sha(a["sha"])}; your review is ready now"
    TaskWakes.line(a["household_id"], a["task"], ref(a), recipients(reviews, a), words)
  end

  # A step done that a review had returned changes to: that review,
  # ready again, learns of the revision now.
  def run(%{"step" => "done"} = a) do
    returned = returned_changes(a["household_id"], a["task"])
    reviews = for c <- opened(a), c.type == "review", c.act in returned, do: c

    words =
      "step #{a["act"]} is done again#{at_pin(a["pin"])}, after your review asked for changes; your review is ready now on the new pin"

    TaskWakes.line(a["household_id"], a["task"], ref(a), recipients(reviews, a), words)
  end

  # The gate act (sunna/queue#29): the review's holder and the holders of
  # the steps it stood or stands in front of, each once, never its actor.
  def run(%{"step" => "gate", "words" => words} = a) do
    holders =
      case Queue.task(a["household_id"], a["task"]) do
        %{layers: layers} ->
          for row <- List.flatten(layers),
              row.act_id in List.wrap(a["acts"]),
              do: {row.assignee, row.act_id}

        nil ->
          []
      end

    recipients =
      for {assignee, act} <- Enum.map(List.wrap(a["holders"]), &{&1, a["act"]}) ++ holders,
          m = TaskWakes.member_of(assignee),
          is_binary(m),
          m != a["by"],
          do: {m, act}

    TaskWakes.line(a["household_id"], a["task"], ref(a), recipients, words)
  end

  # A fold (sunna/queue#9): the step it held and the step that owes its
  # work, each told the outcome's new line, a live run as it runs.
  def run(%{"step" => "folded"} = a) do
    concerned = for c <- steps(a), c.act in [a["act"], a["owing"]], do: c

    words =
      "task ##{a["filing"]} was folded into this task, so step #{a["owing"]} owes its work; " <>
        "the outcome now ends: #{a["words"]}"

    TaskWakes.line(a["household_id"], a["task"], ref(a), recipients(concerned, a), words)
  end

  # A held close returned (sunna/queue#7): its step, open again.
  def run(%{"step" => "returned"} = a) do
    concerned = for c <- steps(a), c.act == a["act"], do: c
    words = "your close of #{a["act"]} was returned, and the step is open again: #{a["note"]}"
    TaskWakes.line(a["household_id"], a["task"], ref(a), recipients(concerned, a), words)
  end

  # A spin-off the task waited on, dropped (sunna/queue#11): the task's
  # steps, no longer paused for it.
  def run(%{"step" => "unpaused"} = a) do
    words =
      "task ##{a["on"]}, which this task waited on, was dropped, so the task no longer waits on it: #{a["note"]}"

    TaskWakes.line(a["household_id"], a["task"], ref(a), recipients(steps(a), a), words)
  end

  # A wait set (sunna/queue#55): each distinct holder of a started step
  # (active, listening, blocked or failed) told once, naming her started
  # steps, on that step's own destination; a holder of none told nothing.
  def run(%{"step" => "waited"} = a) do
    recipients =
      case Queue.task(a["household_id"], a["task"]) do
        %{layers: layers} ->
          layers
          |> List.flatten()
          |> Enum.filter(&(&1.status in ~w(active listening blocked failed)))
          |> Enum.group_by(&TaskWakes.member_of(&1.assignee))
          |> Enum.reject(fn {m, _} -> is_nil(m) end)
          |> Enum.sort()

        nil ->
          []
      end

    Enum.each(recipients, fn {member, steps} ->
      ids = Enum.map(steps, & &1.act_id)

      words =
        "task ##{a["task"]} now waits on task ##{a["on"]} (#{a["reason"]}): " <>
          "#{Enum.join(ids, ", ")} #{if length(ids) == 1, do: "keeps", else: "keep"} going and may finish; " <>
          "what follows waits until ##{a["on"]} clears. Nothing was cancelled."

      TaskWakes.line(a["household_id"], a["task"], ref(a), [{member, hd(ids)}], words)
    end)

    :ok
  end

  def run(_args), do: :ok

  defp steps(a), do: TaskWakes.first_group(a["household_id"], a["task"])

  # The steps this move made ready: ready since its instant.
  defp opened(a) do
    {:ok, at, _} = DateTime.from_iso8601(a["at"])

    for c <- steps(a),
        c.view == "ready",
        match?(%DateTime{}, c.ready_at),
        DateTime.compare(c.ready_at, at) == :eq,
        do: c
  end

  # Reviews that have asked for changes on the task.
  defp returned_changes(h, task) do
    case Queue.task(h, task) do
      %{history: history} ->
        for row <- history, row.what == "decided", row.outcome == "changes", do: row.act_id

      nil ->
        []
    end
  end

  # Each concerned step's holder, never the one whose move it was.
  defp recipients(cards, a) do
    for c <- cards,
        m = TaskWakes.member_of(c.assignee),
        is_binary(m),
        m != a["by"],
        do: {m, c.act}
  end

  # The line's own name: its move's event, once a member.
  defp ref(a), do: "line:#{a["step"]}:#{a["act"]}@#{a["event"] || a["at"]}"

  defp at_pin(nil), do: ""
  defp at_pin(pin), do: " at #{pin}"
  defp at_sha(nil), do: ""
  defp at_sha(sha), do: " at #{sha}"
end
