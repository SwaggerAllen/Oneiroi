defmodule Oneiroi.Sunna.PluginsGateActTest do
  @moduledoc """
  The gate act's leftovers (sunna/queue#29, #31, #36, #40, brain/queue#3):
  the act's line in the task's thread, written once; the template's gate
  sheet and her tool's template side; layers given whole beside a
  template held to each review's artifact too; a folder reviewed, its
  approval lapsing when a file in it changes and its listing on the task
  read; and a manifest's setting named for a guarded thing failing its
  checks.
  """
  # Sync: waits on the thread handler, an eventual one the whole node shares.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Queue.QueueHeads
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.TaskThreadWorker
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Rules.Plugins.Manifest

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    Fixtures.agreed!(lily.id, witness.id)
    scarlett = Fixtures.resident!(witness)
    andrew = Actor.new(:witness, witness.id)
    :ok = Service.open_project(witness.id, %{slug: "q", name: "Q"}, andrew)
    {:ok, key} = Kumbukumbu.main_session(lily.id, witness.id, andrew)

    %{
      h: witness.id,
      andrew: andrew,
      lily_id: lily.id,
      lily_slug: lily.slug,
      lily: Actor.new(:resident, lily.id),
      a_lily: "resident:#{lily.id}",
      a_scarlett: "resident:#{scarlett.id}",
      turn: %{
        resident_id: lily.id,
        session_key: key,
        turn_ref: "t-gates",
        started_at: Clock.now(),
        resident: Actor.new(:resident, lily.id, "fake/model")
      }
    }
  end

  defp day(ctx, artifact \\ "day"),
    do: [
      [%{name: "Pass", type: "draft", assignee: ctx.a_lily, artifact: artifact}],
      [
        %{
          name: "Review",
          type: "review",
          assignee: "witness:#{ctx.andrew.id}",
          artifact: artifact,
          destination: "outside",
          action: "send"
        }
      ],
      [
        %{
          name: "Deliver",
          type: "test-deliver",
          assignee: ctx.a_lily,
          artifact: artifact,
          destination: "outside"
        }
      ]
    ]

  defp task!(ctx, slug, layers) do
    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: slug,
          title: "Day",
          outcome: "sent",
          owner: ctx.a_lily,
          layers: layers
        },
        ctx.lily
      )

    n
  end

  defp tool(ctx, args), do: Tools.execute("queue", Jason.encode!(args), ctx.turn)

  test "sunna/queue#29: the gate act's one line in the task's thread, named, written once on replay",
       ctx do
    {:ok, _} = Seshat.household_propose_contract(ctx.andrew, "We share this house.", "founding")
    :ok = Gaia.name_witness(ctx.h, "Andrew", ctx.andrew)
    {:ok, _} = Seshat.household_name(ctx.andrew, "nest#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(ctx.h)) end)
    n = task!(ctx, "thread", day(ctx, "lily:design/day"))

    :ok =
      Sunna.queue_change_gate(
        ctx.h,
        n,
        %{change: "drop", review: "#{n}.2", note: "trusted days"},
        ctx.andrew
      )

    assert_enqueued(
      [worker: TaskThreadWorker, args: %{"op" => "gate", "task" => n, "change" => "drop"}],
      5_000
    )

    [job] =
      Enum.filter(all_enqueued(worker: TaskThreadWorker), &(&1.args["op"] == "gate"))

    # The words, the actor by the name the house knows.
    assert TaskThreadWorker.gate_words(ctx.h, job.args) =~ "dropped gate #{n}.2: trusted days"
    refute TaskThreadWorker.gate_words(ctx.h, job.args) =~ "witness:"

    # A replayed handler or a retried job writes the line once.
    for _ <- 1..2, do: assert(:ok = perform_job(TaskThreadWorker, job.args))

    {:ok, t} = Seshat.household_read(ctx.andrew, Seshat.task_thread_path(n))
    lines = Enum.filter(t.replies, &(&1.body =~ "dropped gate #{n}.2"))
    assert length(lines) == 1
  end

  test "sunna/queue#29: the template's gate sheet offers what the template's gate act allows",
       ctx do
    :ok = Service.define_template(ctx.h, "day", %{title: "Day", layers: day(ctx)}, ctx.andrew)

    # The witness: the review's drop and add offered, guarding the delivery.
    sheet = Sunna.queue_template_gate_sheet(ctx.h, "day", ctx.andrew)
    assert [%{id: "2.1", guards: ["3.1"], drop: :offered, add: :offered}] = sheet.reviews
    assert sheet.dropped == []

    # A resident: no drop, as the act refuses hers; add offered.
    assert [%{drop: {:refused, words}, add: :offered}] =
             Sunna.queue_template_gate_sheet(ctx.h, "day", ctx.lily).reviews

    assert words =~ "witness's alone"
    assert Sunna.queue_template_gate_sheet(ctx.h, "none", ctx.andrew) == nil

    :ok =
      Sunna.queue_template_gate(
        ctx.h,
        "day",
        %{change: "drop", review: "2.1", note: "trusted days"},
        ctx.andrew
      )

    sheet = Sunna.queue_template_gate_sheet(ctx.h, "day", ctx.andrew)
    assert sheet.reviews == []
    assert [%{id: "drop1", note: "trusted days", add: :offered}] = sheet.dropped

    # The add the Dropped list offers is the act's: it guards the delivery and ends the drop.
    :ok =
      Sunna.queue_template_gate(
        ctx.h,
        "day",
        %{change: "add", guards: "2.1", note: "back"},
        ctx.andrew
      )

    sheet = Sunna.queue_template_gate_sheet(ctx.h, "day", ctx.andrew)
    assert [%{id: "2.1", guards: ["3.1"]}] = sheet.reviews
    assert [%{id: "drop1", add: {:refused, ended}}] = sheet.dropped
    assert ended =~ "ended by"
  end

  test "brain/queue#3: her queue_gate on a template adds; her drop there is refused, naming the witness and a queue question",
       ctx do
    :ok = Service.define_template(ctx.h, "day", %{title: "Day", layers: day(ctx)}, ctx.andrew)

    {text, _} =
      tool(ctx, %{action: "gate", template: "day", change: "drop", review: "2.1", note: "n"})

    assert text =~ "witness's alone"
    assert text =~ "queue question"
    assert [%{id: "2.1"}] = Sunna.queue_template_gate_sheet(ctx.h, "day", ctx.andrew).reviews

    {text, _} =
      tool(ctx, %{
        action: "gate",
        template: "day",
        change: "add",
        position: 1,
        spec: %{name: "First look", assignee: "witness:#{ctx.andrew.id}"},
        note: "a look first"
      })

    assert text =~ "Template day: gate added"
    assert length(Sunna.queue_template_gate_sheet(ctx.h, "day", ctx.andrew).reviews) == 2
  end

  test "brain/queue#3: her task edit leaving out a review is refused, naming the gate act; her drop on a task names the witness",
       ctx do
    n = task!(ctx, "edit", day(ctx, "lily:design/day"))

    {text, _} =
      tool(ctx, %{
        action: "task_edit",
        task: n,
        layers: [[%{id: "#{n}.1"}], [%{id: "#{n}.3"}]],
        note: "tidy"
      })

    assert text =~ ~s|queue (action: "gate")|
    assert length(List.flatten(Reads.task(ctx.h, n).layers)) == 3

    {text, _} =
      tool(ctx, %{action: "gate", task: n, change: "drop", review: "#{n}.2", note: "please"})

    assert text =~ "witness"
    assert text =~ ~s|queue (action: "question")|
  end

  test "sunna/queue#29, #31: layers given whole beside a template keep each review's artifact, as well as its destination and action",
       ctx do
    :ok = Service.define_template(ctx.h, "day", %{title: "Day", layers: day(ctx)}, ctx.andrew)

    open = fn slug, layers ->
      Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: slug,
          title: "Day",
          outcome: "sent",
          owner: ctx.a_lily,
          template: "day",
          slots: %{"day" => "lily:design/day"},
          layers: layers
        },
        ctx.lily
      )
    end

    # The slot filled with what the slots give: the same reviews.
    assert {:ok, _n} = open.("kept", day(ctx, "lily:design/day"))

    # The review's artifact another document's: refused, naming the gate act.
    moved =
      List.update_at(day(ctx, "lily:design/day"), 1, fn [r] ->
        [%{r | artifact: "lily:design/other"}]
      end)

    assert {:error, %{site: :sunna_queue_open_gates, details: [named: named]}} =
             open.("moved", moved)

    assert named =~ "artifact differs"
    assert named =~ ~s|queue (action: "gate")|
  end

  test "sunna/queue#40: a folder reviewed is pinned at its commit, and its approval lapses when a file in it changes",
       ctx do
    folder = "work/test/task-1"

    {:ok, %{commit: c1}} =
      Seshat.work_files(ctx.lily_id, :setup, %{
        files: [{folder <> "/read-p-123.md", "# Read P\n\nOne."}],
        message: "a run"
      })

    citation = "#{ctx.lily_slug}:folder/#{folder}/@#{c1}"
    head = QueueHeads.head(ctx.h, citation)
    assert is_binary(head) and String.starts_with?(c1, head)

    # A write elsewhere in her repository moves nothing.
    {:ok, _} =
      Seshat.work_files(ctx.lily_id, :setup, %{
        files: [{"work/test/state.md", "state"}],
        message: "elsewhere"
      })

    assert QueueHeads.head(ctx.h, citation) == head

    n = task!(ctx, "folder", day(ctx, citation))
    :ok = Service.finish(ctx.h, n, "#{n}.1", %{pin: c1, head: head}, ctx.lily)

    :ok =
      Service.decide(
        ctx.h,
        n,
        "#{n}.2",
        %{outcome: "approved", pin: head, head: head, note: "read"},
        ctx.andrew
      )

    # The review page's read: the folder's listing at its pin.
    page = Sunna.queue_task(ctx.h, n)

    assert %{pin: ^c1, files: [%{path: path, title: "Read P", bytes: bytes}]} =
             page.folders["#{n}.2"]

    assert path == folder <> "/read-p-123.md" and bytes > 0

    # A file in the folder changes after the approval: it lapses at the delivery.
    {:ok, _} =
      Seshat.work_files(ctx.lily_id, :setup, %{
        files: [{folder <> "/read-c-456.md", "# Read C"}],
        message: "later"
      })

    moved = QueueHeads.head(ctx.h, citation)
    refute moved == head

    assert {:error, e} =
             Service.finish(ctx.h, n, "#{n}.3", %{pin: head, head: moved}, ctx.lily)

    assert inspect(e) =~ "moved"

    assert %{status: "pending"} =
             Enum.find(List.flatten(Reads.task(ctx.h, n).layers), &(&1.act_id == "#{n}.2"))
  end

  test "sunna/queue#36: a manifest's setting named for what a ledger or the queue guards, or a holder, fails its checks" do
    base = %Manifest{key: "test.settings", version: 1, plugin: "test", verbs: ["x"]}

    for name <- ~w(approval gate holder Decision) do
      m = %{base | settings: [%{name: name, kind: :string, set_by: [:opener]}]}

      assert [%{check: :setting_guarded, name: ^name, words: words}] =
               Rules.plugins_problems(m, nil)

      assert words =~ "carries no decision, approval, gate or holder"
    end

    ok = %{base | settings: [%{name: "label", kind: :string, set_by: [:opener]}]}
    assert Rules.plugins_problems(ok, nil) == []
  end
end
