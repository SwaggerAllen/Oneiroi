defmodule Oneiroi.TrussDaemon.Update do
  @moduledoc """
  The daemon keeps itself at the release its platform serves (truss#3).
  A minute after it starts and every six hours after, it reads the
  platform's `<url>/setup/truss/releases.json`; when the version named
  there is not its own and the manifest pins a binary for this machine's
  target, it downloads `<url>/setup/truss/<version>/<target>`, checks its
  SHA-256 against the manifest's, writes it beside the running one under
  the install directory (`~/.oneiroi/truss/<version>/oneiroi-truss`),
  moves `current` to it, and stops, so its job starts the new binary. A
  download whose hash is not the manifest's is dropped and nothing moves.

  Nothing is fetched from anywhere but the platform the daemon is
  registered with (dioscuri#8). Only a daemon installed the way setup
  installs it (a `current` link in the install directory, run from its
  binary) updates itself, and never while a permission prompt waits on
  it: the next check tries again.
  """

  use GenServer

  require Logger

  @first_ms 60_000
  @every_ms 6 * 60 * 60 * 1000
  @binary "oneiroi-truss"

  @typedoc "`{:ok, body}` or `{:error, reason}` for a URL."
  @type fetch :: (String.t() -> {:ok, binary()} | {:error, term()})

  @doc """
  Starts the checks. Options: `url` (the platform, a `URI`), `version`
  (its own), `install_dir`, `busy?` (true while a prompt waits), and for
  tests `fetch`, `target`, `managed?`, `on_installed`, `first_ms` and
  `every_ms`.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @doc "This machine's release target, or nil when no release is built for it."
  @spec target() :: String.t() | nil
  def target, do: target(:os.type(), to_string(:erlang.system_info(:system_architecture)))

  @doc false
  @spec target({atom(), atom()}, String.t()) :: String.t() | nil
  def target({:unix, :darwin}, arch),
    do:
      if(String.starts_with?(arch, ["aarch64", "arm"]), do: "darwin-arm64", else: "darwin-x86_64")

  def target({:unix, :linux}, "x86_64" <> _rest), do: "linux-x86_64"
  def target({:unix, :linux}, "aarch64" <> _rest), do: "linux-arm64"
  def target(_os, _arch), do: nil

  @doc """
  What a manifest says to do: `:current` when its version is ours or it
  pins nothing for `target`, `{:update, version, sha256}` otherwise.
  """
  @spec decide(binary(), String.t(), String.t() | nil) ::
          :current | {:update, String.t(), String.t()} | {:error, String.t()}
  def decide(_body, _own, nil), do: :current

  def decide(body, own, target) do
    case JSON.decode(body) do
      {:ok, %{"version" => ^own}} ->
        :current

      {:ok, %{"version" => version, "targets" => %{} = targets}} when is_binary(version) ->
        pinned(version, targets[target])

      _other ->
        {:error, "the manifest is not {version, targets}"}
    end
  end

  defp pinned(_version, nil), do: :current

  defp pinned(version, sha) do
    if is_binary(sha) and version_ok?(version) and sha256?(sha),
      do: {:update, version, sha},
      else: {:error, "the manifest's version or hash is malformed"}
  end

  @doc """
  Installs `bytes` as `version` under `install_dir` when their SHA-256 is
  `sha`: the binary written through a temporary file, `0755`, then
  `current` moved to its directory in one rename. Anything else leaves
  the install as it was.
  """
  @spec install(Path.t(), String.t(), binary(), String.t()) :: :ok | {:error, String.t()}
  def install(install_dir, version, bytes, sha) do
    cond do
      not version_ok?(version) ->
        {:error, "version #{inspect(version)} is malformed"}

      hex(bytes) != sha ->
        {:error, "the download's SHA-256 is not the manifest's"}

      true ->
        dir = Path.join(install_dir, version)
        dest = Path.join(dir, @binary)
        tmp = dest <> ".new"
        link_tmp = Path.join(install_dir, "current.new")

        with :ok <- File.mkdir_p(dir),
             :ok <- File.write(tmp, bytes),
             :ok <- File.chmod(tmp, 0o755),
             :ok <- File.rename(tmp, dest),
             _gone <- File.rm(link_tmp),
             :ok <- File.ln_s(version, link_tmp),
             :ok <- File.rename(link_tmp, Path.join(install_dir, "current")) do
          :ok
        else
          {:error, reason} -> {:error, "installing failed (#{inspect(reason)})"}
        end
    end
  end

  @doc "The install directory setup writes, `~/.oneiroi/truss`."
  @spec default_install_dir() :: Path.t()
  def default_install_dir, do: Path.join([System.user_home!(), ".oneiroi", "truss"])

  @doc """
  Whether this daemon is setup's install: run from its binary (Burrito
  names it in `__BURRITO_BIN_PATH`) with a `current` link beside it.
  """
  @spec managed?(Path.t()) :: boolean()
  def managed?(install_dir) do
    System.get_env("__BURRITO_BIN_PATH") not in [nil, ""] and
      match?({:ok, _}, File.read_link(Path.join(install_dir, "current")))
  end

  # -- the checks -----------------------------------------------------------

  @impl GenServer
  def init(opts) do
    install_dir = Keyword.get(opts, :install_dir) || default_install_dir()

    state = %{
      url: Keyword.fetch!(opts, :url),
      version: Keyword.fetch!(opts, :version),
      install_dir: install_dir,
      busy?: Keyword.get(opts, :busy?, fn -> false end),
      fetch: Keyword.get(opts, :fetch, &fetch/1),
      target: Keyword.get_lazy(opts, :target, &target/0),
      managed?: Keyword.get_lazy(opts, :managed?, fn -> managed?(install_dir) end),
      on_installed: Keyword.get(opts, :on_installed, fn -> System.stop(0) end),
      every_ms: Keyword.get(opts, :every_ms, @every_ms)
    }

    if state.managed? and state.target,
      do: Process.send_after(self(), :check, Keyword.get(opts, :first_ms, @first_ms))

    {:ok, state}
  end

  @impl GenServer
  def handle_info(:check, state) do
    case check(state) do
      :installed ->
        state.on_installed.()

      outcome ->
        if outcome != :current, do: Logger.warning("truss update: #{outcome}")
        Process.send_after(self(), :check, state.every_ms)
    end

    {:noreply, state}
  end

  def handle_info(_other, state), do: {:noreply, state}

  defp check(state) do
    base = state.url |> URI.to_string() |> String.trim_trailing("/")

    with {:ok, body} <- state.fetch.(base <> "/setup/truss/releases.json"),
         {:update, version, sha} <- decide(body, state.version, state.target),
         false <- state.busy?.(),
         {:ok, bytes} <-
           state.fetch.("#{base}/setup/truss/#{URI.encode(version)}/#{state.target}"),
         :ok <- install(state.install_dir, version, bytes, sha) do
      Logger.notice("truss update: installed #{version}; stopping so its job starts it")
      :installed
    else
      :current -> :current
      true -> "a permission prompt is waiting; the next check tries again"
      {:error, reason} -> "not updated (#{inspect(reason)}); the next check tries again"
    end
  end

  defp fetch(url) do
    ssl = [
      verify: :verify_peer,
      cacertfile: CAStore.file_path(),
      depth: 4,
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]

    request = {String.to_charlist(url), [{~c"user-agent", ~c"oneiroi-truss"}]}

    case :httpc.request(:get, request, [ssl: ssl, timeout: 120_000, autoredirect: false],
           body_format: :binary
         ) do
      {:ok, {{_v, 200, _r}, _headers, body}} -> {:ok, body}
      {:ok, {{_v, status, _r}, _headers, _body}} -> {:error, {:status, status}}
      {:error, reason} -> {:error, reason}
    end
  end

  # A version names a directory: SemVer with build metadata, nothing that
  # could leave the install directory.
  defp version_ok?(version),
    do:
      Regex.match?(~r/\A[0-9A-Za-z.+-]{1,64}\z/, version) and version not in [".", ".."] and
        not String.contains?(version, "..")

  defp sha256?(sha), do: Regex.match?(~r/\A[0-9a-f]{64}\z/, sha)

  defp hex(bytes), do: :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)
end
