defmodule Tests.TransactionTest do

  use ExUnit.Case , async: true
  alias ElixirLibrary.Crypto
  alias Blockchain.Transaction





  setup do
    {p1_pub,p1_piv} = Crypto.generate_keypair()
    {p2_pub,_p2_piv} = Crypto.generate_keypair()
    to = Transaction.address(p2_pub)
    tx  = Transaction.new(p1_pub,p1_piv,to,5,1)
    %{tx: tx , p1_pub: p1_pub , p2_pub: p2_pub , to: to}
  end


  test "bonne signature", %{tx: tx} do
    assert Transaction.valid_signature?(tx)
  end
  test "une transaction signée est valide", %{tx: tx} do
    assert Transaction.check_format(tx) == :ok
  end


  test "check valid signature" , %{tx: tx , p1_pub: p1_pub} do
    refute Transaction.valid_signature?(%{tx | amount: 999})
    refute Transaction.valid_signature?(%{tx | nonce: 2})
    refute Transaction.valid_signature?(%{tx | to: Transaction.address(p1_pub)})
    refute Transaction.valid_signature?(%{tx | from: "not a key"})
    refute Transaction.valid_signature?(%{tx | signature: "not a sign"})
    refute Transaction.valid_signature?(:not_tx)

  end


  test "check format", %{tx: tx} do

    assert Transaction.check_format(%{tx | amount: 0}) == {:error , :invalid_amount}
    assert Transaction.check_format(%{tx | amount: -1}) == {:error , :invalid_amount}
    assert Transaction.check_format(%{tx | nonce: -1}) == {:error, :invalid_nonce}
    #assert Transaction.check_format(%{tx | nonce: 0}) == {:error , :invalid_nonce}
    assert Transaction.check_format(%{tx | nonce: "1"}) == {:error , :invalid_nonce}
    assert Transaction.check_format(%{tx | to: nil}) == {:error , :invalid_to}
    assert Transaction.check_format(%{tx | to: "test"}) == {:error , :invalid_to}
    assert Transaction.check_format(%{foo: 1}) == {:error , :not_a_transaction}

  end


end
