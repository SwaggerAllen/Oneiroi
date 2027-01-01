defmodule Oneiroi.Brain.Queue.HouseQueue do
  @moduledoc """
  The house queue's moves as the screens and the tools make them
  (sunna#80): the artifact's head read at the moment of the move
  (`Oneiroi.Brain.Queue.QueueHeads`) and handed to the queue, which refuses or
  lapses on it (Scarlett's first guard); and a `promote-to-house`
  activity finished by the promotion alone, after the library's own
  checks (her second).

  A queue is keyed on its workspace (sunna#135): the house's, keyed by
  its household's id, or a succession's, keyed by its own. In a
  succession workspace's queue a promotion is into that workspace
  (seshat#117: her file as her repository's head holds it, copied to
  `shared/<her slug>/<path>`), the copy cited by the workspace's own
  prefix, and a review pinned at the workspace's commit is read there.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock

  alias Oneiroi.Brain.Queue.AutoMergeWorker
  alias Oneiroi.Brain.Queue.HouseCopy
  alias Oneiroi.Brain.Queue.MergePassWorker
  alias Oneiroi.Brain.Queue.MergeWatchWorker
  alias Oneiroi.Brain.Queue.Pulls
  alias Oneiroi.Brain.Queue.QueueHeads
  alias Oneiroi.Gaia
  alias Oneiroi.Ref
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna

  @doc """
  Takes an activity, its artifact's head read now. `from_session:` the
  session key of her primary coder's conversation the take came from,
  which binds her coder's unbound step there (sunna#219).
  """
  def take(household_id, task, act, %Actor{} = actor, opts \\ []) do
    with :ok <- unmarked(household_id, task),
         :ok <- review_access(household_id, task, act, actor),
         do:
           Sunna.queue_take(household_id, task, act, actor,
             head: head(household_id, task, act),
             from_session: opts[:from_session]
           )
  end

  # A review can outlive permission to read its artifact. Check again
  # at decision, even for a pinned copy that needs no head lookup.
  defp review_access(h, task, act, %Actor{kind: :witness} = actor) do
    with :house <- space(h),
         %{layers: layers} <- Sunna.queue_task(h, task),
         %{type: "review", artifact: cite} when is_binary(cite) <-
           Enum.find(List.flatten(layers), &(&1.act_id == act)),
         true <- shelf_artifact?(h, cite) do
      with {:ok, _} <- Seshat.household_participation(actor), do: :ok
    else
      _other -> :ok
    end
  end

  defp review_access(_h, _task, _act, _actor), do: :ok

  defp shelf_artifact?(h, cite) do
    case Seshat.house_citation(cite) do
      {:ok, %{path: path}} -> path != "CONTRACT.md"
      :error -> QueueHeads.place(h, cite) == :resident
    end
  end

  @doc """
  Finishes an activity, its artifact's head read now; `pin` defaults to
  that head. An implement finished with a pull request's citation as its
  `result` carries it to the merge reviews after it that name none
  (sunna#141); a result that is no pull request finishes all the same.
  """
  def finish(household_id, task, act, attrs, %Actor{} = actor, opts \\ []) do
    # A note's or a result's citations resolve for its writer, or the
    # finish is refused (seshat#148); `rewrites: true` answers `{:ok,
    # rewrites}`, each short form stored canonical (brain#180).
    with :ok <- unmarked(household_id, task),
         {:ok, attrs, rewrites} <- Seshat.check_citations(actor, attrs, [:note, :result]),
         :ok <- finish_checked(household_id, task, act, attrs, actor),
         :ok <-
           queue_citations(actor, "#{household_id}/#{task}/#{act}/finish", [
             attrs[:note],
             attrs[:result]
           ]),
         do: rewritten(rewrites, opts)
  end

  defp rewritten(rewrites, opts),
    do: if(opts[:rewrites] == true, do: {:ok, rewrites}, else: :ok)

  # A resident's queue note or result holds its citations as a record
  # nobody edits (seshat#145), in her scope, bound at its writing.
  defp queue_citations(%Actor{kind: :resident, id: resident_id}, id, words) do
    text = words |> Enum.filter(&is_binary/1) |> Enum.join("\n")
    Seshat.record_citations(resident_id, "queue", id, text, Clock.now())
  end

  defp queue_citations(_actor, _id, _words), do: :ok

  defp finish_checked(household_id, task, act, attrs, actor) do
    head = head(household_id, task, act)

    attrs =
      attrs
      |> stored_result()
      |> Map.put(:head, head)
      |> Map.put_new(:pin, head)
      |> Map.put(:base, built_on(household_id, task, act, head, "resolve-conflicts"))

    with :ok <-
           Sunna.queue_finish(
             household_id,
             task,
             act,
             Map.drop(attrs, [:promoted, :cited]),
             actor
           ) do
      carry_pr(household_id, task, act, attrs[:result], actor)
    end
  end

  # A pull request's citation in any spelling is stored in its full form
  # (sunna#212); any other result as it is.
  defp stored_result(%{result: result} = attrs) when is_binary(result),
    do: %{attrs | result: Pulls.stored(String.trim(result))}

  defp stored_result(attrs), do: attrs

  # The build's pull request onto the reviews of its merge (sunna#141),
  # and a decision transfer's onto the task's PR slot first (sunna#153), so
  # the transfer's review, the implement, the merge's review and the
  # release work on it. The finish stands whatever the fill or the attach
  # answers: a review that refuses it shows its own attach prompt
  # (sunna#139).
  defp carry_pr(household_id, task, act, result, actor) do
    result = if is_binary(result), do: String.trim(result)

    with true <- Sunna.queue_pr_citation?(result),
         %{layers: layers} <- Sunna.queue_task(household_id, task),
         i when is_integer(i) <-
           Enum.find_index(layers, fn l -> Enum.any?(l, &(&1.act_id == act)) end),
         %{type: type} = a when type in ["implement", "decision-transfer"] <-
           Enum.find(Enum.at(layers, i), &(&1.act_id == act)) do
      _ = fill_own_slot(household_id, task, a, result, actor)
      layers = Sunna.queue_task(household_id, task).layers

      for later <- Enum.drop(layers, i + 1),
          a <- later,
          a.type == "review" and a.action == "merge",
          a.status not in ~w(done skipped),
          not Sunna.queue_pr_citation?(a.artifact) do
        attach_pr(household_id, task, a.act_id, result, actor)
      end

      :ok
    else
      _no_pr -> :ok
    end
  end

  # The transfer's own slot, still open on the task (sunna#153): filled
  # with its pull request, the base read for the merge's review on it
  # (sunna#161).
  defp fill_own_slot(household_id, task, %{type: "decision-transfer", slot: slot}, pr, actor)
       when is_binary(slot),
       do: fill_slot(household_id, task, slot, pr, actor)

  defp fill_own_slot(_household_id, _task, _act, _pr, _actor), do: :ok

  @doc """
  Fills a task's open slot with its citation (sunna#80); a pull request's
  base is read now and checked against the merge's reviews on the slot
  (sunna#161).
  """
  def fill_slot(household_id, task, slot, artifact, %Actor{} = actor) do
    artifact = if is_binary(artifact), do: Pulls.stored(String.trim(artifact)), else: artifact
    base = if Sunna.queue_pr_citation?(artifact), do: QueueHeads.base(artifact)
    Sunna.queue_fill_slot(household_id, task, slot, artifact, actor, base: base)
  end

  @doc """
  Attaches a pull request to a merge's review (sunna#139), its head read
  now; a review approved and waiting on its merge settles at once when
  the pull request has merged already (sunna#118).
  """
  def attach_pr(household_id, task, act, artifact, %Actor{} = actor) do
    artifact = if is_binary(artifact), do: Pulls.stored(String.trim(artifact)), else: artifact
    pr? = Sunna.queue_pr_citation?(artifact)
    head = if pr?, do: QueueHeads.head(household_id, artifact)
    base = if pr?, do: QueueHeads.base(artifact)

    with :ok <- Sunna.queue_attach_pr(household_id, task, act, artifact, head, actor, base: base) do
      _ = merged_already(household_id, task, act)
      :ok
    end
  end

  @doc """
  The head a review is checked against (brain#141): the commit that last
  changed what its artifact names (`QueueHeads`), or nil where none can
  be read or the citation is pinned. Shown beside a live review so its
  reviewer pins it.
  """
  def review_head(_household_id, artifact) when not is_binary(artifact), do: nil
  def review_head(household_id, artifact), do: QueueHeads.head(household_id, artifact)

  @doc """
  The reviews ready for `actor` that read the house document at `path`
  (brain#141): a review naming it by its house citation, or naming the
  resident's own document whose house copy it is
  (`shared/<slug>/<path>`). Each with its task, its artifact and the
  head it is checked against.
  """
  def reviews_reading(%Actor{} = actor, path) do
    case household_of(actor) do
      %{id: h} ->
        for c <-
              Sunna.queue_activities(h, %{
                who: "#{actor.kind}:#{actor.id}",
                views: ["ready", "active"]
              }),
            c.type == "review",
            is_binary(c.artifact),
            reads?(c.artifact, path),
            do: %{
              act: c.act,
              task: c.task,
              artifact: c.artifact,
              head: review_head(h, c.artifact)
            }

      _none ->
        []
    end
  end

  defp household_of(%Actor{kind: :resident, id: id}), do: Gaia.resident_household(id)

  defp household_of(%Actor{} = actor) do
    case Gaia.household_of(actor) do
      id when is_binary(id) -> %{id: id}
      _none -> nil
    end
  end

  defp reads?("house/" <> _ = cite, path) do
    case Seshat.house_citation(cite) do
      {:ok, %{path: ^path}} -> true
      _other -> false
    end
  end

  defp reads?(citation, path) do
    case own_cited(citation) do
      {:ok, slug, own} -> path == "shared/#{slug}/#{own}"
      _other -> false
    end
  end

  @doc "Decides a review on what the reviewer read: `pin` (the head now when not named), the head read now beside it."
  def decide(household_id, task, act, attrs, %Actor{} = actor, opts \\ []) do
    # A decision's note cites as any write does (seshat#148).
    with :ok <- unmarked(household_id, task),
         :ok <- review_access(household_id, task, act, actor),
         {:ok, attrs, rewrites} <- Seshat.check_citations(actor, attrs, [:note]),
         :ok <- decide_checked(household_id, task, act, attrs, actor),
         at = DateTime.to_unix(Clock.now(), :microsecond),
         :ok <-
           queue_citations(actor, "#{household_id}/#{task}/#{act}/decide/#{at}", [attrs[:note]]),
         do: rewritten(rewrites, opts)
  end

  # A waiver reads no revision: it pins none (sunna#180).
  defp decide_checked(household_id, task, act, %{outcome: "waived"} = attrs, actor) do
    with :ok <- Sunna.queue_decide(household_id, task, act, attrs, actor) do
      _ = merged_already(household_id, task, act)
      _ = AutoMergeWorker.ask(household_id, task)
      _ = pass_trigger(household_id, task)
      :ok
    end
  end

  defp decide_checked(household_id, task, act, attrs, actor) do
    head = head(household_id, task, act)
    # A pinned citation names its revision (sunna#99; the witness,
    # 2026-11-24: an approval of task #12's pinned document was refused
    # for naming none): with no pin given and no head to read, the
    # approval is of the revision the citation names.
    given = attrs[:pin] || head || cited_pin(household_id, task, act)
    pin = settled(household_id, task, act, given, head, actor)
    base = if attrs[:outcome] == "approved", do: built_on(household_id, task, act, pin, "review")
    attrs = attrs |> Map.put(:head, head) |> Map.put(:pin, pin) |> Map.put(:base, base)

    with :ok <- Sunna.queue_decide(household_id, task, act, attrs, actor) do
      _ = merged_already(household_id, task, act)
      # Every decision on a task asks whether its pull request merges
      # into staging now (sunna#182, brain#169), or, on doc-to-pr's
      # resolve-conflicts version, triggers its merge pass (sunna#199).
      _ = AutoMergeWorker.ask(household_id, task)
      _ = pass_trigger(household_id, task)
      :ok
    end
  end

  # A pull request becoming eligible triggers the pass (sunna#199): every
  # decision on a task on the resolve-conflicts version.
  defp pass_trigger(household_id, task) do
    case Sunna.queue_task(household_id, task) do
      %{task: %{resolve_conflicts: true}} -> MergePassWorker.trigger(household_id)
      _older -> :ok
    end
  end

  # The base a pull request's head was built on (sunna#200, #204), read
  # for an approval of it or resolve-conflicts' finish on a task on the
  # resolve-conflicts version alone.
  defp built_on(household_id, task, act, head, type) do
    with %{task: %{resolve_conflicts: true}, layers: layers} <-
           Sunna.queue_task(household_id, task),
         %{type: ^type, artifact: artifact} <-
           Enum.find(List.flatten(layers), &(&1.act_id == act)),
         true <- Sunna.queue_pr_citation?(artifact) do
      QueueHeads.built_on(artifact, head)
    else
      _none -> nil
    end
  end

  # A pull request merged before its review was approved settles at once
  # (sunna#118), rather than at the watch's next minute.
  defp merged_already(household_id, task, act) do
    with %{layers: layers} <- Sunna.queue_task(household_id, task),
         %{awaiting_merge: true, artifact: artifact} = a <-
           Enum.find(List.flatten(layers), &(&1.act_id == act)) do
      MergeWatchWorker.settle(%{
        household: household_id,
        task: task,
        act: act,
        artifact: artifact,
        destination: a.destination
      })
    end
  end

  # A house document's citation is pinned at the house's commit when it
  # was read (`household_read`), which is not the commit that last changed
  # the file; any other write to the house since made them differ, and
  # the guard refused every decision as read on a moved document (the
  # witness, 2026-11-23: Scarlett's peer review of task #12, refused on an
  # unchanged document). The pin she read is the head when the document's
  # words at it are the words at the head (sunna#98).
  defp settled(_h, _task, _act, pin, nil, _actor), do: pin
  defp settled(_h, _task, _act, nil, _head, _actor), do: nil

  defp settled(household_id, task, act, pin, head, actor) do
    cond do
      String.starts_with?(head, pin) or String.starts_with?(pin, head) -> pin
      same_words?(household_id, task, act, pin, head, actor) -> head
      true -> pin
    end
  end

  # The words she read at her pin are the words at the head (sunna#98,
  # brain#141): a house document read at the house's commit; or, for a
  # review naming a resident's own document, the house's copy of it read
  # at that commit, promoted from the head itself (report #41, 2026-12-01:
  # Scarlett's two pins of the house copy of
  # lily:design/whole-record-retrieval.md were refused, because the head
  # is Lily's repository's last commit to the file, and only a house
  # citation was ever compared).
  defp same_words?(household_id, task, act, pin, head, actor) do
    with %{layers: layers} <- Sunna.queue_task(household_id, task),
         %{artifact: artifact} when is_binary(artifact) <-
           Enum.find(List.flatten(layers), &(&1.act_id == act)) do
      read_the_head?(household_id, artifact, pin, head, actor)
    else
      _cannot_tell -> false
    end
  end

  defp read_the_head?(_h, "house/" <> _ = cite, pin, head, actor) do
    with {:ok, %{path: path}} <- Seshat.house_citation(cite),
         {:ok, %{content: then}} <- Seshat.household_read(actor, path, at: pin),
         {:ok, %{content: now}} <- Seshat.household_read(actor, path, at: head) do
      body(then) == body(now)
    else
      _cannot_tell -> false
    end
  end

  # A succession workspace's own document, in its own queue (sunna#135).
  defp read_the_head?(household_id, "succession/" <> _ = cite, pin, head, actor) do
    with {:succession, _id} = space <- space(household_id),
         {:ok, %{path: path}} <- Seshat.succession_citation(cite),
         {:ok, %{content: then}} <- Seshat.household_read(actor, path, at: pin, space: space),
         {:ok, %{content: now}} <- Seshat.household_read(actor, path, at: head, space: space) do
      body(then) == body(now)
    else
      _cannot_tell -> false
    end
  end

  defp read_the_head?(household_id, citation, pin, head, actor) do
    with {:ok, slug, path} <- own_cited(citation),
         {:ok, %{content: copy}} <-
           Seshat.household_read(
             actor,
             "shared/#{slug}/#{path}",
             [at: pin] ++ space_opts(household_id)
           ),
         [_all, source] <- Regex.run(~r/^source:\s*"?([^"\n]+?)"?\s*$/m, front(copy)),
         [cited, sha] <- String.split(source, "@", parts: 2) do
      cited == "#{slug}:#{path}" and sha != "" and
        (String.starts_with?(head, sha) or String.starts_with?(sha, head))
    else
      _cannot_tell -> false
    end
  end

  defp own_cited(citation) do
    with [slug, _rest] <- String.split(citation, ":", parts: 2),
         {:ok, path} <- own_path(citation) do
      {:ok, slug, path}
    end
  end

  # A document's words, its front matter left out: a copy refreshed with
  # the same words is the same document.
  defp body(text) do
    case Regex.run(~r/\A---\n.*?\n---\n?(.*)\z/s, text) do
      [_all, rest] -> String.trim(rest)
      nil -> String.trim(text)
    end
  end

  defp front(text) do
    case Regex.run(~r/\A---\n(.*?)\n---/s, text) do
      [_all, meta] -> meta
      nil -> ""
    end
  end

  @doc """
  Promotes a file of the resident's to the house and finishes the
  `promote-to-house` activity it stands for with the copy and the commit
  promoted. The promotion runs first and on its own terms; a refusal
  leaves the activity where it was.
  """
  def promote(%Actor{kind: :resident} = actor, path, household_id, task, act, attrs) do
    # The promote is the task's step: its copy's thread is the task's work
    # document thread (seshat#129; the witness's answer to queue question
    # 50.19).
    with :ok <- unmarked(household_id, task),
         {:ok, p} <- promote_into(space(household_id), actor, path, Map.put(attrs, "task", task)) do
      pin = p.source |> String.split("@") |> List.last()
      finish = fn -> finish_promoted(household_id, task, act, pin, p.path, actor) end

      case unblocked(household_id, task, act, actor, finish) do
        :ok -> {:ok, Map.put(p, :finished, true)}
        {:error, refused} -> {:ok, p |> Map.put(:finished, false) |> Map.put(:refused, refused)}
      end
    end
  end

  # Into the queue's workspace: the house's promotion (seshat#99), or a
  # succession workspace's, seshat#117's, which copies her file as her
  # repository's head holds it and has no commit to choose.
  defp unmarked(h, n) do
    case Sunna.queue_task(h, n) do
      %{task: %{mark: %{} = m}} ->
        {:error,
         Sunna.Error.new(:sunna_queue_invalid, :sunna_queue_marked,
           named: Sunna.queue_said(h, "Questionable — #{m["marker"]} asked #{m["question"]}")
         )}

      _ ->
        :ok
    end
  end

  defp promote_into(:house, actor, path, attrs), do: Seshat.household_promote(actor, path, attrs)

  defp promote_into({:succession, id}, actor, path, _attrs),
    do: Seshat.succession_promote(actor, id, path)

  defp finish_promoted(household_id, task, act, pin, copy, actor),
    do:
      Sunna.queue_finish(
        household_id,
        task,
        act,
        %{
          pin: pin,
          head: head(household_id, task, act),
          promoted: copy,
          cited: house_cited(household_id, copy)
        },
        actor
      )

  # The copy as the house cites it (sunna#133), for the later activities
  # on the same document; nil when the house has no name to cite it by.
  defp house_cited(household_id, copy) do
    case space(household_id) do
      {:succession, _id} -> succession_cited(household_id, copy)
      :house -> house_slug_cited(household_id, copy)
    end
  end

  defp house_slug_cited(household_id, copy) do
    case Gaia.household_slug(household_id) do
      slug when is_binary(slug) -> "house/#{slug}:doc/#{copy}"
      _unnamed -> nil
    end
  end

  defp succession_cited(key, copy) do
    case Seshat.queue_workspace(key) do
      %{cite_prefix: prefix} when is_binary(prefix) -> "#{prefix}doc/#{copy}"
      _unnamed -> nil
    end
  end

  # The queue's workspace as the library's calls name it (sunna#135):
  # `:house`, or `{:succession, id}` for a succession workspace's key.
  defp space(key) do
    case Sunna.queue_workspace?(key) do
      true -> {:succession, key}
      false -> :house
    end
  end

  # The house's calls are made as they always were, with no space named.
  defp space_opts(key) do
    case space(key) do
      :house -> []
      space -> [space: space]
    end
  end

  # A promotion made by hand finishes its activity even when the
  # platform's own promotion blocked it in the meantime (sunna#130; Lily,
  # 2026-11-30: she reopened 21.2, the minute's check blocked it again,
  # and her promote made the copy but could not finish): that block is the
  # platform's saying it could not do what she has just done, so it is
  # lifted, saying so, and the finish tried again. Any other block stays.
  @mechanical "the platform could not promote it"

  defp unblocked(household_id, task, act, actor, finish) do
    case finish.() do
      :ok ->
        :ok

      {:error, _refused} = refused ->
        if mechanically_blocked?(household_id, task, act),
          do: reopen_and(household_id, task, act, actor, finish, refused),
          else: refused
    end
  end

  defp reopen_and(household_id, task, act, actor, finish, refused) do
    note = "promoted by hand, so the platform's own attempt no longer holds it"

    case Sunna.queue_reopen(household_id, task, act, note, actor) do
      :ok -> finish.()
      _not_reopened -> refused
    end
  end

  defp mechanically_blocked?(household_id, task, act) do
    with %{layers: layers} <- Sunna.queue_task(household_id, task),
         %{status: "blocked", reason: reason} when is_binary(reason) <-
           Enum.find(List.flatten(layers), &(&1.act_id == act)) do
      String.starts_with?(reason, @mechanical)
    else
      _other -> false
    end
  end

  @doc """
  A `promote-to-house` activity done by the platform with no agent turn
  (sunna#104; the witness, 2026-11-25: "promoting from a resident
  workspace to a house workspace shouldn't need an agent, it could just
  happen"): her own document, named by the activity, promoted as hers at
  the revision it was approved at (its citation's pin, else the latest
  approval of it in an earlier layer, else her latest draft), the house's
  terms the default. The library's own checks run as for her tool, and a
  refusal leaves the activity hers to do in a run.
  """
  def promote_activity(resident_id, household_id, task, act) do
    her = Actor.new(:resident, resident_id)

    with {:ok, a, acts} <- activity(household_id, task, act),
         {:ok, citation} <- document(resident_id, household_id, task, a),
         {:ok, path} <- promotable(a, citation),
         {:ok, %{finished: true}} <-
           promote(her, path, household_id, task, act, %{
             "commit" => approved_at(citation, a, acts),
             "note" => "Promoted by the house queue: #{act}, at the revision its review approved."
           }) do
      :ok
    else
      {:ok, %{refused: refused}} -> {:error, refused}
      {:error, _} = refused -> refused
    end
  end

  @doc """
  The refresh sunna#214 decided (`HouseCopy.decide/5`): her file
  promoted at the draft head, the commit named, through the platform's
  promotion and its checks, as hers; done only when the copy's claimed
  source, read again afterwards, matches that head, the finish pinned at
  it and the later activities repointed onto the copy (sunna#133). A
  promotion that lands on another revision blocks, naming both; one the
  library refuses is `{:error, refused}`, for the caller to block with
  sunna#107's reason. In a succession workspace's queue the copy takes no
  commit (seshat#117): it is done too when the commit its source names
  holds her file exactly as the draft head does.
  """
  @spec refresh_copy(String.t(), String.t(), pos_integer(), String.t(), map()) ::
          :ok | {:block, String.t()} | {:error, term()}
  def refresh_copy(resident_id, household_id, task, act, %{} = r) do
    her = Actor.new(:resident, resident_id)
    space = space(household_id)
    before = copy_commit(household_id, r.copy)
    published? = space == :house and published_head?(resident_id, r.path, r.head)

    attrs = %{
      "commit" => r.head,
      "note" => "Refreshed by the house queue: #{act}, at her draft head.",
      "task" => task
    }

    with :ok <- unmarked(household_id, task),
         {:ok, _p} <- promote_into(space, her, r.path, attrs) do
      claimed = claimed_after(her, household_id, r.copy)
      fresh? = copy_commit(household_id, r.copy) != before

      cond do
        HouseCopy.matches?(claimed, r.head) ->
          finish_refreshed(
            household_id,
            task,
            act,
            claimed,
            r,
            refreshed_note(fresh?, published?),
            her
          )

        space != :house and same_file?(resident_id, r.path, claimed, r.head) ->
          finish_refreshed(
            household_id,
            task,
            act,
            claimed,
            r,
            "refreshed: the copy's source names her repository's head #{claimed}, where her file is exactly her file at the draft head #{short(r.head)}",
            her
          )

        true ->
          {:block,
           "the copy was refreshed but does not hold her draft head: its source now names #{claimed || "no commit"}, and the draft head is #{short(r.head)}; fix it and reopen it"}
      end
    end
  end

  defp refreshed_note(true, false),
    do: "refreshed: the copy now holds her draft head"

  defp refreshed_note(true, true),
    do:
      "refreshed: her draft head was already published, so the promotion took it as published; the copy now holds it"

  defp refreshed_note(false, _published?),
    do: "refreshed: the copy already held that commit; there is no new house commit"

  defp finish_refreshed(household_id, task, act, claimed, r, note, her) do
    finish = fn ->
      Sunna.queue_finish(
        household_id,
        task,
        act,
        %{
          pin: claimed,
          head: head(household_id, task, act),
          promoted: r.copy,
          cited: house_cited(household_id, r.copy),
          note: "#{note} (#{short(r.head)})."
        },
        her
      )
    end

    unblocked(household_id, task, act, her, finish)
  end

  # The house's last commit to the copy, to tell a refresh that wrote
  # nothing new (sunna#214 (ii)).
  defp copy_commit(household_id, copy) do
    log =
      case space(household_id) do
        :house -> SimaQian.repo_log({:household, household_id}, copy, 1)
        {:succession, id} -> SimaQian.workspace_log(id, copy, 1)
      end

    case log do
      {:ok, [%{sha: sha} | _]} -> sha
      _none -> nil
    end
  end

  defp published_head?(resident_id, path, head) do
    case Seshat.published_latest(resident_id, path) do
      sha when is_binary(sha) -> HouseCopy.matches?(sha, head)
      _none -> false
    end
  end

  # The copy's claimed sha, read again after the promotion.
  defp claimed_after(her, household_id, copy) do
    with {:ok, %{content: text}} <- Seshat.household_read(her, copy, space_opts(household_id)),
         source when is_binary(source) <- HouseCopy.front(text)["source"],
         [_cited, sha] <- String.split(source, "@", parts: 2) do
      HouseCopy.normalized(sha)
    else
      _none -> nil
    end
  end

  defp same_file?(_resident_id, _path, nil, _head), do: false

  # Her words the same at both: the platform's front matter (a
  # publication, seshat/library#20) is no part of them.
  defp same_file?(resident_id, path, claimed, head) do
    at_claim = SimaQian.repo_text_at({:resident, resident_id}, claimed, path)
    at_head = SimaQian.repo_text_at({:resident, resident_id}, head, path)

    is_binary(at_claim) and is_binary(at_head) and
      Seshat.platform_matter_strip(at_claim) == Seshat.platform_matter_strip(at_head)
  end

  defp short(sha), do: String.slice(to_string(sha), 0, 12)

  # Every refusal names what failed (sunna#130): the task, the activity,
  # the word and the documents, never the queue's whole rulebook.
  defp activity(household_id, task, act) do
    case Sunna.queue_task(household_id, task) do
      %{layers: layers} ->
        acts = List.flatten(layers)

        case Enum.find(acts, &(&1.act_id == act)) do
          nil ->
            {:error,
             Sunna.Error.new(:sunna_queue_no_such_activity, :sunna_queue_promote_no_activity,
               named: "task ##{task} has no activity #{act}",
               shown: %{task: task, act: act}
             )}

          a ->
            {:ok, a, acts}
        end

      _none ->
        {:error,
         Sunna.Error.new(:sunna_queue_no_such_task, :sunna_queue_promote_no_task,
           named: "there is no task ##{task}",
           shown: %{task: task}
         )}
    end
  end

  # The document the activity shares (sunna#130): its citation; or, for a
  # word that is no citation (a task opened without a template names its
  # document so), the document attached to the task with that word as its
  # role, else the one document of hers attached to it.
  defp document(_resident_id, _h, task, %{act_id: act, artifact: nil}),
    do:
      {:error,
       Sunna.Error.new(:sunna_queue_artifact_required, :sunna_queue_promote_no_artifact,
         named: "#{act} names no document to share",
         shown: %{task: task, act: act}
       )}

  defp document(_resident_id, _h, task, %{act_id: act, artifact: "slot:" <> slot}),
    do:
      {:error,
       Sunna.Error.new(:sunna_queue_slot_open, :sunna_queue_promote_slot_open,
         named: "#{act}'s document is the template's slot #{slot}, still unfilled",
         shown: %{task: task, act: act, slot: slot}
       )}

  defp document(resident_id, household_id, task, %{act_id: act, artifact: artifact}) do
    if citation?(artifact),
      do: {:ok, artifact},
      else: attached(resident_id, household_id, task, act, artifact)
  end

  defp citation?(artifact),
    do: String.contains?(artifact, ":") or String.starts_with?(artifact, "house/")

  defp attached(resident_id, household_id, task, act, word) do
    docs =
      for %{attached: true} = d <- Map.get(Sunna.queue_documents(household_id, [task]), task, []),
          do: d

    hers = Enum.filter(docs, &own?(&1.citation, resident_id))

    case {Enum.filter(docs, &(&1.role == word)), hers} do
      {[%{citation: citation}], _hers} ->
        {:ok, citation}

      {[], [%{citation: citation}]} ->
        {:ok, citation}

      _none_or_many ->
        listed =
          case docs do
            [] -> "none"
            docs -> Enum.map_join(docs, ", ", &"#{&1.citation} (role #{&1.role})")
          end

        {:error,
         Sunna.Error.new(:sunna_queue_promote_unresolved, :sunna_queue_promote_unresolved,
           named:
             "#{act} names its document \"#{word}\", which is no citation, and task ##{task}'s attached documents do not settle it (#{listed}); attach the document with role \"#{word}\" (queue_task_document), or give #{act} its citation",
           shown: %{
             task: task,
             act: act,
             word: word,
             attached: Enum.map(docs, &%{citation: &1.citation, role: &1.role})
           }
         )}
    end
  end

  defp own?(citation, resident_id) do
    case Oneiroi.AgathosDaimon.fetch(resident_id) do
      {:ok, %{slug: slug}} -> String.starts_with?(to_string(citation), slug <> ":")
      _unknown -> false
    end
  end

  defp promotable(%{act_id: act, task: task}, citation) do
    case own_path(citation) do
      {:ok, path} ->
        {:ok, path}

      :error ->
        {:error,
         Sunna.Error.new(:sunna_queue_promote_unresolved, :sunna_queue_promote_not_hers,
           named:
             "#{act}'s document #{citation} is not a document of a resident's own to promote (a house document is in the house already)",
           shown: %{task: task, act: act, citation: citation}
         )}
    end
  end

  # Her own citation's path: `<slug>:<kind>/<ref>[@pin]`, resolved as
  # every citation is (`.md` added where the ref has no extension), never
  # the house's. Read by hand before, `lily:design/x` named no file
  # (14.3, 2026-11-25).
  defp own_path("house/" <> _), do: :error

  defp own_path(citation) do
    with [_slug, cited] when cited != "" <-
           citation |> Ref.unpinned() |> String.split(":", parts: 2),
         [kind, ref] <- cited |> String.trim() |> String.split("/", parts: 2) do
      {:ok, Seshat.citation_path(kind, ref)}
    else
      [_slug, cited] when cited != "" -> {:ok, Seshat.citation_path("root", String.trim(cited))}
      _other -> :error
    end
  end

  # The revision approved: the citation's pin, else the latest approval
  # in an earlier layer of what the activity names (its citation, or the
  # word an earlier review named it by too, sunna#130), else none.
  defp approved_at(citation, a, acts) do
    bare = Ref.unpinned(a.artifact)

    case Ref.pin_of(citation) do
      pin when is_binary(pin) ->
        pin

      nil ->
        acts
        |> Enum.filter(
          &(&1.layer < a.layer and is_binary(&1.approved_pin) and is_binary(&1.artifact) and
              Ref.unpinned(&1.artifact) == bare)
        )
        |> Enum.max_by(& &1.layer, fn -> %{approved_pin: nil} end)
        |> Map.get(:approved_pin)
    end
  end

  defp cited_pin(household_id, task, act) do
    with %{layers: layers} <- Sunna.queue_task(household_id, task),
         %{artifact: artifact} when is_binary(artifact) <-
           Enum.find(List.flatten(layers), &(&1.act_id == act)),
         pin when is_binary(pin) <- Ref.pin_of(artifact) do
      pin
    else
      _none -> nil
    end
  end

  defp head(household_id, task, act) do
    with %{layers: layers} <- Sunna.queue_task(household_id, task),
         %{artifact: artifact} <- Enum.find(List.flatten(layers), &(&1.act_id == act)) do
      QueueHeads.head(household_id, artifact)
    else
      _ -> nil
    end
  end
end
