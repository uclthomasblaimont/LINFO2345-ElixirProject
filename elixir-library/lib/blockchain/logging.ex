defmodule Blockchain.Logging do
  alias ElixirLibrary.Peer

  def event_message(message, color \\ :default_color) do
    IO.puts(IO.ANSI.format([color, "[#{elapsed()} ms] #{Peer.node_name()}: #{message}"]))
  end

  def elapsed do
    case Application.get_env(:elixir_library, :experiment_start) do
      nil -> 0
      start -> System.monotonic_time(:millisecond) - start
    end
  end

  def short(hash) when is_binary(hash),
    do: hash |> Base.encode16(case: :lower) |> binary_part(0, 8)

  def full(hash) when is_binary(hash) do
    # convert binary to hexadecimal string
    Base.encode16(hash, case: :lower)
  end
end
