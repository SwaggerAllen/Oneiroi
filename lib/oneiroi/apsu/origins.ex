defmodule Oneiroi.Apsu.Origins do
  @moduledoc """
  The endpoint's origins (apsu#72): one primary it answers as and hands
  out, and a named few it accepts beside it.

  The primary is `APSU_PUBLIC_URL` when that is set, and otherwise
  `RENDER_EXTERNAL_URL` as apsu#19 reads it, so a preview with the
  override unset answers as itself. The accepted set is the primary and
  `APSU_ALSO_ACCEPT_ORIGINS`, comma-separated; unset, the primary alone.
  With both unset the set is the endpoint's URL and nothing else, which
  is the single origin the endpoint answered as before either existed.

  The override and every entry are read at boot into an exact origin:
  `https` only, the host in lower case, `:443` written as no port, a
  lone trailing `/` read as the origin. Anything else (a path, a query,
  a fragment, credentials, a wildcard, a blank entry, a duplicate, the
  primary repeated, one past either cap, or what does not read as an
  origin) stops the boot, naming the setting and the entry's place; an
  entry is never dropped. Every accepted origin is trusted alike, with
  every browser mutation (`OneiroiWeb.Plugs.Origin`) and the socket, and
  matching is exact on the whole origin.
  """

  alias Oneiroi.Config

  # How many origins the list may hold, and how long each may be: every
  # entry is trusted with every mutation, so the list stays short. Both
  # are bounds chosen for the move between two hosts (apsu#72), not
  # measured.
  @max_entries 8
  @max_length 256

  @host ~r/\A[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*\z/

  @doc "The most entries `APSU_ALSO_ACCEPT_ORIGINS` may hold."
  @spec max_entries() :: pos_integer()
  def max_entries, do: @max_entries

  @doc "The longest an origin setting's entry may be, in characters."
  @spec max_length() :: pos_integer()
  def max_length, do: @max_length

  @doc """
  Casts `APSU_PUBLIC_URL`: the exact origin, or nil for a value with
  nothing in it, which is the setting unset (a host platform can inject
  an empty variable, and emptying it is how the override is taken back).
  """
  @spec cast_primary(String.t()) :: {:ok, String.t() | nil} | {:error, String.t()}
  def cast_primary(""), do: {:ok, nil}
  def cast_primary(raw), do: read(String.trim(raw))

  @doc """
  Casts `APSU_ALSO_ACCEPT_ORIGINS`: the exact origins in the order
  given, or none for a value with nothing in it. An entry that is not an
  exact origin, a blank entry between commas, a duplicate and one past
  the count cap are refused, naming the entry's place.
  """
  @spec cast_also(String.t()) :: {:ok, [String.t()]} | {:error, String.t()}
  def cast_also(""), do: {:ok, []}

  def cast_also(value) do
    entries = value |> String.split(",") |> Enum.map(&String.trim/1)

    if length(entries) > @max_entries,
      do: no("holds #{length(entries)} entries, at most #{@max_entries}"),
      else: entries |> Enum.with_index(1) |> read_all([])
  end

  defp read_all([], read), do: {:ok, Enum.reverse(read)}

  defp read_all([{entry, place} | rest], read) do
    case read(entry) do
      {:ok, origin} ->
        case Enum.find_index(Enum.reverse(read), &(&1 == origin)) do
          nil ->
            read_all(rest, [origin | read])

          earlier ->
            no("entry #{place} repeats entry #{earlier + 1}")
        end

      {:error, why} ->
        no("entry #{place} #{why}")
    end
  end

  # One value into an exact origin, or the first thing wrong with it.
  # The reason names no part of the value: a refused entry may carry
  # credentials, and the value is in the environment already.
  defp read(""), do: no("is blank")

  defp read(value) when byte_size(value) > @max_length,
    do: no("is longer than #{@max_length} characters")

  defp read(value) do
    cond do
      String.contains?(value, "*") -> no("is a wildcard; an origin is matched exactly")
      String.ends_with?(value, [":", ":/"]) -> no("is not an origin (empty port)")
      true -> value |> URI.new() |> exact()
    end
  end

  defp exact({:error, _part}), do: no("is not an origin (expected https://host)")
  defp exact({:ok, %URI{scheme: s}}) when s != "https", do: no("is not https")
  defp exact({:ok, %URI{userinfo: u}}) when u != nil, do: no("carries credentials")
  defp exact({:ok, %URI{query: q}}) when q != nil, do: no("has a query")
  defp exact({:ok, %URI{fragment: f}}) when f != nil, do: no("has a fragment")

  defp exact({:ok, %URI{path: p}}) when p not in [nil, "", "/"],
    do: no("has a path")

  defp exact({:ok, %URI{host: host, port: port}}) when is_binary(host) do
    host = String.downcase(host, :ascii)

    if Regex.match?(@host, host) and port in 1..65_535,
      do: {:ok, render("https", host, port)},
      else: no("is not an origin (expected https://host)")
  end

  defp exact({:ok, %URI{}}), do: no("is not an origin (expected https://host)")

  @doc """
  The primary origin: `APSU_PUBLIC_URL` when set, else `RENDER_EXTERNAL_URL`
  written as the endpoint writes its URL (the default port as none).
  """
  @spec primary() :: String.t()
  def primary do
    case Config.fetch!(:apsu, :primary_url) do
      nil ->
        opts = Config.fetch!(:apsu, :public_url)
        render(opts[:scheme], String.downcase(opts[:host], :ascii), opts[:port])

      origin ->
        origin
    end
  end

  @doc "The accepted origins: the primary first, then the list in its order."
  @spec accepted() :: [String.t()]
  def accepted, do: [primary() | also()]

  defp also, do: Config.fetch!(:apsu, :also_accept_origins) || []

  # Phoenix passes URI.parse/1 to the socket callback. Keep the raw
  # authority: parse/1 alone can silently discard a malformed port.
  @spec match(URI.t() | String.t() | nil) :: String.t() | nil
  def match(%URI{scheme: scheme, authority: authority, path: nil, query: nil, fragment: nil})
      when is_binary(scheme) and is_binary(authority),
      do: match(scheme <> "://" <> authority)

  def match(origin) when is_binary(origin) do
    with false <- String.ends_with?(origin, ["/", ":"]),
         {:ok,
          %URI{
            scheme: scheme,
            host: host,
            port: port,
            userinfo: nil,
            path: nil,
            query: nil,
            fragment: nil
          }}
         when scheme in ["http", "https"] and is_binary(host) <- URI.new(origin),
         canonical = render(scheme, String.downcase(host, :ascii), port),
         true <- canonical in accepted() do
      canonical
    else
      _ -> nil
    end
  end

  def match(_other), do: nil

  # A single declaration's cast cannot see the other two. Check the
  # combination at every boot entry point, including release migrations.
  @spec validate!() :: :ok
  def validate! do
    primary = primary()

    case Enum.find_index(also(), &(&1 == primary)) do
      nil ->
        :ok

      i ->
        raise Config.LoadError,
          message:
            "APSU_ALSO_ACCEPT_ORIGINS is invalid: entry #{i + 1} repeats the primary origin " <>
              "(APSU_PUBLIC_URL, or RENDER_EXTERNAL_URL while that is unset) (:apsu.also_accept_origins)"
    end
  end

  @spec endpoint_url() :: keyword()
  def endpoint_url do
    case Config.fetch!(:apsu, :primary_url) do
      nil ->
        Config.fetch!(:apsu, :public_url)

      origin ->
        %URI{scheme: scheme, host: host, port: port} = URI.parse(origin)
        [scheme: scheme, host: host, port: port]
    end
  end

  # A cast's refusal: Oneiroi.Config's contract is a bare {:error, text},
  # one report line, which it prefixes with the setting's name.
  defp no(why), do: {:error, why}

  # An origin as Phoenix writes the endpoint's URL: the port left out
  # when it is the scheme's default.
  defp render(scheme, host, port) do
    if port in [nil, URI.default_port(scheme)],
      do: "#{scheme}://#{host}",
      else: "#{scheme}://#{host}:#{port}"
  end
end
