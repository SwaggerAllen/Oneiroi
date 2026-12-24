defmodule Oneiroi.Brain.Sessions do
  @moduledoc """
  A delegated session's tool boundary (brain#223 to #225, sunna#266):
  which actions a session may hold, the checks every call of its run
  passes, and the record each call leaves on its task.

  - **Every action is classified** by its canonical identity (family and
    action, brain#192), never by its family alone: `:default`, in the
    toolset a fire names none for; `:named`, joining it only when the fire
    names it; `:never`, refused at the fire whoever names it; and
    `:own_record`, the run's own records (its memory feedback, a wrap's
    journal row), which no toolset or scope reads. A new action with no
    class fails the classification's test.
  - **A session's run** is a turn whose conversation is the work session
    of a task carrying a session (`session_of/1`).
  - **The checks, in order** (`check/4`): the switch; the toolset; for a
    write, the house alone (any `space` but the house is out of reach,
    sunna#264), then its scope (the frozen list; the session's own task
    by a note, a question or a move of its own step; found work filed
    from it; and a letter inside the house, never to her coder by any
    name it answers to), with `queue_move`'s per-move rule. Her
    authority's own checks run after, unchanged, inside the call.
  - **The record** (`record/5`): a write that changed its target, with
    the target's identity before and after; one that changed nothing; a
    letter, by citation and recipient, sent or held; and a refused call
    with the refusal's words. Reads are no entry. Each is keyed by its
    call's own identity (`call_key/3`), never a count kept in a
    process, so a retry records nothing twice and two calls are two.
  """

  alias Oneiroi.Brain.Tools.Action
  alias Oneiroi.Brain.Tools.Args
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.Sunna

  @cache {__MODULE__, :session}

  # ---- the classification (brain#224) ----

  # Her read tools of these families are the default's reads.
  @default_read_families ~w(library household queue transcript source memory)
  @default_writes ~w(queue_task_open queue_task_edit queue_task_note queue_task_document queue_task_wait queue_move queue_question document_write document_edit letter_send)
  @own_record ~w(memory_feedback journal_add journal_done)
  # What a session writes on its own task besides its own step's moves
  # (brain#225 (2)): its notes and its questions, and nothing else.
  @own_task_writes ~w(queue_task_note queue_question)

  # What a person must do in her own turn: her identity files and soul
  # edits; the contract, consent and custody; succession; commitments;
  # keepsakes; a review's decision; promotion; a fire; and every send
  # outside the house.
  @never ~w(
    soul_annotate soul_edit soul_edit_accept soul_edit_decline identity_file_retire
    revision_accept revision_add revision_decline wash_resolve
    contract_agree contract_decline contract_propose contract_renew contract_safe
    custody_answer custody_revoke
    succession_c0 succession_consent succession_decline succession_encounter succession_evidence
    succession_farewell succession_judge succession_nominate succession_open succession_propose
    succession_question succession_stop succession_tag succession_panel succession_room
    succession_screen succession_packet succession_next
    commitment_make commitment_keep commitment_release
    keepsake_note keepsake_register
    queue_decide household_promote session_fire
    reply_draft correspondent_block correspondent_unblock mail_forward
    external_fetch external_add route_ask route_define research_ask document_publish
  )

  @doc "Every action's class (brain#224), by its key."
  @spec classes() :: %{String.t() => :default | :named | :never | :own_record}
  def classes, do: Map.new(Action.all(), &{&1.key, class(&1)})

  @doc "One action's class (brain#224)."
  def class(%{key: key} = action) do
    cond do
      key in @never -> :never
      key in @own_record -> :own_record
      key in @default_writes -> :default
      action.family in @default_read_families and read?(key) -> :default
      true -> :named
    end
  end

  @doc "The actions the classification names by hand, for its test: the never list, the run's own records and the default's writes."
  def named_by_hand,
    do: %{never: @never, own_record: @own_record, default_writes: @default_writes}

  defp read?(key) do
    case tools().spec(key) do
      %{kind: :read} -> true
      _ -> false
    end
  end

  @doc "The default toolset's keys (brain#224), before the intersection."
  def default_keys, do: for({key, :default} <- classes(), do: key)

  # ---- the fire's toolset (brain#223, #224) ----

  @doc """
  A fire's toolset, intersected with what `offered` (her contract and
  role, as her listing reads them) holds: `nil` or `"default"` the
  default; a list, each entry an action by its key (`queue_move`) or its
  canonical name (`queue move`, `queue.move`), `default` among them
  standing for the default. A never-delegable action or one she lacks
  refuses the fire, naming it. `{:ok, keys}` or `{:refused, words}`.
  """
  def toolset(named, offered) do
    entries = if named in [nil, "default", []], do: ["default"], else: List.wrap(named)

    entries
    |> Enum.reduce_while({:ok, []}, fn entry, {:ok, acc} ->
      case add_entry(entry, offered) do
        {:ok, keys} -> {:cont, {:ok, acc ++ keys}}
        refused -> {:halt, refused}
      end
    end)
    |> case do
      {:ok, keys} -> {:ok, Enum.uniq(keys)}
      refused -> refused
    end
  end

  defp add_entry(entry, offered) do
    case entry(entry) do
      :default ->
        {:ok, Enum.filter(default_keys(), &MapSet.member?(offered, &1))}

      nil ->
        {:refused,
         "tools names #{inspect(entry)}, which is no action; name one by its family and action, as queue move."}

      action ->
        named_action(action, offered)
    end
  end

  defp named_action(%{key: key} = action, offered) do
    case class(action) do
      :never ->
        {:refused,
         "#{label(action)} is never delegable to a session (brain#224); a session's fire cannot name it."}

      :own_record ->
        {:ok, []}

      _class ->
        if MapSet.member?(offered, key),
          do: {:ok, [key]},
          else:
            {:refused,
             "#{label(action)} is not a tool you hold now, so a session cannot hold it."}
    end
  end

  defp entry(entry) when is_binary(entry) do
    case String.trim(entry) do
      "default" ->
        :default

      text ->
        case String.split(text, [" ", ".", ":", "/"], parts: 2, trim: true) do
          [family, action] -> Action.resolve(family, String.trim(action)) || Action.handler(text)
          [_one] -> Action.handler(text)
        end
    end
  end

  defp entry(_entry), do: nil

  @doc "An action's canonical name, as the record and refusals say it."
  def label(%{family: f, action: a}), do: "#{f} #{a}"

  def label(key) when is_binary(key) do
    case Action.handler(key) do
      nil -> key
      action -> label(action)
    end
  end

  # ---- the fire's scope (brain#223) ----

  @doc """
  The scope list resolved and frozen (brain#223): each entry a house task
  by number (`12`, `#12`, `task:12`), a house thread by path
  (`thread:<path>`, `threads/<path>`, or its house citation), or a
  document of her library by path, one not yet written among them,
  frozen as that path. `{:ok, entries}` or `{:refused, words}`.
  """
  def scope(entries, household_id) when is_list(entries) and entries != [] do
    Enum.reduce_while(entries, {:ok, []}, fn given, {:ok, acc} ->
      case scope_entry(given, household_id) do
        {:ok, entry} -> {:cont, {:ok, acc ++ [entry]}}
        {:refused, _} = refused -> {:halt, refused}
      end
    end)
  end

  def scope(_entries, _household_id),
    do:
      {:refused,
       "scope is required: a list of the objects the session may write, each a task, a document path or a thread."}

  defp scope_entry(n, h) when is_integer(n), do: task_entry(n, to_string(n), h)

  defp scope_entry(given, h) when is_binary(given) do
    text = String.trim(given)

    cond do
      Regex.match?(~r/\A(?:#|task[:\/ ]?)?\d+\z/, text) ->
        [n] = Regex.run(~r/\d+/, text)
        task_entry(String.to_integer(n), given, h)

      String.starts_with?(text, "thread:") ->
        thread_entry(String.trim_leading(String.replace_prefix(text, "thread:", ""), "/"), given)

      String.starts_with?(text, "threads/") ->
        thread_entry(String.replace_prefix(text, "threads/", ""), given)

      String.starts_with?(text, "house/") ->
        case Oneiroi.Ref.parse_house(text) do
          {:ok, %{kind: "thread", ref: ref}} ->
            thread_entry(ref, given)

          _ ->
            {:refused,
             "scope names #{inspect(given)}, which is no task, document or thread of yours to write."}
        end

      document_path?(text) ->
        {:ok, %{"kind" => "document", "ref" => String.trim_leading(text, "/"), "given" => given}}

      true ->
        {:refused,
         "scope names #{inspect(given)}, which is no task, document or thread of yours to write."}
    end
  end

  defp scope_entry(given, _h),
    do:
      {:refused,
       "scope names #{inspect(given)}, which is no task, document or thread of yours to write."}

  defp task_entry(n, given, h) do
    case Sunna.queue_task(h, n) do
      %{task: _} -> {:ok, %{"kind" => "task", "ref" => n, "given" => given}}
      nil -> {:refused, "scope names task ##{n}, which your house queue has no task numbered."}
    end
  end

  defp thread_entry("", given),
    do: {:refused, "scope names #{inspect(given)}, a thread with no path."}

  defp thread_entry(path, given),
    do: {:ok, %{"kind" => "thread", "ref" => path, "given" => given}}

  # A library path: a Markdown file, at her root or under a kind, never
  # climbing out of the library.
  defp document_path?(text),
    do: String.ends_with?(text, ".md") and not String.contains?(text, "..") and text != ".md"

  # ---- a session's run (brain#225) ----

  @doc "The session the turn's conversation runs, or nil: read once per conversation in this process."
  def session_of(%{resident_id: id} = turn) do
    case Map.get(turn, :session_key) do
      key when is_binary(key) ->
        cache = Process.get(@cache, %{})

        case Map.fetch(cache, key) do
          {:ok, found} ->
            found

          :error ->
            found = Sunna.session_of_key(id, key)
            Process.put(@cache, Map.put(cache, key, found))
            found
        end

      _ ->
        nil
    end
  end

  def session_of(_turn), do: nil

  @doc "Whether the action is hidden from a session's listing: outside its toolset and no record of the run's own."
  def hidden?(nil, _key), do: false

  def hidden?(%{session: s}, key),
    do: key not in (s["tools"] || []) and key not in @own_record

  @doc """
  The checks a session's call passes before it runs (brain#225): `:ok`,
  or `{:refused, words, target}`. A run's own records pass untouched.
  """
  def check(_session, key, _args, _write?) when key in @own_record, do: :ok

  def check(%{session: s} = session, key, args, write?) do
    cond do
      not Sunna.sessions_on?(resident(session)) ->
        {:refused, Sunna.sessions_switched_off_words(), target(key, args)}

      key not in (s["tools"] || []) ->
        {:refused, "#{label(key)} is outside this session's toolset (brain#224).",
         target(key, args)}

      write? and outside_house?(args) ->
        {:refused,
         "out of scope: a session writes only in the house; space #{args["space"]} is out of its reach (sunna#264).",
         target(key, args)}

      write? ->
        scope_check(session, key, args)

      true ->
        :ok
    end
  end

  defp resident(%{resident_id: id}), do: id

  # A write naming any space but the house (sunna#264): a succession's
  # queue or workspace, or her own threads, are out of a session's reach.
  defp outside_house?(args), do: Map.get(args, "space") not in [nil, "house"]

  # The scope (brain#225, sunna#266).
  # Refused by what the recipient resolves to, never its spelling: `coder`
  # and `claude-code`, and any conversation of her coder's by its name
  # (`Claude Code · <folder>`). `house` stays: it hands no step to anyone.
  defp scope_check(session, "letter_send", args) do
    to = String.trim(to_string(args["to"] || ""))

    if String.downcase(to) in ["coder", "claude-code"] or
         Kumbukumbu.coder_conversation?(resident(session), to),
       do:
         {:refused,
          "a session sends no letter to your coder, by any name: its letters stay among your housemates, your witness and your own conversations (brain#224).",
          "letter to #{to}"},
       else: :ok
  end

  defp scope_check(session, "queue_task_open", args) do
    if numbered(args["source_task"]) == session.task and
         to_string(args["source_act"]) == session.act,
       do: :ok,
       else:
         {:refused,
          "out of scope: a session opens a task only to file found work, with source_task #{session.task} and source_act #{session.act} (sunna#266).",
          "new task"}
  end

  defp scope_check(session, "queue_move", args) do
    task = numbered(args["task"])
    move_rule(session, task, to_string(args["act"] || ""), to_string(args["move"] || ""))
  end

  defp scope_check(session, "queue_" <> _ = key, args) do
    case numbered(args["task"]) do
      nil ->
        {:refused, "out of scope: #{label(key)} names no object on this session's scope list.",
         label(key)}

      n when n == session.task ->
        if key in @own_task_writes,
          do: :ok,
          else:
            {:refused,
             "out of scope: a session writes its own task only by a note, a question or a move of its own step (brain#225); #{label(key)} is none.",
             "task ##{n}"}

      n ->
        if in_scope?(session, "task", n),
          do: :ok,
          else:
            {:refused, "out of scope: task ##{n} is not on this session's scope list.",
             "task ##{n}"}
    end
  end

  # A document write's path, and a move's destination, each on the list.
  defp scope_check(session, "document_" <> _, args) do
    paths = for p <- [args["path"], args["to"]], is_binary(p), do: doc_path(p)

    case Enum.reject(paths, &in_scope?(session, "document", &1)) do
      [] when paths != [] ->
        :ok

      [] ->
        {:refused, "out of scope: the call names no document on this session's scope list.",
         "document"}

      [path | _] ->
        {:refused, "out of scope: #{path} is not on this session's scope list.", path}
    end
  end

  defp scope_check(session, "household_reply", args) do
    thread = thread_path(args["thread"])

    if in_scope?(session, "thread", thread),
      do: :ok,
      else:
        {:refused, "out of scope: the thread #{thread} is not on this session's scope list.",
         thread}
  end

  defp scope_check(_session, key, args) do
    {:refused, "out of scope: #{label(key)} names no object on this session's scope list.",
     target(key, args)}
  end

  # The per-move rule (sunna#266).
  defp move_rule(%{task: task, act: act}, task, act, move) when move in ~w(finish block fail),
    do: :ok

  defp move_rule(%{task: task}, task, _act, move),
    do:
      {:refused,
       "a session moves its own step only to finish, block or fail (sunna#266); #{move} is not one.",
       "task ##{task}"}

  defp move_rule(session, task, _act, move) do
    cond do
      not in_scope?(session, "task", task) ->
        {:refused, "out of scope: task ##{task} is not on this session's scope list.",
         "task ##{task}"}

      move in ~w(skip reopen assign own_layer) ->
        :ok

      true ->
        {:refused,
         "a session moves a step of a task in its scope only to skip, reopen, assign or own a layer, never to #{move} (sunna#266).",
         "task ##{task}"}
    end
  end

  defp in_scope?(%{session: s}, kind, ref),
    do: Enum.any?(s["scope"] || [], &(&1["kind"] == kind and &1["ref"] == ref))

  defp doc_path(path), do: path |> String.trim() |> String.trim_leading("/")

  defp thread_path(nil), do: ""

  defp thread_path(text) do
    text
    |> to_string()
    |> String.trim()
    |> String.replace_prefix("threads/", "")
    |> String.split("#", parts: 2)
    |> hd()
  end

  @doc "What a call names as its target, as the record says it."
  def target("letter_send", args), do: "letter to #{args["to"]}"

  def target(key, args) do
    cond do
      is_integer(numbered(args["task"])) -> "task ##{numbered(args["task"])}"
      is_binary(args["path"]) -> String.trim_leading(args["path"], "/")
      is_binary(args["thread"]) -> "thread #{thread_path(args["thread"])}"
      true -> label(key)
    end
  end

  # ---- the record (brain#225, seshat#194) ----

  @doc "The target's identity now, as the record compares before and after: nil where it has none."
  def identity(session, key, args) do
    case target_kind(key, args) do
      {:task, n} -> task_identity(session.household, n)
      {:document, path} -> document_identity(resident(session), path)
      _ -> nil
    end
  end

  defp target_kind("letter_send", _args), do: :letter
  defp target_kind("queue_task_open", _args), do: :new_task

  defp target_kind(key, args) do
    cond do
      is_integer(numbered(args["task"])) ->
        {:task, numbered(args["task"])}

      String.starts_with?(key, "document_") and is_binary(args["path"]) ->
        {:document, doc_path(args["path"])}

      true ->
        nil
    end
  end

  defp task_identity(h, n) do
    case Sunna.queue_task(h, n) do
      %{task: t, layers: layers} = page ->
        steps = layers |> List.flatten() |> Enum.map_join(", ", &"#{&1.act_id} #{&1.status}")
        hash = :erlang.phash2({t, layers, Map.get(page, :history)})
        %{"words" => "#{t.status}; #{steps}", "hash" => hash}

      nil ->
        nil
    end
  end

  defp document_identity(resident_id, path) do
    case Seshat.document(resident_id, path) do
      {:ok, %{content: content}} ->
        hash = :erlang.phash2(content)
        %{"words" => "words #{Integer.to_string(hash, 16)}", "hash" => hash}

      _ ->
        %{"words" => "absent", "hash" => nil}
    end
  end

  @doc """
  Records a session's call on its task (brain#225): `before` the target's
  identity read before it ran, `answer` the call's words. A read that
  ran is no entry.
  """
  def record(session, turn, key, args, {:refused, words, target}) do
    put(session, turn, key, args, %{
      "tool" => label(key),
      "target" => target,
      "outcome" => "refused",
      "words" => words
    })
  end

  def record(_session, _turn, key, _args, {:ran, _before, _answer, _write?})
      when key in @own_record,
      do: :ok

  def record(session, turn, key, args, {:ran, before, answer, write?}) do
    cond do
      refused_answer?(answer) ->
        put(session, turn, key, args, %{
          "tool" => label(key),
          "target" => target(key, args),
          "outcome" => "refused",
          "words" => answer
        })

      # A read is no entry; nor are its own task's notes, questions and
      # moves, which are that task's own history.
      not write? or own_task?(session, key, args) ->
        :ok

      true ->
        written(session, turn, key, args, before, answer)
    end
  end

  defp written(session, turn, "letter_send", args, _before, answer),
    do: letter(session, turn, args, answer)

  defp written(session, turn, "queue_task_open", args, _before, answer),
    do:
      put(session, turn, "queue_task_open", args, %{
        "tool" => label("queue_task_open"),
        "target" => opened_task(answer) || "new task",
        "outcome" => "changed",
        "before" => "absent",
        "after" => "open",
        "linked" => true
      })

  defp written(session, turn, key, args, before, _answer) do
    now = identity(session, key, args)
    changed? = (before && before["hash"]) != (now && now["hash"])

    put(session, turn, key, args, %{
      "tool" => label(key),
      "target" => target(key, args),
      "outcome" => if(changed?, do: "changed", else: "noop"),
      "before" => before && before["words"],
      "after" => now && now["words"]
    })
  end

  # Its notes, questions and own moves (brain#225), the only writes on
  # its own task the scope lets pass.
  defp own_task?(session, key, args),
    do: key in ["queue_move" | @own_task_writes] and numbered(args["task"]) == session.task

  defp refused_answer?(answer) when is_binary(answer),
    do: String.starts_with?(answer, Args.not_done()) or String.starts_with?(answer, "Not done")

  defp refused_answer?(_answer), do: false

  defp letter(session, turn, args, answer) do
    case Regex.run(~r/letter #(\d+)/, answer) do
      [_, n] ->
        number = String.to_integer(n)
        held? = Sunna.work_letter_held?(resident(session), number)

        put(session, turn, "letter_send", args, %{
          "tool" => label("letter_send"),
          "target" => "letter to #{args["to"]}",
          "outcome" => "letter",
          "letter" => number,
          "to" => to_string(args["to"]),
          "held" => held?
        })

      nil ->
        :ok
    end
  end

  defp opened_task(answer) do
    case Regex.run(~r/#(\d+)/, answer) do
      [_, n] -> "task ##{n}"
      nil -> nil
    end
  end

  defp put(session, turn, key, args, entry) do
    _ =
      Sunna.record_session_call(
        session.household,
        session.task,
        session.act,
        call_key(turn, key, args),
        entry
      )

    :ok
  end

  @doc """
  A call's key in the record (brain#225, seshat#194), the same in every
  process: its turn, the call's own identity as the runtime gave it
  (`call_id` on the turn: a model's tool-call id with its round, or a
  runner's JSON-RPC request id) and a digest of the action and its
  arguments. A retry of the call carries the same identity and records
  once; two deliberate calls, identical arguments or not, carry two. A
  call that came with no identity is keyed afresh, so it is never taken
  for another's retry.
  """
  def call_key(turn, key, args) do
    ref = Map.get(turn, :turn_ref) || "turn"

    case Map.get(turn, :call_id) do
      id when is_binary(id) and id != "" -> "#{ref}/#{id}/#{digest(key, args)}"
      _none -> "#{ref}/once:#{Base.encode16(:crypto.strong_rand_bytes(12), case: :lower)}"
    end
  end

  defp digest(key, args) do
    :sha256
    |> :crypto.hash(:erlang.term_to_binary({key, args}))
    |> Base.encode16(case: :lower)
    |> binary_part(0, 16)
  end

  defp numbered(n) when is_integer(n), do: n

  defp numbered(text) when is_binary(text) do
    case Integer.parse(String.trim_leading(String.trim(text), "#")) do
      {n, ""} -> n
      _ -> nil
    end
  end

  defp numbered(_), do: nil

  # Read back through the tools' module, named at the call: it reaches
  # this one, and an alias would close a cycle.
  defp tools, do: Module.concat([Oneiroi, Brain, Tools])
end
