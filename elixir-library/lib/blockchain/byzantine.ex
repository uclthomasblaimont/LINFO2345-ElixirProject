defmodule Blockchain.Byzantine do


  alias Blockchain.Transaction
  alias Blockchain.Block


  @attacks  [:forged_tx , :double_spend , :invalid_block]

  #forged transaction
  def forged_tx(pub,priv,to,nonce) do
    tx = Transaction.new(pub,priv,to,1,nonce)
    %{tx | amount: 99}
  end


  # double spending with valid transactions
  def double_spend(pub, priv, to1, to2, nonce) do
    {Transaction.new(pub, priv, to1, 1, nonce), Transaction.new(pub, priv, to2, 1, nonce)}
  end


  # set an invalid nonce into a valid block , at the end the block become invalid
  def invalid_block(parent, miner , target) do
    block = Block.candidate(parent,[],miner)

    nonce = Stream.iterate(0,&(&1+1)) |> Enum.find(fn n -> not Block.pow_ok?(Block.with_nonce(block,n),target) end)
    Block.with_nonce(block,nonce)
  end



  def attack(s) do
    item = fn x -> {:gossip_item, s.me, x, 0} end

    case Enum.random(@attacks) do
      :forged_tx ->
        tx = forged_tx(s.pub, s.priv, Enum.random(s.recipients), s.nonce)
        {"byzantine: sent forged tx #{short(Transaction.hash(tx))}",
         for(p <- s.peers, do: {p, item.(tx)})}

      :double_spend ->
        [to1, to2 | _] = Enum.shuffle(s.recipients)
        {spend1, spend2} = double_spend(s.pub, s.priv, to1, to2, s.nonce)
        # half of the peers get one version, the other half the other one
        {half1, half2} = Enum.split(Enum.shuffle(s.peers), div(length(s.peers), 2))

        {"byzantine: sent double spend #{short(Transaction.hash(spend1))} / #{short(Transaction.hash(spend2))} (nonce #{s.nonce})",
         for(p <- half1, do: {p, item.(spend1)}) ++ for(p <- half2, do: {p, item.(spend2)})}

      :invalid_block ->
        block = invalid_block(s.parent, s.miner, s.target)
        {"byzantine: sent invalid block #{block.height} #{short(Block.block_hash(block))}",
         for(p <- s.peers, do: {p, item.(block)})}
    end
  end


  defp short(hash) when is_binary(hash),
    do: hash |> Base.encode16(case: :lower) |> binary_part(0, 8)

end
