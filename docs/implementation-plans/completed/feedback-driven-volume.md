# Roadmap 9 — Feedback-driven volume adaptation

[ADR-0012](../../adr/ADR-0012-feedback-driven-volume.md) defines the ownership
boundaries. The migration is additive. Existing fixed programs, state and ABI
symbols continue to work.

1. **Model the evidence.** Join completed workouts to explicit prescriptions,
   retain attribution supplied by the host, and project versioned observations.
   Verify correction, withdrawal, interruption, missing feedback and asynchronous
   windows in the adaptation tests.
2. **Separate policy from acceptance.** Compare fixed and hypertrophy controls.
   Validate overrides, stale decisions, caps, expiry, cooldown and reversal
   behavior. Run six 24-opportunity sequences with replay checks.
3. **Realize accepted intent.** Supply state to accounting and combine it with
   recovery in the planning kernel. Exercise mixed progression, indirect caps,
   time pressure and failed estimates in the composer tests.
4. **Expose one workflow.** Generate the schema and declarations from the Zig
   request and response graph. Compare direct and C results byte for byte.
   Run the same scenario through WASM and packed TypeScript/browser consumers.
5. **Verify distribution.** Run `zig build check-release`, run the
   [direct example](../../contracts/adaptive-volume.md), and inspect the public
   surface snapshot. Reverting to the original target requires the host to
   stop supplying the overlay. Preserve historical decisions for replay.
