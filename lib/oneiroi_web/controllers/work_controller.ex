defmodule OneiroiWeb.WorkController do
  @moduledoc """
  The resident's work line (sunna#33, #86), as the witness keeps it
  beside her: what runs and why it rests, the runs given back, the
  free-time wait skipped. The old queue's items retired (sunna#102); her
  work is the house queue's.
  """
  use OneiroiWeb, :controller

  alias Oneiroi.Sunna
  alias OpenApiSpex.{Reference, Schema}

  tags(["resident"])

  plug(OneiroiWeb.Plugs.Witnessed, site: :agathos_daimon_web_work_not_witnessed)

  operation(:index,
    summary:
      "The work line: the activity running, why the line rests, the day's runs and each activity's (sunna#101), the last run cut off (sunna#100)",
    parameters: [id: [in: :path, type: :string]],
    responses: [
      ok: {"the queue", "application/json", %Reference{"$ref": "#/components/schemas/WorkQueue"}}
    ]
  )

  def index(conn, %{"id" => id}) do
    q = Sunna.work_line(id)
    # Where each run's turn is (brain#119, sunna#169): receipts, never
    # words; `progress` is the oldest run's, as before.
    runs = Enum.map(q.runs, &Map.put(&1, :progress, Oneiroi.Brain.progress(id, &1.key)))

    json(
      conn,
      q
      |> Map.put(:runs, runs)
      |> Map.put(:progress, q.running_key && Oneiroi.Brain.progress(id, q.running_key))
    )
  end

  operation(:reset_runs,
    summary:
      "Give the work runs back (sunna#53, #101): the day's count and each activity's start over and the loop checks at once; the witness's, with a note",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the note", "application/json",
       %Schema{type: :object, required: [:note], properties: %{note: %Schema{type: :string}}}},
    responses: [no_content: "reset"]
  )

  def reset_runs(conn, %{"id" => id} = params) do
    case Sunna.work_reset_runs(id, params["note"], actor(conn)) do
      :ok -> send_resp(conn, 204, "")
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:skip_care,
    summary:
      "Skip the free-time wait (sunna#76): a free-time pass begun before now no longer holds the work line, and the loop checks at once; quiet hours still do; the witness's, with a note",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the note", "application/json",
       %Schema{type: :object, required: [:note], properties: %{note: %Schema{type: :string}}}},
    responses: [no_content: "skipped"]
  )

  def skip_care(conn, %{"id" => id} = params) do
    case Sunna.work_skip_care(id, params["note"], actor(conn)) do
      :ok -> send_resp(conn, 204, "")
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:parallel,
    summary:
      "Set her N (sunna#162): how many of her activities her work line runs at once; the witness's, with a note; refused above her household's M when its witness set it (`sunna_work_parallel_above_household`), or with none set above the platform's default (`sunna_work_parallel_above_ceiling`). Answers her N and its limits",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"N and the note", "application/json",
       %Schema{
         type: :object,
         required: [:n, :note],
         properties: %{n: %Schema{type: :integer, minimum: 1}, note: %Schema{type: :string}}
       }},
    responses: [
      ok:
        {"her N and its limits", "application/json",
         %Reference{"$ref": "#/components/schemas/WorkParallel"}}
    ]
  )

  def parallel(conn, %{"id" => id} = params) do
    case Sunna.work_set_parallel(id, params["n"], params["note"], actor(conn)) do
      {:ok, parallel} -> json(conn, parallel)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:caps,
    summary:
      "Set her Claude Code's code and docs caps (sunna#215): how many steps of each class it holds handed off at once, a step past its class's cap waiting for a slot; the witness's, both at once, each a whole number from 1 with no ceiling (`sunna_work_caps_invalid` names the cap refused), with an optional note. Answers her caps and what it holds against each",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the caps and the note", "application/json",
       %Schema{
         type: :object,
         required: [:code, :docs],
         properties: %{
           code: %Schema{type: :integer, minimum: 1},
           docs: %Schema{type: :integer, minimum: 1},
           note: %Schema{type: :string, nullable: true}
         }
       }},
    responses: [
      ok:
        {"her caps and what her Claude Code holds", "application/json",
         %Reference{"$ref": "#/components/schemas/ClaudeCodeCaps"}}
    ]
  )

  def caps(conn, %{"id" => id} = params) do
    case Sunna.work_set_caps(id, params["code"], params["docs"], params["note"], actor(conn)) do
      {:ok, caps} -> json(conn, caps)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:resume,
    summary:
      "Take up her work line after a stopped run (sunna#109): the stop rests it until resumed, and every run it paused is taken up with it (sunna#165); the witness's, with a note",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the note", "application/json",
       %Schema{type: :object, required: [:note], properties: %{note: %Schema{type: :string}}}},
    responses: [no_content: "resumed"]
  )

  def resume(conn, %{"id" => id} = params) do
    case Sunna.work_resume(id, params["note"], actor(conn)) do
      :ok -> send_resp(conn, 204, "")
      {:error, e} -> error(conn, 422, e)
    end
  end
end
