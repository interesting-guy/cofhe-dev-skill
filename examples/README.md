# Examples

Unedited outputs from skill test runs — what Claude produces when it follows `cofhe-dev`.

| File | Prompt it answers | What it demonstrates |
|---|---|---|
| `PrivateVote.sol` | "Private voting contract, tallies hidden until close" | select-based tallying, allowPublic reveal, permissionless settlement, handle-binding |
| `ShieldedToken.sol` | "Wrap an ERC20 into a confidential token" | clamped transfers, per-user balance access, two-phase unshield, uninitialized-handle guard |
| `witness-migration.ts` | "Migrate this cofhejs code to @cofhe/sdk" | full client migration incl. explicit permits |

Educational, not audited. Testnet only.
