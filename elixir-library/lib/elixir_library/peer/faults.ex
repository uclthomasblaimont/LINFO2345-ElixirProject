defmodule ElixirLibrary.Peer.Faults do
  @moduledoc """
  What `ElixirLibrary.ExperimentController.run/6` decides, per node, before
  any peer spawns: whether and how it fails. This struct is only ever an
  intermediate value inside `run/6` — it is not itself stored anywhere at
  runtime. Its three fields are unpacked into the flat process-dictionary
  keys documented in `DESIGN.md` §5.2 (`:crash_at`, `:crash_after_sends`,
  `:loss_rate`), which is what `ElixirLibrary.DistributionEmulator` actually
  reads back from a running core or driver.

  Replaces the ad hoc map literal `LecturesCode/Utils/experiment_controller.ex`'s
  private `node_faults/6` used to build, with a documented contract:

    * `crash_at` — an elapsed-time deadline (ms), or `nil` if this node was
      not chosen to crash. Seeded identically into both of a node's
      processes (core and driver): the next `send_m/2` call *either* of
      them makes at or after this deadline crashes the caller. It's a
      deadline, not a timer — a node with nothing left to send after its
      deadline never actually crashes.
    * `crash_after_sends` — a send count, or `nil`. Seeded into the
      **driver only**: it crashes that node's driver right after its Nth
      call to `send_m/2` while originating the work command, deterministic
      regardless of real-time scheduling. Driver-only because only a
      driver ever *originates* the work command's sends; a core's own
      forwarding (if any) doesn't count against it.
    * `loss_rate` — an integer percentage, `0..100`, seeded identically
      into both of a node's processes. Rolled independently on every
      `send_m/2` call either of them makes.
  """

  defstruct crash_at: nil, crash_after_sends: nil, loss_rate: 0

  @type t :: %__MODULE__{
          crash_at: non_neg_integer() | nil,
          crash_after_sends: pos_integer() | nil,
          loss_rate: 0..100
        }
end
