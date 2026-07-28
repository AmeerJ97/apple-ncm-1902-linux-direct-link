# Design notes — NOT IMPLEMENTED

> **None of the software described in this directory exists.** There is no C++
> in this repository and none is currently being written. These are speculative
> design documents kept for the reasoning in them, not commitments.

The working harness is `scripts/gated-usb-ncm-traffic-test.sh` — shell, ~400
lines, and the thing that actually produced every result in this repository.

| Document | What it is |
|---|---|
| [`HARNESS_ARCHITECTURE.md`](HARNESS_ARCHITECTURE.md) | Design for a replacement harness with an explicit FSM. Unbuilt. |
| [`CPP_REFERENCE_ARCHITECTURE.md`](CPP_REFERENCE_ARCHITECTURE.md) | A C++20 reference architecture for that harness. Unbuilt. |
| [`ADRS.md`](ADRS.md) | Decision records for the above. Decisions about unbuilt software. |
| [`SOFTWARE_ARCHITECTURE_RESEARCH.md`](SOFTWARE_ARCHITECTURE_RESEARCH.md) | Background reading that fed the design. |

Honest assessment: this is roughly 700 lines of architecture for a test harness
that a 400-line shell script already covers. It was written before the
investigation resolved, when the harness looked like it would need to grow much
further than it did. Kept because the state-machine model in
`HARNESS_ARCHITECTURE.md` is a fair description of what the shell script does
implicitly — but a rewrite is not planned, and the shell harness is not
deprecated.
