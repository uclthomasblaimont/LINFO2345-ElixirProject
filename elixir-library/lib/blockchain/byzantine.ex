defmodule Blockchain.Byzantine do

  @moduledoc """

  The Byzantine part has  two modes:  the first mode is for the 1-star task, as per the instructions. In this part, we simply implement a Byzantine attack
  that creates tampered transactions, double-spending scenarios and invalid blocks where the nonce is altered.
  The second mode produces valid blocks, but the attacker simply mines and produces blocks in secret, only to publish them later in order to secure the longest chain.

  """

  alias Blockchain.Transaction
  alias Blockchain.Block




  @attacks  [:forged_tx , :double_spend , :invalid_block]

  #forged transaction with the a changing amount so the hash becomes invalid
  def forged_tx(pub,priv,to,nonce) do
    tx = Transaction.new(pub,priv,to,1,nonce)
    %{tx | amount: 99}
  end


  # double spending with valid transactions with the same nonce to different target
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

  #T1, which pays the victim, and T2, which sends the same amount back to the attacker using the same nonce. Only one of the two can exist in a chain.
  def fork_txs(pub,priv,victim,me_addr,nonce,amount \\ 10) do

    {Transaction.new(pub,priv,victim,amount,nonce),Transaction.new(pub,priv,me_addr,amount,nonce)}

  end
  # check the size of the chain of t1 , k is the number of confirmation ; if the attack exceeds the k then the attack can publish
  def publish?(private_h,public_h,t1_h,k) do

    t1_h != nil and private_h > public_h and public_h - t1_h + 1 >= k

  end

  # function if the attack gonna be give up because the miners mined so fast
  def give_up?(private_h, public_h, max_lag), do: public_h - private_h >= max_lag

end
