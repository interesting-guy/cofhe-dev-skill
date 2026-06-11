# Changelog

## v1.1 — 2026-06-11

Field findings from the first live-fire build (a sealed-bid auction on Base Sepolia, built end-to-end by Claude Code with this skill active — 22/22 tests passing). Four patches:

- **New mental-model rule: "Ciphertexts don't hide metadata."** FHE protects values, not behavior. msg.value, deposit sizes, calldata shape, and call patterns are public; any of them correlated with a secret leaks it. Found when a variable-deposit design (`msg.value >= MIN_DEPOSIT`) would have let deposit sizes act as a side channel for sealed bid amounts. Added to SKILL.md mental model + a "metadata audit" item in the review checklist.
- **New principle: do FHE work incrementally per-action, never in settlement loops.** Running aggregates (one gt+select per action) instead of iterating participants at settlement — unbounded gas, fat async batches, and a griefing vector otherwise. Found when the first design draft iterated `bidders[]` inside `settle()`.
- **New gotcha: verify bit width fits the value RANGE.** Unchecked arithmetic wraps silently — euint64 holding wei caps at ~18.4 ETH; a 20 ETH bid becomes ~1.6 ETH with no revert. Fix: re-denominate (e.g., gwei) or widen the type.
- **New fact: `euintXX.unwrap()` returns `bytes32`** in cofhe-contracts 0.1.x, not uint256 (caught via compiler error during the build).

## v1.0 — 2026-06-11

Initial release. Mental model, gotcha checklist, contract patterns (ACL, decrypt flow, clamping, randomness), @cofhe/sdk guide + cofhejs migration, error debugging reference. Includes two findings not in official docs: the handle-swap vulnerability in publish functions and the uninitialized-handle revert.
