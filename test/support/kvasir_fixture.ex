defmodule Oneiroi.KvasirFixture do
  @moduledoc """
  An investigator for the custody tests: a fresh Ed25519 key registered
  under a fresh credential id, requests built in the closed language and
  signed over their canonical bytes, and transcript rows written
  straight into `kumbukumbu_message` under the resident's scope.
  """

  use Boundary, top_level?: true, deps: [Oneiroi, Oneiroi.Kvasir, Ecto]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kvasir.Canonical
  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @doc """
  Runs `fun` under a resident's scope as the database owner: what a test
  does that no component's role may (forging a grant, probing a trigger),
  now that the application is walled off from Kvasir's tables (kvasir#33).
  """
  def owner_scope(resident, fun) do
    Repo.query!("SET LOCAL ROLE NONE")

    try do
      Scope.resident(resident, fun)
    after
      Repo.query!("SET LOCAL ROLE #{Repo.app_role()}")
    end
  end

  @doc "The refusal an unwritable receipts feed answers with (T-P1)."
  def unwritten,
    do: {:error, Error.new(:kvasir_receipt_unwritten, :kvasir_test_unwritable)}

  @doc "The refusal an undeliverable letter answers with."
  def undelivered, do: {:error, Error.new(:kvasir_letter_undelivered, :kvasir_test_letters)}

  @doc "A registered investigator: `%{id, public, private}`."
  def investigator! do
    {public, private} = :crypto.generate_key(:eddsa, :ed25519)
    id = "inv-#{System.unique_integer([:positive])}"
    :ok = Oneiroi.Kvasir.register_credential(id, "test investigator", public)
    %{id: id, public: public, private: private}
  end

  @doc "A `messages.window` request over the whole day, with `over` merged in."
  def request(resident, session, over \\ %{}) do
    now = Clock.now()

    Map.merge(
      %{
        "submission" => "s-#{System.unique_integer([:positive])}",
        "operation" => "messages.window",
        "scope" => %{
          "resident" => resident,
          "session" => session,
          "from" => DateTime.to_iso8601(DateTime.add(now, -86_400)),
          "to" => DateTime.to_iso8601(DateTime.add(now, 3_600))
        },
        "selector" => %{},
        "projection" => ["sequence", "role", "content"],
        "order" => "asc",
        "limit" => 10,
        "form" => "full",
        "justification" => "Tracing why turn t-1 failed to capture.",
        "provider" => "claude-code:test",
        "purpose" => "incident diagnosis",
        "disposition" => "diagnosis only",
        "expiry" => DateTime.to_iso8601(DateTime.add(now, 2 * 86_400)),
        "incident" => "inc-1"
      },
      over
    )
  end

  @doc "The signed submission for `request`."
  def signed(inv, request) do
    {:ok, bytes} = Canonical.encode(request)
    sig = :crypto.sign(:eddsa, :none, bytes, [inv.private, :ed25519])

    %{
      "request" => request,
      "credential" => inv.id,
      "signature" => Base.url_encode64(sig, padding: false)
    }
  end

  @doc "Writes `n` messages into a resident's session; returns their hashes."
  def messages!(resident, session, n, content \\ &"message #{&1}") do
    now = Clock.now()
    {:ok, r} = Ecto.UUID.dump(resident)
    {:ok, a} = Ecto.UUID.dump(Ecto.UUID.generate())

    rows =
      for i <- 1..n do
        %{
          resident_id: r,
          account_id: a,
          session_key: session,
          sent_at: DateTime.add(now, -60 + i),
          hash: "h-#{session}-#{i}",
          turn_ref: "t-#{i}",
          sequence: i,
          position: 0,
          role: if(rem(i, 2) == 0, do: "assistant", else: "user"),
          content: content.(i)
        }
      end

    Scope.resident(resident, fn -> Repo.insert_all("kumbukumbu_message", rows) end)
    Enum.map(rows, & &1.hash)
  end
end
