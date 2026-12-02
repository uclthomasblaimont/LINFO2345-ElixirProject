defmodule Blockchain.GossipTest do
  use ExUnit.Case, async: true

  alias Blockchain.Gossip

  setup do
    gossip = Gossip.new([:a, :b, :c, :d], :a, 2, 3)

    item = {:transaction, "example"}
    hash = :crypto.hash(:sha256, :erlang.term_to_binary(item))

    %{gossip: gossip, item: item, hash: hash}
  end

  test "initialize the gossip state", ctx do
    assert ctx.gossip.me == :a
    assert ctx.gossip.peers == [:b, :c, :d]
    assert ctx.gossip.known == %{}
    assert ctx.gossip.fanout == 2
    assert ctx.gossip.htl_init == 3
  end

  test "remove duplicate peers and self" do
    gossip = Gossip.new([:a, :b, :b, :c], :a)

    assert gossip.peers == [:b, :c]
  end

  test "broadcast a new item", ctx do
    {gossip, messages} = Gossip.broadcast(ctx.gossip, ctx.hash, ctx.item)

    assert Gossip.known?(gossip, ctx.hash)
    assert Gossip.get(gossip, ctx.hash) == ctx.item
    assert Gossip.hashes(gossip) == [ctx.hash]

    assert length(messages) == 2

    destinations = Enum.map(messages, fn {peer, _message} -> peer end)

    assert length(Enum.uniq(destinations)) == 2

    assert Enum.all?(messages, fn {peer, message} ->
             peer in [:b, :c, :d] and
               message == {:gossip_item, :a, ctx.item, 3}
           end)

    # The original gossip state is unchanged.
    refute Gossip.known?(ctx.gossip, ctx.hash)
  end

  test "do not broadcast an item twice", ctx do
    {gossip, _messages} = Gossip.broadcast(ctx.gossip, ctx.hash, ctx.item)

    assert Gossip.broadcast(gossip, ctx.hash, ctx.item) == {gossip, []}
  end

  test "relay a received item with a decreased HTL", ctx do
    {gossip, messages} = Gossip.accept(ctx.gossip, ctx.hash, ctx.item, :b, 3)

    assert Gossip.known?(gossip, ctx.hash)
    assert length(messages) == 2

    destinations = Enum.map(messages, fn {peer, _message} -> peer end)

    assert Enum.sort(destinations) == [:c, :d]

    assert Enum.all?(messages, fn {_peer, message} ->
             message == {:gossip_item, :a, ctx.item, 2}
           end)
  end

  test "accept an item without relaying when HTL is zero", ctx do
    {gossip, messages} = Gossip.accept(ctx.gossip, ctx.hash, ctx.item, :b, 0)

    assert Gossip.known?(gossip, ctx.hash)
    assert messages == []
  end

  test "ignore a duplicate received from another peer", ctx do
    {gossip, _messages} = Gossip.accept(ctx.gossip, ctx.hash, ctx.item, :b, 3)

    assert Gossip.accept(gossip, ctx.hash, ctx.item, :c, 2) == {gossip, []}
  end

  test "fanout larger than the number of peers", ctx do
    gossip = Gossip.new([:a, :b, :c], :a, 10, 3)

    {_gossip, messages} = Gossip.broadcast(gossip, ctx.hash, ctx.item)

    assert length(messages) == 2
  end

  test "broadcast with no available peers", ctx do
    gossip = Gossip.new([:a], :a, 3, 3)

    {gossip, messages} = Gossip.broadcast(gossip, ctx.hash, ctx.item)

    assert Gossip.known?(gossip, ctx.hash)
    assert messages == []
  end

  test "broadcast with a fanout of zero", ctx do
    gossip = Gossip.new([:a, :b, :c], :a, 0, 3)

    {gossip, messages} = Gossip.broadcast(gossip, ctx.hash, ctx.item)

    assert Gossip.known?(gossip, ctx.hash)
    assert messages == []
  end

  test "initiate an anti-entropy exchange", ctx do
    gossip = Gossip.new([:a, :b], :a, 2, 3)

    {gossip, _messages} = Gossip.broadcast(gossip, ctx.hash, ctx.item)

    assert Gossip.anti_entropy(gossip) == [{:b, {:gossip_hashes, :a, [ctx.hash]}}]
  end

  test "anti-entropy with no available peers" do
    gossip = Gossip.new([:a], :a)

    assert Gossip.anti_entropy(gossip) == []
  end

  test "send an item missing on the remote peer", ctx do
    {gossip, _messages} = Gossip.broadcast(ctx.gossip, ctx.hash, ctx.item)

    assert Gossip.receive_hashes(gossip, :b, []) == [{:b, {:gossip_item, :a, ctx.item, 0}}]
  end

  test "request an item missing locally", ctx do
    assert Gossip.receive_hashes(ctx.gossip, :b, [ctx.hash]) == [
             {:b, {:gossip_request, :a, ctx.hash}}
           ]
  end

  test "nothing to exchange when hashes are identical", ctx do
    {gossip, _messages} = Gossip.broadcast(ctx.gossip, ctx.hash, ctx.item)

    assert Gossip.receive_hashes(gossip, :b, [ctx.hash]) == []
  end

  test "respond to a request for a known item", ctx do
    {gossip, _messages} = Gossip.broadcast(ctx.gossip, ctx.hash, ctx.item)

    assert Gossip.receive_request(gossip, :b, ctx.hash) == [{:b, {:gossip_item, :a, ctx.item, 0}}]
  end

  test "ignore a request for an unknown item", ctx do
    assert Gossip.receive_request(ctx.gossip, :b, ctx.hash) == []
  end

  test "push-pull exchanges missing items in both directions", ctx do
    item2 = {:transaction, "another example"}
    hash2 = :crypto.hash(:sha256, :erlang.term_to_binary(item2))

    {gossip, _messages} = Gossip.broadcast(ctx.gossip, ctx.hash, ctx.item)

    messages = Gossip.receive_hashes(gossip, :b, [hash2])

    assert length(messages) == 2

    assert {:b, {:gossip_item, :a, ctx.item, 0}} in messages

    assert {:b, {:gossip_request, :a, hash2}} in messages
  end

  test "recover an item missed during rumor mongering", ctx do
    node_a = Gossip.new([:a, :b], :a, 0, 3)
    node_b = Gossip.new([:a, :b], :b, 0, 3)

    # A learns an item, but rumor mongering sends nothing.
    {node_a, messages} = Gossip.broadcast(node_a, ctx.hash, ctx.item)

    assert messages == []
    refute Gossip.known?(node_b, ctx.hash)

    # B initiates anti-entropy
    assert [{:a, {:gossip_hashes, :b, remote_hashes}}] = Gossip.anti_entropy(node_b)

    # A sends the missing item to B
    assert [{:b, {:gossip_item, :a, item, 0}}] = Gossip.receive_hashes(node_a, :b, remote_hashes)

    # B accepts the item without starting another rumor
    {node_b, messages} = Gossip.accept(node_b, ctx.hash, item, :a, 0)

    assert messages == []
    assert Gossip.known?(node_b, ctx.hash)

    assert Gossip.get(node_b, ctx.hash) == ctx.item
  end
end
