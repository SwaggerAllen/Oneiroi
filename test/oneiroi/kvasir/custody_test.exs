defmodule Oneiroi.Kvasir.CustodyTest do
  @moduledoc """
  Phase 1 of db-access-consent §11 (kvasir#3–#14): the closed request
  language (T-V2–V4), the canonical binding's custody half (T-V1), the
  buffers (T-C1 interface, T-C2, T-C9, T-C10's buffer half, T-C13), the
  mint (T-C14's mint half), the receipts spine (T-C6's schema, T-P1's
  custody writer) and evaluation opacity at the submission API and the
  receipts (T-E1's custody half).
  """
  use Oneiroi.DataCase, async: true

  import ExUnit.CaptureLog
  import Oneiroi.KvasirFixture

  alias Oneiroi.Apsu.Clock.Fake
  alias Oneiroi.Kvasir
  alias Oneiroi.Kvasir.Buffers
  alias Oneiroi.Kvasir.Canonical
  alias Oneiroi.Kvasir.Custody
  alias Oneiroi.Kvasir.Executor
  alias Oneiroi.Kvasir.KeyStore
  alias Oneiroi.Kvasir.MintAuthority
  alias Oneiroi.Kvasir.Receipts
  alias Oneiroi.Kvasir.Request
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  setup do
    resident = Ecto.UUID.generate()
    session = "main-#{System.unique_integer([:positive])}"
    %{inv: investigator!(), resident: resident, session: session}
  end

  defp kinds(resident),
    do: for(r <- Receipts.feed(resident), do: {r.kind, r.phase, r.outcome, r.reason})

  defp payload(resident, buffer) do
    {:ok, plain} = Buffers.open(resident, buffer)
    Jason.decode!(plain)
  end

  describe "T-V2: the schema is closed, and everything unknown fails closed" do
    test "each unknown or out-of-type piece is refused at its own door, receipted, never run",
         c do
      cases = [
        {%{"operation" => "messages.everything"}, :kvasir_operation_unknown},
        {%{"join" => "kumbukumbu_session"}, :kvasir_field_unknown},
        {%{"where" => "1=1"}, :kvasir_field_unknown},
        {%{"selector" => %{"roles" => ["user' OR '1'='1"]}}, :kvasir_value_invalid},
        {%{"selector" => %{"sql" => "content ILIKE '%x%'"}}, :kvasir_value_invalid},
        {%{"projection" => ["content; DROP TABLE kumbukumbu_message"]},
         :kvasir_projection_disallowed},
        {%{"projection" => ["account_id"]}, :kvasir_projection_disallowed},
        {%{"order" => "random()"}, :kvasir_value_invalid},
        {%{"limit" => 51}, :kvasir_limit_invalid},
        {%{"limit" => nil}, :kvasir_limit_invalid},
        {%{"form" => "everything"}, :kvasir_value_invalid},
        {%{"form" => "boolean"}, :kvasir_form_unbuilt}
      ]

      for {over, kind} <- cases do
        req = request(c.resident, c.session, over)
        assert {:error, %{kind: ^kind}} = Kvasir.submit(signed(c.inv, req)), inspect(over)
      end

      # Two conversations in one scope is not expressible.
      two = request(c.resident, c.session, %{})
      two = put_in(two, ["scope", "session"], [c.session, "other"])
      assert {:error, %{kind: :kvasir_scope_invalid}} = Kvasir.submit(signed(c.inv, two))

      # Each receipted as a refusal with its rule; none reached a buffer.
      refused = for {"request", "outcome", "refused", why} <- kinds(c.resident), do: why
      assert length(refused) == length(cases) + 1
      assert "kvasir_operation_unknown" in refused
      refute Enum.any?(kinds(c.resident), &match?({"prefetch", _, _, _}, &1))
    end

    test "a submission whose signature does not verify is refused before anything is held", c do
      req = request(c.resident, c.session)
      s = signed(c.inv, req)
      tampered = put_in(s, ["request", "limit"], 11)
      assert {:error, %{kind: :kvasir_signature_invalid}} = Kvasir.submit(tampered)
      assert Receipts.feed(c.resident) == []
    end
  end

  describe "T-V1 (custody half): the canonical request and the operation version, bound together" do
    test "the validation digest binds the canonical bytes and the executed operation's version",
         c do
      req = request(c.resident, c.session)
      {:ok, bytes} = Canonical.encode(req)
      {:ok, typed} = Request.validate(req)
      digest = Request.validation_digest(bytes, typed.version)

      assert typed.version =~ ~r/\Amessages\.window@1\+[0-9a-f]{12}\z/
      refute Request.validation_digest(bytes, typed.version <> "x") == digest
      {:ok, other} = Canonical.encode(Map.put(req, "limit", 9))
      refute Request.validation_digest(other, typed.version) == digest

      assert {:ok, %{buffer: buffer}} = Kvasir.submit(signed(c.inv, req))
      assert %{validation_digest: ^digest} = MintAuthority.lookup(buffer)
    end

    test "the receipts render the request from the signed bytes, verified at read", c do
      req = request(c.resident, c.session)
      {:ok, bytes} = Canonical.encode(req)
      assert {:ok, _} = Kvasir.submit(signed(c.inv, req))
      assert [%{request: {:verified, ^bytes}} | _] = Receipts.feed(c.resident)
    end
  end

  describe "T-V3 and T-V4: bounds, scope and reads by construction" do
    test "the operation's own limit and the per-record byte bound hold", c do
      messages!(c.resident, c.session, 12, fn
        1 -> String.duplicate("é", 12_000)
        i -> "message #{i}"
      end)

      req = request(c.resident, c.session, %{"limit" => 5})
      assert {:ok, %{buffer: buffer}} = Kvasir.submit(signed(c.inv, req))
      %{"rows" => rows} = payload(c.resident, buffer)
      assert length(rows) == 5
      assert byte_size(hd(rows)["content"]) <= 16_384
      assert String.valid?(hd(rows)["content"])
    end

    test "scope cannot be overridden: another session's ids return nothing", c do
      theirs = messages!(c.resident, "other-#{System.unique_integer([:positive])}", 3)
      messages!(c.resident, c.session, 3)

      req =
        request(c.resident, c.session, %{
          "operation" => "messages.by_ids",
          "selector" => %{"hashes" => theirs}
        })

      assert {:ok, %{buffer: buffer}} = Kvasir.submit(signed(c.inv, req))
      assert %{"status" => "ok", "rows" => []} = payload(c.resident, buffer)
    end

    test "each operation's reach is its reviewed relation list" do
      for op <- Request.registry(), do: assert(op.relations() == ["kumbukumbu_message"])
    end

    test "the executor cannot write, and row-level security binds it to the resident", c do
      messages!(c.resident, c.session, 2)
      other = Ecto.UUID.generate()
      messages!(other, c.session, 4)

      defmodule Writer do
        def run(_req),
          do: {:ok, Oneiroi.Repo.query!("DELETE FROM kumbukumbu_message").num_rows}
      end

      defmodule Counter do
        def run(_req),
          do: {:ok, Oneiroi.Repo.query!("SELECT count(*) FROM kumbukumbu_message").rows}
      end

      req = %{resident: c.resident}
      assert Executor.reader?()
      assert {:failed, "evaluation_failed"} = Executor.run(Writer, req)
      # No resident filter in its SQL, and still only her rows.
      assert {:ok, [[2]]} = Executor.run(Counter, req)
      # Nothing the executor set outlives it: this test's connection writes.
      assert [_ | _] = messages!(c.resident, "after", 1)
    end
  end

  describe "the buffers" do
    test "T-C1: the verification interface serves the binding, and nothing else", c do
      assert {:ok, %{buffer: buffer}} =
               Kvasir.submit(signed(c.inv, request(c.resident, c.session)))

      assert {:ok, binding} = Buffers.binding(c.resident, buffer)
      assert Map.keys(binding) |> Enum.sort() == [:buffer_id, :digest]
      assert Buffers.binding(c.resident, "0000000000000000000000000Z") == :none
    end

    test "T-C2: destruction survives a restore: the backup holds ciphertext and no key", c do
      messages!(c.resident, c.session, 2)

      assert {:ok, %{buffer: buffer}} =
               Kvasir.submit(signed(c.inv, request(c.resident, c.session)))

      backup = Buffers.record(c.resident, buffer)
      {:ok, key} = KeyStore.fetch(buffer)

      # No column of the record is the key.
      refute key in Map.values(backup)

      sub = hd(Receipts.feed(c.resident)).submission_id
      assert :ok = Custody.destroy(c.resident, sub, buffer, "expired")
      assert KeyStore.fetch(buffer) == :none
      assert Buffers.record(c.resident, buffer) == nil

      # Restored from backup, the ciphertext has no key to open with.
      assert is_binary(backup.ciphertext)
      assert KeyStore.fetch(buffer) == :none

      assert {"destruction", "outcome", "completed", nil} in kinds(c.resident)
    end

    test "T-C9: the same submission again returns its state, never re-run; a changed one under its id is refused",
         c do
      req = request(c.resident, c.session)
      assert {:ok, first} = Kvasir.submit(signed(c.inv, req))
      before = kinds(c.resident)
      assert {:ok, ^first} = Kvasir.submit(signed(c.inv, req))
      assert kinds(c.resident) == before

      changed = Map.put(req, "limit", 3)
      assert {:error, %{kind: :kvasir_submission_reused}} = Kvasir.submit(signed(c.inv, changed))
    end

    test "T-C10 (buffer half): a batch is packaging, one buffer per request", c do
      a = request(c.resident, c.session)
      b = request(c.resident, c.session, %{"limit" => 2})
      bad = request(c.resident, c.session, %{"where" => "1=1"})

      assert [{:ok, %{buffer: x}}, {:ok, %{buffer: y}}, {:error, %{kind: :kvasir_field_unknown}}] =
               Kvasir.submit_batch([signed(c.inv, a), signed(c.inv, b), signed(c.inv, bad)])

      assert x != y
    end

    test "T-C13: the buffer record is write-once, and the receipts append-only", c do
      assert {:ok, %{buffer: buffer}} =
               Kvasir.submit(signed(c.inv, request(c.resident, c.session)))

      assert_raise Postgrex.Error, ~r/write-once/, fn ->
        Scope.resident(c.resident, fn ->
          Repo.query!("UPDATE kvasir_buffer SET content_digest = 'x' WHERE buffer_id = $1", [
            buffer
          ])
        end)
      end

      assert_raise Postgrex.Error, ~r/append-only/, fn ->
        Scope.resident(c.resident, fn ->
          Repo.query!("UPDATE kvasir_receipt SET outcome = 'failed'")
        end)
      end

      assert_raise Postgrex.Error, ~r/append-only/, fn ->
        Scope.resident(c.resident, fn -> Repo.query!("DELETE FROM kvasir_receipt") end)
      end
    end
  end

  describe "T-C14 (the mint's half): the buffer id is not a channel" do
    test "the same signed submission under many references mints one id and one record", c do
      req = request(c.resident, c.session)
      {:ok, bytes} = Canonical.encode(req)
      sig = :crypto.sign(:eddsa, :none, bytes, [c.inv.private, :ed25519])
      m = %{canonical: bytes, signature: sig, credential: c.inv.id, digest: "d1"}

      ids = for n <- 1..5, do: elem(MintAuthority.mint(m, "ref-#{n}"), 1)
      assert [_one] = Enum.uniq(ids)
      assert MintAuthority.count(MintAuthority.identity(bytes, sig)) == 1
    end

    test "two submissions sharing a validation digest mint apart, each bound to its own identity",
         c do
      other = investigator!()
      req = request(c.resident, c.session)
      {:ok, bytes} = Canonical.encode(req)
      a = :crypto.sign(:eddsa, :none, bytes, [c.inv.private, :ed25519])
      b = :crypto.sign(:eddsa, :none, bytes, [other.private, :ed25519])

      {:ok, ia} =
        MintAuthority.mint(%{
          canonical: bytes,
          signature: a,
          credential: c.inv.id,
          digest: "same"
        })

      {:ok, ib} =
        MintAuthority.mint(%{
          canonical: bytes,
          signature: b,
          credential: other.id,
          digest: "same"
        })

      assert ia != ib
      assert MintAuthority.lookup(ia).submission_hash == MintAuthority.identity(bytes, a)
      refute MintAuthority.lookup(ib).submission_hash == MintAuthority.identity(bytes, a)
    end

    test "the mint refuses a signature that does not verify, and custody cannot choose the value",
         c do
      req = request(c.resident, c.session)
      {:ok, bytes} = Canonical.encode(req)

      assert {:error, %{kind: :kvasir_signature_invalid}} =
               MintAuthority.mint(%{
                 canonical: bytes,
                 signature: <<0::512>>,
                 credential: c.inv.id,
                 digest: "d"
               })

      # The mint's function takes no id: there is no argument to choose with.
      refute function_exported?(MintAuthority, :mint, 3)
    end

    test "ids are one fixed format, and their symbols are flat", c do
      ids =
        for _ <- 1..200 do
          req = request(c.resident, c.session)
          {:ok, bytes} = Canonical.encode(req)
          sig = :crypto.sign(:eddsa, :none, bytes, [c.inv.private, :ed25519])

          {:ok, id} =
            MintAuthority.mint(%{
              canonical: bytes,
              signature: sig,
              credential: c.inv.id,
              digest: "d"
            })

          id
        end

      assert Enum.all?(ids, &Regex.match?(~r/\A[0-9A-HJKMNP-TV-Z]{26}\z/, &1))
      assert length(Enum.uniq(ids)) == 200

      # Chi-square over the 25 full symbols of each id, 31 degrees of
      # freedom: 61.1 is the 0.001 critical value.
      symbols = Enum.flat_map(ids, &(&1 |> String.graphemes() |> Enum.take(25)))
      expected = length(symbols) / 32
      freq = Enum.frequencies(symbols)

      chi =
        for(s <- String.graphemes("0123456789ABCDEFGHJKMNPQRSTVWXYZ"), do: Map.get(freq, s, 0))
        |> Enum.map(&((&1 - expected) ** 2 / expected))
        |> Enum.sum()

      assert chi < 61.1
    end
  end

  describe "the receipts spine" do
    test "T-C6: a content-bearing receipt write is refused by the schema, and the refusal receipted",
         c do
      assert {:ok, _} = Kvasir.submit(signed(c.inv, request(c.resident, c.session)))
      sub = hd(Receipts.feed(c.resident)).submission_id

      for bad <- [
            %{
              submission_id: sub,
              kind: "prefetch",
              phase: "outcome",
              actor: "custody",
              rows: [1]
            },
            %{
              submission_id: sub,
              kind: "prefetch",
              phase: "outcome",
              actor: "custody",
              outcome: "3 rows"
            },
            %{
              submission_id: sub,
              kind: "prefetch",
              phase: "outcome",
              actor: "custody",
              buffer_id: "secret text"
            },
            %{
              submission_id: sub,
              kind: "prefetch",
              phase: "outcome",
              actor: "custody",
              reason: :not_a_kind
            }
          ] do
        assert {:error, %{kind: :kvasir_receipt_content}} = Receipts.write(c.resident, bad)
      end

      assert Enum.count(
               kinds(c.resident),
               &(&1 == {"denied", "outcome", "refused", "kvasir_receipt_content"})
             ) == 4
    end

    test "T-C6: a populated run's logs carry no result value", c do
      messages!(c.resident, c.session, 3, &"the sentinel phrase #{&1}")

      log =
        capture_log(fn ->
          assert {:ok, _} = Kvasir.submit(signed(c.inv, request(c.resident, c.session)))
        end)

      refute log =~ "sentinel"
    end

    test "T-P1: with the receipts feed unwritable, nothing is held and nothing runs", c do
      defmodule Unwritable do
        def write(_r, _attrs),
          do: Oneiroi.KvasirFixture.unwritten()
      end

      req = request(c.resident, c.session)

      assert {:error, %{kind: :kvasir_receipt_unwritten}} =
               Custody.submit(signed(c.inv, req), receipts: Unwritable)

      {:ok, bytes} = Canonical.encode(req)
      s = signed(c.inv, req)
      {:ok, sig} = Base.url_decode64(s["signature"], padding: false)
      assert MintAuthority.count(MintAuthority.identity(bytes, sig)) == 0
      assert Receipts.feed(c.resident) == []
    end

    test "T-P1: a prefetch whose intent cannot be written does not run", c do
      defmodule NoPrefetch do
        def write(_r, %{kind: "prefetch"}),
          do: Oneiroi.KvasirFixture.unwritten()

        defdelegate write(r, attrs), to: Oneiroi.Kvasir.Receipts
      end

      assert {:error, %{kind: :kvasir_receipt_unwritten}} =
               Custody.submit(signed(c.inv, request(c.resident, c.session)),
                 receipts: NoPrefetch
               )

      refute Enum.any?(kinds(c.resident), &match?({"prefetch", _, _, _}, &1))
      assert {"request", "outcome", "failed", "kvasir_receipt_unwritten"} in kinds(c.resident)
    end

    test "T-P1: an intent with no outcome is surfaced as dangling", c do
      sub = Ecto.UUID.generate()

      {:ok, _} =
        Receipts.write(c.resident, %{
          submission_id: sub,
          kind: "prefetch",
          phase: "intent",
          actor: "custody"
        })

      Fake.advance(601)
      assert [%{open: :dangling}] = Receipts.feed(c.resident)
    end
  end

  describe "T-E1 (custody half): emptiness is content" do
    test "populated and empty runs answer and receipt alike", c do
      messages!(c.resident, c.session, 4)
      empty = Ecto.UUID.generate()

      {:ok, full} = Kvasir.submit(signed(c.inv, request(c.resident, c.session)))
      {:ok, none} = Kvasir.submit(signed(c.inv, request(empty, c.session)))

      assert Map.keys(full) == Map.keys(none)
      assert full.state == none.state
      assert kinds(c.resident) == kinds(empty)
      assert String.length(full.buffer) == String.length(none.buffer)
    end
  end
end
