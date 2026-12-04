defmodule Blockchain.Block do
  @moduledoc """

  Block of the PoW blockchain
  Builds , hashes and checks the block

  """

  alias Blockchain.Transaction

  defstruct [:parent, :height, :nonce, :miner, :txs]

  @doc """
  Builds the first block : fixed and identical for every nodes . Doesn't have transaction, the hash is the same everywhere
  It is inserted directly into the "block tree"
  """
  def genesis do
    %__MODULE__{
      parent: <<0::256>>,
      height: 0,
      nonce: 0,
      txs: [],
      miner: 0
    }
  end

  @doc """
  Builds a new block to mine on top of `parent_block`.
  Height and parent hash are derived from the parent; the nonce starts
  at 0 and is then changed by the miner with `with_nonce/2`.
  """
  def candidate(parent_block, txs, miner) do
    %__MODULE__{
      parent: block_hash(parent_block),
      height: parent_block.height + 1,
      nonce: 0,
      txs: txs,
      miner: miner
    }
  end

  @doc """
  make the block's header SHA256(height ∥ parent ∥ miner ∥ txs ∥ nonce) < T
  """
  defp header(%__MODULE__{} = block) do
    # applies the hash function on all transactions
    tx_hashed = Enum.map(block.txs, &Transaction.hash/1)
    :erlang.term_to_binary({block.height, block.parent, block.miner, tx_hashed, block.nonce})
  end

  @doc """
  returns the SHA256 of the header
  """
  def block_hash(%__MODULE__{} = block) do
    :crypto.hash(:sha256, header(block))
  end

  def target(d) when is_integer(d) when d >= 0 and d <= 256 do
    Integer.pow(2, 256 - d)
  end

  @doc "Reads a 32-byte hash as an unsigned big-endian 256-bit integer."
  def hash_to_int(<<n::256>>) do
    n
  end

  @doc """
  Proof of Work check: a block is valid only if its hash, read as an
  integer, is strictly below the target `t`. The hash is always recomputed.
  Used by the miner to find a nonce, and by the block tree to verify a
  received block (one hash: cheap to check, expensive to find).
  """
  def pow_ok?(%__MODULE__{} = block, t) do
    hash_to_int(block_hash(block)) < t
  end

  @doc "Returns the same block with another nonce (one mining attempt)."
  def with_nonce(%__MODULE__{} = block, nonce) do
    %{block | nonce: nonce}
  end

  @doc """
  When a node receives a block, it checks the PoW, that the parent is known,
  that the block height is the parent’s height plus one, and that all transactions are valid when
  applied in order on the world state of the parent.
  """

  def check_format(%__MODULE__{} = block, size) do
    cond do
      not is_integer(block.miner) or block.miner < 1 ->
        {:error, :invalid_miner}

      not is_integer(block.height) or block.height < 1 ->
        {:error, :invalid_height}

      not is_binary(block.parent) or byte_size(block.parent) != 32 ->
        {:error, :invalid_parent}

      not is_integer(block.nonce) or block.nonce < 0 ->
        {:error, :invalid_nonce}

      not is_list(block.txs) or length(block.txs) > size ->
        {:error, :too_many_txs}

      not Enum.all?(block.txs, &Transaction.valid_signature?/1) ->
        {:error, :invalid_tx}

      length(Enum.uniq_by(block.txs, fn tx -> {tx.from, tx.nonce} end)) != length(block.txs) ->
        {:error, :duplicate_tx}

      true ->
        :ok
    end
  end

  # Safety check for bizantine nodes: if a node receives a block that is not a block, it should not crash
  def check_format(_other, _size) do
    {:error, :not_a_block}
  end
end
