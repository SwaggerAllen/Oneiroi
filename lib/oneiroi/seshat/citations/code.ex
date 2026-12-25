defmodule Oneiroi.Seshat.Citations.Code do
  @moduledoc """
  The code port (seshat#146, #147): how a code citation's file is read
  without this system depending on the brain, which depends on it. Code
  resolves only from what the house already reads through its existing
  repository access, the pull requests' port (brain#71): its own
  repository, with the witness's read token, through the port's reads.
  Nothing is fetched, mirrored or cloned. The implementation is named in
  `SESHAT_CODE` and read at the call, as the figures port's is.
  """

  @doc """
  A file's words at a commit, or on the default branch when `ref` is
  nil, for a reader whose witness's token the read carries
  (`account_id`, nil for none): `{:ok, words}`; `:absent` when the
  repository serves the commit and holds no file at the path;
  `:unreachable_commit` when it does not serve the commit;
  `:unreachable_repository` for a repository the access does not serve,
  whether or not it exists, and for a read that failed.
  """
  @callback code_file(
              account_id :: String.t() | nil,
              repo :: String.t(),
              path :: String.t(),
              ref :: String.t() | nil
            ) ::
              {:ok, binary()} | :absent | :unreachable_commit | :unreachable_repository

  @doc """
  The commit at the head of the repository's default branch, for a
  reader as `code_file/4` reads (seshat#171, where a pinless section
  citation is pinned at write): `{:ok, sha}`, or
  `:unreachable_repository` for a repository the access does not serve
  and for a read that failed.
  """
  @callback code_head(account_id :: String.t() | nil, repo :: String.t()) ::
              {:ok, String.t()} | :unreachable_repository

  @doc "Whether a repository, `owner/name`, is the one the access serves."
  @callback code_repo?(repo :: String.t()) :: boolean()

  @doc "The repository the legacy `github:pr/<n>` names, `owner/name` (`BRAIN_PULLS_REPO`, sunna#212), nil when unset."
  @callback pulls_repo() :: String.t() | nil
end
