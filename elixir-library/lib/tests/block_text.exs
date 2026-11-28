defmodule Tests.BlockText do

  use ExUnit.Case , async: true
  alias ElixirLibrary.Crypto
  alias Blockchain.Block




  setup  do

    {p1_pub,p1_piv} = Crypto.generate_keypair()
    {p2_pub,_p2_piv} = Crypto.generate_keypair()
    tx1  = Transaction.new(p1_pub,p1_piv,to,5,1)
    tx2  = Transaction.new(p1_pub,p1_piv,to,6,3)
    g = Block.genesis()

    b1 = Block.candidate(g,[tx1,tx2],1)

    %{tx1: tx1,tx2: tx2, g: g , b1: b1}

  end

  test "genesis " do
    assert g.height = 0
    assert length(g.txs) = 0

  end

  test "candidate vers son parent" do
    assert b1.height  = g.height + 1
    assert b1.parent = Block.block_hash(g)
    assert b1.nonce = 0

  end



end
