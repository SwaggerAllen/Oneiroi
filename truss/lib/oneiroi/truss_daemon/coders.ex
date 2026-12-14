defmodule Oneiroi.TrussDaemon.Coders do
  @moduledoc """
  Reads a primary coder's state files (contract §2.4), which the kit's
  launcher and hooks write: the pid the launcher started, the running
  session (`session_id`, `session_key`) and the open-turn markers. The
  daemon never guesses a session: what is not in these files is unknown.
  """

  alias Oneiroi.TrussDaemon.Paths

  @type session :: %{session_id: String.t(), session_key: String.t() | nil}

  @doc "The running session from `<runtime>.session`, or nil."
  @spec session(Path.t(), String.t(), String.t()) :: session() | nil
  def session(base, slug, runtime) do
    with {:ok, raw} <- File.read(Paths.session_file(base, slug, runtime)),
         {:ok, %{"session_id" => id} = map} when is_binary(id) and id != "" <- JSON.decode(raw),
         true <- safe_name?(id) do
      key = map["session_key"]
      %{session_id: id, session_key: if(is_binary(key) and key != "", do: key, else: nil)}
    else
      _ -> nil
    end
  end

  @doc "The running session's key, or nil."
  @spec session_key(Path.t(), String.t(), String.t()) :: String.t() | nil
  def session_key(base, slug, runtime) do
    case session(base, slug, runtime) do
      %{session_key: key} -> key
      nil -> nil
    end
  end

  @doc "The pid the launcher started, from `<runtime>.pid`, or nil."
  @spec launcher_pid(Path.t(), String.t(), String.t()) :: pos_integer() | nil
  def launcher_pid(base, slug, runtime) do
    with {:ok, raw} <- File.read(Paths.pid_file(base, slug, runtime)),
         {pid, ""} when pid > 0 <- Integer.parse(String.trim(raw)) do
      pid
    else
      _ -> nil
    end
  end

  @doc "Idle: no open-turn marker in `<runtime>/open/`."
  @spec idle?(Path.t(), String.t(), String.t()) :: boolean()
  def idle?(base, slug, runtime) do
    case File.ls(Paths.open_dir(base, slug, runtime)) do
      {:ok, entries} -> Enum.reject(entries, &String.starts_with?(&1, ".")) == []
      {:error, _} -> true
    end
  end

  @doc """
  A session id is used as a file name (`wake/<session_id>`), so only a
  plain name is accepted.
  """
  @spec safe_name?(String.t()) :: boolean()
  def safe_name?(name),
    do: byte_size(name) <= 255 and Regex.match?(~r/\A[A-Za-z0-9][A-Za-z0-9._-]*\z/, name)
end
