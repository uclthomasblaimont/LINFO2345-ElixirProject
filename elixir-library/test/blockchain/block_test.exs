defmodule Tests.BlockTest do

  use ExUnit.Case , async: true
  alias ElixirLibrary.Crypto
  alias Blockchain.Block
  alias Blockchain.Transaction




  setup  do

    {p1_pub,p1_piv} = Crypto.generate_keypair()
    {p2_pub,_p2_piv} = Crypto.generate_keypair()
    to = Transaction.address(p2_pub)
    tx1  = Transaction.new(p1_pub,p1_piv,to,5,1)
    tx2  = Transaction.new(p1_pub,p1_piv,to,6,3)
    g = Block.genesis()

    b1 = Block.candidate(g,[tx1,tx2],1)

    %{tx1: tx1,tx2: tx2, g: g , b1: b1}

  end

  test "genesis " , %{g: g} do
    assert g.height == 0
    assert length(g.txs) == 0
    assert Block.block_hash(Block.genesis()) == Block.block_hash(g)

  end

  test "candidate vers son parent" , %{b1: b1, g: g, tx1: tx1, tx2: tx2} do
    assert b1.height  == g.height + 1
    assert b1.parent == Block.block_hash(g)
    assert b1.nonce == 0
    assert b1.txs == [tx1,tx2]
  end

  test "changer les champs du hash" ,%{b1: b1, tx1: tx1, tx2: tx2} do
    h = Block.block_hash(b1)
    assert Block.block_hash(%{b1 | height: 5}) != h
    assert Block.block_hash(Block.with_nonce(b1, 42)) != h
    assert Block.block_hash(%{b1 | miner: 2}) != h
    assert Block.block_hash(%{b1 | txs: [tx1] }) != h
    assert Block.block_hash(%{b1 | txs: [] }) != h
    assert Block.block_hash(%{b1 | txs: [tx2,tx1]}) != h
  end

  test "changement de nounce" ,%{b1: b1} do
    b = Block.with_nonce(b1,7)
    assert b.nonce == 7
    assert %{b | nonce: 0} == b1
  end

  test "tests format block" ,%{b1: b1, tx1: tx1 , tx2: tx2} do

    assert Block.check_format(b1,10) == :ok
    assert Block.check_format(%{b1 | height: -1},10) == {:error, :invalid_height}
    assert Block.check_format(%{b1 | height: 0}, 10) == {:error , :invalid_height}
    assert Block.check_format(%{b1 | height: "hello"},10) == {:error, :invalid_height}
    assert Block.check_format(%{b1 | nonce: "hello"},10) == {:error, :invalid_nonce}
    assert Block.check_format(%{b1 | nonce: -1},10) == {:error , :invalid_nonce}
    assert Block.check_format(%{b1 | parent: "hello"},10) == {:error , :invalid_parent}
    assert Block.check_format(%{b1 | parent: nil},10) == {:error , :invalid_parent}
    assert Block.check_format(b1,1) == {:error, :too_many_txs}
    bad = %{tx1 | amount: 999}
    assert Block.check_format(%{b1 | txs: [bad,tx2]},10) == {:error , :invalid_tx}
    assert Block.check_format(%{b1 | txs: [tx1,tx1]},10) == {:error , :duplicate_tx}


  end

  test "target"  do
    assert Block.target(0) == Integer.pow(2, 256)
    assert Block.target(1) == Integer.pow(2, 255)
    assert Block.target(8) == Integer.pow(2, 248)
  end


  test "proof of work" , %{b1: b1} do
    assert Block.pow_ok?(b1,Block.target(0))
    refute Block.pow_ok?(b1,0)
  end

  test "miner avec une petite difficulté", %{b1: b1} do
  t = Block.target(8)
  n = Stream.iterate(0, fn k -> k + 1 end) |> Enum.find(fn k -> Block.pow_ok?(Block.with_nonce(b1, k), t) end)

  mined = Block.with_nonce(b1, n)
  assert Block.pow_ok?(mined, t)
  assert Block.hash_to_int(Block.block_hash(mined)) < t
end



end
