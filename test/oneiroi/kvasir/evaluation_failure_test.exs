defmodule Oneiroi.Kvasir.EvaluationFailureTest do
  @moduledoc """
  T-E1's failed run (db-access-consent §5.7, kvasir#3): an evaluation that
  fails inside custody answers and receipts exactly as a populated one
  does; the failure is held in the buffer, as content.
  """
  # Sync: it revokes the reader's grant inside its transaction, which
  # locks the message table until the test ends.
  use Oneiroi.DataCase, async: false

  import Oneiroi.KvasirFixture

  alias Oneiroi.Kvasir
  alias Oneiroi.Kvasir.Buffers
  alias Oneiroi.Kvasir.Receipts
  alias Oneiroi.Repo

  defp kinds(resident),
    do: for(r <- Receipts.feed(resident), do: {r.kind, r.phase, r.outcome, r.reason})

  test "populated and failed runs answer and receipt alike; the failure is in the buffer" do
    inv = investigator!()
    session = "main-#{System.unique_integer([:positive])}"
    ok = Ecto.UUID.generate()
    bad = Ecto.UUID.generate()
    messages!(ok, session, 3)
    messages!(bad, session, 3)

    {:ok, populated} = Kvasir.submit(signed(inv, request(ok, session)))
    # As the migrator, which granted it; the sandbox rolls it back.
    Repo.query!("SET LOCAL ROLE NONE")
    Repo.query!("REVOKE SELECT ON kumbukumbu_message FROM kvasir_reader")
    Repo.query!("SET LOCAL ROLE #{Repo.app_role()}")
    {:ok, failed} = Kvasir.submit(signed(inv, request(bad, session)))

    assert Map.keys(populated) == Map.keys(failed)
    assert populated.state == failed.state
    assert kinds(ok) == kinds(bad)

    {:ok, plain} = Buffers.open(bad, failed.buffer)
    assert %{"status" => "failed", "failure" => "evaluation_failed"} = Jason.decode!(plain)
  end
end
