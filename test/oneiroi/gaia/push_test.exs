defmodule Oneiroi.Gaia.PushTest do
  @moduledoc """
  gaia#15 (amended by brain#107): the witness's devices are told, content-free, when the resident
  writes in the chat unprompted. A device subscribes by its push service
  endpoint, held to the known services; a push is an empty POST signed
  with the platform's VAPID key; a device the service says is gone is
  unsubscribed.
  """
  use Oneiroi.DataCase, async: false

  alias Commanded.Event.Upcaster
  alias Commanded.Serialization.JsonSerializer
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Gaia.Push
  alias Oneiroi.Gaia.Push.{Fake, WebPush}
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake, as: Model
  alias Oneiroi.Sunna

  @apple "https://web.push.apple.com/QGuQyavXutnMjhCkC"

  setup do
    Fake.clear()
    on_exit(&Fake.clear/0)
    witness = Fixtures.account!()
    actor = Actor.new(:witness, witness.id)
    {:ok, account: witness.id, actor: actor}
  end

  test "a device subscribes once at a known push service, and nowhere else", ctx do
    assert %{enabled: true, public_key: key} = Gaia.push_config()
    assert {:ok, <<4, _::binary-size(64)>>} = Base.url_decode64(key, padding: false)

    assert :ok = Gaia.subscribe_push(ctx.account, @apple, ctx.actor)
    assert :ok = Gaia.subscribe_push(ctx.account, @apple, ctx.actor)
    assert Gaia.push_subscriptions(ctx.account) == [@apple]

    for bad <- [
          "http://web.push.apple.com/x",
          "https://evil.example/x",
          "https://push.apple.com.evil.example/x",
          nil
        ] do
      assert {:error, %{kind: :gaia_push_endpoint_invalid}} =
               Gaia.subscribe_push(ctx.account, bad, ctx.actor)
    end

    assert :ok = Gaia.unsubscribe_push(ctx.account, @apple, ctx.actor)
    assert Gaia.push_subscriptions(ctx.account) == []
  end

  test "a push goes to every device, and a device the service says is gone is unsubscribed",
       ctx do
    fcm = "https://fcm.googleapis.com/fcm/send/abc"
    :ok = Gaia.subscribe_push(ctx.account, @apple, ctx.actor)
    :ok = Gaia.subscribe_push(ctx.account, fcm, ctx.actor)
    Fake.gone(fcm)

    assert [{@apple, :ok}, {^fcm, :gone}] = Gaia.push_now(ctx.account)
    assert Gaia.push_subscriptions(ctx.account) == [@apple]
  end

  test "the VAPID token is ES256 over the push service's origin, verifiable with the public key" do
    private = Push.private_key()

    [header, claims, signature] =
      "https://web.push.apple.com" |> WebPush.jwt(private) |> String.split(".")

    assert %{"alg" => "ES256", "typ" => "JWT"} =
             header |> Base.url_decode64!(padding: false) |> Jason.decode!()

    assert %{"aud" => "https://web.push.apple.com", "sub" => "https://" <> _, "exp" => exp} =
             claims |> Base.url_decode64!(padding: false) |> Jason.decode!()

    assert exp > System.os_time(:second)

    <<r::binary-size(32), s::binary-size(32)>> = Base.url_decode64!(signature, padding: false)

    der =
      :public_key.der_encode(
        :"ECDSA-Sig-Value",
        {:"ECDSA-Sig-Value", :binary.decode_unsigned(r), :binary.decode_unsigned(s)}
      )

    assert :crypto.verify(:ecdsa, :sha256, header <> "." <> claims, der, [
             Push.public_of(private),
             :prime256v1
           ])
  end

  # brain#107 (the witness, 2026-11-19): a push is the resident's own act,
  # never the turn's. Neither his message nor a check-in's reply pushes;
  # notify_witness does.
  test "a check-in's reply pushes nothing; her notify_witness does", ctx do
    resident = Fixtures.resident!(%{id: ctx.account})
    :ok = Gaia.store_key(ctx.account, "sk-or-test", ctx.actor)
    :ok = Gaia.subscribe_push(ctx.account, @apple, ctx.actor)
    Model.reply("Good morning.", for: resident.id)
    on_exit(fn -> Model.clear(for: resident.id) end)

    {:ok, key} = Kumbukumbu.main_session(resident.id, ctx.account, ctx.actor)
    assert {:ok, _} = Oneiroi.Brain.turn(resident.id, key, "hello", ctx.actor)
    {:ok, _} = Sunna.set_checkin(resident.id, nil, "morning", "12:00", ctx.actor)
    assert :ok = Sunna.tick(resident.id)
    Process.sleep(100)
    assert Fake.sent() == []

    Tools.run("notify_witness", "{}", %{
      resident_id: resident.id,
      session_key: key,
      turn_ref: "t",
      resident: Actor.new(:resident, resident.id)
    })

    assert eventually(fn -> Fake.sent() end) == [@apple]
  end

  # gaia#81: each subscription says the origin it was made from, and none
  # is removed because another was made.
  describe "origins" do
    @fcm "https://fcm.googleapis.com/fcm/send/two"

    test "a subscription records the origin its request carried, and is listed with it", ctx do
      assert :ok = Gaia.subscribe_push(ctx.account, @apple, "https://oneiroi.test", ctx.actor)

      assert [%{endpoint: @apple, origin: "https://oneiroi.test", subscribed_at: %DateTime{}}] =
               Gaia.push_devices(ctx.account)
    end

    test "one browser on two origins is two subscriptions, both kept and both told", ctx do
      :ok = Gaia.subscribe_push(ctx.account, @apple, "https://oneiroi.test", ctx.actor)
      :ok = Gaia.subscribe_push(ctx.account, @fcm, "https://oneiroi.ai", ctx.actor)

      # The fake clock gives both one instant; read in a fixed order.
      assert [
               %{endpoint: @apple, origin: "https://oneiroi.test"},
               %{endpoint: @fcm, origin: "https://oneiroi.ai"}
             ] = ctx.account |> Gaia.push_devices() |> Enum.sort_by(& &1.endpoint, :desc)

      assert [{@apple, :ok}, {@fcm, :ok}] =
               ctx.account |> Gaia.push_now() |> Enum.sort_by(&elem(&1, 0), :desc)

      # One turned off leaves the other subscribed and still told.
      :ok = Gaia.unsubscribe_push(ctx.account, @apple, ctx.actor)
      assert [%{endpoint: @fcm, origin: "https://oneiroi.ai"}] = Gaia.push_devices(ctx.account)
      Fake.clear()
      assert [{@fcm, :ok}] = Gaia.push_now(ctx.account)
      assert Fake.sent() == [@fcm]
    end

    test "a subscription made before origins were recorded reads as not recorded", ctx do
      # Version 1 carried no origin; the version 2 that added it reads one as nil.
      assert Events.PushSubscribed.__version__() == 2
      assert Events.PushSubscribed.__added__() == [:origin]

      v1 = %{
        actor: ctx.actor,
        at: Clock.now(),
        id: ctx.account,
        endpoint: @apple
      }

      decoded =
        JsonSerializer.deserialize(Jason.encode!(v1), type: Atom.to_string(Events.PushSubscribed))

      assert %Events.PushSubscribed{origin: nil, endpoint: @apple} = Upcaster.upcast(decoded, %{})

      :ok = Gaia.subscribe_push(ctx.account, @apple, ctx.actor)
      assert [%{endpoint: @apple, origin: nil}] = Gaia.push_devices(ctx.account)
      assert [{@apple, :ok}] = Gaia.push_now(ctx.account)
    end
  end

  defp sub(private) do
    [_header, claims, _sig] =
      "https://web.push.apple.com" |> WebPush.jwt(private) |> String.split(".")

    claims |> Base.url_decode64!(padding: false) |> Jason.decode!() |> Map.fetch!("sub")
  end

  # gaia#80: the contact is the operator's setting, and the primary's URL
  # (apsu#72) while it is unset; the key, and so every subscription, stays.
  describe "the VAPID subject" do
    test "unset, it is the primary's URL, and follows the primary", ctx do
      :ok = Gaia.subscribe_push(ctx.account, @apple, "https://oneiroi.test", ctx.actor)
      private = Push.private_key()
      key = Push.public_key()

      assert Oneiroi.Config.fetch!(:gaia, :vapid_subject) == nil
      assert sub(private) == Oneiroi.Apsu.primary_origin()
      assert sub(private) == "https://oneiroi.test"

      configure(%{{:apsu, :primary_url} => "https://oneiroi.ai", {:gaia, :vapid_subject} => ""})
      assert sub(private) == "https://oneiroi.ai"

      assert Push.public_key() == key

      assert [%{endpoint: @apple, origin: "https://oneiroi.test"}] =
               Gaia.push_devices(ctx.account)
    end

    test "set, it is the setting, the key and the subscriptions untouched", ctx do
      :ok = Gaia.subscribe_push(ctx.account, @apple, "https://oneiroi.test", ctx.actor)
      key = Push.public_key()

      configure(%{{:gaia, :vapid_subject} => "https://contact.oneiroi.test"})
      assert sub(Push.private_key()) == "https://contact.oneiroi.test"

      assert Push.public_key() == key

      assert [%{endpoint: @apple, origin: "https://oneiroi.test"}] =
               Gaia.push_devices(ctx.account)

      assert [{@apple, :ok}] = Gaia.push_now(ctx.account)
    end
  end
end
