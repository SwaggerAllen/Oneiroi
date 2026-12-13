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
  alias OpenApiSpex.Schema

  tags(["coders"])

  @roles %Schema{
    type: :object,
    properties: %{
      primary: %Schema{type: :string, nullable: true},
      secondaries: %Schema{type: :array, items: %Schema{type: :string}},
      fallback: %Schema{type: :boolean},
      cap: %Schema{type: :integer},
      set: %Schema{type: :boolean},
      attached: %Schema{type: :array, items: %Schema{type: :string}},
      limited: %Schema{
        type: :array,
        items: %Schema{
          type: :object,
          properties: %{
            runtime: %Schema{type: :string},
            reset: %Schema{type: :string, format: :"date-time", nullable: true},
            since: %Schema{type: :string, format: :"date-time"},
            delegation_id: %Schema{type: :string, nullable: true}
          }
        }
      },
      running: %Schema{type: :integer}
    },
    required: [:primary, :secondaries, :fallback, :cap, :set, :attached, :limited, :running]
  }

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
      {"the roles", "application/json",
       %Schema{
         type: :object,
         properties: %{
           primary: %Schema{type: :string},
           secondaries: %Schema{type: :array, items: %Schema{type: :string}},
           fallback: %Schema{type: :boolean},
           cap: %Schema{type: :integer}
         },
         required: [:primary, :secondaries, :fallback, :cap]
       }},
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
       %Schema{
         type: :object,
         properties: %{runtime: %Schema{type: :string}},
         required: [:runtime]
       }},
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
