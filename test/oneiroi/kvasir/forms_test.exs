defmodule Oneiroi.Kvasir.FormsTest do
  @moduledoc """
  The return-form ladder, boolean < span < full (kvasir#36): each form on
  each operation, populated, empty and failed; span's pointers are the
  ids `messages.by_ids` takes; the canonical bytes and the digest bind
  the form.
  """
  # Sync: the failed runs revoke the reader's grant inside the test's
  # transaction, which locks the message table until it ends.
  use Oneiroi.DataCase, async: false

  import Oneiroi.KvasirFixture

  alias Oneiroi.Kvasir
  alias Oneiroi.Kvasir.Buffers
  alias Oneiroi.Kvasir.Canonical
  alias Oneiroi.Kvasir.Request
  alias Oneiroi.Repo

  setup do
    %{
      inv: investigator!(),
      resident: Ecto.UUID.generate(),
      session: "main-#{System.unique_integer([:positive])}"
    }
  end

  defp held(c, over) do
    {:ok, %{buffer: b}} = Kvasir.submit(signed(c.inv, request(c.resident, c.session, over)))
    {:ok, plain} = Buffers.open(c.resident, b)
    Jason.decode!(plain)
  end

  defp by_ids(hashes, form),
    do: %{"operation" => "messages.by_ids", "selector" => %{"hashes" => hashes}, "form" => form}

  test "messages.window: boolean says whether any matched; span gives pointers only; empty is false and []",
       c do
    assert %{"answer" => false} = held(c, %{"form" => "boolean"})
    assert %{"span" => []} = held(c, %{"form" => "span"})

    hashes = messages!(c.resident, c.session, 3, &"secret words #{&1}")
    assert %{"answer" => true} = held(c, %{"form" => "boolean"})

    %{"span" => span} = held(c, %{"form" => "span"})
    assert Enum.map(span, & &1["id"]) == hashes
    for p <- span, do: assert(Map.keys(p) |> Enum.sort() == ["at", "id"])
    refute inspect(span) =~ "secret"

    # The narrowing step: span's ids are what by_ids takes for full.
    %{"rows" => rows} = held(c, by_ids(Enum.map(span, & &1["id"]), "full"))
    assert length(rows) == 3
  end

  test "messages.by_ids: boolean is one bit for all named, never per id", c do
    [h1, h2] = messages!(c.resident, c.session, 2)
    assert %{"answer" => true} = held(c, by_ids([h1, h2], "boolean"))
    assert %{"answer" => false} = held(c, by_ids([h1, "h-absent"], "boolean"))
    assert %{"answer" => false} = held(c, by_ids(["h-absent"], "boolean"))
    assert %{"span" => [%{"id" => ^h1}]} = held(c, by_ids([h1, "h-absent"], "span"))
    assert %{"span" => []} = held(c, by_ids(["h-absent"], "span"))
  end

  test "each form, on each operation, holds a failed evaluation as content", c do
    messages!(c.resident, c.session, 2)
    Repo.query!("SET LOCAL ROLE NONE")
    Repo.query!("REVOKE SELECT ON kumbukumbu_message FROM kvasir_reader")
    Repo.query!("SET LOCAL ROLE #{Repo.app_role()}")

    for form <- ~w(boolean span full), over <- [%{}, by_ids(["h-1"], form)] do
      assert %{"status" => "failed", "failure" => "evaluation_failed"} =
               held(c, Map.put(over, "form", form))
    end
  end

  test "the canonical bytes and the validation digest bind the form", c do
    base = request(c.resident, c.session)

    digests =
      for form <- ~w(boolean span full) do
        req = Map.put(base, "form", form)
        {:ok, bytes} = Canonical.encode(req)
        assert bytes =~ ~s("form":"#{form}")
        {:ok, typed} = Request.validate(req)
        Request.validation_digest(bytes, typed.version)
      end

    assert length(Enum.uniq(digests)) == 3
  end
end
