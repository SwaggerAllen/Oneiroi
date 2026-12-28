defmodule Oneiroi.Seshat.Household.Replies do
  @moduledoc """
  Replies (seshat#59, #60, #62, #63): a reply in words or a vote, its
  stamp, the watch's poke, a ballot's waived term, a refused round-robin
  answer, and one the window closed under (brain#149).

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household.Contract
  alias Oneiroi.Seshat.Household.TaskThreads
  alias Oneiroi.Seshat.Turns
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.Space

  @watch_actor Actor.new(:job, "household_watch")
  @rounds_actor Actor.new(:job, "household_rounds")
  @ballot_actor Actor.new(:job, "household_ballots")

  @doc false
  # `space:` names the workspace (seshat#114): the house, the default, or
  # `{:succession, id}`, where the house's rounds and single turns run and
  # nothing else of its machinery (seshat#121). `to` (a resident's id)
  # sends the reply to her alone: a single turn, where the space runs them
  # (seshat#124). `origin: :work`: a resident's reply from a work session,
  # which starts no house round (seshat/turns#2).
  def reply(%Actor{} = actor, thread_name, attrs, opts \\ []) when is_map(attrs) do
    attrs = Map.new(attrs, fn {k, v} -> {to_string(k), v} end)
    text = to_string(attrs["content"] || "")
    vote = attrs["vote"] |> Words.blank() |> downcase()
    to = Words.blank(attrs["to"])

    with {:ok, w} <- Workspace.participate(actor, Keyword.get(opts, :space, :house)),
         household_id = w.id,
         :ok <- may_reply(actor, vote, w),
         :ok <- Words.check_text(text, vote != nil),
         thread when is_binary(thread) <-
           Words.thread_path(thread_name) || Words.no_thread(thread_name),
         :ok <- Turns.household_rounds_writable(w, thread),
         :ok <- if(to, do: Turns.household_rounds_direct_check(w, thread, to), else: :ok),
         :ok <- step_thread(w, thread),
         :ok <- task_thread(w, thread),
         {:ok, view} <- Workspace.provision_for_write(w),
         {:ok, t} <- Workspace.load_thread(view, thread),
         :ok <- cast(w, thread, vote, actor),
         by = coder_author(Workspace.commit_author(w, actor), actor, opts),
         reply = {text, vote, Words.positive_integer(attrs["in_reply_to"]), to},
         {:ok, written} <-
           Workspace.under_lock(w, fn view ->
             write_reply(actor, w, view, {thread, t}, by, reply, Keyword.get(opts, :turn_ref))
           end) do
      {rounds, written} = Map.pop(written, :rounds, :none)
      house? = Words.house_thread?(t)

      _ =
        with {:write, spent} <- rounds,
             true <- house?,
             true <- Workspace.runs?(w, :rounds),
             true <- Turns.household_rounds_on?(household_id),
             do: after_reply(w, thread, actor, spent, {text, to}, Keyword.get(opts, :origin))

      _ = waive_term(household_id, thread, vote)

      if Workspace.runs?(w, :watch) and house?,
        do: poke(household_id, thread, t, written, by, actor)

      origin = if Keyword.get(opts, :coder) == true, do: :coder, else: Keyword.get(opts, :origin)
      {doc_commit, written} = Map.pop(written, :doc_commit)

      written =
        if house?,
          do: house_mentions(w, thread, written, {actor, origin}, text),
          else:
            work_post(
              w,
              actor,
              {thread, t},
              Map.put(written, :doc_commit, doc_commit),
              {by, origin},
              attrs
            )

      _ =
        if Workspace.runs?(w, :checkins),
          do: Turns.wakes_wake_house_on_witness(household_id, thread, t, written, actor)

      _ =
        Turns.mentions_mentioned(
          {:ok,
           %{
             path: thread,
             title: t.trunk.meta["title"],
             thread_kind: Words.thread_kind(t)
           }},
          w,
          actor,
          attrs,
          written.number
        )

      {:ok, Map.merge(written, %{thread: thread, vote: vote})}
    end
  end

  # Sent to one: her single turn, and no round starts (seshat#124).
  defp after_reply(w, thread, _actor, spent, {_text, to}, _origin) when is_binary(to) do
    Turns.household_rounds_wake_issued(w.id, spent)
    Turns.household_rounds_direct(w, thread, to)
  end

  # From a work session no round starts (seshat#132); a turn her reply
  # spent still moves its round on.
  defp after_reply(w, _thread, _actor, spent, _words, :work),
    do: Turns.household_rounds_wake_issued(w.id, spent)

  defp after_reply(w, thread, actor, spent, {text, nil}, _origin) do
    first =
      if Workspace.runs?(w, :mentions),
        do: Turns.mentions_first_in(w.id, text, actor, thread),
        else: []

    Turns.household_rounds_after_write(w.id, thread, actor, spent, first)
  end

  # A succession's step thread is opened by its first word, when its
  # platform lines have not opened it yet (seshat#125).
  defp step_thread(%Space{kind: :succession} = w, "threads/step-" <> step) do
    if step in Workspace.steps_with_threads(),
      do: Workspace.open_step_thread(w.id, step),
      else: :ok
  end

  defp step_thread(_w, _thread), do: :ok

  # A house queue task's thread is opened by its first word, when the
  # task's opening has not opened it yet (seshat#128).
  defp task_thread(%Space{kind: :household} = w, thread) do
    case TaskThreads.task_of(thread) do
      nil ->
        :ok

      n ->
        case TaskThreads.open(w.id, n) do
          {:error, _} = failed -> failed
          _opened_or_none -> :ok
        end
    end
  end

  defp task_thread(_w, _thread), do: :ok

  # The task mentions in a house thread (seshat/turns#3): Sunna's, each
  # a turn of the session named, answered here; a note when one woke
  # nobody.
  defp house_mentions(w, thread, written, {actor, origin}, text) do
    case TaskThreads.house_mentions(
           w,
           %{thread: thread, reply: written.number, text: text},
           actor,
           origin
         ) do
      note when is_binary(note) -> Map.put(written, :note, note)
      _none -> written
    end
  end

  # Words in a task's thread or a work document thread, whoever wrote
  # them: a work document thread's adds its link line to the task's
  # thread (seshat#130, seshat/household#7); the round, the mentions and
  # the wakes are Sunna's (seshat/turns#2, #3, sunna/wakes#5), and the
  # note says what a mention could not reach.
  defp work_post(w, actor, {thread, t}, written, {by, origin}, attrs) do
    text = to_string(attrs["content"] || "")
    {doc_commit, written} = Map.pop(written, :doc_commit)

    _ =
      if Words.thread_kind(t) == "work_doc" and String.trim(text) != "" and
           is_nil(Words.blank(attrs["vote"])),
         do:
           TaskThreads.link(w.id, Words.thread_task(t), %{
             thread: thread,
             reply: written.number,
             doc: t.trunk.meta["doc"],
             author: by.name,
             text: text
           })

    case TaskThreads.post_wakes(
           w.id,
           Words.thread_task(t),
           %{
             thread: thread,
             reply: written.number,
             text: text,
             doc: t.trunk.meta["doc"],
             doc_commit: doc_commit
           },
           actor,
           origin
         ) do
      note when is_binary(note) -> Map.put(written, :note, note)
      _none -> written
    end
  end

  defp write_reply(actor, w, view, {thread, t}, by, {text, vote, in_reply_to, to}, ref) do
    # A vote is governance, never a post (seshat#67, #68): it waits on no
    # turn and spends no quota. A resident's answer to a house check-in is
    # the check-in's, not the sheet's (seshat#75): her first reply there
    # waits on no turn either. Anything else goes through the gate.
    # A task's threads take no turn and no rounds (seshat#132, #153): no
    # window, no quota, no token.
    exempt? =
      vote != nil or Turns.wakes_checkin_answer?(actor, t) or not Words.house_thread?(t)

    sheet = %{kind: "reply", words: %{content: text}, ref: ref}

    with :ok <- if(exempt?, do: :ok, else: Turns.gate_gate(actor, w, view, thread, :post, sheet)),
         {:ok, spent} <- reply_token(exempt?, actor, w, thread),
         {:ok, written} <-
           append_reply(actor, view, {thread, t}, by, {text, vote, in_reply_to, to}, ref) do
      {:ok, Map.put(written, :rounds, if(vote == nil, do: {:write, spent}, else: :none))}
    end
  end

  # In round-robin threads (seshat#89) a resident's reply where the
  # rounds run spends her live token, before the write it allows.
  defp reply_token(false, actor, w, thread) do
    if Workspace.runs?(w, :rounds) and Turns.household_rounds_on?(w.id),
      do: Turns.household_rounds_spend_for_reply(actor, w.id, thread),
      else: {:ok, []}
  end

  defp reply_token(true, _actor, _w, _thread), do: {:ok, []}

  @doc false
  # After a write, the thread's rounds start (or again, stopped) and every
  # turn issued is woken (seshat#89); nothing on the sheet.
  # Its workspace's: a succession's runs no house rounds (seshat#114).
  # A house round starts only from a person (seshat#132): never from a
  # resident's work session, never in a task's threads.
  def rounds_after(posted, w, actor, attrs, opts \\ [])

  def rounds_after({:ok, %{path: thread} = posted} = ok, %Space{} = w, actor, attrs, opts) do
    household_id = w.id

    if Workspace.runs?(w, :rounds) and Turns.household_rounds_on?(household_id) and
         Map.get(posted, :thread_kind, "house") == "house" and
         Keyword.get(opts, :origin) != :work do
      text = "#{attrs["title"]}\n#{attrs["content"]}"

      first =
        if Workspace.runs?(w, :mentions),
          do: Turns.mentions_first_in(household_id, text, actor, thread),
          else: []

      Turns.household_rounds_after_write(household_id, thread, actor, [], first)
    end

    ok
  end

  def rounds_after(other, _w, _actor, _attrs, _opts), do: other

  defp append_reply(actor, view, {thread, t}, by, {text, vote, in_reply_to, to}, ref) do
    number = Workspace.next_reply_number(view, thread)

    # Sent to one resident (seshat#124): whom, by her party.
    meta =
      [
        {"by", by.name},
        {"by_kind", Atom.to_string(actor.kind)},
        {"by_id", actor.id},
        {"at", Words.iso(Clock.now())},
        {"reply", Integer.to_string(number)}
      ] ++
        Words.optional_field("in_reply_to", in_reply_to && Integer.to_string(in_reply_to)) ++
        Words.optional_field("vote", vote) ++
        Words.optional_field("to", to && "resident:" <> to) ++
        Words.optional_field("written_in", ref) ++
        stamp(view, t)

    body = if text == "", do: "Votes #{vote}.", else: text
    path = Words.reply_path(thread, number, by.name)

    with {:ok, _} <-
           Workspace.commit(
             view,
             [{:create, path, Words.render(meta, body)}],
             "Reply ##{number} to #{t.trunk.meta["title"]}",
             by
           ),
         do: {:ok, %{path: path, number: number, doc_commit: doc_commit(meta)}}
  end

  defp doc_commit(meta) do
    case List.keyfind(meta, "doc_commit", 0) do
      {_, commit} -> commit
      nil -> nil
    end
  end

  # A reply on a document post is stamped with the draft it answers
  # (seshat#83): an out-of-date reply says so, whether or not a
  # draft-changed line was ever written.
  defp stamp(view, %{trunk: %{meta: %{"doc" => path}}}),
    do: Words.optional_field("doc_commit", Workspace.draft_commit(view, path))

  defp stamp(_view, _t), do: []

  # A reply her coder writes (`coder: true`, from a turn of her coder's
  # conversation) is hers by its actor and shows under her coder's name,
  # `<resident>'s coder` (sunna#217, sunna/coder#3): a task's worker
  # answering a mention in the thread reads as her coder, never as her.
  defp coder_author(by, %Actor{kind: :resident}, opts) do
    if Keyword.get(opts, :coder) == true,
      do: %{by | name: "#{by.name}'s coder"},
      else: by
  end

  defp coder_author(by, _actor, _opts), do: by

  defp downcase(nil), do: nil

  defp downcase(v), do: String.downcase(v)

  defp may_reply(%Actor{kind: :resident}, _vote, _w), do: :ok

  defp may_reply(%Actor{kind: :witness}, vote, w) when is_binary(vote) do
    if not Workspace.runs?(w, :ballots) or Gaia.household_shape(w.id).witnesses_vote,
      do: :ok,
      else:
        {:error, Error.new(:seshat_household_witness_votes_off, :seshat_household_witnesses_vote)}
  end

  defp may_reply(%Actor{kind: :witness} = actor, _vote, w), do: Workspace.may_post(actor, w)

  defp may_reply(%Actor{}, _vote, _w),
    do: {:error, Error.new(:seshat_household_residents_write, :seshat_household_actor_replies)}

  defp cast(_w, _thread, nil, _actor), do: :ok

  defp cast(w, thread, vote, actor) do
    if Workspace.runs?(w, :ballots),
      do: cast_vote(w.id, thread, vote, actor),
      else: {:error, Error.new(:seshat_workspace_off, :seshat_workspace_no_votes)}
  end

  defp cast_vote(household_id, thread, vote, actor) do
    case Gaia.household_ballot_for_thread(household_id, thread) do
      nil ->
        {:error, Error.new(:seshat_household_not_a_ballot, :seshat_household_vote_no_ballot)}

      ballot ->
        Gaia.vote_household_ballot(household_id, ballot.number, vote, actor)
    end
  end

  # A yes that makes a ballot unanimous closes it at once, the rest of its
  # term waived (gaia#54, seshat#91); short of every member, nothing.
  defp waive_term(household_id, thread, "yes") do
    case Gaia.household_ballot_for_thread(household_id, thread) do
      %{number: n, closed_at: nil} -> Contract.close_ballot(household_id, n, @ballot_actor)
      _closed_or_none -> :ok
    end
  end

  defp waive_term(_household_id, _thread, _vote), do: :ok

  # The watch's poke (seshat#62): every resident watching the thread now,
  # the author aside, gets a letter to its chat naming the thread and the
  # reply, never the words.
  defp poke(household_id, thread, t, written, by, actor) do
    now = Clock.now()

    for watcher <- Gaia.household_watchers(household_id, thread, now),
        watcher != actor.id do
      text = poke_words(by.name, thread, t.trunk.meta["title"], written.number)

      Kumbukumbu.send_letter(watcher, nil, %{to: "Oneiroi chat", text: text}, @watch_actor)
    end

    :ok
  end

  @doc false
  # The watch's letter: the thread and the reply, never the words.
  def poke_words(name, thread, title, number) do
    "#{name} replied in the household thread #{thread} (\"#{title}\"), reply ##{number}. " <>
      "household (action: \"read\") with that path reads it. You asked to be told of new replies here for a while; the watch ends on its own."
  end

  @doc false
  def answer_refused(turn, text, error) do
    letter = refused_words(turn, text, error)

    _ =
      Kumbukumbu.send_letter(
        turn.resident_id,
        nil,
        %{to: "Oneiroi chat", text: letter},
        @rounds_actor
      )

    :ok
  end

  @doc false
  # The refused answer's letter: the error's remedy, and her words kept.
  def refused_words(turn, text, error) do
    why = Map.get(error, :remedy) || Map.get(error, :meaning) || "it was refused"

    "Your answer in your round-robin turn #{turn.turn_id} in #{turn.thread} could not be posted there for you: #{why} " <>
      ~s|The turn is still yours until #{Words.iso(turn.expires_at)}: household (action: "reply") posts it yourself, household (action: "skip") passes it. | <>
      "What you said, kept here so it is not lost:\n\n" <> text
  end

  @doc false
  def answer_kept(household_id, turn, text) do
    letter =
      kept_words(
        turn,
        Turns.household_rounds_ownership(household_id, turn.thread, turn.resident_id),
        text
      )

    _ =
      Kumbukumbu.send_letter(
        turn.resident_id,
        nil,
        %{to: "Oneiroi chat", text: letter},
        @rounds_actor
      )

    :ok
  end

  @doc false
  # The kept answer's receipt, with whose turn the thread's is now.
  def kept_words(turn, ownership, text) do
    "Not posted: your turn #{turn.turn_id} in #{turn.thread} (round #{turn.round}) closed at its window, #{Words.iso(turn.expires_at)}, before your answer was posted. Nothing of it reached the house; the turn is recorded as closed by its window, not as a pass. " <>
      ownership <>
      ~s| Your answer is kept on the turn, and nothing posts it for you: to post it as it stands, household (action: "reply", thread: "#{turn.thread}", kept: "#{turn.turn_id}"), in your turn there or once its rounds stop. To say something else, reply with content as always. What you said, kept:\n\n| <>
      text
  end
end
