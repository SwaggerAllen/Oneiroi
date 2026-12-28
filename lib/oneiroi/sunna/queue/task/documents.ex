defmodule Oneiroi.Sunna.Queue.Task.Documents do
  @moduledoc """
  A task's documents, a part of a task's aggregate
  (`Oneiroi.Sunna.Queue.Task`, sunna#136): a citation attached or
  detached by the task's owner, a witness or anyone holding one of its
  activities (sunna#91), and a slot filled, either one a template left
  open (`slot:<name>`) or the bare word a task opened by hand names its
  document by (sunna#130).

  Writes the task's `documents` and the filled activities' `artifact`.
  """

  import Kernel, except: [apply: 2]

  import Oneiroi.Sunna.Queue.Task.Acts,
    only: [coder_of: 1, doc_key: 1, get: 2, me: 1, open_task: 2, put_act: 3]

  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Rules

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles, do: [C.AttachDocument, C.DetachDocument, C.FillSlot]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds, do: [E.DocumentAttached, E.DocumentDetached, E.SlotFilled]

  # ---- execute ----

  def execute(%{} = s, %C.AttachDocument{} = c) do
    citation = Rules.blank_nil(c.citation)
    role = Rules.blank_nil(c.role) || "source"

    with {:ok, task} <- open_task(s, c.task),
         :ok <- may_attach(task, s, c.actor) do
      cond do
        not Rules.words?(citation, 300) or not Rules.words?(role, 64) or
            String.starts_with?(citation, "slot:") ->
          {:error, Error.new(:sunna_queue_invalid, :sunna_queue_attach_invalid)}

        Map.has_key?(Map.get(task, :documents, %{}), doc_key(citation)) ->
          []

        true ->
          %E.DocumentAttached{
            actor: c.actor,
            at: c.at,
            id: c.id,
            task: c.task,
            citation: citation,
            role: role
          }
      end
    end
  end

  def execute(%{} = s, %C.DetachDocument{} = c) do
    with {:ok, task} <- open_task(s, c.task),
         :ok <- may_attach(task, s, c.actor) do
      if Map.has_key?(Map.get(task, :documents, %{}), doc_key(to_string(c.citation))),
        do: %E.DocumentDetached{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          citation: c.citation
        },
        else:
          {:error,
           Error.new(:sunna_queue_not_attached, :sunna_queue_detach_absent,
             named:
               "#{c.citation} is not on task ##{c.task}; its documents are: " <>
                 attached_list(task)
           )}
    end
  end

  def execute(%{} = s, %C.FillSlot{} = c) do
    slot = "slot:#{c.slot}"

    with {:ok, task} <- open_task(s, c.task) do
      # A slot a template left open (`slot:<name>`), or a word that names
      # no citation (a task opened without a template names its document
      # so, sunna#130): either is the place the citation goes.
      held =
        for layer <- task.layers,
            id <- layer,
            s.acts[id].artifact in [slot, bare_word(c.slot)],
            do: id

      fill(s, task, held, c)
    end
  end

  defp fill(s, task, held, c) do
    cond do
      held == [] ->
        {:error, Error.new(:sunna_queue_no_such_activity, :sunna_queue_fill_no_slot)}

      not Rules.words?(c.artifact, 300) or String.starts_with?(c.artifact, "slot:") ->
        {:error, Error.new(:sunna_queue_invalid, :sunna_queue_fill_invalid)}

      not may_fill?(s, task, held, c.actor) ->
        {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_fill_not_yours)}

      # A pull request goes into the branch its merge's review names
      # (sunna#161), whichever way it reaches the review.
      named = wrong_base(s, held, c.base) ->
        {:error,
         Error.new(:sunna_queue_pr_base, :sunna_queue_fill_pr_base,
           named: "#{String.trim(c.artifact)} goes into #{c.base}, and #{named}"
         )}

      true ->
        %E.SlotFilled{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          slot: c.slot,
          artifact: String.trim(c.artifact),
          acts: held
        }
    end
  end

  # The task's owner, a witness, or the holder of an activity on the slot,
  # her Claude Code's counting as hers (sunna#117); and a plugin step's
  # run, the platform closing its step with its folder's citation
  # (sunna/queue#40).
  defp may_fill?(s, task, held, actor) do
    mine = me(actor)

    actor.kind == :witness or mine == task.owner or
      match?(%{kind: :job, id: "plugins"}, actor) or
      Enum.any?(
        held,
        &(s.acts[&1].assignee == mine or coder_of(s.acts[&1].assignee) == mine)
      )
  end

  # ---- apply ----

  def apply(%{} = s, %E.DocumentAttached{} = e),
    do: update_docs(s, e.task, &Map.put(&1, doc_key(e.citation), e.role))

  def apply(%{} = s, %E.DocumentDetached{} = e),
    do: update_docs(s, e.task, &Map.delete(&1, doc_key(e.citation)))

  def apply(%{} = s, %E.SlotFilled{} = e),
    do: Enum.reduce(List.wrap(e.acts), s, &put_act(&2, &1, artifact: e.artifact))

  # ---- the documents ----

  # A task's documents are changed by its owner, the witness, or anyone
  # holding one of its activities (sunna#91).
  defp may_attach(task, s, actor) do
    mine = me(actor)

    held? =
      Enum.any?(List.flatten(task.layers), fn id ->
        get(Map.get(s.acts, id, %{}), :assignee) == mine
      end)

    if actor.kind == :witness or mine == task.owner or held?,
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_attach_not_yours)}
  end

  defp update_docs(s, n, fun),
    do: %{
      s
      | tasks:
          Map.update!(s.tasks, n, &Map.put(&1, :documents, fun.(Map.get(&1, :documents, %{}))))
    }

  defp attached_list(task) do
    case Map.keys(Map.get(task, :documents, %{})) do
      [] -> "none"
      keys -> Enum.join(Enum.sort(keys), ", ")
    end
  end

  # A slot's name as the bare word an untemplated activity carries; nil
  # for anything that could be a citation.
  defp bare_word(word) when is_binary(word) do
    if String.contains?(word, [":", "/", "@"]), do: nil, else: word
  end

  defp bare_word(_word), do: nil

  # The first merge's review on the slot naming another destination than
  # the pull request's base, in words; nil when none does or the base is
  # not known.
  defp wrong_base(_s, _held, base) when not is_binary(base), do: nil

  defp wrong_base(s, held, base) do
    Enum.find_value(held, fn id ->
      a = s.acts[id]

      if a.type == "review" and a.action == "merge" and is_binary(a.destination) and
           a.destination != base,
         do: "#{id} names #{a.destination} as its destination"
    end)
  end
end
