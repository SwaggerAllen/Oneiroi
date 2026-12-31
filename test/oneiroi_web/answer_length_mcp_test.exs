defmodule OneiroiWeb.AnswerLengthMCPTest do
  @moduledoc """
  An answer past its bound, called as a resident calls it over MCP in
  each grammar (brain/tools#2): refused by the structure check before
  the handler runs (brain/tools#19), saying its length and the bound in
  the grammar's own name for the field, the words reaching her whole,
  where it read as an answer left out (12-30, `answer` with a 4,000-odd
  character text).
  """
  # Sync: a question's wake is enqueued by an eventual handler, which
  # outlives an async test's sandbox.
  use OneiroiWeb.ConnCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue.Service

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    Fixtures.agreed!(resident.id, account.id)
    witness = Actor.new(:witness, account.id)
    me = Actor.new(:resident, resident.id)
    {:ok, token} = AgathosDaimon.register_adapter(resident.id, "claude-code", "brain", witness)
    h = account.id
    :ok = Sunna.queue_open_project(h, %{slug: "q", name: "Q"}, witness)

    {:ok, n} =
      Fixtures.queue_open_task(
        h,
        %{
          project: "q",
          slug: "lengths",
          title: "Lengths",
          outcome: "answered",
          layers: [[%{name: "Draft", type: "draft", assignee: "witness:#{account.id}"}]]
        },
        witness
      )

    :ok = Service.take(h, n, "#{n}.1", witness)

    {:ok, q} =
      Service.add_question(
        h,
        n,
        %{
          asks: "#{n}.1",
          answerer: "resident:#{resident.id}",
          decision: "Which?",
          lean: "The first."
        },
        witness
      )

    {:ok, h: h, n: n, q: q, token: token, me: me}
  end

  defp call(conn, token, name, args) do
    %{"result" => %{"content" => [%{"text" => text} | _]}} =
      conn
      |> put_req_header("authorization", "Bearer " <> token)
      |> post("/mcp", %{
        jsonrpc: "2.0",
        id: 1,
        method: "tools/call",
        params: %{name: name, arguments: args}
      })
      |> json_response(200)

    text
  end

  defp status(ctx), do: Sunna.queue_question(ctx.h, ctx.n, ctx.q).status

  test "under verbs: answer with 4,001 characters is refused naming its length; 4,000 answers",
       ctx do
    configure(%{{:brain, :tool_grammar} => :verbs})
    target = "question/" <> ctx.q

    words =
      call(ctx.conn, ctx.token, "answer", %{target: target, text: String.duplicate("x", 4_001)})

    # The structure check refuses it before the handler (brain/tools#19),
    # in the verb's own name for the field.
    assert words =~
             "- text is 4,001 characters; at most 4,000: shorten it, or put the detail in a document and cite it."

    refute words =~ "the decision, and the maintained documents"
    assert status(ctx) == "open"

    blank = call(ctx.conn, ctx.token, "answer", %{target: target, text: "  "})
    refute blank =~ "characters; at most"

    words =
      call(build_conn(), ctx.token, "answer", %{
        target: target,
        text: String.duplicate("x", 4_000)
      })

    refute words =~ "Not done", words
    assert status(ctx) == "answered"
  end

  test "under nouns: queue_answer with 4,001 characters is refused the same", ctx do
    configure(%{{:brain, :tool_grammar} => :nouns})

    words =
      call(ctx.conn, ctx.token, "queue", %{
        action: "answer",
        task: ctx.n,
        question: ctx.q,
        answer: String.duplicate("x", 4_001)
      })

    assert words =~
             "- answer is 4,001 characters; at most 4,000: shorten it, or put the detail in a document and cite it."

    assert status(ctx) == "open"
  end
end
