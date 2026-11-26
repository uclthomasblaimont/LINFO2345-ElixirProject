defmodule Blockchain.Gossip do

  #voir slide 21 du chapitre gossip

  use GenServer
  require Logger


  defstruct [:id,:HTLinit,:pushpull,:M_set,:V_set,:f,:p_param,:every,:AEf]

end
