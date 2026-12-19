# Only for the loopback rehearsal described in the staging README.
:test = Mix.env()
"oneiroi_test_" <> _ = System.fetch_env!("PGDATABASE")
dir = System.fetch_env!("TEST_TLS_DIR")

Application.put_env(
  :oneiroi,
  OneiroiWeb.Endpoint,
  Keyword.merge(Application.fetch_env!(:oneiroi, OneiroiWeb.Endpoint),
    server: true,
    http: false,
    https: [
      ip: {127, 0, 0, 1},
      port: 18447,
      keyfile: Path.join(dir, "key.pem"),
      certfile: Path.join(dir, "cert.pem")
    ]
  )
)

{:ok, _} = Application.ensure_all_started(:oneiroi)
Process.sleep(:infinity)
