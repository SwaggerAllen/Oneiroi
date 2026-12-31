defmodule Oneiroi.SimaQian.Library do
  @moduledoc """
  The library port: how an import hands the repository's files to the
  library without this system depending on it, since the library
  depends on records for the repository's path (seshat#12). The
  implementation is named in `SIMA_QIAN_LIBRARY` and read at the call,
  as the schedule's wake and the library's figures are.
  """

  @doc "A filing’s consent history for its reading copy, without any private text."
  @callback memory_consent_history(String.t(), pos_integer()) :: %{
              decisions: [map()],
              periods: [String.t()]
            }

  @doc "Registered files including those restored by event replay."
  @callback documents(String.t()) :: [map()]

  @doc "Adopts every file under the kinds' folders that no document registers, then runs the index once."
  @callback adopt_all(resident_id :: String.t(), actor :: Oneiroi.Actor.t()) ::
              {:ok, %{adopted: [String.t()], skipped: [String.t()], indexed: boolean()}}
              | {:error, term()}

  @doc "Adds journal entries (`%{day, kind, text}`) an import carried from another platform's notes, rendering each day once (sima-qian#19)."
  @callback import_journal(
              resident_id :: String.t(),
              entries :: [map()],
              actor :: Oneiroi.Actor.t()
            ) :: {:ok, non_neg_integer()} | {:error, term()}

  @doc "Registers the files the originals import copied, each `%{path, provenance}`, and runs the index once when any was new (sima-qian#40)."
  @callback adopt_originals(
              resident_id :: String.t(),
              files :: [%{path: String.t(), provenance: map()}],
              actor :: Oneiroi.Actor.t()
            ) :: {:ok, %{adopted: [String.t()], indexed: boolean()}} | {:error, term()}

  @doc "Why the originals import cannot take a path (a hidden name, not text, outside the kinds that take originals), or nil (sima-qian#40)."
  @callback original_refusal(path :: String.t()) :: String.t() | nil

  @doc "The kinds' folders: what an import counts as transferred."
  @callback folders() :: [String.t()]

  @doc "Every folder the library keeps for this resident, her own kinds' among them, each ending in `/`: what the backup commits as the library's (sima-qian#48)."
  @callback kept(resident_id :: String.t()) :: [String.t()]

  @doc "Whether a path is decided into the library one by one (seshat#29, #31): a keepsake at the root, a wiki page, a system note. The import leaves such a file where it is, on offer; the backup commits the root's in a class of their own."
  @callback decided?(path :: String.t()) :: boolean()

  @doc "Why the library cannot hold a path, in words the resident is told, or nil when it can (sima-qian#22)."
  @callback refusal(path :: String.t()) :: String.t() | nil

  @doc "Her citations' identity as her export carries it (sima-qian#88): her name, kinds, path history, bindings and rewrite maps, a JSON-ready map."
  @callback citation_identity(resident_id :: String.t()) :: map()

  @doc "Of the lineage ids an import carries, those a scope here already holds (sima-qian#88): the import is refused on any."
  @callback lineages_taken(ids :: [String.t()]) :: [String.t()]

  @doc "After an import's replay and adoption: her bindings made from her carried history, then her own-scope citations rewritten when her name changed (sima-qian#88)."
  @callback citation_identity_imported(resident_id :: String.t(), carried :: map()) ::
              {:ok, map()} | {:error, term()}
end
