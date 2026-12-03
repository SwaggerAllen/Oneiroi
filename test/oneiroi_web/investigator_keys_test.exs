defmodule OneiroiWeb.InvestigatorKeysTest do
  @moduledoc """
  A witness's investigator keys from Settings (kvasir#25, Andrew's q8
  ruling): registered, listed without the key, retired, and never
  another witness's to see or retire. A registered key's signature opens
  custody's investigator path; a retired one's does not.
  """
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Kvasir.Credentials

  setup do
    a = Fixtures.account!()
    b = Fixtures.account!()
    {:ok, ta, _} = Oneiroi.Gaia.issue_token(a.id, "t", Actor.new(:witness, a.id))
    {:ok, tb, _} = Oneiroi.Gaia.issue_token(b.id, "t", Actor.new(:witness, b.id))
    %{a: ta, b: tb}
  end

  defp as(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  test "registered, listed, and retired by its own witness alone", c do
    {public, private} = :crypto.generate_key(:eddsa, :ed25519)

    conn =
      post(as(c.a), "/v1/investigator-keys", %{label: "laptop", public_key: Base.encode64(public)})

    assert %{"id" => id, "label" => "laptop"} = json_response(conn, 201)

    assert [%{"id" => ^id, "active" => true} = key] =
             json_response(get(as(c.a), "/v1/investigator-keys"), 200)

    refute Map.has_key?(key, "public_key")
    assert json_response(get(as(c.b), "/v1/investigator-keys"), 200) == []

    sig = :crypto.sign(:eddsa, :none, "bytes", [private, :ed25519])
    assert :ok = Credentials.verify(id, "bytes", sig)

    assert delete(as(c.b), "/v1/investigator-keys/#{id}").status == 404
    assert delete(as(c.a), "/v1/investigator-keys/#{id}").status == 204
    assert {:error, %{kind: :kvasir_credential_unknown}} = Credentials.verify(id, "bytes", sig)

    bad = post(as(c.a), "/v1/investigator-keys", %{label: "x", public_key: "not a key"})
    assert inspect(json_response(bad, 422)) =~ "kvasir_key_invalid"
  end
end
