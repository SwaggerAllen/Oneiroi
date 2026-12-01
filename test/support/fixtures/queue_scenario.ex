defmodule Oneiroi.Fixtures.QueueScenario do
  @moduledoc """
  The house queue driven through every command it has (sunna#124): the
  walk that recorded `test/fixtures/sima_qian/queue/events.jsonl` on the
  one-stream queue, run again here so a refactor's log can be held to
  it. Templates redefined, a project closed; task a through a return, a
  lapse, a promotion, a hand-off, a slot and its merge, its completion
  releasing b.1 while c.1 waits on b; d blocked on a task already
  complete and so released at once, then failed, reopened, assigned,
  edited, finished, reopened when complete and finished again; e
  released by f's drop, g by k's archive; an import; a merge at another
  head; batches, the backlog arranged, the queue paused and resumed.

  `run/0` answers the household and the ids the recording wrote as
  placeholders (`$household`, `$lily`, `$scarlett`).
  """

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna.Queues

  @doc "Drives the walk in a new household; `%{h, ids}`, `ids` as `[{id, placeholder}]`."
  def run do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    scarlett = Fixtures.resident!(witness)
    h = witness.id

    {:ok, _code} =
      Oneiroi.Kumbukumbu.open_adapter(
        lily.id,
        "laptop",
        [witness.id],
        Actor.new(:resident, lily.id),
        runtime: "claude-code",
        label: "Oneiroi"
      )

    walk(%{
      h: h,
      andrew: Actor.new(:witness, witness.id),
      l: Actor.new(:resident, lily.id),
      s: Actor.new(:resident, scarlett.id),
      a_lily: "resident:#{lily.id}",
      a_scarlett: "resident:#{scarlett.id}",
      a_andrew: "witness:#{witness.id}",
      watch: Actor.new(:job, "brain_merge_watch")
    })

    %{h: h, ids: [{h, "$household"}, {lily.id, "$lily"}, {scarlett.id, "$scarlett"}]}
  end

  defp walk(%{h: h, andrew: andrew, l: l, s: s, watch: watch} = x) do
    templates(x)
    :ok = Queues.open_project(h, %{slug: "queue", name: "The house queue"}, l)
    :ok = Queues.open_project(h, %{slug: "side", name: "A side project"}, andrew)
    :ok = Queues.close_project(h, "side", "not now", andrew)

    {:ok, a} = open(x, "a", %{})
    {:ok, b} = two(x, "b")
    {:ok, c} = two(x, "c")
    :ok = Queues.block(h, b, "#{b}.1", "needs a first", a, l)
    :ok = Queues.block(h, c, "#{c}.1", "needs b first", b, l)
    task_a(x, a)

    {:ok, d} = two(x, "d")
    task_d(x, a, d)

    {:ok, e} = two(x, "e")
    {:ok, f} = two(x, "f")
    :ok = Queues.block(h, e, "#{e}.1", "needs f", f, l)
    :ok = Queues.drop(h, f, "not needed", l)

    {:ok, g} = two(x, "g")
    {:ok, k} = two(x, "k")
    :ok = Queues.block(h, g, "#{g}.1", "needs k", k, l)
    :ok = Queues.block(h, g, "#{g}.2", "needs a word", nil, l)
    :ok = Queues.archive(h, k, "made by mistake", l)
    :ok = Queues.archive(h, f, "a mistake as well", andrew)

    {:ok, m} = open(x, "moved", %{start_layer: 2, links: ["lily:design/x"]})
    :ok = Queues.take(h, m, "#{m}.2", andrew)

    {:ok, p} = open(x, "p", %{})
    :ok = Queues.finish(h, p, "#{p}.1", %{}, l)

    :ok =
      Queues.decide(
        h,
        p,
        "#{p}.2",
        %{outcome: "approved", pin: "a1", withhold: true, note: "private"},
        andrew
      )

    :ok = Queues.decide(h, p, "#{p}.4", %{outcome: "approved", pin: "a1", note: "fine"}, s)
    :ok = Queues.hand_off(h, p, "#{p}.5", "letter", l)
    :ok = Queues.finish(h, p, "#{p}.5", %{result: "github:pr/9"}, l)
    :ok = Queues.fill_slot(h, p, "pr", "github:pr/9", l)
    :ok = Queues.decide(h, p, "#{p}.6", %{outcome: "approved", pin: "c3", note: "merge"}, andrew)
    :ok = Queues.settle_merge(h, p, "#{p}.6", "ffff999", watch)

    {:ok, b1} = Queues.make_batch(h, "First", andrew)
    {:ok, _b2} = Queues.make_batch(h, nil, andrew)

    :ok =
      Queues.arrange(
        h,
        [
          %{"batch" => b1, "tasks" => [c, e], "open" => true},
          %{"task" => g, "open" => false},
          %{"task" => m, "open" => true}
        ],
        andrew
      )

    :ok = Queues.pause(h, "a quiet week", andrew)
    :ok = Queues.resume(h, "back to it", andrew)
  end

  defp templates(%{h: h, andrew: andrew, a_lily: a_lily} = x) do
    :ok = Queues.define_template(h, "doc-to-pr", %{from: "doc-to-pr"}, andrew)

    for look <- [x.a_andrew, x.a_scarlett] do
      title = if look == x.a_andrew, do: "Two steps", else: "Two steps, again"

      :ok =
        Queues.define_template(
          h,
          "two-step",
          %{
            title: title,
            layers: [
              [%{name: "Draft", type: "draft", assignee: a_lily}],
              [%{name: "Look", type: "review", assignee: look}]
            ]
          },
          andrew
        )
    end
  end

  defp open(%{h: h, l: l}, slug, extra) do
    Queues.open_task(
      h,
      Map.merge(
        %{
          project: "queue",
          slug: slug,
          title: "Task #{slug}",
          outcome: "#{slug} done",
          template: "doc-to-pr",
          slots: %{"design" => "lily:design/#{slug}"}
        },
        extra
      ),
      l
    )
  end

  defp two(%{h: h, l: l}, slug) do
    Queues.open_task(
      h,
      %{project: "queue", slug: slug, title: "Two #{slug}", outcome: "ok", template: "two-step"},
      l
    )
  end

  defp task_a(%{h: h, andrew: andrew, l: l, s: s, watch: watch}, a) do
    :ok = Queues.take(h, a, "#{a}.1", l)
    :ok = Queues.finish(h, a, "#{a}.1", %{note: "drafted"}, l)
    :ok = Queues.decide(h, a, "#{a}.2", %{outcome: "changes", note: "tighten §3"}, andrew)
    :ok = Queues.finish(h, a, "#{a}.1", %{note: "tightened"}, l)

    :ok =
      Queues.decide(
        h,
        a,
        "#{a}.2",
        %{outcome: "approved", pin: "aaa1111", head: "aaa1111", note: "promote it"},
        andrew
      )

    {:error, _lapsed} =
      Queues.finish(h, a, "#{a}.3", %{pin: "aaa1111", head: "ddd4444", promoted: "shared/x"}, l)

    :ok =
      Queues.decide(
        h,
        a,
        "#{a}.2",
        %{outcome: "approved", pin: "ddd4444", head: "ddd4444", note: "again"},
        andrew
      )

    :ok =
      Queues.finish(
        h,
        a,
        "#{a}.3",
        %{pin: "ddd4444", head: "ddd4444", promoted: "shared/lily/design/a.md"},
        l
      )

    :ok = Queues.attach_document(h, a, "lily:design/notes", nil, l)
    :ok = Queues.attach_document(h, a, "lily:design/extra", "context", andrew)
    :ok = Queues.detach_document(h, a, "lily:design/extra", andrew)
    :ok = Queues.decide(h, a, "#{a}.4", %{outcome: "approved", pin: "a1", note: "fine"}, s)
    :ok = Queues.hand_off(h, a, "#{a}.5", "letter #12", l)
    :ok = Queues.take(h, a, "#{a}.5", l)
    :ok = Queues.finish(h, a, "#{a}.5", %{result: "github:pr/120"}, l)
    :ok = Queues.fill_slot(h, a, "pr", "github:pr/120", l)

    :ok =
      Queues.decide(h, a, "#{a}.6", %{outcome: "approved", pin: "b2", note: "merge it"}, andrew)

    :ok = Queues.settle_merge(h, a, "#{a}.6", "b2", watch)
  end

  defp task_d(%{h: h, andrew: andrew, l: l} = x, a, d) do
    :ok = Queues.block(h, d, "#{d}.1", "after a", a, l)
    :ok = Queues.take(h, d, "#{d}.1", l)
    :ok = Queues.fail(h, d, "#{d}.1", "the build broke", l)
    :ok = Queues.reopen(h, d, "#{d}.1", "fixed", l)
    :ok = Queues.assign(h, d, "#{d}.2", x.a_andrew, "yours", l)

    :ok =
      Queues.edit_layers(
        h,
        d,
        [
          [%{id: "#{d}.1"}],
          [%{name: "Notes", type: "notes", assignee: x.a_scarlett}],
          [%{id: "#{d}.2"}]
        ],
        "a step for notes",
        l
      )

    :ok = Queues.finish(h, d, "#{d}.1", %{}, l)
    :ok = Queues.skip(h, d, "#{d}.3", "no notes needed", l)
    :ok = Queues.decide(h, d, "#{d}.2", %{outcome: "approved", note: "good"}, andrew)
    :ok = Queues.reopen(h, d, "#{d}.2", "one more look", andrew)
    :ok = Queues.decide(h, d, "#{d}.2", %{outcome: "approved", note: "good now"}, andrew)
  end
end
