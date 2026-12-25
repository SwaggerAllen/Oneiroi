defmodule OneiroiWeb.AgreementController do
  use OneiroiWeb, :controller

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.AgathosDaimon.Error, as: ResidentError
  alias Oneiroi.Gaia
  alias OpenApiSpex.Schema

  tags(["agreement"])

  operation(:show,
    summary:
      "The agreement: the contract in force and the open proposal with every version, who looks after the resident, the export wall, an open custody proposal",
    parameters: [id: [in: :path, type: :string]],
    responses: [ok: {"the agreement", "application/json", %Schema{type: :object}}]
  )

  defp households(resident_id) do
    case Gaia.resident_household(resident_id) do
      %{id: household} -> [%{id: household, slug: Gaia.household_slug(household)}]
      _none -> []
    end
  end

  def show(conn, %{"id" => id}) do
    with :ok <- witness_or_proposed(conn, id), {:ok, r} <- AgathosDaimon.fetch(id) do
      contract = AgathosDaimon.contract(id)

      json(conn, %{
        contract: contract,
        versions: AgathosDaimon.contracts(id),
        switches: AgathosDaimon.switches(id),
        custody: r.custody,
        export_wall: r.export_wall,
        custody_proposed_to: r.custody_proposed_to && Gaia.account_email(r.custody_proposed_to),
        custody_proposed_at: r.custody_proposed_at,
        # Who a domain's person may be (agathos-daimon#53): the witness and
        # the resident, as a domain's person is written.
        persons: %{
          witness: r.account_id && "account:" <> r.account_id,
          resident: "resident:" <> id
        },
        # The domains declared in force and their policies (agathos-daimon
        # #53, #57): the only domains a tag, classification or annotation
        # names, and every dropdown's options.
        domain_policies: AgathosDaimon.domain_policies(id).policies,
        domains: AgathosDaimon.declared_domains(id),
        # The household a grant can name, by its name (kumbukumbu#102; the
        # witness, 2026-11-21: "I had no way of knowing the house id"):
        # the grant picker offers it, writing its slug when it has one.
        households: households(id)
      })
    else
      :error ->
        error(
          conn,
          404,
          ResidentError.new(
            :agathos_daimon_not_witnessed,
            :agathos_daimon_web_agreement_show_absent
          )
        )

      {:error, e} ->
        error(conn, 404, e)
    end
  end

  operation(:propose,
    summary:
      "Propose a contract version, whole: the terms (the switch registry's keys to true or false, omitted terms take their defaults except platform_reads_tool_use, drafted on before the first agreement and otherwise off if absent; and `domain_walls`, a list of {memory: {person, domain}, context: {person, domain}} with \"*\" for anyone or any domain on the context side, agathos-daimon#45), the prose, a note",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the proposal", "application/json",
       %Schema{
         type: :object,
         required: [:note],
         properties: %{
           terms: %Schema{type: :object},
           prose: %Schema{type: :string},
           note: %Schema{type: :string}
         }
       }},
    responses: [ok: {"the version", "application/json", %Schema{type: :object}}]
  )

  def propose(conn, %{"id" => id} = params) do
    with :ok <- witnessed(conn, id),
         {:ok, version} <-
           AgathosDaimon.propose_contract(
             id,
             params["terms"] || %{},
             params["prose"] || "",
             params["note"],
             actor(conn)
           ) do
      tell(conn, id, version)
      json(conn, %{version: version})
    else
      other -> reply(conn, other)
    end
  end

  operation(:decide,
    summary: "Agree to or decline the open version, with a note",
    parameters: [id: [in: :path, type: :string], version: [in: :path, type: :integer]],
    request_body:
      {"the decision", "application/json",
       %Schema{
         type: :object,
         required: [:decision, :note],
         properties: %{
           decision: %Schema{type: :string, enum: ~w(agree decline)},
           note: %Schema{type: :string}
         }
       }},
    responses: [no_content: "decided"]
  )

  def decide(conn, %{"id" => id, "version" => version} = params) do
    with :ok <- witnessed(conn, id), {v, ""} <- Integer.parse(version) do
      case params["decision"] do
        "agree" ->
          reply(conn, AgathosDaimon.agree_contract(id, v, params["note"], actor(conn)))

        "decline" ->
          reply(conn, AgathosDaimon.decline_contract(id, v, params["note"], actor(conn)))

        _other ->
          problem(
            conn,
            422,
            :decision_invalid,
            :web_agreement_decide_decision_invalid,
            "agree or decline"
          )
      end
    else
      other -> reply(conn, other)
    end
  end

  operation(:renew,
    summary:
      "Renew the version in force, with a note (spec §6.12, P5): the contract renews by choice and comes due a year after it was agreed or last renewed",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the renewal", "application/json",
       %Schema{
         type: :object,
         required: [:version, :note],
         properties: %{version: %Schema{type: :integer}, note: %Schema{type: :string}}
       }},
    responses: [no_content: "renewed"]
  )

  def renew(conn, %{"id" => id} = params) do
    with :ok <- witnessed(conn, id), {v, ""} <- Integer.parse(to_string(params["version"])) do
      reply(conn, AgathosDaimon.renew_contract(id, v, params["note"], actor(conn)))
    else
      other -> reply(conn, other)
    end
  end

  operation(:safe,
    summary:
      "Move a contract switch to its declared safe value at once, either party alone, with a note (agathos-daimon#38), except platform_reads_tool_use which requires a version; back needs a version",
    parameters: [id: [in: :path, type: :string], key: [in: :path, type: :string]],
    request_body:
      {"why", "application/json",
       %Schema{type: :object, required: [:note], properties: %{note: %Schema{type: :string}}}},
    responses: [ok: {"moved or already there", "application/json", %Schema{type: :object}}]
  )

  def safe(conn, %{"id" => id, "key" => key} = params) do
    with :ok <- witnessed(conn, id),
         {:ok, state} <- AgathosDaimon.move_switch_to_safety(id, key, params["note"], actor(conn)) do
      json(conn, %{state: state})
    else
      other -> reply(conn, other)
    end
  end

  operation(:set_wall,
    summary:
      "Set the export wall, locked or revealed, with a note; refused while a transfer is open",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the wall", "application/json",
       %Schema{
         type: :object,
         required: [:wall, :note],
         properties: %{
           wall: %Schema{type: :string, enum: ~w(locked revealed)},
           note: %Schema{type: :string}
         }
       }},
    responses: [no_content: "set"]
  )

  def set_wall(conn, %{"id" => id} = params) do
    wall =
      case params["wall"] do
        "locked" -> :locked
        "revealed" -> :revealed
        _other -> :invalid
      end

    with :ok <- witnessed(conn, id),
         do: reply(conn, AgathosDaimon.set_export_wall(id, wall, params["note"], actor(conn)))
  end

  operation(:propose_custody,
    summary: "Propose a transfer of custody to an account by email, with a note",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the proposal", "application/json",
       %Schema{
         type: :object,
         required: [:email, :note],
         properties: %{email: %Schema{type: :string}, note: %Schema{type: :string}}
       }},
    responses: [no_content: "proposed"]
  )

  def propose_custody(conn, %{"id" => id} = params) do
    with :ok <- witnessed(conn, id) do
      case Gaia.account_id_for(to_string(params["email"] || "")) do
        nil ->
          error(
            conn,
            422,
            ResidentError.new(
              :agathos_daimon_custodian_invalid,
              :agathos_daimon_web_agreement_custodian_unknown
            )
          )

        to ->
          reply(conn, AgathosDaimon.propose_custody(id, to, params["note"], actor(conn)))
      end
    end
  end

  operation(:decide_custody,
    summary:
      "The proposed account accepts or declines the transfer; the witness withdraws it; each with a note",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the decision", "application/json",
       %Schema{
         type: :object,
         required: [:decision, :note],
         properties: %{
           decision: %Schema{type: :string, enum: ~w(accept decline withdraw)},
           note: %Schema{type: :string}
         }
       }},
    responses: [no_content: "decided"]
  )

  def decide_custody(conn, %{"id" => id} = params) do
    case witness_or_proposed(conn, id) do
      :ok -> decide_custody(conn, id, params["decision"], params["note"])
      other -> reply(conn, other)
    end
  end

  defp decide_custody(conn, id, "accept", note),
    do: reply(conn, AgathosDaimon.accept_custody(id, note, actor(conn)))

  defp decide_custody(conn, id, "decline", note),
    do: reply(conn, AgathosDaimon.decline_custody(id, note, actor(conn)))

  defp decide_custody(conn, id, "withdraw", note),
    do: reply(conn, AgathosDaimon.withdraw_custody(id, note, actor(conn)))

  defp decide_custody(conn, _id, _other, _note),
    do:
      problem(
        conn,
        422,
        :decision_invalid,
        :web_agreement_decide_custody_decision_invalid,
        "accept, decline or withdraw"
      )

  operation(:proposals,
    summary: "The residents whose custody is proposed to this account",
    responses: [ok: {"proposals", "application/json", %Schema{type: :array}}]
  )

  def proposals(%{assigns: %{principal: p}} = conn, _params) do
    rows = AgathosDaimon.custody_proposals_for(p.account_id)

    json(
      conn,
      Enum.map(
        rows,
        &%{id: &1.id, slug: &1.slug, name: &1.name, proposed_at: &1.custody_proposed_at}
      )
    )
  end

  # ---- who ----

  defp witnessed(conn, id) do
    if witnesses?(conn, id),
      do: :ok,
      else:
        {:error,
         ResidentError.new(
           :agathos_daimon_not_witnessed,
           :agathos_daimon_web_agreement_not_witnessed
         )}
  end

  # The agreement is read, and a transfer decided, by the witness or
  # the account the transfer is proposed to.
  defp witness_or_proposed(%{assigns: %{principal: p}} = conn, id) do
    cond do
      witnesses?(conn, id) ->
        :ok

      proposed_to?(id, Map.get(p, :account_id)) ->
        :ok

      true ->
        {:error,
         ResidentError.new(
           :agathos_daimon_not_witnessed,
           :agathos_daimon_web_agreement_not_witness_or_proposed
         )}
    end
  end

  defp proposed_to?(_id, nil), do: false

  defp proposed_to?(id, account_id),
    do: Enum.any?(AgathosDaimon.custody_proposals_for(account_id), &(&1.id == id))

  # A version of his is told to her, as a house letter to her chat that
  # wakes it (the witness, 2026-11-16: version 2 sat ten days with nothing
  # saying it waited). A letter that cannot be sent leaves the proposal
  # standing; her agreement section says it waits either way.
  @doc false
  def proposed_words(version),
    do:
      "Your witness proposed version #{version} of your agreement. It waits on your answer: " <>
        "read it in your agreement section, then answer with contract (action: \"agree\") or contract (action: \"decline\"), with a note."

  defp tell(conn, id, version) do
    account = conn.assigns.principal.account_id

    with {:ok, key} <- Oneiroi.Kumbukumbu.main_session(id, account, actor(conn)) do
      Oneiroi.Kumbukumbu.letter_to_session(
        id,
        key,
        proposed_words(version),
        Oneiroi.Actor.platform()
      )
    end
  end

  # A result neither `:ok` nor a sited error, named back as not understood.
  defp reply(conn, :ok), do: respond(conn, :ok)
  defp reply(conn, {:error, %{kind: _}} = result), do: respond(conn, result)

  defp reply(conn, _other),
    do: problem(conn, 422, :refused, :web_agreement_respond_refused_2, "not understood")
end
