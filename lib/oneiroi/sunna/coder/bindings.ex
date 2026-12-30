defmodule Oneiroi.Sunna.Coder.Bindings do
  @moduledoc """
  A step's binding to one of her primary coder's conversations
  (sunna#219): the session key a handoff bound it to, the runtime and the
  state, `live`, `ended` or `pending` (handed off with no conversation
  open, settled when the conversation the daemon starts answers its
  wake). Every later letter for the step goes to that key.

  The handoff's edge works out which conversation (`for_hand_off/4`); the
  transitions come from the conversation's own events
  (`Oneiroi.Sunna.Coder.Reactions`); the step's stream decides each
  (`Oneiroi.Sunna.Queue.Task.Binding`).
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Coder.Refusals
  alias Oneiroi.Sunna.Coder.Workers
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Store.Queue, as: S
  @type state :: :live | :ended | :pending
  @type t :: %{
          state: state(),
          session_key: String.t() | nil,
          runtime: String.t() | nil,
          resident_id: String.t() | nil,
          title: String.t() | nil,
          since: DateTime.t() | nil,
          letters: [pos_integer()]
        }

  @doc "The step's binding, or nil when none (never bound, or cleared by a reopen)."
  @spec binding(String.t(), pos_integer(), String.t()) :: t() | nil
  def binding(household_id, task, act) do
    Scope.platform(fn ->
      Repo.one(
        from(a in S.Activity,
          where: a.household_id == ^household_id and a.task == ^task and a.act_id == ^act
        )
      )
    end)
    |> of_row()
  end

  @doc """
  Where a letter to her coder about `step` goes (kumbukumbu#169): the
  step as letters carry it and the session key of its live or ended
  binding, or nil while it is unbound, so the hand-off routes it. `step`
  is written `<task>.<act>` ("123.8"). One reading for every path that
  sends such a letter, her letter_send and the witness's route alike,
  each refusal naming its check: a step not in that form
  (`sunna_letter_step_invalid`), or a resident in no household, whose
  coder no step is bound to (`sunna_letter_no_household`).
  """
  @spec coder_letter_route(String.t(), term()) ::
          {:ok, %{step: map(), to_session: String.t() | nil}} | {:error, term()}
  def coder_letter_route(resident_id, step) do
    with {:ok, task, act} <- parse_step(step),
         {:ok, household} <- household_of(resident_id) do
      key =
        case binding(household, task, act) do
          %{state: state, session_key: key} when state in [:live, :ended] -> key
          _unbound -> nil
        end

      key =
        case Kumbukumbu.coder_supersession(resident_id, key) do
          %{session_key: replacement} -> replacement
          nil -> key
        end

      {:ok, %{step: %{"household" => household, "task" => task, "act" => act}, to_session: key}}
    end
  end

  defp parse_step(step) when is_binary(step) do
    s = String.trim(step)

    with [_whole, digits] <- Regex.run(~r/\A(\d+)\.\d+\z/, s),
         {task, ""} when task > 0 <- Integer.parse(digits) do
      {:ok, task, s}
    else
      _malformed -> step_invalid(step)
    end
  end

  defp parse_step(step), do: step_invalid(step)

  defp step_invalid(step),
    do:
      {:error,
       Error.new(:sunna_letter_step_invalid, :sunna_bindings_letter_step_invalid,
         named: "the step #{inspect(step)} is not <task>.<act>"
       )}

  defp household_of(resident_id) do
    case Oneiroi.Gaia.resident_household(resident_id) do
      %{id: id} -> {:ok, id}
      nil -> {:error, Error.new(:sunna_letter_no_household, :sunna_bindings_letter_no_household)}
    end
  end

  @doc "The binding an activity row holds, or nil."
  @spec of_row(map() | nil) :: t() | nil
  def of_row(%{binding_state: state} = a) when state in ~w(live ended pending) do
    %{
      state: String.to_existing_atom(state),
      session_key: a.binding_session_key,
      runtime: a.binding_runtime,
      resident_id: Rules.assignee_resident_id(a.assignee),
      title: a.binding_title,
      since: a.binding_since,
      letters: a.binding_letters || []
    }
  end

  def of_row(_row), do: nil

  @doc """
  A step's binding as its page shows it (sunna#219, amending sunna#148):
  state, runtime, title, session key and its words, where its handoff
  stands: delivered and not yet read, read in a turn (and not taken
  while the step is not active), its conversation ended, or waiting for
  a conversation; nil with no binding. A step blocked by its coder's
  limit says the block, not the ended conversation.
  """
  @spec view(map()) :: map() | nil
  def view(row) do
    case of_row(row) do
      nil ->
        nil

      b ->
        %{
          state: Atom.to_string(b.state),
          runtime: b.runtime,
          title: b.title,
          session_key: b.session_key,
          attempt_id: row.binding_attempt_id || attempt_id(row.household_id, row.act_id, b.since),
          words: words(b, row)
        }
    end
  end

  defp words(%{state: :pending}, _row), do: "handed off; waiting for her coder's conversation"

  defp words(%{state: :ended}, %{status: "blocked", block_source: %{"kind" => "limit"}}), do: nil
  defp words(%{state: :ended}, _row), do: "bound conversation ended"

  # Bound by her coder's own take (no handoff): where it was taken.
  defp words(%{state: :live} = b, %{handed_off: handed, status: "active"}) when handed != true,
    do: "taken in #{b.title || AgathosDaimon.runtime_name(b.runtime)}"

  defp words(%{state: :live} = b, row) do
    where = b.title || AgathosDaimon.runtime_name(b.runtime)

    case read_in(b) do
      nil ->
        "handed off; addressed to #{where}, not yet read" <> unheard(b, where)

      turn ->
        if row.status == "active",
          do: "read in turn #{turn}",
          else: "read in turn #{turn}, not taken"
    end
  end

  # An unread hand-off to a conversation that has gone silent
  # (sunna/coder#14): unread since its letter reached the key, and nothing
  # heard from the conversation within the silence bound.
  defp unheard(%{resident_id: id, session_key: key, letters: [_ | _] = letters}, where)
       when is_binary(id) do
    with %{since: %DateTime{} = since} <- Kumbukumbu.letter_status(id, Enum.max(letters)),
         %{heard_at: heard} <- Kumbukumbu.coder_silence(id, key),
         true <- is_nil(heard) or DateTime.compare(since, heard) != :lt do
      "; unread since #{stamp(since)}, and #{where} " <>
        if(heard, do: "has not spoken since #{stamp(heard)}", else: "is gone")
    else
      _ -> ""
    end
  end

  defp unheard(_b, _where), do: ""

  defp stamp(at), do: Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")

  # The turn that read the handoff: its latest letter's, once that turn ended.
  defp read_in(%{letters: []}), do: nil

  defp read_in(%{resident_id: id, letters: letters}) when is_binary(id),
    do: Kumbukumbu.letter_status(id, Enum.max(letters))[:read_in]

  defp read_in(_b), do: nil

  @doc """
  The steps bound to a session key in states given, across households:
  `[%{household_id, task, act, state, status, handed_off}]`. A platform
  read by name: the key is hers alone, and the caller is her
  conversation's own event.
  """
  @spec bound_to(String.t(), [String.t()]) :: [map()]
  def bound_to(session_key, states) do
    Scope.platform(fn ->
      Repo.all(
        from(a in S.Activity,
          where: a.binding_session_key == ^session_key and a.binding_state in ^states,
          select: %{
            household_id: a.household_id,
            task: a.task,
            act: a.act_id,
            state: a.binding_state,
            status: a.status,
            handed_off: a.handed_off,
            assignee: a.assignee,
            runtime: a.binding_runtime,
            source: a.block_source
          }
        )
      )
    end)
  end

  @doc """
  The step her coder holds bound live to `session_key` and in play
  (active, or handed off and not yet taken), the latest bound when more
  than one is: `%{household_id, task, act}`, or nil. What a primary's
  permission prompt names as its step (truss#6).
  """
  @spec step_of(String.t(), String.t()) :: map() | nil
  def step_of(resident_id, session_key) do
    coder = Rules.assignee_print(Rules.assignee_coder(resident_id))

    Scope.platform(fn ->
      Repo.one(
        from(a in S.Activity,
          where:
            a.binding_session_key == ^session_key and a.binding_state == "live" and
              a.assignee == ^coder and
              (a.status == "active" or (a.status == "pending" and a.handed_off == true)),
          order_by: [desc: a.binding_since],
          limit: 1,
          select: %{household_id: a.household_id, task: a.task, act: a.act_id}
        )
      )
    end)
  end

  @doc "An attempt is the step's current binding event, distinct after a new binding."
  def attempt_id(household, act, %DateTime{} = since),
    do: "#{household}/#{act}/#{DateTime.to_unix(since, :microsecond)}"

  def attempt_id(_household, _act, _since), do: nil

  @doc "The attempt a routed letter can wake, or why it has no attempt."
  def wake_attempt(resident_id, key, %{"household" => h, "task" => task, "act" => act}) do
    case activity(h, task, act) do
      nil ->
        :untracked

      row ->
        case of_row(row) do
          %{state: :live, resident_id: ^resident_id, session_key: ^key, since: since} ->
            row.binding_attempt_id || attempt_id(h, act, since)

          _ ->
            :waiting
        end
    end
  end

  def wake_attempt(_resident_id, _key, _step), do: :untracked

  @doc "Her steps bound pending, waiting on the conversation the daemon starts (sunna#219)."
  @spec pending_for(String.t()) :: [map()]
  def pending_for(resident_id) do
    coder = Rules.assignee_print(Rules.assignee_coder(resident_id))

    Scope.platform(fn ->
      Repo.all(
        from(a in S.Activity,
          where: a.assignee == ^coder and a.binding_state == "pending",
          order_by: [a.binding_since],
          select: %{
            household_id: a.household_id,
            task: a.task,
            act: a.act_id,
            since: a.binding_since,
            attempt_id: a.binding_attempt_id
          }
        )
      )
    end)
  end

  @doc """
  The binding a handoff makes (sunna#219), worked out at its edge:
  `{:ok, attrs}` with `resident_id`, `runtime`, `session_key` (nil:
  pending) and `title`; `:none` when the step is no coder's, which the
  handoff itself refuses. Refused when her primary is detached, when the
  key named is no open conversation of her primary's, or when none is
  named and several are open, listing them.
  """
  @spec for_hand_off(String.t(), pos_integer(), String.t(), String.t() | nil) ::
          {:ok, map()} | :none | {:error, Error.t()}
  def for_hand_off(household_id, task, act, key),
    do: household_id |> handing(task, act, key) |> Refusals.shown()

  @doc """
  The binding a take makes (sunna#219): when her primary coder takes its
  own step from one of its conversations, `key` that conversation's
  session key, and the step is unbound or its binding has ended,
  `{:ok, attrs}` as `for_hand_off/4` gives them, bound live to `key`;
  `:none` otherwise (another's step, a step bound live or pending, a
  key that is no open conversation of her primary's), and the take
  binds nothing. The step's own stream decides again with the take.
  """
  @spec for_take(String.t(), pos_integer(), String.t(), String.t(), Actor.t()) ::
          {:ok, map()} | :none
  def for_take(household_id, task, act, key, %Actor{kind: :resident, id: id})
      when is_binary(key) do
    with %{assignee: assignee} = row <- activity(household_id, task, act),
         {:ok, %{kind: :coder, id: ^id}} <- Rules.assignee_parse(assignee),
         true <- unbound?(of_row(row)),
         runtime = Queue.primary_runtime(id),
         true <- Kumbukumbu.runtime_attached?(id, runtime),
         open = Kumbukumbu.open_coder_conversations(id, runtime),
         %{} = one <- Enum.find(open, &(&1.session_key == key)),
         true <- worker_here?(Workers.open_worker(household_id, task, id, open), key) do
      {:ok, %{resident_id: id, runtime: runtime, session_key: key, title: one.title}}
    else
      _other -> :none
    end
  end

  def for_take(_household_id, _task, _act, _key, _actor), do: :none

  defp unbound?(nil), do: true
  defp unbound?(%{state: :ended}), do: true
  defp unbound?(_bound), do: false

  # A take from another conversation than the open worker's binds nothing
  # (sunna/coder#3): the task's coding steps stay with its worker.
  defp worker_here?(nil, _key), do: true
  defp worker_here?(%{session_key: key}, key), do: true
  defp worker_here?(_worker, _key), do: false

  @doc "Runs a handoff while its coder's active slot cannot change."
  @spec with_handoff_slot(String.t(), pos_integer(), String.t(), (-> result)) ::
          result | :aborted
        when result: var
  def with_handoff_slot(household_id, task, act, fun) do
    case assigned_coder(household_id, task, act) do
      {:ok, id} -> Kumbukumbu.with_coder_slot_lock(id, fun)
      :none -> fun.()
    end
  end

  defp assigned_coder(household_id, task, act) do
    with %{assignee: assignee} <- activity(household_id, task, act),
         {:ok, %{kind: :coder, id: id}} <- Rules.assignee_parse(assignee) do
      {:ok, id}
    else
      _ -> :none
    end
  end

  defp handing(household_id, task, act, key) do
    case assigned_coder(household_id, task, act) do
      {:ok, id} ->
        runtime = Queue.primary_runtime(id)

        if Kumbukumbu.runtime_attached?(id, runtime),
          do: to_worker(household_id, task, id, runtime, key),
          else:
            {:error,
             Error.new(:sunna_handoff_coder_detached, :sunna_bindings_coder_detached,
               refusal: "coder_detached",
               runtime: runtime
             )}

      :none ->
        :none
    end
  end

  # With the task's worker in one of her primary's open conversations,
  # the handoff goes to it (sunna/coder#3): named or not; a handoff naming
  # another conversation is refused, naming the worker's. Where none is
  # open, she chooses as sunna#219 has it.
  defp to_worker(household_id, task, id, runtime, key) do
    open = Kumbukumbu.open_coder_conversations(id, runtime)

    case Workers.open_worker(household_id, task, id, open) do
      nil ->
        choose(id, runtime, key, open)

      %{session_key: worker} when key in [nil, worker] ->
        choose(id, runtime, worker, open)

      %{session_key: worker} = w ->
        {:error,
         Error.new(:sunna_handoff_worker_elsewhere, :sunna_bindings_worker_elsewhere,
           refusal: "worker_elsewhere",
           session_key: key,
           worker: worker,
           runtime: runtime,
           named:
             "task ##{task}'s worker is her coder's conversation #{worker_words(w)}, which is open: the task's coding steps go to it, not to #{key}. Hand off naming it, or naming none"
         )}
    end
  end

  defp worker_words(%{title: title, session_key: key}) when is_binary(title),
    do: "#{inspect(title)}, session_key #{key}"

  defp worker_words(%{session_key: key}), do: "session_key #{key}"

  defp choose(id, runtime, nil, []),
    do: {:ok, %{resident_id: id, runtime: runtime, session_key: nil, title: nil}}

  defp choose(id, runtime, nil, [one]),
    do:
      {:ok, %{resident_id: id, runtime: runtime, session_key: one.session_key, title: one.title}}

  defp choose(_id, runtime, nil, open),
    do:
      {:error,
       Error.new(:sunna_handoff_conversation_ambiguous, :sunna_bindings_several_open,
         refusal: "several_open",
         runtime: runtime,
         open: Enum.map(open, &%{session_key: &1.session_key, title: &1.title}),
         named: open_words(runtime, open)
       )}

  defp choose(id, runtime, key, open) do
    case Enum.find(open, &(&1.session_key == key)) do
      %{} = one ->
        {:ok, %{resident_id: id, runtime: runtime, session_key: key, title: one.title}}

      nil ->
        {:error,
         Error.new(:sunna_handoff_conversation_unknown, :sunna_bindings_not_open,
           refusal: "not_open",
           session_key: key,
           runtime: runtime,
           open: Enum.map(open, &%{session_key: &1.session_key, title: &1.title}),
           named:
             "#{key} is no open conversation of her #{runtime} primary. " <>
               open_words(runtime, open)
         )}
    end
  end

  @doc """
  Her primary's open conversations as her handoff run's prompt lists
  them (sunna#219, task #181): with several open, each by its title,
  session key and when it last spoke, newest first, as the several-open
  refusal words them, for her to name one; "" with one open or none,
  where nothing changes. The platform never picks one for her.
  """
  @spec choices(String.t()) :: String.t()
  def choices(resident_id) do
    runtime = Queue.primary_runtime(resident_id)

    open = Kumbukumbu.open_coder_conversations(resident_id, runtime)
    listed(resident_id, runtime, open)
  end

  @doc """
  Her primary's open conversations as her handoff run's prompt for a
  step of task `task` lists them (sunna/coder#3, sunna#219): with the
  task's worker in one of them, that one first, saying it holds the
  task's worker and the handoff goes there, so she need name none; with
  none, `choices/1`'s list and the ask to name one by its session key
  and say which and why.
  """
  @spec choices(String.t(), String.t(), pos_integer()) :: String.t()
  def choices(resident_id, household_id, task) do
    runtime = Queue.primary_runtime(resident_id)
    open = Kumbukumbu.open_coder_conversations(resident_id, runtime)

    case Workers.open_worker(household_id, task, resident_id, open) do
      nil ->
        case listed(resident_id, runtime, open) do
          "" ->
            ""

          listed ->
            listed <>
              " Name the one you choose by its `session_key` in the handoff, and say in its note which you chose and why."
        end

      %{session_key: key} = w ->
        {mine, others} = Enum.split_with(open, &(&1.session_key == key))

        others =
          if others == [],
            do: "",
            else:
              " Her other open conversations: " <>
                Enum.map_join(
                  others,
                  "; ",
                  &"#{inspect(&1.title)}, session_key #{&1.session_key}#{spoke(&1)}"
                ) <>
                "."

        "Her #{runtime} primary's conversation #{inspect(hd(mine).title)}, session_key #{key}#{spoke(hd(mine))}, holds task ##{task}'s worker (sunna/coder#3), which has done its coding steps since #{w.act}: the handoff goes to it, so name it or none." <>
          others
    end
  end

  defp listed(resident_id, runtime, open) do
    case {open, Kumbukumbu.coder_slot_key(resident_id, runtime)} do
      {[_, _ | _], _} -> open_words(runtime, open) <> "."
      {[%{session_key: key}], key} -> open_words(runtime, open) <> "."
      _ -> ""
    end
  end

  # The refusal lists the open conversations (sunna#219) in the words
  # her tool shows her, each by its session_key, newest first, with when
  # it last spoke, so she can name one: the details alone never reach her.
  defp open_words(runtime, []), do: "Her #{runtime} primary has no open conversation"

  defp open_words(runtime, open) do
    listed =
      Enum.map_join(open, "; ", fn c ->
        "#{inspect(c.title)}, session_key #{c.session_key}#{spoke(c)}"
      end)

    "Her #{runtime} primary has #{length(open)} open conversations, newest first: #{listed}"
  end

  defp spoke(%{last_at: %DateTime{} = at}),
    do: ", last spoke " <> Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")

  defp spoke(_c), do: ""

  @doc "Routes the step's letters to the bound key (kumbukumbu#169), answering the numbers there."
  @spec route(String.t(), String.t(), pos_integer(), String.t(), String.t(), Actor.t()) ::
          [pos_integer()]
  def route(resident_id, household_id, task, act, key, actor) do
    step = %{"household" => household_id, "task" => task, "act" => act}

    case Kumbukumbu.route_letters(resident_id, step, key, actor) do
      {:ok, numbers} -> numbers
      _failed -> []
    end
  end

  @doc "Ends a step's live binding to `key`, from that conversation's end."
  @spec end_binding(map(), String.t(), String.t() | nil) :: :ok | {:error, term()}
  def end_binding(step, key, reason),
    do:
      dispatch(%C.EndBinding{
        actor: Actor.platform(),
        at: Clock.now(),
        id: step.household_id,
        task: step.task,
        act: step.act,
        session_key: key,
        reason: reason
      })

  @doc "Moves a step still live at the superseded key to the slot holder."
  @spec move_binding(map(), String.t(), map()) :: :ok | {:error, term()}
  def move_binding(step, from_key, %{session_key: key, title: title, cause_id: cause_id}) do
    dispatch(%C.MoveBinding{
      actor: Actor.platform(),
      at: Clock.now(),
      id: step.household_id,
      task: step.task,
      act: step.act,
      from_key: from_key,
      session_key: key,
      title: title,
      cause_id: cause_id
    })
  end

  @doc "The steps moved by this slot-taking, even after further changes to their bindings."
  @spec moved_by(String.t()) :: [map()]
  def moved_by(cause_id) when is_binary(cause_id) do
    Scope.platform(fn ->
      Repo.all(
        from(h in S.History,
          where: h.cause_id == ^cause_id and h.what == "binding moved",
          order_by: [h.task, h.act_id],
          select: %{household_id: h.household_id, task: h.task, act: h.act_id}
        )
      )
    end)
  end

  @doc "Makes a step's ended binding to `key` live again, from that session's resumption."
  @spec resume_binding(map(), String.t()) :: :ok | {:error, term()}
  def resume_binding(step, key),
    do:
      dispatch(%C.ResumeBinding{
        actor: Actor.platform(),
        at: Clock.now(),
        id: step.household_id,
        task: step.task,
        act: step.act,
        session_key: key
      })

  @doc "Settles a pending binding on the conversation that answered its wake, routing its letters there."
  @spec settle(String.t(), map(), String.t(), String.t() | nil) :: :ok | {:error, term()}
  def settle(resident_id, step, key, wake_id) do
    actor = Actor.platform()
    letters = route(resident_id, step.household_id, step.task, step.act, key, actor)

    title =
      case Kumbukumbu.conversation(resident_id, key) do
        %{title: title} -> title
        nil -> nil
      end

    dispatch(%C.SettleBinding{
      actor: actor,
      at: Clock.now(),
      id: step.household_id,
      task: step.task,
      act: step.act,
      session_key: key,
      title: title,
      wake_id: wake_id,
      letters: letters
    })
  end

  defp dispatch(command) do
    with {:ok, _} <- Queue.dispatch_move(command), do: :ok
  end

  defp activity(household_id, task, act) do
    Scope.platform(fn ->
      Repo.one(
        from(a in S.Activity,
          where: a.household_id == ^household_id and a.task == ^task and a.act_id == ^act
        )
      )
    end)
  end
end
