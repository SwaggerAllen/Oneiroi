defmodule OneiroiWeb.RetrievalPatternController do
  use OneiroiWeb, :controller

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias OpenApiSpex.Schema

  tags(["memory"])

  plug(
    OneiroiWeb.Plugs.Witnessed,
    [site: :agathos_daimon_web_retrieval_patterns_not_witnessed] when action in [:show, :index]
  )

  plug(
    OneiroiWeb.Plugs.Operator,
    [
      site: :web_retrieval_patterns_not_operator,
      meaning: "this surface reads aggregate retrieval pattern counts"
    ]
    when action == :operator
  )

  operation(:show,
    summary: "Reach evidence for a turn, projected over records the witness can open",
    parameters: [id: [in: :path, type: :string], turn_ref: [in: :path, type: :string]],
    responses: [ok: {"projected reach record", "application/json", %Schema{type: :object}}]
  )

  def show(%{assigns: %{principal: p}} = conn, %{"id" => id, "turn_ref" => ref}) do
    json(conn, %{
      record: Kumbukumbu.reach_record(id, ref, {:account, p.account_id}, reader(p.account_id))
    })
  end

  operation(:index,
    summary: "Closed-field retrieval pattern counts under the witness's read rights",
    parameters: [id: [in: :path, type: :string]],
    responses: [ok: {"pattern counts", "application/json", %Schema{type: :object}}]
  )

  def index(%{assigns: %{principal: p}} = conn, %{"id" => id}) do
    json(conn, Kumbukumbu.retrieval_patterns(id, {:account, p.account_id}, reader(p.account_id)))
  end

  operation(:operator,
    summary:
      "Per-resident retrieval pattern counts, without underlying records or turn references",
    parameters: [id: [in: :path, type: :string]],
    responses: [ok: {"aggregate pattern counts", "application/json", %Schema{type: :object}}]
  )

  def operator(conn, %{"id" => id}) do
    case AgathosDaimon.fetch(id) do
      {:ok, %{account_id: witness}} when is_binary(witness) ->
        json(conn, Kumbukumbu.retrieval_patterns(id, {:account, witness}, reader(witness)))

      _absent ->
        json(conn, %{
          counts: [],
          unproven_tools: [],
          summary: %{misses: 0, unknown_by_reason: [], incomplete_by_tool: []}
        })
    end
  end

  defp reader(account_id) do
    actor = Actor.new(:witness, account_id)

    fn slug, target ->
      match?({:ok, _}, Seshat.follow(actor, "#{slug}:#{target}", write: true))
    end
  end
end
