defmodule Oneiroi.Truss.Releases do
  @moduledoc """
  The daemon's releases (truss#3), built by a stage of the app's own
  image and served from `TRUSS_RELEASE_DIR`: `releases.json`, written by
  the same build as `{version, targets: {<target>: <sha256>}}`, and one
  binary per target at `<version>/oneiroi-truss-<target>`. Only the
  version the manifest names is served, so a path names one build's
  binary for good. Empty, serving is off.
  """

  alias Oneiroi.Config
  alias Oneiroi.Truss.Error

  @targets ~w(darwin-arm64 darwin-x86_64 linux-x86_64 linux-arm64)

  @doc "The release targets."
  @spec targets() :: [String.t()]
  def targets, do: @targets

  @doc """
  The manifest this build serves: its version and each target's SHA-256,
  with the bytes it was read from (the answer's body, so its ETag is the
  file's).
  """
  @spec manifest() ::
          {:ok, %{version: String.t(), targets: map(), body: binary()}} | {:error, term()}
  # The directory is the platform's own setting, the file name fixed.
  # sobelow_skip ["Traversal.FileModule"]
  def manifest do
    with {:ok, dir} <- dir(),
         {:ok, body} <- File.read(Path.join(dir, "releases.json")),
         {:ok, %{"version" => version, "targets" => %{} = targets}} when is_binary(version) <-
           Jason.decode(body) do
      {:ok, %{version: version, targets: targets, body: body}}
    else
      _none -> {:error, missing(nil)}
    end
  end

  @doc """
  The served binary for `version` and `target`, with its SHA-256 from the
  manifest: only the manifest's version and one of its targets, and the
  file name built from them, never the caller's.
  """
  @spec binary(String.t(), String.t()) ::
          {:ok, %{path: String.t(), sha256: String.t()}} | {:error, term()}
  def binary(version, target) when target in @targets do
    with {:ok, %{version: ^version, targets: %{^target => sha}}} when is_binary(sha) <- manifest(),
         {:ok, dir} <- dir(),
         path = Path.join([dir, version, "oneiroi-truss-" <> target]),
         true <- File.regular?(path) do
      {:ok, %{path: path, sha256: sha}}
    else
      _none -> {:error, missing(target)}
    end
  end

  def binary(_version, target), do: {:error, missing(target)}

  defp dir do
    case Config.fetch!(:truss, :release_dir) do
      "" -> :off
      dir -> {:ok, dir}
    end
  end

  defp missing(target),
    do:
      Error.new(:truss_release_missing, :truss_releases_path_missing,
        refusal: "release_missing",
        target: target
      )
end
