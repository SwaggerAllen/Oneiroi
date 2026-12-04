defmodule Oneiroi.SDK.Investigator.MCP do
  @moduledoc """
  The investigator's local MCP server (kvasir#37): JSON-RPC 2.0 over
  stdio, a message a line, for Claude Code on the investigator's own
  machine. It holds the key, so the platform never does: it signs here
  and calls `/v1/kvasir/` over HTTP. It is not the Oneiroi plugin's
  remote `/mcp`, which authenticates as a resident with her brain token.

  Four tools, each answering the platform's body as it came (its named
  state or refusal) with the HTTP status beside it:
  - `kvasir_submit`: one request, or several as a batch, given as
    structured fields;
  - `kvasir_status`, `kvasir_release` and `kvasir_read`, by submission
    id, the resident, buffer and mailbox recalled from what this
    machine was answered (or named outright).

  The private key is never an argument and never in a result; no tool
  reads or writes a file the model names.
  """

  alias Oneiroi.SDK.Investigator

  @version "2025-06-18"

  @doc "Serves stdio until it closes. Logging is off: stdout is the protocol."
  @spec serve(String.t()) :: :ok
  def serve(dir) do
    Logger.configure(level: :none)
    :ok = :io.setopts(:standard_io, binary: true, encoding: :latin1)
    loop(dir)
  end

  defp loop(dir) do
    case IO.binread(:stdio, :line) do
      :eof ->
        :ok

      {:error, _} ->
        :ok

      line ->
        case String.trim(line) do
          "" -> :ok
          text -> reply(handle_line(text, dir))
        end

        loop(dir)
    end
  end

  defp reply(nil), do: :ok
  defp reply(message), do: IO.binwrite(:stdio, JSON.encode!(message) <> "\n")

  @doc "One line in, the reply out (nil for a notification)."
  @spec handle_line(String.t(), String.t()) :: map() | nil
  def handle_line(text, dir) do
    case JSON.decode(text) do
      {:ok, %{} = msg} ->
        handle(msg, dir)

      _ ->
        %{
          "jsonrpc" => "2.0",
          "id" => nil,
          "error" => %{"code" => -32_700, "message" => "parse error"}
        }
    end
  end

  @doc "One JSON-RPC message: its response, or nil for a notification."
  @spec handle(map(), String.t()) :: map() | nil
  def handle(%{"method" => "initialize", "id" => id} = msg, _dir) do
    ok(id, %{
      "protocolVersion" => get_in(msg, ["params", "protocolVersion"]) || @version,
      "capabilities" => %{"tools" => %{}},
      "serverInfo" => %{"name" => "kvasir-investigator", "version" => "0.1.0"},
      "instructions" =>
        "Kvasir: ask a resident's consent for a read of her records. Submit a request, check its status until consent is granted, release, then read. Every answer is the platform's own: a named state, or a refusal naming its check."
    })
  end

  def handle(%{"method" => "ping", "id" => id}, _dir), do: ok(id, %{})
  def handle(%{"method" => "tools/list", "id" => id}, _dir), do: ok(id, %{"tools" => tools()})

  def handle(%{"method" => "tools/call", "id" => id, "params" => params}, dir) do
    args = params["arguments"] || %{}
    ok(id, result(call(params["name"], args, Investigator.config(dir))))
  end

  def handle(%{"id" => id, "method" => m}, _dir),
    do: %{
      "jsonrpc" => "2.0",
      "id" => id,
      "error" => %{"code" => -32_601, "message" => "no method #{m}"}
    }

  # Notifications (no id) are answered with nothing.
  def handle(_notification, _dir), do: nil

  defp ok(id, result), do: %{"jsonrpc" => "2.0", "id" => id, "result" => result}

  defp call("kvasir_submit", %{"requests" => [_ | _] = rs}, cfg), do: Investigator.submit(cfg, rs)
  defp call("kvasir_submit", %{"request" => %{} = r}, cfg), do: Investigator.submit(cfg, [r])

  defp call("kvasir_submit", _args, _cfg),
    do: {:error, "kvasir_submit takes `request`, one request, or `requests`, several"}

  defp call("kvasir_status", %{"submission" => s} = a, cfg),
    do: Investigator.status(cfg, s, resident: a["resident"])

  defp call("kvasir_release", a, cfg),
    do:
      Investigator.release(cfg, a["submission"], resident: a["resident"], buffer: a["buffer_id"])

  defp call("kvasir_read", a, cfg),
    do: Investigator.read(cfg, a["submission"], resident: a["resident"], mailbox: a["mailbox"])

  defp call(name, _args, _cfg),
    do: {:error, "no tool #{inspect(name)}, or its arguments are missing"}

  # The platform's answer as it came; an error is one this side found
  # before anything was sent, said as such.
  defp result({:ok, %{"http_status" => status} = answer}) do
    %{
      "content" => [%{"type" => "text", "text" => JSON.encode!(answer)}],
      "structuredContent" => answer,
      "isError" => status >= 400
    }
  end

  defp result({:error, why}),
    do: %{"content" => [%{"type" => "text", "text" => "not sent: " <> why}], "isError" => true}

  @doc "The tools, with their input schemas."
  @spec tools() :: [map()]
  def tools do
    [
      %{
        "name" => "kvasir_submit",
        "description" =>
          "Submit a request for a resident's records into Kvasir's custody, signed with this machine's registered key. Give `request` for one, `requests` for several as a batch (one per resident's session: a house thread is one request in each participant's session). Answers each submission's state (held, with its buffer_id) or its validation refusal by name. Nothing is released until every resident in the consent set consents.",
        "inputSchema" => %{
          "type" => "object",
          "properties" => %{
            "request" => request_schema(),
            "requests" => %{"type" => "array", "items" => request_schema(), "minItems" => 1}
          }
        }
      },
      %{
        "name" => "kvasir_status",
        "description" =>
          "A submission's recorded state and its consent's progress: consent none, pending, granted, refused, revoked or expired; released or not. Never the content.",
        "inputSchema" => %{
          "type" => "object",
          "required" => ["submission"],
          "properties" => %{
            "submission" => %{"type" => "string", "description" => "the request's submission id"},
            "resident" => resident_arg()
          }
        }
      },
      %{
        "name" => "kvasir_release",
        "description" =>
          "Release a granted submission's buffer into its mailbox. Refused by name while consent is pending (kvasir_consent_pending), refused, revoked, expired, or the buffer still filling (kvasir_buffer_pending).",
        "inputSchema" => %{
          "type" => "object",
          "properties" => %{
            "submission" => %{"type" => "string"},
            "buffer_id" => %{
              "type" => "string",
              "description" => "only for a submission not made from this machine"
            },
            "resident" => resident_arg()
          }
        }
      },
      %{
        "name" => "kvasir_read",
        "description" => "Read a released submission's mailbox: the content in the form granted.",
        "inputSchema" => %{
          "type" => "object",
          "properties" => %{
            "submission" => %{"type" => "string"},
            "mailbox" => %{
              "type" => "string",
              "description" => "only for a release not made from this machine"
            },
            "resident" => resident_arg()
          }
        }
      }
    ]
  end

  defp resident_arg,
    do: %{"type" => "string", "description" => "only for a submission not made from this machine"}

  defp request_schema do
    %{
      "type" => "object",
      "description" =>
        "A request in Kvasir's closed language (kvasir#4). Integers only; strings in NFC. `submission` is filled in when absent.",
      "required" =>
        ~w(operation scope selector projection order limit form justification provider purpose disposition expiry incident),
      "additionalProperties" => false,
      "properties" => %{
        "submission" => %{"type" => "string", "description" => "your id for it; idempotent by it"},
        "operation" => %{"type" => "string", "enum" => ["messages.window", "messages.by_ids"]},
        "scope" => %{
          "type" => "object",
          "required" => ~w(resident session from to),
          "additionalProperties" => false,
          "properties" => %{
            "resident" => %{"type" => "string", "description" => "the resident's id"},
            "session" => %{"type" => "string", "description" => "one session of hers, by key"},
            "from" => %{"type" => "string", "description" => "ISO 8601 instant"},
            "to" => %{
              "type" => "string",
              "description" =>
                "ISO 8601 instant; messages.window spans at most 7 days, messages.by_ids 30"
            }
          }
        },
        "selector" => %{
          "type" => "object",
          "description" =>
            "messages.window: {} or {roles: [user|assistant|tool|system]}; messages.by_ids: {hashes: [...]}"
        },
        "projection" => %{
          "type" => "array",
          "items" => %{
            "type" => "string",
            "enum" => ~w(content hash position role sent_at sequence turn_ref)
          }
        },
        "order" => %{"type" => "string", "enum" => ["asc", "desc"]},
        "limit" => %{"type" => "integer", "minimum" => 1, "maximum" => 50},
        "form" => %{"type" => "string", "enum" => ["boolean", "span", "full"]},
        "justification" => %{"type" => "string"},
        "provider" => %{
          "type" => "string",
          "description" => "who reads the result, e.g. claude-code:<machine>"
        },
        "purpose" => %{"type" => "string"},
        "disposition" => %{"type" => "string"},
        "expiry" => %{"type" => "string", "description" => "ISO 8601, at most 14 days out"},
        "incident" => %{"type" => "string"}
      }
    }
  end
end
