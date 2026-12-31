defmodule OneiroiWeb.Controllers.Helpers do
  @moduledoc "Shared controller helpers: the error envelope, and the actor a principal acts as."
  import Plug.Conn

  require Logger
  import Phoenix.Controller, only: [json: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon.AdapterPrincipal
  alias Oneiroi.Gaia.Principal

  @doc """
  Renders a component error as the JSON envelope, at `status`.

  The envelope names the error's `site`, the atom written once at the
  line that built it or caught what it wraps (`Oneiroi.Error`), and the
  request id the log files this request under. A reader with a response
  greps the site and lands on the line; with the request id they find
  the log. Neither carries anything the error's own details did not.

  `details` (apsu#57) is what the refusing site chose for its reader, the
  `shown` map among the error's details (the house queue's refusals,
  sunna#149), and absent when the site chose none: the rest of an error's
  details are context for the log, never the reader.
  """
  def error(conn, status, %{kind: kind, site: site, meaning: meaning, remedy: remedy} = e) do
    body =
      %{
        kind: Atom.to_string(kind),
        site: Atom.to_string(site),
        meaning: meaning,
        remedy: remedy,
        request_id: request_id()
      }
      |> with_shown(Map.get(e, :details))

    conn
    |> put_status(status)
    |> json(%{error: body})
  end

  defp with_shown(body, details) when is_list(details) do
    case Keyword.get(details, :shown) do
      %{} = shown -> Map.put(body, :details, shown)
      _none -> body
    end
  end

  defp with_shown(body, _details), do: body

  @doc """
  Renders a problem with the request itself, found here at the edge
  before any component saw it: a missing field, a malformed value.
  `site` is this line's atom, `web_`-prefixed, unique like every other.
  """
  def problem(conn, status, kind, site, meaning) when is_atom(kind) and is_atom(site) do
    conn
    |> put_status(status)
    |> json(%{
      error: %{
        kind: Atom.to_string(kind),
        site: Atom.to_string(site),
        meaning: meaning,
        request_id: request_id()
      }
    })
  end

  defp request_id, do: Keyword.get(Logger.metadata(), :request_id, "unknown")

  # The status each error kind answers with, beside the kind; a kind not
  # listed is a refusal, 422. Fifteen controllers each carried their own
  # part of this list until it was gathered here, every status as it was.
  @statuses %{
    agathos_daimon_not_witnessed: 404,
    brain_runner_lease_lapsed: 409,
    brain_runner_no_such_turn: 404,
    brain_runner_not_runner: 403,
    brain_runner_offline: 409,
    brain_runner_turn_stopped: 409,
    ethos_no_such_commitment: 404,
    ethos_no_such_habit: 404,
    eunomia_no_such_card: 404,
    eunomia_no_such_dispute: 404,
    eunomia_no_such_flag: 404,
    eunomia_no_such_position: 404,
    eunomia_no_such_prediction: 404,
    eunomia_no_such_run: 404,
    eunomia_no_such_test: 404,
    glitnir_no_such_report: 404,
    glitnir_not_a_party: 403,
    glitnir_not_an_investigator: 403,
    huginn_muninn_no_such_audit: 404,
    huginn_muninn_no_such_figure: 404,
    kumbukumbu_no_such_behaviour: 404,
    kumbukumbu_no_such_bookmark: 404,
    kumbukumbu_no_such_proposal: 404,
    kumbukumbu_no_such_tag: 404,
    nisaba_no_subscription: 404,
    seshat_document_archived: 404,
    seshat_document_missing: 404,
    seshat_lease_taken: 409,
    seshat_paste_duplicate: 409,
    seshat_paste_busy: 409,
    seshat_paste_submission_used: 409,
    seshat_memory_moved: 409,
    seshat_memory_no_filing: 404,
    seshat_memory_no_notice: 404,
    seshat_memory_no_proposal: 404,
    seshat_no_such_document: 404,
    seshat_no_such_file: 404,
    seshat_no_such_todo: 404,
    seshat_no_such_version: 404,
    seshat_not_adopted: 404,
    sunna_no_such_checkin: 404,
    sunna_no_such_date: 404,
    xenia_no_such_block: 404,
    xenia_no_such_message: 404,
    xenia_no_such_reply: 404
  }

  @doc """
  Answers a command's result: `:ok` as 204 with no body, an error as its
  envelope at the status its kind is listed with (404 for an absent
  thing, 403 for a party who may not, 409 for a held lease), else 422.
  """
  def respond(conn, :ok), do: send_resp(conn, 204, "")

  def respond(conn, {:error, %{kind: kind} = e}),
    do: error(conn, Map.get(@statuses, kind, 422), e)

  @doc "The status `respond/2` answers an error of `kind` with."
  @spec status(atom()) :: 403 | 404 | 409 | 422
  def status(kind) when is_atom(kind), do: Map.get(@statuses, kind, 422)

  @doc "The actor for the request's principal: the account's, or the resident's for an adapter speaking as its brain."
  def actor(%Plug.Conn{assigns: %{principal: %Principal{} = p}}), do: Principal.actor(p)

  def actor(%Plug.Conn{assigns: %{principal: %AdapterPrincipal{resident_id: id}}}),
    do: Actor.new(:resident, id)

  @doc "Who reads, for a sealed letter's rule (kumbukumbu#93): `{:resident, id}` for an adapter speaking as her, else `{:account, id}`."
  def viewer(conn) do
    case actor(conn) do
      %Actor{kind: :resident, id: id} -> {:resident, id}
      %Actor{id: id} -> {:account, id}
    end
  end

  @doc "The adapter principal on the request, if the bearer was an adapter's token."
  def adapter(%Plug.Conn{assigns: %{principal: %AdapterPrincipal{} = a}}), do: a
  def adapter(_conn), do: nil

  @doc "Whether the request's principal is an account that witnesses the resident; an adapter's token never is."
  def witnesses?(%Plug.Conn{assigns: %{principal: %Principal{account_id: account_id}}}, id),
    do: id in Oneiroi.Gaia.witnessed_residents(account_id)

  def witnesses?(_conn, _id), do: false

  @doc """
  What a secret shown once says beside it when its record is in and the
  read copy behind it (conventions §8): it is the only time it is shown.
  """
  def not_ready_yet, do: "recorded; it may take a moment before it works"
end
