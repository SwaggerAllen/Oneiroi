defmodule OneiroiWeb.HouseParallelController do
  @moduledoc """
  A household's M (sunna#162, #179): the most work runs live at once
  across all its residents, and the ceiling on each one's N while set;
  unset, each resident's line runs on its own under the platform's
  default (`SUNNA_WORK_PARALLEL_RUNS`). Set by a witness of that
  household alone, with a note; another account's household is not
  found, as the queue's routes answer a non-member.
  """
  use OneiroiWeb, :controller

  alias Oneiroi.Sunna
  alias OpenApiSpex.Schema

  tags(["household"])

  operation(:update,
    summary:
      "Set the household's M (sunna#162, #179): the most work runs live at once across its residents, a whole number from the larger of SUNNA_WORK_PARALLEL_RUNS and its resident count to SUNNA_WORK_PARALLEL_RUNS_HOUSE_MAX, or null to clear it; a witness of the household's, with a note; refused above the bound (`sunna_work_household_runs_above_max`), below the default (`sunna_work_household_runs_below_default`), below the resident count (`sunna_work_household_runs_below_residents`), not a whole number (`sunna_work_household_runs_invalid`) or for anyone not a witness of it (`sunna_work_household_runs_witness_only`); the same value again records nothing",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"M and the note", "application/json",
       %Schema{
         type: :object,
         required: [:runs, :note],
         properties: %{
           runs: %Schema{type: :integer, minimum: 1, nullable: true},
           note: %Schema{type: :string}
         }
       }},
    responses: [no_content: "set"]
  )

  def update(conn, %{"id" => id} = params) do
    case Sunna.work_set_household_runs(id, params["runs"], params["note"], actor(conn)) do
      :ok ->
        send_resp(conn, 204, "")

      # Another account's household, or none at all, is not found: never
      # shown that it exists.
      {:error, %{kind: :sunna_queue_not_a_member} = e} ->
        error(conn, 404, e)

      {:error, e} ->
        error(conn, 422, e)
    end
  end
end
