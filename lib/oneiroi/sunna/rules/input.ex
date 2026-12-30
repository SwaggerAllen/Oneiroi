defmodule Oneiroi.Sunna.Rules.Input do
  @moduledoc """
  Waiting on input (sunna/queue#48): what a task waits on from a person,
  derived from what the queue already records and never stored. Pure: the
  reads (`Oneiroi.Sunna.Queue.Reads.waiting_on_input/2`, and every card
  `Reads` builds) give it a step's or a task's facts, and it says what each
  waits on, who answers it and where that is.

  An entry is a map of `kind`, `act`, `question`, `task` and `who`:

    * `"question"`: a step resting on an open question of its own
      (sunna#225), one entry per open question, `who` its answerer;
    * `"triage"`: a step whose finish is recorded and held by a filing in
      triage (sunna/queue#7), one entry per holding filing, `task` the
      filing, `who` nil since triage's deciders decide (sunna/queue#12);
    * `"mark"`: the task marked questionable, `who` the mark's answerer;
    * `"spin_off"`: the task waiting on its own spin-off (sunna/queue#11)
      while that spin-off is in triage, `task` the spin-off.

  A step's own entries (the first two) also take it out of her coder's
  slot count (sunna/coder#5, `Oneiroi.Sunna.Rules.Slots.counted?/1`): the
  one test both read, so no step is ever both counted and freed.
  """

  @live ["ready", "active"]

  @doc """
  A step's own entries: resting on its open questions (its card's `rest`
  carrying `asked`, each question's citation and answerer), and its
  finish held for triage (`held_close` why triage, `held_by` the filings
  in triage). None for a step that is not ready or active, a step with an
  open question whose work goes on (not resting), or a plain ready review.
  """
  def step(%{view: view, act: act} = s) when view in @live,
    do:
      questions(act, Map.get(s, :rest)) ++
        triage(act, Map.get(s, :held_close), Map.get(s, :held_by))

  def step(_step), do: []

  @doc "Whether a step's own entries free its coder's slot (sunna/coder#5): any at all."
  def frees_slot?(step), do: step(step) != []

  @doc """
  A task's entries, in order: its steps' own (in the order given), its
  mark's, then each spin-off in triage it waits on. `mark` is the task's
  mark or nil; `spin_offs` the numbers of its own spin-offs in triage that
  it waits on.
  """
  def task(steps, mark, spin_offs) do
    Enum.flat_map(steps, &step/1) ++ marked(mark) ++ Enum.map(Enum.sort(spin_offs), &spin_off/1)
  end

  defp questions(act, %{asked: [_ | _] = asked}),
    do: for(q <- asked, do: entry("question", act, q.citation, nil, q.answerer))

  defp questions(_act, _rest), do: []

  defp triage(act, %{} = held, [_ | _] = by) when map_size(held) > 0 do
    if (held["why"] || held[:why]) == "triage",
      do: for(n <- Enum.sort(by), do: entry("triage", act, nil, n, nil)),
      else: []
  end

  defp triage(_act, _held, _by), do: []

  defp marked(%{} = m) when map_size(m) > 0,
    do: [entry("mark", nil, nil, nil, m["answerer"] || m[:answerer])]

  defp marked(_none), do: []

  defp spin_off(n), do: entry("spin_off", nil, nil, n, nil)

  defp entry(kind, act, question, task, who),
    do: %{kind: kind, act: act, question: question, task: task, who: who}
end
