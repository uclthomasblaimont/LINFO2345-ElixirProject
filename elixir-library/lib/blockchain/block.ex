defmodule Blockchain.Block do


  alias Blockchain.Transaction

  defstruct [:parent,:height,:nonce,:miner,:txs]

  #first block
  def genesis do
    %__MODULE__{
      parent: <<0::256>>,
      height: 0,
      nonce: 0,
      txs: [],
      miner: 0,
    }
  end

  # new block
  def candidate(parent_block,txs,miner) do


    %__MODULE__{
      parent:  block_hash(parent_block),
      height:  parent_block.height + 1,
      nonce: 0,
      txs: txs,
      miner: miner,
    }
  end



  # make the block's header SHA256(height ∥ parent ∥ miner ∥ txs ∥ nonce) < T
  defp header(%__MODULE__{} = block)do
    tx_hashed = Enum.map(block.txs,&Transaction.hash/1) #applies the hash function on all transactions
    :erlang.term_to_binary({block.height, block.parent, block.miner, tx_hashed, block.nonce})
  end

  def block_hash(%__MODULE__{} = block) do
    :crypto.hash(:sha256,header(block))
  end

  def target(d) when d >= 0 and d <= 256 do Integer.pow(2,256-d) end

  #A  block is valid only if its hash interpreted as an integer
  def hash_to_int(<<n::256>>) do n end

  # check the proof of work
  def pow_ok?(%__MODULE__{} = block,t) do
    hash_to_int(block_hash(block)) < t
  end

  # set a nonce into the block
  def with_nonce(%__MODULE__{} = block , nonce) do
    %{block | nonce: nonce}

  end


  def check_format(%__MODULE__{} = block , size) do
    cond do
      not is_integer(block.height) or block.height  < 1   -> {:error , :invalid_height}
      not is_binary(block.parent) or byte_size(block.parent) != 32  -> {:error , :invalid_parent}
      not is_integer(block.nonce) -> {:error, :invalid_nonce}
      not is_list(block.txs) or length(block.txs) > size -> {:error, :too_many_txs}
      not Enum.all?(block.txs, &Transaction.valid_signature?/1) -> {:error, :invalid_tx}
      length(Enum.uniq_by(block.txs , fn tx -> {tx.from , tx.nonce} end)) != length(block.txs) -> {:error, :duplicate_tx}
      true -> :ok

    end

  end


end
