defmodule Oneiroi.Kvasir.Door do
  @moduledoc """
  The resident's door (db-access-consent §3, kvasir#19): the conversation
  machinery's side of the ask, the answer and the revocation. Custody
  transports asks and cannot author them.

  Before an ask wakes anyone, the door does three things:
  - verifies the investigator's signature against the credential
    registry;
  - reconstructs every field from the signature-verified submission:
    the canonical request, the operation version the registry names
    now, and the validation digest recomputed;
  - checks the buffer id against the mint authority's record: its
    submission identity equal to the one derived from this exact signed
    submission, and its validation digest equal to the recomputed one.

  A failure is refused at the door and receipted as a denied attempt
  (actor `machinery`): `kvasir_door_signature`, `kvasir_door_unminted`,
  `kvasir_door_mint_mismatch`, `kvasir_door_reconstruction`.

  The ask's inputs are the signed submission, the write-once record and
  the mint record, never the evaluated outcome. So populated, empty and
  failed runs render asks that differ only by their ids (T-E1). The ask
  is sent exactly once to each party (`kvasir_ask`, unique on buffer and
  party, T-C4).

  An answer is a structured decision over exactly the eight fields
  (§3). A decision whose fields differ from the door's reconstruction
  is not a consent: it is refused as `kvasir_decision_mismatch`, and the
  ask stands, so she confirms the eight fields explicitly.
  """

  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kvasir.Attestation
  alias Oneiroi.Kvasir.Canonical
  alias Oneiroi.Kvasir.ConsentSet
  alias Oneiroi.Kvasir.Credentials
  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Kvasir.Letters
  alias Oneiroi.Kvasir.MintAuthority
  alias Oneiroi.Kvasir.Receipts
  alias Oneiroi.Kvasir.Request
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @notice "The result may be empty, or the evaluation may have failed; consent releases the answer, whatever it is."

  @doc """
  Admits and sends the ask for a held submission. Its parties, each
  asked once; or the door's refusal, receipted.
  """
  @spec ask(String.t(), String.t(), keyword()) :: {:ok, [String.t()]} | {:error, Error.t()}
  def ask(resident, submission_id, opts \\ []) do
    letters = Keyword.get(opts, :letters, Letters)

    Independence.as(:machinery, fn ->
      with {:ok, fields, view} <- reconstruct(resident, submission_id) do
        parties = ConsentSet.parties(resident, view.session)

        _ =
          Receipts.write(resident, %{
            submission_id: submission_id,
            buffer_id: fields["buffer_id"],
            kind: "consent_set",
            phase: "outcome",
            outcome: "completed",
            actor: "custody"
          })

        text = render(resident, fields, view, parties)
        Enum.each(parties, &send_once(resident, submission_id, fields, &1, text, letters))
        {:ok, parties}
      end
    end)
  end

  @doc """
  The door's reconstruction for a buffer: the eight fields and the
  rest of what the ask shows, from the signed submission, the mint
  record and nothing else; or the denial, receipted.
  """
  @spec reconstruct(String.t(), String.t()) :: {:ok, map(), map()} | {:error, Error.t()}
  def reconstruct(resident, submission_id),
    do: Independence.within(:custody, fn -> do_reconstruct(resident, submission_id) end)

  defp do_reconstruct(resident, submission_id) do
    with %{} = s <- submission(resident, submission_id),
         :ok <- signature(resident, s),
         {:ok, req, typed} <- request(resident, s),
         digest = Request.validation_digest(s.canonical, typed.version),
         :ok <- minted(resident, s, digest) do
      {:ok, fields(s, req, digest),
       %{
         session: req["scope"]["session"],
         canonical: s.canonical,
         version: typed.version,
         justification: req["justification"],
         incident: req["incident"],
         window: {req["scope"]["from"], req["scope"]["to"]},
         expiry: typed.expiry,
         credential: s.credential_id
       }}
    else
      nil -> {:error, Error.new(:kvasir_no_ask, :kvasir_door_no_submission)}
      {:error, _} = denied -> denied
    end
  end

  @doc """
  A party's answer, from its authenticated session: `consent` true or
  false over the eight fields exactly as the ask showed them. The
  machinery records it in her repository with its attestation, receipts
  it, and settles the grant.
  """
  @spec answer(String.t(), map()) :: {:ok, String.t()} | {:error, Error.t()}
  def answer(
        resident,
        %{party: party, session: session, buffer_id: buffer, consent: yes, fields: given} = d
      ) do
    Independence.as(:machinery, fn ->
      with {:ok, ask} <- open_ask(resident, buffer, party),
           {:ok, fields, _view} <- reconstruct(resident, ask.submission_id),
           :ok <- same(fields, given),
           kind = kind(yes),
           {:ok, id} <-
             Attestation.record(resident, %{
               buffer_id: buffer,
               kind: kind,
               party: party,
               session: session,
               turn: Map.get(d, :turn),
               decision: fields
             }) do
        _ =
          Receipts.write(resident, %{
            submission_id: ask.submission_id,
            buffer_id: buffer,
            kind: receipt(yes),
            phase: "outcome",
            outcome: outcome(yes),
            actor: "custody"
          })

        {:ok, id}
      end
    end)
  end

  defp kind(true), do: "consent"
  defp kind(_no), do: "refusal"
  defp receipt(true), do: "grant"
  defp receipt(_no), do: "denial"
  defp outcome(true), do: "completed"
  defp outcome(_no), do: "refused"

  @doc "The asks of a buffer: each party's, with its submission and expiry."
  @spec asks(String.t(), String.t()) :: [map()]
  def asks(resident, buffer),
    do: Independence.within(:custody, fn -> do_asks(resident, buffer) end)

  defp do_asks(resident, buffer) do
    Scope.resident(resident, fn ->
      Repo.all(
        from(a in "kvasir_ask",
          where: ^tenant(),
          where: a.buffer_id == ^buffer,
          select: %{
            party: a.party,
            submission_id: type(a.submission_id, :binary_id),
            ask_hash: a.ask_hash,
            expires_at: type(a.expires_at, :utc_datetime_usec)
          }
        )
      )
    end)
  end

  @doc "Every ask past its expiry with a buffer still held and no grant: the reaper's silence read."
  @spec silent(DateTime.t()) :: [{String.t(), String.t(), String.t()}]
  def silent(now), do: Independence.within(:custody, fn -> do_silent(now) end)

  defp do_silent(now) do
    Scope.platform(fn ->
      Repo.all(
        # oneiroi:allow tenant_predicate: the reaper's silence read over every resident's asks
        from(a in "kvasir_ask",
          join: b in "kvasir_buffer",
          on: b.buffer_id == a.buffer_id,
          left_join: g in "kvasir_grant",
          on: g.buffer_id == a.buffer_id,
          where: a.expires_at <= ^now and is_nil(g.buffer_id),
          distinct: true,
          select:
            {type(a.resident_id, :binary_id), a.buffer_id, type(a.submission_id, :binary_id)}
        )
      )
    end)
  end

  # ---- the ask ----

  defp send_once(resident, submission_id, fields, party, text, letters) do
    {n, _} =
      Scope.resident(resident, fn ->
        Repo.insert_all(
          "kvasir_ask",
          [
            %{
              resident_id: dump(resident),
              buffer_id: fields["buffer_id"],
              submission_id: dump(submission_id),
              party: party,
              ask_hash: Canonical.digest(text),
              asked_at: Clock.now(),
              expires_at: expiry(fields)
            }
          ],
          on_conflict: :nothing,
          conflict_target: [:buffer_id, :party]
        )
      end)

    if n == 1, do: letters.deliver(resident, text), else: :ok
  end

  @doc "The ask as its party reads it: the platform's fields; a refusal names its rule (kvasir#31)."
  @spec render(String.t(), map(), map(), [String.t()]) :: String.t()
  def render(_resident, fields, view, parties) do
    {from, to} = view.window

    lines =
      [
        "An investigator asks to release what custody holds for buffer #{fields["buffer_id"]}.",
        "",
        "Why, in the investigator's words: #{view.justification}",
        "Incident: #{view.incident}. Window: #{from} to #{to}.",
        "",
        "The eight fields (answer with contract (action: \"custody_answer\"), consent yes or no, and these exactly):"
      ] ++
        for(f <- Attestation.fields(), do: "- #{f}: #{fields[f]}") ++
        [
          "",
          "The request as signed (canonical bytes), executed by #{view.version}:",
          view.canonical,
          "",
          "Asked of: #{Enum.join(parties, ", ")}. Silence until #{fields["expiry"]} is a refusal.",
          @notice
        ]

    Enum.join(lines, "\n")
  end

  defp fields(s, req, digest) do
    %{
      "buffer_id" => s.buffer_id,
      "validation_digest" => digest,
      "return_rung" => req["form"],
      "investigator" => "#{s.credential_id} (#{Credentials.name(s.credential_id)})",
      "provider" => req["provider"],
      "purpose" => req["purpose"],
      "disposition" => req["disposition"],
      "expiry" => req["expiry"]
    }
  end

  defp expiry(fields) do
    {:ok, at, 0} = DateTime.from_iso8601(fields["expiry"])
    at
  end

  # ---- the door's checks ----

  defp signature(resident, s) do
    case Credentials.verify(s.credential_id, s.canonical, s.signature) do
      :ok -> :ok
      {:error, _} -> deny(resident, s, Error.new(:kvasir_door_signature, :kvasir_door_signature))
    end
  end

  defp request(resident, s) do
    with {:ok, req} <- Jason.decode(s.canonical),
         {:ok, typed} <- Request.validate(req),
         true <- typed.version == s.operation_version do
      {:ok, req, typed}
    else
      _ -> deny(resident, s, Error.new(:kvasir_door_reconstruction, :kvasir_door_request))
    end
  end

  defp minted(resident, s, digest) do
    identity = MintAuthority.identity(s.canonical, s.signature)

    case s.buffer_id && MintAuthority.lookup(s.buffer_id) do
      %{submission_hash: ^identity, validation_digest: ^digest} ->
        :ok

      nil ->
        deny(resident, s, Error.new(:kvasir_door_unminted, :kvasir_door_unminted))

      _other ->
        deny(resident, s, Error.new(:kvasir_door_mint_mismatch, :kvasir_door_mint))
    end
  end

  defp deny(resident, s, error) do
    _ =
      Receipts.write(resident, %{
        submission_id: s.id,
        buffer_id: s.buffer_id,
        kind: "denied",
        phase: "outcome",
        outcome: "refused",
        reason: error.kind,
        actor: "machinery"
      })

    {:error, error}
  end

  # ---- the answer's checks ----

  defp open_ask(resident, buffer, party) do
    ask = Enum.find(asks(resident, buffer), &(&1.party == party))
    answered = Enum.any?(Attestation.of(resident, buffer), &(&1.party == party))

    cond do
      is_nil(ask) and party not in Enum.map(asks(resident, buffer), & &1.party) and
          asks(resident, buffer) != [] ->
        {:error, Error.new(:kvasir_not_a_party, :kvasir_door_party)}

      is_nil(ask) ->
        {:error, Error.new(:kvasir_no_ask, :kvasir_door_no_ask)}

      answered or DateTime.compare(ask.expires_at, Clock.now()) != :gt ->
        {:error, Error.new(:kvasir_ask_closed, :kvasir_door_closed)}

      true ->
        {:ok, ask}
    end
  end

  defp same(fields, given) when is_map(given) do
    given = Map.new(given, fn {k, v} -> {to_string(k), v} end)

    if Enum.sort(Map.keys(given)) == Enum.sort(Attestation.fields()) and
         Enum.all?(Attestation.fields(), &(to_string(given[&1]) == to_string(fields[&1]))),
       do: :ok,
       else: {:error, Error.new(:kvasir_decision_mismatch, :kvasir_door_fields)}
  end

  defp same(_fields, _given),
    do: {:error, Error.new(:kvasir_decision_mismatch, :kvasir_door_fields_2)}

  defp submission(resident, id) do
    Scope.resident(resident, fn ->
      Repo.one(
        from(s in "kvasir_submission",
          where: s.id == type(^id, :binary_id) and s.state == "held",
          select: %{
            id: type(s.id, :binary_id),
            credential_id: s.credential_id,
            canonical: s.canonical,
            signature: s.signature,
            operation_version: s.operation_version,
            buffer_id: s.buffer_id
          }
        )
      )
    end)
  end

  defp dump(id) do
    {:ok, bin} = Ecto.UUID.dump(id)
    bin
  end
end
