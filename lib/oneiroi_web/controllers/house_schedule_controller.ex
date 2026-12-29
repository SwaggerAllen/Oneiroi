defmodule OneiroiWeb.HouseScheduleController do
  @moduledoc """
  The schedules that name a template (sunna/checkins#3, #6;
  screen:next-time): every schedule of the caller's household, on a
  resident's clock or the house's, each with its template, project, the
  holders of the roles the template leaves open and its holds, never a
  plugin (A56); set and removed by a witness. The Rhythm's and the house
  Time tab's check-in routes stay as they are and their check-ins appear
  here too. Each write ends with the household's `queue` notice, so a
  page holding the list reads it again.
  """
  use OneiroiWeb, :controller

  alias Oneiroi.Apsu.Notices
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Gaia
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Error, as: SunnaError
  alias OneiroiWeb.QueuePluginJSON
  alias OpenApiSpex.{Reference, Schema}

  tags(["household"])

  operation(:index,
    summary:
      "The household's schedules that name a template (sunna/checkins#3): the house's on its clock, then each resident's on hers",
    responses: [
      ok:
        {"the schedules", "application/json",
         %Reference{"$ref": "#/components/schemas/TemplateSchedules"}}
    ]
  )

  def index(conn, _params) do
    with_household(conn, fn h ->
      %{zone: zone, checkins: house} = Gaia.house_checkins(h)

      residents =
        for %{kind: "resident"} = m <- Gaia.household_members(h), do: resident_rows(m)

      rows =
        for(c <- house, is_binary(c.template), do: {c, %{kind: "household", zone: zone}}) ++
          List.flatten(residents)

      json(conn, %{
        zone: zone,
        schedules:
          Enum.map(rows, fn {c, clock} -> QueuePluginJSON.template_schedule(c, clock) end)
      })
    end)
  end

  defp resident_rows(%{id: id, name: name}) do
    today = Sunna.today(id)
    clock = %{kind: "resident", resident_id: id, name: name, zone: today.timezone}
    for c <- today.checkins, is_binary(c.template), do: {c, clock}
  end

  operation(:put,
    summary:
      "Sets a schedule by key on the clock it names (sunna/checkins#3, #6): its label, HH:MM, template, project, the holders of the template's open roles, its steps' settings (sunna/queue#36) and, on a resident's clock, its holds. A template that would leave a step with nobody is refused, naming the step; so is a setting its step's plugin does not let a schedule give, a witness's from anyone else",
    parameters: [key: [in: :path, type: :string]],
    request_body:
      {"the schedule", "application/json",
       %Reference{"$ref": "#/components/schemas/ScheduleBody"}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def put(conn, %{"key" => key} = p) do
    with_household(conn, fn h ->
      opts = [
        template: blank(p["template"]),
        project: blank(p["project"]),
        roles: if(is_map(p["holders"]), do: p["holders"]),
        settings: settings(p["settings"])
      ]

      result =
        case clock(h, p["clock"]) do
          {:resident, id} ->
            Sunna.set_checkin(
              id,
              key,
              p["label"],
              p["time"],
              actor(conn),
              opts ++ [holds: holds(p["holds"])]
            )

          :household ->
            Sunna.set_house_schedule(h, key, p["label"], p["time"], actor(conn), opts)

          refused ->
            refused
        end

      answer(conn, h, key, result)
    end)
  end

  operation(:delete,
    summary:
      "Removes a schedule by key from the clock it names (sunna/checkins#3), with a note; its tasks stay, and never expire",
    parameters: [key: [in: :path, type: :string]],
    request_body: {"the clock and why", "application/json", %Schema{type: :object}},
    responses: [ok: {"done", "application/json", %Schema{type: :object}}]
  )

  def delete(conn, %{"key" => key} = p) do
    with_household(conn, fn h ->
      result =
        case clock(h, p["clock"]) do
          {:resident, id} -> Sunna.delete_checkin(id, key, actor(conn))
          :household -> Gaia.remove_house_checkin(h, key, p["note"], actor(conn))
          refused -> refused
        end

      answer(conn, h, key, result)
    end)
  end

  defp with_household(conn, fun) do
    case Gaia.household_of(actor(conn)) do
      h when is_binary(h) ->
        fun.(h)

      _none ->
        error(
          conn,
          404,
          SunnaError.new(:sunna_queue_not_a_member, :sunna_web_schedules_no_household)
        )
    end
  end

  # The clock a schedule runs on: one of the household's residents', or
  # the house's own.
  defp clock(h, %{"kind" => "resident", "resident_id" => id}) when is_binary(id) do
    if Enum.any?(Gaia.household_members(h), &(&1.kind == "resident" and &1.id == id)),
      do: {:resident, id},
      else: {:error, SunnaError.new(:sunna_queue_not_a_member, :sunna_web_schedules_resident)}
  end

  defp clock(_h, %{"kind" => "household"}), do: :household

  defp clock(_h, _other),
    do: {:error, SunnaError.new(:sunna_queue_invalid, :sunna_web_schedules_clock)}

  defp holds(%{} = h),
    do:
      for(
        {name, on} <- [{"quiet_hours", h["quiet_hours"]}, {"digest", h["digest"]}],
        on == true,
        do: name
      )

  defp holds(_none), do: []

  # Its steps' settings (sunna/queue#36), each `{step, key, value}` with
  # `step` the template position (`"2.1"`, or `"2.1/<assignee>"`), made
  # position to name to value; left out keeps what the schedule gave.
  defp settings(list) when is_list(list) do
    Enum.reduce(list, %{}, fn
      %{"step" => step, "key" => key} = s, acc when is_binary(step) and is_binary(key) ->
        Map.update(acc, step, %{key => s["value"]}, &Map.put(&1, key, s["value"]))

      _other, acc ->
        acc
    end)
  end

  defp settings(_none), do: nil

  defp answer(conn, h, key, ok) when ok == :ok or (is_tuple(ok) and elem(ok, 0) == :ok) do
    # The household's queue notice (sunna#80): a resident's schedule is
    # on her own stream, which the house's channel does not hear.
    PubSub.broadcast(
      :apsu,
      :notices,
      {h, %{kind: "ScheduleSet", stream: "queue", ref: key, position: Notices.head()}}
    )

    json(conn, %{ok: true})
  end

  defp answer(conn, _h, _key, {:error, %{kind: :sunna_queue_not_a_member} = e}),
    do: error(conn, 404, e)

  # A refusal that names what failed says it first (sunna#121), the step
  # a template leaves with nobody among them (sunna/checkins#3).
  defp answer(conn, _h, _key, {:error, %{details: details, meaning: meaning} = e})
       when is_list(details) do
    case Keyword.get(details, :named) do
      named when is_binary(named) -> error(conn, 422, %{e | meaning: "#{named}: #{meaning}"})
      _none -> error(conn, 422, e)
    end
  end

  defp answer(conn, _h, _key, {:error, e}), do: error(conn, 422, e)

  defp blank(v) when is_binary(v), do: if(String.trim(v) == "", do: nil, else: String.trim(v))
  defp blank(_v), do: nil
end
