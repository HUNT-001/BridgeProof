# Known limitations

## Design (deliberate, baseline profile)
- AXI4-Lite only: no bursts, IDs, exclusives. One clock domain, two APB targets.
- One outstanding read + one outstanding write; one APB transfer at a time.
- One IDLE cycle between back-to-back APB transfers (DEC-005), so peak throughput is 1 transfer per 3+ cycles.
- No timeout for a write whose AW or W never arrives (DEC-011).
- Address windows must be 4 KiB and 4 KiB-aligned (checked at elaboration in `apb_decoder`).

## Verification (current state)
- Milestone 1 bench is non-UVM. UVM hasn't been compiled or run on any simulator yet.
- No functional or code coverage has been collected.
- The smoke TB drives the AXI side only legally; AXI-side manager rules (AW/W/AR stability) aren't asserted on the DUT inputs.
- Random smoke issues one transaction at a time; overlapping random traffic comes with UVM `random_concurrent_rw`.
- The mutation check run during bring-up was a sanity check, not the Milestone 6 study.

## Verification findings
- **Round-robin is weakly observable (M20).** In this microarchitecture a direction's slot stays busy until its response handshake, so right after a transfer only the *other* direction can be pending. Sustained contention (T024) alternates even with a fixed-priority arbiter. The preference bit is visible only when both directions arrive together while the APB is idle. T023 now checks the winner against a prediction built from observable APB history, and kills M20.
