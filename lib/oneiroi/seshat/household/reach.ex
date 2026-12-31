defmodule Oneiroi.Seshat.Household.Reach do
  @moduledoc """
  Whether her documents could reach her house (seshat/household#8): for
  up to 50 of her paths, each one's current committed version and its
  reach, her household the audience.

  - `open`: that commit is already published (seshat/library#20), so a
    housemate's follow of a citation pinned there resolves (seshat#147).
  - `promotable`: not published, and her promotion of it at that commit
    would pass every check a promotion makes, run here through the same
    functions the promotion runs (`PromotionChecks`,
    `Library.published_check/4`, `Workspace.participate/2`,
    `Workspace.may_post/2`), never a second statement of them.
  - `held`: her promotion would be refused, or the path has no committed
    version. It never says which check, and carries no commit, so a path
    she has no document at reads as a refused one does.

  It writes nothing: every function it calls only reads. Who may ask is
  the route's (her own witness); her promotion is checked again when she
  makes it.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household.PromotionChecks
  alias Oneiroi.Seshat.Library
  alias Oneiroi.Seshat.Workspace

  @most 50

  @doc "`{:ok, rows}`, one `%{path, commit, reach}` a path in the order asked, or the refusal of a malformed ask."
  @spec reach(String.t(), term()) :: {:ok, [map()]} | {:error, Error.t()}
  def reach(resident_id, paths) when is_list(paths) and paths != [] and length(paths) <= @most do
    if Enum.all?(paths, &is_binary/1),
      do: {:ok, Enum.map(paths, &row(resident_id, house(resident_id), &1))},
      else: malformed()
  end

  def reach(_resident_id, _paths), do: malformed()

  defp malformed,
    do:
      {:error,
       Error.new(:seshat_household_reach_paths, :seshat_household_reach_asked, most: @most)}

  # Her promotion's own first checks: she is in a house she may promote
  # into, and she is a resident the platform knows.
  defp house(resident_id) do
    actor = Actor.new(:resident, resident_id)

    with {:ok, w} <- Workspace.participate(actor, :house),
         :ok <- Workspace.may_post(actor, w),
         {:ok, _resident} <- AgathosDaimon.fetch(resident_id) do
      {:ok, actor, Kumbukumbu.audience("household", w.id)}
    else
      _refused -> :none
    end
  end

  defp row(_resident_id, :none, path), do: held(path)

  defp row(resident_id, {:ok, actor, audience}, path) do
    case Library.published_check(resident_id, path, nil, actor) do
      {:ok, %{path: normal, commit: sha}} ->
        if checks(resident_id, normal, sha, audience) == :ok,
          do: %{path: path, commit: sha, reach: "promotable"},
          else: held(path)

      # Her latest draft is the one published, as her promotion reads it.
      {:error, %{kind: :seshat_publish_already}} ->
        case Library.published_latest(resident_id, path) do
          sha when is_binary(sha) -> %{path: path, commit: sha, reach: "open"}
          nil -> held(path)
        end

      _refused ->
        held(path)
    end
  end

  # The file's checks, as her promotion's tool runs them before it acts:
  # no file is a refusal here, never a pass.
  defp checks(resident_id, path, sha, audience) do
    with :ok <- PromotionChecks.file(resident_id, path, sha, audience),
         do: PromotionChecks.widening(resident_id, path, sha, audience)
  end

  defp held(path), do: %{path: path, commit: nil, reach: "held"}
end
