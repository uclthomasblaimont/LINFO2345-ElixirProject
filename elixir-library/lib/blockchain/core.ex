defmodule Blockchain.Core do
  # Main blockchain protocol process. coordinates the mempool, block tree and gossip

  alias Blockchain.Byzantine
  alias Blockchain.Transaction
  alias Blockchain.Mempool
  alias Blockchain.Gossip
  alias Blockchain.Chain, as: BlockTree
  alias Blockchain.Block
  alias Blockchain.Mining
  alias Blockchain.Logging
  alias Blockchain.WorldState
  alias ElixirLibrary.DistributionEmulator
  alias Blockchain.Chain

  # Initialize the core with the configuration sent by the Driver
  def core_loop do
    receive do
      {:init, config} ->
        # Initialize the protocol's rdm generator
        seed = Application.get_env(:elixir_library, :coordinate_seed, 1)
        node_id = Process.get(:node_id, 0)
        byzantine? = config[:attacker_keys] != nil

        :rand.seed(:exsss, {seed, node_id, 2})

        state = %{
          tree: BlockTree.new(config.genesis, config.target, config.max_size),
          mempool: Mempool.new(),
          # keep deferred transactions that cannot be applied yet
          deferred_txs: %{},
          gossip: Gossip.new(config.peers, self(), config.fanout, config.htl_init),
          ae_interval: config.ae_interval,
          # Pour le mining
          mining_job: nil,
          mining_enabled: false,
          mining_delay: Map.get(config, :mining_delay, 5),
          miner_id: Map.get(config, :miner_id, node_id),
          names: Map.new(Enum.with_index(config.peers,1), fn {pid, i} -> {pid , "node-#{i}"} end),
          attacker_keys: config[:attacker_keys],
          time_attack: Map.get(config,:time_attack,500),
          attack_mode: Map.get(config, :attack_mode, :basic),
          attack_depth: Map.get(config, :attack_depth , 2),
          max_lag: Map.get(config, :max_lag , 4), #for give up fonction,
          fork: nil

        }
        cond do
          byzantine? and state.attack_mode == :fork ->
            Process.send_after(self(), :fork_start, Map.get(config, :attack_start, 1000))

          byzantine? ->
            Process.send_after(self(), :byzantine_tick, state.time_attack)

          true ->
            :ok
        end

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

      # ---- GOSSIP ---- #

      # Transaction received through Gossip
      # Transaction received through Gossip
      {:gossip_item, sender, %Transaction{} = tx, htl}
      when is_integer(htl) and htl >= 0 ->
        # Log the received transaction if it is valid
        if Transaction.check_format(tx) == :ok do
          hash = Transaction.hash(tx)
          Logging.event_message("delivered tx #{Logging.full(hash)} from #{state.names[sender]}")
        end

        state = handle_transaction(state, tx, {:remote, sender, htl})
        loop(state)

      # Block received through Gossip
      {:gossip_item, sender, %Block{} = block, htl}
      when is_integer(htl) and htl >= 0 ->
        state = handle_block(state, block, {:remote, sender, htl})
        loop(fork_check(state,block))

      # ---- ANTI-ENTROPY ---- #

      # Anti-entropy: receive known hashes
      {:gossip_hashes, sender, hashes}
      when is_pid(sender) and is_list(hashes) ->
        messages = Gossip.receive_hashes(state.gossip, sender, hashes)
        send_messages(messages)
        loop(state)

      # Anti-entropy: receive a request
      {:gossip_request, sender, hash}
      when is_pid(sender) ->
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


      # ---- BYZANTINE ---- #

      :byzantine_tick ->
        {pub_key,priv_key} = state.attacker_keys
        me_addr = Transaction.address(pub_key)
        {logs,messages} = Byzantine.attack(%{pub: pub_key, priv: priv_key, me: self(), miner: state.miner_id,
                  recipients: List.delete(Map.keys(BlockTree.last_state(state.tree)), me_addr),
                  nonce: WorldState.get_nonce(BlockTree.last_state(state.tree), me_addr) + 1,
                  parent: BlockTree.last_block(state.tree), target: state.tree.d,
                  peers: List.delete(Map.keys(state.names), self())})

        Logging.event_message(logs)
        send_messages(messages)
        Process.send_after(self(), :byzantine_tick, state.time_attack)
        loop(state)


      # --- BYZANTINE BOOSTED --- #

      :fork_start ->
        {pub,priv} = state.attacker_keys
        me_addr = Transaction.address(pub)
        tip_state = Chain.last_state(state.tree)
        victim = tip_state |> Map.keys() |> List.delete(me_addr) |> Enum.random() # get a random victim
        nonce = WorldState.get_nonce(tip_state,me_addr) + 1
        {t1,t2} = Byzantine.fork_txs(pub,priv,victim,me_addr,nonce)
        fork_point = Chain.last_block(state.tree)

        Logging.event_message("attack: fork at block #{fork_point.height} , with paying victim with tx #{Logging.short(Transaction.hash(t1))}, keeps tx #{Logging.short(Transaction.hash(t2))} private ")
        fork = %{status: :mining, t1: Transaction.hash(t1), t2: t2, t1_h: nil,
                 private: [], tip: fork_point, public_h: fork_point.height}

        state = handle_transaction(%{state | fork: fork}, t1, :local)
        loop(restart_mining(state))



      # ---- MINING ---- #

      # Start mining during the work phase.
      :start_mining ->
        if state.mining_enabled do
          loop(state)
        else
          state = %{state | mining_enabled: true}
          loop(restart_mining(state))
        end

      # Stop mining.
      :stop_mining ->
        state = cancel_mining(state)
        loop(%{state | mining_enabled: false})

      # A local miner found a block.
      {:mined_block, ref, %Block{} = block} ->
        case state.mining_job do
          {_pid, ^ref} ->
            state = %{state | mining_job: nil}
            state =
              case state.fork do # the attackers keep the block secret
                %{status: :mining} = f -> Logging.event_message("attack: mined private block #{block.height}")
                  fork_check(%{state | fork: %{f | private: f.private ++ [block], tip: block}}, nil)




            _ ->handle_block(state, block, :local)
          end

            # Restart if handle_block did not already start a new job.
            state =
              if state.mining_job == nil do
                restart_mining(state)
              else
                state
              end

            loop(state)

          _other ->
            # Ignore results from obsolete mining jobs.
            loop(state)
        end

      # Return the final blockchain state to the Driver
      {:get_final, caller} ->
        main_blocks = BlockTree.main_blocks(state.tree)

        result = %{
          height: BlockTree.height(state.tree),
          tip: BlockTree.last(state.tree),
          balances: BlockTree.last_state(state.tree),
          pending_txs: Mempool.size(state.mempool),
          deferred_txs: map_size(state.deferred_txs),
          known_blocks: map_size(state.tree.chain) - 1,
          confirmed_txs:
            main_blocks
            |> Enum.map(fn block -> length(block.txs) end)
            |> Enum.sum(),
          main_block_hashes: Enum.map(main_blocks, &Block.block_hash/1),
          confirmed_tx_hashes:
            main_blocks
            |> Enum.flat_map(fn block -> block.txs end)
            |> Enum.map(&Transaction.hash/1)
        }

        send(caller, {:final, result})
        loop(state)

      # ---- OTHERWISE ---- #
      # Ignore unsupported messages
      _other ->
        loop(state)
    end
  end

  # ===== TRANSACTIONS ===== #
  # Validate, store and disseminate a transaction
  defp handle_transaction(state, tx, origin) do
    with :ok <- Transaction.check_format(tx),
         hash = Transaction.hash(tx),
         false <- Gossip.known?(state.gossip, hash),
         # worldstate actuel
         world_state = BlockTree.last_state(state.tree),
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

      case origin do
        :local ->
          Logging.event_message("created tx #{Logging.full(hash)}")

        {:remote, sender, _htl} ->
          Logging.event_message("received tx #{Logging.full(hash)} from #{state.names[sender]}")
      end

      send_messages(messages)

      %{state | mempool: pool, gossip: gossip}
    else

      {:error, reason} when reason in [:invalid_signature, :insufficient_balance] -> with {:remote , sender , _} <-  origin do Logging.event_message("rejected tx #{Logging.short(Transaction.hash(tx))} from #{state.names[sender]} (#{reason})") end
      state
      _ ->
        state
    end
  end

  # ===== BLOCKS ===== #
  # Validate, store and disseminate a block.
  defp handle_block(state, block, origin) do
    old_tip = Blockchain.Chain.last(state.tree)

    case BlockTree.add_block(state.tree, block) do
      {:ok, tree, result} ->
        hash = Block.block_hash(block)
        # get the name of the sender
        from = fn {:remote, sender, _} -> state.names[sender] end

        case {origin, result} do
          {:local, _} ->
            txs = block.txs |> Enum.map(&Logging.full(Transaction.hash(&1))) |> Enum.join(" ")

            Logging.event_message(
              "mined block #{block.height} " <>
                "(hash #{Logging.full(hash)}, #{length(block.txs)} txs: #{txs})"
            )

          {_, {:new_bB, _, _}} when block.parent == old_tip ->
            Logging.event_message(
              "received block #{block.height} from #{from.(origin)} , new tip "
            )

          {_, {:new_bB, rolled_back, _}} ->
            Logging.event_message(
              "received block #{block.height} from #{from.(origin)} , switch to new tip (#{length(rolled_back)} txs rolled back)"
            )

          {_, :side_branch} ->
            Logging.event_message(
              "Received block #{block.height} from #{from.(origin)}, side branch"
            )
        end

        {gossip, messages} =
          case origin do
            :local ->
              Gossip.broadcast(state.gossip, hash, block)

            {:remote, sender, htl} ->
              Gossip.accept(state.gossip, hash, block, sender, htl)
          end

        state = %{state | tree: tree, gossip: gossip}

        state =
          case result do
            # Update mempool when we're sure that the block is on the main chain (not a side branch) + restart mining (SimpleBlockain slide 18)
            {:new_bB, rolled_back, applied} ->
              state |> update_mempool(rolled_back, applied) |> restart_mining()

            # Do nothing if the block is on a side branch
            :side_branch ->
              state
          end

        send_messages(messages)

        state


        {:error , reason} when reason not in [:block_already_present, :unknown_parent] -> with {:remote , sender , _} <- origin do
          Logging.event_message("rejected block #{block.height} from #{state.names[sender]} (#{reason})")
        end

        state

      {:error, _reason} ->
        state
    end
  end

    # ===== BYZANTINE ENHANCED: 51 % ATTACK ===== #
  # Track the public chain, then publish the private chain or give up.
  defp fork_check(%{fork: %{status: :mining} = f} = state, block) do
    f = track_public(f, block)
    h = f.tip.height

    cond do
      Byzantine.publish?(h, f.public_h, f.t1_h, state.attack_depth) ->
        Logging.event_message("attack: publish #{length(f.private)} private blocks (private h=#{h}, public h=#{f.public_h})")
        # broadcast the private blocks in order, as if just mined
        Enum.reduce(f.private, %{state | fork: %{f | status: :published}}, fn b, acc -> handle_block(acc, b, :local) end)

      Byzantine.give_up?(h, f.public_h, state.max_lag) ->
        Logging.event_message("attack: gave up (private h=#{h}, public h=#{f.public_h})")
        restart_mining(%{state | fork: %{f | status: :failed}})

      true ->
        %{state | fork: f}
    end
  end

  defp fork_check(state, _block), do: state

  # Highest public block seen, and height of the first public block holding T1
  defp track_public(f, %Block{} = b) do
    t1_here = Enum.any?(b.txs, &(Transaction.hash(&1) == f.t1))
    %{f | public_h: max(f.public_h, b.height), t1_h: f.t1_h || if(t1_here, do: b.height)}
  end

  defp track_public(f, nil), do: f

  # ===== MINING ===== #
  # Cancel the current mining job
  defp cancel_mining(%{mining_job: nil} = state) do
    state
  end

  defp cancel_mining(state) do
    Mining.stop(state.mining_job)

    %{state | mining_job: nil}
  end

  # Don't start mining when disabled
  defp restart_mining(%{mining_enabled: false} = state) do
    state
  end

  defp restart_mining(%{fork: %{status: :mining, tip: tip, job_tip: job_tip}, mining_job: job} = state)
       when job != nil and tip == job_tip do
    state
  end

  # Start mining on the current main-chain tip
  defp restart_mining(state) do
    state = cancel_mining(state)

    {parent, transactions} =
      case state.fork do
        # attacker: mine on the private tip; the first private block holds T2
        %{status: :mining, tip: tip, private: private, t2: t2} ->
          {tip, if(private == [], do: [t2], else: [])}

        _ ->
          world_state = BlockTree.last_state(state.tree)
          {BlockTree.last_block(state.tree),
           Mempool.select(state.mempool, world_state, state.tree.max_size)}
      end

    candidate =
      Block.candidate(
        parent,
        transactions,
        state.miner_id
      )

    job =
      Mining.start(
        self(),
        candidate,
        state.tree.d,
        state.mining_delay
      )

    state = %{state | mining_job: job}

    case state.fork do
      %{status: :mining} = f -> %{state | fork: Map.put(f, :job_tip, f.tip)}
      _ -> state
    end

  end

  # ===== NETWORK COMM ===== #

  # All inter-core communication uses the network emulator
  defp send_messages(messages) do
    # Save l'état courant du générateur
    random_state = :rand.export_seed()

    try do
      Enum.each(messages, fn {destination, message} ->
        DistributionEmulator.send_m(destination, message)
      end)
    after
      :rand.seed(random_state)
    end
  end

  # Schedule the next anti-entropy exchange
  defp schedule_anti_entropy(state) do
    Process.send_after(self(), :anti_entropy_tick, state.ae_interval)
  end

  # Update the mempool after a new block is accepted on the main chain (reconcile trans with new main chain)
  defp update_mempool(state, rolled_back, applied) do
    world_state = BlockTree.last_state(state.tree)

    # Rmv transactions that were rolled back and re-apply them to new world state, then rmv trans that were applied in the new block
    abandoned = Map.new(rolled_back, fn tx -> {Transaction.hash(tx), tx} end)

    # Candidates = Pending U Deferred U Abandoned
    candidates =
      state.mempool
      |> Map.merge(state.deferred_txs)
      |> Map.merge(abandoned)
      |> Mempool.remove_txs(applied)

    # Recup uniqmt les transactions valides qui peuvent retourner ds la mempool
    pool = Mempool.revalidate(candidates, world_state)

    # Garde les transactions qui ne peuvent pas encore être appliquées MAIS qui sont candidates
    deferred = Map.drop(candidates, Map.keys(pool))

    %{state | mempool: pool, deferred_txs: deferred}
  end
end
