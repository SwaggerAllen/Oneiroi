defmodule Oneiroi.SDK.InvestigatorTest do
  @moduledoc """
  Kvasir's investigator tool (kvasir#37): its canonical bytes are the
  committed fixture's, which the platform's own test holds its
  `Kvasir.Canonical` and signature check to
  (`test/oneiroi_web/kvasir_surface_test.exs`); the key is made at 0600; and
  the local MCP server, driven against a fake platform, signs what it
  sends so the signature verifies, answers the platform's body as it
  came, and never carries the private key.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.SDK.Investigator
  alias Oneiroi.SDK.Investigator.Canonical
  alias Oneiroi.SDK.Investigator.MCP

  @fixtures Path.expand("../../fixtures/investigator", __DIR__)

  defp fixture(name), do: File.read!(Path.join(@fixtures, name))

  defp fixture_key do
    k = "key.json" |> fixture() |> JSON.decode!()

    %{
      public: Base.decode64!(k["public_key"]),
      private: Base.decode64!(k["private_key"]),
      private_b64: k["private_key"]
    }
  end

  defp verifies?(bytes, sig, public),
    do:
      :crypto.verify(:eddsa, :none, bytes, Base.url_decode64!(sig, padding: false), [
        public,
        :ed25519
      ])

  setup do
    root = Path.join(System.tmp_dir!(), "investigator-test-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(root) end)
    %{dir: Path.join(root, "default")}
  end

  describe "the canonical bytes" do
    test "are the committed fixture's, and so is the signature (Ed25519 is deterministic)" do
      k = fixture_key()
      request = "request.json" |> fixture() |> JSON.decode!()

      assert {:ok, bytes} = Canonical.encode(request)
      assert bytes == fixture("request.canonical")
      assert Investigator.sign(bytes, k.private) == fixture("request.sig")

      call = "call.json" |> fixture() |> JSON.decode!()
      assert {:ok, cb} = Canonical.encode(call)
      assert cb == fixture("call.canonical")
      assert Investigator.sign("kvasir-call:" <> cb, k.private) == fixture("call.sig")
    end

    test "refuse what has no canonical form, naming where" do
      assert {:error, "$.limit"} = Canonical.encode(%{"limit" => 1.5})
      # "é" decomposed: not NFC.
      assert {:error, "$.a[1]"} = Canonical.encode(%{"a" => ["x", "é"]})

      assert {:ok, ~s({"a":null,"b":[true,false,-3]})} =
               Canonical.encode(%{"b" => [true, false, -3], "a" => nil})
    end
  end

  test "keygen writes the key at 0600, prints the public key, and keeps an existing key", c do
    assert {:ok, public} = Investigator.keygen(c.dir)
    assert {:ok, <<_::binary-size(32)>>} = Base.decode64(public)
    assert %File.Stat{mode: mode} = File.stat!(Path.join(c.dir, "key.json"))
    assert Bitwise.band(mode, 0o777) == 0o600
    assert {:error, _} = Investigator.keygen(c.dir)
    assert {:ok, ^public} = Investigator.public_key(c.dir)
  end

  describe "the MCP server against a fake platform" do
    setup c do
      k = fixture_key()
      File.mkdir_p!(c.dir)
      File.write!(Path.join(c.dir, "key.json"), fixture("key.json"))
      port = fake_platform(self())

      :ok =
        Investigator.save(c.dir, %{
          "url" => "http://127.0.0.1:#{port}",
          "credential" => "key-test"
        })

      %{key: k}
    end

    test "lists its four tools after initialize", c do
      assert %{"result" => %{"serverInfo" => %{"name" => "kvasir-investigator"}}} =
               MCP.handle_line(
                 ~s({"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}),
                 c.dir
               )

      assert nil ==
               MCP.handle_line(~s({"jsonrpc":"2.0","method":"notifications/initialized"}), c.dir)

      assert %{"result" => %{"tools" => tools}} =
               MCP.handle_line(~s({"jsonrpc":"2.0","id":2,"method":"tools/list"}), c.dir)

      assert Enum.map(tools, & &1["name"]) ==
               ~w(kvasir_submit kvasir_status kvasir_release kvasir_read)
    end

    test "kvasir_submit signs the request so the signature verifies over its canonical bytes, and answers the platform's body",
         c do
      request = "request.json" |> fixture() |> JSON.decode!() |> Map.delete("submission")

      msg =
        JSON.encode!(%{
          "jsonrpc" => "2.0",
          "id" => 3,
          "method" => "tools/call",
          "params" => %{"name" => "kvasir_submit", "arguments" => %{"request" => request}}
        })

      reply = MCP.handle_line(msg, c.dir)

      assert_receive {:fake, "/v1/kvasir/submissions", body}
      sent = JSON.decode!(body)
      assert sent["credential"] == "key-test"
      assert "s-" <> _ = sent["request"]["submission"]
      assert {:ok, bytes} = Canonical.encode(sent["request"])
      assert verifies?(bytes, sent["signature"], c.key.public)

      assert %{"result" => %{"isError" => false, "structuredContent" => answer}} = reply
      assert answer["http_status"] == 200
      assert answer["body"]["state"] == "held"
      refute JSON.encode!(reply) =~ c.key.private_b64
      refute body =~ c.key.private_b64

      # The next calls take the submission id alone: the resident and the
      # buffer are recalled, the call signed under its prefix with a nonce.
      ref = sent["request"]["submission"]

      MCP.handle(
        %{
          "jsonrpc" => "2.0",
          "id" => 4,
          "method" => "tools/call",
          "params" => %{"name" => "kvasir_status", "arguments" => %{"submission" => ref}}
        },
        c.dir
      )

      assert_receive {:fake, "/v1/kvasir/submissions/status", status_body}
      call = JSON.decode!(status_body)
      assert call["call"]["resident"] == request["scope"]["resident"]
      assert {:ok, cb} = Canonical.encode(call["call"])
      assert verifies?("kvasir-call:" <> cb, call["signature"], c.key.public)
    end

    test "several requests go as one batch, each signed alone", c do
      r = "request.json" |> fixture() |> JSON.decode!()
      two = [Map.put(r, "submission", "a-1"), Map.put(r, "submission", "a-2")]

      MCP.handle(
        %{
          "id" => 5,
          "method" => "tools/call",
          "params" => %{"name" => "kvasir_submit", "arguments" => %{"requests" => two}}
        },
        c.dir
      )

      assert_receive {:fake, "/v1/kvasir/submissions/batch", body}
      %{"submissions" => signed} = JSON.decode!(body)

      for s <- signed do
        {:ok, bytes} = Canonical.encode(s["request"])
        assert verifies?(bytes, s["signature"], c.key.public)
      end
    end

    test "a refusal comes back as the platform named it", c do
      assert %{"result" => %{"isError" => true, "structuredContent" => answer}} =
               MCP.handle(
                 %{
                   "id" => 6,
                   "method" => "tools/call",
                   "params" => %{
                     "name" => "kvasir_status",
                     "arguments" => %{
                       "submission" => "refuse-me",
                       "resident" => "6f1c2b9e-8d4a-4c3e-9b7f-2a5d1e0c8f34"
                     }
                   }
                 },
                 c.dir
               )

      assert answer["http_status"] == 404
      assert answer["body"]["error"]["kind"] == "kvasir_submission_unknown"
    end
  end

  # A platform that answers each route with a canned body and tells the
  # test what it was sent.
  defp fake_platform(test) do
    {:ok, listen} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true, packet: :raw])
    {:ok, port} = :inet.port(listen)
    spawn_link(fn -> accept(listen, test) end)
    port
  end

  defp accept(listen, test) do
    case :gen_tcp.accept(listen) do
      {:ok, socket} ->
        serve(socket, test)
        accept(listen, test)

      {:error, _closed} ->
        :ok
    end
  end

  defp serve(socket, test) do
    {head, body} = read_request(socket, "")
    [line | headers] = String.split(head, "\r\n")
    [_verb, path, _v] = String.split(line, " ")
    len = Enum.find_value(headers, 0, &length_of/1)
    body = read_body(socket, body, len)
    send(test, {:fake, path, body})
    {status, answer} = canned(path, body)

    :gen_tcp.send(
      socket,
      "HTTP/1.1 #{status} X\r\ncontent-type: application/json\r\ncontent-length: #{byte_size(answer)}\r\nconnection: close\r\n\r\n" <>
        answer
    )

    :gen_tcp.close(socket)
  end

  defp length_of(h) do
    case String.split(h, ":", parts: 2) do
      [k, v] -> if String.downcase(k) == "content-length", do: String.to_integer(String.trim(v))
      _ -> nil
    end
  end

  defp read_request(socket, acc) do
    case String.split(acc, "\r\n\r\n", parts: 2) do
      [head, rest] ->
        {head, rest}

      [_] ->
        {:ok, more} = :gen_tcp.recv(socket, 0, 5_000)
        read_request(socket, acc <> more)
    end
  end

  defp read_body(_socket, body, len) when byte_size(body) >= len, do: body

  defp read_body(socket, body, len) do
    {:ok, more} = :gen_tcp.recv(socket, 0, 5_000)
    read_body(socket, body <> more, len)
  end

  defp canned("/v1/kvasir/submissions", body) do
    ref = JSON.decode!(body)["request"]["submission"]

    {200,
     JSON.encode!(%{
       "submission" => ref,
       "state" => "held",
       "buffer_id" => "BUF0000000000000000000000A"
     })}
  end

  defp canned("/v1/kvasir/submissions/batch", body) do
    results =
      for s <- JSON.decode!(body)["submissions"],
          do: %{
            "ok" => %{
              "submission" => s["request"]["submission"],
              "state" => "held",
              "buffer_id" => "B"
            }
          }

    {200, JSON.encode!(%{"results" => results})}
  end

  defp canned("/v1/kvasir/submissions/status", body) do
    case JSON.decode!(body)["call"]["submission"] do
      "refuse-me" ->
        {404, JSON.encode!(%{"error" => %{"kind" => "kvasir_submission_unknown"}})}

      ref ->
        {200,
         JSON.encode!(%{
           "submission" => ref,
           "state" => "held",
           "consent" => "pending",
           "released" => false
         })}
    end
  end
end
