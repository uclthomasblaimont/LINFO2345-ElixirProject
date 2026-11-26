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
    if tx.amount <= 0  or not is_number(tx.amount) do
      #IO.puts("amount lower than 0 or the amount is not a Integer")
      {:error, "amount lower than 0  or the amount is not a Integer"}
    end
    if not is_integer(tx.nonce) do
      #IO.puts("Nonce is not Integer")
      {:error , "Nonce is not a Integer"}
    end
    if not is_binary(tx.signature) do
      #IO.puts("The signature is not binary")
      {:error , " The signature is not binary"}
    end


  end




end
