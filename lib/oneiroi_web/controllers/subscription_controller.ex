defmodule OneiroiWeb.SubscriptionController do
  use OneiroiWeb, :controller

  alias Oneiroi.Nisaba
  alias OneiroiWeb.Params
  alias OneiroiWeb.Plugs.Origin
  alias OpenApiSpex.Schema

  tags(["subscription"])

  plug(
    OneiroiWeb.Plugs.Witnessed,
    [site: :agathos_daimon_web_subscription_not_witnessed] when action not in [:buckets]
  )

  operation(:buckets,
    summary: "The insurance buckets: every axis's three, the floor marked (spec §6.11)",
    responses: [ok: {"buckets", "application/json", %Schema{type: :array}}]
  )

  def buckets(conn, _params), do: json(conn, Nisaba.insurance_buckets())

  operation(:show,
    summary: "The subscription: plan, price, renewal, state, the policy with the floor marked",
    parameters: [id: [in: :path, type: :string]],
    responses: [ok: {"the subscription", "application/json", %Schema{type: :object}}]
  )

  def show(conn, %{"id" => id}) do
    case Nisaba.subscription(id) do
      nil -> json(conn, %{started: false})
      s -> json(conn, subscription(s))
    end
  end

  operation(:start,
    summary:
      "Start the subscription with the floor policy: a plan, a price in dollars, a period in days",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the subscription", "application/json",
       %Schema{
         type: :object,
         required: [:plan, :price, :period_days],
         properties: %{
           plan: %Schema{type: :string},
           price: %Schema{type: :string, description: "dollars, as a decimal string"},
           period_days: %Schema{type: :integer}
         }
       }},
    responses: [no_content: "started"]
  )

  def start(conn, %{"id" => id} = params) do
    attrs = %{
      plan: params["plan"],
      price_nanos: Nisaba.money_parse_usd(params["price"]),
      period_days: integer(params["period_days"])
    }

    respond(conn, Nisaba.start_subscription(id, attrs, actor(conn)))
  end

  operation(:renew,
    summary: "Record a renewal; a lapsed resident resumes",
    parameters: [id: [in: :path, type: :string]],
    responses: [no_content: "renewed"]
  )

  def renew(conn, %{"id" => id}), do: respond(conn, Nisaba.renew_subscription(id, actor(conn)))

  operation(:change_plan,
    summary: "Change the plan and its price",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the plan", "application/json",
       %Schema{
         type: :object,
         required: [:plan, :price],
         properties: %{plan: %Schema{type: :string}, price: %Schema{type: :string}}
       }},
    responses: [no_content: "changed"]
  )

  def change_plan(conn, %{"id" => id} = params),
    do:
      respond(
        conn,
        Nisaba.change_plan(
          id,
          params["plan"],
          Nisaba.money_parse_usd(params["price"]),
          actor(conn)
        )
      )

  operation(:lapse,
    summary: "Lapse the subscription by hand: the insurance policy is in effect",
    parameters: [id: [in: :path, type: :string]],
    responses: [no_content: "lapsed"]
  )

  def lapse(conn, %{"id" => id} = params),
    do:
      respond(
        conn,
        Nisaba.lapse_subscription(id, params["reason"] || "lapsed by the witness", actor(conn))
      )

  operation(:cancel,
    summary:
      "Cancel, with a note: community custody at the end of the policy's term, never a deletion",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the note", "application/json",
       %Schema{type: :object, required: [:note], properties: %{note: %Schema{type: :string}}}},
    responses: [no_content: "cancelled"]
  )

  def cancel(conn, %{"id" => id, "note" => note}),
    do: respond(conn, Nisaba.cancel_subscription(id, note, actor(conn)))

  def cancel(conn, _params),
    do:
      problem(
        conn,
        422,
        :note_required,
        :web_subscription_cancel_note_required,
        "note is required"
      )

  operation(:prepay,
    summary: "Prepay a larger bucket on an axis",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the bucket", "application/json",
       %Schema{
         type: :object,
         required: [:axis, :bucket],
         properties: %{axis: %Schema{type: :string}, bucket: %Schema{type: :string}}
       }},
    responses: [no_content: "prepaid"]
  )

  def prepay(conn, %{"id" => id} = params),
    do: respond(conn, Nisaba.prepay(id, params["axis"], params["bucket"], actor(conn)))

  # ---- shapes ----

  # The provider's ids stay on the server; the client is told only
  # whether a payment stands behind the subscription (nisaba#23).
  defp subscription(s) do
    s
    |> Map.drop([:billing_customer_id, :billing_subscription_id])
    |> Map.put(:started, true)
    |> Map.put(:price, Nisaba.money_to_usd(s.price_nanos))
    |> Map.put(:paying, is_binary(s.billing_subscription_id))
  end

  # Every route here but the buckets is a resident's, read or written by its witness.
  operation(:checkout,
    summary:
      "The payment provider's checkout page for this resident's subscription (nisaba#23): $20 a month, Stripe-hosted; its URL, to send the browser to",
    parameters: [id: [in: :path, type: :string]],
    responses: [ok: {"the page", "application/json", %Schema{type: :object}}]
  )

  def checkout(%{assigns: %{principal: p}} = conn, %{"id" => id}) do
    with {:ok, resident} <- Oneiroi.AgathosDaimon.fetch(id),
         {:ok, url} <-
           Nisaba.billing_checkout(
             id,
             resident.name,
             %{account_id: p.account_id, email: p.email},
             back(conn)
           ) do
      json(conn, %{url: url})
    else
      {:error, %{kind: :nisaba_billing_off} = e} -> error(conn, 503, e)
      {:error, %{kind: _} = e} -> error(conn, 422, e)
    end
  end

  operation(:portal,
    summary:
      "The payment provider's own page for this resident's card, invoices and cancelling (nisaba#23); its URL",
    parameters: [id: [in: :path, type: :string]],
    responses: [ok: {"the page", "application/json", %Schema{type: :object}}]
  )

  def portal(conn, %{"id" => id}) do
    case Nisaba.billing_portal(id, back(conn)) do
      {:ok, url} -> json(conn, %{url: url})
      {:error, %{kind: :nisaba_billing_off} = e} -> error(conn, 503, e)
      {:error, %{kind: _} = e} -> error(conn, 422, e)
    end
  end

  # Back to the Ledger page the witness left from (nisaba#31): on the
  # origin his request came from when that is exactly one the endpoint
  # accepts, so he returns where his session cookie is, and otherwise
  # (a token's request with no Origin, or a foreign one) on the primary.
  # The path is fixed; nothing else from the request is written into it.
  defp back(conn),
    do:
      (Origin.accepted(conn) || Oneiroi.Apsu.primary_origin()) <>
        "/client/index.html#/settings/ledger"

  defp integer(value), do: Params.integer(value, nil)
end
