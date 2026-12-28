defmodule Oneiroi.Sunna.Queue.Task.Guards do
  @moduledoc """
  Scarlett's guards, read by the parts of a task's aggregate
  (`Oneiroi.Sunna.Queue.Task`, sunna#136) that move gated work and decide
  reviews: the review standing in front of a gated activity and what it
  authorizes, the approval that lapses when the head moves past its pin
  (1), the pin a gated activity is finished on, and the review never
  skipped while gated work behind it still stands (§7).

  A leaf: it reads the state's fields as a map and names no part.
  """

  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Rules

  @doc """
  The gated activities a review authorizes (§6.1): after it, whose guard
  it is (`Rules.gates_guarded_after/3`), still standing.
  """
  @spec authorized(map(), map(), map()) :: [String.t()]
  def authorized(s, task, review) do
    i = Rules.graph_layer_of(task, review.id)

    for {a, _k, _j} <- Rules.gates_guarded_after(spec_layers(s, task), i, review),
        a.status not in ~w(done skipped),
        do: a.id
  end

  @doc "A task's layers as its activities, for the guard rules over layers of specs."
  @spec spec_layers(map(), map()) :: [[map()]]
  def spec_layers(s, task),
    do: Enum.map(task.layers, fn layer -> for id <- layer, a = s.acts[id], do: a end)

  @doc """
  Whether a review guards an activity (sunna/queue#28): its artifact,
  its destination and the activity's declared action
  (`Rules.gates_guards?/2`).
  """
  @spec guards?(map(), map()) :: boolean()
  def guards?(review, act), do: Rules.gates_guards?(review, act)

  @doc "The standing drop naming an activity (sunna/queue#30), or nil."
  @spec drop_of(map(), String.t()) :: map() | nil
  def drop_of(task, act_id), do: Rules.gates_standing(Map.get(task, :drops), act_id)

  @doc """
  The review guarding a gated activity, or nil: in the layer its guard
  sits in (`Rules.gates_guard_layer/3`).
  """
  @spec review_of(map(), map(), map()) :: map() | nil
  def review_of(s, task, act) do
    layers = spec_layers(s, task)

    with i when is_integer(i) <- Rules.graph_layer_of(task, act.id),
         j when is_integer(j) <- Rules.gates_guard_layer(layers, i, act) do
      layers |> Enum.at(j) |> Enum.find(&guards?(&1, act))
    else
      _none -> nil
    end
  end

  @doc """
  Scarlett's first guard: a head that moved past the approved pin
  lapses the approval, at the moment of execution. The lapse, or nil.
  """
  @spec lapsed(map(), map(), map(), term(), map()) :: struct() | nil
  def lapsed(s, task, act, head, c) do
    with true <- Rules.plugins_guarded?(act),
         %{approved_pin: approved} = review when is_binary(approved) <- review_of(s, task, act),
         true <- is_binary(head) and not same_pin?(head, approved) do
      %E.ApprovalLapsed{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: task.number,
        act: review.id,
        gated: act.id,
        approved_pin: approved,
        head: head
      }
    else
      _ -> nil
    end
  end

  @doc """
  The move itself, unless the approval it rests on has lapsed: then the
  lapse is the event instead.
  """
  @spec unless_lapsed(struct() | nil, (-> term())) :: term()
  def unless_lapsed(nil, move), do: move.()
  def unless_lapsed(lapse, _move), do: lapse

  @doc """
  A gated activity is done on the revision its review approved, named;
  under a recorded drop naming it, on the pin it names, which the drop's
  record keeps (sunna/queue#30).
  """
  @spec pin_ok(map(), map(), map(), term()) :: :ok | {:error, Error.t()}
  def pin_ok(s, task, act, pin) do
    cond do
      Rules.plugins_close(act) == :approved_pin or Rules.plugins_gated?(act) ->
        case {review_of(s, task, act), drop_of(task, act.id)} do
          {nil, %{} = _drop} -> dropped_pin_ok(act, pin)
          {review, _drop} -> approved_pin_ok(review, pin)
        end

      # A promotion with a review in front of it is done on the revision
      # that review approved; with none, or none approving, on any (sunna#105).
      Rules.plugins_guarded?(act) ->
        case review_of(s, task, act) do
          %{approved_pin: approved} = review when is_binary(approved) ->
            approved_pin_ok(review, pin)

          _no_review ->
            :ok
        end

      true ->
        :ok
    end
  end

  defp approved_pin_ok(%{approved_pin: approved}, pin) when is_binary(approved) do
    if is_binary(pin) and same_pin?(pin, approved),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_pin_mismatch, :sunna_queue_finish_pin)}
  end

  defp approved_pin_ok(_unapproved, _pin),
    do: {:error, Error.new(:sunna_queue_review_required, :sunna_queue_finish_unreviewed)}

  defp dropped_pin_ok(act, pin) do
    if is_binary(pin) and String.trim(pin) != "",
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_pin_required, :sunna_queue_finish_drop_pin,
           named:
             "#{act.id} runs under a recorded drop, so its finish names the pin it ran on, which the drop's record keeps"
         )}
  end

  @doc "A short sha and the full one are one revision."
  @spec same_pin?(String.t(), String.t()) :: boolean()
  def same_pin?(a, b),
    do: String.starts_with?(a, b) or String.starts_with?(b, a)

  @doc """
  A review standing in front of a gated activity still to run is never
  skipped (§7): skip the gated activity first, or approve it.
  """
  @spec not_guarding(map(), map(), map()) :: :ok | {:error, Error.t()}
  def not_guarding(s, task, %{type: "review"} = act) do
    if authorized(s, task, act) == [],
      do: :ok,
      else: {:error, Error.new(:sunna_queue_review_required, :sunna_queue_skip_review)}
  end

  def not_guarding(_s, _task, _act), do: :ok

  @doc """
  A pull request's review with no merge step after it is the merge
  (sunna#118): approving it, or waiving it (sunna#180), waits for the
  merge. A task that still has its merge step keeps it.
  """
  @spec merge_awaited?(map(), map(), map()) :: boolean()
  def merge_awaited?(s, task, review) do
    i = Rules.graph_layer_of(task, review.id)

    review.action == "merge" and is_binary(review.artifact) and
      not Enum.any?(
        Enum.at(task.layers, i + 1) || [],
        &(Rules.plugins_key(s.acts[&1]) == "queue.merge" and guards?(review, s.acts[&1]))
      )
  end

  @doc """
  Whether a review may be waived (sunna#180): never one in front of a
  gated activity still to run, which runs only on an approval, and a
  merge's review that waits on its merge names a pull request first, as
  its approval does (sunna#140). Each refusal names what it guards.
  """
  @spec waivable(map(), map(), map()) :: :ok | {:error, Error.t()}
  def waivable(s, task, review) do
    gated = authorized(s, task, review)

    cond do
      owed_before(task, review) != nil ->
        {owing, [f | _]} = owed_before(task, review)

        {:error,
         Error.new(:sunna_queue_owed_work, :sunna_queue_owed_work,
           named:
             "#{owing} owes ##{f}'s folded work: send #{review.id} back (changes or declined); it cannot be approved, waived or skipped until #{owing}'s next finish"
         )}

      gated != [] ->
        {:error,
         Error.new(:sunna_queue_review_required, :sunna_queue_waive_gated,
           named:
             "#{review.id} stands in front of #{Enum.join(gated, ", ")}, which runs only on its approval, so it cannot be waived"
         )}

      # A waiver closes the review, and its close waits for its own open
      # questions (sunna#197).
      close_waits(s, review) != :ok ->
        close_waits(s, review)

      merge_awaited?(s, task, review) and not Rules.pr_citation?(review.artifact) ->
        {:error,
         Error.new(:sunna_queue_pr_required, :sunna_queue_waive_not_a_pr,
           named:
             "#{review.id} lets a pull request merge, and #{review.artifact} is not one; attach it first"
         )}

      true ->
        :ok
    end
  end

  # The owing step before a review, with the filings it owes, or nil
  # (sunna/queue#10): a leaf's own reading of the task's `owes`.
  defp owed_before(task, review) do
    at = Rules.graph_layer_of(task, review.id)

    Enum.find_value(Enum.sort(Map.get(task, :owes) || %{}), fn {owing, filings} ->
      i = Rules.graph_layer_of(task, owing)
      if is_integer(i) and is_integer(at) and i < at and filings != [], do: {owing, filings}
    end)
  end

  # ---- questions (sunna#197) ----

  @doc "The citations of the open questions attached to a step, in asking order."
  @spec open_on(map(), String.t()) :: [String.t()]
  def open_on(s, step) do
    (Map.get(s, :questions) || %{})
    |> Map.values()
    |> Enum.filter(&(&1.asks == step and &1.status == "open"))
    |> Enum.sort_by(& &1.n)
    |> Enum.map(& &1.citation)
  end

  @doc """
  A step's close waits for its own open questions (sunna#197): its
  finish, skip, promote and every review decision on it are refused
  while one is open, naming each and the three ways it ends. `:ok` when
  none is.
  """
  @spec close_waits(map(), map()) :: :ok | {:error, Error.t()}
  def close_waits(s, act) do
    case open_on(s, act.id) do
      [] ->
        :ok

      open ->
        {:error,
         Error.new(:sunna_queue_question_open, :sunna_queue_step_question_open,
           open: open,
           named:
             "#{act.id} waits for #{Enum.map_join(open, ", ", &open_words(s, &1))} before it can close; " <>
               "a question ends when its answerer answers it (queue_answer), or when its asker, the task's owner or a witness withdraws it (queue_question_withdraw) or supersedes it (queue_question with supersedes); its work goes on meanwhile, on the lean"
         )}
    end
  end

  defp open_words(s, citation) do
    q = s.questions[citation]
    "#{citation} (open, for #{q.answerer})"
  end
end
