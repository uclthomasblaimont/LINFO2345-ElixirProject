defmodule Blockchain.Transaction do

  defstruct [:from,:to,:amount,:nonce,:signature]

  def new(from,to,amount,nonce,signature) do
    %__MODULE__{
      from: from,
      to: to,
      amount: amount,
      nonce: nonce,
      signature: signature
    }
  end


end
