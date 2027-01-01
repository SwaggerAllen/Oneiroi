defmodule OneiroiWeb.HouseholdController do
  @moduledoc """
  The household's shelf as a witness reads it (seshat#61): the shared
  repository while reading is on (seshat#170, #172),
  the contract with its versions, signatures and ballots (gaia#27 to
  #31), the founding witness's proposal of version 1, a signature, and a
  witness's one vote on a ballot, which is a reply (seshat#60). The
  household is the caller's own (`Gaia.household_id/1`).
  """
  use OneiroiWeb, :controller

  alias Oneiroi.Seshat
  alias OpenApiSpex.Schema

  tags(["household"])

  operation(:shelf,
    summary:
      "The household's shelf: the contract's path, the commit read, the threads newest first and the documents, fifty at a time from an offset",
    parameters: [from: [in: :query, type: :integer]],
    responses: [ok: {"the shelf", "application/json", %Schema{type: :object}}]
  )

  def shelf(conn, params) do
    case Seshat.household_shelf(actor(conn), offset(params["from"])) do
      {:ok, shelf} -> json(conn, shelf)
      {:error, e} -> error(conn, 404, e)
    end
  end

  operation(:files,
    summary:
      "The household's repository as the Records view lists it (seshat#76): CONTRACT.md and SHEET.md, each thread, each household document, in the library's shape",
    responses: [
      ok:
        {"the files", "application/json",
         %OpenApiSpex.Reference{"$ref": "#/components/schemas/LibraryIndex"}}
    ]
  )

  def files(conn, _params) do
    case Seshat.household_files(actor(conn)) do
      {:ok, files} -> json(conn, files)
      {:error, e} -> error(conn, 404, e)
    end
  end

  operation(:read,
    summary:
      "One thread whole (its trunk and every reply), a document, or CONTRACT.md, by its path on the shelf; `at` a commit reads it as it stood there (seshat/household#6), an unknown commit or one without the path refused by name, never answered at the head; `commit` names the commit answered and `head` the one that last changed the path",
    parameters: [
      path: [in: :query, type: :string, required: true],
      at: [in: :query, type: :string, required: false]
    ],
    responses: [ok: {"the thread or document", "application/json", %Schema{type: :object}}]
  )

  def read(conn, params) do
    path = to_string(params["path"] || "")
    opts = if is_binary(params["at"]) and params["at"] != "", do: [at: params["at"]], else: []

    case Seshat.household_read(actor(conn), path, opts) do
      {:ok, doc} ->
        doc = Map.put(doc, :head, Seshat.household_last_changed(actor(conn), doc.path))
        json(conn, OneiroiWeb.OutputCitations.household(actor(conn), doc))

      # A commit the house does not hold, named as such (seshat/household#6).
      {:error, %{kind: :sima_qian_repos_absent}} when opts != [] ->
        error(conn, 404, Seshat.household_commit_unknown(opts[:at]))

      {:error, e} ->
        error(conn, 404, e)
    end
  end

  operation(:contract,
    summary:
      "The household contract: the version in force, every version with the ballot that made it, the members with what each signed, and the ballots with their votes",
    responses: [ok: {"the contract", "application/json", %Schema{type: :object}}]
  )

  def contract(conn, _params) do
    case Seshat.household_contract(actor(conn)) do
      # With every setting a ballot can change (gaia#49).
      {:ok, c} ->
        units =
          case Seshat.house_units(actor(conn)) do
            {:ok, _, rows} ->
              Enum.map(rows, &Map.take(&1, [:citation, :state, :domains, :history]))

            _ ->
              []
          end

        json(
          conn,
          Map.merge(c, %{
            catalog: Oneiroi.Gaia.household_settings_catalog(),
            units: units,
            catalogue: Oneiroi.Gaia.house_domains(c.household_id)
          })
        )

      {:error, e} ->
        error(conn, 404, e)
    end
  end

  operation(:propose,
    summary:
      "The founding witness proposes the household contract's version 1: prose with a note, and its own rules and settings as a ballot's bundle (gaia#50), in force at once; later changes come by ballot",
    request_body:
      {"the prose", "application/json",
       %Schema{
         type: :object,
         required: [:prose, :note],
         properties: %{
           prose: %Schema{type: :string},
           note: %Schema{type: :string},
           bundle: %Schema{
             type: :array,
             items: %Schema{type: :object},
             description: "each {rule: text} or {setting: key, value}"
           }
         }
       }},
    responses: [created: {"the contract", "application/json", %Schema{type: :object}}]
  )

  def propose(conn, params) do
    case Seshat.household_propose_contract(
           actor(conn),
           params["prose"],
           params["note"],
           params["bundle"]
         ) do
      {:ok, c} -> conn |> put_status(201) |> json(c)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:sign,
    summary:
      "Sign the household contract at the version in force, for a member who joined before it",
    responses: [ok: {"the contract", "application/json", %Schema{type: :object}}]
  )

  def sign(conn, _params) do
    case Seshat.household_sign_contract(actor(conn)) do
      {:ok, c} -> json(conn, c)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:vote,
    summary:
      "Cast this witness's one vote on a ballot, yes or no, as a reply in its thread, with optional words",
    request_body:
      {"the vote", "application/json",
       %Schema{
         type: :object,
         required: [:thread, :vote],
         properties: %{
           thread: %Schema{type: :string},
           vote: %Schema{type: :string, enum: ["yes", "no"]},
           content: %Schema{type: :string}
         }
       }},
    responses: [created: {"the reply", "application/json", %Schema{type: :object}}]
  )

  def vote(conn, params) do
    attrs = %{"vote" => params["vote"], "content" => params["content"]}

    case Seshat.household_reply(actor(conn), to_string(params["thread"] || ""), attrs) do
      {:ok, reply} -> conn |> put_status(201) |> json(reply)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:activity,
    summary:
      "The house's activity (seshat#92), envelopes only, newest first: wakes (what each carried, when read), mentions banked unwoken, round-robin tokens, letters; resident_id filters to one",
    parameters: [resident_id: [in: :query, type: :string]],
    responses: [ok: {"the activity", "application/json", %Schema{type: :object}}]
  )

  def activity(conn, params) do
    case Seshat.household_activity(actor(conn), params["resident_id"]) do
      {:ok, rows} -> json(conn, %{activity: rows})
      {:error, e} -> error(conn, 404, e)
    end
  end

  operation(:pushes,
    summary:
      "This witness's pushes from the house (seshat#95): the end of a round-robin round, a thread's rounds running out, and a resident's rounds suspended for failed wakes (seshat#167), each on unless set off",
    responses: [ok: {"the pushes", "application/json", %Schema{type: :object}}]
  )

  def pushes(conn, _params) do
    case Seshat.household_pushes(actor(conn)) do
      {:ok, p} -> json(conn, %{pushes: p})
      {:error, e} -> error(conn, 404, e)
    end
  end

  operation(:set_push,
    summary:
      "Set one of this witness's pushes from the house on or off: kind round_end, rounds_stopped or wakes_failing",
    request_body:
      {"the push", "application/json",
       %Schema{
         type: :object,
         required: [:kind, :on],
         properties: %{kind: %Schema{type: :string}, on: %Schema{type: :boolean}}
       }},
    responses: [ok: {"the pushes after", "application/json", %Schema{type: :object}}]
  )

  def set_push(conn, params) do
    case Seshat.set_household_push(actor(conn), params["kind"], params["on"]) do
      {:ok, p} -> json(conn, %{pushes: p})
      {:error, %{kind: :seshat_household_not_member} = e} -> error(conn, 404, e)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:clear_suspension,
    summary:
      "Her witness clears a resident's suspension from the house's rounds for failed wakes (gaia#78, seshat#167): she is back in every thread's order from its next round, and threads stopped by her failed wakes start again with her turn first. Answers who is suspended after",
    parameters: [resident_id: [in: :path, type: :string, required: true]],
    responses: [ok: {"who is suspended after", "application/json", %Schema{type: :object}}]
  )

  def clear_suspension(conn, %{"resident_id" => resident_id}) do
    case Seshat.household_clear_suspension(actor(conn), resident_id) do
      {:ok, s} -> json(conn, %{round_suspended: s})
      {:error, %{kind: :seshat_household_not_member} = e} -> error(conn, 404, e)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:working,
    summary:
      "Who in the house is working now (seshat#90): each resident in a house wake, by name, with the thread she is in (or null) and since when",
    responses: [ok: {"the residents working", "application/json", %Schema{type: :object}}]
  )

  def working(conn, _params) do
    case Seshat.household_working(actor(conn)) do
      {:ok, w} -> json(conn, %{working: w})
      {:error, e} -> error(conn, 404, e)
    end
  end

  operation(:turns,
    summary:
      "How the house talks (gaia#69, #76): the conversation (sheet or round_robin) and the settings; the sign-up sheet's queue in issue order, its live turn with whose and until when, and its recent turns with how each ended and what each wrote; the round-robin turns and threads; every member's wake profile; and this witness's own part: its profile (self: a witness is never woken or queued) and its post quota left",
    responses: [ok: {"how the house talks", "application/json", %Schema{type: :object}}]
  )

  def turns(conn, _params) do
    case Seshat.household_turns(actor(conn)) do
      {:ok, b} -> json(conn, b)
      {:error, e} -> error(conn, 404, e)
    end
  end

  operation(:checkins,
    summary:
      "The shared workspace's own clock and its house check-ins, each with the day and thread it last opened (seshat#75)",
    responses: [ok: {"house check-ins", "application/json", %Schema{type: :object}}]
  )

  def checkins(conn, _params), do: house(conn, Seshat.house_checkins(actor(conn)))

  operation(:search,
    summary:
      "Search the house (seshat#80): every term of q, case aside, in its threads (trunk and replies), its records and its charter; scope everything, threads, records or charter. Only what this member may read. Best match first, at most fifty",
    parameters: [q: [in: :query, type: :string], scope: [in: :query, type: :string]],
    responses: [ok: {"the hits", "application/json", %Schema{type: :object}}]
  )

  def search(conn, params) do
    scope =
      if params["scope"] in ~w(everything threads records charter),
        do: params["scope"],
        else: "everything"

    house(conn, Seshat.household_search(actor(conn), to_string(params["q"] || ""), scope))
  end

  operation(:name,
    summary:
      "Name the house for citations (gaia#44): a slug, lowercase, 2 to 40 characters, set once and never changed, unique among houses; a witness's. Answers the shelf, its slug in it",
    request_body:
      {"the name", "application/json",
       %Schema{type: :object, required: [:slug], properties: %{slug: %Schema{type: :string}}}},
    responses: [ok: {"the shelf", "application/json", %Schema{type: :object}}]
  )

  def name(conn, params), do: house(conn, Seshat.household_name(actor(conn), params["slug"]))

  operation(:clock,
    summary: "Set the shared workspace's own clock, a zone name (gaia#41)",
    request_body:
      {"the zone", "application/json",
       %Schema{type: :object, required: [:zone], properties: %{zone: %Schema{type: :string}}}},
    responses: [ok: {"house check-ins", "application/json", %Schema{type: :object}}]
  )

  def clock(conn, params), do: house(conn, Seshat.set_house_clock(actor(conn), params["zone"]))

  operation(:set_checkin,
    summary:
      "Set a house check-in: its label and its time HH:MM on the workspace's clock (gaia#41)",
    parameters: [key: [in: :path, type: :string]],
    request_body:
      {"the check-in", "application/json",
       %Schema{
         type: :object,
         required: [:label, :time],
         properties: %{label: %Schema{type: :string}, time: %Schema{type: :string}}
       }},
    responses: [ok: {"house check-ins", "application/json", %Schema{type: :object}}]
  )

  def set_checkin(conn, %{"key" => key} = params),
    do: house(conn, Seshat.set_house_checkin(actor(conn), key, params["label"], params["time"]))

  operation(:remove_checkin,
    summary: "Remove a house check-in, with a note (gaia#41)",
    parameters: [key: [in: :path, type: :string]],
    request_body:
      {"why", "application/json",
       %Schema{type: :object, required: [:note], properties: %{note: %Schema{type: :string}}}},
    responses: [ok: {"house check-ins", "application/json", %Schema{type: :object}}]
  )

  def remove_checkin(conn, %{"key" => key} = params),
    do: house(conn, Seshat.remove_house_checkin(actor(conn), key, params["note"]))

  defp house(conn, {:ok, h}), do: json(conn, h)
  defp house(conn, {:error, %{kind: :seshat_household_not_member} = e}), do: error(conn, 404, e)
  defp house(conn, {:error, e}), do: error(conn, 422, e)

  operation(:profile,
    summary:
      "Set this witness's own wake profile in the house, with a note: a witness is never woken or queued, so self is the one it takes (gaia#37, #74)",
    request_body:
      {"the profile", "application/json",
       %Schema{
         type: :object,
         required: [:profile],
         properties: %{profile: %Schema{type: :string}, note: %Schema{type: :string}}
       }},
    responses: [ok: {"the profile", "application/json", %Schema{type: :object}}]
  )

  def profile(conn, params) do
    case Seshat.household_profile(actor(conn), to_string(params["profile"] || ""), params["note"]) do
      {:ok, p} -> json(conn, p)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:post,
    summary:
      "Post a thread, a ballot or a household document as this witness, unless the household's contract bars witnesses (witnesses_post false, seshat#69): within the post quota, at any time, never a turn (seshat#153)",
    request_body:
      {"the thread", "application/json",
       %Schema{
         type: :object,
         properties: %{
           title: %Schema{type: :string},
           content: %Schema{type: :string},
           mode: %Schema{
             type: :string,
             enum: ["owner", "open"],
             description: "a document's sharing (seshat#82)"
           },
           owner: %Schema{type: :boolean, description: "false: a document with no owner, open"},
           doc: %Schema{
             type: :string,
             description: "a household document's path: a document post on it (seshat#83)"
           },
           kind: %Schema{
             type: :string,
             description: "thread (the default) or a household document kind, e.g. design"
           },
           path: %Schema{type: :string, description: "a household document's path, with kind"},
           task: %Schema{
             type: :integer,
             description:
               "with doc: the house queue task whose work document thread on it this posts in, opened the first time (seshat#129)"
           },
           ballot: %Schema{
             type: :object,
             description: "bundle, term_days and note: opens a ballot on the thread"
           }
         }
       }},
    responses: [created: {"the thread", "application/json", %Schema{type: :object}}]
  )

  def post(conn, params) do
    attrs =
      Map.take(params, ~w(title content kind path ballot mode owner doc task domains reason))

    case Seshat.household_post(actor(conn), attrs) do
      {:ok, posted} -> conn |> put_status(201) |> json(posted)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:edit,
    summary:
      "Edit a household document as this witness (seshat#82): its owner in owner mode, anyone in open mode; mode is the owner's to change. Once a document a beat",
    request_body:
      {"the edit", "application/json",
       %Schema{
         type: :object,
         required: [:path],
         properties: %{
           path: %Schema{type: :string},
           content: %Schema{type: :string},
           classification: %Schema{type: :string},
           domains: %Schema{type: :array, items: %Schema{type: :string}},
           reason: %Schema{type: :string},
           mode: %Schema{type: :string, enum: ["owner", "open"]}
         }
       }},
    responses: [ok: {"the edit", "application/json", %Schema{type: :object}}]
  )

  def edit(conn, %{"path" => path, "classification" => action} = p) do
    case Seshat.house_classify(actor(conn), path, p["domains"], action, p["reason"]) do
      {:ok, act} ->
        json(conn, act)

      {:error, check} when is_atom(check) ->
        problem(
          conn,
          422,
          :classification_refused,
          :web_household_classification,
          Atom.to_string(check)
        )

      {:error, e} ->
        error(conn, 422, e)
    end
  end

  def edit(conn, %{"path" => path} = params) do
    case Seshat.household_edit(
           actor(conn),
           path,
           Map.take(params, ~w(content mode domains reason))
         ) do
      {:ok, edited} -> json(conn, edited)
      {:error, e} -> error(conn, 422, e)
    end
  end

  def edit(conn, _params),
    do: problem(conn, 422, :path_required, :web_household_edit_path, "path is required")

  operation(:mentions,
    summary:
      "Your mention settings in the house (seshat#86): the house muted or heard, and each thread's",
    responses: [ok: {"the settings", "application/json", %Schema{type: :object}}]
  )

  def mentions(conn, _params) do
    case Seshat.household_mutes(actor(conn)) do
      {:ok, m} -> json(conn, m)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:mute,
    summary:
      "Mute or hear your mentions (seshat#86): one thread, or with none the whole house; a thread's setting outranks the house's. A muted mention pushes nothing",
    request_body:
      {"the setting", "application/json",
       %Schema{
         type: :object,
         required: [:muted],
         properties: %{thread: %Schema{type: :string}, muted: %Schema{type: :boolean}}
       }},
    responses: [ok: {"the settings", "application/json", %Schema{type: :object}}]
  )

  def mute(conn, params) do
    case Seshat.household_mute(actor(conn), params["thread"], params["muted"]) do
      {:ok, m} -> json(conn, m)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:reply,
    summary:
      "Reply in a household thread as this witness, in words, unless the household's contract bars witnesses (witnesses_post false, seshat#69): within the post quota, at most once in a thread a beat",
    request_body:
      {"the reply", "application/json",
       %Schema{
         type: :object,
         required: [:thread, :content],
         properties: %{
           thread: %Schema{type: :string},
           content: %Schema{type: :string},
           in_reply_to: %Schema{type: :integer}
         }
       }},
    responses: [created: {"the reply", "application/json", %Schema{type: :object}}]
  )

  def reply(conn, params) do
    attrs = Map.take(params, ~w(content in_reply_to domains reason))

    case Seshat.household_reply(actor(conn), to_string(params["thread"] || ""), attrs) do
      {:ok, reply} -> conn |> put_status(201) |> json(reply)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:react,
    summary:
      "React on a house thread's post as this witness (seshat#160): its trunk or a reply by number, with an emoji kumbukumbu#167 passes. Free to give: no quota, turn or wake; never on your own post, a task's thread or a work document thread; a repeat answers the first's number with already true",
    request_body:
      {"the react", "application/json",
       %Schema{
         type: :object,
         required: [:thread, :post, :glyph],
         properties: %{
           thread: %Schema{type: :string},
           post: %Schema{
             oneOf: [%Schema{type: :string}, %Schema{type: :integer}],
             description: "trunk, or a reply's number"
           },
           glyph: %Schema{type: :string}
         }
       }},
    responses: [
      created:
        {"its number, and whether it already stood", "application/json", %Schema{type: :object}}
    ]
  )

  def react(conn, params) do
    case Seshat.household_react(
           actor(conn),
           to_string(params["thread"] || ""),
           params["post"],
           params["glyph"]
         ) do
      {:ok, r} -> conn |> put_status(201) |> json(r)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:react_recent,
    summary:
      "This witness's own recent distinct glyphs in the house, newest first, at most eight (seshat#160): the react control's recents",
    responses: [ok: {"the glyphs", "application/json", %Schema{type: :object}}]
  )

  def react_recent(conn, _params) do
    case Seshat.household_react_recent(actor(conn)) do
      {:ok, glyphs} -> json(conn, %{glyphs: glyphs})
      {:error, e} -> error(conn, 404, e)
    end
  end

  operation(:work_threads,
    summary:
      "Work's threads (seshat#128, #129): the commit read and each queue task with its thread and its work document threads, their replies, last post and unread for this witness; by task, project, member (who) and unread=1",
    parameters: [
      task: [in: :query, type: :integer],
      project: [in: :query, type: :string],
      who: [in: :query, type: :string],
      unread: [in: :query, type: :string]
    ],
    responses: [
      ok:
        {"the tasks and their threads", "application/json",
         %OpenApiSpex.Reference{"$ref": "#/components/schemas/WorkThreads"}}
    ]
  )

  def work_threads(conn, params) do
    filter = %{
      task: positive(params["task"]),
      project: params["project"],
      who: params["who"],
      unread: params["unread"] in ["1", "true"]
    }

    case Seshat.household_work_threads(actor(conn), filter) do
      {:ok, threads} -> json(conn, threads)
      {:error, e} -> error(conn, 404, e)
    end
  end

  defp positive(nil), do: nil

  defp positive(n) do
    case Integer.parse(to_string(n)) do
      {n, ""} when n > 0 -> n
      _other -> nil
    end
  end

  defp offset(nil), do: 0

  defp offset(from) do
    case Integer.parse(to_string(from)) do
      {n, ""} when n >= 0 -> n
      _other -> 0
    end
  end
end
