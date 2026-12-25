defmodule Mix.Tasks.Oneiroi.Seshat.Citations.CitationMigration do
  @shortdoc "Asks each resident, then rewrites every citation to its canonical form, once"
  @moduledoc """
  `mix oneiroi.seshat.citation_migration` (seshat#150): one pass of the
  citation migration over every scope, in seshat#149's order, after the
  identity rebuild. Each resident not asked yet is asked, once, with the
  strings that would change; each who said yes is run, one commit with
  its map; each house is run; once every scope is done the platform is
  marked, and the refusal at write (seshat#148) is on. Run it again to
  carry on as residents answer. Each platform write whose citation would
  not have resolved for its resident is printed as a finding.

  Never run by itself, and not as part of a deploy: an operator runs it,
  with `APSU_SERVER_NAME` set. Prints each scope's outcome.
  """
  use Mix.Task
  use Boundary, classify_to: Oneiroi.Seshat

  @impl Mix.Task
  def run(_args) do
    Mix.Task.run("app.start")
    {:ok, %{scopes: scopes, done: done}} = Oneiroi.Seshat.citation_migration()

    Enum.each(scopes, fn {{kind, id}, result} ->
      Mix.shell().info("#{kind} #{id}: #{inspect(result, limit: 5)}")
    end)

    # A platform write passes unchecked; one whose citation would not
    # have resolved is named here (seshat#148's exemption).
    Enum.each(Oneiroi.Seshat.citation_platform_findings(), fn f ->
      Mix.shell().info(
        "platform write by #{f["by"]} at #{f["at"]}: #{f["citation"]} would not resolve for #{f["scope"]}: #{f["words"]}"
      )
    end)

    Mix.shell().info(
      if done,
        do: "migration complete: the platform is marked and the refusal at write is on",
        else: "migration not complete: residents still to answer or be run"
    )
  end
end
