defmodule Oneiroi.Kumbukumbu.Retrieval.RecallReceipts do
  @moduledoc """
  Contentless verification in the same resident scope as the protected
  record (kumbukumbu#223). Even the existence of a receipt is private.
  Never emit to a shared telemetry handler, span, metric or failure log.
  """
  use Ecto.Schema
  import Ecto.Query, only: [from: 2]
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Vault
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @primary_key false
  schema "kumbukumbu_recall_receipts" do
    field(:resident_id, :binary_id)
    field(:at, :utc_datetime_usec)
    field(:receipt, :map, redact: true)
  end

  def delivery(id, ref, version, us, input) when is_integer(version) and version > 6 do
    items = input["returned"]
    bytes = Enum.map_join(items, "\n", & &1["words"])

    write(id, %{
      route: "protected",
      decision: "allowed",
      version: version,
      turn: Vault.recall_digest(ref),
      us: us,
      count: length(items),
      reads: length(input["read"]),
      tokens: input["tokens"],
      digest: Vault.recall_digest(bytes)
    })
  end

  def custody(id, route, turns, bytes) when route in [:export, :import, :transfer] do
    versions = Enum.map(turns, &get_in(&1, ["input", "agreement_version"]))

    if versions != [] and Enum.all?(versions, &(is_integer(&1) and &1 > 6)) do
      write(id, %{
        route: route,
        count: length(turns),
        versions: Enum.frequencies(versions),
        digest: Vault.recall_digest(bytes)
      })
    end
  end

  defp write(id, receipt) do
    Scope.resident(id, fn ->
      Repo.insert!(%__MODULE__{resident_id: id, at: Clock.now(), receipt: receipt}, log: false)
    end)
  end

  def read(%Actor{kind: :resident, id: id}) do
    Scope.resident(id, fn ->
      Repo.all(
        from(r in __MODULE__, where: r.resident_id == ^id, order_by: r.at, select: r.receipt),
        log: false
      )
    end)
  end

  def read(_), do: :unavailable
end
