defmodule Oneiroi.Truss.Releases do
  @moduledoc """
  The daemon's releases, served to setup from `TRUSS_RELEASE_DIR`
  (truss#3, contract §12 Q1's lean): one tarball per target, named
  `oneiroi_truss-<target>.tar.gz`; setup checks each against the SHA-256
  pinned in `truss/releases.json`. Empty, serving is off.
  """

  alias Oneiroi.Config
  alias Oneiroi.Truss.Error

  @targets ~w(darwin-arm64 darwin-x86_64 linux-x86_64)

  @doc "The release targets."
  @spec targets() :: [String.t()]
  def targets, do: @targets

  @doc "The path of a target's release, when it is served here."
  @spec path(String.t()) :: {:ok, String.t()} | {:error, term()}
  def path(target) when target in @targets do
    dir = Config.fetch!(:truss, :release_dir)
    file = if dir != "", do: Path.join(dir, "oneiroi_truss-#{target}.tar.gz")

    if file && File.regular?(file),
      do: {:ok, file},
      else: missing(target)
  end

  def path(target), do: missing(target)

  defp missing(target),
    do:
      {:error,
       Error.new(:truss_release_missing, :truss_releases_path_missing,
         refusal: "release_missing",
         target: target
       )}
end
