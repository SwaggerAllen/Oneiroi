defmodule Oneiroi.Sunna.Queue.Task.Returns do
  @moduledoc """
  A pull request's return (sunna#202), read by the parts of a task's
  aggregate that make one: the merge pass's (`QueueTask.MergePass`) and
  the witness's answer to an escalation (`QueueTask.Questions`, sunna#203).

  A return reopens the task's resolve-conflicts step with the reason, the
  base it failed against and the pull request that merged ahead of it.
  A conflict or failing checks sends the reviews after it back to
  waiting with their approvals and waivers cleared, and counts a bounce;
  a head behind staging counts none and leaves the reviews as they
  stand, their approvals for the carry to judge (sunna#200). The return
  that would bring the bounce count to three escalates instead: the step
  is not reopened, and the witness is asked beside it.

  A leaf: it reads the state as a map and names no part.
  """

  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Task.Acts
  alias Oneiroi.Sunna.Rules

  @counted ~w(conflict failing_checks)
  @reasons ~w(conflict failing_checks behind_staging)
  @escalate_at 3

  @doc "The reasons a return is made for."
  @spec reasons() :: [String.t()]
  def reasons, do: @reasons

  @doc "The resolve-conflicts step before the review's layer, the latest, or nil."
  @spec resolve_step(map(), map(), map()) :: map() | nil
  def resolve_step(s, task, review) do
    i = Rules.graph_layer_of(task, review.id) || 0

    task.layers
    |> Enum.take(i)
    |> List.flatten()
    |> Enum.map(&s.acts[&1])
    |> Enum.filter(&(&1 && &1.type == "resolve-conflicts"))
    |> List.last()
  end

  @doc """
  The return's events: `attrs` its `reason`, `pr`, `head`,
  `failed_base`, `ahead` and `witness`; `release?` true for the
  witness's answer to an escalation, which resets the count and never
  escalates again (sunna#203).
  """
  @spec events(map(), map(), map(), map(), map(), map(), boolean()) :: [struct()]
  def events(s, task, review, rc, attrs, c, release?) do
    reason = attrs.reason
    counted? = reason in @counted and not release?
    before = if release?, do: 0, else: Map.get(task, :bounces) || 0
    bounces = before + if(counted?, do: 1, else: 0)
    approved_base = approved_base(s, task, review)

    base = %E.PrReturned{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: task.number,
      act: review.id,
      pr: review.artifact,
      reason: reason,
      head: attrs[:head],
      approved_base: approved_base,
      failed_base: attrs[:failed_base],
      ahead: attrs[:ahead],
      bounces: bounces
    }

    if counted? and bounces >= @escalate_at,
      do: escalated(s, base, task, rc, attrs, c),
      else: [returned(s, task, review, rc, base, reason)]
  end

  defp returned(s, task, review, rc, base, reason) do
    later = later(s, task, rc, review)
    cleared = if reason == "behind_staging", do: [], else: later

    %{
      base
      | reopened: rc.id,
        returned: cleared,
        cleared: cleared,
        escalated: false,
        question: nil,
        words: words(base, rc.id)
    }
  end

  defp escalated(s, base, task, rc, attrs, c) do
    witness = attrs[:witness]

    question =
      if is_binary(witness),
        do: [
          ask(s, task, rc.id, witness, c,
            decision:
              "#{base.pr} has come back three times (the last: #{reason_words(base.reason)} at #{short(base.head)} against #{short(base.failed_base)}#{ahead_words(base.ahead)}). Answer to release it for another try, which resets the count and returns it to #{rc.id}; withdraw this question to handle it by hand.",
            lean:
              "Unanswered, #{base.pr} stays escalated and out of the merge pass, for you to handle by hand."
          )
        ],
        else: []

    returned = %{
      base
      | reopened: nil,
        returned: [],
        cleared: [],
        escalated: true,
        question: Enum.find_value(question, & &1.question),
        words:
          "The third return (#{reason_words(base.reason)}) escalates #{base.pr} to the witness instead of reopening #{rc.id} (sunna#203); it leaves the merge pass until his answer releases it."
    }

    [returned | question]
  end

  @doc """
  A question the platform asks a witness on a step (sunna#197, #200,
  #203): its citation the step's next, `opts` its `decision` and `lean`.
  """
  @spec ask(map(), map(), String.t(), String.t(), map(), keyword()) :: struct()
  def ask(s, task, step, answerer, c, opts) do
    n = Enum.count(Map.values(Map.get(s, :questions) || %{}), &(&1.asks == step)) + 1

    %E.QuestionAsked{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: task.number,
      question: "#{step}/q#{n}",
      n: n,
      asks: step,
      asker: "platform",
      answerer: answerer,
      owner: if(answerer != task.owner, do: task.owner),
      decision: opts[:decision],
      lean: opts[:lean],
      subject: nil,
      discussion: nil,
      supersedes: nil
    }
  end

  # The activities after the resolve-conflicts step, through the review's
  # layer, that a return sends back.
  defp later(s, task, rc, review) do
    from = Rules.graph_layer_of(task, rc.id)
    to = Rules.graph_layer_of(task, review.id)

    for i <- (from + 1)..to//1,
        id <- Enum.at(task.layers, i),
        a = s.acts[id],
        a.status in ~w(done active skipped),
        do: id
  end

  # The base its approvals were given on (sunna#204): the first approval
  # in the review's layer that recorded one.
  defp approved_base(s, task, review) do
    task.layers
    |> Enum.at(Rules.graph_layer_of(task, review.id) || 0, [])
    |> Enum.map(&s.acts[&1])
    |> Enum.find_value(&Map.get(&1 || %{}, :approved_base))
  end

  @doc "A return folded: the step reopened, the reviews back, the count and the escalation."
  @spec fold(map(), struct()) :: map()
  def fold(s, %E.PrReturned{} = e) do
    s =
      if is_binary(e.reopened),
        do:
          Acts.put_act(s, e.reopened,
            status: "pending",
            waits_on: nil,
            handed_off: false
          ),
        else: s

    s =
      Enum.reduce(List.wrap(e.returned), s, fn id, s ->
        Acts.put_act(s, id,
          status: "pending",
          waits_on: nil,
          handed_off: false,
          awaiting_merge: false,
          awaiting_release: false
        )
      end)

    s =
      Enum.reduce(List.wrap(e.cleared), s, fn id, s ->
        Acts.put_act(s, id,
          approved_pin: nil,
          approved_base: nil,
          waived_by: nil,
          waived_from: nil
        )
      end)

    task = s.tasks[e.task]

    escalation =
      if e.escalated == true,
        do: %{
          question: e.question,
          act: e.act,
          reason: e.reason,
          head: e.head,
          failed_base: e.failed_base,
          ahead: e.ahead
        }

    task =
      task
      |> Map.put(:bounces, e.bounces || 0)
      |> Map.put(:escalation, escalation)
      |> Map.put(:held, nil)

    %{s | tasks: Map.put(s.tasks, e.task, task)}
  end

  @doc "The words of a reason."
  @spec reason_words(String.t()) :: String.t()
  def reason_words("conflict"), do: "a conflict with staging"
  def reason_words("failing_checks"), do: "checks failing after the head's one re-run"
  def reason_words("behind_staging"), do: "its head behind staging's tip"
  def reason_words(other), do: to_string(other)

  defp words(e, rc) do
    counted =
      if e.reason in @counted,
        do: "bounce #{e.bounces}",
        else: "no bounce, the count stays #{e.bounces}"

    kept =
      if e.reason in @counted,
        do: "#{short(e.head)} lost approval",
        else: "#{short(e.head)} keeps its approvals for the carry to judge"

    "Returned to #{rc} for #{reason_words(e.reason)}: #{kept}, approved on #{short(e.approved_base)}, failed against #{short(e.failed_base)}#{ahead_words(e.ahead)}; #{counted} (sunna#202)."
  end

  defp ahead_words(nil), do: ""
  defp ahead_words(pr), do: ", after #{pr} merged ahead of it"

  @doc "A short sha, or words for none."
  @spec short(term()) :: String.t()
  def short(sha) when is_binary(sha), do: String.slice(sha, 0, 7)
  def short(_none), do: "an unknown commit"
end
