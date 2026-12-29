defmodule Oneiroi.Sunna.Wakes.TaskRounds do
  @moduledoc """
  Rounds in a task's thread and its work document threads
  (seshat/turns#2, sunna/wakes#5), and the mention chain sessions trade
  in a thread (seshat/turns#3).

  - **One a thread.** A person's post starts a round in the thread it was
    written in, or joins the one running there; a task's thread and each
    work document thread are counted apart. Its state is a row of
    `sunna_task_round`, so a restart loses nothing.
  - **Who, in what order.** The residents on the task (its owner, a step's
    holder in any layer, her coder's step counting as hers), one turn at
    a time, each in her task session (`Oneiroi.Sunna.Work`'s
    `task_turn/1`). The build's order: anyone the post names first, in
    the order named; then the others by the task's layers, then its
    owner; last, a resident whose main-chat post started it. The worker
    (sunna/coder#3) has a turn in the first pass when the starting post
    addresses it, and one more each time a person's post joining the
    round addresses it again; the round never waits on it.
  - **Its end.** A pass in which nobody posted ends it, leaving no note.
    The witness can stop it. A closed task's round ends at its next turn.
  - **Idempotent.** A turn's end (`turn_ended/4`) moves the round only
    when it names the round, pass and resident whose turn is out now; a
    turn told twice moves it once.
  - **A restart loses none.** A turn whose job a stopped node lost (left
    executing and discarded by Lifeline, never inserted, or a late answer
    never settled) is found by a sweep (`recover/0`, at boot and every
    minute) and its round moved on as if it ended; a turn still waiting,
    snoozing, running or running on in her session is left alone, and a
    job the round has moved past never wakes her (`turn_out_now?/4`).
  """

  require Logger

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Coder
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Store.Queue.TaskRound
  alias Oneiroi.Sunna.Work

  # ---- who is on the task ----

  @doc """
  The residents on the task, in the round's order before anyone is named
  first: each step's holder by its layers (her coder's counted as hers),
  then the owner. [] for a task the queue has not.
  """
  @spec on_task(String.t(), pos_integer()) :: [String.t()]
  def on_task(household_id, task) do
    case Queue.task(household_id, task) do
      %{task: t, layers: layers} ->
        holders = for c <- List.flatten(layers), id = resident_of(c.assignee), do: id
        Enum.uniq(holders ++ List.wrap(resident_of(t.owner)))

      _none ->
        []
    end
  end

  @doc "Whether the task is open."
  @spec open?(String.t(), pos_integer()) :: boolean()
  def open?(household_id, task),
    do: match?(%{task: %{status: "open"}}, Queue.task(household_id, task))

  @doc "A resident's id from a member or a step's holder: `resident:<id>` and `coder:<id>` alike; nil else."
  @spec resident_of(String.t() | nil) :: String.t() | nil
  def resident_of("resident:" <> id), do: id
  def resident_of("coder:" <> id), do: id
  def resident_of("claude-code:" <> id), do: id
  def resident_of(_other), do: nil

  # ---- a person's post ----

  @first_pass "A round started in this thread, and this is your turn in its first pass."
  @addressed_again "A post addresses you in this thread's running round, and this is your one turn for it."

  @doc """
  A person's post in a task's thread or a work document thread
  (seshat/turns#2): joins the round running in `thread`, or starts one.
  `post` names `task`, `thread`, `reply`, `by` (the poster's member
  string), `starter` (her resident id when a resident wrote it from her
  main chat, else nil), `named` (resident ids named first), `worker`
  (whether it addresses the worker) and, in a work document thread,
  `doc` and `doc_commit` (the draft it was written against).
  `{:started, round_id}`, `{:joined, round_id}`, or `:none` when the
  task has nobody to take turns.
  """
  @spec person_post(String.t(), map()) :: {:started | :joined, String.t()} | :none
  def person_post(household_id, %{thread: thread} = post) do
    result =
      locked(household_id, thread, fn row ->
        if running?(row), do: join(row, post), else: start(household_id, row, post)
      end)

    case result do
      {:started, id} ->
        if post[:worker], do: worker_turn(household_id, post, @first_pass)
        _ = advance(household_id, thread)
        {:started, id}

      # Addressed again while the round runs (seshat/turns#2, sunna/coder#3):
      # one turn, still not waited on.
      {:joined, id} ->
        if post[:worker], do: worker_turn(household_id, post, @addressed_again)
        {:joined, id}

      other ->
        other
    end
  end

  defp join(row, post) do
    replies = Enum.uniq(row.replies ++ [post.reply])

    {:ok, _} =
      row
      |> change(posted: true, reply: post.reply, replies: replies, chain: 0)
      |> Repo.update()

    {:joined, row.round_id}
  end

  defp start(household_id, row, post) do
    residents = on_task(household_id, post.task)
    named = Enum.filter(post[:named] || [], &(&1 in residents))
    starter = if post[:starter] in residents, do: [post[:starter]], else: []
    order = Enum.uniq(named ++ (residents -- (named ++ starter)) ++ starter)

    if order == [] do
      _ = reset_chain(row)
      :none
    else
      id = Ecto.UUID.generate()

      fields = [
        task: post.task,
        round_id: id,
        pass: 1,
        order: order,
        queue: order,
        current: nil,
        posted: false,
        by: post.by,
        reply: post.reply,
        replies: [post.reply],
        doc: post[:doc],
        written_against: post[:doc_commit],
        started_at: Clock.now(),
        ended_at: nil,
        ended_reason: nil,
        chain: 0
      ]

      {:ok, _} = row |> change(fields) |> Repo.insert_or_update()
      {:started, id}
    end
  end

  # The worker's turn (sunna/coder#3): in a round's first pass, or once
  # more when a post joining it addresses it again; asked, never waited on.
  defp worker_turn(household_id, post, note) do
    case Coder.task_worker(household_id, post.task) do
      %{resident_id: id, state: "working"} ->
        _ =
          Coder.worker_turn(household_id, post.task, id, %{
            thread: post.thread,
            reply: post.reply,
            by: name_of(household_id, post.by),
            note: note
          })

        :ok

      _none ->
        :ok
    end
  end

  defp name_of(household_id, member) do
    case Enum.find(Queue.reads_members(household_id), &(&1.assignee == member)) do
      %{name: name} -> name
      nil -> "A member"
    end
  end

  # ---- a session's post while a round runs ----

  @doc "Whether a round runs in `thread` now."
  @spec running?(String.t(), String.t()) :: boolean()
  def running?(household_id, thread), do: running?(row(household_id, thread))

  defp running?(%TaskRound{round_id: id, ended_at: nil}) when is_binary(id), do: true
  defp running?(_row), do: false

  @doc "A post in `thread` during its round: its pass has a post, so another pass follows."
  @spec posted(String.t(), String.t()) :: :ok
  def posted(household_id, thread) do
    _ =
      locked(household_id, thread, fn row ->
        if running?(row), do: Repo.update(change(row, posted: true))
      end)

    :ok
  end

  # ---- a restart's stranded turn ----

  # How long a round's turn out now may have no live job before the sweep
  # takes it for lost: the take commits before its job's insert, so a
  # sweep in between must not move the round past a turn on its way.
  @stranded_after 120

  @doc """
  Whether `round` (`<id>/<pass>`) is the turn out now for `resident_id`
  in `thread`'s round; true when the thread has no round row at all.
  A round turn's job asks before it wakes her, so a job the round moved
  past (recovered, stopped, ended, or a new round there) runs nothing.
  """
  @spec turn_out_now?(String.t(), String.t() | nil, String.t(), String.t()) :: boolean()
  def turn_out_now?(household_id, thread, round, resident_id) do
    case thread && row(household_id, thread) do
      %TaskRound{} = row ->
        running?(row) and "#{row.round_id}/#{row.pass}" == round and row.current == resident_id

      _none ->
        true
    end
  end

  @doc """
  The sweep of rounds a restart stranded (seshat/turns#2): each running
  round whose turn out now has had no live turn for `@stranded_after`
  seconds (`Oneiroi.Sunna.Work`'s `task_round_turn_state/4`) is moved
  on as that turn's end, posted when she posted in the thread since its
  job last started. A turn waiting, snoozing, running, or running on in
  her session is never skipped. Returns how many it moved.
  """
  @spec recover() :: non_neg_integer()
  def recover do
    cutoff = DateTime.add(Clock.now(), -@stranded_after, :second)

    Scope.platform(fn ->
      Repo.all(
        from(r in TaskRound,
          where:
            not is_nil(r.round_id) and is_nil(r.ended_at) and not is_nil(r.current) and
              r.updated_at < ^cutoff
        )
      )
    end)
    |> Enum.count(&recover_turn/1)
  end

  defp recover_turn(%TaskRound{household_id: h, current: id} = row) do
    round = "#{row.round_id}/#{row.pass}"

    case Work.task_round_turn_state(h, row.task, id, round) do
      :live ->
        false

      {:gone, started} ->
        posted? = Work.task_posted_since?(h, row.thread, id, started || row.updated_at)

        Logger.warning(
          "task ##{row.task}'s round turn #{round} for #{id} in #{row.thread} had no live job: moved on, posted #{posted?}"
        )

        :ok = turn_ended(h, round, id, posted?)
        true
    end
  end

  # ---- a turn's end ----

  @doc """
  A round's turn ended (`Oneiroi.Sunna.Work`'s task turns, interface 2):
  `round` the turn's round id and pass (`<id>/<pass>`), `posted?` whether
  she posted in the turn's thread during it. Moves the round on once:
  the next turn, a next pass when this one had a post, or its end.
  """
  @spec turn_ended(String.t(), String.t(), String.t(), boolean()) :: :ok
  def turn_ended(household_id, round, resident_id, posted?) do
    with [id, pass] <- String.split(round, "/", parts: 2),
         {pass, ""} <- Integer.parse(pass),
         %TaskRound{thread: thread} <- by_round(household_id, id),
         true <- locked(household_id, thread, &out_now(&1, {id, pass, resident_id}, posted?)) do
      advance(household_id, thread)
    end

    :ok
  end

  # Her turn, out now in that round and pass, ended: the round's turn
  # slot is free again, and the pass has a post if she posted.
  defp out_now(row, {id, pass, resident_id}, posted?) do
    if running?(row) and row.round_id == id and row.pass == pass and row.current == resident_id do
      {:ok, _} = Repo.update(change(row, current: nil, posted: row.posted or posted?))
      true
    else
      false
    end
  end

  # The next turn of the round in `thread`, a next pass, or its end.
  defp advance(household_id, thread) do
    next =
      locked(household_id, thread, fn row ->
        cond do
          not running?(row) or is_binary(row.current) ->
            nil

          not open?(household_id, row.task) ->
            finish(row, "closed")

          row.queue != [] ->
            take(row)

          row.posted ->
            row |> change(pass: row.pass + 1, queue: row.order, posted: false) |> take()

          true ->
            finish(row, "quiet")
        end
      end)

    case next do
      %TaskRound{current: id} = row when is_binary(id) -> turn(household_id, row)
      _none -> :ok
    end
  end

  defp take(%TaskRound{} = row), do: take(change(row, []))

  defp take(%Ecto.Changeset{} = cs) do
    [next | rest] = Ecto.Changeset.get_field(cs, :queue)
    {:ok, row} = cs |> Ecto.Changeset.change(current: next, queue: rest) |> Repo.update()
    row
  end

  defp finish(row, reason) do
    {:ok, _} =
      Repo.update(
        change(row, ended_at: Clock.now(), ended_reason: reason, queue: [], current: nil)
      )

    nil
  end

  # One turn, in her task session: refused there, it ends unposted.
  defp turn(household_id, row) do
    attrs = %{
      household_id: household_id,
      task: row.task,
      resident_id: row.current,
      kind: "round",
      thread: row.thread,
      reply: row.reply,
      by: row.by,
      round_id: "#{row.round_id}/#{row.pass}",
      chain: 0,
      note: note(household_id, row)
    }

    case enqueue_turn(attrs) do
      :ok ->
        :ok

      failed ->
        Logger.info(
          "task ##{row.task}'s round turn for #{row.current} not queued: #{inspect(failed)}"
        )

        turn_ended(household_id, attrs.round_id, row.current, false)
    end
  end

  defp note(household_id, row) do
    posts =
      case row.replies do
        [one] ->
          "The post that started it is reply #{one}."

        many ->
          "The posts of this round are replies #{Enum.join(many, ", ")}; the latest is #{row.reply}."
      end

    pass = if row.pass > 1, do: " This is pass #{row.pass} of the round.", else: ""
    posts <> pass <> pins(household_id, row)
  end

  # In a work document thread, each turn names the document's current pin
  # and the one the post was written against, when older (seshat/turns#2).
  defp pins(_household_id, %TaskRound{doc: nil}), do: ""

  defp pins(household_id, %TaskRound{doc: doc, written_against: against}) do
    now = doc_pin(household_id, doc)

    [
      " The thread is on the document #{doc}",
      if(now, do: ", whose draft is now #{now}", else: ""),
      if(against && now && against != now,
        do: "; the post was written against #{against}, an older draft",
        else: ""
      ),
      ". Your answer there is stamped with the draft it answers."
    ]
    |> Enum.join()
  end

  defp doc_pin(household_id, doc) do
    port = Config.fetch!(:sunna, :wake)

    if Code.ensure_loaded?(port) and function_exported?(port, :task_doc_pin, 2),
      do: port.task_doc_pin(household_id, doc),
      else: nil
  end

  @doc """
  One turn in her task session for a round or a mention, her resting
  steps on the task lifted first as anything arriving for her lifts them
  (sunna#225): `Oneiroi.Sunna.Work`'s `task_turn/1`.
  """
  @spec enqueue_turn(map()) :: :ok | {:error, term()}
  def enqueue_turn(%{household_id: h, task: task, resident_id: id} = attrs) do
    _ = lift_rests(id, h, task, "post")
    Work.task_turn(attrs)
  end

  @doc """
  Lifts her steps on the task resting on their own open questions, her
  coder's included (sunna#225), before what arrives for her is delivered.
  """
  @spec lift_rests(String.t(), String.t(), pos_integer(), String.t()) :: term()
  def lift_rests(id, h, task, kind) do
    holders = Queue.holders("resident:" <> id)

    case for(
           c <- Queue.activities(h, %{who: holders, views: ["ready", "active"], task: task}),
           Queue.resting?(c),
           do: c.act
         ) do
      [] -> {:ok, []}
      acts -> Queue.lift_rest(h, task, acts, cause_of(kind))
    end
  end

  defp cause_of("platform"), do: "line"
  defp cause_of(kind) when kind in ["arrival", "answer"], do: kind
  defp cause_of(_post), do: "post"

  # ---- the witness's stop ----

  @doc """
  The witness stops the round running in a task's thread or one of its
  work document threads: no turn after the one out now. Refused, naming
  the check, when none runs there.
  """
  @spec stop(String.t(), pos_integer(), String.t()) :: :ok | {:error, Error.t()}
  def stop(household_id, task, thread) do
    stopped =
      locked(household_id, thread, fn row ->
        if running?(row) and row.task == task do
          finish(row, "stopped")
          true
        else
          false
        end
      end)

    if stopped,
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_task_round_none, :sunna_task_round_none,
           named: "no round runs in #{thread} on task ##{task}"
         )}
  end

  @doc "The rounds running on a task: `%{thread, round_id, pass, current, started_at, by}` each."
  @spec rounds(String.t(), pos_integer()) :: [map()]
  def rounds(household_id, task) do
    Scope.platform(fn ->
      Repo.all(
        from(r in TaskRound,
          where:
            r.household_id == ^household_id and r.task == ^task and not is_nil(r.round_id) and
              is_nil(r.ended_at),
          order_by: r.started_at
        )
      )
    end)
    |> Enum.map(&Map.take(&1, [:thread, :round_id, :pass, :current, :started_at, :by]))
  end

  # ---- the mention chain (seshat/turns#3) ----

  @doc """
  One more turn traded between sessions by a mention in `thread`:
  `{:ok, chain}` its place in the chain, or `:limit` once the chain
  holds `SUNNA_TASK_MENTION_CHAIN` turns, until a person posts there.
  """
  @spec chain_next(String.t(), String.t()) :: {:ok, pos_integer()} | :limit
  def chain_next(household_id, thread) do
    limit = Config.fetch!(:sunna, :task_mention_chain)

    locked(household_id, thread, fn row ->
      if row.chain >= limit do
        :limit
      else
        {:ok, row} = row |> change(chain: row.chain + 1) |> Repo.insert_or_update()
        {:ok, row.chain}
      end
    end)
  end

  @doc "A person posted in `thread`: its mention chain starts again."
  @spec person_posted(String.t(), String.t()) :: :ok
  def person_posted(household_id, thread) do
    Scope.platform(fn ->
      Repo.update_all(
        from(r in TaskRound,
          where: r.household_id == ^household_id and r.thread == ^thread and r.chain > 0
        ),
        set: [chain: 0, updated_at: Clock.now()]
      )
    end)

    :ok
  end

  defp reset_chain(%TaskRound{chain: 0}), do: :ok
  defp reset_chain(row), do: Repo.insert_or_update(change(row, chain: 0))

  # ---- the row ----

  defp row(household_id, thread) do
    Scope.platform(fn ->
      Repo.one(
        from(r in TaskRound, where: r.household_id == ^household_id and r.thread == ^thread)
      )
    end)
  end

  defp by_round(household_id, id) do
    Scope.platform(fn ->
      Repo.one(from(r in TaskRound, where: r.household_id == ^household_id and r.round_id == ^id))
    end)
  end

  # The thread's row, locked for the transaction, a fresh one built when
  # it has none (inserted by the first write).
  defp locked(household_id, thread, fun) do
    Scope.platform(fn ->
      {:ok, result} =
        Repo.transaction(fn ->
          row =
            Repo.one(
              from(r in TaskRound,
                where: r.household_id == ^household_id and r.thread == ^thread,
                lock: "FOR UPDATE"
              )
            ) || %TaskRound{household_id: household_id, thread: thread}

          fun.(row)
        end)

      result
    end)
  end

  defp change(%Ecto.Changeset{} = cs, fields),
    do: Ecto.Changeset.change(cs, Keyword.put(fields, :updated_at, Clock.now()))

  defp change(%TaskRound{} = row, fields),
    do: Ecto.Changeset.change(row, Keyword.put(fields, :updated_at, Clock.now()))
end
