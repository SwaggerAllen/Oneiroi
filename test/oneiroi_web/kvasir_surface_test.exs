defmodule OneiroiWeb.KvasirSurfaceTest do
  @moduledoc """
  The investigator's surface (kvasir#37): submission, batch, status,
  release and the mailbox's read over HTTP, with the registered key's
  signature the only authentication. Each refusal is named: the shape,
  the key, the clock, a nonce sent twice, a submission or buffer that is
  not this credential's, consent pending or refused. And the tool's
  bytes (`sdk/investigator/`) are the platform's: the committed fixture
  the SDK's own test signs is verified here by `Kvasir.Canonical` and the
  registry.
  """
  use OneiroiWeb.ConnCase, async: true

  import Oneiroi.KvasirFixture

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kvasir.Calls
  alias Oneiroi.Kvasir.Canonical
  alias Oneiroi.Kvasir.Credentials
  alias Oneiroi.Kvasir.Custody
  alias Oneiroi.Kvasir.Door
  alias Oneiroi.Kvasir.Grants

  @fixtures Path.expand("../../sdk/test/fixtures/investigator", __DIR__)

  defmodule Capture do
    def deliver(_resident, _text), do: :ok
  end

  setup do
    %{
      inv: investigator!(),
      resident: Ecto.UUID.generate(),
      session: "main-#{System.unique_integer([:positive])}"
    }
  end

  defp call(inv, action, resident, fields, over \\ %{}) do
    call =
      Map.merge(
        %{
          "action" => action,
          "resident" => resident,
          "at" => DateTime.to_unix(Clock.now()),
          "nonce" => Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false)
        },
        Map.merge(fields, over)
      )

    {:ok, bytes} = Calls.signed_bytes(call)

    %{
      "credential" => inv.id,
      "signature" =>
        Base.url_encode64(:crypto.sign(:eddsa, :none, bytes, [inv.private, :ed25519]),
          padding: false
        ),
      "call" => call
    }
  end

  defp post_json(path, body),
    do:
      build_conn()
      |> put_req_header("content-type", "application/json")
      |> post(path, Jason.encode!(body))

  defp kind(conn, status), do: json_response(conn, status)["error"]["kind"]

  defp status_of(c, ref, inv \\ nil),
    do:
      post_json(
        "/v1/kvasir/submissions/status",
        call(inv || c.inv, "status", c.resident, %{"submission" => ref})
      )

  defp release(c, buffer, inv \\ nil),
    do:
      post_json(
        "/v1/kvasir/buffers/#{buffer}/release",
        call(inv || c.inv, "release", c.resident, %{"buffer" => buffer})
      )

  defp consent(c, buffer, yes) do
    [ask] = Door.asks(c.resident, buffer)
    {:ok, fields, _view} = Door.reconstruct(c.resident, ask.submission_id)

    Grants.answer(c.resident, %{
      party: "resident:#{c.resident}",
      session: c.session,
      buffer_id: buffer,
      consent: yes,
      fields: fields
    })
  end

  describe "submission" do
    test "held, with its buffer id; the same submission again, the same answer", c do
      signed = signed(c.inv, request(c.resident, c.session))
      ref = signed["request"]["submission"]

      assert %{"submission" => ^ref, "state" => "held", "buffer_id" => buffer} =
               json_response(post_json("/v1/kvasir/submissions", signed), 200)

      assert %{"buffer_id" => ^buffer} =
               json_response(post_json("/v1/kvasir/submissions", signed), 200)
    end

    test "a validation refusal by its rule, the field named; a bad signature or key before anything",
         c do
      bad = request(c.resident, c.session, %{"table" => "kumbukumbu_message"})
      conn = post_json("/v1/kvasir/submissions", signed(c.inv, bad))

      assert %{"kind" => "kvasir_field_unknown", "field" => "table"} =
               json_response(conn, 422)["error"]

      signed = signed(c.inv, request(c.resident, c.session))
      forged = put_in(signed, ["request", "limit"], 11)
      assert kind(post_json("/v1/kvasir/submissions", forged), 401) == "kvasir_signature_invalid"

      unknown = Map.put(signed, "credential", "key-nobody")

      assert kind(post_json("/v1/kvasir/submissions", unknown), 401) ==
               "kvasir_credential_unknown"

      assert kind(post_json("/v1/kvasir/submissions", %{}), 400) == "kvasir_submission_malformed"
    end

    test "a batch answers each request alone, in order", c do
      ok = signed(c.inv, request(c.resident, c.session))
      refused = signed(c.inv, request(c.resident, c.session, %{"limit" => 999}))

      assert %{"results" => [%{"ok" => %{"state" => "held"}}, %{"error" => error}]} =
               json_response(
                 post_json("/v1/kvasir/submissions/batch", %{"submissions" => [ok, refused]}),
                 200
               )

      assert error["kind"] == "kvasir_limit_invalid"

      assert kind(post_json("/v1/kvasir/submissions/batch", %{"submissions" => []}), 400) ==
               "kvasir_submission_malformed"
    end
  end

  describe "a signed call" do
    test "is refused stale outside the skew, replayed under a nonce seen, malformed by shape",
         c do
      {:ok, st} = Custody.submit(signed(c.inv, request(c.resident, c.session)))
      body = call(c.inv, "status", c.resident, %{"submission" => st.submission})

      assert json_response(post_json("/v1/kvasir/submissions/status", body), 200)

      assert kind(post_json("/v1/kvasir/submissions/status", body), 409) ==
               "kvasir_nonce_replayed"

      stale =
        call(c.inv, "status", c.resident, %{"submission" => st.submission}, %{
          "at" => DateTime.to_unix(Clock.now()) - 3_600
        })

      assert kind(post_json("/v1/kvasir/submissions/status", stale), 401) == "kvasir_call_stale"

      # Signed as a release, sent as a status: the action is the call's own.
      wrong = call(c.inv, "release", c.resident, %{"buffer" => st.buffer})

      assert kind(post_json("/v1/kvasir/submissions/status", wrong), 400) ==
               "kvasir_call_malformed"

      # The same call signed without the prefix verifies as nothing.
      plain = call(c.inv, "status", c.resident, %{"submission" => st.submission})
      {:ok, bytes} = Canonical.encode(plain["call"])
      sig = :crypto.sign(:eddsa, :none, bytes, [c.inv.private, :ed25519])
      plain = Map.put(plain, "signature", Base.url_encode64(sig, padding: false))

      assert kind(post_json("/v1/kvasir/submissions/status", plain), 401) ==
               "kvasir_signature_invalid"
    end

    test "KVASIR_CALL_SKEW_SECONDS bounds the clock", c do
      configure(%{{:kvasir, :call_skew} => 7_200})

      body =
        call(c.inv, "status", c.resident, %{"submission" => "none"}, %{
          "at" => DateTime.to_unix(Clock.now()) - 3_600
        })

      assert kind(post_json("/v1/kvasir/submissions/status", body), 404) ==
               "kvasir_submission_unknown"
    end
  end

  describe "status, release and read" do
    setup c do
      messages!(c.resident, c.session, 3)

      {:ok, st} =
        Custody.submit(signed(c.inv, request(c.resident, c.session, %{"form" => "span"})),
          letters: Capture
        )

      %{ref: st.submission, buffer: st.buffer}
    end

    test "pending, then granted, released into the mailbox and read; released after", c do
      assert %{"state" => "held", "consent" => "pending", "released" => false, "buffer_id" => b} =
               json_response(status_of(c, c.ref), 200)

      assert b == c.buffer
      assert kind(release(c, c.buffer), 409) == "kvasir_consent_pending"

      assert {:ok, _} = consent(c, c.buffer, true)
      assert %{"consent" => "granted"} = json_response(status_of(c, c.ref), 200)

      assert %{"mailbox" => mb} = json_response(release(c, c.buffer), 200)

      read =
        c.inv
        |> call("mailbox.read", c.resident, %{"mailbox" => mb})
        |> Map.put(
          "mailbox_signature",
          Base.url_encode64(
            :crypto.sign(:eddsa, :none, "kvasir-mailbox:" <> mb, [c.inv.private, :ed25519]),
            padding: false
          )
        )

      assert %{"mailbox" => ^mb, "content" => content} =
               json_response(post_json("/v1/kvasir/mailbox/read", read), 200)

      # Span is pointers: each message's id and time, nothing else (kvasir#36).
      assert %{"status" => "ok", "form" => "span", "span" => [_, _, _] = span} = content
      assert Enum.all?(span, &(Map.keys(&1) |> Enum.sort() == ["at", "id"]))

      assert %{"released" => true} = json_response(status_of(c, c.ref), 200)
      assert kind(release(c, c.buffer), 404) == "kvasir_no_grant"

      # The mailbox's own signature is still its check.
      unsigned = call(c.inv, "mailbox.read", c.resident, %{"mailbox" => mb})
      assert kind(post_json("/v1/kvasir/mailbox/read", unsigned), 400) == "kvasir_call_malformed"
    end

    test "refused: the buffer destroyed, the release refused by name", c do
      assert {:ok, _} = consent(c, c.buffer, false)
      assert %{"consent" => "refused"} = json_response(status_of(c, c.ref), 200)
      assert kind(release(c, c.buffer), 410) == "kvasir_consent_refused"
    end

    test "another credential's submission and buffer answer as ones that do not exist", c do
      other = investigator!()
      assert kind(status_of(c, c.ref, other), 404) == "kvasir_submission_unknown"
      assert kind(release(c, c.buffer, other), 404) == "kvasir_buffer_unknown"

      # The path's buffer is the signed one.
      body = call(c.inv, "release", c.resident, %{"buffer" => c.buffer})

      assert kind(post_json("/v1/kvasir/buffers/OTHER/release", body), 400) ==
               "kvasir_call_malformed"
    end
  end

  describe "the tool's bytes are the platform's (sdk/investigator)" do
    setup do
      key = @fixtures |> Path.join("key.json") |> File.read!() |> Jason.decode!()
      id = "fixture-#{System.unique_integer([:positive])}"
      :ok = Credentials.register(id, "fixture investigator", Base.decode64!(key["public_key"]))
      %{id: id}
    end

    defp fixture(name), do: File.read!(Path.join(@fixtures, name))

    test "the request: the same canonical bytes, its signature verified, through the route", c do
      request = "request.json" |> fixture() |> Jason.decode!()
      sig = fixture("request.sig")

      assert {:ok, bytes} = Canonical.encode(request)
      assert bytes == fixture("request.canonical")

      assert :ok =
               Credentials.verify(c.id, bytes, Base.url_decode64!(sig, padding: false))

      # Through the route the signature verifies, then validation reads
      # the request: its expiry is fixed in the past, so the refusal is
      # validation's, which runs only after the signature passed.
      conn =
        post_json("/v1/kvasir/submissions", %{
          "request" => request,
          "credential" => c.id,
          "signature" => sig
        })

      assert kind(conn, 422) == "kvasir_expiry_invalid"
    end

    test "a call: the same prefixed bytes, its signature verified", c do
      call = "call.json" |> fixture() |> Jason.decode!()
      assert {:ok, bytes} = Calls.signed_bytes(call)
      assert bytes == "kvasir-call:" <> fixture("call.canonical")

      assert :ok =
               Credentials.verify(
                 c.id,
                 bytes,
                 Base.url_decode64!(fixture("call.sig"), padding: false)
               )
    end
  end
end
