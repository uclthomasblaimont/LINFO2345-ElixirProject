defmodule ElixirLibrary.CryptoTest do
  use ExUnit.Case, async: true

  alias ElixirLibrary.Crypto

  test "generates a secp256k1 public/private key pair" do
    {public_key, private_key} = Crypto.generate_keypair()

    assert byte_size(public_key) == 65
    assert byte_size(private_key) == 32
    assert :binary.at(public_key, 0) == 4
  end
end
