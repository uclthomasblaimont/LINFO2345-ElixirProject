defmodule Blockchain.Block do
  @moduledoc """
  prev = hash of the previous block's header
  height = number of block since B0
  nonce = an integer value (used for consensus)
  root = Merkle root of txs
  sroot = root of the state replaying txs
  txs = the block's transactions

  """
  import ElixirLibrary.Crypto

  defstruct [:prev,:height,:nonce,:miner,:txs,:hash]

  def new(prev,height,nonce,txs,miner,hash) do
    #il faut changer car on doit hasher la transaction et creer le merkle tree

    %__MODULE__{
      prev: prev,
      height: height,
      nonce: nonce,
      txs: txs,
      miner: miner,
      hash: hash
    }
  end

  def genisis do
    %__MODULE__{
      prev: nil,
      height: 0,
      nonce: 0,
      txs: [],
      miner: nil,
      hash: nil
      #il faut remplacer le nil du hash par un hash
    }
  end


  def tostring(block) do
    Enum.join([
      block.prev,
      block.height |> Integer.to_string(),
      block.nonce |> Integer.to_string(),
      block.txs,
      block.miner,
      block.hash

    ])
  end




end
