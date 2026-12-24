defmodule Oneiroi.Sunna.Sessions do
  @moduledoc """
  Delegated sessions (sunna#264 to #268, agathos-daimon#75): work a
  resident hands to herself, a task of her house queue made from the
  platform template `delegated-session` (one layer, one `session` step
  of hers), opened open in her household's `sessions` project by one
  call that answers at once (`fire/3`, brain#223).

  - **The fire** opens the task in one command and answers with its
    number; the project and the template are the platform's, made in the
    same command as the household's first session.
  - **What it runs on**, frozen on the task: the outcome, the scope list
    as the fire resolved it, the prompt, the toolset after its
    intersection (brain#224), the turn ceiling and the kind of
    conversation it was fired from, whose key the terminal letter goes to
    and which nothing renders.
  - **Its turns** count against the ceiling (`count_turn/5`); at the
    ceiling the platform blocks the step, out of turns (sunna#267).
  - **The switch** off (`switched_off/1`): every session step of hers not
    yet done, failed or blocked is blocked by the platform, a live run
    ended first, with no stop and no rest (sunna#267).
  - **The terminal letter** (`letter/3`): one for each `SessionEnded`,
    written from recorded events to the firing conversation, or to her
    chat when that conversation has ended (sunna#268).
  - **Under M** a ready session's resident with a place free under her N
    is owed the household's next free place (`owed/4`, sunna#265): by
    any other claim, and by a session's claim only to sessions ready
    before it, across the household.
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue.TaskNumbered
  alias Oneiroi.Sunna.FreeTimeRuns
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.QueueCommands, as: C
  alias Oneiroi.Sunna.QueueReads
  alias Oneiroi.Sunna.QueueRestream
  alias Oneiroi.Sunna.QueueRouter
  alias Oneiroi.Sunna.QueueRules
  alias Oneiroi.Sunna.QueueTemplates
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.TaskMoves
  alias Oneiroi.Sunna.WorkDecision

  @project "sessions"
  @template "delegated-session"
  @switch "delegated_sessions"
  @actor Actor.new(:job, "sessions")
  # The work line's own job moves the step for the platform (sunna#109):
  # the queue lets it, as it lets the line fail a stopped run's step.
  @line Actor.new(:job, "sunna_work")
  @step %{name: "Session", type: "session", role: "author"}
  @switched_off "stopped: delegated sessions switched off"
  @out_of_turns "out of turns"

  @doc "The project a session's task opens in (sunna#264)."
  def project, do: @project

  @doc "The platform template a session's task is made from (sunna#264)."
  def template, do: @template

  @doc "The words a session's every call is refused in while the switch is off (brain#225)."
  def switched_off_words, do: "delegated sessions switched off"

  @doc "Whether her agreement lets her fire, claim and reopen sessions (agathos-daimon#75)."
  @spec on?(String.t()) :: boolean()
  def on?(resident_id), do: AgathosDaimon.switch_on?(resident_id, @switch)

  @doc "Whether a task is a delegated session's: its row or page carries a session."
  def session?(%{task: %{session: %{}}}), do: true
  def session?(%{session: %{}}), do: true
  def session?(_), do: false

  # ---- the fire (brain#223, sunna#264) ----

  @doc """
  Fires a session for the resident, from the conversation `session_key`
  names: `attrs` the outcome, the prompt, the scope list already
  resolved and frozen (`[%{"kind", "ref", "given"}]`), the toolset after
  its intersection (action keys), the ceiling (nil for the setting) and
  where it was fired from (`%{"kind", "task", "act"}`). Opens the task and
  answers `{:ok, number}` at once; refused, nothing opens.
  """
  def fire(resident_id, session_key, attrs) do
    with {:ok, h} <- household(resident_id),
         :ok <- switch_on(resident_id),
         {:ok, turns} <- turns(attrs[:turns]),
         :ok <- QueueRestream.ensure(h) do
      TaskMoves.locked(h, fn -> open(h, resident_id, session_key, attrs, turns) end)
    end
  end

  defp household(resident_id) do
    case Gaia.resident_household(resident_id) do
      %{id: h} ->
        {:ok, h}

      _none ->
        {:error,
         Error.new(:sunna_session_refused, :sunna_session_no_household,
           named: "you are in no household, so there is no house queue to fire a session into"
         )}
    end
  end

  defp switch_on(resident_id) do
    if on?(resident_id), do: :ok, else: {:error, switched_off()}
  end

  defp switched_off,
    do:
      Error.new(:sunna_session_switched_off, :sunna_session_switched_off,
        named: switched_off_words()
      )

  @doc "The turn ceiling a fire names, or the setting's; over the bound refused, naming it (sunna#267)."
  def turns(nil), do: {:ok, Config.fetch!(:sunna, :session_turns)}

  def turns(n) when is_integer(n) and n >= 1 do
    max = Config.fetch!(:sunna, :session_turns_max)

    if n <= max,
      do: {:ok, n},
      else:
        {:error,
         Error.new(:sunna_session_refused, :sunna_session_turns_over,
           named: "a ceiling of #{n} turns is over SUNNA_SESSION_TURNS_MAX, #{max}"
         )}
  end

  def turns(_other),
    do:
      {:error,
       Error.new(:sunna_session_refused, :sunna_session_turns_invalid,
         named: "turns is a whole number of turns, at least 1"
       )}

  defp open(h, resident_id, session_key, attrs, turns) do
    q = queue(h)
    n = q.next_task
    slug = "session-#{n}"
    owner = "resident:" <> resident_id

    with :ok <- slug_free(q, slug),
         :ok <- provision(q, h),
         {:ok, layers} <- QueueTemplates.layers_for(h, %{template: @template}, owner) do
      session = %{
        "outcome" => String.trim(attrs[:outcome]),
        "prompt" => String.trim(attrs[:prompt]),
        "scope" => attrs[:scope],
        "tools" => attrs[:tools],
        "turns" => turns,
        "from" => attrs[:from] || %{"kind" => "chat"},
        "key" => session_key,
        "fired_at" => DateTime.to_iso8601(Clock.now())
      }

      command = %C.OpenTask{
        actor: Actor.new(:resident, resident_id),
        at: Clock.now(),
        id: h,
        project: @project,
        slug: slug,
        template: @template,
        title: title(attrs[:outcome]),
        outcome: String.trim(attrs[:outcome]),
        owner: owner,
        layers: layers,
        start_layer: 0,
        links: [],
        builders: [],
        session: session
      }

      with {:ok, [%TaskNumbered{number: ^n}]} <- QueueRouter.dispatch_sited(command),
           {:ok, _} <- TaskMoves.dispatch_move(%{command | task: n}) do
        _ = work_worker().enqueue_check(resident_id)
        {:ok, n}
      end
    end
  end

  # A slug taken anyway (a task moved in by hand) refuses the fire,
  # naming the task that holds it (sunna#264).
  defp slug_free(q, slug) do
    case Enum.find(q.tasks, fn {_n, t} -> t.project == @project and t.slug == slug end) do
      nil ->
        :ok

      {holder, _t} ->
        {:error,
         Error.new(:sunna_session_refused, :sunna_session_slug_taken,
           named: "the slug #{slug} is already held by task ##{holder}"
         )}
    end
  end

  # The project and the template, made by the platform in the household's
  # first session's command; a project already there with the slug is
  # used.
  defp provision(q, h) do
    with :ok <- project(q, h), do: template(q, h)
  end

  defp project(q, h) do
    if q.projects[@project] do
      :ok
    else
      dispatch(%C.OpenProject{
        id: h,
        actor: @actor,
        at: Clock.now(),
        slug: @project,
        name: "Delegated sessions",
        owner: first_witness(h)
      })
    end
  end

  defp template(q, h) do
    case q.templates[@template] do
      nil ->
        dispatch(%C.DefineTemplate{
          id: h,
          actor: @actor,
          at: Clock.now(),
          name: @template,
          title: "A delegated session",
          layers: [[@step]],
          builders: []
        })

      existing ->
        case QueueRules.template_layers([[@step]]) do
          {:ok, ^existing} ->
            :ok

          _ ->
            {:error,
             Error.new(:sunna_session_refused, :sunna_session_template_mismatch,
               named: "the template #{@template} in this house is not the platform's"
             )}
        end
    end
  end

  defp first_witness(h),
    do: Enum.find_value(Gaia.household_members(h), &(&1.kind == "witness" && "witness:" <> &1.id))

  defp dispatch(c), do: with({:ok, _} <- QueueRouter.dispatch_sited(c), do: :ok)

  defp queue(h), do: Commanded.aggregate_state(Oneiroi.Commanded, Queue, "queue-#{h}")

  @doc """
  The title: `Session: ` and the outcome's first line, cut at a word
  boundary to the title's length with an ellipsis when cut (sunna#264).
  """
  def title(outcome) do
    line = outcome |> String.trim() |> String.split("\n", parts: 2) |> hd() |> String.trim()
    room = 200 - String.length("Session: ")

    if String.length(line) <= room do
      "Session: " <> line
    else
      cut = String.slice(line, 0, room - 1)

      cut =
        case String.split(cut, ~r/\s+/) do
          [_one] -> cut
          words -> words |> Enum.drop(-1) |> Enum.join(" ")
        end

      "Session: " <> String.trim_trailing(cut) <> "…"
    end
  end

  # ---- a session's run (brain#225, sunna#267) ----

  @doc """
  The session a conversation is running, by its key: her work session
  for a session task, `%{household, task, act, session}` with the fire as
  frozen; nil for any other conversation.
  """
  def of_key(resident_id, key) when is_binary(key) do
    with %{space: h, task: n} when is_binary(h) and is_integer(n) <-
           Scope.resident(resident_id, fn -> Store.work_session_by_key(key) end),
         %{task: %{session: %{} = s}, layers: layers} <- QueueReads.task(h, n),
         [%{act_id: act} = a | _] <- List.flatten(layers) do
      %{resident_id: resident_id, household: h, task: n, act: act, step: a, session: s}
    else
      _ -> nil
    end
  end

  def of_key(_resident_id, _key), do: nil

  @doc """
  A turn of a session's run counted against its ceiling (sunna#267):
  `:ok` counted (or counted already), `:out_of_turns` at the ceiling,
  `:not_session` for any other step.
  """
  def count_turn(h, task, act, run_id, turn) do
    case QueueReads.task(h, task) do
      %{task: %{session: %{"turns" => ceiling}}} ->
        case TaskMoves.dispatch_move(%C.CountSessionTurn{
               actor: @line,
               at: Clock.now(),
               id: h,
               task: task,
               act: act,
               key: "#{run_id}:#{turn}",
               ceiling: ceiling
             }) do
          {:ok, _} -> :ok
          {:error, %{kind: :sunna_session_out_of_turns}} -> :out_of_turns
          {:error, _} = failed -> failed
        end

      _ ->
        :not_session
    end
  end

  @doc "The platform's block at the ceiling (sunna#267): the step blocked, out of turns."
  def block_out_of_turns(h, task, act),
    do: queues().block(h, task, act, @out_of_turns, nil, @line)

  @doc "A call recorded on its session's task, once by its key (brain#225, seshat#194)."
  def record_call(h, task, act, key, entry) do
    TaskMoves.dispatch_move(%C.RecordSessionCall{
      actor: @actor,
      at: Clock.now(),
      id: h,
      task: task,
      act: act,
      key: key,
      entry: entry
    })
  end

  # ---- the switch moved off (agathos-daimon#75, sunna#267) ----

  @doc """
  The switch read as off for the resident: every session step of hers
  not yet done, failed or blocked is blocked by the platform, its reason
  `stopped: delegated sessions switched off`, a live run on it ended
  first with no further model turn and without being a stop (no actor,
  her line not rested, her other runs not paused). Nothing while the
  switch is on. The steps blocked.
  """
  def switched_off(resident_id) do
    with false <- on?(resident_id),
         {:ok, h} <- household(resident_id) do
      her = "resident:" <> resident_id

      for t <- QueueReads.tasks(h),
          t.project == @project,
          t.status == "open",
          %{session: %{}} <- [t],
          a <- session_steps(h, t.number),
          a.assignee == her,
          a.status not in ~w(done skipped failed blocked) do
        _ = queues().block(h, t.number, a.act_id, @switched_off, nil, @line)
        _ = end_live_run(resident_id, h, t.number, a.act_id)
        a.act_id
      end
    else
      _ -> []
    end
  end

  defp session_steps(h, n) do
    case QueueReads.task(h, n) do
      %{layers: layers} -> Enum.filter(List.flatten(layers), &(&1.type == "session"))
      _ -> []
    end
  end

  defp end_live_run(resident_id, h, task, act) do
    case Enum.find(
           Scope.resident(resident_id, fn -> Store.work_runs() end),
           &(&1.household == h and &1.task == task and &1.act == act)
         ) do
      nil -> :ok
      run -> work_loop().end_session_run(resident_id, run.run_id, act)
    end
  end

  # ---- under M (sunna#265) ----

  @doc """
  How many of the household's free places under M are owed to ready
  sessions, as a claim by `claimer` for `card` reads it (sunna#265): one
  for each other resident with a ready session step whose line can claim
  it now (the switch on, a place free under her own N). A session's own
  claim gives way only to those ready before it, by when each became
  ready across the household (its fire or its reopen); any other claim
  gives way to them all.
  """
  def owed(h, claimer, card, places_free?) do
    mine = if Map.get(card || %{}, :session) == true, do: ready_rank(card)

    h
    |> ready_sessions()
    |> Enum.map(&{resident_of(&1.assignee), ready_rank(&1)})
    |> Enum.reject(fn {who, _rank} -> is_nil(who) or who == claimer end)
    |> Enum.filter(fn {_who, rank} -> is_nil(mine) or rank < mine end)
    |> Enum.map(&elem(&1, 0))
    |> Enum.uniq()
    |> Enum.count(&(on?(&1) and places_free?.(&1)))
  end

  @doc """
  The ready session step her line would claim first, or nil (sunna#265):
  the earliest ready of hers, as `owed/4` reads a claim for it.
  """
  def first_ready(h, resident_id) do
    her = "resident:" <> resident_id

    h
    |> ready_sessions()
    |> Enum.filter(&(&1.assignee == her))
    |> Enum.min_by(&ready_rank/1, fn -> nil end)
  end

  defp ready_sessions(h) do
    h
    |> QueueReads.activities(%{views: ["ready"], type: "session"})
    |> Enum.filter(&(Map.get(&1, :session) == true and is_nil(WorkDecision.step_hold(&1))))
  end

  # When a step became ready, the earliest first, a step never ready last;
  # the task and step break a tie.
  defp ready_rank(card) do
    at =
      case Map.get(card, :ready_at) do
        %DateTime{} = t ->
          DateTime.to_unix(t, :microsecond)

        %NaiveDateTime{} = t ->
          t |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_unix(:microsecond)

        _never ->
          :never
      end

    {at, Map.get(card, :task), to_string(Map.get(card, :act))}
  end

  defp resident_of("resident:" <> id), do: id
  defp resident_of(_), do: nil

  # ---- the terminal letter (sunna#268) ----

  @doc """
  The terminal letter for one `SessionEnded` (its event id `ended`),
  written once: the task, how it ended, the record's citation and counts,
  and the move's note, to the firing conversation, or to her chat when
  that conversation has ended, saying so.
  """
  def letter(h, task, ended) do
    with {:ok, t, s} <- ended_task(h, task),
         false <- Enum.any?(s["letters"] || [], &(&1["ended"] == ended)),
         {:ok, e} <- ended_entry(s, task, ended),
         "resident:" <> resident_id <- t.owner,
         {:ok, to, number} <- deliver(resident_id, s, letter_text(h, t, s, e)) do
      TaskMoves.dispatch_move(%C.RecordSessionLetter{
        actor: @actor,
        at: Clock.now(),
        id: h,
        task: task,
        ended: ended,
        letter: number,
        to: to
      })
    else
      true -> :ok
      nil -> :ok
      other -> other
    end
  end

  # The end is written by the queue's projector, a subscription apart
  # from the handler that asks for its letter: one asked before the row
  # carries it is not there yet, and waits to be tried again; only one
  # already lettered is done.
  defp ended_task(h, task) do
    case QueueReads.task(h, task) do
      %{task: %{session: %{} = s} = t} -> {:ok, t, s}
      _not_yet -> {:error, not_yet(task)}
    end
  end

  defp ended_entry(s, task, ended) do
    case Enum.find(s["ended"] || [], &(&1["event"] == ended)) do
      %{} = e -> {:ok, e}
      nil -> {:error, not_yet(task)}
    end
  end

  defp not_yet(task),
    do:
      Error.new(:sunna_session_end_not_yet, :sunna_sessions_letter_end_not_yet,
        named: "the end of task ##{task} is not on its row yet"
      )

  @doc "A session's record counts (seshat#194): changed, no-op, letters and refused."
  def counts(s) do
    entries = s["entries"] || []
    by = Enum.frequencies_by(entries, & &1["outcome"])

    %{
      changed: Map.get(by, "changed", 0),
      noop: Map.get(by, "noop", 0),
      letters: Map.get(by, "letter", 0),
      refused: Map.get(by, "refused", 0)
    }
  end

  defp letter_text(h, t, s, e) do
    c = counts(s)
    note = if e["note"] in [nil, ""], do: "", else: " Its note: #{e["note"]}"

    "Delegated session ##{t.number} (#{t.title}) #{e["how"]}.#{note}\n\n" <>
      "Its record: #{index_citation(h, t)} (changed #{c.changed}, no-op #{c.noop}, " <>
      "letters #{c.letters}, refused #{c.refused})."
  end

  defp index_citation(h, t) do
    case Gaia.household_slug(h) do
      slug when is_binary(slug) -> Oneiroi.Ref.house(slug, "doc", t.index_doc)
      nil -> t.index_doc
    end
  end

  # The firing conversation's key, or her chat when it has ended (a work
  # run's task session released, a free-time pass closed, a conversation
  # no longer hers), the letter naming where it went and why
  # (kumbukumbu#138, #164).
  defp deliver(resident_id, s, text) do
    key = s["key"]

    sent =
      if ended?(resident_id, s["from"], key),
        do: {:ok, :no_conversation},
        else: Kumbukumbu.letter_to_session(resident_id, key, text, Actor.platform())

    case sent do
      {:ok, %{number: number}} ->
        {:ok, key, number}

      {:ok, :no_conversation} ->
        with {:ok, row} <- ok(AgathosDaimon.fetch(resident_id)),
             {:ok, chat} <- Kumbukumbu.main_session(resident_id, row.account_id, Actor.platform()),
             rerouted =
               text <>
                 "\n\nMeant for #{meant_for(resident_id, s, key)}, which had ended: delivered here, your Oneiroi chat, instead.",
             {:ok, %{number: number}} <-
               Kumbukumbu.letter_to_session(resident_id, chat, rerouted, Actor.platform()) do
          {:ok, chat, number}
        end

      other ->
        other
    end
  end

  defp ok({:ok, row}), do: {:ok, row}

  defp ok(_),
    do:
      {:error,
       Error.new(:sunna_session_refused, :sunna_session_letter_no_resident,
         named: "the session's resident, whose chat the letter was to go to"
       )}

  defp meant_for(resident_id, s, key) do
    name = Kumbukumbu.conversation_name(resident_id, key)
    from = s["from"] || %{}

    Kumbukumbu.letter_run_named(%{
      "title" => name || "the conversation it was fired from",
      "task" => from["task"],
      "act" => from["act"]
    })
  end

  defp ended?(_resident_id, _from, nil), do: true

  defp ended?(resident_id, %{"kind" => "work"}, key) do
    case Scope.resident(resident_id, fn -> Store.work_session_by_key(key) end) do
      %{released_at: nil} -> false
      _ -> true
    end
  end

  defp ended?(resident_id, %{"kind" => "free_time"}, key),
    do: not FreeTimeRuns.live_key?(resident_id, key)

  defp ended?(resident_id, _chat, key), do: is_nil(Kumbukumbu.session_kind(resident_id, key))

  # Named at the call: each of these reads this module back, so an alias
  # would close a cycle `mix xref graph --format cycles` counts.
  defp work_worker, do: Module.concat([Oneiroi, Sunna, WorkWorker])
  defp work_loop, do: Module.concat([Oneiroi, Sunna, WorkLoop])
  defp queues, do: Module.concat([Oneiroi, Sunna, Queues])
end
