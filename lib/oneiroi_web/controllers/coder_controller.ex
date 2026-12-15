defmodule OneiroiWeb.CoderController do
  @moduledoc """
  Her coders' roles (sunna#218): read by her witness and by her own coder
  adapters (the kit checks the platform agrees with its setup), set and a
  limited secondary cleared by her witness alone.
  """
  use OneiroiWeb, :controller

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.AgathosDaimon.AdapterPrincipal
  alias Oneiroi.AgathosDaimon.Error, as: ResidentError
  alias OneiroiWeb.CoderJSON
  alias OpenApiSpex.Reference

  tags(["coders"])

  # Named by a literal reference (apsu#45), never by calling CoderJSON at
  # compile time, so the controller stays off the compile-connected ratchet.
  @roles %Reference{"$ref": "#/components/schemas/Coders"}

  operation(:show,
    summary:
      "Her coders' roles (sunna#218): primary, secondaries, fallback, cap, whether her witness set them (never set, registration order decides), attached runtimes, limited secondaries and runs going; her witness or her own coder adapter",
    parameters: [id: [in: :path, type: :string]],
    responses: [ok: {"the roles", "application/json", @roles}]
  )

  def show(conn, %{"id" => id}) do
    if reader?(conn, id),
      do: json(conn, CoderJSON.show(id)),
      else:
        error(
          conn,
          404,
          ResidentError.new(
            :agathos_daimon_not_witnessed,
            :agathos_daimon_web_coders_show_not_witnessed
          )
        )
  end

  operation(:update,
    summary:
      "Sets her coders' roles (sunna#218), the whole record: primary, at most one secondary (not the primary), fallback, cap 1 to 16; her witness only",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the roles", "application/json", %Reference{"$ref": "#/components/schemas/CodersSet"}},
    responses: [ok: {"the roles", "application/json", @roles}]
  )

  def update(conn, %{"id" => id} = p) do
    with true <- witnesses?(conn, id),
         :ok <-
           AgathosDaimon.set_coders(
             id,
             Map.take(p, ~w(primary secondaries fallback cap)),
             actor(conn)
           ) do
      json(conn, CoderJSON.show(id))
    else
      false ->
        error(
          conn,
          404,
          ResidentError.new(
            :agathos_daimon_not_witnessed,
            :agathos_daimon_web_coders_update_not_witnessed
          )
        )

      {:error, %{kind: _} = e} ->
        error(conn, 422, e)
    end
  end

  operation(:clear_limit,
    summary:
      "Clears a limited secondary before its reset (sunna#218), so runs start again; her witness only",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the runtime", "application/json",
       %Reference{"$ref": "#/components/schemas/CoderLimitClear"}},
    responses: [ok: {"the roles", "application/json", @roles}]
  )

  def clear_limit(conn, %{"id" => id} = p) do
    with true <- witnesses?(conn, id),
         :ok <- AgathosDaimon.clear_secondary_limited(id, p["runtime"], "witness", actor(conn)) do
      json(conn, CoderJSON.show(id))
    else
      false ->
        error(
          conn,
          404,
          ResidentError.new(
            :agathos_daimon_not_witnessed,
            :agathos_daimon_web_coders_clear_not_witnessed
          )
        )

      {:error, %{kind: _} = e} ->
        error(conn, 422, e)
    end
  end

  operation(:settings,
    summary:
      "Sets her coder's settings for one runtime (sunna#222), the whole set: permissions auto or ask, the primary's and a secondary's model or null, and Codex's network; her witness only",
    parameters: [id: [in: :path, type: :string], runtime: [in: :path, type: :string]],
    request_body:
      {"the settings", "application/json",
       %Reference{"$ref": "#/components/schemas/CoderSettingsSet"}},
    responses: [ok: {"the roles", "application/json", @roles}]
  )

  def settings(conn, %{"id" => id, "runtime" => runtime} = p) do
    with true <- witnesses?(conn, id),
         :ok <-
           AgathosDaimon.set_coder_settings(
             id,
             runtime,
             Map.take(p, ~w(permissions primary_model secondary_model network)),
             actor(conn)
           ) do
      json(conn, CoderJSON.show(id))
    else
      false ->
        error(
          conn,
          404,
          ResidentError.new(
            :agathos_daimon_not_witnessed,
            :agathos_daimon_web_coder_settings_not_witnessed
          )
        )

      {:error, %{kind: _} = e} ->
        error(conn, 422, e)
    end
  end

  operation(:read_settings,
    summary:
      "Her coder's command reads its settings (sunna#222): the launcher or the delegate, the runtime it starts and its unreported fallback records; answers every runtime's settings and the ids kept. Her own coder adapter only",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the read", "application/json",
       %Reference{"$ref": "#/components/schemas/CoderSettingsRead"}},
    responses: [
      ok:
        {"the settings", "application/json",
         %Reference{"$ref": "#/components/schemas/CoderSettingsReadAnswer"}}
    ]
  )

  def read_settings(conn, %{"id" => id} = p) do
    with true <- coder?(conn, id),
         {:ok, answer} <-
           AgathosDaimon.read_coder_settings(
             id,
             p["command"],
             p["runtime"],
             p["fallbacks"] || [],
             actor(conn)
           ) do
      json(conn, CoderJSON.read(answer))
    else
      false ->
        error(
          conn,
          404,
          ResidentError.new(
            :agathos_daimon_coder_settings_not_her_coder,
            :agathos_daimon_web_coder_settings_read_not_coder
          )
        )

      {:error, %{kind: _} = e} ->
        error(conn, 422, e)
    end
  end

  # Her own coder adapter (role brain, a coder runtime's name): the
  # settings are read by the token of the coder they govern (sunna#222).
  defp coder?(conn, id) do
    case adapter(conn) do
      %AdapterPrincipal{resident_id: ^id, role: "brain", adapter: name} ->
        AgathosDaimon.adapter_runtime(name) != nil

      _other ->
        false
    end
  end

  # Her witness, or one of her own coder adapters (kumbukumbu#170's
  # coder adapter: role brain, a coder runtime's name).
  defp reader?(conn, id) do
    case adapter(conn) do
      %AdapterPrincipal{resident_id: ^id, role: "brain", adapter: name} ->
        AgathosDaimon.adapter_runtime(name) != nil

      %AdapterPrincipal{} ->
        false

      nil ->
        witnesses?(conn, id)
    end
  end
end
