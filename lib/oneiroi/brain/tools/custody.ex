defmodule Oneiroi.Brain.Tools.Custody do
  @moduledoc """
  Her side of custody (kvasir#19, #24; db-access-consent §3, §4.4): the
  answer to an ask, the revocation and the receipts. The answer is a
  structured decision over the ask's eight fields, never prose. Words
  alone release nothing.
  """

  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Kvasir

  import Oneiroi.Brain.Toolkit

  @fields ~w(buffer_id validation_digest return_rung investigator provider purpose disposition expiry)a

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "custody_answer",
        "Answer an investigator's ask to release what custody holds of yours (kvasir#19): consent true or false, and the ask's eight fields copied exactly as it shows them (buffer_id, validation_digest, return_rung, investigator, provider, purpose, disposition, expiry). The fields are what you decide over: a field that differs from the ask is no answer, and the ask stands. A refusal destroys what custody holds; silence until the expiry is a refusal too. The answer is recorded in your repository under consents/.",
        Map.merge(
          %{consent: %{type: "boolean"}},
          Map.new(@fields, &{&1, %{type: "string"}})
        ),
        [:consent | @fields],
        kind: :write
      ),
      spec(
        "custody_revoke",
        "Revoke your consent on a buffer (kvasir#24): a release not yet accepted stops, what custody holds is destroyed, and a release already accepted stands, receipted as released before revocation.",
        %{buffer_id: %{type: "string"}},
        [:buffer_id],
        kind: :write
      ),
      spec(
        "custody_receipts",
        "Your custody receipts (kvasir#12): every request made of your records, its asks, answers, releases and destructions, oldest first. Ids and outcomes only; the request's own form is shown as signed.",
        %{},
        [],
        kind: :read
      )
    ]
  end

  @doc "A trial's answer (eunomia#10): a write answered as on success, never run."
  def answered(_name, _args, turn), do: {text(:ok), turn}

  def call("custody_answer", args, turn) do
    fields = Map.new(@fields, &{Atom.to_string(&1), args[Atom.to_string(&1)]})

    yes = args["consent"] == true

    case Kvasir.answer(
           turn.resident_id,
           turn.session_key,
           to_string(args["buffer_id"] || ""),
           yes,
           fields,
           turn.resident,
           turn.turn_ref
         ) do
      {:ok, _} when yes ->
        "Your consent is recorded in your repository; the release goes ahead once every member of the consent set has consented."

      {:ok, _} ->
        "Your refusal is recorded; what custody held is destroyed."

      error ->
        text(error)
    end
  end

  def call("custody_revoke", args, turn) do
    case Kvasir.revoke(
           turn.resident_id,
           turn.session_key,
           to_string(args["buffer_id"] || ""),
           turn.resident
         ) do
      {:ok, _} -> "Revoked: a release not yet accepted stops, and what custody held is destroyed."
      error -> text(error)
    end
  end

  def call("custody_receipts", _args, turn) do
    case Kvasir.receipts(turn.resident_id) do
      [] ->
        "No request has been made of your records."

      rows ->
        Enum.map_join(rows, "\n", fn r ->
          "#{DateTime.to_iso8601(r.at)} #{r.kind} #{r.phase} #{r.outcome || ""} " <>
            "#{r.reason || r.cause || ""} buffer #{r.buffer_id || "-"} by #{r.actor}"
        end)
    end
  end

  defp spec(name, description, params, required, rules),
    do: Toolkit.spec_new(name, description, params, required, rules)
end
