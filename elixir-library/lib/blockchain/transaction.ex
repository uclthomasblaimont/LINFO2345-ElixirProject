defmodule Blockchain.Transaction do

  defstruct [:from,:to,:amount,:nonce,:signature]

  alias ElixirLibrary.Crypto



  def new(pub_key,priv_key,to,amount,nonce) do

    p = payload(pub_key ,to , amount , nonce)
    sign  = :crypto.sign(:ecdsa,:sha256,p,[priv_key,:secp256k1])
    %__MODULE__{
      from: pub_key,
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


  def check_format(%__MODULE__{} = tx) do
    cond do
      not is_binary(tx.from) -> {:error, :invalid_from}
      not is_binary(tx.to) or byte_size(tx.to) != 32 -> {:error , :invalid_to}
      not is_integer(tx.amount) -> {:error,:invalid_amount}
      not is_integer(tx.nonce) or tx.nonce < 0 -> {:error, :invalid_nonce}
      tx.amount <= 0 -> {:error,:invalid_amount}
      not is_binary(tx.signature) -> {:error , :invalid_signature}
      true -> :ok

    end
  end

  def check_format(_other), do: {:error , :not_a_transaction}


  def valid_signature?(tx) do
    with :ok <- check_format(tx) do
      p = payload(tx.from , tx.to , tx.amount , tx.nonce)
      try do
        :crypto.verify(:ecdsa,:sha256,p,tx.signature,[tx.from,:secp256k1])
      rescue
        _ -> false
    end
  else
    _ -> false
    end

  end


  def hash(%__MODULE__{} = tx) do
    :crypto.hash(:sha256,:erlang.term_to_binary({tx.from,tx.to,tx.amount,tx.nonce,tx.signature}))
  end


end
