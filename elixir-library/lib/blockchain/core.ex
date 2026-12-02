defmodule Blockchain.Core do
  # Main blockchain protocol process. coordinates the mempool, block tree and gossip

  alias Blockchain.Transaction
  alias Blockchain.Mempool
  alias Blockchain.Gossip
  alias Blockchain.Blockchain, as: BlockTree

  alias ElixirLibrary.DistributionEmulator

  # Initialize the core with the configuration sent by the Driver
  def core_loop do
    receive do
      {:init, config} ->
        state = %{
          tree: BlockTree.new(config.genesis, config.target, config.max_size),
          mempool: Mempool.new(),
          gossip: Gossip.new(config.peers, self(), config.fanout, config.htl_init),
          ae_interval: config.ae_interval
        }

        schedule_anti_entropy(state)
        loop(state)
    end
  end

  # Main protocol loop (Slide 18 blockchain)
  defp loop(state) do
    receive do
      # Local transaction submitted by the Client
      {:submit_transaction, tx} ->
        state = handle_transaction(state, tx, :local)
        loop(state)

      # Transaction received through Gossip
      {:gossip_item, sender, %Transaction{} = tx, htl}
      when is_integer(htl) and htl >= 0 ->
        state = handle_transaction(state, tx, {:remote, sender, htl})
        loop(state)

      # Anti-entropy: receive known hashes
      {:gossip_hashes, sender, hashes} ->
        messages = Gossip.receive_hashes(state.gossip, sender, hashes)
        send_messages(messages)
        loop(state)

      # Anti-entropy: receive a request
      {:gossip_request, sender, hash} ->
        messages = Gossip.receive_request(state.gossip, sender, hash)
        send_messages(messages)
        loop(state)

      # Periodic anti-entropy exchange
      :anti_entropy_tick ->
        messages = Gossip.anti_entropy(state.gossip)
        send_messages(messages)

        schedule_anti_entropy(state)
        loop(state)

      # Return the current state to a local process
      {:get_state, caller} ->
        send(caller, {:core_state, self(), state})
        loop(state)
    end
  end

  # Validate, store and disseminate a transaction
  defp handle_transaction(state, tx, origin) do
    with :ok <- Transaction.check_format(tx),
         hash = Transaction.hash(tx),
         false <- Gossip.known?(state.gossip, hash),
         # worldstate actuel
         {:ok, world_state} <- BlockTree.last_state(state.tree),
         {:ok, pool} <- Mempool.add(state.mempool, world_state, tx) do
      {gossip, messages} =
        case origin do
          # démarre une new rumeur
          :local ->
            Gossip.broadcast(state.gossip, hash, tx)

          # continue une rumeur avec le htl restant
          {:remote, sender, htl} ->
            Gossip.accept(state.gossip, hash, tx, sender, htl)
        end

      send_messages(messages)

      %{state | mempool: pool, gossip: gossip}
    else
      _ ->
        state
    end
  end

  # All inter-core communication uses the network emulator
  defp send_messages(messages) do
    Enum.each(messages, fn {destination, message} ->
      DistributionEmulator.send_m(destination, message)
    end)
  end

  # Schedule the next anti-entropy exchange
  defp schedule_anti_entropy(state) do
    Process.send_after(self(), :anti_entropy_tick, state.ae_interval)
  end
end
