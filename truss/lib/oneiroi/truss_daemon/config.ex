defmodule Oneiroi.TrussDaemon.Config do
  @moduledoc """
  What the kit wrote for the daemon: `truss/config.json`
  (`{"url","daemon_id","machine","coders":[{"slug","resident","runtime"}]}`)
  and `truss/token`. The daemon refuses to run when the truss directory
  is not `0700` or the token not `0600` (truss#3: its own credential,
  kept as the coders' are), naming the check that failed.
  """

  alias Oneiroi.TrussContract.Field
  alias Oneiroi.TrussDaemon.Paths

  @enforce_keys [:base, :url, :daemon_id, :machine, :coders, :token]
  defstruct [:base, :url, :daemon_id, :machine, :coders, :token]

  @type coder :: %{slug: String.t(), resident: String.t(), runtime: String.t()}
  @type t :: %__MODULE__{
          base: Path.t(),
          url: URI.t(),
          daemon_id: String.t(),
          machine: String.t(),
          coders: [coder()],
          token: String.t()
        }

  @doc "Reads and checks the config under `base`."
  @spec load(Path.t()) :: {:ok, t()} | {:error, String.t()}
  def load(base) do
    dir = Paths.truss_dir(base)
    token_file = Paths.token_file(base)

    with :ok <- mode(dir, 0o700, "the truss directory"),
         :ok <- mode(token_file, 0o600, "the truss token"),
         {:ok, token} <- token(token_file),
         {:ok, json} <- json(Paths.config_file(base)) do
      from_json(base, json, token)
    end
  end

  @doc "The base directory: `ONEIROI_CONFIG_HOME`, else `~/.config/oneiroi`."
  @spec default_base() :: Path.t()
  def default_base do
    case System.get_env("ONEIROI_CONFIG_HOME") do
      value when value in [nil, ""] -> Path.join([System.user_home!(), ".config", "oneiroi"])
      value -> value
    end
  end

  @doc "Whether `slug` and `runtime` name one of the config's coders."
  @spec coder?(t(), String.t(), String.t()) :: boolean()
  def coder?(%__MODULE__{coders: coders}, slug, runtime),
    do: Enum.any?(coders, &(&1.slug == slug and &1.runtime == runtime))

  defp mode(path, want, what) do
    case File.stat(path) do
      {:ok, %File.Stat{mode: mode}} ->
        got = Bitwise.band(mode, 0o777)

        if got == want,
          do: :ok,
          else:
            {:error,
             "#{what} #{path} is mode #{octal(got)}, must be #{octal(want)}; refusing to run"}

      {:error, reason} ->
        {:error, "#{what} #{path} cannot be read (#{reason}); refusing to run"}
    end
  end

  defp octal(mode), do: "0" <> Integer.to_string(mode, 8)

  defp token(path) do
    case File.read(path) do
      {:ok, raw} ->
        case String.trim(raw) do
          "" -> {:error, "the truss token #{path} is empty; refusing to run"}
          token -> {:ok, token}
        end

      {:error, reason} ->
        {:error, "the truss token #{path} cannot be read (#{reason}); refusing to run"}
    end
  end

  defp json(path) do
    with {:ok, raw} <- File.read(path),
         {:ok, map} when is_map(map) <- JSON.decode(raw) do
      {:ok, map}
    else
      {:error, reason} when is_atom(reason) ->
        {:error, "the truss config #{path} cannot be read (#{reason}); refusing to run"}

      _other ->
        {:error, "the truss config #{path} is not a JSON object; refusing to run"}
    end
  end

  defp from_json(base, json, token) do
    with {:ok, url} <- url(json["url"]),
         {:ok, daemon_id} <- daemon_id(json["daemon_id"]),
         {:ok, machine} <- machine(json["machine"]),
         {:ok, coders} <- coders(json["coders"]) do
      {:ok,
       %__MODULE__{
         base: base,
         url: url,
         daemon_id: daemon_id,
         machine: machine,
         coders: coders,
         token: token
       }}
    end
  end

  defp url(value) when is_binary(value) do
    case URI.parse(value) do
      %URI{scheme: scheme, host: host} = uri
      when scheme in ["http", "https"] and host not in [nil, ""] ->
        {:ok, uri}

      _other ->
        bad("url is not an http(s) URL")
    end
  end

  defp url(_value), do: bad("url is missing")

  defp daemon_id(value) do
    if Field.uuid?(value), do: {:ok, value}, else: bad("daemon_id is not a lowercase UUID v4")
  end

  defp machine(value) do
    case Field.check({:string, 255}, value) do
      {:ok, machine} -> {:ok, machine}
      {:error, reason} -> bad("machine #{reason}")
    end
  end

  defp coders(list) when is_list(list) and length(list) <= 32 do
    list
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, fn {entry, index}, {:ok, acc} ->
      case coder(entry) do
        {:ok, coder} -> {:cont, {:ok, [coder | acc]}}
        {:error, reason} -> {:halt, bad("coders[#{index}] #{reason}")}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      error -> error
    end
  end

  defp coders(_value), do: bad("coders is not a list of at most 32")

  defp coder(%{"slug" => slug, "resident" => resident, "runtime" => runtime}) do
    with {:ok, slug} <- Field.check(:slug, slug),
         {:ok, runtime} <- Field.check(:runtime, runtime),
         {:ok, resident} <- Field.check({:string, 64}, resident) do
      {:ok, %{slug: slug, resident: resident, runtime: runtime}}
    end
  end

  defp coder(_entry), do: {:error, "needs slug, resident and runtime"}

  defp bad(reason), do: {:error, "the truss config: #{reason}; refusing to run"}
end
