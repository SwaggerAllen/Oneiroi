defmodule OneiroiWeb.ScheduleController do
  use OneiroiWeb, :controller

  alias Oneiroi.Sunna
  alias OneiroiWeb.Params
  alias OpenApiSpex.{Reference, Schema}

  tags(["schedule"])

  plug(OneiroiWeb.Plugs.Witnessed, site: :agathos_daimon_web_schedule_not_witnessed)

  @checkin_body {"check-in", "application/json",
                 %Schema{
                   type: :object,
                   required: [:label, :time],
                   properties: %{
                     label: %Schema{type: :string},
                     time: %Schema{type: :string, description: "HH:MM in the resident's zone"},
                     parts: %Schema{
                       type: :array,
                       items: %Schema{type: :string},
                       description:
                         "the catalog's keys the note carries (sunna#28); left out keeps what it had"
                     },
                     prompt: %Schema{
                       type: :string,
                       description:
                         "the witness's own words, at most 4,000 characters; empty clears, left out keeps"
                     }
                   }
                 }}

  @date_body {"date", "application/json",
              %Schema{
                type: :object,
                required: [:title, :on, :kind],
                properties: %{
                  title: %Schema{type: :string},
                  on: %Schema{type: :string, format: :"date-time"},
                  kind: %Schema{type: :string, enum: ~w(deadline anniversary window recurring)}
                }
              }}

  operation(:today,
    summary:
      "Today in the resident's zone: check-ins with today's firings, the last and the next, free time, quiet hours, the dates with their countdowns derived now",
    parameters: [id: [in: :path, type: :string]],
    responses: [
      ok: {"today", "application/json", %Reference{"$ref": "#/components/schemas/ScheduleToday"}}
    ]
  )

  def today(conn, %{"id" => id}),
    do:
      json(
        conn,
        id
        |> Sunna.today()
        |> today_json()
        |> Map.put(
          :free_time_once,
          Enum.map(
            Sunna.free_time_once(id),
            &%{
              day: &1.day,
              time: &1.time,
              added_by: &1.added_by,
              surface_additions: &1.surface_additions
            }
          )
        )
      )

  operation(:add_free_time_once,
    summary:
      "Add a one-off free-time slot (sunna#45): `time` (HH:MM, her zone) today, or on `day` (YYYY-MM-DD); it runs once, beside the standing slots; no cap",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the slot", "application/json",
       %Schema{
         type: :object,
         required: [:time],
         properties: %{
           time: %Schema{type: :string},
           day: %Schema{type: :string},
           surface_additions: %Schema{type: :array, items: %Schema{type: :string}}
         }
       }},
    responses: [no_content: "added"]
  )

  def add_free_time_once(conn, %{"id" => id} = params),
    do:
      respond(
        conn,
        Sunna.add_free_time_once(id, params["day"], params["time"], actor(conn),
          surface_additions: params["surface_additions"]
        )
      )

  operation(:free_time_history,
    summary:
      "Free time remembered (brain#53): the latest runs, newest first, each with its day, slot, outcome, the conversation it ran in, its turns, and the receipts of what it made, never its words; with `missed=true`, only the slots missed (sunna/free_time#3) whose day is one of the last seven local days, latest due first, with no other limit",
    parameters: [
      id: [in: :path, type: :string],
      limit: [in: :query, type: :integer],
      missed: [in: :query, type: :boolean]
    ],
    responses: [
      ok:
        {"runs", "application/json",
         %Schema{type: :array, items: %Reference{"$ref": "#/components/schemas/FreeTimeRun"}}}
    ]
  )

  def free_time_history(conn, %{"id" => id, "missed" => "true"}),
    do: json(conn, Oneiroi.Brain.free_time_missed(id))

  def free_time_history(conn, %{"id" => id} = params) do
    limit =
      case Integer.parse(to_string(params["limit"] || "")) do
        {n, ""} when n in 1..60 -> n
        _ -> 30
      end

    json(conn, Oneiroi.Brain.free_time_history(id, limit))
  end

  operation(:round_history,
    summary:
      "Rounds remembered (sunna#39): the latest thinking rounds, newest first, each with its day, drawn time, outcome, the conversation it ran in, its turns, and the receipts of what left it, never its words",
    parameters: [id: [in: :path, type: :string], limit: [in: :query, type: :integer]],
    responses: [
      ok:
        {"rounds", "application/json",
         %Schema{type: :array, items: %Reference{"$ref": "#/components/schemas/FreeTimeRun"}}}
    ]
  )

  def round_history(conn, %{"id" => id} = params) do
    limit =
      case Integer.parse(to_string(params["limit"] || "")) do
        {n, ""} when n in 1..60 -> n
        _ -> 30
      end

    json(conn, Oneiroi.Brain.round_history(id, limit))
  end

  operation(:days,
    summary: "The journal's day rows, newest first",
    parameters: [id: [in: :path, type: :string]],
    responses: [ok: {"days", "application/json", %Schema{type: :array}}]
  )

  def days(conn, %{"id" => id}),
    do: json(conn, id |> Sunna.days(90) |> Enum.map(&%{day: &1.day, opened_at: &1.opened_at}))

  operation(:set_checkin,
    summary: "Add a check-in: a label and a time of day in the resident's zone",
    parameters: [id: [in: :path, type: :string]],
    request_body: @checkin_body,
    responses: [created: {"the key", "application/json", %Schema{type: :object}}]
  )

  def set_checkin(conn, %{"id" => id} = params) do
    case Sunna.set_checkin(id, nil, params["label"], params["time"], actor(conn), note(params)) do
      {:ok, key} -> conn |> put_status(201) |> json(%{key: key})
      other -> respond(conn, other)
    end
  end

  operation(:house,
    summary:
      "The house check-ins of the witness's household (seshat#75), each with this resident's own words for it, which the witness sets on her Rhythm page (sunna#65)",
    parameters: [id: [in: :path, type: :string]],
    responses: [ok: {"house check-ins", "application/json", %Schema{type: :object}}]
  )

  def house(conn, %{"id" => id}) do
    prompts = Sunna.house_prompts(id)
    parts = Sunna.house_parts_all(id)

    case Oneiroi.Seshat.house_checkins(actor(conn)) do
      {:ok, %{zone: zone, checkins: checkins}} ->
        json(conn, %{
          zone: zone,
          checkins:
            Enum.map(
              checkins,
              &(&1
                |> Map.put(:prompt, Map.get(prompts, &1.key))
                |> Map.put(:parts, Map.get(parts, &1.key, [])))
            )
        })

      {:error, %{kind: :seshat_household_witness_reads_off} = e} ->
        error(conn, 403, e)

      {:error, _not_a_member} ->
        json(conn, %{zone: nil, checkins: []})
    end
  end

  operation(:set_house_prompt,
    summary:
      "Set this resident's own words for a house check-in (sunna#65), empty clearing, and her parts, the check-in catalog's keys (sunna#68); parts left out keep what they were",
    parameters: [id: [in: :path, type: :string], key: [in: :path, type: :string]],
    request_body:
      {"the words", "application/json",
       %Schema{
         type: :object,
         properties: %{
           prompt: %Schema{type: :string},
           parts: %Schema{type: :array, items: %Schema{type: :string}}
         }
       }},
    responses: [no_content: "set"]
  )

  def set_house_prompt(conn, %{"id" => id, "key" => key} = params) do
    opts = if Map.has_key?(params, "parts"), do: [parts: params["parts"]], else: []

    case Sunna.set_house_prompt(id, key, params["prompt"], actor(conn), opts) do
      :ok -> send_resp(conn, 204, "")
      other -> respond(conn, other)
    end
  end

  operation(:change_checkin,
    summary: "Change a check-in; one changed after its time today waits for tomorrow",
    parameters: [id: [in: :path, type: :string], key: [in: :path, type: :string]],
    request_body: @checkin_body,
    responses: [no_content: "changed"]
  )

  def change_checkin(conn, %{"id" => id, "key" => key} = params) do
    case Sunna.set_checkin(id, key, params["label"], params["time"], actor(conn), note(params)) do
      {:ok, _key} -> send_resp(conn, 204, "")
      other -> respond(conn, other)
    end
  end

  operation(:delete_checkin,
    summary: "Delete a check-in",
    parameters: [id: [in: :path, type: :string], key: [in: :path, type: :string]],
    responses: [no_content: "deleted"]
  )

  def delete_checkin(conn, %{"id" => id, "key" => key}),
    do: respond(conn, Sunna.delete_checkin(id, key, actor(conn)))

  operation(:set_free_time,
    summary:
      "Set free time's slots: `times`, one to four HH:MMs (`time` alone is a list of one); free time is never removed",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"free time", "application/json",
       %Schema{
         type: :object,
         properties: %{
           times: %Schema{type: :array, items: %Schema{type: :string}},
           surface_additions: %Schema{
             type: :object,
             additionalProperties: %Schema{type: :array, items: %Schema{type: :string}}
           },
           time: %Schema{type: :string, nullable: true}
         }
       }},
    responses: [no_content: "set"]
  )

  def set_free_time(conn, %{"id" => id} = params),
    do:
      respond(
        conn,
        Sunna.set_free_time(id, params["times"] || params["time"], actor(conn),
          surface_additions: params["surface_additions"]
        )
      )

  operation(:set_rounds,
    summary:
      "Set the resident's rounds (sunna#30): every_hours (0 turns them off) and the waking window HH:MM-HH:MM; either null or left out for the default",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the rounds", "application/json",
       %Schema{
         type: :object,
         properties: %{
           every_hours: %Schema{type: :integer, nullable: true},
           waking: %Schema{type: :string, nullable: true}
         }
       }},
    responses: [no_content: "set"]
  )

  def set_rounds(conn, %{"id" => id} = params),
    do:
      respond(
        conn,
        Sunna.set_rounds(id, params["every_hours"], blank(params["waking"]), actor(conn))
      )

  defp blank(""), do: nil
  defp blank(value), do: value

  operation(:set_quiet_hours,
    summary: "Set quiet hours from a time to a time (may cross midnight), or both null to clear",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"quiet hours", "application/json",
       %Schema{
         type: :object,
         properties: %{
           from: %Schema{type: :string, nullable: true},
           to: %Schema{type: :string, nullable: true}
         }
       }},
    responses: [no_content: "set"]
  )

  def set_quiet_hours(conn, %{"id" => id} = params),
    do: respond(conn, Sunna.set_quiet_hours(id, params["from"], params["to"], actor(conn)))

  operation(:set_work_in_quiet_hours,
    summary:
      "Set work in quiet hours (sunna#173): `on`, her work line runs through her quiet hours, or `held`, it is held inside them; her witness's alone, no note. Her line is asked at once, and a step held for quiet hours reads it again (sunna#177)",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the setting", "application/json",
       %Schema{
         type: :object,
         required: [:setting],
         properties: %{setting: %Schema{type: :string, enum: ~w(on held)}}
       }},
    responses: [no_content: "set"]
  )

  def set_work_in_quiet_hours(conn, %{"id" => id} = params),
    do: respond(conn, Sunna.set_work_in_quiet_hours(id, params["setting"], actor(conn)))

  operation(:dates,
    summary: "The important dates with their countdowns derived now",
    parameters: [id: [in: :path, type: :string]],
    responses: [
      ok:
        {"dates", "application/json",
         %Schema{type: :array, items: %Reference{"$ref": "#/components/schemas/ScheduleDate"}}}
    ]
  )

  def dates(conn, %{"id" => id}),
    do: json(conn, id |> Sunna.today() |> Map.fetch!(:dates) |> Enum.map(&date_json/1))

  operation(:set_date,
    summary: "Add an important date: a title, the instant, a kind",
    parameters: [id: [in: :path, type: :string]],
    request_body: @date_body,
    responses: [created: {"the number", "application/json", %Schema{type: :object}}]
  )

  def set_date(conn, %{"id" => id} = params) do
    case Sunna.set_date(id, nil, date_attrs(params), actor(conn)) do
      {:ok, number} -> conn |> put_status(201) |> json(%{number: number})
      other -> respond(conn, other)
    end
  end

  operation(:change_date,
    summary: "Change an important date",
    parameters: [id: [in: :path, type: :string], number: [in: :path, type: :integer]],
    request_body: @date_body,
    responses: [no_content: "changed"]
  )

  def change_date(conn, %{"id" => id, "number" => number} = params) do
    case Sunna.set_date(id, integer(number), date_attrs(params), actor(conn)) do
      {:ok, _number} -> send_resp(conn, 204, "")
      other -> respond(conn, other)
    end
  end

  operation(:remove_date,
    summary: "Remove an important date",
    parameters: [id: [in: :path, type: :string], number: [in: :path, type: :integer]],
    responses: [no_content: "removed"]
  )

  def remove_date(conn, %{"id" => id, "number" => number}),
    do: respond(conn, Sunna.remove_date(id, integer(number), actor(conn)))

  # What the note carries, as far as the body says (sunna#28).
  defp note(params) do
    for {field, key} <- [parts: "parts", prompt: "prompt"],
        Map.has_key?(params, key),
        do: {field, params[key]}
  end

  # ---- shapes ----

  defp today_json(today) do
    %{
      day: today.day,
      now: today.now,
      timezone: today.timezone,
      checkins: Enum.map(today.checkins, &checkin_json/1),
      firings: Enum.map(today.firings, &firing_json/1),
      last: today.last,
      next: today.next,
      free_times: today.free_times,
      free_time_last: free_time_last(today.free_time_last),
      quiet: today.quiet,
      work_in_quiet_hours: today.work_in_quiet_hours,
      rounds: today.rounds,
      dates: Enum.map(today.dates, &date_json/1),
      checkin_parts: Sunna.checkin_parts()
    }
  end

  defp checkin_json(c) do
    %{
      key: c.key,
      label: c.label,
      time: c.time,
      parts: c.parts || ["dates"],
      prompt: c.prompt,
      last_day: c.last_day,
      last_outcome: c.last_outcome,
      last_at: c.last_at
    }
  end

  defp firing_json(f), do: %{key: f.key, day: f.day, outcome: f.outcome, at: f.at, until: f.until}

  defp date_json(d) do
    %{number: d.number, title: d.title, on: d.on, kind: d.kind, days_to: d.days_to}
  end

  defp free_time_last({day, outcome}) when is_binary(day), do: %{day: day, outcome: outcome}
  defp free_time_last(_none), do: nil

  # A malformed instant arrives at the aggregate as nil and is refused
  # there as a time, so the one error names it.
  defp date_attrs(params) do
    on =
      case DateTime.from_iso8601(to_string(params["on"] || "")) do
        {:ok, at, _offset} -> at
        _other -> nil
      end

    %{title: params["title"], on: on, kind: params["kind"]}
  end

  # Every route here is a resident's, read or written by its witness.

  defp integer(value), do: Params.integer(value, 0)
end
