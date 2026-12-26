defmodule Oneiroi.Seshat.MemoryReports.AnnotationRefreshWorker do
  @moduledoc """
  At deploy, replace numbered annotations and their indexed chunks (seshat/memory_reports#2).
  The successful index run is the durable receipt, keyed by resident and
  this refresh's UUID. A retry after a partial render can repeat every write.
  """
  use Oneiroi.Worker,
    queue: :seshat_nightly,
    unique: [
      period: :infinity,
      keys: [:resident_id],
      states: [:available, :scheduled, :executing, :retryable]
    ]

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Journal
  alias Oneiroi.Seshat.Journal.Journals
  alias Oneiroi.Seshat.Journal.Scenes
  alias Oneiroi.Seshat.Library
  alias Oneiroi.Seshat.Store.IndexRun
  alias Oneiroi.Seshat.Store.MemoryFiling

  @actor Actor.new(:job, "seshat_annotation_refresh")
  @run_id "e68cebc5-415c-4497-8369-f37a3d947662"

  def run(%{"resident_id" => id}) do
    days = pending(id)

    if days == [] do
      :ok
    else
      with :ok <- render(id, days),
           {:ok, _} <-
             Library.index_run(id, @actor, refresh: &selected?(&1, days), run_id: @run_id) do
        :ok
      end
    end
  end

  def run(_) do
    for r <- AgathosDaimon.residents(), r.state != "fork", pending(r.id) != [], reduce: :ok do
      :ok ->
        case Jobs.enqueue(__MODULE__, %{"resident_id" => r.id}) do
          {:ok, _} -> :ok
          error -> error
        end

      error ->
        error
    end
  end

  defp pending(id) do
    Scope.resident(id, fn ->
      if Repo.exists?(from(r in IndexRun, where: r.resident_id == ^id and r.id == ^@run_id)) do
        []
      else
        Repo.all(
          from(f in MemoryFiling,
            where:
              f.resident_id == ^id and f.kind == "correction" and
                f.record_kind in ["journal_row", "scene"],
            distinct: true,
            select: fragment("split_part(?, '#', 1)", f.subject)
          )
        )
      end
    end)
  end

  defp render(id, days) do
    Enum.reduce_while(days, :ok, fn path, :ok ->
      [kind, day] = String.split(path, "/")
      renderer = if kind == "journal", do: Journals, else: Scenes

      case renderer.rerender(id, day, @actor) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp selected?(path, days) do
    case Journal.journals_day_of(path) do
      {:ok, day} -> "journal/#{day}" in days
      :error -> Path.rootname(path) in days
    end
  end
end
