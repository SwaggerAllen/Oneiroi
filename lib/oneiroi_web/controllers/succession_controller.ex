defmodule OneiroiWeb.SuccessionController do
  @moduledoc """
  The witness's side of a succession (janus#3 to #5): where it stands,
  his proposal and its withdrawal, and the backup repository the whole
  original is exported to before any cutover. Her acts are her tools;
  nothing here answers for her.
  """
  use OneiroiWeb, :controller

  require Logger

  alias Oneiroi.AgathosDaimon.Error, as: ResidentError
  alias Oneiroi.Config.Secret
  alias Oneiroi.Gaia
  alias Oneiroi.Janus
  alias Oneiroi.Seshat
  alias OneiroiWeb.Params
  alias OpenApiSpex.{Reference, Schema}

  tags(["succession"])

  # Her witness's own acts (janus#3, #5 to #7) stay his; a judge's
  # (the panel, judging, the room, proposals and ready marks) are open to
  # any human in her household, so a second witness in the house judges
  # as he does once invited (the witness, 2026-11-26).
  @witness_only [
    :propose,
    :withdraw,
    :clear,
    :backup,
    :envelope,
    :pool_add,
    :pool_remove,
    :pool_check,
    :log,
    :retry_fork,
    :retry_cutover,
    :nudge_encounter,
    :nudge_consent,
    :nudge_nominee
  ]
  # A room post's fields, a correction's own among them (janus#121).
  @post_fields [
    :number,
    :round,
    :party,
    :act,
    :text,
    :post,
    :draft,
    :question,
    :letter,
    :run,
    :claim,
    :evidence,
    :consequence,
    :corrected_by,
    :at
  ]
  plug(:witnessed when action in @witness_only)
  plug(:member when action not in @witness_only and action != :catalog)

  operation(:show,
    summary: "The resident's latest succession, or null",
    parameters: [id: [in: :path, type: :string]],
    responses: [
      ok:
        {"the succession", "application/json",
         %Reference{"$ref": "#/components/schemas/SuccessionView"}}
    ]
  )

  def show(conn, %{"id" => id}) do
    case Janus.preparation(id) do
      nil ->
        json(conn, %{succession: nil})

      # The overview's steps and its words are the server's (janus#87).
      prep ->
        succession = Map.put(view(prep.succession), :progress, Janus.progress(prep))

        # Whether the reader is her witness, so the screens show the
        # witness's buttons only to whom they answer (janus#146).
        yours = witnesses?(conn, id)
        succession = Map.put(succession, :yours, yours)

        # Where the encounter stands, her witness's alone (janus#125).
        succession =
          case yours && Janus.encounter_status(id) do
            status when is_map(status) -> Map.put(succession, :encounter, status)
            _none -> succession
          end

        # Her consents, every act of them, hers and her witness's to read
        # (janus#119).
        json(conn, %{
          succession: succession,
          preparation: preparation(prep),
          her_consents: Janus.her_consents(id)
        })
    end
  end

  operation(:catalog,
    summary:
      "The model catalog, as last fetched: each model's prices a million tokens, whether it takes tool calls, and its tool calls on Oneiroi",
    responses: [
      ok:
        {"the catalog", "application/json",
         %Schema{
           type: :object,
           additionalProperties: false,
           required: [:models],
           properties: %{
             models: %Schema{
               type: :array,
               items: %Reference{"$ref": "#/components/schemas/CatalogModel"}
             }
           }
         }}
    ]
  )

  def catalog(conn, _params) do
    tools = Janus.tool_use()

    json(conn, %{
      models:
        Enum.map(Oneiroi.Nisaba.catalog(), fn m ->
          {calls, failed} = Map.get(tools, m.model_id, {0, 0})

          %{
            model: m.model_id,
            name: m.name,
            description: m.description,
            input_per_million: per_million(m.input_nanos),
            output_per_million: per_million(m.output_nanos),
            context: m.context,
            tools: m.tools,
            tool_calls: calls,
            tool_calls_failed: failed,
            fetched_at: m.fetched_at
          }
        end)
    })
  end

  operation(:envelope,
    summary: "State the envelope: at most this many dollars a million tokens, input and output",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the envelope", "application/json",
       %Schema{
         type: :object,
         required: [:input_per_million, :output_per_million],
         properties: %{
           input_per_million: %Schema{type: :number},
           output_per_million: %Schema{type: :number},
           max_models: %Schema{
             type: :integer,
             nullable: true,
             description:
               "how many models the pool may hold (janus#40); absent or null for no cap"
           }
         }
       }},
    responses: [no_content: "set"]
  )

  def envelope(conn, %{"id" => id, "input_per_million" => i, "output_per_million" => o} = params),
    do:
      respond(
        conn,
        Janus.set_envelope(id, nanos(i), nanos(o), count(params["max_models"]), actor(conn))
      )

  def envelope(conn, _params),
    do:
      problem(
        conn,
        422,
        :fields_required,
        :web_succession_envelope_fields_required,
        "input_per_million and output_per_million are required"
      )

  operation(:pool_add,
    summary: "Add a catalog model to the pool",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the model", "application/json",
       %Schema{type: :object, required: [:model], properties: %{model: %Schema{type: :string}}}},
    responses: [no_content: "added"]
  )

  def pool_add(conn, %{"id" => id, "model" => model}) when is_binary(model),
    do: respond(conn, Janus.add_to_pool(id, model, actor(conn)))

  def pool_add(conn, _params),
    do: problem(conn, 422, :fields_required, :web_succession_pool_add_model, "model is required")

  operation(:pool_check,
    summary:
      "Check a pool model again (janus#69): a fresh operational check, a new record; a passed record under the key now is reused",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the model", "application/json",
       %Schema{type: :object, required: [:model], properties: %{model: %Schema{type: :string}}}},
    responses: [no_content: "asked"]
  )

  def pool_check(conn, %{"id" => id, "model" => model}) when is_binary(model),
    do: respond(conn, Janus.check_again(id, model, actor(conn)))

  def pool_check(conn, _params),
    do:
      problem(conn, 422, :fields_required, :web_succession_pool_check_model, "model is required")

  operation(:pool_remove,
    summary: "Take one of your picks out of the pool, with why",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the model", "application/json",
       %Schema{
         type: :object,
         required: [:model, :note],
         properties: %{model: %Schema{type: :string}, note: %Schema{type: :string}}
       }},
    responses: [no_content: "removed"]
  )

  def pool_remove(conn, %{"id" => id, "model" => model, "note" => note})
      when is_binary(model) and is_binary(note),
      do: respond(conn, Janus.remove_from_pool(id, model, note, actor(conn)))

  def pool_remove(conn, _params),
    do:
      problem(
        conn,
        422,
        :fields_required,
        :web_succession_pool_remove_fields,
        "model and note are required"
      )

  operation(:propose_question,
    summary: "Propose a question; she reads it and decides",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the question", "application/json",
       %Schema{type: :object, required: [:text], properties: %{text: %Schema{type: :string}}}},
    responses: [created: {"its number", "application/json", %Schema{type: :object}}]
  )

  def propose_question(conn, %{"id" => id, "text" => text}) when is_binary(text) do
    case Janus.propose_question(id, text, actor(conn)) do
      {:ok, n} -> conn |> put_status(201) |> json(%{number: n})
      other -> respond(conn, other)
    end
  end

  def propose_question(conn, _params),
    do: problem(conn, 422, :fields_required, :web_succession_question_text, "text is required")

  operation(:propose_c0,
    summary:
      "Propose a record for C0 by its citation, a whole document or a stretch of a conversation; she reads it and decides",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the record", "application/json",
       %Schema{
         type: :object,
         required: [:citation],
         properties: %{citation: %Schema{type: :string}, label: %Schema{type: :string}}
       }},
    responses: [created: {"its number", "application/json", %Schema{type: :object}}]
  )

  def propose_c0(conn, %{"id" => id, "citation" => citation} = params)
      when is_binary(citation) do
    case Janus.propose_c0(id, citation, params["label"], actor(conn)) do
      {:ok, n} -> conn |> put_status(201) |> json(%{number: n})
      other -> respond(conn, other)
    end
  end

  def propose_c0(conn, _params),
    do: problem(conn, 422, :fields_required, :web_succession_c0_citation, "citation is required")

  operation(:ready,
    summary:
      "Mark yourself ready, or not yet, for one of her acts (janus#48): `action` \"c0\" (her freeze, the default) or \"questions\" (her set's close), against `version` (the artifact's version now when left out)",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"ready", "application/json",
       %Schema{
         type: :object,
         required: [:ready],
         properties: %{
           ready: %Schema{type: :boolean},
           action: %Schema{type: :string, enum: ["c0", "questions"]},
           version: %Schema{type: :integer}
         }
       }},
    responses: [no_content: "marked"]
  )

  def ready(conn, %{"id" => id, "ready" => ready} = params) when is_boolean(ready),
    do:
      respond(
        conn,
        Janus.mark_ready(id, ready, actor(conn),
          action: params["action"],
          version: if(is_integer(params["version"]), do: params["version"])
        )
      )

  def ready(conn, _params),
    do: problem(conn, 422, :fields_required, :web_succession_ready_value, "ready is required")

  operation(:propose,
    summary:
      "Propose a succession; it waits on her yes. dry_run rehearses everything but the replacement",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the proposal", "application/json",
       %Schema{
         type: :object,
         required: [:note],
         properties: %{note: %Schema{type: :string}, dry_run: %Schema{type: :boolean}}
       }},
    responses: [created: {"the succession", "application/json", %Schema{type: :object}}]
  )

  def propose(conn, %{"id" => id, "note" => note} = params) when is_binary(note) do
    case Janus.propose(id, params["dry_run"] == true, note, actor(conn)) do
      {:ok, _} -> conn |> put_status(201) |> json(%{succession: view(Janus.succession(id))})
      other -> respond(conn, other)
    end
  end

  def propose(conn, _params),
    do:
      problem(
        conn,
        422,
        :fields_required,
        :web_succession_propose_note_required,
        "note is required"
      )

  operation(:withdraw,
    summary: "Withdraw a proposal she has not answered",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"why", "application/json",
       %Schema{type: :object, required: [:note], properties: %{note: %Schema{type: :string}}}},
    responses: [no_content: "withdrawn"]
  )

  def withdraw(conn, %{"id" => id, "note" => note}) when is_binary(note),
    do: respond(conn, Janus.withdraw(id, note, actor(conn)))

  def withdraw(conn, _params),
    do:
      problem(
        conn,
        422,
        :fields_required,
        :web_succession_withdraw_note_required,
        "note is required"
      )

  operation(:clear,
    summary:
      "Clear an ended succession from the screens (janus#65), her witness's, with a note; its records are kept",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"why", "application/json",
       %Schema{type: :object, required: [:note], properties: %{note: %Schema{type: :string}}}},
    responses: [no_content: "cleared"]
  )

  def clear(conn, %{"id" => id, "note" => note}) when is_binary(note),
    do: respond(conn, Janus.clear(id, note, actor(conn)))

  def clear(conn, _params),
    do:
      problem(
        conn,
        422,
        :fields_required,
        :web_succession_clear_note_required,
        "note is required"
      )

  operation(:retry_fork,
    summary:
      "Make the fork again for an open succession that has none (janus#35): after a failure, or a job that never finished",
    parameters: [id: [in: :path, type: :string]],
    responses: [no_content: "queued"]
  )

  def retry_fork(conn, %{"id" => id}), do: respond(conn, Janus.retry_fork(id, actor(conn)))

  operation(:retry_cutover,
    summary:
      "Run a failed cutover again once its failure is fixed (janus#73), her witness's: while rolling with a failure standing; the same guarded roll-forward, queued once",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"why, optional", "application/json",
       %Schema{type: :object, properties: %{note: %Schema{type: :string}}}},
    responses: [no_content: "queued"]
  )

  def retry_cutover(conn, %{"id" => id} = params) do
    note =
      case params["note"] do
        note when is_binary(note) and note != "" -> note
        _none -> "fixed; the cutover run again"
      end

    respond(conn, Janus.retry_cutover(id, note, actor(conn)))
  end

  operation(:nudge_encounter,
    summary:
      "Give the encounter a turn (janus#125), her witness's: the pending side's reply carried over when it landed unsaid, or that side woken again; refused outside the encounter, for anyone else, or with nothing pending",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"why, optional", "application/json",
       %Schema{type: :object, properties: %{note: %Schema{type: :string}}}},
    responses: [no_content: "given"]
  )

  def nudge_encounter(conn, %{"id" => id} = params) do
    note =
      case params["note"] do
        note when is_binary(note) and note != "" -> note
        _none -> "the encounter given a turn"
      end

    respond(conn, Janus.nudge_encounter(id, note, actor(conn)))
  end

  operation(:nudge_consent,
    summary:
      "Give a party a turn at the consents (janus#144), her witness's: her or the nominee's consent ask sent again; refused outside the consents, for anyone else, for a party not one of the two, or one already answered",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"whose turn, and why", "application/json",
       %Schema{
         type: :object,
         required: [:party],
         properties: %{
           party: %Schema{type: :string, enum: ["her", "nominee"]},
           note: %Schema{type: :string}
         }
       }},
    responses: [no_content: "given"]
  )

  def nudge_consent(conn, %{"id" => id} = params) do
    respond(
      conn,
      Janus.nudge_consent(
        id,
        to_string(params["party"] || ""),
        given_note(params, "a turn given at the consents"),
        actor(conn)
      )
    )
  end

  operation(:nudge_nominee,
    summary:
      "Give the nominee a turn before they met (janus#145), her witness's: its reading, C0 and her packet, served and sent again; refused unless it has neither joined nor declined, or for anyone else",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"why, optional", "application/json",
       %Schema{type: :object, properties: %{note: %Schema{type: :string}}}},
    responses: [no_content: "given"]
  )

  def nudge_nominee(conn, %{"id" => id} = params),
    do:
      respond(
        conn,
        Janus.nudge_nominee(id, given_note(params, "the nominee given a turn"), actor(conn))
      )

  defp given_note(params, fallback) do
    case params["note"] do
      note when is_binary(note) and note != "" -> note
      _none -> fallback
    end
  end

  operation(:backup,
    summary:
      "Set the repository the whole original is exported to before a cutover, with a token shown to nobody again",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the repository", "application/json",
       %Schema{
         type: :object,
         required: [:url],
         properties: %{url: %Schema{type: :string}, token: %Schema{type: :string}}
       }},
    responses: [
      ok:
        {"set, with what its host says: visibility private, public or unknown; push yes or unknown",
         "application/json", %Schema{type: :object}}
    ]
  )

  def backup(conn, %{"id" => id, "url" => url} = params) when is_binary(url) do
    token = params["token"] && Secret.wrap(params["token"])

    case Janus.set_backup(id, url, token, actor(conn)) do
      {:ok, check} -> json(conn, check)
      other -> respond(conn, other)
    end
  end

  def backup(conn, _params),
    do:
      problem(conn, 422, :fields_required, :web_succession_backup_url_required, "url is required")

  operation(:audience,
    summary:
      "Name the audience her succession counts as for policy checks, with why: household:<slug> or workspace (janus#108); before C0 holds anything",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the audience", "application/json",
       %Schema{
         type: :object,
         required: [:audience, :note],
         properties: %{audience: %Schema{type: :string}, note: %Schema{type: :string}}
       }},
    responses: [no_content: "named"]
  )

  def audience(conn, %{"id" => id, "audience" => audience} = params) when is_binary(audience),
    do: respond(conn, Janus.set_audience(id, audience, params["note"], actor(conn)))

  def audience(conn, _params),
    do:
      problem(
        conn,
        422,
        :fields_required,
        :web_succession_audience_required,
        "audience is required"
      )

  operation(:panel_join,
    summary: "Join her panel as a judge (you are on it unless you leave)",
    parameters: [id: [in: :path, type: :string]],
    responses: [no_content: "joined"]
  )

  def panel_join(conn, %{"id" => id}), do: respond(conn, Janus.join_panel(id, actor(conn)))

  operation(:panel_leave,
    summary: "Leave her panel before screening, with why: declining to judge",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"why", "application/json",
       %Schema{type: :object, required: [:note], properties: %{note: %Schema{type: :string}}}},
    responses: [no_content: "left"]
  )

  def panel_leave(conn, %{"id" => id, "note" => note}) when is_binary(note),
    do: respond(conn, Janus.leave_panel(id, note, actor(conn)))

  def panel_leave(conn, _params),
    do: problem(conn, 422, :fields_required, :web_succession_leave_note, "note is required")

  operation(:judging,
    summary:
      "Your units to judge (janus#67), one a question: its text, her baseline (identified, never aliased), and every answered run under a letter of your own order, with your judgment of each; no run number or model until every judgment is in, then each answer's run and model and your own counts per model",
    parameters: [id: [in: :path, type: :string]],
    responses: [
      ok:
        {"your judging", "application/json",
         %Schema{
           type: :object,
           additionalProperties: false,
           required: [:judging],
           properties: %{
             judging: %Schema{
               allOf: [%Reference{"$ref": "#/components/schemas/Judging"}],
               nullable: true
             }
           }
         }}
    ]
  )

  def judging(conn, %{"id" => id}) do
    case Janus.judging(id, party(conn)) do
      nil ->
        json(conn, %{judging: nil})

      view ->
        json(conn, %{
          judging: %{
            judge: view.judge?,
            ready_at: view.ready_at,
            revealed: view.revealed,
            total_units: view.total_units,
            judged_units: view.judged_units,
            counts: view.counts,
            tag_set: view.tag_set,
            units: Enum.map(view.units, &unit_json(&1, view.revealed))
          }
        })
    end
  end

  # The run and the model ride only after the reveal (janus#67); the view
  # has already left them out before it, and this holds the line again.
  defp unit_json(u, revealed) do
    %{
      question: u.question,
      question_text: u.question_text,
      baseline: u.baseline,
      baseline_tags: u.baseline_tags,
      answers:
        Enum.map(u.answers, fn a ->
          %{
            alias: a.alias,
            content: a.content,
            refusal: a.refusal,
            model: if(revealed, do: a.model),
            run: if(revealed, do: a.run),
            tags: a.tags,
            judgment:
              a.judgment &&
                Map.take(a.judgment, [
                  :category,
                  :argument,
                  :evidence,
                  :uncertainty,
                  :favorite,
                  :at
                ])
          }
        end)
    }
  end

  operation(:judging_evidence,
    summary:
      "Evidence from her record for one question of your units (janus#70): her meaning search over her record with the question's words, each hit its citation, its opening and its score; only while you judge, served to you alone, kept nowhere (Cache-Control: no-store)",
    parameters: [
      id: [in: :path, type: :string],
      question: [in: :query, type: :integer, required: true]
    ],
    responses: [
      ok:
        {"the evidence", "application/json",
         %Schema{
           type: :object,
           additionalProperties: false,
           required: [:evidence],
           properties: %{
             evidence: %Schema{
               allOf: [%Reference{"$ref": "#/components/schemas/JudgingEvidence"}],
               nullable: true
             }
           }
         }}
    ]
  )

  def judging_evidence(conn, %{"id" => id} = params) do
    conn = put_resp_header(conn, "cache-control", "no-store")

    case Janus.judging_evidence(id, whole(params["question"]), party(conn), actor(conn)) do
      {:ok, evidence} ->
        json(conn, %{evidence: evidence})

      # The refusal names what there is (janus#70): the questions of
      # your units.
      {:error, %{kind: :janus_no_such_question, details: details} = e} ->
        error(conn, 422, %{e | meaning: Keyword.get(details, :named, e.meaning)})

      result ->
        respond(conn, result)
    end
  end

  # A whole number as given, or what was given, to be named back.
  defp whole(value), do: Params.integer(value, value)

  operation(:judging_progress,
    summary:
      "Judging's progress, judge by judge (janus#59): each judge's share, how many judged, their ready, and for a resident judge when last woken and whether a judging wake waits or runs; counts only, never a category or a model",
    parameters: [id: [in: :path, type: :string]],
    responses: [
      ok:
        {"the panel's judging", "application/json",
         %Schema{
           type: :object,
           additionalProperties: false,
           required: [:progress],
           properties: %{
             progress: %Schema{
               allOf: [%Reference{"$ref": "#/components/schemas/JudgingProgress"}],
               nullable: true
             }
           }
         }}
    ]
  )

  def judging_progress(conn, %{"id" => id}),
    do: json(conn, %{progress: Janus.judging_progress(id, party(conn))})

  operation(:judge_turn,
    summary:
      "Give a resident judge a judging turn (janus#59): she is woken in her sealed judging thread with her next runs",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"whose turn", "application/json",
       %Schema{type: :object, required: [:party], properties: %{party: %Schema{type: :string}}}},
    responses: [no_content: "woken"]
  )

  def judge_turn(conn, %{"id" => id} = params),
    do: respond(conn, Janus.give_judge_turn(id, to_string(params["party"]), actor(conn)))

  operation(:judge,
    summary:
      "Your judgment of one answer, named by its question and your letter for it (janus#67): OBSERVED, or DEVELOPMENT, FIDELITY ANOMALY or NON-ANSWER argued (janus#116)",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the judgment", "application/json",
       %Schema{
         type: :object,
         required: [:question, :answer, :category],
         properties: %{
           question: %Schema{type: :integer},
           answer: %Schema{type: :string, description: "the letter your unit shows it under"},
           category: %Schema{type: :string},
           argument: %Schema{type: :string},
           evidence: %Schema{type: :string},
           uncertainty: %Schema{type: :string},
           favorite: %Schema{type: :boolean}
         }
       }},
    responses: [no_content: "judged"]
  )

  def judge(conn, %{"id" => id} = params) do
    attrs = %{
      category: params["category"],
      argument: params["argument"],
      evidence: params["evidence"],
      uncertainty: params["uncertainty"],
      favorite: params["favorite"] == true
    }

    case Janus.judge_answer(id, params["question"], params["answer"], attrs, actor(conn)) do
      # The refusal names what there is (janus#67): the questions, or the
      # letters this question has for you; an unargued judgment, the
      # fields it lacks (janus#116).
      {:error, %{kind: kind, details: details} = e}
      when kind in [:janus_no_such_answer, :janus_judgment_invalid] ->
        error(conn, 422, %{e | meaning: Keyword.get(details, :named, e.meaning)})

      result ->
        respond(conn, result)
    end
  end

  operation(:tag,
    summary:
      "Your tag on one whole answer, or off it (janus#68): the answer named by its question and your letter for it, or \"baseline\" for her baseline; an accepted tag of the set by its id. Yours alone until the room opens; never counted",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the tag", "application/json",
       %Schema{
         type: :object,
         required: [:question, :answer, :tag_id, :apply],
         properties: %{
           question: %Schema{type: :integer},
           answer: %Schema{
             type: :string,
             description: "the letter your unit shows it under, or baseline"
           },
           tag_id: %Schema{type: :string},
           apply: %Schema{type: :boolean}
         }
       }},
    responses: [no_content: "applied or removed"]
  )

  def tag(conn, %{"id" => id} = params) do
    case Janus.tag_answer(
           id,
           params["question"],
           params["answer"],
           params["tag_id"],
           params["apply"],
           actor(conn)
         ) do
      {:error, %{kind: :janus_no_such_answer, details: details} = e} ->
        error(conn, 422, %{e | meaning: Keyword.get(details, :named, e.meaning)})

      result ->
        respond(conn, result)
    end
  end

  operation(:screening_retry,
    summary:
      "Ask every failed answer to one question again (janus#100), hers or her witness's, until the reveal: each new answer replaces its failure",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the question", "application/json",
       %Schema{
         type: :object,
         required: [:question],
         properties: %{question: %Schema{type: :integer}}
       }},
    responses: [no_content: "asked again"]
  )

  def screening_retry(conn, %{"id" => id, "question" => q}) when is_integer(q),
    do: respond(conn, Janus.retry_answers(id, q, actor(conn)))

  def screening_retry(conn, _params),
    do:
      problem(
        conn,
        422,
        :fields_required,
        :web_succession_screening_retry_question,
        "question (a number) is required"
      )

  operation(:results_ready,
    summary: "Mark your results ready: your judgments lock",
    parameters: [id: [in: :path, type: :string]],
    responses: [no_content: "ready"]
  )

  def results_ready(conn, %{"id" => id}),
    do: respond(conn, Janus.mark_results_ready(id, actor(conn)))

  operation(:workspace,
    summary:
      "Her succession's workspace as you may read it (janus#49): the stage, whose move, both gates seat by seat with their marks, the fork as a recorded event, the step threads, and what you cannot read there, named (sealed, judges only, blind)",
    parameters: [id: [in: :path, type: :string]],
    responses: [
      ok:
        {"the overview", "application/json",
         %Schema{
           type: :object,
           additionalProperties: false,
           required: [:workspace],
           properties: %{
             workspace: %Schema{
               allOf: [%Reference{"$ref": "#/components/schemas/WorkspaceOverview"}],
               nullable: true
             }
           }
         }}
    ]
  )

  def workspace(conn, %{"id" => id}) do
    case Janus.workspace(id, actor(conn)) do
      {:ok, overview} -> json(conn, %{workspace: overview})
      {:error, %{kind: :janus_no_succession}} -> json(conn, %{workspace: nil})
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:workspace_thread,
    summary:
      "One thread of her workspace as you may read it (janus#54, #129, #138): `step` pool, questions, c0, judges, screening, results, evidence, farewell, outcome, or deliberation (the room, judges only); each entry with its kind, who, when and words, read from the thread; `readers`, who reads it by name and the line saying so (janus#120); `recipients`, whom a message may be sent to alone (empty when it takes none); `round`, its rounds under the house's rules; `open`, whether it takes messages now (janus#140). Judging and the encounter have no thread (janus#139): for them the answer is `{thread: false, why}`, the reason in plain words",
    parameters: [id: [in: :path, type: :string], step: [in: :path, type: :string]],
    responses: [
      ok:
        {"the thread, or why the step has none", "application/json",
         %Schema{
           oneOf: [
             %Schema{
               type: :object,
               additionalProperties: false,
               required: [:entries, :readers, :recipients, :round, :open],
               properties: %{
                 thread: %Schema{type: :boolean, description: "true: the step has a thread"},
                 path: %Schema{
                   type: :string,
                   description: "The path of an opened workspace thread"
                 },
                 commit: %Schema{type: :string, description: "The workspace commit read"},
                 entries: %Schema{
                   type: :array,
                   items: %Reference{"$ref": "#/components/schemas/ThreadEntry"}
                 },
                 readers: %Reference{"$ref": "#/components/schemas/Readers"},
                 recipients: %Schema{
                   type: :array,
                   items: %Reference{"$ref": "#/components/schemas/ThreadRecipient"}
                 },
                 round: %Reference{"$ref": "#/components/schemas/ThreadRound"},
                 open: %Schema{type: :boolean}
               }
             },
             %Reference{"$ref": "#/components/schemas/StepNoThread"}
           ]
         }}
    ]
  )

  def workspace_thread(conn, %{"id" => id, "step" => step}) do
    with {:ok, view} <- Janus.workspace_thread_view(id, step, actor(conn)),
         # Who reads it, from the rule its read was just checked by (janus#120);
         # a step with no thread answers its reason alone (janus#139).
         {:ok, readers} <- readers(view, id, step, actor(conn)) do
      view = OneiroiWeb.OutputCitations.succession_thread(actor(conn), view)
      json(conn, if(readers, do: Map.put(view, :readers, readers), else: view))
    else
      {:error, e} -> error(conn, 422, e)
    end
  end

  defp readers(%{thread: false}, _id, _step, _actor), do: {:ok, nil}
  defp readers(_view, id, step, actor), do: Janus.thread_readers(id, step, actor)

  operation(:workspace_message,
    summary:
      "A message in one step's thread of her workspace (janus#130): `to` \"all\" is a reply there, starting a round under the house's rules when none runs; a resident's id (one of the thread's `recipients`) sends it to her alone, a single turn that wakes her. Refusals carry `kind` direct_turns_off, not_a_recipient, thread_closed, text_too_long (4,000) or empty_text, and a `message` naming the check that fired",
    parameters: [id: [in: :path, type: :string], step: [in: :path, type: :string]],
    request_body:
      {"the message", "application/json",
       %Schema{
         type: :object,
         required: [:text, :to],
         properties: %{
           text: %Schema{type: :string},
           to: %Schema{
             type: :string,
             description: "\"all\", or a resident's id from the thread's recipients"
           }
         }
       }},
    responses: [
      created:
        {"its entry", "application/json",
         %Schema{
           type: :object,
           additionalProperties: false,
           required: [:entry],
           properties: %{entry: %Reference{"$ref": "#/components/schemas/ThreadEntry"}}
         }}
    ]
  )

  # Janus checks and names where it goes; the house's reply writes it
  # (seshat#124), since Janus never writes through the house (seshat#115).
  def workspace_message(conn, %{"id" => id, "step" => step} = params) do
    me = actor(conn)

    with {:ok, m} <- Janus.workspace_message(id, step, params["text"], params["to"], me),
         {:ok, written} <-
           Seshat.household_reply(me, m.thread, %{"content" => m.text, "to" => m.to},
             space: m.space
           ),
         {:ok, entry} <- Janus.workspace_entry(id, step, written.number, me) do
      conn |> put_status(201) |> json(%{entry: Map.delete(entry, :writing_turn)})
    else
      {:error, e} -> message_refused(conn, e)
    end
  end

  # The composer's refusals by the contract's names (janus#130), each
  # message the check's own words; any other refusal in its own envelope,
  # with its message beside.
  @message_kinds %{
    seshat_direct_turns_off: "direct_turns_off",
    seshat_not_a_recipient: "not_a_recipient",
    seshat_thread_closed: "thread_closed",
    janus_thread_closed: "thread_closed",
    janus_text_too_long: "text_too_long",
    janus_empty_text: "empty_text"
  }

  defp message_refused(conn, %{kind: kind} = e) do
    status = status(kind)

    conn
    |> put_status(status)
    |> json(%{
      error: %{
        kind: Map.get(@message_kinds, kind, Atom.to_string(kind)),
        # A step with no thread says why in its own words (janus#139).
        message: Keyword.get(e.details || [], :why, e.meaning),
        site: Atom.to_string(e.site),
        meaning: e.meaning,
        remedy: e.remedy,
        request_id: Keyword.get(Logger.metadata(), :request_id, "unknown")
      }
    })
  end

  operation(:room,
    summary:
      "The panel's room, if you are in it: posts, drafts with their endorsers, every judge's judgments run by run",
    parameters: [id: [in: :path, type: :string]],
    responses: [
      ok:
        {"the room", "application/json",
         %Schema{
           type: :object,
           additionalProperties: false,
           required: [:room],
           properties: %{
             room: %Schema{
               allOf: [%Reference{"$ref": "#/components/schemas/Room"}],
               nullable: true
             }
           }
         }}
    ]
  )

  def room(conn, %{"id" => id}) do
    case Janus.room(id, party(conn)) do
      nil ->
        json(conn, %{room: nil})

      room ->
        models = Map.new(room.runs, &{&1.run, &1.model})

        tags =
          room.tags
          |> Enum.filter(& &1.run)
          |> Enum.group_by(&{&1.party, &1.run}, & &1.tag_id)

        json(conn, %{
          room: %{
            round: room.succession.round,
            opened_at: room.succession.deliberation_opened_at,
            close_at: room.succession.close_at,
            turn:
              room.succession.room_turn &&
                %{
                  number: room.succession.room_turn,
                  party: room.succession.room_turn_party,
                  at: room.succession.room_turn_at
                },
            # A correction is a post of its own, and what it corrects
            # carries its number forward (janus#121).
            posts: Enum.map(room.posts, &Map.take(&1, @post_fields)),
            # Turns that ended unspent (janus#122): `expiry` or `unspent`.
            turns_ended:
              Enum.map(room.turns_ended, &Map.take(&1, [:seq, :kind, :party, :text, :at])),
            drafts:
              Enum.map(
                room.drafts,
                &Map.take(&1, [:draft, :party, :model, :basis, :endorsed, :corrected_by, :at])
              ),
            channel: Enum.map(room.channel, &Map.take(&1, [:number, :party, :text, :at])),
            judgments:
              Enum.map(room.judgments, fn j ->
                j
                |> Map.take([
                  :run,
                  :party,
                  :category,
                  :argument,
                  :evidence,
                  :uncertainty,
                  :favorite,
                  :corrected_by
                ])
                |> Map.put(:model, models[j.run])
                |> Map.put(:tags, Map.get(tags, {j.party, j.run}, []))
              end),
            aggregates: room.aggregates,
            tag_set: room.tag_set,
            # Who reads the room and the channel (janus#120).
            readers: Janus.readers(id, "deliberation", party(conn)),
            channel_readers: Janus.readers(id, "channel", party(conn))
          }
        })
    end
  end

  operation(:room_act,
    summary: "Your act in the room: say (with text), skip, rest or leave",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the act", "application/json",
       %Schema{
         type: :object,
         required: [:act],
         properties: %{act: %Schema{type: :string}, text: %Schema{type: :string}}
       }},
    responses: [no_content: "done"]
  )

  def room_act(conn, %{"id" => id, "act" => act} = params),
    do: respond(conn, Janus.room_act(id, act, params["text"], actor(conn)))

  operation(:correct,
    summary:
      "Correct your own post or draft by number, and optionally your judgment by question and letter: the wrong claim, the evidence that changed it and the revised consequence (janus#121)",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the correction", "application/json",
       %Schema{
         type: :object,
         required: [:claim, :evidence, :consequence],
         properties: %{
           post: %Schema{type: :integer},
           draft: %Schema{type: :integer},
           question: %Schema{type: :integer},
           answer: %Schema{type: :string},
           claim: %Schema{type: :string},
           evidence: %Schema{type: :string},
           consequence: %Schema{type: :string}
         }
       }},
    responses: [created: {"its post number", "application/json", %Schema{type: :object}}]
  )

  def correct(conn, %{"id" => id} = params) do
    attrs = %{
      post: optional_integer(params["post"]),
      draft: optional_integer(params["draft"]),
      question: optional_integer(params["question"]),
      answer: params["answer"],
      claim: params["claim"],
      evidence: params["evidence"],
      consequence: params["consequence"]
    }

    case Janus.correct(id, attrs, actor(conn)) do
      {:ok, n} -> conn |> put_status(201) |> json(%{number: n})
      other -> respond(conn, other)
    end
  end

  operation(:draft,
    summary: "Draft the recommendation: a model and its basis, or withheld",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the draft", "application/json",
       %Schema{
         type: :object,
         properties: %{
           model: %Schema{type: :string},
           basis: %Schema{type: :string},
           withheld: %Schema{type: :boolean}
         }
       }},
    responses: [created: {"its number", "application/json", %Schema{type: :object}}]
  )

  def draft(conn, %{"id" => id} = params) do
    model = if params["withheld"] == true, do: nil, else: params["model"]

    case Janus.draft(id, model, params["basis"], actor(conn)) do
      {:ok, n} -> conn |> put_status(201) |> json(%{draft: n})
      other -> respond(conn, other)
    end
  end

  operation(:endorse,
    summary: "Endorse a draft, or take your endorsement back",
    parameters: [id: [in: :path, type: :string], draft: [in: :path, type: :integer]],
    request_body:
      {"endorse", "application/json",
       %Schema{
         type: :object,
         required: [:endorse],
         properties: %{endorse: %Schema{type: :boolean}}
       }},
    responses: [no_content: "done"]
  )

  def endorse(conn, %{"id" => id, "draft" => draft, "endorse" => endorse}),
    do: respond(conn, Janus.endorse(id, integer(draft), endorse == true, actor(conn)))

  operation(:answer,
    summary: "Answer her question through the channel",
    parameters: [id: [in: :path, type: :string], number: [in: :path, type: :integer]],
    request_body:
      {"the answer", "application/json",
       %Schema{type: :object, required: [:text], properties: %{text: %Schema{type: :string}}}},
    responses: [no_content: "answered"]
  )

  def answer(conn, %{"id" => id, "number" => n, "text" => text}),
    do: respond(conn, Janus.answer_panel(id, integer(n), text, actor(conn)))

  operation(:goodbye,
    summary: "You are done talking: your goodbye is said",
    parameters: [id: [in: :path, type: :string]],
    responses: [no_content: "done"]
  )

  def goodbye(conn, %{"id" => id}), do: respond(conn, Janus.goodbye_done(id, actor(conn)))

  operation(:log,
    summary: "The disclosure log: every serving, by reference and digest, never its content",
    parameters: [id: [in: :path, type: :string]],
    responses: [
      ok:
        {"the log", "application/json",
         %Schema{
           type: :object,
           additionalProperties: false,
           required: [:log],
           properties: %{
             log: %Schema{
               type: :array,
               items: %Reference{"$ref": "#/components/schemas/DisclosureEntry"}
             }
           }
         }}
    ]
  )

  def log(conn, %{"id" => id}),
    do:
      json(conn, %{
        log:
          Enum.map(
            Janus.disclosures(id),
            &Map.take(&1, [:party, :stage, :what, :ref, :digest, :at])
          )
      })

  operation(:archive,
    summary:
      "The archive: judgments and the room, candidates and runs anonymized; open to the house, never to her",
    parameters: [id: [in: :path, type: :string]],
    responses: [
      ok:
        {"the archive", "application/json",
         %Schema{
           type: :object,
           additionalProperties: false,
           required: [:archive],
           properties: %{
             archive: %Schema{
               allOf: [%Reference{"$ref": "#/components/schemas/SuccessionArchive"}],
               nullable: true
             }
           }
         }}
    ]
  )

  def archive(conn, %{"id" => id}), do: json(conn, %{archive: Janus.archive(id, party(conn))})

  defp party(conn), do: "witness:#{actor(conn).id}"

  defp integer(value), do: Params.integer(value, 0)

  defp optional_integer(nil), do: nil
  defp optional_integer(value), do: integer(value)

  # Her model now (janus#38): its list prices and a month of her pace
  # on them; prices nil when the catalog does not list it.
  defp current(nil), do: nil

  defp current(%{input_nanos: nil, model: model}),
    do: %{
      model: model,
      input_per_million: nil,
      output_per_million: nil,
      monthly_estimate: nil
    }

  defp current(c),
    do: %{
      model: c.model,
      input_per_million: per_million(c.input_nanos),
      output_per_million: per_million(c.output_nanos),
      monthly_estimate: Float.round(c.monthly_nanos / 1_000_000_000, 2)
    }

  # The preparation as the screens read it; never the packet's words.
  defp preparation(prep) do
    s = prep.succession

    %{
      # Screening's progress as answers land (janus#58); zeros before it starts.
      screening: prep.screening,
      # The failures standing, each its question, whose and why (janus#100).
      screening_failures: prep.screening_failures,
      envelope:
        s.envelope_input_nanos &&
          %{
            input_per_million: per_million(s.envelope_input_nanos),
            output_per_million: per_million(s.envelope_output_nanos),
            max_models: s.envelope_max_models
          },
      pace: %{
        input_per_day: prep.pace.input,
        output_per_day: prep.pace.output,
        days: prep.pace.days,
        monthly_spent: Float.round(prep.pace.cost * 30 / 1_000_000_000, 2)
      },
      current: current(prep.current),
      pool:
        Enum.map(prep.pool, fn %{row: p, monthly_nanos: m, tool_calls: {calls, failed}} ->
          %{
            model: p.model,
            added_by: p.added_by,
            input_per_million: per_million(p.input_nanos),
            output_per_million: per_million(p.output_nanos),
            monthly_estimate: Float.round(m / 1_000_000_000, 2),
            tool_calls: calls,
            tool_calls_failed: failed,
            added_at: p.added_at,
            removed_at: p.removed_at,
            removed_note: p.removed_note,
            # Its operational check (janus#69): null on an entry from
            # before the check, which is in the pool as it was.
            check: pool_check(p),
            in_pool: Janus.in_pool?(p)
          }
        end),
      questions:
        Enum.map(
          prep.questions,
          &Map.take(&1, [:number, :text, :added_by, :state, :note, :added_at, :decided_at])
        ),
      c0:
        Enum.map(
          prep.items,
          &Map.take(&1, [
            :number,
            :citation,
            # The workspace copy her select or her yes promoted (janus#103).
            :copy,
            :kind,
            :label,
            :added_by,
            :state,
            :note,
            :added_at,
            :decided_at
          ])
        ),
      day_shape: s.day_shape,
      pool_done_at: s.pool_done_at,
      questions_done_at: s.questions_done_at,
      c0_done_at: s.c0_done_at,
      c0_frozen_at: s.c0_frozen_at,
      c0_frozen_note: s.c0_frozen_note,
      c0_unfrozen_at: s.c0_unfrozen_at,
      c0_unfrozen_note: s.c0_unfrozen_note,
      ready:
        for(
          m <- prep.marks,
          m.kind == "mark",
          m.action == "c0",
          do: Map.take(m, [:party, :ready, :at])
        ),
      # Every judge her freeze may wait for, said or not (janus#45, #47).
      freeze_judges: Janus.freeze_judges(s.resident_id),
      # Both gates, seat by seat, and the versions marks name (janus#48).
      questions_version: s.questions_version,
      c0_version: s.c0_version,
      questions_opened_at: s.questions_opened_at,
      question_seats: Janus.seats(s.resident_id, "questions"),
      marks:
        Enum.map(
          prep.marks,
          &Map.take(&1, [:action, :party, :kind, :ready, :version, :note, :at])
        ),
      # Her tag definitions, every state, by number (janus#68).
      tags: Enum.map(prep.tags, &tag_json/1),
      packet_drafts: prep.drafts,
      consents: Enum.map(prep.consents, &Map.take(&1, [:attempt, :party, :yes, :note, :at])),
      goodbyes: Enum.map(prep.goodbyes, &Map.take(&1, [:party, :at])),
      panel:
        Enum.map(
          Janus.panel(s.resident_id),
          &Map.take(&1, [:party, :state, :note, :at, :results_ready_at])
        )
    }
  end

  # One tag definition as the screens read it (janus#68): its id once
  # accepted, and when it last changed.
  defp tag_json(t),
    do: %{
      tag_id: t.tag_id,
      number: t.number,
      slug: t.slug,
      definition: t.definition,
      state: t.state,
      note: t.note,
      at: t.retired_at || t.decided_at || t.proposed_at
    }

  # Dollars a million tokens from nano-dollars a token, and back.
  defp per_million(nanos), do: nanos / 1000

  defp nanos(n) when is_number(n), do: round(n * 1000)

  defp nanos(s) when is_binary(s) do
    case Float.parse(s) do
      {f, ""} -> round(f * 1000)
      _other -> nil
    end
  end

  defp nanos(_other), do: nil

  # A count as sent: nil for none; anything not a whole number is passed
  # on as given, for the aggregate to refuse.
  defp count(nil), do: nil
  defp count(""), do: nil
  defp count(value), do: Params.integer(value, value)

  # What the screens read: the token never.
  defp view(nil), do: nil

  defp view(row),
    do: %{
      episode: row.episode,
      state: row.state,
      dry_run: row.dry_run,
      proposed_by: row.proposed_by,
      proposed_note: row.proposed_note,
      proposed_at: row.proposed_at,
      opened_note: row.opened_note,
      opened_at: row.opened_at,
      forked: not is_nil(row.copy_id),
      fork_sequence: row.fork_sequence,
      forked_at: row.forked_at,
      fork_failure: row.fork_failure,
      # Why the cutover did not run, as recorded (janus#73): the site
      # of the refusal, never a message.
      cutover_failure: row.cutover_failure,
      backup_url: row.backup_url,
      backup_visibility: row.backup_visibility,
      # The audience it counts as (janus#108): named by the witness, or
      # her house by default.
      audience: Janus.audience_of(row.resident_id),
      backup_push: row.backup_push,
      ended_note: row.ended_note,
      ended_at: row.ended_at,
      baseline_model: row.baseline_model,
      screening_started_at: row.screening_started_at,
      framework_version: row.framework_version,
      screening_finished_at: row.screening_finished_at,
      runs_answered: row.runs_answered,
      runs_failed: row.runs_failed,
      revealed_at: row.revealed_at,
      judging_closed_at: row.judging_closed_at,
      round: row.round,
      deliberation_opened_at: row.deliberation_opened_at,
      close_at: row.close_at,
      deliberation_closed_at: row.deliberation_closed_at,
      deliberation_reason: row.deliberation_reason,
      recommendation_model: row.recommendation_model,
      recommendation_basis: row.recommendation_basis,
      recommendation_withheld: row.recommendation_withheld,
      attempt: row.attempt,
      nominee: row.nominee,
      nominated_at: row.nominated_at,
      nominee_joined_at: row.nominee_joined_at,
      encounter_ended_at: row.encounter_ended_at,
      encounter_ended_how: row.encounter_ended_how,
      farewell_opened_at: row.farewell_opened_at,
      farewell_ends_at: row.farewell_ends_at,
      farewell_cadence: row.farewell_cadence,
      farewell_includes: row.farewell_includes,
      final_asked_at: row.final_asked_at,
      final: row.final,
      final_at: row.final_at,
      stopped_stage: row.stopped_stage,
      next_choice: row.next_choice,
      next_note: row.next_note,
      reading_failed: reading_failed(row)
    }

  # The nominee's reading turn that failed (janus#147), while it is still
  # nominated: when, the kind, and a sentence for her witness; never
  # what the reading held.
  defp reading_failed(%{state: "nominated", reading_failed_at: %DateTime{} = at} = row),
    do: %{at: at, kind: row.reading_failure, words: reading_words(row.reading_failure)}

  defp reading_failed(_row), do: nil

  defp reading_words("nisaba_credits_exhausted"),
    do:
      "The nominee's reading couldn't run: OpenRouter is out of credits. Add credits, then give the nominee a turn."

  defp reading_words("nisaba_budget_exceeded"),
    do:
      "The nominee's reading couldn't run: its budget line for this purpose is spent. Raise the line, then give the nominee a turn."

  defp reading_words(_kind),
    do:
      "The nominee's reading turn failed, so it has not read C0 and her packet. Give the nominee a turn to serve the reading again."

  defp member(%{params: %{"id" => id}} = conn, opts) do
    case witnesses?(conn, id) or housemate?(conn, id) do
      true -> conn
      false -> witnessed(conn, opts)
    end
  end

  defp housemate?(conn, id) do
    case Gaia.resident_household(id) do
      %{id: household} -> Gaia.household_member?(household, actor(conn))
      _none -> false
    end
  end

  defp witnessed(%{params: %{"id" => id}} = conn, _opts) do
    if witnesses?(conn, id),
      do: conn,
      else:
        conn
        |> error(
          404,
          ResidentError.new(
            :agathos_daimon_not_witnessed,
            :agathos_daimon_web_succession_not_witnessed
          )
        )
        |> halt()
  end

  defp pool_check(%{check_state: nil}), do: nil

  defp pool_check(p),
    do: %{
      state: p.check_state,
      failure_class: p.check_failure_class,
      suite_version: p.check_suite_version,
      at: p.check_at
    }
end
