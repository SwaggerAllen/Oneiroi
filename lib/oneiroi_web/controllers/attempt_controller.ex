defmodule OneiroiWeb.AttemptController do
  @moduledoc """
  A coder's local records reaching the platform (kumbukumbu#169, #171):
  the attempt lines and terminals its spool sends, settled per runtime
  turn, and the nonce a Stop continuation carries. A coder adapter's
  routes alone: a token whose adapter stands for a coder runtime, for
  its own resident.
  """
  use OneiroiWeb, :controller

  alias Oneiroi.AgathosDaimon.Error, as: ResidentError
  alias Oneiroi.Kumbukumbu
  alias OpenApiSpex.Schema

  tags(["memory"])

  plug(:coder)

  operation(:record,
    summary:
      "A runtime turn's attempt lines and terminal (kumbukumbu#171), each idempotent; answers how its settlement stands",
    description:
      "Each line is one model request attempt the recorder appended: `seq` from 1, `status` completed, failed or cancelled, its `error`, and `agent_id` when a subagent's. The terminal names how the turn's attempts ended and `n`, how many lines the spool held then. The settlement is `pending` until the terminal and all `n` lines are in, then `settled` with `limit` (the last root attempt failed with the runtime's recorded limit error) or `none`. The limit is recorded at most once a turn.",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the lines", "application/json",
       %Schema{
         type: :object,
         required: [:session_key, :runtime_turn_id],
         properties: %{
           session_key: %Schema{type: :string},
           runtime_turn_id: %Schema{type: :string},
           lines: %Schema{
             type: :array,
             items: %Schema{
               type: :object,
               required: [:seq, :status],
               properties: %{
                 seq: %Schema{type: :integer, minimum: 1},
                 status: %Schema{type: :string, enum: ["completed", "failed", "cancelled"]},
                 error: %Schema{type: :string, nullable: true},
                 agent_id: %Schema{type: :string, nullable: true}
               }
             }
           },
           terminal: %Schema{
             type: :object,
             nullable: true,
             properties: %{
               kind: %Schema{
                 type: :string,
                 enum: ["stop", "interrupt", "next_turn", "session_end", "sweep"]
               },
               n: %Schema{type: :integer, minimum: 0}
             }
           }
         }
       }},
    responses: [
      accepted:
        {"the settlement", "application/json",
         %Schema{
           type: :object,
           properties: %{
             settlement: %Schema{type: :string, enum: ["pending", "settled"]},
             verdict: %Schema{type: :string, enum: ["limit", "none"], nullable: true}
           }
         }}
    ]
  )

  def record(conn, %{"id" => id, "session_key" => key, "runtime_turn_id" => rt} = params)
      when is_binary(key) and is_binary(rt) do
    with {:ok, lines} <- lines(Map.get(params, "lines", [])),
         {:ok, terminal} <- terminal(params["terminal"]),
         {:ok, settled} <- Kumbukumbu.record_attempts(id, key, rt, lines, terminal, actor(conn)) do
      conn |> put_status(202) |> json(settled)
    else
      :invalid ->
        problem(
          conn,
          422,
          :attempt_invalid,
          :web_attempt_record_invalid,
          "lines are objects with an integer seq and a status; a terminal has a kind and an integer n"
        )

      {:error, %{kind: :kumbukumbu_no_such_session} = e} ->
        error(conn, 404, e)

      {:error, e} ->
        error(conn, 422, e)
    end
  end

  def record(conn, _params),
    do:
      problem(
        conn,
        422,
        :fields_required,
        :web_attempt_record_fields_required,
        "session_key and runtime_turn_id are required"
      )

  defp lines(lines) when is_list(lines) do
    parsed =
      Enum.map(lines, fn
        %{"seq" => seq, "status" => status} = l when is_integer(seq) and is_binary(status) ->
          %{
            seq: seq,
            status: status,
            error: text(l["error"]),
            agent_id: text(l["agent_id"])
          }

        _other ->
          :invalid
      end)

    if :invalid in parsed, do: :invalid, else: {:ok, parsed}
  end

  defp lines(_other), do: :invalid

  defp terminal(nil), do: {:ok, nil}

  defp terminal(%{"kind" => kind, "n" => n}) when is_binary(kind) and is_integer(n),
    do: {:ok, %{kind: kind, n: n}}

  defp terminal(_other), do: :invalid

  defp text(value) when is_binary(value), do: String.slice(value, 0, 4_000)
  defp text(_value), do: nil

  operation(:continuation,
    summary:
      "A Stop continuation's nonce and line for a letter waiting in this conversation (kumbukumbu#169)",
    description:
      "Issued only for a letter routed to the conversation and unread there, and no more often an hour than the letter watch's bound; refused `nothing_waiting` or `bound_exceeded` (`details.refusal`). The Stop hook writes the nonce where the next turn-start hook finds it, and blocks with the line as its reason: the continued turn is recorded as the platform's words.",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the conversation and the letter", "application/json",
       %Schema{
         type: :object,
         required: [:session_key, :letter],
         properties: %{
           session_key: %Schema{type: :string},
           letter: %Schema{type: :integer, minimum: 1}
         }
       }},
    responses: [
      created:
        {"the nonce and the line", "application/json",
         %Schema{
           type: :object,
           properties: %{nonce: %Schema{type: :string}, line: %Schema{type: :string}}
         }}
    ]
  )

  def continuation(conn, %{"id" => id, "session_key" => key, "letter" => letter})
      when is_binary(key) and is_integer(letter) do
    case Kumbukumbu.continuation(id, key, letter) do
      {:ok, issued} -> conn |> put_status(201) |> json(issued)
      {:error, e} -> error(conn, 409, e)
    end
  end

  def continuation(conn, _params),
    do:
      problem(
        conn,
        422,
        :fields_required,
        :web_attempt_continuation_fields_required,
        "session_key and an integer letter are required"
      )

  # A coder adapter of this resident (contract §9.1): the brain role and
  # an adapter that stands for a coder runtime.
  defp coder(%{params: %{"id" => id}} = conn, _opts) do
    case conn.assigns.principal do
      %{resident_id: ^id, role: "brain", adapter: name} when is_binary(name) ->
        if Oneiroi.AgathosDaimon.adapter_runtime(name), do: conn, else: refused(conn)

      _other ->
        refused(conn)
    end
  end

  defp refused(conn),
    do:
      conn
      |> error(
        404,
        ResidentError.new(:agathos_daimon_not_witnessed, :agathos_daimon_web_attempt_not_coder)
      )
      |> halt()
end
