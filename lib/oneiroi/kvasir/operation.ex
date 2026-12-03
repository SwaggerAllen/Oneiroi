defmodule Oneiroi.Kvasir.Operation do
  @moduledoc """
  A registered read operation (db-access-consent §4.1, kvasir#4): reviewed
  code that names its relations, its ownership rule, its scope
  application and its bounds, and is the only author of the SQL it runs.
  The request supplies typed values from the operation's own closed
  enums; the operation applies the scope itself, from the request's
  scope binding, as trusted server code (T-V4).

  Its version (`version/1`) is its name, its review number and the MD5
  of the compiled module: the exact implementation that executes is
  the one the validation digest binds (T-V1, T-V4(5)).
  """

  @typedoc "A validated request, as the operation receives it."
  @type request :: %{
          resident: String.t(),
          session: String.t(),
          from: DateTime.t(),
          to: DateTime.t(),
          selector: map(),
          projection: [String.t()],
          order: :asc | :desc,
          limit: pos_integer()
        }

  @doc "The operation's registered name (`messages.window`)."
  @callback name() :: String.t()
  @doc "The review number: raised each time the operation is reviewed again."
  @callback review() :: pos_integer()
  @doc "The relations the operation reads: its whole reach (T-V4(3), T-C11)."
  @callback relations() :: [String.t()]
  @doc "Whose consent covers what it reads (§5.4), stated for the registry review."
  @callback ownership() :: String.t()
  @doc "The columns a request may project: the operation's safe list."
  @callback projections() :: [String.t()]
  @doc "The most rows a request may ask for (T-V3)."
  @callback max_limit() :: pos_integer()
  @doc "The widest window a request may name, in seconds."
  @callback max_window() :: pos_integer()
  @doc "Checks the selector against the operation's closed enums; the typed selector, or the field that failed."
  @callback selector(map()) :: {:ok, map()} | {:invalid, String.t()}
  @doc "Runs the read: the SQL built from fixed text with every value a parameter."
  @callback run(request()) :: {:ok, [map()]}

  @doc "The platform's per-record byte bound, enforced at serialization (§4.1, T-V3)."
  @spec record_bytes() :: pos_integer()
  def record_bytes, do: 16_384

  @doc "The operation's implementation version: name, review and compiled MD5."
  @spec version(module()) :: String.t()
  def version(op) do
    md5 = op.module_info(:md5) |> Base.encode16(case: :lower) |> binary_part(0, 12)
    "#{op.name()}@#{op.review()}+#{md5}"
  end

  @doc "A text value cut to the per-record byte bound on a character boundary."
  @spec bounded(String.t() | nil) :: String.t() | nil
  def bounded(nil), do: nil

  def bounded(text) when byte_size(text) <= 16_384, do: text

  def bounded(text) do
    case :unicode.characters_to_binary(binary_part(text, 0, record_bytes())) do
      {:incomplete, good, _rest} -> good
      {:error, good, _rest} -> good
      good when is_binary(good) -> good
    end
  end
end
