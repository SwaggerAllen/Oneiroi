defmodule Mix.Tasks.Oneiroi.Seshat.Citations.IdentityRebuild do
  @shortdoc "Binds every citation occurrence from its own history, once, before the migration"
  @moduledoc """
  `mix oneiroi.seshat.identity_rebuild [--rebind]` (seshat#149): the
  identity rebuild. The server's key first (apsu#64), generated if it
  has none; then every resident's lineages and path history from her
  library stream, every house's and succession workspace's from its
  repository's history, every occurrence bound from the citing record's
  own history; then the platform's mark, which the migration (seshat
  #150) and the refusal at write (seshat#148) check. Idempotent: a
  re-run binds only what is not bound yet, or with `--rebind` every
  occurrence again from the same history.

  Never run by itself, and not as part of a deploy: an operator runs it
  once, before the migration. Prints each scope's figures and the
  fingerprint.
  """
  use Mix.Task
  use Boundary, classify_to: Oneiroi.Seshat

  @impl Mix.Task
  def run(args) do
    {opts, _rest, _} = OptionParser.parse(args, strict: [rebind: :boolean])
    Mix.Task.run("app.start")

    case Oneiroi.Seshat.identity_rebuild(rebind: Keyword.get(opts, :rebind, false)) do
      {:ok, %{fingerprint: fingerprint, scopes: scopes}} ->
        Mix.shell().info("server key: #{fingerprint}")
        Enum.each(scopes, fn {{kind, id}, result} -> print(kind, id, result) end)
        Mix.shell().info("rebuild complete: the platform is marked")

      {:error, %{scopes: scopes, failed: failed}} ->
        Enum.each(scopes, fn {{kind, id}, result} -> print(kind, id, result) end)
        Mix.raise("the rebuild failed for #{length(failed)} scopes; the platform is not marked")
    end
  end

  defp print(kind, id, {:ok, figures}),
    do: Mix.shell().info("#{kind} #{id}: #{inspect(figures)}")

  defp print(kind, id, {:error, reason}),
    do: Mix.shell().error("#{kind} #{id}: failed, #{Exception.message(reason)}")
end
