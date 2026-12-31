defmodule Oneiroi.RouterCallersLateTest do
  @moduledoc """
  The callers of a dispatch that go on, rather than fail, when their
  command is recorded and its read copy is late (task #256, conventions
  §8): the callers that went around the sited dispatch, the wake log, the
  secrets shown once, a redemption, a login, a settled capture failure,
  and a turn's surface and capture.

  The timeout is forced on one command alone, by a handler on Commanded's
  dispatch telemetry, so the rest dispatches as it would. Commanded reads
  its consistency timeout from the application env at the wait, so these
  tests are not async.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config.Secret
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Boots
  alias Oneiroi.Gaia.Door
  alias Oneiroi.Gaia.Feedbacks
  alias Oneiroi.Gaia.Throttle
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna

  setup do
    Process.put(Door, "platform-late-#{System.unique_integer([:positive])}")
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    on_exit(fn -> Application.delete_env(:commanded, :dispatch_consistency_timeout) end)
    {:ok, witness: witness, id: resident.id, actor: Actor.new(:witness, witness.id)}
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

  defp events(stream) do
    case Oneiroi.EventStore.read_stream_forward(stream, 0, 10_000) do
      {:ok, events} -> Enum.map(events, & &1.data)
      {:error, :stream_not_found} -> []
    end
  end

  defp of(events, struct), do: Enum.filter(events, &match?(%{__struct__: ^struct}, &1))

  # What the read copy holds once it has caught up: asked again until it
  # answers, for at most three seconds.
  defp caught_up(fun, tries \\ 60) do
    case fun.() do
      falsy when falsy in [nil, false, :error] and tries > 0 ->
        Process.sleep(50)
        caught_up(fun, tries - 1)

      other ->
        other
    end
  end

  defp late?(%{kind: kind}), do: kind |> Atom.to_string() |> String.ends_with?("_recorded_late")

  # Test 15: each caller that went around the sited dispatch, recorded once
  # and never reported as failed.
  test "a seed planted with its read copy late is recorded once, and said as recorded", ctx do
    late_for(Oneiroi.Ethos.Commands.PlantSeed)
    me = Actor.new(:resident, ctx.id)

    assert {:error, e} = Oneiroi.Ethos.plant_seed(ctx.id, "becoming", me)
    assert late?(e) and e.cause == :consistency_timeout
    assert [_one] = of(events("ethos-" <> ctx.id), Oneiroi.Ethos.Events.SeedPlanted)
  end

  test "a platform report filed late says it was filed and its number isn't known yet", ctx do
    stream = "feedback-" <> Feedbacks.stream()
    before = length(events(stream))
    late_for(Oneiroi.Gaia.Commands.FileFeedback)

    assert {:error, %Gaia.Error{kind: :gaia_report_recorded_late} = e} =
             Gaia.file_feedback(%{kind: "bug", body: "the bell rang twice"}, ctx.actor)

    assert e.meaning =~ "filed"
    assert length(events(stream)) == before + 1
  end

  test "a household setting changed late is recorded once, and said as recorded", ctx do
    household = Gaia.household_id(ctx.witness.id)
    late_for(Oneiroi.Gaia.Commands.SetHouseholdPush)

    assert {:error, %Gaia.Error{kind: :gaia_recorded_late}} =
             Gaia.set_household_push(household, "round_end", false, ctx.actor)

    assert [_one] = of(events("household-" <> household), Oneiroi.Gaia.Events.HouseholdPushSet)
  end

  test "a budget set late is recorded once, and said as recorded", ctx do
    late_for(Oneiroi.Nisaba.Commands.SetBudget)

    assert {:error, %Oneiroi.Nisaba.Error{kind: :nisaba_recorded_late}} =
             Oneiroi.Nisaba.set_budget(ctx.id, :chat, 1_000, :month, ctx.actor)

    assert [_one] = of(events("ledger-" <> ctx.id), Oneiroi.Nisaba.Events.BudgetSet)
  end

  test "a boot recorded late is recorded once, and not reported as failed" do
    late_for(Oneiroi.Gaia.Commands.RecordBoot)

    log =
      ExUnit.CaptureLog.capture_log(fn -> assert :ok = Boots.record("abc1234") end)

    refute log =~ "boot"

    assert [_one] =
             of(
               events("platform-" <> Door.stream()),
               Oneiroi.Gaia.Events.BootRecorded
             )
  end

  # Test 16.
  test "a wake manifested late goes on under its id: one wake on the log, and no retry", ctx do
    counter = late_for(Oneiroi.Sunna.Commands.ManifestWake)

    assert {:ok, wake_id} = Sunna.manifest_wake(ctx.id, "letter", [%{kind: "letter"}])
    assert :counters.get(counter, 1) == 1

    assert [%{wake_id: ^wake_id}] =
             of(events("schedule-" <> ctx.id), Oneiroi.Sunna.Events.WakeManifested)
  end

  # Test 20: the secrets shown once are handed over, and work once the read
  # copy has caught up.
  test "a second factor enrolled late returns its secret, which works once the copy catches up",
       ctx do
    late_for(Oneiroi.Gaia.Commands.EnrollSecondFactor)

    assert {:ok, %{secret: secret, note: note}} =
             Gaia.enroll_second_factor(ctx.witness.id, ctx.actor)

    assert note =~ "recorded"

    # Waited on the read copy itself, then one login: a login retried
    # while the copy is behind is throttled, each failure longer.
    assert %{second_factor: factor} =
             caught_up(fn ->
               case Oneiroi.Scope.platform(fn ->
                      Oneiroi.Gaia.Store.account_by_email(ctx.witness.email)
                    end) do
                 %{second_factor: f} = account when not is_nil(f) -> account
                 _not_yet -> nil
               end
             end)

    assert factor

    # The code for the platform's clock, which the login checks it against.
    code =
      NimbleTOTP.verification_code(Base.decode32!(secret, padding: false),
        time: DateTime.to_unix(Clock.now())
      )

    assert {:ok, _raw, _p} = Gaia.login(ctx.witness.email, Fixtures.password(), Secret.wrap(code))
  end

  test "a token issued late is returned, and works once the copy catches up", ctx do
    late_for(Oneiroi.Gaia.Commands.IssueToken)

    assert {:ok, raw, _hash, :not_ready_yet} =
             Gaia.issue_token(ctx.witness.id, "script", ctx.actor)

    assert {:ok, _principal} = caught_up(fn -> Gaia.authenticate_token(raw) end)
  end

  test "an adapter registered late returns its token, which works once the copy catches up",
       ctx do
    late_for(Oneiroi.AgathosDaimon.Commands.RegisterAdapter)

    assert {:ok, raw, :not_ready_yet} =
             AgathosDaimon.register_adapter(ctx.id, "laptop-late", "brain", ctx.actor)

    assert {:ok, %{adapter: "laptop-late"}} =
             caught_up(fn -> AgathosDaimon.authenticate_adapter(raw) end)
  end

  test "an invite issued late returns its code, which checks once the copy catches up", ctx do
    late_for(Oneiroi.Gaia.Commands.IssueInvite)

    assert {:ok, %{code: code, note: note}} = Gaia.issue_invite(%{}, "for a friend", ctx.actor)
    assert note =~ "recorded"
    assert {:ok, %{plan: "monthly"}} = caught_up(fn -> ok_or_nil(Gaia.check_invite(code)) end)
  end

  test "an invite redeemed late goes on and grants its terms", ctx do
    {:ok, %{id: id, code: code}} = Gaia.issue_invite(%{}, "for a friend", ctx.actor)
    guest = Fixtures.account!()
    late_for(Oneiroi.Gaia.Commands.RedeemInvite)

    assert {:ok, %{price_nanos: 0}} =
             Gaia.redeem_invite(code, Gaia.household_id(guest.id), Actor.new(:witness, guest.id))

    assert %{terms: %{source: "invite:" <> ^id}} = Gaia.household(guest.id)
  end

  test "an invite whose terms are granted late is redeemed, and the terms are there once the copy catches up",
       ctx do
    {:ok, %{id: id, code: code}} = Gaia.issue_invite(%{}, "for a friend", ctx.actor)
    guest = Fixtures.account!()
    late_for(Oneiroi.Gaia.Commands.GrantHouseholdTerms)

    assert {:ok, %{price_nanos: 0}} =
             Gaia.redeem_invite(code, Gaia.household_id(guest.id), Actor.new(:witness, guest.id))

    assert %{terms: %{source: "invite:" <> ^id}} =
             caught_up(fn ->
               case Gaia.household(guest.id) do
                 %{terms: %{source: "invite:" <> _}} = h -> h
                 _not_yet -> nil
               end
             end)
  end

  test "a login whose session is recorded late says to log in again; the next works, and neither counts",
       ctx do
    email = ctx.witness.email
    late_for(Oneiroi.Gaia.Commands.OpenSession)

    assert {:error, %Gaia.Error{kind: :gaia_session_not_ready} = e} =
             Gaia.login(email, Fixtures.password(), nil)

    assert e.remedy =~ "log in again"

    :telemetry.list_handlers([:commanded, :application, :dispatch, :start])
    |> Enum.each(&:telemetry.detach(&1.id))

    assert Throttle.failed(email, 200) == 200
    assert {:ok, _raw, _p} = Gaia.login(email, Fixtures.password(), nil)
  end

  # Test 21.
  test "a capture failure settled late is settled; a refusal still refuses; a settled one says how",
       ctx do
    {:ok, key} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.actor)
    brain = Actor.new(:resident, ctx.id, "fake/model")
    :ok = Kumbukumbu.fail_capture(ctx.id, key, "t-late", "transport", brain)
    late_for(Oneiroi.Kumbukumbu.Conversation.Commands.ResolveCaptureFailure)

    assert :ok =
             Kumbukumbu.resolve_failure(ctx.id, key, "t-late", "marked_lost", "gone", ctx.actor)

    assert [_one] =
             of(
               events("conversation-#{ctx.id}-#{key}"),
               Oneiroi.Kumbukumbu.Events.CaptureFailureResolved
             )

    assert {:error, %{kind: :kumbukumbu_no_such_failure}} =
             Kumbukumbu.resolve_failure(ctx.id, key, "t-none", "marked_lost", "gone", ctx.actor)

    assert {:error, %{kind: :kumbukumbu_failure_settled}} =
             caught_up(fn ->
               case Kumbukumbu.resolve_failure(
                      ctx.id,
                      key,
                      "t-late",
                      "marked_lost",
                      "again",
                      ctx.actor
                    ) do
                 {:error, %{kind: :kumbukumbu_failure_settled}} = settled -> settled
                 _not_yet -> nil
               end
             end)
  end

  # Production 12-29/12-30: a turn's surface opened late crashed the turn
  # (a match on the row not folded yet), and a capture late failed the
  # round's turn.
  test "a turn's surface opened late goes on with what was recorded", ctx do
    {:ok, key} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.actor)
    late_for(Oneiroi.Kumbukumbu.Conversation.Commands.OpenTurnSurface)
    brain = Actor.new(:resident, ctx.id, "fake/model")

    assert {:ok, %{kind: "chat", additions: [], opened_at: %DateTime{}}} =
             Kumbukumbu.open_turn_surface(ctx.id, key, "t-surface", "chat", [], brain)
  end

  test "a turn captured late is captured", ctx do
    {:ok, key} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.actor)
    late_for(Oneiroi.Kumbukumbu.Conversation.Commands.CaptureTurn)
    brain = Actor.new(:resident, ctx.id, "fake/model")
    at = Clock.now()

    messages = [
      %{role: :user, content: "Shall we bake?", sent_at: at, actor: ctx.actor},
      %{role: :assistant, content: "Rye first.", sent_at: DateTime.add(at, 2), actor: brain}
    ]

    refute match?({:error, _}, Kumbukumbu.capture(ctx.id, key, "t-cap", at, messages, brain))

    assert [_one] =
             of(
               events("conversation-#{ctx.id}-#{key}"),
               Oneiroi.Kumbukumbu.Events.TurnCaptured
             )
  end

  defp ok_or_nil({:ok, _} = ok), do: ok
  defp ok_or_nil(_other), do: nil
end
