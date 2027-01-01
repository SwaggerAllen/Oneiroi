defmodule Oneiroi.Sunna.PromoteCopyTest do
  @moduledoc """
  sunna#214: a promote on her own house copy skips only when the copy
  holds her draft's head; otherwise it refreshes the copy at that head,
  and whatever it cannot prove blocks. One test for each of its 27
  examples, named by the example's number, each run through the door
  the example names: the platform's mechanical step (`Loop.check/1`)
  unless it says her line's (`Loop.start_for_task/3`). The holder is
  Wren and the house her own unless the example says otherwise.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Queue.HouseCopy
  alias Oneiroi.Brain.Queue.HouseQueue
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Work.Loop

  @path "design/plan.md"

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "founding", [
        %{"setting" => "conversation", "value" => "round_robin"}
      ])

    slug = "wren-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Wren", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    {:ok, dir} = SimaQian.repository_dir(id)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(id))
      File.rm_rf!(dir)
    end)

    wren = Actor.new(:resident, id)
    h = Gaia.household_of(andrew)
    house = "rook-#{System.unique_integer([:positive])}"
    {:ok, _} = Seshat.household_name(andrew, house)
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, wren)

    {:ok, andrew: andrew, wren: wren, id: id, slug: slug, h: h, house: house}
  end

  # ---- her repository and the house's copy ----

  # A revision of her file: its full sha.
  defp write!(ctx, words, path \\ @path, title \\ "The plan") do
    {:ok, _} = Seshat.write(ctx.id, path, "---\ntitle: #{title}\n---\n\n#{words}\n", ctx.wren)
    {:ok, [%{sha: short} | _]} = SimaQian.repo_log({:resident, ctx.id}, path, 1)
    {:ok, full} = SimaQian.repo_resolve({:resident, ctx.id}, short)
    full
  end

  # Her file promoted by her own hand at a commit: the copy's source names it.
  defp promote!(ctx, sha, path \\ @path),
    do: {:ok, _} = Seshat.household_promote(ctx.wren, path, %{"commit" => sha})

  defp copy(ctx, path \\ @path), do: "shared/#{ctx.slug}/#{path}"
  defp cite(ctx, path \\ @path), do: "house/#{ctx.house}:doc/#{copy(ctx, path)}"

  # The copy's front matter rewritten in the house's repository.
  defp rewrite!(ctx, fun, copy \\ nil) do
    copy = copy || copy(ctx)
    {:ok, text, blob} = Repos.read({:household, ctx.h}, copy)

    {:ok, _} =
      Repos.write({:household, ctx.h}, [{:put, copy, fun.(text), blob}], "Edit", Repos.platform())
  end

  defp source!(ctx, source),
    do: rewrite!(ctx, &Regex.replace(~r/^source:.*$/m, &1, "source: #{source}"))

  defp claimed(ctx) do
    {:ok, %{content: text}} = Seshat.household_read(ctx.andrew, copy(ctx))
    HouseCopy.front(text)["source"]
  end

  defp sha_of(source), do: source |> String.split("@") |> List.last()

  # ---- the queue ----

  defp task!(ctx, layers) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "Share the plan",
          outcome: "the plan in the house",
          layers: layers
        },
        ctx.wren
      )

    n
  end

  defp her(ctx), do: "resident:#{ctx.id}"

  defp draft(ctx, artifact),
    do: %{name: "Draft", type: "draft", assignee: her(ctx), artifact: artifact}

  defp promote(ctx, artifact),
    do: %{name: "Promote", type: "promote-to-house", assignee: her(ctx), artifact: artifact}

  defp review(ctx, artifact),
    do: %{
      name: "Review",
      type: "review",
      assignee: "witness:#{ctx.andrew.id}",
      artifact: artifact
    }

  # A promote alone, on the copy.
  defp alone!(ctx, artifact \\ nil), do: task!(ctx, [[promote(ctx, artifact || cite(ctx))]])

  defp finish!(ctx, n, act, pin),
    do: :ok = Sunna.queue_finish(ctx.h, n, act, %{pin: pin, note: "drafted"}, ctx.wren)

  defp act(ctx, n, id),
    do: Enum.find(List.flatten(Sunna.queue_task(ctx.h, n).layers), &(&1.act_id == id))

  defp mechanical(ctx), do: Loop.check(ctx.id)

  defp blocked_on(ctx, n, act) do
    assert %{status: "blocked", reason: reason} = act(ctx, n, act)
    reason
  end

  defp work_sessions(ctx),
    do: Enum.filter(Kumbukumbu.sessions({:resident, ctx.id}), &(&1.kind == "work"))

  defp short(sha), do: String.slice(sha, 0, 12)

  # ---- the examples ----

  test "example 1: a copy at an older revision, a draft finished at a newer: promoted at the newer, done, the later reviews repointed (the #69 case)",
       ctx do
    older = write!(ctx, "Revision two.")
    promote!(ctx, older)
    {:ok, [%{sha: house_commit} | _]} = SimaQian.repo_log({:household, ctx.h}, copy(ctx), 1)
    newer = write!(ctx, "Revision four.")

    n =
      task!(ctx, [
        [draft(ctx, cite(ctx))],
        [promote(ctx, cite(ctx))],
        [review(ctx, "#{cite(ctx)}@#{house_commit}")]
      ])

    finish!(ctx, n, "#{n}.1", short(newer))
    _ = mechanical(ctx)

    assert %{status: "done", pin: pin} = act(ctx, n, "#{n}.2")
    assert String.starts_with?(newer, pin)
    assert sha_of(claimed(ctx)) == short(newer)

    {:ok, %{content: words}} = Seshat.household_read(ctx.andrew, copy(ctx))
    assert words =~ "Revision four."

    # The review after it now reads the copy the house holds (sunna#133).
    copy_cite = cite(ctx)
    assert %{artifact: ^copy_cite} = act(ctx, n, "#{n}.3")
  end

  # sunna/queue#61 example 10 (sunna/queue#56): the mechanical promote
  # reads the task's waits again before any copy: a wait set since holds
  # it, no house commit made; her promote by hand stays hers.
  test "61 example 10: a promote ready when the wait landed makes no copy; her hand promote still works",
       ctx do
    older = write!(ctx, "Revision two.")
    promote!(ctx, older)
    {:ok, [%{sha: house_commit} | _]} = SimaQian.repo_log({:household, ctx.h}, copy(ctx), 1)
    newer = write!(ctx, "Revision four.")

    n =
      task!(ctx, [
        [draft(ctx, cite(ctx))],
        [promote(ctx, cite(ctx))],
        [review(ctx, "#{cite(ctx)}@#{house_commit}")]
      ])

    b = task!(ctx, [[%{name: "D", type: "draft", assignee: "witness:#{ctx.andrew.id}"}]])
    finish!(ctx, n, "#{n}.1", short(newer))
    :ok = Sunna.queue_task_wait(ctx.h, n, b, "needs it", ctx.andrew)
    _ = mechanical(ctx)

    assert %{status: "pending", view: "ready"} = act(ctx, n, "#{n}.2")
    assert sha_of(claimed(ctx)) == short(older)

    assert {:ok, [%{sha: ^house_commit} | _]} =
             SimaQian.repo_log({:household, ctx.h}, copy(ctx), 1)

    # By her own hand: promoted, and the step is hers to finish.
    promote!(ctx, newer)
    assert sha_of(claimed(ctx)) == short(newer)
  end

  test "example 2: a source at the head's 7-character prefix, the head written in 12: skipped, the note naming both",
       ctx do
    head = write!(ctx, "The words.")
    promote!(ctx, head)
    source!(ctx, "#{ctx.slug}:#{@path}@#{String.slice(head, 0, 7)}")
    n = task!(ctx, [[draft(ctx, cite(ctx))], [promote(ctx, cite(ctx))]])
    finish!(ctx, n, "#{n}.1", short(head))

    _ = mechanical(ctx)

    assert %{status: "skipped", note: note} = act(ctx, n, "#{n}.2")
    assert note =~ "@#{String.slice(head, 0, 7)}"
    assert note =~ short(head)
    assert note =~ "nothing new to share"
  end

  test "example 3: a house thread's document: skipped with sunna#95's note", ctx do
    {:ok, %{path: path}} =
      Seshat.household_post(ctx.andrew, %{"title" => "House notes", "content" => "Ours."})

    n = alone!(ctx, "house/#{ctx.house}:doc/#{path}")
    _ = mechanical(ctx)

    assert %{status: "skipped", note: "the document is already in the house; nothing to share"} =
             act(ctx, n, "#{n}.1")
  end

  test "example 4: a copy under another resident's slug than the holder's: blocked on identity, nothing promoted",
       ctx do
    head = write!(ctx, "The words.")
    other = "shared/finch/#{@path}"

    {:ok, _} =
      Repos.write(
        {:household, ctx.h},
        [
          {:put, other,
           "---\nmode: mirror\nsource: finch:#{@path}@#{short(head)}\ntitle: Theirs\n---\n\nTheirs.\n",
           nil}
        ],
        "Theirs",
        Repos.platform()
      )

    n = alone!(ctx, "house/#{ctx.house}:doc/#{other}")
    _ = mechanical(ctx)

    reason = blocked_on(ctx, n, "#{n}.1")
    assert reason =~ "identity check (b)"
    assert reason =~ "finch"
    assert {:error, _} = Seshat.household_read(ctx.andrew, copy(ctx))
  end

  test "example 5: a copy of one path whose source names another path of hers: blocked on identity",
       ctx do
    head = write!(ctx, "The words.")
    promote!(ctx, head)
    source!(ctx, "#{ctx.slug}:design/other.md@#{short(head)}")
    n = alone!(ctx)
    _ = mechanical(ctx)

    reason = blocked_on(ctx, n, "#{n}.1")
    assert reason =~ "identity check (d)"
    assert reason =~ "design/other.md"
  end

  test "example 6: a copy whose source names another resident's slug: blocked on identity", ctx do
    head = write!(ctx, "The words.")
    promote!(ctx, head)
    source!(ctx, "finch:#{@path}@#{short(head)}")
    n = alone!(ctx)
    _ = mechanical(ctx)

    reason = blocked_on(ctx, n, "#{n}.1")
    assert reason =~ "identity check (d)"
    assert reason =~ "finch:#{@path}"
  end

  test "example 7: a copy cited in another house: blocked on identity", ctx do
    head = write!(ctx, "The words.")
    promote!(ctx, head)
    n = alone!(ctx, "house/elsewhere:doc/#{copy(ctx)}")
    _ = mechanical(ctx)

    reason = blocked_on(ctx, n, "#{n}.1")
    assert reason =~ "identity check (a)"
    assert reason =~ "elsewhere"
  end

  test "example 8: a mirror copy with no source line: blocked on identity (d)", ctx do
    head = write!(ctx, "The words.")
    promote!(ctx, head)
    rewrite!(ctx, &Regex.replace(~r/^source:.*\n/m, &1, ""))
    n = alone!(ctx)
    _ = mechanical(ctx)

    reason = blocked_on(ctx, n, "#{n}.1")
    assert reason =~ "identity check (d)"
    assert reason =~ "no source line"
  end

  test "example 9: a copy that is no mirror: blocked on identity", ctx do
    head = write!(ctx, "The words.")
    promote!(ctx, head)
    rewrite!(ctx, &Regex.replace(~r/^mode:.*$/m, &1, "mode: owner"))
    n = alone!(ctx)
    _ = mechanical(ctx)

    reason = blocked_on(ctx, n, "#{n}.1")
    assert reason =~ "identity check (c)"
    assert reason =~ "no mirror"
  end

  test "example 10: a copy carrying unpromoted_at: blocked; her hand promote still works", ctx do
    head = write!(ctx, "The words.")
    promote!(ctx, head)
    n = alone!(ctx)
    {:ok, _} = Seshat.household_unpromote(ctx.wren, @path)
    _ = mechanical(ctx)

    reason = blocked_on(ctx, n, "#{n}.1")
    assert reason =~ "identity check (c)"
    assert reason =~ "unpromoted"
    assert reason =~ "the holder's choice"

    assert {:ok, _} = Seshat.household_promote(ctx.wren, @path, %{})

    {:ok, %{content: text}} = Seshat.household_read(ctx.andrew, copy(ctx))
    refute HouseCopy.front(text)["unpromoted_at"]
  end

  test "example 11: identity (a) to (d) holding but her file gone from her repository: blocked on identity (e)",
       ctx do
    head = write!(ctx, "The words.")
    promote!(ctx, head)
    n = alone!(ctx)

    {:ok, _} =
      Repos.write({:resident, ctx.id}, [{:delete, @path, :any}], "Gone", Repos.platform())

    _ = mechanical(ctx)

    reason = blocked_on(ctx, n, "#{n}.1")
    assert reason =~ "identity check (e)"
    assert reason =~ "#{ctx.slug}:#{@path}"
  end

  test "example 12: a copy that cannot be read: blocked on identity (c)", ctx do
    head = write!(ctx, "The words.")
    promote!(ctx, head)
    n = alone!(ctx)

    {:ok, _} =
      Repos.write({:household, ctx.h}, [{:delete, copy(ctx), :any}], "Gone", Repos.platform())

    _ = mechanical(ctx)

    reason = blocked_on(ctx, n, "#{n}.1")
    assert reason =~ "identity check (c)"
    assert reason =~ "cannot be read"
  end

  test "example 13: a claimed source naming a relative ref: identity holds, promoted at the draft head, done",
       ctx do
    head = write!(ctx, "The words.")
    promote!(ctx, head)
    source!(ctx, "#{ctx.slug}:#{@path}@HEAD~1")
    n = alone!(ctx)
    _ = mechanical(ctx)

    assert %{status: "done"} = act(ctx, n, "#{n}.1")
    assert sha_of(claimed(ctx)) == short(head)
  end

  test "example 14: a claimed sha of two characters: unproven, promoted", ctx do
    head = write!(ctx, "The words.")
    promote!(ctx, head)
    source!(ctx, "#{ctx.slug}:#{@path}@#{String.slice(head, 0, 2)}")
    n = alone!(ctx)
    _ = mechanical(ctx)

    assert %{status: "done"} = act(ctx, n, "#{n}.1")
    assert sha_of(claimed(ctx)) == short(head)
  end

  test "example 15: no draft finished with a pin, her last commit newer than the copy's source: promoted at that commit",
       ctx do
    older = write!(ctx, "Older words.")
    promote!(ctx, older)
    newer = write!(ctx, "Newer words.")
    n = alone!(ctx)
    _ = mechanical(ctx)

    assert %{status: "done"} = act(ctx, n, "#{n}.1")
    assert sha_of(claimed(ctx)) == short(newer)
  end

  # Her file exists by identity (e), so a repository always has a commit
  # to it: the lookup itself is held to its third case.
  test "example 16: no pin and no commit to her file: blocked, no draft head", _ctx do
    assert {:block, note} = HouseCopy.head_of(nil, nil, "wren:#{@path}")
    assert note =~ "no draft head"
    assert note =~ "no draft finished with a pin"
    assert note =~ "has no commit"
    assert {:ok, "abc1234"} = HouseCopy.head_of("abc1234", "def5678", "wren:#{@path}")
    assert {:ok, "def5678"} = HouseCopy.head_of(nil, "def5678", "wren:#{@path}")
  end

  test "example 17: a finish pin of 5 characters, or of 7 that resolves to two commits: blocked, the draft head ambiguous, nothing promoted",
       ctx do
    older = write!(ctx, "Older words.")
    promote!(ctx, older)
    _newer = write!(ctx, "Newer words.")

    n = task!(ctx, [[draft(ctx, cite(ctx))], [promote(ctx, cite(ctx))]])
    finish!(ctx, n, "#{n}.1", String.slice(older, 0, 5))
    _ = mechanical(ctx)

    reason = blocked_on(ctx, n, "#{n}.2")
    assert reason =~ "ambiguous"
    assert sha_of(claimed(ctx)) == short(older)

    # Seven characters that name two commits: no repository here can be
    # made to hold two, so her repository's answer is stood in for.
    m = task!(ctx, [[draft(ctx, cite(ctx))], [promote(ctx, cite(ctx))]])
    finish!(ctx, m, "#{m}.1", String.slice(older, 0, 7))

    ambiguous = fn _sha -> {:error, %{kind: :sima_qian_repos_ambiguous}} end

    assert {:block, note} =
             HouseCopy.decide(ctx.id, ctx.h, m, "#{m}.2", resolve: ambiguous)

    assert note =~ "ambiguous"
    assert note =~ "more than one commit"
  end

  test "example 18: a first-layer draft at one commit and a third-layer redraft at a later one, the copy at the first: the head is the later, promoted",
       ctx do
    first = write!(ctx, "First draft.")
    promote!(ctx, first)
    later = write!(ctx, "Redraft.")
    _aside = write!(ctx, "An aside.", "design/aside.md")

    n =
      task!(ctx, [
        [draft(ctx, cite(ctx))],
        [draft(ctx, "#{ctx.slug}:design/aside.md")],
        [draft(ctx, cite(ctx))],
        [promote(ctx, cite(ctx))]
      ])

    finish!(ctx, n, "#{n}.1", short(first))
    :ok = Sunna.queue_finish(ctx.h, n, "#{n}.2", %{note: "aside"}, ctx.wren)
    finish!(ctx, n, "#{n}.3", short(later))
    _ = mechanical(ctx)

    assert %{status: "done"} = act(ctx, n, "#{n}.4")
    assert sha_of(claimed(ctx)) == short(later)
  end

  test "example 19: the task's only earlier draft finished on another document: not counted, the head her file's last commit",
       ctx do
    older = write!(ctx, "Older words.")
    promote!(ctx, older)
    last = write!(ctx, "Her last words.")
    other = write!(ctx, "Another document.", "design/other.md")

    n = task!(ctx, [[draft(ctx, "#{ctx.slug}:design/other.md")], [promote(ctx, cite(ctx))]])
    finish!(ctx, n, "#{n}.1", short(other))
    _ = mechanical(ctx)

    assert %{status: "done"} = act(ctx, n, "#{n}.2")
    assert sha_of(claimed(ctx)) == short(last)
  end

  test "example 20: stale by sha, the commit already published, the claimed source then matching: done, the note saying so",
       ctx do
    older = write!(ctx, "Older words.")
    promote!(ctx, older)
    newer = write!(ctx, "Newer words.")
    {:ok, _} = Seshat.publish(ctx.id, @path, newer, "published by hand", ctx.wren)
    n = alone!(ctx)
    _ = mechanical(ctx)

    assert %{status: "done", note: note} = act(ctx, n, "#{n}.1")
    assert note =~ "refreshed"
    assert note =~ "already published"
    assert sha_of(claimed(ctx)) == short(newer)
  end

  test "example 21: already published, her latest published commit another than the head: blocked naming both, never done",
       ctx do
    first = write!(ctx, "First words.")
    promote!(ctx, first)
    head = write!(ctx, "The draft's words.")
    latest = write!(ctx, "Words published after.")
    {:ok, _} = Seshat.publish(ctx.id, @path, latest, "published by hand", ctx.wren)

    n = task!(ctx, [[draft(ctx, cite(ctx))], [promote(ctx, cite(ctx))]])
    finish!(ctx, n, "#{n}.1", short(head))
    _ = mechanical(ctx)

    reason = blocked_on(ctx, n, "#{n}.2")
    assert reason =~ short(latest)
    assert reason =~ short(head)
    assert reason =~ "does not hold her draft head"
  end

  test "example 22: the promotion refused: blocked with the library's refusal named; a later hand promote unblocks and finishes it",
       ctx do
    first = write!(ctx, "First words.")
    promote!(ctx, first)
    # A commit of her repository that never changed her file: no draft of it.
    elsewhere = write!(ctx, "Elsewhere.", "design/elsewhere.md")

    n = task!(ctx, [[draft(ctx, cite(ctx))], [promote(ctx, cite(ctx))]])
    finish!(ctx, n, "#{n}.1", short(elsewhere))
    _ = mechanical(ctx)

    reason = blocked_on(ctx, n, "#{n}.2")
    assert reason =~ "the platform could not promote it"

    assert {:ok, %{finished: true}} =
             HouseQueue.promote(ctx.wren, @path, ctx.h, n, "#{n}.2", %{})

    assert %{status: "done"} = act(ctx, n, "#{n}.2")
  end

  test "example 23: example 1 at her line's door: the same outcome, no pass as already in the house",
       ctx do
    older = write!(ctx, "Revision two.")
    promote!(ctx, older)
    newer = write!(ctx, "Revision four.")
    n = task!(ctx, [[draft(ctx, cite(ctx))], [promote(ctx, cite(ctx))]])
    finish!(ctx, n, "#{n}.1", short(newer))

    assert {:passed, act} = Loop.start_for_task(ctx.id, ctx.h, n)
    assert act == "#{n}.2"
    assert %{status: "done", note: note} = act(ctx, n, "#{n}.2")
    refute note =~ "already in the house"
    assert sha_of(claimed(ctx)) == short(newer)
    assert work_sessions(ctx) == []
  end

  test "example 24: example 4 at her line's door: blocked on identity, no run started on a skip",
       ctx do
    head = write!(ctx, "The words.")
    other = "shared/finch/#{@path}"

    {:ok, _} =
      Repos.write(
        {:household, ctx.h},
        [
          {:put, other,
           "---\nmode: mirror\nsource: finch:#{@path}@#{short(head)}\ntitle: Theirs\n---\n\nTheirs.\n",
           nil}
        ],
        "Theirs",
        Repos.platform()
      )

    n = alone!(ctx, "house/#{ctx.house}:doc/#{other}")

    assert {:passed, _act} = Loop.start_for_task(ctx.id, ctx.h, n)
    assert blocked_on(ctx, n, "#{n}.1") =~ "identity check (b)"
    assert work_sessions(ctx) == []
  end

  test "example 25: the same words at a new commit: promoted, the claimed source naming the new commit",
       ctx do
    first = write!(ctx, "The same words.")
    promote!(ctx, first)
    again = write!(ctx, "The same words.", @path, "The plan, again")
    refute again == first
    n = alone!(ctx)
    _ = mechanical(ctx)

    assert %{status: "done"} = act(ctx, n, "#{n}.1")
    assert sha_of(claimed(ctx)) == short(again)
  end

  test "example 26: a step skipped under the prefix-only pass: stays skipped; reopening it runs this rule",
       ctx do
    older = write!(ctx, "Older words.")
    promote!(ctx, older)
    newer = write!(ctx, "Newer words.")
    n = alone!(ctx)
    passed = "the document is already in the house; nothing to share"
    :ok = Sunna.queue_skip(ctx.h, n, "#{n}.1", passed, ctx.wren)

    _ = mechanical(ctx)
    assert %{status: "skipped", note: ^passed} = act(ctx, n, "#{n}.1")
    assert sha_of(claimed(ctx)) == short(older)

    :ok = Sunna.queue_reopen(ctx.h, n, "#{n}.1", "the copy is stale", ctx.wren)
    _ = mechanical(ctx)

    assert %{status: "done"} = act(ctx, n, "#{n}.1")
    assert sha_of(claimed(ctx)) == short(newer)
  end

  test "example 27: a claimed sha written with spaces and capitals around a 7-character prefix of the head: normalized, matched, skipped",
       ctx do
    head = write!(ctx, "The words.")
    promote!(ctx, head)
    source!(ctx, ~s("#{ctx.slug}:#{@path}@  #{String.upcase(String.slice(head, 0, 7))}  "))
    n = alone!(ctx)
    _ = mechanical(ctx)

    assert %{status: "skipped", note: note} = act(ctx, n, "#{n}.1")
    assert note =~ String.slice(head, 0, 7)
  end
end
