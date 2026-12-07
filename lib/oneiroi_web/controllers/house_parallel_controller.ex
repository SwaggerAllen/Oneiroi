defmodule OneiroiWeb.HouseParallelController do
  @moduledoc """
  A house's own ceiling on N (sunna#179): how many of her activities any
  resident's work line in the household may run at once, replacing the
  platform's default (`SUNNA_WORK_PARALLEL_RUNS`) for the household. Set
  by a witness of that household alone, with a note; another account's
  household is not found, as the queue's routes answer a non-member.
  """
  use OneiroiWeb, :controller

  alias Oneiroi.Sunna
  alias OpenApiSpex.Schema

  tags(["household"])

  operation(:update,
    summary:
      "Set the house's own ceiling on N (sunna#179): a whole number from 1 to SUNNA_WORK_PARALLEL_RUNS_HOUSE_MAX, or null to go back to the platform's default; a witness of the household's, with a note; refused out of range (`sunna_work_house_ceiling_out_of_range`) or for anyone not a witness of it (`sunna_work_house_ceiling_witness_only`); the same value again records nothing",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the ceiling and the note", "application/json",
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
    case Sunna.work_set_house_parallel(id, params["runs"], params["note"], actor(conn)) do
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
