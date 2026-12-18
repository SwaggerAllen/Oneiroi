# Local post-seed check. Exercise the actual endpoint and its signed cookies
# without opening a listener. Only run against the disposable Mix test DB.
import Plug.Conn
import Plug.Test
alias OneiroiWeb.Endpoint

:test = Mix.env()
"oneiroi_test_" <> _ = System.fetch_env!("PGDATABASE")
manifest = Jason.decode!(File.read!("/tmp/oneiroi-staging.json"))

for {size, other} <- [{"small", "aged"}, {"aged", "small"}] do
  witness = manifest[size]
  credentials = Jason.encode!(Map.take(witness, ~w(email password)))

  login =
    conn(:post, "/v1/session", credentials)
    |> put_req_header("origin", "https://oneiroi.test")
    |> put_req_header("content-type", "application/json")
    |> Endpoint.call([])

  201 = login.status

  try do
    get = fn path, status ->
      response = conn(:get, "/v1/" <> path) |> recycle_cookies(login) |> Endpoint.call([])
      ^status = response.status
      Jason.decode!(response.resp_body)
    end

    %{"email" => email, "residents" => [resident]} = get.("me", 200)
    true = email == witness["email"]
    %{"rows" => rows} = witness

    Oneiroi.Scope.resident(resident, fn ->
      %{rows: [[^rows]]} =
        Oneiroi.Repo.query!("SELECT count(*) FROM kumbukumbu_context_injection")
    end)

    %{"tasks" => [task]} = get.("household/queue", 200)
    true = task["title"] == witness["title"]
    %{"layers" => [[activity]]} = get.("household/queue/tasks/#{witness["number"]}", 200)
    true = activity["binding"]["words"] == witness["words"]
    true = activity["name"] == witness["activity"]
    get.("household/queue/tasks/#{manifest[other]["number"]}", 404)
  after
    logout =
      conn(:delete, "/v1/session")
      |> recycle_cookies(login)
      |> put_req_header("origin", "https://oneiroi.test")
      |> Endpoint.call([])

    204 = logout.status
  end
end

IO.puts("Both fixture logins, histories, tasks, cross-household denials and logouts passed.")
