defmodule Blockchain.ByzantineTest do


  #tester les attaques

   use ExUnit.Case, async: true
   alias Blockchain.ByzantineTest
   alias ElixirLibrary.Crypto
   alias Blockchain.Block
   alias Blockchain.Chain
   alias Blockchain.Transaction
   alias Blockchain.WorldState
   alias Blockchain.Byzantine


setup do

  {p1_pub,p1_priv} = Crypto.generate_keypair()
  {p2_pub, _} = Crypto.generate_keypair()
  {p3_pub, _ } = Crypto.generate_keypair()

  p1 = Transaction.address(p1_pub)
  p2 = Transaction.address(p2_pub)
  p3 = Transaction.address(p3_pub)

  state = WorldState.new([p1,p2,p3],100)
  target = Block.target(8)
  chain = Chain.new(state,target,10)

  %{p1_pub: p1_pub , p1_priv: p1_priv , p1: p1 , p2: p2 , p3: p3 , state: state , target: target , chain: chain}


end

# set a bad nonce into the block to get a NOT pow_ok?
test "an invalid block  is rejected with a bad proof of work", c do
  block = Byzantine.invalid_block(Block.genesis(),3,c.target)
  refute Block.pow_ok?(block,c.target)
  assert Chain.add_block(c.chain , block) == {:error,:invalid_pow}

end

# a forged transcation: the byzantine forges the transaction with an amount equals to 99 at least  100
test "a forged transaction is rejected " , c do
  tx = Byzantine.forged_tx(c.p1_pub,c.p1_priv,c.p2,1)
  refute Transaction.valid_signature?(tx)
  assert {:error , _} = WorldState.apply_tx(c.state,tx)

end


test "double spending is rejected ", c do

  {spend1, spend2} = Byzantine.double_spend(c.p1_pub,c.p1_priv,c.p2,c.p3,1)
  {:ok ,  state_a} =  WorldState.apply_tx(c.state , spend1)
  {:ok , _} = WorldState.apply_tx(c.state, spend2)
  assert WorldState.apply_tx(state_a,spend2) == {:error, :invalid_nonce}

end


end
