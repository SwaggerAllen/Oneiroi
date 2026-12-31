defmodule Oneiroi.Sunna.Wakes.TaskWakes do
  @moduledoc """
  Who a task's posts and platform lines wake, and where (sunna/wakes#5,
  sunna#190), and a task's close releasing its members' sessions
  (sunna#188).

  **A person's post** (the witness's, or a resident's from her main
  chat) in a task's thread or one of its work document threads goes to
  the thread's round (`TaskRounds`, seshat/turns#2), or, naming single
  sessions, to their one turn each (seshat/turns#3); it wakes nothing
  else. A resident's main-chat post gives her own session its turn last
  in the round it starts: the old context letter to her session is
  retired (a job queued before keeps its delivery).

  **A session's or the worker's post** outside a round wakes the task's
  actionable members alone, the first group of sunna#191 on that task:
  the holders of its ready or active steps in its open layer, a review
  only while it can be decided, and the answerers of its open questions
  (sunna#197); a step her coder holds counts as hers. The poster is never
  woken by her own post, each member is woken once, and one the post
  names (`@T<n>-<r>`, or her plain name) has her mention's turn instead.
  A listening holder is not woken: the post waits in her task session
  (sunna#216). Inside a round it wakes nobody: the round's turns carry it.
  A platform line notifies only whom it concerns (`line/5`).

  **Where: one destination** (`deliver/1`, run by `TaskPostWorker`, one
  job a recipient and post or line). A resident with a live run on the
  task: a letter to its conversation, her task session, and nothing to
  her chat or her bell. A resident with no live run, or no session for
  the task yet: the letter goes into her task session, opened at her step
  if need be, and a run of it starts now, claimed as the check claims, so
  it counts against her N, her household's M, the day's runs and the
  step's, and waits on the holds the check waits on; held, the letter
  waits in her session for her next run of the task; so too when her line
  would not run her step now (its backlog entry closed, or her coder's
  step handed off). A resident whose only part in the task is an open
  question of it is woken in her task session, by a post's turn of its
  own (sunna/wakes#7), never in her main chat; a mention naming her
  reaches the same session. A task no longer open, or a resident not
  active or not open to the house, is told in her chat as before. The
  witness: a pushed notice on his bell, never counted (brain#174).
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Ref
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Coder
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Rules.Assignee
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.Store.Queue, as: S
  alias Oneiroi.Sunna.Wake
  alias Oneiroi.Sunna.Wakes.TaskMentions
  alias Oneiroi.Sunna.Wakes.TaskRounds
  alias Oneiroi.Sunna.Work

  import Ecto.Query, only: [from: 2]

  @actor Actor.platform()

  # Named at the call: the worker runs this module, so an alias here
  # would be a cycle `mix xref graph --format cycles` counts.
  defp worker, do: :"Elixir.Oneiroi.Sunna.Wakes.TaskPostWorker"

  # ---- who ----

  @doc """
  The task's actionable members now (sunna#189, #191's first group), each
  as `resident:<id>` or `witness:<account>`, once each, her Claude Code's
  step counted as hers.
  """
  @spec actionable(String.t(), pos_integer()) :: [String.t()]
  def actionable(household_id, task) do
    household_id
    |> reached(task)
    |> Enum.map(&member(&1.assignee))
    |> Kernel.++(Enum.map(answering(household_id, task), & &1.answerer))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  # The task's open questions (sunna#197): their answerers are in its
  # first group.
  defp answering(household_id, task),
    do: Queue.questions(household_id, %{task: task, status: ["open"]})

  @doc """
  The task's steps in sunna#191's first group: ready or active in its
  open layer, a review only while it can be decided, none of a task
  waiting on another. The answerers of its open questions are the
  group's too (`actionable/2`, sunna#197).
  """
  @spec first_group(String.t(), pos_integer()) :: [map()]
  def first_group(household_id, task) do
    household_id
    |> Queue.activities(%{views: ["ready", "active"]})
    |> Enum.filter(&(&1.task == task))
    |> first_group()
  end

  @doc "sunna#191's first group of these cards (`Reads.activities/2`'s)."
  @spec first_group([map()]) :: [map()]
  def first_group(cards), do: Enum.filter(cards, &Queue.now?/1)

  # The steps a post or a line reaches (sunna#189, #190): the first group,
  # and the steps resting on their own open questions (sunna#225), whose
  # holders a post or a line wakes as before, lifting the rest.
  defp reached(household_id, task) do
    household_id
    |> Queue.activities(%{views: ["ready", "active"], task: task})
    |> Enum.filter(&(Queue.now?(&1) or Queue.resting?(&1)))
  end

  @doc "A step's holder as a member (sunna#188): her Claude Code's is hers; nil for nobody yet."
  @spec member_of(String.t() | nil) :: String.t() | nil
  def member_of(assignee), do: member(assignee)

  defp member(assignee) do
    case Rules.assignee_parse(assignee) do
      {:ok, %Assignee{kind: :resident, id: id}} -> "resident:" <> id
      {:ok, %Assignee{kind: :coder, id: id}} -> "resident:" <> id
      {:ok, %Assignee{kind: :witness, id: id}} -> "witness:" <> id
      _nobody -> nil
    end
  end

  # ---- a post in a task's threads (sunna/wakes#5, seshat/turns#2, #3) ----

  @doc """
  A post in a task's thread or one of its work document threads
  (sunna/wakes#5): a person's (the witness's, or a resident's from her
  main chat) starts the thread's round or joins it (seshat/turns#2),
  unless it names single sessions, each given one turn instead
  (seshat/turns#3); a session's or the worker's wakes the task's
  actionable members outside a round, each once, the poster never, a
  session it names given one turn and woken by that alone. A post on a
  closed task starts nothing and wakes nobody. Mentions of other tasks
  in it are served as anywhere else (`mentions/2`).

  `post`: `poster` the post's actor or member string; `thread`,
  `reply`; `origin` `chat`, `composer` (a person's), `session` (her
  task session) or `worker` (the task's worker under her coder);
  `text` its words; in a work document thread `doc` and `doc_commit`.
  Answers `%{woken, note, round}`: the members a wake went to, what the
  writer is told (nil for nothing) and the round started or joined.
  """
  @spec post(String.t(), pos_integer(), map()) ::
          {:ok, %{woken: [String.t()], note: String.t() | nil, round: String.t() | nil}}
  def post(household_id, task, %{poster: poster, thread: thread, reply: _reply} = post)
      when is_binary(thread) do
    by = poster_member(poster)
    text = to_string(Map.get(post, :text) || "")
    found = found(household_id, text)
    {own, others} = split(found, task)

    {result, notes} =
      cond do
        not TaskRounds.open?(household_id, task) ->
          {%{woken: [], round: nil}, [closed_note(task, own)]}

        person?(post) ->
          person(household_id, task, Map.merge(post, %{by: by}), own, others)

        true ->
          session(household_id, task, Map.merge(post, %{by: by}), own, others)
      end

    elsewhere_notes = elsewhere(household_id, Map.merge(post, %{by: by}), others)

    {:ok, Map.put(result, :note, join_notes(notes ++ elsewhere_notes))}
  end

  @doc """
  The task mentions a post in a house thread, or in another task's
  thread, carries (seshat/turns#3): a person's `@T<n>` gives each
  session of task n one turn there, starting no round on it; `@T<n>-<r>`
  (and `-coder`) gives that session one turn there, a session's counted
  toward the chain limit; a person's post starts the thread's chain
  again. Answers the note for the writer, or nil.
  """
  @spec mentions(String.t(), map()) :: {:ok, String.t() | nil}
  def mentions(household_id, %{thread: thread} = post) when is_binary(thread) do
    by = poster_member(post.poster)
    post = Map.merge(post, %{by: by})
    if person?(post), do: TaskRounds.person_posted(household_id, thread)

    text = to_string(Map.get(post, :text) || "")

    if TaskMentions.any?(text) do
      found = found(household_id, text)
      {_own, others} = split(found, nil)

      notes =
        if person?(post),
          do: elsewhere(household_id, post, others),
          else:
            session_targets(
              household_id,
              post,
              others_targets(others, resident_of_member(by), post[:origin]),
              nil
            )

      {:ok, join_notes(notes)}
    else
      {:ok, nil}
    end
  end

  defp found(household_id, text) do
    if TaskMentions.any?(text),
      do: TaskMentions.parse(text, TaskMentions.residents(household_id)),
      else: %{bare: [], sessions: [], coders: [], plain: []}
  end

  # The mentions of this task's sessions and the others', apart; a
  # resident's plain name in a task's threads is this task's.
  defp split(found, task) do
    mine = fn list -> Enum.split_with(list, &(elem(&1, 0) == task)) end
    {s_own, s_other} = mine.(found.sessions)
    {c_own, c_other} = mine.(found.coders)

    own = %{
      bare: task in found.bare,
      sessions: Enum.map(s_own, &elem(&1, 1)),
      coders: Enum.map(c_own, &elem(&1, 1)),
      plain: if(task, do: found.plain, else: [])
    }

    others = %{bare: found.bare -- [task], sessions: s_other, coders: c_other}
    {own, others}
  end

  defp person?(%{origin: origin}) when origin in ["session", "worker"], do: false
  defp person?(%{poster: %Actor{kind: kind}}) when kind in [:witness, :resident], do: true
  defp person?(%{by: "witness:" <> _}), do: true
  defp person?(%{origin: "chat", by: "resident:" <> _}), do: true
  defp person?(_post), do: false

  # ---- a person's post ----

  defp person(household_id, task, post, own, others) do
    TaskRounds.person_posted(household_id, post.thread)
    on = TaskRounds.on_task(household_id, task)

    {singles, notes} =
      known(household_id, task, own.sessions ++ own.plain, mention_reach(household_id, task, on))

    {coders, coder_notes} = known(household_id, task, own.coders, on)

    cond do
      # `@T<n>` starts the round, anyone named first, the worker in its
      # first pass (seshat/turns#3); one named who only answers its
      # question takes no turn in the round but her mention's turn
      # (sunna/wakes#7).
      own.bare ->
        {%{woken: [], round: bare_round(household_id, task, post, singles, on)},
         notes ++ coder_notes}

      # Single sessions named: one turn each, and no round.
      singles != [] or coders != [] ->
        for id <- Enum.uniq(singles), do: mention_turn(household_id, task, post, id, 0)

        worker_notes =
          for id <- Enum.uniq(coders), do: worker_mention(household_id, task, post, id)

        {%{woken: Enum.map(Enum.uniq(singles), &("resident:" <> &1)), round: nil},
         notes ++ coder_notes ++ worker_notes}

      # Only another task's single sessions named: theirs is the one turn
      # each (served as elsewhere), and this thread gets no round, started
      # or joined (seshat/turns#3).
      others.sessions != [] or others.coders != [] ->
        {%{woken: [], round: nil}, notes ++ coder_notes}

      true ->
        {%{woken: [], round: start(household_id, task, post, [], false)}, notes ++ coder_notes}
    end
  end

  # A person's `@T<n>`: the round, and a mention's turn for each named
  # who only answers the task's question (sunna/wakes#7).
  defp bare_round(household_id, task, post, singles, on) do
    for id <- singles -- on, do: mention_turn(household_id, task, post, id, 0)
    start(household_id, task, post, singles, true)
  end

  defp start(household_id, task, post, named, worker?) do
    starter =
      case {Map.get(post, :origin), post.by} do
        {"chat", "resident:" <> id} -> id
        _person -> nil
      end

    case TaskRounds.person_post(household_id, %{
           task: task,
           thread: post.thread,
           reply: post.reply,
           by: post.by,
           starter: starter,
           named: named,
           worker: worker?,
           doc: Map.get(post, :doc),
           doc_commit: Map.get(post, :doc_commit)
         }) do
      {_started_or_joined, id} -> id
      :none -> nil
    end
  end

  # Whom a mention of a single session on the task reaches: the residents
  # on it and the answerers of its open questions (sunna/wakes#7).
  defp mention_reach(household_id, task, on),
    do:
      Enum.uniq(
        on ++ for(q <- answering(household_id, task), id = resident_of_member(q.answerer), do: id)
      )

  # The residents named who are on the task, and a note for each who is not.
  defp known(household_id, task, named, on) do
    {ids, notes} =
      Enum.reduce(named, {[], []}, fn
        {:unknown, word}, {ids, notes} ->
          {ids, notes ++ [unknown_note(task, word)]}

        id, {ids, notes} ->
          if id in on,
            do: {ids ++ [id], notes},
            else:
              {ids,
               notes ++
                 [
                   "#{name(household_id, "resident:" <> id)} is not on task ##{task}, so naming her woke nobody."
                 ]}
      end)

    {Enum.uniq(ids), notes}
  end

  # A name after `@T<n>-` that is no resident's; nothing usable after
  # the hyphen is said as such, never read as the bare `@T<n>`.
  defp unknown_note(n, ""),
    do: "@T#{n}- names no resident after the hyphen, so it woke nobody."

  defp unknown_note(n, word),
    do: "@T#{n}-#{word} names no resident of the house, so it woke nobody."

  # ---- a session's or the worker's post ----

  defp session(household_id, task, post, own, others) do
    me = resident_of_member(post.by)

    own_targets =
      Enum.map(own.sessions ++ own.plain, &{task, &1}) ++ coder_targets(task, own.coders)

    targets =
      (own_targets ++ others_targets(others, me, post.origin))
      |> Enum.reject(&self?(&1, me, post.origin))
      |> Enum.uniq()

    notes = session_targets(household_id, post, targets, task)

    named =
      for {^task, id} when is_binary(id) <- targets, length(targets) == 1, do: "resident:" <> id

    if TaskRounds.running?(household_id, post.thread) do
      # In a round: its turns carry the post, and its pass has a post.
      :ok = TaskRounds.posted(household_id, post.thread)
      {%{woken: [], round: nil}, notes}
    else
      {%{woken: actionable_wake(household_id, task, post, named), round: nil}, notes}
    end
  end

  defp coder_targets(task, coders), do: Enum.map(coders, &{task, {:coder, &1}})

  # Another task's sessions a session names: `{n, resident}` and
  # `{n, {:coder, resident}}`, her own session aside.
  defp others_targets(others, me, origin) do
    (others.sessions ++ Enum.map(others.coders, fn {n, r} -> {n, {:coder, r}} end))
    |> Enum.reject(&self?(&1, me, origin))
    |> Enum.uniq()
  end

  # Her own session is no other session; her worker's is.
  defp self?({_n, id}, me, "session"), do: id == me
  defp self?({_n, {:coder, id}}, me, "worker"), do: id == me
  defp self?(_target, _me, _origin), do: false

  # What a session names (seshat/turns#3): one other session, one turn,
  # counted toward the chain limit; two or more, none woken and the
  # writer told why.
  defp session_targets(_household_id, _post, [], _task), do: []

  defp session_targets(household_id, post, [{n, who}], _task) do
    with {:ok, id} <- target_check(household_id, n, who),
         {:ok, chain} <- chain(household_id, post.thread) do
      case who do
        {:coder, _} -> List.wrap(worker_mention(household_id, n, post, id))
        _session -> mention_turn(household_id, n, post, id, chain) && []
      end
    else
      {:note, note} -> [note]
    end
  end

  defp session_targets(_household_id, _post, _targets, _task),
    do: [
      "A session names one other session in a post: this one names more than one, so none of them was woken."
    ]

  defp chain(household_id, thread) do
    case TaskRounds.chain_next(household_id, thread) do
      {:ok, chain} ->
        {:ok, chain}

      :limit ->
        {:note,
         "Sessions have traded #{Config.fetch!(:sunna, :task_mention_chain)} turns by mentions in this thread since a person last posted, so this mention woke nobody; a person's post there starts the count again."}
    end
  end

  # The task named open, and the resident on it.
  defp target_check(household_id, n, who) do
    id =
      case who do
        {:coder, r} -> r
        r -> r
      end

    cond do
      match?({:unknown, _}, id) ->
        {:unknown, word} = id
        {:note, unknown_note(n, word)}

      Queue.task(household_id, n) == nil ->
        {:note, "There is no task ##{n}, so @T#{n} woke nobody."}

      not TaskRounds.open?(household_id, n) ->
        {:note, "Task ##{n} is closed, so a mention of its sessions woke nobody."}

      id not in mention_reach(household_id, n, TaskRounds.on_task(household_id, n)) ->
        {:note,
         "#{name(household_id, "resident:" <> id)} is not on task ##{n}, so naming her woke nobody."}

      true ->
        {:ok, id}
    end
  end

  # ---- mentions of other tasks (seshat/turns#3's elsewhere) ----

  # A person's: `@T<n>` a turn for each of task n's sessions here, its
  # worker's too; `@T<n>-<r>` and `-coder` the one. A session's are its
  # targets, served with its own task's.
  defp elsewhere(household_id, post, others) do
    if person?(post) do
      singles = others.sessions ++ Enum.map(others.coders, fn {n, r} -> {n, {:coder, r}} end)

      (Enum.map(others.bare, &everyone(household_id, post, &1)) ++
         Enum.map(singles, &single(household_id, post, &1)))
      |> Enum.reject(&is_nil/1)
    else
      []
    end
  end

  # A person's `@T<n>` elsewhere: each of task n's sessions one turn
  # here, its worker's too; a note when the task cannot be reached.
  defp everyone(household_id, post, n) do
    case bare_check(household_id, n) do
      {:ok, on} ->
        for id <- on, do: mention_turn(household_id, n, post, id, 0)
        _ = worker_everyone(household_id, n, post)
        nil

      {:note, note} ->
        note
    end
  end

  # A person's `@T<n>-<r>` (or `-coder`) elsewhere: the one session.
  defp single(household_id, post, {n, who}) do
    case {target_check(household_id, n, who), who} do
      {{:ok, id}, {:coder, _}} -> worker_mention(household_id, n, post, id)
      {{:ok, id}, _session} -> mention_turn(household_id, n, post, id, 0) && nil
      {{:note, note}, _who} -> note
    end
  end

  defp bare_check(household_id, n) do
    cond do
      Queue.task(household_id, n) == nil ->
        {:note, "There is no task ##{n}, so @T#{n} woke nobody."}

      not TaskRounds.open?(household_id, n) ->
        {:note, "Task ##{n} is closed, so @T#{n} woke nobody."}

      true ->
        {:ok, TaskRounds.on_task(household_id, n)}
    end
  end

  defp worker_everyone(household_id, n, post) do
    case Coder.task_worker(household_id, n) do
      %{resident_id: id, state: "working"} -> worker_mention(household_id, n, post, id)
      _none -> nil
    end
  end

  # One mention's turn in her task session on task `n`, answered in the
  # thread the mention was made in.
  defp mention_turn(household_id, n, post, id, chain) do
    _ =
      TaskRounds.enqueue_turn(%{
        household_id: household_id,
        task: n,
        resident_id: id,
        kind: "mention",
        thread: post.thread,
        reply: post.reply,
        by: post.by,
        round_id: nil,
        chain: chain,
        note: "You are named in this post; answer in #{post.thread}, where it was written."
      })

    true
  end

  # The worker's one turn (sunna/coder#3): a note when it cannot be had.
  defp worker_mention(household_id, n, post, id) do
    case Coder.worker_turn(household_id, n, id, %{
           thread: post.thread,
           reply: post.reply,
           by: name(household_id, post.by),
           note: nil
         }) do
      {:ok, _} -> nil
      {:error, e} -> "Task ##{n}'s worker was not reached: #{Map.get(e, :named) || e.kind}."
    end
  end

  defp closed_note(task, %{bare: bare, sessions: s, coders: c, plain: p}) do
    if bare or s != [] or c != [] or p != [],
      do: "Task ##{task} is closed: the post is kept, and nobody was woken by it.",
      else: nil
  end

  defp join_notes(notes) do
    case notes |> Enum.reject(&is_nil/1) |> Enum.uniq() do
      [] -> nil
      notes -> Enum.join(notes, " ")
    end
  end

  defp resident_of_member("resident:" <> id), do: id
  defp resident_of_member(_other), do: nil

  # A session's or the worker's post outside a round wakes the task's
  # actionable members (sunna/wakes#5), each once, the poster never; one
  # the post names has her mention's turn and is not woken again.
  # Listening holders are not woken: it waits in their task session
  # (sunna#216).
  defp actionable_wake(household_id, task, post, named) do
    by = post.by
    ref = "post:#{post.thread}##{post.reply}"
    about = %{"thread" => post.thread, "reply" => post.reply, "poster" => by}

    woken = for m <- actionable(household_id, task), m != by, m not in named, do: m

    for m <- woken, do: enqueue(household_id, task, ref, m, "post", about)

    for m <- listening(household_id, task),
        m != by,
        m not in woken,
        m not in named,
        do: enqueue(household_id, task, ref, m, "listening", about)

    woken
  end

  # The holders of the task's listening steps (sunna#216), as members.
  defp listening(household_id, task) do
    household_id
    |> Queue.activities(%{views: ["listening"], task: task})
    |> Enum.map(&member(&1.assignee))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp poster_member(%Actor{} = actor), do: Rules.assignee_of_actor(actor)
  defp poster_member("coder:" <> id), do: "resident:" <> id
  defp poster_member("claude-code:" <> id), do: "resident:" <> id
  defp poster_member(member) when is_binary(member), do: member
  defp poster_member(_none), do: nil

  # ---- a platform line ----

  @doc """
  A platform line on a task notifies only whom it concerns (sunna#190),
  by the same one destination: `recipients` the members it concerns,
  `ref` the line's own name, once a member; `line` its words, `act` the
  step of theirs it concerns. Starts no round and wakes nobody else.
  """
  @spec line(String.t(), pos_integer(), String.t(), [{String.t(), String.t()}], String.t()) ::
          :ok
  def line(household_id, task, ref, recipients, words) do
    for {m, act} <- Enum.uniq_by(recipients, &elem(&1, 0)) do
      enqueue(household_id, task, ref, m, "platform", %{"line" => words, "act" => act})
    end

    :ok
  end

  @doc """
  A document's draft changed or its pin moved (sunna#190): the reviews of
  it ready or active now, undecided, are told, naming the new pin. A
  review that has returned changes, or that waits in a later layer, is
  not: it learns of the revision when its own step reopens.
  """
  @spec draft_changed(String.t(), pos_integer(), String.t(), String.t() | nil) :: :ok
  def draft_changed(household_id, task, doc, pin) do
    reviews =
      for c <- reached(household_id, task),
          c.type == "review",
          same_doc?(c.artifact, doc),
          m = member(c.assignee),
          is_binary(m),
          do: {m, c.act}

    words =
      "the document under your review, #{doc}, changed: its pin is now #{pin || "its latest"}"

    line(household_id, task, "draft:#{doc}@#{pin}", reviews, words)
  end

  # ---- an arrival, and an answer nobody listens for (sunna#216) ----

  @doc """
  A listen's arrival delivered to its holder by the one destination
  (sunna#216): her step is active again, and the wake is a post's, a run
  of her task session now or the letter waiting there. `about` names the
  step (`act`), what arrived (`what`) and its letter (`letter`); `ref`
  the listen, once a listen and cause.
  """
  @spec arrival(String.t(), pos_integer(), String.t(), String.t(), map()) :: :ok
  def arrival(household_id, task, resident_id, listen_id, about),
    do:
      enqueue(
        household_id,
        task,
        "listen:#{listen_id}",
        "resident:" <> resident_id,
        "arrival",
        about
      )

  @doc """
  An answer of the four kinds no listen names, landing at her task's open
  session with no live run, delivered to her actionable step there by the
  one destination with no notice (sunna#216): once an answer.
  """
  @spec answer(String.t(), pos_integer(), String.t(), map()) :: :ok
  def answer(household_id, task, resident_id, %{number: n, answer: answer}) do
    about = %{
      "letter" => n,
      "what" => "#{Wake.kind_name(answer["kind"])} ##{answer["number"]}"
    }

    enqueue(household_id, task, "answer:#{n}", "resident:" <> resident_id, "answer", about)
  end

  defp same_doc?(artifact, doc) when is_binary(artifact) and is_binary(doc),
    do: strip(artifact) == strip(doc)

  defp same_doc?(_artifact, _doc), do: false

  defp strip(citation), do: Ref.unpinned(citation)

  defp enqueue(household_id, task, ref, recipient, kind, about) do
    _ =
      Jobs.enqueue(
        worker(),
        %{
          "household_id" => household_id,
          "task" => task,
          "ref" => ref,
          "recipient" => recipient,
          "kind" => kind,
          "about" => about
        },
        unique: [
          period: :infinity,
          keys: [:household_id, :task, :ref, :recipient, :kind],
          states: [:available, :scheduled, :executing, :retryable, :completed]
        ]
      )

    :ok
  end

  # ---- where: one destination ----

  @doc "Delivers one wake to one member (sunna#189's one destination): `{:ok, where}`."
  @spec deliver(map()) :: {:ok, term()} | {:error, term()}
  def deliver(%{"recipient" => "witness:" <> account} = w) do
    command = %C.NoticeWitness{
      actor: @actor,
      at: Clock.now(),
      id: w["household_id"],
      task: w["task"],
      account: account,
      ref: w["ref"],
      kind: w["kind"],
      about: w["about"]
    }

    # His wake is his bell's notice, pushed by the bell's push and never
    # counted (brain#174); a context letter has no witness to reach.
    if w["kind"] in ["post", "platform"] do
      with {:ok, _} <- Queue.dispatch_move(command), do: {:ok, :bell}
    else
      {:ok, :nobody}
    end
  end

  # A post to a listening step's holder (sunna#216): into her open task
  # session, waking nothing.
  def deliver(%{"recipient" => "resident:" <> id, "kind" => "listening"} = w) do
    case Work.open_session(id, w["household_id"], w["task"]) do
      %{session_key: key} ->
        letter(id, key, text(%{w | "kind" => "post"})) |> where(:session_listening)

      nil ->
        {:ok, :no_session}
    end
  end

  def deliver(%{"recipient" => "resident:" <> id, "kind" => "context"} = w) do
    case Work.open_session(id, w["household_id"], w["task"]) do
      %{session_key: key} -> letter(id, key, text(w)) |> where(:session_context)
      nil -> {:ok, :no_session}
    end
  end

  def deliver(%{"recipient" => "resident:" <> id} = w) do
    h = w["household_id"]
    task = w["task"]
    _ = lift_rests(id, h, task, w["kind"])

    case Work.task_run(id, h, task) do
      %{key: key} -> id |> letter(key, text(w)) |> where(:session)
      nil -> wake_session(id, h, task, w)
    end
  end

  def deliver(_w), do: {:ok, :nobody}

  # What arrives for her on the task lifts the rest of her steps there
  # resting on their own open questions, her coder's included (sunna#225),
  # before the one destination is read, so the run it starts takes them.
  defp lift_rests(id, h, task, kind), do: TaskRounds.lift_rests(id, h, task, kind)

  # No live run on the task: into her task session, a run of it started
  # now (50.15); her question alone, her chat (sunna#157); a step of hers
  # her line does not run (her Claude Code's, handed off), her session
  # holds it for her next run.
  defp wake_session(id, h, task, w) do
    case Work.task_card(id, task) do
      %{household: ^h} = card ->
        with {:ok, row} <- resident(id),
             {:ok, key} <- Work.task_session(id, row, card),
             {:ok, _} <- letter(id, key, text(w)) do
          id |> Work.start_for_task(h, task) |> started()
        end

      _none ->
        case held_step(id, h, task) do
          %{} = card -> waiting(id, card, w)
          nil -> question_or_nobody(id, h, task, w)
        end
    end
  end

  defp started({:started, _}), do: {:ok, :started}
  defp started({:held, why}), do: {:ok, {:held, why}}
  defp started(other), do: {:ok, {:held, other}}

  # Her step on the task her line does not run now (its backlog entry
  # closed, or her Claude Code's, handed off): the letter waits in her
  # task session, opened at that step if need be, for her next run.
  defp waiting(id, card, w) do
    with {:ok, row} <- resident(id),
         {:ok, key} <- Work.task_session(id, row, card) do
      id |> letter(key, text(w)) |> where(:session_waiting)
    end
  end

  # Her open question alone on the task: a post's turn of her task
  # session (sunna/wakes#7); anything else for her there, a task no longer
  # open, or a resident not active or not open to the house, her chat as
  # before (sunna/questions#6's rule).
  defp question_or_nobody(id, h, task, w) do
    cond do
      not answers_question?(id, h, task) -> {:ok, :nobody}
      w["kind"] == "post" and reachable?(id, h, task) -> post_turn(id, h, task, w)
      true -> id |> chat_letter(text(w)) |> where(:chat)
    end
  end

  defp reachable?(id, h, task) do
    TaskRounds.open?(h, task) and
      match?(
        {:ok, %{state: "active", admission: a}} when a in ["open", nil],
        Wake.wake_resident(id)
      )
  end

  # The post's own turn of her task session, opened for it if she has
  # none, held and waited for as a mention's turn is (sunna/work#5,
  # sunna#193): one turn a post.
  defp post_turn(id, h, task, %{"about" => about}) do
    TaskRounds.enqueue_turn(%{
      household_id: h,
      task: task,
      resident_id: id,
      kind: "post",
      thread: about["thread"],
      reply: about["reply"],
      by: about["poster"],
      round_id: nil,
      chain: 0,
      note:
        "Your part in this task is an open question of it, yours to answer; a reply in the thread is not its answer."
    })
    |> case do
      :ok -> {:ok, :session_turn}
      failed -> failed
    end
  end

  defp held_step(id, h, task) do
    h
    |> first_group(task)
    |> Enum.find(&(member(&1.assignee) == "resident:" <> id))
    |> case do
      nil -> nil
      card -> Map.put(card, :household, h)
    end
  end

  defp answers_question?(id, h, task),
    do: Enum.any?(answering(h, task), &(&1.answerer == "resident:" <> id))

  defp where({:ok, _}, how), do: {:ok, how}
  defp where(other, _how), do: other

  defp letter(resident_id, key, text),
    do: resident_id |> Kumbukumbu.letter_to_session(key, text, @actor) |> sent()

  defp chat_letter(resident_id, text),
    do:
      resident_id
      |> Kumbukumbu.send_letter(nil, %{to: "Oneiroi chat", text: text}, @actor)
      |> sent()

  # A letter recorded with its read copy behind is sent (conventions §8):
  # the wake is delivered, and the run it starts goes on.
  defp sent({:error, %{cause: :consistency_timeout}}), do: {:ok, :recorded_late}
  defp sent(result), do: result

  defp resident(id) do
    case AgathosDaimon.fetch(id) do
      {:ok, row} -> {:ok, row}
      :error -> {:error, Error.new(:sunna_no_such_resident, :sunna_task_wake_resident_absent)}
    end
  end

  defp text(%{"kind" => "platform", "about" => about} = w),
    do:
      Nisaba.render_prompt!("queue_task_line", %{
        task: w["task"],
        title: title(w),
        line: about["line"],
        act: about["act"] || "on it"
      })

  defp text(%{"kind" => kind, "about" => about} = w) when kind in ["arrival", "answer"],
    do:
      Nisaba.render_prompt!("queue_task_arrival", %{
        task: w["task"],
        title: title(w),
        what: arrival_words(kind, about),
        letter: about["letter"]
      })

  defp text(%{"kind" => "context", "about" => about} = w),
    do:
      Nisaba.render_prompt!("queue_task_context", %{
        task: w["task"],
        title: title(w),
        thread: about["thread"],
        reply: about["reply"]
      })

  defp text(%{"about" => about} = w),
    do:
      Nisaba.render_prompt!("queue_task_post", %{
        poster: name(w["household_id"], about["poster"]),
        task: w["task"],
        title: title(w),
        thread: about["thread"],
        reply: about["reply"]
      })

  defp arrival_words("arrival", about),
    do: "your step #{about["act"]} stopped listening: #{about["what"]} arrived"

  defp arrival_words("answer", about),
    do: "an answer came to your task session with no run live: #{about["what"]}"

  defp title(w) do
    case Queue.task(w["household_id"], w["task"]) do
      %{task: %{title: title}} -> title
      _none -> ""
    end
  end

  defp name(household_id, member) do
    case Enum.find(Queue.reads_members(household_id), &(&1.assignee == member)) do
      %{name: name} -> name
      nil -> "A member"
    end
  end

  # ---- the witness's notices (brain#174) ----

  @doc """
  The witness's notices on a household's tasks (sunna#189, #190), newest
  first: one a task, its newest, and only while he can still act on that
  task now (#191's first group holds a step of his there). Never counted.
  """
  @spec witness_notices(String.t(), String.t()) :: [S.Notice.t()]
  def witness_notices(household_id, account_id) do
    mine =
      for c <- first_group(Queue.activities(household_id, %{views: ["ready", "active"]})),
          member(c.assignee) == "witness:" <> account_id,
          into: MapSet.new(),
          do: c.task

    if MapSet.size(mine) == 0 do
      []
    else
      tasks = MapSet.to_list(mine)

      Scope.platform(fn ->
        Repo.all(
          from(n in S.Notice,
            where:
              n.household_id == ^household_id and n.account_id == ^account_id and
                n.task in ^tasks,
            order_by: [desc: n.at]
          )
        )
      end)
      |> Enum.uniq_by(& &1.task)
    end
  end

  # ---- a task's close (sunna#188) ----

  @doc """
  A task's close releases every work session open on it (sunna#188), each
  once, with how it closed; each release is its session's late answers'
  one trigger (sunna#183).
  """
  @spec release(String.t(), pos_integer(), String.t()) :: :ok
  def release(household_id, task, reason) do
    for s <- Scope.platform(fn -> Store.open_work_sessions(household_id, task) end) do
      case Commands.work_dispatch(%Commands.ReleaseWorkSession{
             actor: @actor,
             at: Clock.now(),
             id: s.resident_id,
             session_key: s.session_key,
             space: household_id,
             task: task,
             reason: reason
           }) do
        {:ok, _} ->
          :ok

        failed ->
          Logger.warning("task ##{task}'s session not released: #{inspect(failed)}")
      end
    end

    :ok
  end
end
