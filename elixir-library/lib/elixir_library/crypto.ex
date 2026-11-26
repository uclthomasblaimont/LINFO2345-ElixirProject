defmodule ElixirLibrary.Crypto do
  @moduledoc """
  Cryptographic helpers used by coursework protocols.
  """

  @doc """
  Generates an ECDSA key pair on the `secp256k1` curve.

  Returns `{public_key, private_key}` as binaries in the format expected by
  Erlang's `:crypto` signing and verification functions.
  """
  @spec generate_keypair() :: {binary(), binary()}
  def generate_keypair do
    :crypto.generate_key(:ecdh, :secp256k1)
  end

  def sha256(content) do
    :crypto.hash(:sha256, content)
  end
end
