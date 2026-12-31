defmodule OneiroiWeb.MemoryReportController do
  @moduledoc """
  The memory door, the witness's side (seshat#134 to #141, gaia#67):
  the dyad's filings, his corrections (of his own documents and
  words, landing; of hers, a proposal she answers), each previewed as the
  platform will read it before it goes; a filing read back whole, which
  opens his notice; his notices opened; and the
  corrections beside a record. He files no not-found (seshat#134).
  """
  use OneiroiWeb, :controller

  alias Oneiroi.Seshat
  alias OneiroiWeb.MemoryReportJSON
  alias OpenApiSpex.{Reference, Schema}

  tags(["resident"])

  plug(OneiroiWeb.Plugs.Witnessed, site: :seshat_web_memory_reports_not_witnessed)

  @reports %Reference{"$ref": "#/components/schemas/MemoryReports"}
  @readback %Reference{"$ref": "#/components/schemas/MemoryReadback"}
  @answer %Reference{"$ref": "#/components/schemas/MemoryFilingAnswer"}
  @annotations %Reference{"$ref": "#/components/schemas/MemoryAnnotations"}

  operation(:index,
    summary:
      "The memory door (seshat#141): the filings newest first, his proposals, the notices of the dyad and the closed reasons; listing marks no notice read",
    parameters: [id: [in: :path, type: :string]],
    responses: [ok: {"the door", "application/json", @reports}]
  )

  def index(conn, %{"id" => id}) do
    notices =
      (Seshat.memory_notices(id, "witness") ++ Seshat.memory_notices(id, "resident"))
      |> Enum.sort_by(&{&1.read_at != nil, -DateTime.to_unix(&1.at, :microsecond)})

    json(conn, %{
      filings: Enum.map(Seshat.memory_filings(id), &MemoryReportJSON.filing/1),
      proposals: Enum.map(Seshat.memory_proposals(id), &MemoryReportJSON.proposal/1),
      notices: Enum.map(notices, &MemoryReportJSON.notice/1),
      reasons: Seshat.memory_reasons()
    })
  end

  operation(:show,
    summary:
      "One filing whole (seshat#141): both parts, the report as sent and its status, and its notice; his reading opens a notice that is his, never hers",
    parameters: [id: [in: :path, type: :string], number: [in: :path, type: :integer]],
    responses: [ok: {"the filing", "application/json", @readback}]
  )

  def show(conn, %{"id" => id, "number" => number}) do
    with {:ok, n} <- number(number),
         {:ok, r} <- Seshat.memory_filing(id, n, actor(conn)) do
      json(conn, MemoryReportJSON.readback(r))
    else
      {:error, e} -> error(conn, status(e.kind), e)
      :bad -> bad_number(conn)
    end
  end

  operation(:correct,
    summary:
      "Correct a fact (seshat#135, #136): his own document or words land; hers become a proposal she answers (#137). Without confirm nothing is filed and the report is answered exactly as it will be sent; send its confirm back to file it. version is the version he was shown",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the correction", "application/json",
       %Reference{"$ref": "#/components/schemas/MemoryCorrection"}},
    responses: [ok: {"the answer", "application/json", @answer}]
  )

  def correct(conn, %{"id" => id} = params) do
    attrs =
      params
      |> Map.take(~w(subject version old new reason other account confirm))
      |> Map.put("kind", "correction")

    case Seshat.memory_report(id, attrs, actor(conn), nil) do
      {:ok, %{filed: false, preview: p, how: how}} ->
        json(conn, answer("preview", how, p, nil, nil))

      {:ok, %{filed: true, filing: f}} ->
        json(conn, answer("filed", f.how, nil, readback(id, f), nil))

      {:ok, %{proposed: n}} ->
        json(conn, answer("proposed", "proposal", nil, nil, n))

      {:error, e} ->
        error(conn, status(e.kind), e)
    end
  end

  operation(:consent,
    summary: "Ask, decline, preview or confirm consent, or withdraw consent to this filing",
    parameters: [id: [in: :path, type: :string], number: [in: :path, type: :integer]],
    request_body:
      {"decision", "application/json",
       %Schema{
         type: :object,
         required: [:decision],
         additionalProperties: false,
         properties: %{
           decision: %Schema{type: :string, enum: ~w(give withdraw ask decline)},
           confirm: %Schema{type: :string}
         }
       }},
    responses: [
      ok:
        {"consent", "application/json",
         %Schema{
           type: :object,
           required: [:text],
           properties: %{
             text: %Schema{type: :string},
             body: %Schema{type: :string},
             confirm: %Schema{type: :string}
           }
         }}
    ]
  )

  def consent(conn, %{"id" => id, "number" => number}) do
    turn = %{turn_ref: Logger.metadata()[:request_id]}

    with {:ok, n} <- number(number),
         {:ok, result} <-
           Seshat.memory_consent(id, Map.put(conn.body_params, "number", n), actor(conn), turn) do
      json(conn, result)
    else
      :bad -> bad_number(conn)
      {:error, e} -> error(conn, status(e.kind), %{e | meaning: e.details[:named] || e.meaning})
    end
  end

  operation(:move,
    summary: "Move the effect of a filing of his own",
    parameters: [id: [in: :path, type: :string], number: [in: :path, type: :integer]],
    request_body:
      {"the move", "application/json",
       %Schema{
         type: :object,
         required: [:move],
         properties: %{
           move: %Schema{type: :string, enum: ~w(withdraw restore activate)},
           confirm: %Schema{type: :string}
         }
       }},
    responses: [
      ok:
        {"the effect", "application/json",
         %Schema{
           type: :object,
           required: [:text],
           properties: %{text: %Schema{type: :string}, confirm: %Schema{type: :string}}
         }}
    ]
  )

  def move(conn, %{"id" => id, "number" => number} = params) do
    case number(number) do
      {:ok, n} ->
        attrs = params |> Map.take(~w(move confirm)) |> Map.put("number", n)

        turn = %{
          turn_ref:
            Logger.metadata()[:request_id] || Base.url_encode64(:crypto.strong_rand_bytes(12))
        }

        case Seshat.memory_move(id, attrs, actor(conn), turn) do
          {:ok, result} ->
            json(conn, result)

          {:error, e} ->
            error(conn, status(e.kind), %{e | meaning: e.details[:named] || e.meaning})
        end

      :bad ->
        bad_number(conn)
    end
  end

  operation(:open_notice,
    summary:
      "Open a notice of his (seshat#139): `filing:<n>`; its recipient's act alone, and opening it again is nothing",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the notice", "application/json",
       %Schema{type: :object, required: [:notice], properties: %{notice: %Schema{type: :string}}}},
    responses: [ok: {"the door", "application/json", @reports}]
  )

  def open_notice(conn, %{"id" => id} = params) do
    case Seshat.memory_open_notice(id, params["notice"], actor(conn)) do
      :ok -> index(conn, %{"id" => id})
      {:error, e} -> error(conn, status(e.kind), e)
    end
  end

  operation(:annotations,
    summary:
      "The corrections filed on one record (seshat#136, #141), oldest first, to show beside its words, and the version a correction of it binds to now (null when it is not correctable)",
    parameters: [
      id: [in: :path, type: :string],
      subject: [in: :query, type: :string, required: true]
    ],
    responses: [ok: {"the corrections", "application/json", @annotations}]
  )

  def annotations(conn, %{"id" => id, "subject" => subject}) when is_binary(subject) do
    rows =
      id
      |> Seshat.memory_filings()
      |> Enum.filter(&(&1.kind == "correction" and &1.subject == subject))
      |> Enum.sort_by(& &1.number)

    version =
      case Seshat.memory_subject_version(id, subject) do
        {:ok, v} -> v
        {:error, _not_correctable} -> nil
      end

    json(conn, %{
      subject: subject,
      version: version,
      annotations: Enum.map(rows, &MemoryReportJSON.filing/1)
    })
  end

  def annotations(conn, _params),
    do:
      problem(
        conn,
        422,
        :seshat_memory_args,
        :web_memory_reports_subject_missing,
        "subject names the record"
      )

  defp answer(state, how, preview, filing, proposal),
    do: %{
      state: state,
      how: how,
      preview:
        preview &&
          %{
            report: MemoryReportJSON.sent(preview.report),
            effect: preview.effect,
            text: preview.text,
            confirm: preview.confirm
          },
      filing: filing,
      proposal: proposal
    }

  defp readback(_id, nil), do: nil
  defp readback(id, f), do: MemoryReportJSON.readback(Seshat.memory_readback(id, f))

  defp number(n) when is_integer(n), do: {:ok, n}

  defp number(n) do
    case Integer.parse(to_string(n)) do
      {i, ""} -> {:ok, i}
      _bad -> :bad
    end
  end

  defp bad_number(conn),
    do:
      problem(
        conn,
        422,
        :seshat_memory_args,
        :web_memory_reports_number_invalid,
        "the filing's number is a whole number"
      )
end
