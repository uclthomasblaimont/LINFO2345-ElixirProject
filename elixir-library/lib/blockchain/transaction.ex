defmodule Blockchain.Transaction do

  defstruct [:from,:to,:amount,:nonce,:signature]

  alias ElixirLibrary.Crypto



  def new(from,to,amount,nonce) do


    p = payload(from , to , amount , nonce)
    sign  = :crypto.sign(:ecdsa,p,:to,:secp256k1)
    %__MODULE__{
      from: from,
      to: to,
      amount: amount,
      nonce: nonce,
      signature: sign
    }
  end


  def address(public_key) do
    Crypto.sha256(public_key)
  end


  def payload(from,to,amount,nonce) do
    :erlang.term_to_binary({from,to,amount,nonce})
  end


  def check_format(tx) do

    cond do
      not is_binary(tx.from) -> {:error, :invalid_from}
      not byte_size(tx.to) != 32 -> {:error , :invalid_to}
      not is_integer(tx.amount) -> {:error,:invalid_amount}
      tx.amount <= 0 -> {:error,:invalid_amount}
      not is_binary(tx.signature) -> {:error , :invalid_signature}
      true -> :ok

    end

  end


end
