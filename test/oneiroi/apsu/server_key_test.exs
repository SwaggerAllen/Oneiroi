defmodule Oneiroi.Apsu.ServerKeyTest do
  @moduledoc "The server's key and its fingerprint (apsu#64)."
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.ServerKey
  alias Oneiroi.Apsu.Vault
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  test "the server's key is generated once, its private half under the vault, its fingerprint its identifier (apsu#64)" do
    Scope.platform(fn -> Repo.delete_all("apsu_server_key") end)
    assert Oneiroi.Apsu.server_fingerprint() == nil

    assert {:ok, "SHA256:" <> _ = fingerprint} = Oneiroi.Apsu.ensure_server_key()
    assert {:ok, ^fingerprint} = Oneiroi.Apsu.ensure_server_key()
    assert Oneiroi.Apsu.server_fingerprint() == fingerprint

    %{public_key: public} = ServerKey.public()
    assert ServerKey.fingerprint_of(public) == fingerprint

    [sealed] =
      Scope.platform(fn -> Repo.all(from(k in "apsu_server_key", select: k.private_key)) end)

    assert {:ok, private} = Vault.decrypt(sealed)
    assert byte_size(private) == 32 and not String.contains?(sealed, private)
  end
end
