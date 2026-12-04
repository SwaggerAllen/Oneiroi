defmodule Mix.Tasks.Oneiroi.Investigator do
  @shortdoc "Kvasir's investigator: keygen, submit, status, release, read, mcp"
  @moduledoc """
  An investigator's command line for Kvasir (kvasir#37); see
  `sdk/investigator/README.md`. Run through
  `sdk/investigator/bin/investigator.sh`, which builds quietly first.

      keygen --url URL [--force]    make the key (0600), print the public key
      public-key                    print the public key again
      credential ID                 save the credential id Settings shows
      submit FILE...                one request a file, or a file holding an array; several is a batch
      status SUBMISSION [--resident R]
      release SUBMISSION [--resident R --buffer B]
      read SUBMISSION [--resident R --mailbox M]
      mcp                           the local MCP server, on stdio

  `--profile NAME` picks a profile (default `default`). Each call prints
  the platform's answer as JSON, `{http_status, body}`, and exits 1 when
  the status is 400 or above.
  """
  use Mix.Task

  alias Oneiroi.SDK.Investigator
  alias Oneiroi.SDK.Investigator.MCP

  @switches [
    profile: :string,
    url: :string,
    force: :boolean,
    resident: :string,
    buffer: :string,
    mailbox: :string
  ]

  @impl Mix.Task
  def run(argv) do
    {opts, args, _} = OptionParser.parse(argv, strict: @switches)
    dir = Investigator.dir(opts[:profile] || "default")
    command(args, opts, dir)
  end

  defp command(["keygen"], opts, dir) do
    with {:ok, public} <- Investigator.keygen(dir, opts[:force] || false) do
      if opts[:url], do: Investigator.save(dir, %{"url" => opts[:url]})

      Mix.shell().info("""
      The key is at #{Path.join(dir, "key.json")} (0600). Paste this public key into
      Settings > Connections > Investigator keys, then run `credential <id>` with the id it shows:

      #{public}\
      """)
    end
    |> done()
  end

  defp command(["public-key"], _opts, dir),
    do: dir |> Investigator.public_key() |> printed()

  defp command(["credential", id], _opts, dir) do
    Investigator.save(dir, %{"credential" => id})
    Mix.shell().info("credential #{id} saved in #{Path.join(dir, "investigator.json")}")
  end

  defp command(["submit" | [_ | _] = files], _opts, dir) do
    with {:ok, requests} <- read_requests(files) do
      Investigator.submit(Investigator.config(dir), requests)
    end
    |> answered()
  end

  defp command(["status", s], opts, dir),
    do: dir |> Investigator.config() |> Investigator.status(s, opts) |> answered()

  defp command(["release", s], opts, dir),
    do: dir |> Investigator.config() |> Investigator.release(s, opts) |> answered()

  defp command(["read", s], opts, dir),
    do: dir |> Investigator.config() |> Investigator.read(s, opts) |> answered()

  defp command(["mcp"], _opts, dir), do: MCP.serve(dir)

  defp command(_other, _opts, _dir), do: Mix.raise(@moduledoc)

  defp read_requests(files) do
    Enum.reduce_while(files, {:ok, []}, fn f, {:ok, acc} ->
      with {:ok, text} <- File.read(f),
           {:ok, json} <- JSON.decode(text) do
        {:cont, {:ok, acc ++ List.wrap(json)}}
      else
        _ -> {:halt, {:error, "#{f} is no JSON request"}}
      end
    end)
  end

  defp printed({:ok, text}), do: Mix.shell().info(text)
  defp printed({:error, why}), do: Mix.raise(why)

  defp done({:ok, _}), do: :ok
  defp done(:ok), do: :ok
  defp done({:error, why}), do: Mix.raise(why)

  defp answered({:ok, %{"http_status" => status} = answer}) do
    Mix.shell().info(JSON.encode!(answer))
    if status >= 400, do: exit({:shutdown, 1})
  end

  defp answered({:error, why}), do: Mix.raise("not sent: " <> why)
end
