defmodule Oneiroi.Brain.Queue.Reviews do
  @moduledoc """
  A review of the caller's, read for the screen that decides it and the
  card that reaches it (sunna/queue#3, #4): the queue's read of the
  activity and its holds (`Oneiroi.Sunna.queue_review_read/5`), with
  the revision its decision is checked against and whether the document
  screen can display the content at that revision. Here and not in the
  queue, since the heads and the repositories sit above it
  (`Oneiroi.Brain.Queue.QueueHeads`).

  The revision is the activity's own (sunna#112): a review approved and
  waiting on its merge, its approved pin; else its artifact's citation
  pin; else the artifact's head where the platform reads one; else none.
  Readable here means a house document, or a resident's document the
  caller may read, with words at that commit of its path: a head proves
  nothing about readability, and another repository's pull request, an
  external page or a pull request's diff is read on its own page.
  """

  alias Oneiroi.Brain.Queue.Pulls
  alias Oneiroi.Brain.Queue.QueueHeads
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna

  # The states in which a review has left her (sunna/queue#3, #4).
  @left ~w(decided skipped task_closed)

  @doc """
  The review `task`.`act` read for `me` on the document `key`
  (sunna/queue#3): `{:ok, view}`, or `{:none, hold}` naming why there is
  no review here. `readers`: the residents whose documents the caller
  may read.
  """
  @spec binding(String.t(), String.t(), pos_integer(), String.t(), String.t() | nil, [String.t()]) ::
          {:ok, map()} | {:none, map()}
  def binding(household_id, me, task, act, key, readers) do
    case Sunna.queue_review_read(household_id, task, act, me, key) do
      # A review decided has left her: no review, its hold carrying the
      # outcome, so a reread after a dropped send can say what it was.
      {:ok, %{state_hold: %{kind: kind} = hold}} when kind in @left ->
        {:none, hold}

      # Where a refusal may go, by the route's own check (sunna/queue#32).
      {:ok, read} ->
        {:ok,
         Map.put(view(household_id, read, readers), :returns, Sunna.queue_review_returns(read))}

      {:none, hold} ->
        {:none, hold}
    end
  end

  @doc """
  The entries a task's card carries for `me` (sunna/queue#44), each
  read as `binding/6` reads one: its activity, target and revision,
  whether that revision is readable here, where its content is read, its
  hold in words, and whether it is hers to submit now.
  """
  @spec entries(String.t(), String.t(), [String.t()]) :: [map()]
  def entries(household_id, me, readers) do
    for read <- Sunna.queue_review_entries(household_id, me) do
      v = view(household_id, read, readers)

      Map.merge(v, %{
        name: read.act.name,
        layer: read.act.layer,
        position: read.act.position,
        hold: entry_hold(read, v),
        opens: opens(household_id, read.artifact, v.readable),
        submittable: submittable?(v, own_page?(household_id, read.artifact))
      })
    end
  end

  defp view(household_id, read, readers) do
    revision = revision(household_id, read)
    {readable, why} = readable(household_id, read.artifact, revision, readers)
    controls = Sunna.queue_review_controls(read, revision)

    %{
      task: read.task,
      act: read.act.act_id,
      artifact: read.artifact,
      slot: read.slot,
      revision: revision,
      readable: readable,
      unreadable: why,
      authorizes: Sunna.queue_review_authorizes(read),
      state: controls.state,
      controls: Map.delete(controls, :state)
    }
  end

  # Hers to submit now (sunna/queue#44): her approval held by nothing,
  # by the read's own holds of the decide route (sunna/queue#3), where it
  # is submitted: the document screen bound to it when that screen can
  # display the revision, else, for one read only on its own page, the
  # unbound screen its activity page's Review it opens. A held, waiting
  # or waived review, one waiting on a question or its merge, and a
  # document the screen cannot display at its revision are not.
  defp submittable?(v, own_page?),
    do: is_nil(v.controls.approve) and (v.readable == true or own_page?)

  # Read only on its own page (sunna/queue#44): a citation the document
  # screen never displays as a document, such as another repository's pull
  # request or an external page. A house or member document that cannot
  # be displayed at its revision is not: its words are what is approved.
  defp own_page?(household_id, artifact) when is_binary(artifact) do
    bare = artifact |> String.split("@", parts: 2) |> hd()

    case QueueHeads.place(household_id, bare) do
      :other -> not String.starts_with?(bare, "slot:")
      :house -> not house_doc?(bare)
      :resident -> false
    end
  end

  defp own_page?(_household_id, _artifact), do: false

  defp house_doc?("house/" <> _ = bare),
    do: match?({:ok, %{kind: "doc"}}, Seshat.house_citation(bare))

  defp house_doc?(_bare), do: false

  # The one hold a card's entry says: its state's, else what holds its
  # approval; under her standing waiver ahead, that it will be waived.
  defp entry_hold(read, v) do
    base = v.state || v.controls.approve

    case v.controls.waive do
      %{kind: "waived_ahead", words: ahead} when is_map(base) ->
        %{base | words: base.words <> " · " <> ahead}

      %{kind: "waived_ahead"} = ahead ->
        ahead

      _other ->
        if read.slot, do: v.controls.approve, else: base
    end
  end

  # Where its content is read (sunna/queue#44): the document screen when
  # it can display the revision; a pull request's own page; else the
  # activity's page.
  defp opens(_household_id, _artifact, true), do: %{kind: "document", url: nil}

  defp opens(_household_id, artifact, false) when is_binary(artifact) do
    case Pulls.pull_request(artifact) do
      {:ok, %{repo: repo, number: n}} ->
        %{kind: "pull_request", url: "https://github.com/#{repo}/pull/#{n}"}

      :error ->
        %{kind: "activity", url: nil}
    end
  end

  defp opens(_household_id, _artifact, _readable), do: %{kind: "activity", url: nil}

  @doc "The revision a review's decision is checked against (sunna#112, sunna/queue#3), or nil."
  @spec revision(String.t(), map()) :: String.t() | nil
  def revision(household_id, %{act: a, artifact: artifact}) do
    cond do
      a.awaiting_merge == true and is_binary(a.approved_pin) -> a.approved_pin
      not is_binary(artifact) or String.starts_with?(artifact, "slot:") -> nil
      pin = pin(artifact) -> pin
      true -> QueueHeads.head(household_id, artifact)
    end
  end

  defp pin(citation) do
    case String.split(citation, "@", parts: 2) do
      [_bare, pin] when pin != "" -> pin
      _unpinned -> nil
    end
  end

  @doc """
  Whether the document screen can display `artifact`'s words at
  `revision` for a caller who may read `readers`' documents:
  `{true, nil}`, or `{false, why}`.
  """
  @spec readable(String.t(), String.t() | nil, String.t() | nil, [String.t()]) ::
          {boolean(), String.t() | nil}
  def readable(_household_id, nil, _revision, _readers), do: {false, "nothing is attached"}

  def readable(_household_id, _artifact, nil, _readers),
    do: {false, "no revision the platform can read"}

  def readable(household_id, artifact, revision, readers) do
    bare = artifact |> String.split("@", parts: 2) |> hd()

    case QueueHeads.place(household_id, bare) do
      :house -> house(household_id, bare, revision)
      :resident -> resident(household_id, bare, revision, readers)
      :other -> {false, "#{bare} is not read on the document screen: open it on its own page"}
    end
  end

  defp house(household_id, bare, revision) do
    with "house/" <> _ <- bare,
         {:ok, %{kind: "doc", path: path}} <- Seshat.house_citation(bare) do
      words(SimaQian.repo_text_at({:household, household_id}, revision, path), path, revision)
    else
      _other -> {false, "#{bare} is not read on the document screen: open it on its own page"}
    end
  end

  defp resident(household_id, bare, revision, readers) do
    case QueueHeads.resident_file(household_id, bare) do
      {id, path} ->
        if id in readers,
          do: words(SimaQian.repo_text_at({:resident, id}, revision, path), path, revision),
          else: {false, "#{bare} is not yours to read"}

      nil ->
        {false, "#{bare} names no member resident's document"}
    end
  end

  defp words(text, _path, _revision) when is_binary(text), do: {true, nil}

  defp words(nil, path, revision),
    do: {false, "#{path} has no words at #{String.slice(revision, 0, 7)}"}
end
