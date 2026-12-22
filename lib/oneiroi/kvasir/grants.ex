defmodule Oneiroi.Kvasir.Grants do
  @moduledoc """
  The grant (db-access-consent §6, §5.5, kvasir#21): unanimous, one
  buffer's, never re-executed.

  `settle/2` runs on every answer:
  - one refusal destroys the buffer, receipted as refused;
  - consent from every party of the consent set records the grant: the
    buffer, its validation digest, the granted rung, the investigator,
    the incident, the expiry, and the attestation of each consent.

  `verify/2` is the check both verifiers run, each on its own (§4.4):
  the gate before it authorizes, custody before it delivers. It
  re-reads the grant, re-verifies every consent's attestation chain
  against her repository, re-derives the eight fields from the signed
  submission and compares them with each consent event, and checks
  revocation and expiry. The first link that fails is the denial:
  - `kvasir_no_grant`
  - `kvasir_grant_unresolved`
  - `kvasir_revoked`
  - `kvasir_expired`
  - an attestation's own kind.

  A grant serves its buffer and nothing else (§5.9). With the buffer
  destroyed there is nothing to serve, so a replay is denied (T-R2).
  """

  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kvasir.Attestation
  alias Oneiroi.Kvasir.Buffers
  alias Oneiroi.Kvasir.ConsentSet
  alias Oneiroi.Kvasir.Destruction
  alias Oneiroi.Kvasir.Door
  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Kvasir.Receipts
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @doc """
  A party's answer, recorded at her door (`Door.answer/2`), then the
  buffer settled: the door records and the grant follows, never the
  other way round.
  """
  @spec answer(String.t(), map()) :: {:ok, String.t()} | {:error, Error.t()}
  def answer(resident, %{buffer_id: buffer} = decision) do
    with {:ok, _id} = recorded <- Door.answer(resident, decision) do
      :ok = settle(resident, buffer)
      recorded
    end
  end

  @doc "Settles a buffer after an answer: destroyed on any refusal, granted when every party consented."
  @spec settle(String.t(), String.t()) :: :ok
  def settle(resident, buffer),
    do: Independence.within(:custody, fn -> do_settle(resident, buffer) end)

  defp do_settle(resident, buffer) do
    asks = Door.asks(resident, buffer)
    decided = Attestation.of(resident, buffer)

    cond do
      asks == [] ->
        :ok

      Enum.any?(decided, &(&1.kind == "refusal")) ->
        _ = Destruction.destroy(resident, hd(asks).submission_id, buffer, "refused")
        :ok

      MapSet.subset?(
        MapSet.new(asks, & &1.party),
        MapSet.new(for(d <- decided, d.kind == "consent", do: d.party))
      ) ->
        grant(resident, buffer, hd(asks).submission_id, decided)

      true ->
        :ok
    end
  end

  defp grant(resident, buffer, submission_id, decided) do
    {:ok, fields, view} = Door.reconstruct(resident, submission_id)

    # Custody enforces unanimity and records the grant (§4.2), on its
    # own role and pool (kvasir#17).
    Independence.as(:custody, fn ->
      Scope.resident(resident, fn ->
        Repo.insert_all(
          "kvasir_grant",
          [
            %{
              buffer_id: buffer,
              resident_id: dump(resident),
              submission_id: dump(submission_id),
              validation_digest: fields["validation_digest"],
              form: fields["return_rung"],
              credential_id: view.credential,
              incident: view.incident,
              attestations: for(d <- decided, d.kind == "consent", do: dump(d.id)),
              expires_at: view.expiry,
              granted_at: Clock.now()
            }
          ],
          on_conflict: :nothing
        )
      end)
    end)

    :ok
  end

  @doc "Verifies a buffer's grant whole: the grant, or the named denial."
  @spec verify(String.t(), String.t()) :: {:ok, map()} | {:error, Error.t()}
  def verify(resident, buffer),
    do: Independence.within(:custody, fn -> do_verify(resident, buffer) end)

  defp do_verify(resident, buffer) do
    with {:ok, g} <- fetch(resident, buffer),
         :ok <- live(resident, g),
         {:ok, fields, view} <- Door.reconstruct(resident, g.submission_id),
         :ok <- bound(g, fields, view),
         :ok <- consents(resident, g, fields, view) do
      {:ok, Map.merge(g, %{fields: fields, session: view.session})}
    end
  end

  @doc "Whether a buffer has a revocation recorded by the machinery."
  @spec revoked?(String.t(), String.t()) :: boolean()
  def revoked?(resident, buffer),
    do: Independence.within(:custody, fn -> do_revoked_q(resident, buffer) end)

  defp do_revoked_q(resident, buffer),
    do: Enum.any?(Attestation.of(resident, buffer), &(&1.kind == "revocation"))

  @doc "The buffer's grant row, or `kvasir_no_grant`."
  @spec fetch(String.t(), String.t()) :: {:ok, map()} | {:error, Error.t()}
  def fetch(resident, buffer),
    do: Independence.within(:custody, fn -> do_fetch(resident, buffer) end)

  defp do_fetch(resident, buffer) do
    case Scope.resident(resident, fn ->
           Repo.one(
             from(g in "kvasir_grant",
               where: ^tenant(),
               where: g.buffer_id == ^buffer,
               select: %{
                 buffer_id: g.buffer_id,
                 submission_id: type(g.submission_id, :binary_id),
                 validation_digest: g.validation_digest,
                 form: g.form,
                 credential_id: g.credential_id,
                 incident: g.incident,
                 attestations: g.attestations,
                 expires_at: type(g.expires_at, :utc_datetime_usec)
               }
             )
           )
         end) do
      nil -> {:error, Error.new(:kvasir_no_grant, :kvasir_grants_fetch)}
      g -> {:ok, %{g | attestations: Enum.map(g.attestations, &load/1)}}
    end
  end

  defp live(resident, g) do
    cond do
      revoked?(resident, g.buffer_id) ->
        {:error, Error.new(:kvasir_revoked, :kvasir_grants_revoked)}

      DateTime.compare(g.expires_at, Clock.now()) != :gt ->
        {:error, Error.new(:kvasir_expired, :kvasir_grants_expired)}

      # Granted before the background prefetch stored it (kvasir#34):
      # refused by name, the release tried again once it is ready.
      Buffers.binding(resident, g.buffer_id) == :none and
          Receipts.prefetch_pending?(resident, g.submission_id) ->
        {:error, Error.new(:kvasir_buffer_pending, :kvasir_grants_pending)}

      Buffers.binding(resident, g.buffer_id) == :none ->
        {:error, Error.new(:kvasir_no_grant, :kvasir_grants_destroyed)}

      true ->
        :ok
    end
  end

  defp bound(g, fields, view) do
    if g.validation_digest == fields["validation_digest"] and g.form == fields["return_rung"] and
         g.credential_id == view.credential and g.incident == view.incident and
         g.buffer_id == fields["buffer_id"],
       do: :ok,
       else: {:error, Error.new(:kvasir_grant_unresolved, :kvasir_grants_bound)}
  end

  defp consents(resident, g, fields, view) do
    parties = ConsentSet.parties(resident, view.session)
    expect = %{buffer: g.buffer_id, kind: "consent", parties: parties}

    results = Enum.map(g.attestations, &Attestation.verify(resident, &1, expect))

    case Enum.find(results, &match?({:error, _}, &1)) do
      {:error, _} = denied ->
        denied

      nil ->
        events = for {:ok, e} <- results, do: e

        if MapSet.new(events, & &1["party"]) == MapSet.new(parties) and
             Enum.all?(events, &(&1["fields"] == fields)),
           do: :ok,
           else: {:error, Error.new(:kvasir_grant_unresolved, :kvasir_grants_consents)}
    end
  end

  defp load(bin) when byte_size(bin) == 16, do: Ecto.UUID.load(bin) |> elem(1)
  defp load(id), do: id

  defp dump(id) do
    {:ok, bin} = Ecto.UUID.dump(id)
    bin
  end
end
