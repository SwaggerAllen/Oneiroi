defmodule Oneiroi.Kvasir.ConsentTest do
  @moduledoc """
  Phases 2 and 3 of db-access-consent §11 (kvasir#17–#28): the ask and its
  door (T-C3, T-C4, T-C8, T-C14's door half, T-E1's ask), the answer, the
  grant and its attestation chain (T-R1, T-R2), release through the gate
  and the mailbox (T-R4, T-R5, T-P1's gate and mailbox, T-A2), silence
  (T-C5), the key lost on a restart (q3), and the emergency path (T-X1).
  """
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]
  import Oneiroi.KvasirFixture

  alias Oneiroi.Apsu.Clock.Fake
  alias Oneiroi.Kvasir.Attestation
  alias Oneiroi.Kvasir.Buffers
  alias Oneiroi.Kvasir.Canonical
  alias Oneiroi.Kvasir.Credentials
  alias Oneiroi.Kvasir.Custody
  alias Oneiroi.Kvasir.Door
  alias Oneiroi.Kvasir.Emergency
  alias Oneiroi.Kvasir.Gate
  alias Oneiroi.Kvasir.Grants
  alias Oneiroi.Kvasir.KeyStore
  alias Oneiroi.Kvasir.Mailbox
  alias Oneiroi.Kvasir.Reaper
  alias Oneiroi.Kvasir.Receipts
  alias Oneiroi.Kvasir.ReceiptsRender
  alias Oneiroi.Kvasir.Release
  alias Oneiroi.Kvasir.Request
  alias Oneiroi.Kvasir.Revocation
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian.Repos

  defmodule Capture do
    def deliver(resident, text) do
      send(self(), {:letter, resident, text})
      :ok
    end
  end

  defmodule Undeliverable do
    def deliver(_r, _t),
      do: Oneiroi.KvasirFixture.undelivered()
  end

  setup do
    resident = Ecto.UUID.generate()
    session = "main-#{System.unique_integer([:positive])}"
    %{inv: investigator!(), resident: resident, session: session}
  end

  defp held!(c, over \\ %{}) do
    {:ok, st} =
      Custody.submit(signed(c.inv, request(c.resident, c.session, over)), letters: Capture)

    assert_received {:letter, _, text}
    {st.buffer, text}
  end

  defp fields_of(c, buffer) do
    [ask] = Door.asks(c.resident, buffer)
    {:ok, fields, _view} = Door.reconstruct(c.resident, ask.submission_id)
    fields
  end

  defp answer(c, buffer, yes, fields \\ nil) do
    Grants.answer(c.resident, %{
      party: "resident:#{c.resident}",
      session: c.session,
      buffer_id: buffer,
      consent: yes,
      fields: fields || fields_of(c, buffer)
    })
  end

  defp kinds(resident),
    do: for(r <- Receipts.feed(resident), do: {r.kind, r.phase, r.outcome, r.reason || r.cause})

  describe "the ask, at her door" do
    test "goes once to each party of the scope's set, with the eight fields and the request as signed",
         c do
      messages!(c.resident, c.session, 3)
      {buffer, text} = held!(c)

      assert [%{party: party}] = Door.asks(c.resident, buffer)
      assert party == "resident:#{c.resident}"
      for f <- Attestation.fields(), do: assert(text =~ "- #{f}: ")
      assert text =~ "consent releases the answer, whatever it is"
      assert {"consent_set", "outcome", "completed", nil} in kinds(c.resident)

      # T-C4: sent exactly once.
      [ask] = Door.asks(c.resident, buffer)
      assert {:ok, _} = Door.ask(c.resident, ask.submission_id, letters: Capture)
      refute_received {:letter, _, _}
    end

    test "T-C3 and T-E1: populated and empty runs ask the same set and render asks that differ only by id",
         c do
      {empty, a} = held!(c, %{"submission" => "same-a"})
      messages!(c.resident, c.session, 5)
      {full, b} = held!(c, %{"submission" => "same-b"})

      assert Enum.map(Door.asks(c.resident, empty), & &1.party) ==
               Enum.map(Door.asks(c.resident, full), & &1.party)

      scrub = fn text, buffer, sub ->
        digest = fields_of(c, buffer)["validation_digest"]

        text
        |> String.replace(buffer, "B")
        |> String.replace(digest, "D")
        |> String.replace(sub, "S")
      end

      assert scrub.(a, empty, "same-a") == scrub.(b, full, "same-b")
    end

    test "T-C14 (door half): a swapped or unminted buffer id is refused at the door, receipted",
         c do
      {other, _} = held!(c)
      req = request(c.resident, c.session)
      s = signed(c.inv, req)
      {:ok, bytes} = Canonical.encode(req)
      {:ok, sig} = Base.url_decode64(s["signature"], padding: false)
      {:ok, typed} = Request.validate(req)

      for {buffer, kind} <- [
            {other, :kvasir_door_mint_mismatch},
            {"0000000000000000000000000Z", :kvasir_door_unminted}
          ] do
        id = Ecto.UUID.generate()

        owner_scope(c.resident, fn ->
          Repo.insert_all("kvasir_submission", [
            %{
              id: Ecto.UUID.dump!(id),
              resident_id: Ecto.UUID.dump!(c.resident),
              credential_id: c.inv.id,
              submission_ref: "forged-#{System.unique_integer([:positive])}",
              canonical: bytes,
              signature: sig,
              operation_version: typed.version,
              validation_digest: "x",
              state: "held",
              buffer_id: buffer,
              submitted_at: DateTime.utc_now()
            }
          ])
        end)

        assert {:error, %{kind: ^kind}} = Door.ask(c.resident, id, letters: Capture)
        assert {"denied", "outcome", "refused", Atom.to_string(kind)} in kinds(c.resident)
      end

      refute_received {:letter, _, _}
    end

    test "T-C8: a request sent again under a new id is receipted as a repeat", c do
      {_b, _} = held!(c, %{"submission" => "first"})
      {_b2, _} = held!(c, %{"submission" => "again"})
      assert Enum.count(kinds(c.resident), &match?({"repeat", _, _, _}, &1)) == 1
    end
  end

  describe "the answer and the grant" do
    test "a decision that differs from the ask is no consent; the ask stands", c do
      {buffer, _} = held!(c)
      wrong = Map.put(fields_of(c, buffer), "purpose", "something else")
      assert {:error, %{kind: :kvasir_decision_mismatch}} = answer(c, buffer, true, wrong)
      assert Attestation.of(c.resident, buffer) == []
      assert {:error, %{kind: :kvasir_no_grant}} = Grants.fetch(c.resident, buffer)
    end

    test "a refusal destroys the buffer, receipted", c do
      {buffer, _} = held!(c)
      assert {:ok, _} = answer(c, buffer, false)
      assert Buffers.binding(c.resident, buffer) == :none
      assert {"destruction", "outcome", "completed", "refused"} in kinds(c.resident)
      assert {:error, %{kind: :kvasir_ask_closed}} = answer(c, buffer, true)
    end

    test "consent records an attested event in her repository, and the release reaches the mailbox once",
         c do
      messages!(c.resident, c.session, 3)
      {buffer, _} = held!(c)
      assert {:ok, att} = answer(c, buffer, true)

      assert {:ok, event} =
               Attestation.verify(c.resident, att, %{
                 buffer: buffer,
                 kind: "consent",
                 parties: ["resident:#{c.resident}"]
               })

      assert event["fields"]["buffer_id"] == buffer
      assert {:ok, mb} = Release.release(c.resident, buffer)

      sig = :crypto.sign(:eddsa, :none, "kvasir-mailbox:" <> mb, [c.inv.private, :ed25519])
      assert {:ok, bytes} = Mailbox.read(c.resident, mb, c.inv.id, sig)
      assert %{"status" => "ok", "rows" => [_, _, _]} = Jason.decode!(bytes)

      # Consumed: the buffer is gone, and T-R2: a replay serves nothing.
      assert Buffers.binding(c.resident, buffer) == :none
      assert {"destruction", "outcome", "completed", "consumed"} in kinds(c.resident)
      assert {"acceptance", "outcome", "completed", nil} in kinds(c.resident)
      assert {:error, %{kind: :kvasir_no_grant}} = Release.release(c.resident, buffer)

      # Another investigator cannot read it.
      other = investigator!()
      bad = :crypto.sign(:eddsa, :none, "kvasir-mailbox:" <> mb, [other.private, :ed25519])

      assert {:error, %{kind: :kvasir_mailbox_denied}} =
               Mailbox.read(c.resident, mb, other.id, bad)

      assert Mailbox.purge(c.resident, "inc-1") == 1
      assert {:error, _} = Mailbox.read(c.resident, mb, c.inv.id, sig)
    end
  end

  describe "T-R1: a grant resolves against attested consent, or is denied by the link that failed" do
    setup c do
      {buffer, _} = held!(c)
      {:ok, att} = answer(c, buffer, true)
      %{buffer: buffer, att: att}
    end

    defp forge(c, att_over, grant_over \\ %{}) do
      buffer = c.buffer
      id = Ecto.UUID.generate()
      {:ok, real} = Grants.fetch(c.resident, buffer)
      [a | _] = Attestation.of(c.resident, buffer)

      row =
        owner_scope(c.resident, fn ->
          Repo.one(
            from(x in "kvasir_attestation",
              where: x.id == type(^a.id, :binary_id),
              select: %{
                path: x.path,
                commit_sha: x.commit_sha,
                content_digest: x.content_digest,
                session_key: x.session_key
              }
            )
          )
        end)

      owner_scope(c.resident, fn ->
        Repo.insert_all("kvasir_attestation", [
          Map.merge(
            %{
              id: Ecto.UUID.dump!(id),
              resident_id: Ecto.UUID.dump!(c.resident),
              buffer_id: buffer,
              decision_kind: "consent",
              party: "resident:#{c.resident}",
              session_key: row.session_key,
              repository: "resident:#{c.resident}",
              path: row.path,
              commit_sha: row.commit_sha,
              content_digest: row.content_digest,
              attested_at: DateTime.utc_now()
            },
            att_over
          )
        ])

        # The real grant is append-only; a forged one replaces it only
        # by a platform-scoped delete, as a compromised writer might.
        Repo.query!("SELECT set_config('oneiroi.scope', 'platform', true)")
        Repo.query!("DELETE FROM kvasir_grant WHERE buffer_id = $1", [buffer])
        Repo.query!("SELECT set_config('oneiroi.scope', 'resident', true)")

        Repo.insert_all("kvasir_grant", [
          Map.merge(
            %{
              buffer_id: buffer,
              resident_id: Ecto.UUID.dump!(c.resident),
              submission_id: Ecto.UUID.dump!(real.submission_id),
              validation_digest: real.validation_digest,
              form: real.form,
              credential_id: real.credential_id,
              incident: real.incident,
              attestations: [Ecto.UUID.dump!(id)],
              expires_at: real.expires_at,
              granted_at: DateTime.utc_now()
            },
            grant_over
          )
        ])
      end)
    end

    test "each forged link is its own named denial, at the gate", c do
      cases = [
        {%{repository: "resident:#{Ecto.UUID.generate()}"}, %{}, :kvasir_attestation_repository},
        {%{party: "resident:#{Ecto.UUID.generate()}"}, %{}, :kvasir_attestation_member},
        {%{content_digest: String.duplicate("0", 64)}, %{}, :kvasir_attestation_history},
        {%{commit_sha: String.duplicate("f", 40)}, %{}, :kvasir_attestation_history},
        {%{path: "custody/nowhere.json"}, %{}, :kvasir_attestation_unavailable},
        {%{}, %{validation_digest: "tampered"}, :kvasir_grant_unresolved},
        {%{}, %{incident: "inc-other"}, :kvasir_grant_unresolved}
      ]

      for {att, grant, kind} <- cases do
        forge(c, att, grant)

        assert {:error, %{kind: ^kind}} = Gate.authorize(c.resident, c.buffer),
               inspect({att, grant})
      end

      assert {"denied", "outcome", "refused", "kvasir_attestation_repository"} in kinds(
               c.resident
             )
    end
  end

  describe "release, revocation and expiry" do
    setup c do
      messages!(c.resident, c.session, 2)
      {buffer, _} = held!(c)
      {:ok, _} = answer(c, buffer, true)
      %{buffer: buffer}
    end

    test "T-R4: revoked before acceptance, the release stops at the mailbox; the buffer is destroyed",
         c do
      {:ok, %{token: token, mailbox: mb}} = Gate.authorize(c.resident, c.buffer)

      {:ok, _} =
        Revocation.revoke(c.resident, %{
          party: "resident:#{c.resident}",
          session: c.session,
          buffer_id: c.buffer
        })

      assert {:error, _} = Release.deliver(c.resident, c.buffer, token, mb)
      refute Mailbox.accepted?(c.resident, c.buffer)
      assert {"revocation", "outcome", "revoked_in_flight", nil} in kinds(c.resident)
      assert Buffers.binding(c.resident, c.buffer) == :none
    end

    test "T-R4: revoked after acceptance, the release stands, receipted so", c do
      assert {:ok, _mb} = Release.release(c.resident, c.buffer)

      {:ok, _} =
        Revocation.revoke(c.resident, %{
          party: "resident:#{c.resident}",
          session: c.session,
          buffer_id: c.buffer
        })

      assert {"revocation", "outcome", "released_before_revocation", nil} in kinds(c.resident)
    end

    test "T-R5: past its expiry the grant releases nothing", c do
      Fake.advance(3 * 86_400)
      assert {:error, %{kind: :kvasir_expired}} = Gate.authorize(c.resident, c.buffer)
    end

    test "T-A2: a forged or replayed token dies at the mailbox", c do
      {:ok, g} = Grants.verify(c.resident, c.buffer)
      {:ok, bytes} = Buffers.open(c.resident, c.buffer)

      assert {:error, %{kind: :kvasir_token_invalid}} =
               Mailbox.accept(c.resident, %{
                 token: "forged",
                 mailbox: "mb-" <> c.buffer,
                 buffer: c.buffer,
                 bytes: bytes,
                 grant: g
               })

      {:ok, %{token: t, mailbox: mb}} = Gate.authorize(c.resident, c.buffer)

      assert {:error, %{kind: :kvasir_digest_mismatch}} =
               Mailbox.accept(c.resident, %{
                 token: t,
                 mailbox: mb,
                 buffer: c.buffer,
                 bytes: "other bytes",
                 grant: g
               })

      # The refused token is dead: the right bytes now fail too.
      assert {:error, %{kind: :kvasir_token_invalid}} =
               Mailbox.accept(c.resident, %{
                 token: t,
                 mailbox: mb,
                 buffer: c.buffer,
                 bytes: bytes,
                 grant: g
               })
    end

    test "T-P1: an acceptance that cannot write its record does not complete", c do
      defmodule NoAcceptance do
        def write(_r, %{kind: "acceptance"}), do: Oneiroi.KvasirFixture.unwritten()
        defdelegate write(r, attrs), to: Oneiroi.Kvasir.Receipts
      end

      assert {:error, %{kind: :kvasir_acceptance_unwritten}} =
               Release.release(c.resident, c.buffer, receipts: NoAcceptance)

      refute Mailbox.accepted?(c.resident, c.buffer)
      assert Buffers.binding(c.resident, c.buffer) != :none
    end
  end

  describe "the reaper" do
    test "T-C5: silence to expiry is refusal: each silent member receipted, the buffer destroyed",
         c do
      {buffer, _} = held!(c)
      Fake.advance(3 * 86_400)
      :ok = Reaper.run(%{})

      assert {"denial", "outcome", "refused", "kvasir_consent_silent"} in kinds(c.resident)
      assert {"destruction", "outcome", "completed", "refused"} in kinds(c.resident)
      assert Buffers.binding(c.resident, buffer) == :none
    end

    test "q3: a buffer whose key was lost on a restart is destroyed as key_lost, never left held",
         c do
      {buffer, _} = held!(c)
      :ok = KeyStore.destroy(buffer)
      :ok = Reaper.run(%{})

      assert {"destruction", "outcome", "completed", "key_lost"} in kinds(c.resident)
      assert Buffers.binding(c.resident, buffer) == :none
    end
  end

  describe "T-X1: the emergency path" do
    defp emergency!(c, role) do
      {public, private} = :crypto.generate_key(:eddsa, :ed25519)
      id = "em-#{System.unique_integer([:positive])}"
      :ok = Credentials.register(id, "operator", public, role)

      req = %{
        "incident" => "inc-x",
        "residents" => [c.resident],
        "reason" => "the table is going",
        "minutes" => 10
      }

      {:ok, bytes} = Canonical.encode(req)

      sig =
        Base.url_encode64(:crypto.sign(:eddsa, :none, bytes, [private, :ed25519]), padding: false)

      %{"request" => req, "credential" => id, "signature" => sig}
    end

    test "off by default", c do
      assert {:error, %{kind: :kvasir_emergency_off}} =
               Emergency.open(emergency!(c, "emergency"), letters: Capture)
    end

    test "on: an investigator's credential opens nothing; an unwritable disclosure opens nothing",
         c do
      configure(%{{:kvasir, :emergency} => true})

      assert {:error, %{kind: :kvasir_emergency_credential}} =
               Emergency.open(emergency!(c, "investigator"), letters: Capture)

      assert {:error, %{kind: :kvasir_disclosure_unwritten}} =
               Emergency.open(emergency!(c, "emergency"), letters: Undeliverable)

      assert {"emergency", "outcome", "failed", nil} in kinds(c.resident)
    end

    test "on: disclosed before it opens, every read receipted, containment on close", c do
      configure(%{{:kvasir, :emergency} => true})
      messages!(c.resident, c.session, 2)

      assert {:ok, w} = Emergency.open(emergency!(c, "emergency"), letters: Capture)
      assert_received {:letter, _, letter}
      assert letter =~ "You are told before it begins"

      assert {:ok, [_, _]} = Emergency.read(w, request(c.resident, c.session))
      assert :ok = Emergency.close(w)

      assert {:error, %{kind: :kvasir_emergency_closed}} =
               Emergency.read(w, request(c.resident, c.session))

      assert Enum.count(kinds(c.resident), &match?({"emergency", "outcome", "completed", _}, &1)) ==
               2
    end
  end

  describe "her repository" do
    test "kvasir#30, #32: her consent is a consents document, and her receipts are rendered there by another writer",
         c do
      {buffer, _} = held!(c)
      {:ok, _} = answer(c, buffer, true)
      {:ok, files} = Repos.list({:resident, c.resident}, "consents")
      assert [%{path: path}] = files
      body = Repos.text({:resident, c.resident}, path)
      assert body =~ "kind: consents"
      assert {:ok, %{"decision" => "consent", "actor" => _}} = Attestation.event(body)

      :ok = ReceiptsRender.run(%{"resident_id" => c.resident})
      receipts = Repos.text({:resident, c.resident}, "receipts/custody.md")
      assert receipts =~ "kind: receipts"
      assert receipts =~ "prefetch outcome"
      refute receipts =~ "message 1"
    end

    test "kvasir#34: the prefetch has finished when no intent waits for its outcome", c do
      {buffer, _} = held!(c)
      [ask] = Door.asks(c.resident, buffer)
      refute Receipts.prefetch_pending?(c.resident, ask.submission_id)
    end
  end
end
