defmodule Oneiroi.Sunna.Queue.TriageDesk do
  @moduledoc """
  Triage's moves across streams (sunna/queue#5 to #13, sunna/backlog#3):
  a filing's record and hold as it opens, and each decision (accept,
  fold, drop) as one transition under the household's lock, its parts
  written in order, the filing's decision last but the hold's release.
  A transition the platform stopped partway is completed by
  `reconcile/1`, idempotently, on restart.

  Who decides (sunna/queue#12) is checked here, server-side, from the
  conversation the call came from: a witness anywhere; a resident from
  her main conversation, or a delegated session (its scope checked at
  the tool boundary, sunna/work#6); never the conversation the filing
  records, nor a session fired from it.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Backlog
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Queue.Moves, as: TaskMoves
  alias Oneiroi.Sunna.Queue.Plugins, as: QueuePlugins
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Space
  alias Oneiroi.Sunna.Queue.Task.Triage
  alias Oneiroi.Sunna.Queue.Templates, as: QueueTemplates
  alias Oneiroi.Sunna.Queue.Triage, as: ResidentTriage
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Store.Queue, as: S

  import Ecto.Query, only: [from: 2]

  # Surfaces that decide (sunna/queue#12): her main conversation, and a
  # delegated session within its scope. Every other files but never
  # decides.
  @deciding ~w(main session)

  # ---- filing ----

  @doc """
  The filing record a task opens with (sunna/queue#6, #7), or nil for
  what triage does not cover. `attrs[:filing]` carries the conversation
  and surface it came from and whether its source waits on it.
  """
  def filing(h, attrs, %Actor{} = actor, source) do
    # A succession workspace's own queue, a schedule's task and a
    # delegated session's fire are not triage's (sunna/queue#6).
    if Space.workspace?(h) or is_map(attrs[:checkin]) or is_map(attrs[:session]),
      do: nil,
      else: filed(h, attrs, actor, source)
  end

  defp filed(h, attrs, actor, source) do
    given = attrs[:filing] || %{}
    proposed = proposals(attrs)

    base = %{
      conversation: given[:conversation],
      surface: given[:surface] || surface_of(actor),
      filer: Rules.assignee_of_actor(actor) || "#{actor.kind}:#{actor.id}",
      batch: proposed.batch,
      labels: proposed.labels,
      source_waits: given[:source_waits] == true and is_map(source)
    }

    {attached, named} = attachment(h, source)
    state = if witness_complete?(actor, proposed), do: "accepted", else: "open"
    Map.merge(base, %{state: state, attached: attached, named: named})
  end

  defp surface_of(%Actor{kind: :witness}), do: "witness"
  defp surface_of(%Actor{kind: kind}) when kind in [:platform, :job], do: "platform"
  defp surface_of(_actor), do: nil

  defp proposals(attrs) do
    %{
      batch: if(is_integer(attrs[:batch]), do: attrs[:batch]),
      labels: Enum.filter(List.wrap(attrs[:labels]), &is_binary/1),
      layers: attrs[:layers] || attrs[:template]
    }
  end

  # A witness's own filing with a batch, populated layers and a label
  # goes straight to the backlog, accepted at filing (sunna/queue#6).
  defp witness_complete?(%Actor{kind: :witness}, p),
    do: is_integer(p.batch) and p.labels != [] and not is_nil(p.layers)

  defp witness_complete?(_actor, _p), do: false

  # Attached when its source names a step of that task's open layer that
  # is not done or skipped (sunna/queue#7); otherwise unattached, saying
  # in words what it named.
  defp attachment(_h, nil), do: {nil, nil}
  defp attachment(_h, %{act: nil}), do: {nil, nil}

  defp attachment(h, %{task: n, act: act}) do
    case Reads.task(h, n) do
      %{task: task, layers: layers} ->
        row = Enum.find(List.flatten(layers), &(&1.act_id == act))
        attach(task, row, act)

      _ ->
        {nil, "filed naming #{act}; not attached"}
    end
  end

  defp attach(%{status: "open", open_layer: open}, %{layer: layer, status: status}, act)
       when status not in ["done", "skipped", "withdrawn"] and layer == open,
       do: {%{task: String.to_integer(hd(String.split(act, "."))), act: act}, nil}

  defp attach(_task, %{status: status, updated_at: at}, act) when status in ["done", "skipped"],
    do: {nil, "filed naming #{act}, #{status} at #{at && DateTime.to_iso8601(at)}; not attached"}

  defp attach(_task, _row, act), do: {nil, "filed naming #{act}; not attached"}

  @doc """
  After the opening: the hold on an attached filing's step, landing with
  it (if the step finished first, the filing reads unattached); the
  source's spin-off wait when the filer said it needs it
  (sunna/queue#11); a witness's complete filing joins its batch.
  """
  def after_open(h, n, %{} = filing, actor) do
    with :ok <- hold(h, n, filing),
         :ok <- filer_wait(h, n, filing, actor) do
      if filing.state == "accepted", do: place(h, n, filing.batch, actor), else: :ok
    end
  end

  def after_open(_h, _n, _filing, _actor), do: :ok

  defp hold(h, n, %{state: "open", attached: %{task: source, act: act}}) do
    case dispatch(h, %C.HoldStep{
           actor: Actor.platform(),
           at: nil,
           task: source,
           act: act,
           filing: n
         }) do
      {:ok, _} ->
        :ok

      {:error, _} ->
        note = "filed naming #{act}, which closed before the hold landed; not attached"
        ok(dispatch(h, %C.UnattachFiling{actor: Actor.platform(), at: nil, task: n, note: note}))
    end
  end

  defp hold(_h, _n, _filing), do: :ok

  defp filer_wait(h, n, %{source_waits: true, attached: %{task: source}}, actor) do
    ok(
      dispatch(h, %C.SetTaskWait{
        at: nil,
        actor: actor,
        task: source,
        on: n,
        reason: "its spin-off ##{n} is needed (said at filing)",
        spin_off: true,
        by: "filer",
        waits: Reads.waits(h)
      })
    )
  end

  defp filer_wait(_h, _n, _filing, _actor), do: :ok

  # ---- a source closed ----

  @doc """
  A drop's or an archive's note, first naming the folded work it owes and
  the tasks waiting on it (sunna/queue#10); the note as given otherwise.
  """
  def closing_words(h, n, note) do
    owed =
      case Reads.task(h, n) do
        %{task: %{owes: %{} = owes}} -> owes |> Map.values() |> List.flatten() |> Enum.uniq()
        _ -> []
      end

    waiters =
      for {t, ws} <- Reads.task_waits(h), Enum.any?(ws, &(&1.number == n)), do: t

    if owed == [],
      do: note,
      else:
        "Owes #{Enum.map_join(owed, ", ", &"##{&1}'s folded work")}, which goes with it" <>
          waiter_words(waiters) <> ". " <> (note || "")
  end

  defp waiter_words([]), do: ""

  defp waiter_words(waiters),
    do: "; released, waiting on it: #{Enum.map_join(waiters, ", ", &"##{&1}")}"

  @doc """
  A source dropped or archived: each of its filings still in triage
  stays there, unattached, holding nothing (sunna/queue#7).
  """
  def source_closed(h, n, how) do
    filings =
      Scope.platform(fn ->
        Repo.all(
          from(t in S.Task,
            where: t.household_id == ^h and t.triage == "open" and t.source_task == ^n,
            select: {t.number, t.filing}
          )
        )
      end)

    for {f, %{"attached" => %{}}} <- filings do
      note = "its source ##{n} was #{how}; not attached"
      dispatch(h, %C.UnattachFiling{actor: Actor.platform(), at: nil, task: f, note: note})
    end

    :ok
  end

  # ---- decisions ----

  @doc """
  Accepts a task from triage (sunna/backlog#12): `attrs` batch, labels,
  priority (1 to 5, `"none"` to clear it, or nil to leave the task's
  own), source_waits (true, false, or nil to leave the source's wait as
  it is) and note. Its parts land in one transition: labels, priority,
  its place at the end of its batch, the source's wait, the decision,
  the hold's release.
  """
  def accept(h, n, attrs, %Actor{} = actor, ctx) do
    TaskMoves.locked(h, fn ->
      # Every check first, then the writes (sunna/backlog#3 *One
      # transition*): the template's reset, the one write the aggregate
      # may still refuse, goes first, so a refusal leaves nothing.
      with {:ok, page} <- in_triage(h, n),
           :ok <- not_folding(h, page),
           :ok <- decider(page, actor, ctx),
           :ok <- unmarked(page, "accepted"),
           {:ok, priority} <- given_priority(h, page, attrs, actor),
           {:ok, labels} <- labels(h, page, attrs),
           {:ok, batch} <- batch(h, page, attrs, labels, priority),
           :ok <- ResidentTriage.accept_guard(h, n, batch, labels, actor, priority),
           {:ok, change} <- source_wait(h, page, attrs, actor, ctx),
           :ok <- picked_template(h, page, attrs[:template], actor),
           {:ok, waits} <- change_wait(h, change, actor),
           :ok <- set_priority(h, n, priority, actor),
           :ok <- set_labels(h, page, labels, actor),
           :ok <- place(h, n, batch, actor),
           {:ok, _} <-
             dispatch(h, %C.DecideTriage{
               at: nil,
               actor: actor,
               task: n,
               what: "accepted",
               conversation: ctx[:conversation],
               surface: ctx[:surface],
               batch: batch,
               labels: labels,
               template: blank_nil(attrs[:template]),
               source_waits: waits,
               note: attrs[:note] || "accepted"
             }) do
        release(h, page, "accepted", actor, attrs[:note])
      end
    end)
  end

  @doc "Accepts several at once (sunna/backlog#3): each checked on its own, one refusal stopping no other."
  def accept_many(h, numbers, attrs, actor, ctx),
    do: for(n <- numbers, do: {n, accept(h, n, attrs, actor, ctx)})

  @doc """
  Records a task in triage as accepted where it stands, by the platform,
  with no batch or label asked of it: the release sort's record of a
  task that stays in the backlog (sunna/queue#14), `why` its words.
  """
  def accept_standing(h, n, why) do
    TaskMoves.locked(h, fn ->
      with {:ok, page} <- in_triage(h, n),
           {:ok, _} <-
             dispatch(h, %C.DecideTriage{
               at: nil,
               actor: Actor.platform(),
               task: n,
               what: "accepted",
               labels: page.task.labels || [],
               note: why
             }) do
        release(h, page, "accepted", Actor.platform(), why)
      end
    end)
  end

  @doc "Drops a task from triage, with its reason stored word for word (sunna/queue#6)."
  def drop(h, n, note, %Actor{} = actor, ctx) do
    TaskMoves.locked(h, fn ->
      with {:ok, page} <- in_triage(h, n),
           :ok <- not_folding(h, page),
           :ok <- decider(page, actor, ctx),
           # A filing may be a source itself (sunna/queue#7, #9): a fold
           # into it stopped partway is finished before it closes.
           :ok <- finish_folds_into(h, n),
           {:ok, _} <-
             dispatch(h, %C.DecideTriage{
               at: nil,
               actor: actor,
               task: n,
               what: "dropped",
               conversation: ctx[:conversation],
               surface: ctx[:surface],
               note: note
             }),
           {:ok, _} = done <- release(h, page, "dropped", actor, note) do
        # Its own filings still in triage stay there, unattached.
        source_closed(h, n, "dropped")
        done
      end
    end)
  end

  @doc """
  Folds an attached filing back into its source (sunna/queue#9):
  `attrs` owing (the earlier work step a review's fold goes to, when
  it has no work throwback), read (the source's outcome as the decider
  read it) and note.
  """
  def fold(h, n, attrs, %Actor{} = actor, ctx) do
    TaskMoves.locked(h, fn ->
      with {:ok, page} <- in_triage(h, n),
           :ok <- not_folding(h, page),
           :ok <- decider(page, actor, ctx),
           :ok <- unmarked(page, "folded"),
           {:ok, %{task: source, act: act}} <- attached(page),
           :ok <- folder(h, source, actor),
           :ok <- finish_folds_into(h, n),
           waits = fold_waits(h, n, source),
           :ok <- fold_loop(h, n, source, waits),
           {:ok, _} <-
             dispatch(h, %C.FoldIn{
               at: nil,
               actor: actor,
               task: source,
               filing: n,
               act: act,
               owing: attrs[:owing],
               line: fold_line(page, actor),
               read: attrs[:read],
               waits: waits,
               waits_in: Reads.waits(h),
               note: attrs[:note] || "folded"
             }),
           :ok <- move_waiters(h, n, source, actor),
           {:ok, _} <-
             dispatch(h, %C.DecideTriage{
               at: nil,
               actor: actor,
               task: n,
               what: "folded",
               conversation: ctx[:conversation],
               surface: ctx[:surface],
               fold: %{source: source, act: act},
               note: attrs[:note] || "folded into ##{source}"
             }),
           {:ok, _} = done <- release(h, page, "folded", actor, attrs[:note]) do
        # Its own filings still in triage stay there, unattached
        # (sunna/queue#7): the task they were filed from is closed.
        source_closed(h, n, "folded into ##{source}")
        done
      end
    end)
  end

  # Another template picked at the accept (sunna/backlog#3): the task is
  # rebuilt on it as the template reset does (sunna#205), meeting that
  # reset's refusals, before anything else of the accept is written; a
  # resident picks one only on a task she owns.
  defp picked_template(h, page, name, actor) do
    case blank_nil(name) do
      nil ->
        :ok

      name ->
        n = page.task.number
        {layers, version} = template_layers(h, name, page.task.owner)

        ok(
          dispatch(h, %C.ResetTask{
            at: nil,
            actor: actor,
            task: n,
            kind: "template",
            template: name,
            layers: layers,
            version: version,
            documents: [],
            reason: "picked at its accept from triage",
            builders: Reads.builders(h),
            bound: QueuePlugins.bound(h)
          })
        )
    end
  end

  defp template_layers(h, name, owner) do
    with %{version: version} <- Reads.template(h, name),
         {:ok, layers} <- QueueTemplates.layers_for(h, %{template: name}, owner) do
      {layers, version}
    else
      _none -> {nil, nil}
    end
  end

  defp blank_nil(value) when is_binary(value), do: Rules.blank_nil(value)
  defp blank_nil(_value), do: nil

  defp fold_line(page, actor) do
    who = Rules.assignee_of_actor(actor) || "#{actor.kind}:#{actor.id}"

    "Folded from ##{page.task.number} (#{page.task.title}) by #{who} at " <>
      "#{DateTime.to_iso8601(Clock.now())}: #{String.trim(page.task.outcome || "")}"
  end

  @doc """
  A wait's kind, read from the relation and never from who sets it
  (sunna/queue#11): `task` waiting on `on` is a spin-off wait when `on`
  names `task` as its source, attached or not, in triage or accepted.
  """
  @spec spin_kind?(String.t(), pos_integer(), pos_integer()) :: boolean()
  def spin_kind?(h, task, on) when is_integer(task) and is_integer(on) do
    Scope.platform(fn ->
      Repo.exists?(
        from(t in S.Task,
          where: t.household_id == ^h and t.number == ^on and t.source_task == ^task
        )
      )
    end)
  end

  def spin_kind?(_h, _task, _on), do: false

  # The filing's own open waits become the source's (sunna/queue#8); a
  # wait on a sibling still in triage, which names the same source, is a
  # spin-off wait there (sunna/queue#11).
  # A wait the source already has keeps its reason and gains this one
  # (`again`), keeping its kind (sunna/queue#10).
  defp fold_waits(h, n, source) do
    had = Map.new(Map.get(Reads.task_waits(h, [source]), source, []), &{&1.number, &1})

    for w <- Map.get(Reads.task_waits(h, [n]), n, []) do
      reason = "from folded ##{n}: #{w.reason}"

      case had[w.number] do
        %{} = old ->
          %{
            on: w.number,
            reason: "#{old.reason}; #{reason}",
            spin_off: Map.get(old, :spin_off) == true or spin_kind?(h, source, w.number),
            again: true
          }

        nil ->
          %{on: w.number, reason: reason, spin_off: spin_kind?(h, source, w.number)}
      end
    end
  end

  # The fold's moved waits checked together before anything is written
  # (sunna/queue#8): the source gains the filing's waits, and each task
  # waiting on the filing waits on the source instead. Every loop they
  # could close passes through the source.
  defp fold_loop(h, n, source, waits) do
    house = Reads.waits(h).waits
    waiters = for {t, ons} <- house, n in ons, t not in [n, source], do: t
    gained = for w <- waits, w.on != source, do: w.on

    graph =
      house
      |> Map.delete(n)
      |> Map.new(fn {t, ons} -> {t, List.delete(ons, n)} end)
      |> then(fn g ->
        Enum.reduce(waiters, g, &Map.update(&2, &1, [source], fn o -> [source | o] end))
      end)
      |> Map.update(source, gained, &(&1 ++ gained))

    case Enum.find(Map.get(graph, source, []), &reaches?(graph, &1, source, MapSet.new())) do
      nil ->
        :ok

      on ->
        {:error,
         Error.new(:sunna_queue_wait_refused, :sunna_desk_fold_loop,
           named:
             "folding ##{n} would make ##{source} wait on ##{on}, which already waits on ##{source}: accept it instead, or remove a wait first"
         )}
    end
  end

  defp reaches?(_graph, to, to, _seen), do: true

  defp reaches?(graph, from, to, seen) do
    if MapSet.member?(seen, from),
      do: false,
      else: Enum.any?(Map.get(graph, from, []), &reaches?(graph, &1, to, MapSet.put(seen, from)))
  end

  # Every open task waiting on the folded filing now waits on the source
  # (sunna/queue#8).
  defp move_waiters(h, n, source, actor) do
    waiters =
      Scope.platform(fn ->
        Repo.all(
          from(w in S.TaskWait,
            join: t in S.Task,
            on: t.household_id == w.household_id and t.number == w.task,
            where:
              w.household_id == ^h and w.waits_on == ^n and t.status == "open" and
                t.number != ^source,
            select: w.task
          )
        )
      end)

    Enum.reduce_while(waiters, :ok, fn waiter, :ok ->
      with {:ok, _} <-
             dispatch(h, %C.SetTaskWait{
               at: nil,
               actor: Actor.platform(),
               task: waiter,
               on: source,
               reason: "##{n}, which it waited on, was folded into ##{source}",
               spin_off: spin_kind?(h, waiter, source),
               by: "platform",
               waits: Reads.waits(h)
             }),
           {:ok, _} <-
             dispatch(h, %C.ClearTaskWait{
               at: nil,
               actor: actor,
               task: waiter,
               on: n,
               how: "folded",
               heads: held_heads(h, waiter),
               note: Rules.graph_wait_cleared_words(n, waiter, "folded")
             }) do
        {:cont, :ok}
      else
        error -> {:halt, error}
      end
    end)
  end

  # The hold's release (sunna/queue#7), and the held close taken up or
  # returned in the same command.
  defp release(h, page, how, actor, note) do
    case page.task.filing do
      %{"attached" => %{"task" => source, "act" => act}} ->
        head = held_head(h, source, act)

        ok(
          dispatch(h, %C.ReleaseHold{
            at: nil,
            actor: actor,
            task: source,
            act: act,
            filing: page.task.number,
            how: how,
            head: head,
            note: "##{page.task.number} #{how}" <> if(note, do: ": " <> note, else: "")
          })
        )
        |> then(fn :ok ->
          freed(h)
          {:ok, page.task.number}
        end)

      _ ->
        freed(h)
        {:ok, page.task.number}
    end
  end

  # Anything else the decision freed with no head read (a spin-off wait
  # it ended, cleared by the release manager, which reads no heads) is
  # taken up with its head now.
  defp freed(h), do: take_all_free(h)

  # ---- a held approval's head (sunna/queue#7) ----

  @doc """
  A held step's artifact head read now, for a held approval taken up on
  any path (sunna/queue#7, example 21): a sha; `:none` where the step has
  no artifact or none whose head the platform reads, so the pin stands
  alone; `{:unreadable, why}` where the read failed, which returns the
  approval. Read through the wake port, since heads are read where the
  repositories are.
  """
  @spec head_now(String.t(), pos_integer(), String.t()) ::
          String.t() | :none | {:unreadable, String.t()}
  def head_now(h, task, act) do
    case activity(h, task, act) do
      %{artifact: artifact} when is_binary(artifact) -> read_head(h, artifact)
      _no_artifact -> :none
    end
  end

  @doc "The task's held reviews' heads read now, by step, for a clearing that may free them (sunna/queue#7, #11)."
  @spec held_heads(String.t(), pos_integer()) :: %{String.t() => term()}
  def held_heads(h, task) do
    for %{type: "review", artifact: artifact} = a <- held_acts(h, task),
        is_binary(artifact),
        into: %{},
        do: {a.act_id, read_head(h, artifact)}
  end

  @doc """
  Takes up every held close of a task that nothing holds now, each with
  its head read now (sunna/queue#7, #11): what a release or a clearing
  freed with no head read, and at every boot. One still held is left.
  """
  @spec take_free(String.t(), pos_integer()) :: :ok
  def take_free(h, task) do
    for %{held_by: []} = a <- held_acts(h, task) do
      dispatch(h, %C.TakeHeldClose{
        actor: Actor.platform(),
        at: nil,
        task: task,
        act: a.act_id,
        head: head_now(h, task, a.act_id)
      })
    end

    :ok
  end

  # Read only when a close waits there to take effect.
  defp held_head(h, task, act) do
    if match?(%{held_close: %{}}, activity(h, task, act)), do: head_now(h, task, act)
  end

  defp held_acts(h, task) do
    Scope.platform(fn ->
      Repo.all(
        from(a in S.Activity,
          where: a.household_id == ^h and a.task == ^task and not is_nil(a.held_close)
        )
      )
    end)
  end

  defp activity(h, task, act) do
    Scope.platform(fn ->
      Repo.one(
        from(a in S.Activity,
          where: a.household_id == ^h and a.task == ^task and a.act_id == ^act
        )
      )
    end)
  end

  defp read_head(h, artifact) do
    port = Config.fetch!(:sunna, :wake)

    if Code.ensure_loaded?(port) and function_exported?(port, :queue_head_read, 2) do
      case port.queue_head_read(h, artifact) do
        {:ok, sha} when is_binary(sha) -> sha
        :none -> :none
        {:unreadable, why} -> {:unreadable, to_string(why)}
      end
    else
      {:unreadable, "no head reader is wired"}
    end
  end

  # ---- checks ----

  @doc """
  The source a filing still in triage is folding into, or nil
  (sunna/queue#9): the fold's first write landed on the source and its
  close as folded has not. Meanwhile it takes no other decision, and
  `reconcile/1` finishes the fold.
  """
  @spec folding_into(String.t(), pos_integer()) :: pos_integer() | nil
  def folding_into(h, n), do: h |> fold_of(n) |> elem(0)

  # The source and step a filing still in triage is folding into, read
  # off the source's history; `{nil, nil}` for none.
  defp fold_of(h, n) do
    Scope.platform(fn ->
      Repo.one(
        from(t in S.Task,
          join: x in S.History,
          on: x.household_id == t.household_id and x.task == t.source_task,
          where:
            t.household_id == ^h and t.number == ^n and t.triage == "open" and
              x.what == "folded" and x.outcome == ^to_string(n),
          limit: 1,
          select: {t.source_task, x.act_id}
        )
      )
    end) || {nil, nil}
  end

  @doc """
  Finishes every fold into `source` that stopped partway, before the
  source closes (sunna/queue#9): its drop, its archive and a mark
  answered with drop. The filing ends folded, so nothing is left folding
  into a closed task; the source's close then names the work it owes.
  """
  @spec finish_folds_into(String.t(), pos_integer()) :: :ok | {:error, Error.t()}
  def finish_folds_into(h, source) when is_integer(source) do
    rows =
      Scope.platform(fn ->
        Repo.all(
          from(t in S.Task,
            where: t.household_id == ^h and t.triage == "open" and t.source_task == ^source
          )
        )
      end)

    Enum.reduce_while(rows, :ok, fn t, :ok ->
      case fold_of(h, t.number) do
        {^source, act} ->
          continue(finish_fold(h, t, source, act, "completed as its source closed"))

        _not_folding ->
          {:cont, :ok}
      end
    end)
  end

  def finish_folds_into(_h, _source), do: :ok

  defp continue(:ok), do: {:cont, :ok}
  defp continue({:ok, _}), do: {:cont, :ok}
  defp continue(error), do: {:halt, error}

  @doc "Refuses a decision on a filing that is folding into its source (sunna/queue#9)."
  @spec not_folding(String.t(), pos_integer() | map()) :: :ok | {:error, Error.t()}
  def not_folding(h, %{task: %{number: n}}), do: not_folding(h, n)

  def not_folding(h, n) when is_integer(n) do
    case folding_into(h, n) do
      nil ->
        :ok

      source ->
        {:error,
         Error.new(:sunna_queue_triage_refused, :sunna_desk_folding,
           named:
             "task ##{n} is folding into ##{source}: it takes no other decision while the fold completes"
         )}
    end
  end

  def not_folding(_h, _n), do: :ok

  @doc """
  The hold a filing in triage put on its source, released when it closes
  outside the triage buttons (sunna/queue#6, #7): its owner's own drop or
  archive, a witness's drop, a mark answered with drop, released as the
  filing's triage now reads (withdrawn or dropped). `page` is the filing
  as read before it closed; the held close is taken up or returned in
  the same command.
  """
  @spec closed_in_triage(String.t(), map() | nil, Actor.t(), String.t() | nil) :: :ok
  def closed_in_triage(h, %{task: %{triage: "open"}} = page, actor, note) do
    TaskMoves.locked(h, fn ->
      case Reads.task(h, page.task.number) do
        %{task: %{triage: state}} when state not in [nil, "open"] ->
          release(h, page, state, actor, note)

        _still_open ->
          :ok
      end
    end)

    :ok
  end

  def closed_in_triage(_h, _page, _actor, _note), do: :ok

  defp in_triage(h, n) do
    case Reads.task(h, n) do
      %{task: %{triage: "open"}} = page ->
        {:ok, page}

      %{task: %{triage: state, triage_decision: %{} = d, triage_decided_at: at}}
      when is_binary(state) ->
        {:error,
         Error.new(:sunna_queue_triage_decided, :sunna_desk_decided,
           named: "task ##{n} was #{state} by #{d["by"]} at #{DateTime.to_iso8601(at)}"
         )}

      %{} ->
        {:error,
         Error.new(:sunna_queue_triage_refused, :sunna_desk_not_in_triage,
           named: "task ##{n} is not in triage"
         )}

      nil ->
        {:error, Error.new(:sunna_queue_no_such_task, :sunna_desk_no_task)}
    end
  end

  @doc """
  Whether this conversation may decide this filing (sunna/queue#12): a
  witness anywhere; a resident from her main conversation or a delegated
  session; never from the filing conversation, nor a session fired from
  it; never a work run, round, free time, check-in or coder.
  """
  def decider(page, %Actor{kind: :witness}, ctx), do: not_filing_conversation(page, ctx)

  def decider(page, %Actor{kind: :resident}, ctx) do
    if ctx[:surface] in @deciding,
      do: not_filing_conversation(page, ctx),
      else:
        {:error,
         Error.new(:sunna_queue_triage_refused, :sunna_desk_surface,
           named:
             "triage is decided by a witness, or by a resident from her main conversation or a delegated session; not from #{surface_words(ctx[:surface])}"
         )}
  end

  def decider(_page, _actor, _ctx),
    do:
      {:error,
       Error.new(:sunna_queue_triage_refused, :sunna_desk_actor,
         named: "triage is decided by a witness, or by a resident from her main conversation"
       )}

  defp not_filing_conversation(page, ctx) do
    filed = (page.task.filing || %{})["conversation"]

    if is_binary(filed) and
         filed in Enum.reject([ctx[:conversation], ctx[:fired_from]], &is_nil/1),
       do:
         {:error,
          Error.new(:sunna_queue_triage_refused, :sunna_desk_filing_conversation,
            named:
              "task ##{page.task.number} was filed from this conversation#{if ctx[:fired_from] == filed, do: " (the one that fired this session)", else: ""}: a witness, another resident, or a session fired from elsewhere decides it"
          )},
       else: :ok
  end

  defp surface_words(nil), do: "here"
  defp surface_words("work"), do: "a work run"
  defp surface_words("round"), do: "a round"
  defp surface_words("free_time"), do: "free time"
  defp surface_words("coder"), do: "a coder's conversation"
  defp surface_words(other), do: "a #{String.replace(other, "_", " ")} conversation"

  defp unmarked(%{task: %{mark: %{} = m, number: n}}, what),
    do:
      {:error,
       Error.new(:sunna_queue_invalid, :sunna_desk_questionable,
         named:
           "task ##{n} is questionable (#{m["marker"]} asked #{m["question"]}): it cannot be #{what} until the mark ends"
       )}

  defp unmarked(_page, _what), do: :ok

  defp attached(%{task: %{filing: %{"attached" => %{"task" => t, "act" => a}}}}),
    do: {:ok, %{task: t, act: a}}

  defp attached(%{task: %{number: n}}),
    do:
      {:error,
       Error.new(:sunna_queue_fold_refused, :sunna_desk_unattached,
         named: "task ##{n} is not attached to a step, so it cannot be folded"
       )}

  # A resident folds only into a source she owns (sunna/queue#12).
  defp folder(_h, _source, %Actor{kind: :witness}), do: :ok

  defp folder(h, source, actor) do
    me = Rules.assignee_of_actor(actor)

    case Reads.task(h, source) do
      %{task: %{owner: ^me}} ->
        :ok

      %{task: %{owner: owner}} ->
        {:error,
         Error.new(:sunna_queue_fold_refused, :sunna_desk_not_owner,
           named:
             "##{source} is #{owner}'s, and only its owner or a witness changes its outcome: accept or drop instead"
         )}

      nil ->
        {:error, Error.new(:sunna_queue_no_such_task, :sunna_desk_no_source)}
    end
  end

  # A label is required, known and not retired (sunna/backlog#3): the
  # given ones, or else the filing's proposals.
  defp labels(h, page, attrs) do
    given = Enum.filter(List.wrap(attrs[:labels]), &is_binary/1)

    labels =
      cond do
        given != [] -> given
        (page.task.labels || []) != [] -> page.task.labels
        true -> Enum.filter(List.wrap((page.task.filing || %{})["labels"]), &is_binary/1)
      end

    known = Backlog.board_labels(Scope.platform(fn -> Repo.get(S.State, h) end))

    cond do
      labels == [] ->
        {:error,
         Error.new(:sunna_queue_invalid, :sunna_desk_no_label,
           named: "an accept needs a label (sunna/backlog#3)"
         )}

      bad = Enum.find(labels, &(not match?(%{"retired" => false}, known[&1]))) ->
        {:error,
         Error.new(:sunna_queue_invalid, :sunna_desk_label,
           named: "#{bad} is no live label of this house"
         )}

      true ->
        {:ok, labels}
    end
  end

  # A priority given with the accept (sunna/backlog#12): checked by the
  # household's own decision on it before anything is written, so a
  # refused one refuses the accept whole; none given keeps the task's own.
  defp given_priority(h, page, attrs, actor) do
    case priority_arg(attrs[:priority]) do
      :keep ->
        {:ok, :keep}

      value ->
        n = page.task.number

        with :ok <-
               ResidentTriage.priority_check(h, n, value, actor, %{house: true, coder: false}),
             do: {:ok, value}
    end
  end

  defp priority_arg(nil), do: :keep
  defp priority_arg("none"), do: nil
  defp priority_arg(n) when is_integer(n), do: n

  defp priority_arg(v) when is_binary(v) do
    case Integer.parse(String.trim(v)) do
      {n, ""} -> n
      _ -> v
    end
  end

  defp priority_arg(v), do: v

  defp set_priority(_h, _n, :keep, _actor), do: :ok

  defp set_priority(h, n, value, actor) do
    args = %{"task" => n, "priority" => value || "none"}

    case ResidentTriage.priority(h, args, actor, %{house: true, coder: false}) do
      {:ok, _} -> :ok
      error -> error
    end
  end

  # A batch: the one given, else the one proposed, else a rule batch the
  # labels and the priority match (sunna/backlog#12).
  defp batch(h, page, attrs, labels, priority) do
    board = Scope.platform(fn -> Backlog.board_load(Repo, h, :live) end)
    hands = for %{batch_kind: "hand", number: n} <- board.rows, do: n
    wanted = attrs[:batch] || (page.task.filing || %{})["batch"]

    cond do
      is_integer(wanted) and wanted in hands ->
        {:ok, wanted}

      is_integer(wanted) ->
        {:error,
         Error.new(:sunna_queue_invalid, :sunna_desk_batch,
           named: "batch #{wanted} is no hand batch of this house"
         )}

      true ->
        by_rule(board, page, labels, priority)
    end
  end

  defp by_rule(board, page, labels, priority) do
    task = Map.put(page.task, :labels, labels)
    task = if priority == :keep, do: task, else: Map.put(task, :priority, priority)

    case Backlog.board_claim_on(board, task) do
      {n, rule} when is_integer(n) and is_binary(rule) ->
        {:ok, nil}

      _ ->
        {:error,
         Error.new(:sunna_queue_invalid, :sunna_desk_no_batch,
           named: "an accept needs a batch, or labels a rule batch claims (sunna/backlog#3)"
         )}
    end
  end

  # The decider's labels on the accepted task: her authority over its
  # labels is the accept's (sunna/backlog#3).
  defp set_labels(h, page, labels, actor) do
    add = labels -- (page.task.labels || [])
    remove = (page.task.labels || []) -- labels

    if add ++ remove == [] do
      :ok
    else
      me = Rules.assignee_of_actor(actor)

      case Commands.queue_dispatch(%C.ChangeBoard{
             id: h,
             actor: actor,
             at: Clock.now(),
             data: %{"task" => page.task.number, "add" => add, "remove" => remove},
             action: "task_labels",
             revision: Ecto.UUID.generate(),
             expected_revision: board_revision(h),
             owner: me,
             holders: [me],
             witness: nil
           }) do
        {:ok, _} -> :ok
        error -> error
      end
    end
  end

  defp board_revision(h),
    do: Scope.platform(fn -> Backlog.board_load(Repo, h, :live) end).revision

  defp place(_h, _n, nil, _actor), do: :ok

  defp place(h, n, batch, actor) do
    case Commands.queue_dispatch(%C.PlaceTask{
           id: h,
           actor: actor,
           at: Clock.now(),
           task: n,
           batch: batch,
           # The board's revision is the arrangement's; a placement
           # changes membership only, so an arrangement read before it
           # still holds (sunna/backlog#3).
           revision: nil
         }) do
      {:ok, _} -> :ok
      error -> error
    end
  end

  # The source's spin-off wait at the accept (sunna/queue#11): set or
  # cleared by the source's owner or a witness; anyone else leaves it.
  # From a delegated session, the wait is the source's, so changing it
  # needs the source on the session's scope list too (sunna/work#6).
  defp source_wait(h, page, attrs, actor, ctx) do
    with %{"task" => source} <- (page.task.filing || %{})["attached"] || source_named(page),
         want when is_boolean(want) <- attrs[:source_waits],
         true <- may_change_wait?(h, source, actor),
         true <- listed?(ctx, source) do
      waits = Map.get(Reads.task_waits(h, [source]), source, [])
      has = Enum.any?(waits, &(&1.number == page.task.number))
      wait_plan(h, source, page.task.number, want, has, attrs[:note])
    else
      _ -> {:ok, nil}
    end
  end

  # What the accept will do to the source's wait, checked now so a
  # refusal comes before any write: a loop, or a clear with no note.
  defp wait_plan(_h, _source, _n, same, same, _note), do: {:ok, {:same, same}}

  defp wait_plan(h, source, n, true, false, _note) do
    %{known: known, waits: waits} = Reads.waits(h)

    case Rules.graph_block_verdict(known, waits, source, n) do
      :ok ->
        {:ok, {:set, source, n}}

      _refused ->
        {:error,
         Error.new(:sunna_queue_wait_refused, :sunna_desk_wait_loop,
           named: "##{source} waiting on ##{n} would close a loop of waits",
           shown: %{task: source, on: n}
         )}
    end
  end

  defp wait_plan(_h, source, n, false, true, note) do
    case Rules.words_fault(note, Rules.words()) do
      nil ->
        {:ok, {:clear, source, n, note}}

      :blank ->
        {:error,
         Error.new(:sunna_queue_invalid, :sunna_desk_clear_note,
           named: "clearing the source's wait on its spin-off needs a note"
         )}

      {:long, len} ->
        {:error,
         Error.new(:sunna_queue_invalid, :sunna_desk_clear_note_long,
           named: Rules.too_long_words("the note clearing the wait", len, Rules.words())
         )}
    end
  end

  defp listed?(%{scope: scope}, source) when is_list(scope), do: source in scope
  defp listed?(_ctx, _source), do: true

  defp source_named(%{task: %{source_task: s}}) when is_integer(s), do: %{"task" => s}
  defp source_named(_page), do: nil

  defp may_change_wait?(_h, _source, %Actor{kind: :witness}), do: true

  defp may_change_wait?(h, source, actor) do
    me = Rules.assignee_of_actor(actor)
    match?(%{task: %{owner: ^me}}, Reads.task(h, source))
  end

  defp change_wait(_h, nil, _actor), do: {:ok, nil}
  defp change_wait(_h, {:same, same}, _actor), do: {:ok, same}

  defp change_wait(h, {:set, source, n}, actor) do
    with {:ok, _} <-
           dispatch(h, %C.SetTaskWait{
             at: nil,
             actor: actor,
             task: source,
             on: n,
             reason: "its spin-off ##{n} is needed (set at the accept)",
             spin_off: true,
             waits: Reads.waits(h)
           }),
         do: {:ok, true}
  end

  defp change_wait(h, {:clear, source, n, note}, actor) do
    with {:ok, _} <-
           dispatch(h, %C.ClearTaskWait{
             at: nil,
             actor: actor,
             task: source,
             on: n,
             how: "removed",
             heads: held_heads(h, source),
             note: note
           }),
         do: {:ok, false}
  end

  # ---- restart ----

  @doc """
  Completes what a transition left partway (sunna/queue#7, #9), run at
  every boot and safe to repeat: a fold stopped after its first write is
  finished (its waiters moved, the filing closed as folded, the hold
  released); a folded filing's waiters still on it move to its source; a
  filing in triage attached to an open step that holds nothing gets its
  hold; a decided filing whose step still reads held by it is released.
  """
  def reconcile(h) do
    rows =
      Scope.platform(fn ->
        Repo.all(from(t in S.Task, where: t.household_id == ^h and not is_nil(t.triage)))
      end)

    for %{filing: %{"attached" => %{"task" => source, "act" => act}}} = t <- rows,
        do: reconcile_one(h, t, source, act)

    # A fold stopped partway on a filing its source's close unattached.
    for %{triage: "open", filing: %{"attached" => nil}} = t <- rows,
        {source, act} <- [fold_of(h, t.number)],
        is_integer(source),
        do: finish_fold(h, t, source, act)

    # A held close freed with no head read, taken up with its head now.
    take_all_free(h)
  end

  @doc """
  Takes up every held close in the house that nothing holds now, each
  with its head read now (sunna/queue#7, #11): after a move that may have
  freed one with no head read (a completion or drop whose waits the
  release manager cleared), and at every boot. Usually none.
  """
  @spec take_all_free(String.t()) :: :ok
  def take_all_free(h), do: take_free_passes(h, free_count(h))

  # Pass after pass while one takes something up: a close taken up may
  # complete its task and so free another's, tried earlier in the pass
  # while its wait still stood. A pass that leaves as many held as it
  # found (a close still waiting, or one read no head) ends it.
  defp take_free_passes(_h, 0), do: :ok

  defp take_free_passes(h, count) do
    for task <- free_held(h), do: take_free(h, task)

    case free_count(h) do
      fewer when fewer < count -> take_free_passes(h, fewer)
      _same -> :ok
    end
  end

  defp free_count(h) do
    Scope.platform(fn ->
      Repo.aggregate(
        from(a in S.Activity,
          where: a.household_id == ^h and not is_nil(a.held_close) and a.held_by == ^[]
        ),
        :count
      )
    end)
  end

  defp free_held(h) do
    Scope.platform(fn ->
      Repo.all(
        from(a in S.Activity,
          where: a.household_id == ^h and not is_nil(a.held_close) and a.held_by == ^[],
          distinct: true,
          select: a.task
        )
      )
    end)
  end

  defp reconcile_one(h, t, source, act) do
    # A fold stopped between its decision and its last waiter moved.
    if t.triage == "folded", do: move_waiters(h, t.number, source, Actor.platform())
    held = held_by(h, act)

    cond do
      t.triage == "open" and folding_into(h, t.number) == source ->
        finish_fold(h, t, source, act)

      t.triage == "open" and t.number not in held ->
        dispatch(h, %C.HoldStep{
          actor: Actor.platform(),
          at: nil,
          task: source,
          act: act,
          filing: t.number
        })

      t.triage != "open" and t.number in held ->
        dispatch(h, %C.ReleaseHold{
          at: nil,
          actor: Actor.platform(),
          task: source,
          act: act,
          filing: t.number,
          how: t.triage,
          head: held_head(h, source, act),
          note: "completed on restart"
        })

      true ->
        :ok
    end
  end

  # A fold stopped after its first write (sunna/queue#9): the waiters
  # moved, the filing closed as folded and the hold released, each write
  # safe to repeat.
  defp finish_fold(h, t, source, act, why \\ "completed on restart") do
    TaskMoves.locked(h, fn ->
      platform = Actor.platform()

      with :ok <- move_waiters(h, t.number, source, platform),
           {:ok, _} <-
             dispatch(h, %C.DecideTriage{
               at: nil,
               actor: platform,
               task: t.number,
               what: "folded",
               fold: %{source: source, act: act},
               note: "folded into ##{source} (#{why})"
             }),
           {:ok, page} <- page(h, t.number) do
        release(h, page, "folded", platform, why)
      end
    end)
  end

  defp page(h, n) do
    case Reads.task(h, n) do
      nil -> {:error, Error.new(:sunna_queue_no_such_task, :sunna_desk_fold_reread)}
      page -> {:ok, page}
    end
  end

  defp held_by(h, act) do
    Scope.platform(fn ->
      Repo.one(
        from(a in S.Activity,
          where: a.household_id == ^h and a.act_id == ^act,
          select: a.held_by
        )
      )
    end) || []
  end

  # ---- reads ----

  @doc """
  The triage list (sunna/queue#13): attached filings first, then the
  rest, oldest first in each; `decided` the last seven days' decisions,
  or all of them with `all: true`.
  """
  def list(h, opts \\ []) do
    rows =
      Scope.platform(fn ->
        Repo.all(
          from(t in S.Task,
            where: t.household_id == ^h and not is_nil(t.triage) and is_nil(t.archived_at),
            order_by: [t.opened_at, t.number]
          )
        )
      end)

    since = DateTime.add(Clock.now(), -7 * 86_400, :second)
    open = Enum.filter(rows, &(&1.triage == "open"))

    decided =
      rows
      |> Enum.filter(&recent?(&1, since, opts[:all] == true))
      |> Enum.sort_by(& &1.triage_decided_at, {:desc, DateTime})

    {attached, loose} = Enum.split_with(open, &match?(%{"attached" => %{}}, &1.filing || %{}))
    offers = priority_offers(h, open, opts)

    %{
      open: Enum.map(attached ++ loose, &entry(h, &1, offers)),
      decided: Enum.map(decided, &decided_entry/1),
      count: length(open),
      holding: length(attached)
    }
  end

  defp recent?(t, since, all?) do
    t.triage != "open" and not is_nil(t.triage_decided_at) and
      (all? or DateTime.compare(t.triage_decided_at, since) != :lt)
  end

  @doc "How many tasks are in triage, and how many of them hold a step (the Work header's count)."
  def count(h) do
    Scope.platform(fn ->
      Repo.all(
        from(t in S.Task,
          where: t.household_id == ^h and t.triage == "open" and is_nil(t.archived_at),
          select: t.filing
        )
      )
    end)
    |> then(
      &%{
        count: length(&1),
        holding: Enum.count(&1, fn f -> match?(%{"attached" => %{}}, f || %{}) end)
      }
    )
  end

  # Whether the reader may set each one's priority (sunna/queue#46), read
  # when the list names its reader.
  defp priority_offers(h, open, opts) do
    case opts[:actor] do
      %Actor{} = actor ->
        ResidentTriage.priority_offers(h, Enum.map(open, & &1.number), actor, opts) || %{}

      _none ->
        nil
    end
  end

  defp entry(h, t, offers) do
    filing = t.filing || %{}
    attached = filing["attached"]
    folding = attached && folding_into(h, t.number)

    %{
      number: t.number,
      title: t.title,
      outcome: t.outcome,
      owner: t.owner,
      filer: filing["filer"],
      filed_at: t.opened_at,
      conversation: filing["conversation"],
      surface: filing["surface"],
      attached: attached,
      named: filing["named"],
      # The filer's proposals, as filed (sunna/backlog#3), and the source's
      # outcome as it reads now, which a fold carries back as `read`.
      proposed: %{batch: filing["batch"], labels: filing["labels"] || []},
      source_outcome: attached && source_outcome(h, attached),
      holds: attached && holds(h, attached),
      waits_on: Map.get(Reads.task_waits(h, [t.number]), t.number, []),
      # Whether its source waits on it now (sunna/queue#11), read off the
      # waits rather than what the filing said.
      source_waits: spun_on?(h, t.number),
      requirements: requirements(t, filing),
      fold: if(attached, do: "open", else: "not attached to a step"),
      # Whether each decision is open now and, when not, why (sunna/queue#13);
      # a filing folding into its source takes none (sunna/queue#9).
      folding: folding,
      actions:
        if(folding,
          do: Map.new([:accept, :fold, :drop], &{&1, "folding into ##{folding}"}),
          else: %{accept: accept_closed(t), fold: fold_closed(h, attached, t), drop: nil}
        )
        |> with_priority_offer(offers, t.number),
      # Its priority as it stands (sunna/queue#16), which an accept keeps
      # unless it gives another (sunna/backlog#12).
      priority: t.priority,
      template: t.template,
      mark: t.mark
    }
  end

  # The priority control is no decision: a filing folding into its source
  # still takes a priority, as any task in triage does (sunna/queue#20).
  defp with_priority_offer(actions, nil, _n), do: actions

  defp with_priority_offer(actions, offers, n) do
    case Map.get(offers, n) do
      %{offered: true} -> Map.put(actions, :priority, nil)
      %{reason: why} -> Map.put(actions, :priority, why)
      nil -> actions
    end
  end

  defp requirements(t, filing),
    do: %{
      batch: requirement(t.batch || filing["batch"], filing["batch"]),
      labels: requirement(t.labels != [] && t.labels, filing["labels"] != [] && filing["labels"]),
      layers: "filled"
    }

  defp accept_closed(%{mark: m}) when is_map(m), do: "marked questionable: its mark ends first"
  defp accept_closed(_t), do: nil

  defp fold_closed(_h, nil, _t), do: "fold back: not attached to a step"

  defp fold_closed(_h, _attached, %{mark: m}) when is_map(m),
    do: "marked questionable: its mark ends first"

  defp fold_closed(h, %{"act" => act, "task" => source}, _t) do
    row = Scope.platform(fn -> Repo.get_by(S.Activity, household_id: h, act_id: act) end)
    src = Scope.platform(fn -> Repo.get_by(S.Task, household_id: h, number: source) end)

    if is_map(src) and is_map(src.mark),
      do: "its source ##{source} is marked: folding waits for its mark to end",
      else: step_closed(h, row, act)
  end

  defp fold_closed(_h, _attached, _t), do: nil

  defp step_closed(_h, nil, _act), do: nil

  defp step_closed(h, %{type: "review", throwback: nil} = row, act) do
    if earlier_work?(h, row), do: nil, else: "fold back: no work step before #{act} can take it"
  end

  defp step_closed(_h, %{type: "review"}, _act), do: nil

  defp step_closed(_h, row, act) do
    if row.type in Triage.work_types(), do: nil, else: "fold back: #{act} takes no work"
  end

  defp earlier_work?(h, row) do
    work = Triage.work_types()

    Scope.platform(fn ->
      Repo.exists?(
        from(a in S.Activity,
          where:
            a.household_id == ^h and a.task == ^row.task and a.layer < ^row.layer and
              a.type in ^work
        )
      )
    end)
  end

  defp source_outcome(h, %{"task" => source}) do
    Scope.platform(fn ->
      Repo.one(
        from(t in S.Task,
          where: t.household_id == ^h and t.number == ^source,
          select: t.outcome
        )
      )
    end)
  end

  defp source_outcome(_h, _attached), do: nil

  defp spun_on?(h, n) do
    Scope.platform(fn ->
      Repo.exists?(
        from(w in S.TaskWait,
          where: w.household_id == ^h and w.waits_on == ^n and w.spin_off == true
        )
      )
    end)
  end

  defp holds(h, %{"act" => act}) do
    row = Scope.platform(fn -> Repo.get_by(S.Activity, household_id: h, act_id: act) end)

    row &&
      %{
        act: act,
        holder: row.assignee,
        close_waiting: not is_nil(row.held_close),
        type: row.type,
        takes_work: row.type in Triage.work_types() or row.type == "review"
      }
  end

  defp requirement(v, _proposed) when v not in [nil, false, []], do: "filled"
  defp requirement(_v, p) when p not in [nil, false, []], do: "proposed"
  defp requirement(_v, _p), do: "missing"

  defp decided_entry(t) do
    d = t.triage_decision || %{}

    %{
      number: t.number,
      title: t.title,
      what: t.triage,
      by: d["by"],
      at: t.triage_decided_at,
      conversation: d["conversation"],
      note: d["note"],
      batch: d["batch"],
      labels: d["labels"],
      source: d["source"]
    }
  end

  # ---- dispatch ----

  defp dispatch(h, command) do
    command =
      command
      |> Map.put(:id, h)
      |> Map.put(:at, Clock.now())
      |> Map.update!(:actor, &(&1 || Actor.platform()))

    TaskMoves.dispatch_move(command)
  end

  defp ok({:ok, _}), do: :ok
  defp ok(:ok), do: :ok
  defp ok(error), do: error
end
