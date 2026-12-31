defmodule Oneiroi.Seshat.Library.MessageTime do
  @moduledoc "The local spelling and the instant of a written time (seshat/library#28)."
  @input ~r/\A(\d{4}-\d\d-\d\d)[Tt](\d\d:\d\d)(?::(\d\d)(?:\.\d+)?)?([Zz]|[+-](?:[01]\d|2[0-3]):[0-5]\d)\z/

  def normalize(value) when is_binary(value) do
    with [_, date, time, seconds, offset] <- Regex.run(@input, value),
         seconds = if(seconds == "", do: "00", else: seconds),
         offset = if(offset in ["Z", "z", "-00:00"], do: "+00:00", else: offset),
         stored = "#{date}T#{time}:#{seconds}#{offset}",
         {:ok, _, _} <- DateTime.from_iso8601(stored) do
      {:ok, stored}
    else
      _ -> :invalid
    end
  end

  def normalize(_), do: :invalid

  def instant(stored) do
    {:ok, at, _} = DateTime.from_iso8601(stored)
    DateTime.to_unix(at)
  end
end
