defmodule Oneiroi.Seshat.LateCallersTest do
  @moduledoc """
  The library's callers whose command is recorded with its read copy late
  go on as after an on-time dispatch (seshat/library#7,
  seshat/memory_reports#12, seshat/workspace#2, task #256 with #329
  folded): an external source, a research question, the oracle, a digest,
  a book, a memory report, a theme proposal, a kind and a house commit.
  A number the call answers is the one its events recorded, read back
  from the stream (apsu#99), and a row it reads next is waited for.

  The timeout is forced on one command alone, by a handler on Commanded's
  dispatch telemetry, as `Oneiroi.RouterCallersLateTest` does. Commanded
  reads its consistency timeout from the application env at the wait, so
  these tests are not async.
  """
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Awaited
  alias Oneiroi.Brain.Tools
  alias Oneiroi.EpubFixture
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Household.Reacts
  alias Oneiroi.Seshat.Library.Nouns
  alias Oneiroi.Seshat.Library.Router
  alias Oneiroi.SimaQian

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    resident = Fixtures.resident!(witness)
    :ok = Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, andrew)
    {:ok, dir} = SimaQian.repository_dir(resident.id)

    on_exit(fn ->
      Application.delete_env(:commanded, :dispatch_consistency_timeout)
      File.rm_rf!(dir)
      File.rm_rf!(SimaQian.Household.dir(witness.id))
    end)

    {:ok,
     id: resident.id,
     key: key,
     account: witness.id,
     witness: andrew,
     lily: Actor.new(:resident, resident.id, "fake/model")}
  end

  # Commanded's consistency wait forced to nothing for `command` alone,
  # counting its dispatches.
  defp late_for(command) do
    handler = "late-#{inspect(command)}-#{System.unique_integer()}"
    counter = :counters.new(1, [])

    :ok =
      :telemetry.attach_many(
        handler,
        [
          [:commanded, :application, :dispatch, :start],
          [:commanded, :application, :dispatch, :stop]
        ],
        &__MODULE__.forced/4,
        {command, counter}
      )

    on_exit(fn -> :telemetry.detach(handler) end)
    counter
  end

  @doc false
  def forced([_, _, _, phase], _m, %{execution_context: %{command: %struct{}}}, {struct, counter}) do
    case phase do
      :start ->
        :counters.add(counter, 1, 1)
        Application.put_env(:commanded, :dispatch_consistency_timeout, 0)

      :stop ->
        Application.delete_env(:commanded, :dispatch_consistency_timeout)
    end
  end

  def forced(_event, _m, _metadata, _config), do: :ok

  defp dispatched(counter), do: :counters.get(counter, 1)

  defp events(stream) do
    case Oneiroi.EventStore.read_stream_forward(stream, 0, 10_000) do
      {:ok, events} -> Enum.map(events, & &1.data)
      {:error, :stream_not_found} -> []
    end
  end

  defp of(events, struct), do: Enum.filter(events, &match?(%{__struct__: ^struct}, &1))

  @url "https://example.com/notes/late-copy"

  test "an external source commissioned late answers its new number, from its event", ctx do
    late = late_for(Commands.CommissionExternal)

    assert {:ok, 1, :new} = Seshat.commission_external(ctx.id, ctx.key, @url, ctx.lily)
    assert dispatched(late) == 1
    assert [_one] = of(events("library-" <> ctx.id), Seshat.Events.ExternalCommissioned)
  end

  test "a fetched copy recorded late is kept and answered with its path", ctx do
    {:ok, n, :new} = Seshat.commission_external(ctx.id, ctx.key, @url, ctx.lily)
    late = late_for(Commands.RecordExternalFetch)

    assert {:ok, path} =
             Seshat.external_fetched(
               ctx.id,
               n,
               %{text: "# Late\n\nThe copy that landed.", title: "Late copy"},
               Actor.new(:hands, "reader")
             )

    assert dispatched(late) == 1
    assert String.starts_with?(path, "external/")
    assert {:ok, %{content: content}} = Seshat.read(ctx.id, path)
    assert content =~ "The copy that landed."
  end

  test "a research question asked late answers its number", ctx do
    late = late_for(Commands.AskResearch)

    assert {:ok, 1} =
             Seshat.ask_research(ctx.id, ctx.key, "Where do herons nest?", [@url], ctx.lily)

    assert dispatched(late) == 1
  end

  test "the oracle's questions dispatched late answer their numbers, in order", ctx do
    late = late_for(Commands.DispatchOracle)
    questions = [%{question: "First?", sources: []}, %{question: "Second?", sources: []}]

    assert {:ok, [1, 2]} = Seshat.dispatch_oracle(ctx.id, ctx.key, questions, ctx.lily)
    assert dispatched(late) == 1
  end

  test "a digest asked late answers its number, asked", ctx do
    late = late_for(Commands.AskDigest)

    assert {:ok, 1, :asked} = Seshat.ask_digest(ctx.id, ctx.key, ctx.lily)
    assert dispatched(late) == 1
  end

  @chapters [
    {"I. The Gate", ["The heron stood at the weir all morning."]},
    {"II. The Field", ["Marrowfield lay under frost, and nobody crossed it."]}
  ]

  test "a book imported late is written and answered with its row", ctx do
    late = late_for(Commands.ImportBook)

    assert {:ok, %{slug: slug, units: [_, _]}} =
             Seshat.book_import(
               ctx.id,
               EpubFixture.build(@chapters),
               %{"rights" => "public-domain"},
               ctx.witness
             )

    assert dispatched(late) == 1
    assert {:ok, %{content: _}} = Seshat.read(ctx.id, "books/#{slug}/manifest.md")
  end

  test "a chapter marked unread late answers the contents with it unread", ctx do
    {:ok, %{slug: slug, units: [first | _]}} =
      Seshat.book_import(
        ctx.id,
        EpubFixture.build(@chapters),
        %{"rights" => "public-domain"},
        ctx.witness
      )

    {:ok, %{marked: :read}} = Seshat.book_read(ctx.id, slug, first, false, ctx.lily)
    late = late_for(Commands.UnreadBookUnit)

    assert {:ok, %{chapters: chapters}} = Seshat.book_unread(ctx.id, slug, first, ctx.lily)
    assert dispatched(late) == 1
    assert %{state: "unread"} = Enum.find(chapters, &(&1.unit == first))
  end

  # His correction of what is hers (seshat#137), previewed: its attrs
  # with the preview's code.
  defp his_correction(ctx) do
    path = "design/name.md"
    {:ok, _} = Seshat.write(ctx.id, path, "Marta came by.", ctx.lily)
    {:ok, version} = Seshat.memory_subject_version(ctx.id, path)

    attrs = %{
      "kind" => "correction",
      "subject" => path,
      "version" => version,
      "old" => "Marta",
      "new" => "Martha",
      "reason" => "name",
      "account" => "A name I gave her was wrong."
    }

    {:ok, %{filed: false, preview: p}} = Seshat.memory_report(ctx.id, attrs, ctx.witness, nil)
    {path, Map.put(attrs, "confirm", p.confirm)}
  end

  test "consent recorded late waits for its own decision and never dispatches it twice", c do
    args = %{
      "kind" => "not_found",
      "what" => "a missing detail",
      "looked_named" => ["my notes"],
      "reason" => "never_found",
      "account" => "I missed something."
    }

    {:ok, %{preview: p}} = Seshat.memory_report(c.id, args, c.lily, nil)

    {:ok, %{filed: true}} =
      Seshat.memory_report(c.id, Map.put(args, "confirm", p.confirm), c.lily, nil)

    grant = %{"number" => 1, "decision" => "give"}
    {:ok, p} = Seshat.memory_consent(c.id, grant, c.witness, nil)
    late = late_for(Seshat.MemoryReports.Commands.ChangeMemoryConsent)
    confirmed = Map.put(grant, "confirm", p.confirm)
    assert {:ok, %{text: line}} = Seshat.memory_consent(c.id, confirmed, c.witness, nil)
    assert line =~ "consented"
    assert {:ok, _} = Seshat.memory_consent(c.id, confirmed, c.witness, nil)
    assert dispatched(late) == 1
  end

  test "his correction proposed late answers its number", ctx do
    {_path, confirmed} = his_correction(ctx)
    late = late_for(Seshat.MemoryReports.Commands.ProposeMemoryCorrection)

    assert {:ok, %{proposed: 1}} = Seshat.memory_report(ctx.id, confirmed, ctx.witness, nil)
    assert dispatched(late) == 1
  end

  test "her accepting his correction late lands it and answers the filing", ctx do
    {path, confirmed} = his_correction(ctx)
    {:ok, %{proposed: n}} = Seshat.memory_report(ctx.id, confirmed, ctx.witness, nil)
    late = late_for(Seshat.MemoryReports.Commands.AcceptMemoryProposal)

    assert {:ok, %{filed: true, filing: %{number: _}}} =
             Seshat.memory_answer(ctx.id, n, true, nil, ctx.lily)

    assert dispatched(late) == 1
    assert {:ok, %{content: content}} = Seshat.read(ctx.id, path)
    assert content =~ "Martha came by."
  end

  test "a theme proposed late answers its number and what it derives", ctx do
    late = late_for(Commands.ProposeTheme)
    seeds = %{ground: "#0d0d0d", resident: "#7ee7f5", witness: "#d8b4fe"}

    assert {:ok, 1, %{ok: true}} = Seshat.propose_theme(ctx.id, seeds, "mine", ctx.lily)
    assert dispatched(late) == 1
  end

  test "a kind defined late writes its descriptor and answers its name", ctx do
    late = late_for(Commands.DefineKind)

    assert {:ok, "portraits"} =
             Seshat.define_kind(ctx.id, %{"kind" => "portraits"}, nil, ctx.witness)

    assert dispatched(late) == 1
    assert {:ok, files} = SimaQian.repo_snapshot({:resident, ctx.id})
    assert Enum.any?(Map.keys(files), &String.starts_with?(&1, "portraits/"))
  end

  test "a house commit recorded late is recorded, and no job records it again", ctx do
    late = late_for(Commands.RecordHouseCommit)

    assert {:ok, _} =
             Seshat.household_propose_contract(
               ctx.witness,
               "We share this house.",
               "founding",
               []
             )

    assert dispatched(late) >= 1
    refute_enqueued(worker: Oneiroi.Seshat.Workspace.HouseCommitWorker)
  end

  # The two halves of going on (apsu#99), read directly: through the
  # callers above a read copy catches up within milliseconds, so the wait
  # cannot be told from no wait there.
  test "a late command's events are read back by its own id; another's are not", ctx do
    late_for(Commands.AskResearch)

    command = %Commands.AskResearch{
      actor: ctx.lily,
      at: Clock.now(),
      id: ctx.id,
      question: "Read back?",
      urls: [],
      session_key: ctx.key
    }

    assert {:ok, [%Seshat.Events.ResearchAsked{number: 1}]} =
             Router.dispatch_recorded(command)

    assert Awaited.recorded("library-" <> ctx.id, Ecto.UUID.generate()) == :error
    assert Awaited.recorded(nil, Ecto.UUID.generate()) == :error
  end

  test "a row is waited for until it reads, and past the wait is nil" do
    reads = :counters.new(1, [])

    third = fn ->
      :counters.add(reads, 1, 1)
      if :counters.get(reads, 1) >= 3, do: :row
    end

    assert Awaited.readable(third, 1_000) == :row
    assert :counters.get(reads, 1) == 3
    assert Awaited.readable(fn -> nil end, 0) == nil
    assert Awaited.readable(fn -> false end, 150) == nil
  end

  test "a noun history's rows recorded late are recorded, and never logged as unrecorded", ctx do
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.key,
        "start",
        at,
        [%{role: :assistant, content: "At the market with Marta", sent_at: at, actor: ctx.lily}],
        ctx.lily
      )

    late = late_for(Commands.RecordNounHistory)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        attrs = %{
          "op" => "create",
          "source" => "transcript/#{ctx.key}/start",
          "text" => "Marta",
          "kind" => "person"
        }

        assert {:ok, [%{"id" => _} | _]} = Nouns.write(ctx.id, attrs, ctx.lily)
      end)

    assert dispatched(late) == 1
    refute log =~ "were not recorded"
    assert [_one] = of(events("noun-history-" <> ctx.id), Seshat.Events.NounHistoryWritten)
  end

  # A house of two residents, the second's reply on the first's thread:
  # as `Oneiroi.Seshat.HouseReactsTest` builds it.
  defp house! do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", andrew)
    :ok = Gaia.name_witness(witness.id, "Andrew", andrew)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    lily = house_resident!(witness, "Lily")
    Clock.Fake.advance(1)
    scarlett = house_resident!(witness, "Scarlett")
    on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(witness.id)) end)
    thread = in_house(lily, "household_post", %{title: "The garden", content: "What grows."})
    thread = thread |> String.trim_leading("Posted ") |> String.trim_trailing(".")
    in_house(scarlett, "household_reply", %{thread: thread, content: "Moss, mostly."})
    %{household: witness.id, lily: lily, scarlett: scarlett, thread: thread}
  end

  defp house_resident!(witness, name) do
    slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
    actor = Actor.new(:witness, witness.id)
    {:ok, id} = Oneiroi.AgathosDaimon.create(name, slug, witness.id, actor)
    Fixtures.agreed!(id, witness.id)
    {:ok, chat} = Kumbukumbu.main_session(id, witness.id, actor)
    on_exit(fn -> File.rm_rf!(SimaQian.Backup.dir(id)) end)
    %{id: id, slug: slug, actor: Actor.new(:resident, id), chat: chat}
  end

  defp in_house(r, tool, args) do
    Clock.Fake.advance(1)
    {:ok, %{turn: %{}}} = Seshat.household_register(r.actor)

    said =
      Tools.run(tool, Jason.encode!(args), %{
        resident_id: r.id,
        session_key: r.chat,
        turn_ref: "t-#{r.slug}-#{System.unique_integer([:positive])}",
        started_at: Clock.now(),
        resident: r.actor
      })

    {:ok, _} = Seshat.household_turn_end(r.actor, false)
    said
  end

  test "a house react recorded late answers its number and renders its thread's reacts" do
    h = house!()
    late = late_for(Commands.ReactInHouse)

    assert {:ok, %{number: 1, already: false}} =
             Seshat.household_react(h.lily.actor, h.thread, 1, "🌿")

    assert dispatched(late) == 1
    {:ok, files} = SimaQian.Repos.snapshot({:household, h.household})
    assert files |> Map.keys() |> Enum.any?(&String.ends_with?(&1, "/reacts.md"))
  end

  test "the told marker moved late counts as moved" do
    h = house!()
    late = late_for(Commands.TellHouseReacts)

    assert :ok = Reacts.tell(h.household, h.scarlett.id, 1, h.scarlett.chat)
    assert dispatched(late) == 1
  end
end
