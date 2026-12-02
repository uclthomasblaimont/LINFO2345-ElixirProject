defmodule Blockchain.Gossip do
  # Using slides 18-21 of the Gossip course

  defstruct [:me, :peers, :known, :fanout, :htl_init]

  # Initialize the local gossip state.
  def new(peers, me, fanout \\ 3, htl_init \\ 3)
      when is_integer(fanout) and fanout >= 0 and
             is_integer(htl_init) and htl_init > 0 do
    %__MODULE__{
      me: me,
      # del doublons et soi-même
      peers: peers |> Enum.uniq() |> Enum.reject(fn p -> p == me end),
      known: %{},
      fanout: fanout,
      htl_init: htl_init
    }
  end

  # Detecter un doublon
  def known?(gossip, hash) do
    Map.has_key?(gossip.known, hash)
  end

  # retrouver un message depis son hash
  def get(gossip, hash) do
    Map.get(gossip.known, hash)
  end

  # recup lst des hash connus
  def hashes(gossip) do
    Map.keys(gossip.known)
  end

  # ---------- #

  # G-broadcast(m): broadcast a locally accepted item
  def broadcast(gossip, hash, item) do
    # si déjà connu -> ne rien faire
    if known?(gossip, hash) do
      {gossip, []}
    else
      gossip = remember(gossip, hash, item)
      # info vient de moi donc pas de prev expediteur => nil :-)
      messages = relay(gossip, item, gossip.htl_init, nil)

      {gossip, messages}
    end
  end

  # Accept a received item after validation by the Core
  def accept(gossip, hash, item, sender, htl)
      when is_integer(htl) and htl >= 0 do
    # si déjà connu -> ne rien faire
    if known?(gossip, hash) do
      {gossip, []}
    else
      gossip = remember(gossip, hash, item)

      messages =
        if htl > 0 do
          # pas oublier d'exclure l'expéditeur
          relay(gossip, item, htl - 1, sender)
        else
          []
        end

      {gossip, messages}
    end
  end

  # ---------- #

  # Add new info à l'historiq : M := M union {m}
  defp remember(gossip, hash, item) do
    %{gossip | known: Map.put(gossip.known, hash, item)}
  end

  # Select random peers excluding the prev sender (select(f, X) de la slide 21 gossip)
  defp select_peers(gossip, count, excluded) do
    gossip.peers
    |> Enum.reject(fn peer -> peer == excluded end)
    |> Enum.take_random(count)
  end

  # Prepare the messages to send to the selected peers
  defp relay(gossip, item, htl, sender) do
    peers = select_peers(gossip, gossip.fanout, sender)

    Enum.map(peers, fn peer ->
      # message = {:gossip_item, gossip.me, item, htl} à ts les peers
      {peer, {:gossip_item, gossip.me, item, htl}}
    end)
  end

  # ---------- #

  # Periodically send known hashes to a random peer (slide 21 gossip)
  def anti_entropy(gossip) do
    peers = select_peers(gossip, 1, nil)

    # envoyer à un voisin rdm un msg avec ts les hash connus
    Enum.map(peers, fn peer ->
      {peer, {:gossip_hashes, gossip.me, hashes(gossip)}}
    end)
  end

  # Compare known hashes and exchange missing items (push-pull)
  def receive_hashes(gossip, sender, remote_hashes) do
    local = MapSet.new(hashes(gossip))
    remote = MapSet.new(remote_hashes)

    # Items known locally but missing on the remote peer (M \ L)
    to_send = MapSet.difference(local, remote)
    # Items known remotely but missing locally ( L \ M)
    to_request = MapSet.difference(remote, local)

    messages =
      Enum.map(to_send, fn hash ->
        {sender, {:gossip_item, gossip.me, get(gossip, hash), 0}}
      end)

    requests =
      Enum.map(to_request, fn hash ->
        {sender, {:gossip_request, gossip.me, hash}}
      end)

    messages ++ requests
  end

  # Send a requested item if it is available
  def receive_request(gossip, sender, hash) do
    if known?(gossip, hash) do
      [{sender, {:gossip_item, gossip.me, get(gossip, hash), 0}}]
    else
      []
    end
  end
end
