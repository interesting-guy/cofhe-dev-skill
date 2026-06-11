# Setup, Testing, and Error Debugging

## Project setup

Two supported toolchains, both with mock environments:

**Hardhat:** `@cofhe/hardhat-plugin` (or `@cofhe/hardhat-3-plugin` for Hardhat 3). Deploys `@cofhe/mock-contracts` locally and exposes test utilities. `cofhe-hardhat-starter` is the official template repo.

**Foundry:** `@cofhe/foundry-plugin`. Provides:
- `CofheTest` — abstract base contract that deploys CoFHE mocks and exposes plaintext assertions
- `CofheClient` — in-Solidity SDK shim (one per user) producing encrypted inputs and signed permits inside Forge tests

Solidity contracts: `@fhenixprotocol/cofhe-contracts` (FHE.sol).
Pre-built confidential primitives (FHERC20/ERC-7984): `@fhenixprotocol/fhenix-confidential-contracts`.

Keep all `@cofhe/*` packages on the SAME version (sdk, plugins, mock-contracts move in lockstep, currently 0.5.x). Version mismatch is a top cause of weird failures, including `Missing revert data`.

## Networks

| Network | Plugin name | Status |
|---|---|---|
| Sepolia | `eth-sepolia` | full support, API v1 |
| Arbitrum Sepolia | `arb-sepolia` | full support, API v1 |
| Base Sepolia | `base-sepolia` | full support, API v1 |

Testnet only — no mainnet. The Commitment Registry (computation integrity records the Threshold Network checks before decrypting) lives on Arbitrum One regardless of host chain.

## Development workflow

1. **Mock first.** Mock environment = instant synchronous results + plaintext visibility for debugging + no network dependency. Environment detection is automatic when testing on the hardhat network.
2. **Testnet second.** Real async behavior, real Threshold Network round-trips, realistic gas. Mock gas numbers are NOT representative (mocks simulate higher costs).
3. Test edge cases FHE makes weird: zero values, max values (wraparound!), div-by-zero (returns max), missing-permission paths.

## Debugging errors

### First move for any `execution reverted: 0x...`

```bash
npx cofhe-errors 0x<selector>
```

Decodes all 53 CoFHE contract errors instantly (`@fhenixprotocol/cofhe-errors`).

### Error families and their fixes

**ACL / authorization** (`ACLNotAllowed`, `SenderNotAllowed`, `DirectAllowForbidden`, `OnlyOwnerAllowed`, `OnlyAggregatorAllowed`):
- 90% of the time: a `FHE.allowThis()` is missing after a state update in a PREVIOUS transaction — the contract lost access to its own stored handle.
- Or the operation touched an UNINITIALIZED mapping entry (handle 0) — e.g., first interaction from a new user. Guard reads with a ZERO-constant fallback (see contract-patterns.md).
- Or the user was never granted access (`FHE.allow(handle, user)` missing) and is trying to decrypt.
- `DirectAllowForbidden`: allowances must go through the TaskManager — use the `FHE.allow*` API, never call the ACL contract directly.

**Input validation** (`InvalidInputsAmount`, `InvalidOperationInputs`, `TooManyInputs`, `InvalidBytesLength`):
- Wrong argument count/shape to an FHE op. Check the function signature against the FHE.sol reference.

**Type / security zone** (`InvalidTypeOrSecurityZone`, `InvalidInputType`, `InvalidInputForFunction`, `InvalidSecurityZone`):
- Mixed encrypted widths (euint32 op euint64) or mismatched security zones. Make operand types identical.

**Signatures** (`InvalidSignature`, `InvalidSigner`, `InvalidAddress`):
- Usually a stale/malformed Threshold Network signature passed to `publishDecryptResult`/`verifyDecryptResult`, or a ctHash that doesn't match the signed payload. Re-run `decryptForTx` and submit the fresh triple exactly as returned.

**Delegation** (`AlreadyDelegated`, `SenderCannotBeDelegateeAddress`): duplicate or self-delegation.

### Client-side mystery failures

- **Permit/ACL error on decrypt:** permits are scoped to `chainId + account`. Verify the wallet is on the expected chain AND the expected account before anything else.
- **`decryptForTx` throws before executing:** you must call exactly one of `.withPermit()` / `.withoutPermit()`. `withoutPermit` only succeeds on `allowPublic`'d handles.
- **First encryption extremely slow / appears hung:** lazy TFHE WASM + key fetch on first `encryptInputs`. Expected; show progress via `.onStep`.
- **`Missing revert data`:** outdated `cofhe-contracts` version. Update and align all package versions.
- **Decrypted value out of range:** `decryptedValue` is `bigint`; your Solidity function takes a narrower uint. Range-check client-side.

### "My decryption is stuck"

Checklist in order:
1. Was permission granted on-chain BEFORE the decrypt request? (`allowPublic` for public, `allow`/`allowSender` for restricted)
2. Right permit mode for the ACL state of the handle?
3. Right chain + account (permit scoping)?
4. Is the handle real and finalized — did the FHE op that produced it actually settle? (Async: a handle from a tx that just landed may not be computable yet.)
5. On mock: is the mock environment actually deployed (plugin ran)?

## Where the docs are

`https://cofhe-docs.fhenix.zone` — append `.md` to any page URL for raw markdown; `/llms.txt` is the full machine-readable index. Key deep-dive pages: ACL, TaskManager, Threshold Network, decryption-request-flow, fherc20. When an API detail matters and might have changed, fetch the live docs instead of trusting memory.
