defmodule Oneiroi.Brain.Tools.Sessions do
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

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Toolkit

  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Ref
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
    external_fetch external_add route_ask route_define research_ask document_publish document_unpublish
  )

  @doc "Every action's class (brain#224), by its key."
  @spec classes() :: %{String.t() => :default | :named | :never | :own_record}
  def classes, do: Map.new(Toolkit.action_all(), &{&1.key, class(&1)})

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
          [family, action] ->
            Toolkit.action_resolve(family, String.trim(action)) || Toolkit.action_handler(text)

          [_one] ->
            Toolkit.action_handler(text)
        end
    end
  end

  defp entry(_entry), do: nil

  @doc "An action's canonical name, as the record and refusals say it."
  def label(%{family: f, action: a}), do: "#{f} #{a}"

  def label(key) when is_binary(key) do
    case Toolkit.action_handler(key) do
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

  # Triage within the frozen scope (sunna/work#6): an accept or a drop
  # names a listed task; a fold, the task and its source both; reading
  # the list is no write.
  defp scope_check(_session, "queue_triage", _args), do: :ok

  defp scope_check(session, "queue_triage_" <> action, args) do
    tasks =
      Enum.map([args["task"] | List.wrap(args["tasks"])], &numbered/1) |> Enum.reject(&is_nil/1)

    tasks = if action == "fold", do: tasks ++ fold_sources(session, tasks), else: tasks

    case Enum.reject(tasks, &in_scope?(session, "task", &1)) do
      [] when tasks != [] ->
        :ok

      [] ->
        {:refused,
         "out of scope: queue_triage_#{action} names no task on this session's scope list.",
         "triage"}

      [n | _] ->
        {:refused,
         "out of scope: task ##{n} is not on this session's scope list, as frozen at its fire (sunna/work#6).",
         "task ##{n}"}
    end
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

  # A document write's path on the list, and a move's both ends, the
  # one it leaves and the one it lands on (brain#225). Only a move's
  # `from` is a target: a write's `from` is the citation whose words it
  # copies (seshat#177), a source it reads, never one it writes.
  defp scope_check(session, "document_" <> _ = key, args) do
    named = if key == "document_move", do: [args["from"], args["to"]], else: [args["path"]]
    paths = for p <- named, is_binary(p), do: doc_path(p)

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

  # A fold writes its source (sunna/work#6): the source of each task named.
  defp fold_sources(session, tasks) do
    case Oneiroi.Gaia.resident_household(resident(session)) do
      %{id: h} ->
        for n <- tasks,
            %{task: %{source_task: s}} <- [Sunna.queue_task(h, n)],
            is_integer(s),
            do: s

      _ ->
        []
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

  def target("document_move", %{"from" => from, "to" => to})
      when is_binary(from) and is_binary(to),
      do: "#{doc_path(from)} → #{doc_path(to)}"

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
      {:documents, paths} -> documents_identity(resident(session), paths)
      {:thread, thread} -> thread_identity(session.household, thread)
      _ -> nil
    end
  end

  defp target_kind("letter_send", _args), do: :letter
  defp target_kind("queue_task_open", _args), do: :new_task

  defp target_kind("household_reply", args),
    do: {:thread, "threads/" <> thread_path(args["thread"])}

  defp target_kind("document_" <> _, args), do: document_kind(args)

  defp target_kind(_key, args) do
    case numbered(args["task"]) do
      n when is_integer(n) -> {:task, n}
      _none -> nil
    end
  end

  # A document write's one path, or a move's two ends, the one it leaves
  # and the one it lands on.
  defp document_kind(%{"path" => path}) when is_binary(path), do: {:document, doc_path(path)}

  defp document_kind(args) do
    case for(p <- [args["from"], args["to"]], is_binary(p), do: doc_path(p)) do
      [] -> nil
      paths -> {:documents, paths}
    end
  end

  defp task_identity(h, n) do
    case Sunna.queue_task(h, n) do
      %{task: t, layers: layers} = page ->
        steps = layers |> List.flatten() |> Enum.map_join(", ", &"#{&1.act_id} #{&1.status}")
        # Compared by the whole page, so a write that leaves the status and
        # the steps as they were (a note, a label, a mark) still reads as
        # changed; the words name the status and the steps.
        hash = :erlang.phash2(page)
        %{"words" => "#{t.status}; #{steps}", "hash" => hash}

      nil ->
        nil
    end
  end

  # A document's identity is its words and its standing in the library:
  # its classification, kind, status and title beside the words' digest,
  # so a classify, an adopt or an archive that leaves the words as they
  # were still reads as changed.
  defp document_identity(resident_id, path) do
    case Seshat.document(resident_id, path) do
      {:ok, %{content: content, document: row}} ->
        words = :erlang.phash2(content)

        standing =
          :erlang.phash2(
            Map.take(row, [
              :kind,
              :status,
              :title,
              :class_person,
              :class_domain,
              :proposed_person,
              :proposed_domain
            ])
            |> Map.put(:classified, not is_nil(row.classified_at))
          )

        %{
          "words" =>
            "words #{Integer.to_string(words, 16)}, standing #{Integer.to_string(standing, 16)}",
          "hash" => {words, standing}
        }

      {:error, %{kind: :seshat_not_adopted}} ->
        %{"words" => "not adopted", "hash" => :not_adopted}

      {:error, %{kind: :seshat_document_archived}} ->
        %{"words" => "archived", "hash" => :archived}

      _ ->
        %{"words" => "absent", "hash" => nil}
    end
  end

  defp documents_identity(resident_id, paths) do
    each = Enum.map(paths, &{&1, document_identity(resident_id, &1)})

    %{
      "words" => Enum.map_join(each, "; ", fn {p, i} -> "#{p}: #{i["words"]}" end),
      "hash" => Enum.map(each, fn {_p, i} -> i["hash"] end)
    }
  end

  # A thread's identity is its replies: how many, and its last one's number.
  defp thread_identity(h, thread) do
    case Seshat.household_thread_tally(h, thread) do
      %{replies: n, last: last} ->
        %{"words" => "#{n} replies, last ##{last}", "hash" => {n, last}}

      nil ->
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

  def record(session, turn, key, args, {:ran, before, answer, write?}),
    do: record(session, turn, key, args, {:ran, before, answer, write?, []})

  def record(_session, _turn, key, _args, {:ran, _before, _answer, _write?, _outputs})
      when key in @own_record,
      do: :ok

  def record(session, turn, key, args, {:ran, before, answer, write?, outputs}) do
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
        written(session, turn, key, args, before, {answer, outputs})
    end
  end

  defp written(session, turn, "letter_send", args, _before, {_answer, outputs}),
    do: letter(session, turn, args, outputs)

  defp written(session, turn, "queue_task_open", args, _before, {answer, _outputs}),
    do:
      put(session, turn, "queue_task_open", args, %{
        "tool" => label("queue_task_open"),
        "target" => opened_task(answer) || "new task",
        "outcome" => "changed",
        "before" => "absent",
        "after" => "open",
        "linked" => true
      })

  # A write whose target has no identity to compare was accepted, so it
  # is never read as a no-op: it is listed as changed, with no identity.
  defp written(session, turn, key, args, before, _answer) do
    now = identity(session, key, args)

    changed? =
      is_nil(before) or is_nil(now) or before["hash"] != now["hash"]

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
    do: String.starts_with?(answer, Toolkit.not_done()) or String.starts_with?(answer, "Not done")

  defp refused_answer?(_answer), do: false

  # A sent letter by its own number in her letters, the one the send
  # returned as its output (her copy, for a housemate's), cited as her
  # letter, and by whom it went to as the letter itself records it (her
  # chat, for one redirected from an ended run). One accepted whose
  # number cannot be read is recorded all the same, without it.
  defp letter(session, turn, args, outputs) do
    number = Enum.find_value(outputs, &sent_number/1)
    sent = number && Kumbukumbu.letter(resident(session), number)
    to = (sent && sent.to_name) || to_string(args["to"])

    put(session, turn, "letter_send", args, %{
      "tool" => label("letter_send"),
      "target" => "letter to #{to}",
      "outcome" => "letter",
      "letter" => number,
      "citation" => number && letter_citation(session, turn, number),
      "to" => to,
      "held" => number != nil and Sunna.work_letter_held?(resident(session), number)
    })
  end

  defp sent_number(%{kind: "letter", ref: ref}), do: numbered(to_string(ref))
  defp sent_number(_output), do: nil

  defp letter_citation(session, turn, number) do
    slug =
      Map.get(turn, :slug) ||
        case AgathosDaimon.fetch(resident(session)) do
          {:ok, %{slug: slug}} -> slug
          _none -> nil
        end

    if slug, do: Ref.format(slug, "letter", number), else: "letter/#{number}"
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
