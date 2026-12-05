defmodule OneiroiWeb.ErrorJSON do
  @moduledoc """
  The body for a request Phoenix answers itself: no route, a malformed
  body, or a crash. It is the same envelope every controller answers
  with (`OneiroiWeb.Controllers.Helpers.error/3`), so the client's one
  reader, which shows `error.meaning`, has something to show.

  It used to be Phoenix's default, `{"errors": {"detail": "Internal
  Server Error"}}`, which named no kind, said nothing about what had
  happened, and gave the reader no way to find the report: on
  2026-11-01 the first real import answered exactly that, and the
  cause was found only by reading the service log by timestamp.

  A crash names the exception's module and the request id, and nothing
  of the exception's message or the request: those can hold another
  tenant's data or a credential (that crash's report held a clone URL
  with its token). The request id is the key the log's full report is
  filed under, so the reader can hand over one string and be found.
  """

  require Logger

  alias OpenApiSpex.Schema

  @doc """
  The error envelope's body as a named schema (apsu#49): what every
  error answer carries under `error`, whether Phoenix answered it here,
  a controller built it from a component's error
  (`OneiroiWeb.Controllers.Helpers.error/3`) or found it at the edge
  (`problem/5`).
  """
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas, do: %{"ApiError" => api_error_schema()}

  defp api_error_schema do
    %Schema{
      title: "ApiError",
      description:
        "The error envelope (conventions §8): what went wrong in words (`meaning`), what to do (`remedy`), the reference that leads to the line that said so (`site`) and to the request's log lines (`request_id`).",
      type: :object,
      additionalProperties: false,
      required: [:kind, :meaning, :request_id],
      properties: %{
        kind: %Schema{type: :string},
        meaning: %Schema{type: :string},
        remedy: %Schema{
          type: :string,
          nullable: true,
          description:
            "a component's error carries one, null where it names none; absent on a problem found at the edge and on a route Phoenix answered"
        },
        site: %Schema{
          type: :string,
          description: "the atom of the line that built it; absent where Phoenix answered"
        },
        request_id: %Schema{type: :string},
        details: %Schema{
          type: :object,
          additionalProperties: true,
          description:
            "What the refusing site named, as data, for its reader (apsu#57): set by the house queue's refusals (sunna#149), absent elsewhere. A screen reads the check from kind and site and what it names from here, never from meaning's words."
        }
      }
    }
  end

  def render("500.json", assigns) do
    id = request_id()

    %{
      error: %{
        kind: "internal",
        meaning:
          "The server failed on this request (#{failure(assigns)}). " <>
            "It may have done part of what was asked before it failed.",
        remedy:
          "Check what the request was meant to change before retrying. " <>
            "The server's log has the full report under request id #{id}; quote it when reporting this.",
        request_id: id
      }
    }
  end

  def render(template, _assigns) do
    meaning = Phoenix.Controller.status_message_from_template(template)
    kind = meaning |> String.downcase() |> String.replace(~r/[^a-z0-9]+/, "_")
    %{error: %{kind: kind, meaning: meaning, request_id: request_id()}}
  end

  defp failure(%{kind: :error, reason: %{__exception__: true, __struct__: module}}),
    do: inspect(module)

  defp failure(%{kind: kind}) when kind in [:throw, :exit], do: "an uncaught #{kind}"
  defp failure(_assigns), do: "an unexpected error"

  defp request_id, do: Keyword.get(Logger.metadata(), :request_id, "unknown")
end
