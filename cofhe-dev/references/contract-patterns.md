# CoFHE Contract Patterns (FHE.sol)

Reference for writing Solidity contracts with `@fhenixprotocol/cofhe-contracts`.

## Imports and types

```solidity
import "@fhenixprotocol/cofhe-contracts/FHE.sol";
```

| Compute type | Bits | Input struct | Notes |
|---|---|---|---|
| `euint8/16/32/64/128` | 8–128 | `InEuint8/.../InEuint128` | unchecked arithmetic (wraps) |
| `ebool` | 8 | `InEbool` | implemented as euint8 |
| `eaddress` | 160 | `InEaddress` | eq/ne/select only |

Convert inputs: `euint64 v = FHE.asEuint64(inputStruct);`
Trivial encrypt (NOT secret — plaintext was public): `FHE.asEuint32(42)`.

## Operations

Two syntaxes, identical behavior: `FHE.add(a, b)` or `a.add(b)` (bindings).

- Arithmetic: `add, sub, mul, div, rem, square` (euint only)
- Bitwise: `and, or, xor, not, shl, shr, rol, ror` (euint; and/or/xor/not also ebool)
- Comparison: `eq, ne` (all types incl. eaddress), `lt, lte, gt, gte, min, max` (euint) — all return `ebool`
- Control flow: `FHE.select(ebool cond, a, b)` — the ONLY conditional. Works on all types.

Edge behaviors:
- Overflow/underflow wraps (unchecked) — by design, revert would leak info.
- `div`/`rem` by encrypted 0 → encrypted max of the type (e.g. 255 for euint8).

## Access control (ACL) — the heart of every contract

New handles are accessible to the creating contract only for the current transaction. Six grant methods:

| Method | Grants to | Duration | Typical use |
|---|---|---|---|
| `FHE.allowThis(ct)` | this contract | persistent | after every storage write |
| `FHE.allowSender(ct)` | msg.sender | persistent | give caller read access |
| `FHE.allow(ct, addr)` | specific address | persistent | recipient balances, other contracts |
| `FHE.allowTransient(ct, addr)` | specific address | this tx only | cross-contract calls |
| `FHE.allowPublic(ct)` | everyone | persistent | values destined to be revealed (unshield, auction close). Does NOT reveal by itself — only permits decryption requests |
| (none) | creating contract | this tx only | default |

Checks: `FHE.isAllowed(ct, addr)`, `FHE.isPubliclyAllowed(ct)`.

Any FHE op on a handle the caller lacks permission for reverts with `ACLNotAllowed`. This is also the anti-replay defense: an attacker who observes a handle value cannot operate on or decrypt it.

**Rule of thumb:** every `FHE.add/sub/select/...` produces a NEW handle with fresh (transaction-scoped) permissions. Re-grant on every update.

## The decryption flow (post-FHE.decrypt era)

`FHE.decrypt()` is deprecated. The current pattern:

```solidity
// 1) Contract grants permission (e.g. when auction closes)
function closeBidding() external onlyAuctioneer {
    FHE.allowPublic(highestBid);
    auctionClosed = true;
}

// 2) Client calls decryptForTx off-chain, gets { ctHash, decryptedValue, signature }

// 3) Anyone publishes on-chain — TaskManager verifies the Threshold Network sig
function revealWinner(euint64 ctHash, uint64 plaintext, bytes calldata signature) external {
    require(auctionClosed, "not closed");
    FHE.publishDecryptResult(ctHash, plaintext, signature);
    winningBid = plaintext;
}
```

On-chain verification options:
- `FHE.publishDecryptResult(ctHash, plaintext, sig)` — verifies sig, stores result publicly (readable via `FHE.getDecryptResult`)
- `FHE.verifyDecryptResult(ctHash, plaintext, sig)` — verifies only, reverts if invalid
- `FHE.verifyDecryptResultSafe(...)` — verifies only, returns `false` if invalid
- `FHE.publishDecryptResultBatch(ctHashes[], results[], sigs[])` — batch version
- Type-specific overloads exist for ebool, euint8–128, eaddress.

The signature comes from the Threshold Network's Dispatcher (ECDSA). No trust in the publisher needed — possession of a valid signature is sufficient, so settlement can be permissionless.

## Canonical patterns

### Encrypted input from user (real secret)

```solidity
function placeBid(InEuint64 memory encryptedBid) external {
    euint64 bid = FHE.asEuint64(encryptedBid);   // verified via ZKPoK off-chain
    ebool isHigher = bid.gt(highestBid);
    euint64 newHighest = FHE.select(isHigher, bid, highestBid);
    FHE.allowThis(newHighest);                    // CRITICAL: new handle, re-grant
    highestBid = newHighest;
}
```

This is the **running-aggregate pattern** and it's a principle, not a style choice: do FHE work incrementally per-action (O(1) select/gt per bid), never loop over participants at settlement time. To track *who* leads, keep a parallel encrypted index updated in the same select: `winnerIdx = FHE.select(isHigher, FHE.asEuint32(idx), winnerIdx)` (+ allowThis). Settlement then only flips `allowPublic` and emits.

### Confidential balance update (FHERC20-style transfer)

```solidity
function transfer(address to, InEuint64 memory inAmount) public {
    euint64 amount = FHE.asEuint64(inAmount);

    // Clamp instead of revert — never branch/revert on encrypted data
    ebool canTransfer = FHE.lte(amount, _balances[msg.sender]);
    euint64 actual = FHE.select(canTransfer, amount, FHE.asEuint64(0));

    euint64 newFrom = FHE.sub(_balances[msg.sender], actual);
    euint64 newTo   = FHE.add(_balances[to], actual);

    FHE.allowThis(newFrom);          // contract keeps access
    FHE.allowThis(newTo);
    FHE.allow(newFrom, msg.sender);  // users can decryptForView their own balance
    FHE.allow(newTo, to);

    _balances[msg.sender] = newFrom;
    _balances[to] = newTo;
}
```

### Encrypted constant reuse (gas optimization)

```solidity
euint32 private ONE;
constructor() {
    ONE = FHE.asEuint32(1);
    FHE.allowThis(ONE);
}
// later: counter = FHE.add(counter, ONE); FHE.allowThis(counter);
```

### Safe reads from encrypted mappings (uninitialized handles)

A mapping entry that was never written holds handle `0`; FHE ops on it revert. Guard every read:

```solidity
euint64 private ZERO;
constructor() { ZERO = FHE.asEuint64(0); FHE.allowThis(ZERO); }

function _getBalance(address user) internal view returns (euint64) {
    euint64 bal = _balances[user];
    return euint64.unwrap(bal) == 0 ? ZERO : bal;
}
```

Use `_getBalance` everywhere instead of reading the mapping directly. (The unwrap comparison is on the plain handle value — not an FHE op — so it's safe and free.)

### Cross-contract handle passing

```solidity
euint32 secret = FHE.asEuint32(input);
FHE.allowTransient(secret, address(otherContract)); // tx-scoped
otherContract.process(secret);
```

## Anti-patterns (reject these in review)

```solidity
// ❌ Branching on a decrypted value to choose a path — leaks info
//    (also: old FHE.decrypt() no longer exists)
if (decryptedCondition > 0) { ... } else { ... }
// ✅ result = FHE.select(condition, a, b);

// ❌ Storage write without re-granting
counter = FHE.add(counter, ONE);
// (missing FHE.allowThis(counter); — next tx reverts with ACLNotAllowed)

// ❌ require on encrypted comparison — impossible & conceptually wrong
require(FHE.gt(amount, minimum));   // does not compile / leaks if forced
// ✅ clamp with select, or gate the reveal via allowPublic + verifyDecryptResult

// ❌ Treating a trivially-encrypted literal as a secret
euint64 secretPrice = FHE.asEuint64(1000);  // 1000 was public calldata!
// ✅ accept InEuint64 from the client SDK

// ❌ euint128 everywhere "to be safe" — pay 4x for nothing
// ✅ smallest sufficient width
```

## Encrypted randomness (games, lotteries, hidden draws)

Cryptographically secure random values generated *in encrypted form* — nobody (including the miner/sequencer) sees the plaintext until explicitly decrypted. This kills front-running on dice rolls, card draws, loot tables.

```solidity
FHE.randomEuint8() / randomEuint16() / randomEuint32() / randomEuint64() / randomEuint128()
```

```solidity
// Store a random value (allowThis — it's a new handle like any other)
euint32 roll = FHE.randomEuint32();
FHE.allowThis(roll);

// Random in range [0, 99]
euint32 d100 = FHE.rem(FHE.randomEuint32(), FHE.asEuint32(100));
// NOTE: rem introduces slight modulo bias unless the range divides the type's max.
// Negligible for games; don't use this construction where uniformity is consequential.

// Fair coin flip — AND with 1 forces {0,1}, uniform 50/50
ebool flip = FHE.asEbool(FHE.and(FHE.randomEuint8(), FHE.asEuint8(1)));
FHE.allowThis(flip);
```

Reveal pattern for games: keep the random value encrypted, apply game logic via `select`, and only `allowPublic` + publish what the rules say players may see (e.g., reveal the dealt card only to its owner via `FHE.allow(card, player)` + `decryptForView`).

## Gas costs

There are NO official published benchmarks yet (the docs page is "coming soon"). Do not state specific gas numbers. Reason in relative terms:
- On-chain cost is mostly event emission + state updates; the FHE computation itself happens off-chain.
- Minimize the NUMBER of FHE ops (each queues off-chain work) and the BIT WIDTH of operands.
- `mul`/`div`/`rem` are substantially heavier than `add`/`sub`/comparisons.
- Mock-environment gas numbers are not representative of testnet.

## FHERC20 / ERC-7984 (confidential tokens)

Use `@fhenixprotocol/fhenix-confidential-contracts` instead of hand-rolling:
- Encrypted balances + confidential transfers (the pattern above, productionized)
- Wrappers to shield standard ERC20s or native tokens into confidential versions ("shield"/"unshield")
- Time-based operator permission system (instead of ERC20 allowances, which would leak amounts)
- Transfer callbacks via `IERC7984Receiver`
- Unshield flow uses `allowPublic` + client-published decryption on the burned amount

## Review checklist (run on every contract)

1. Every storage write of an encrypted type followed by `FHE.allowThis()`?
2. Every user-readable encrypted value granted to that user via `FHE.allow()`?
3. Zero `if`/`require` paths that depend on encrypted data? All conditionals via `select`?
4. Underflow-able subtractions clamped (lte + select)?
5. Real secrets entering as `InEuintXX` structs (not trivial encryption)?
6. Cross-contract handle passing uses `allowTransient`?
7. Reveal flows: who calls `allowPublic`, who publishes, is the publish function access-controlled appropriately (signature makes data trustless, but business logic might still need gating)?
   - **Handle-binding check:** if the publish function takes a ctHash parameter, `require` it matches the contract's stored handle (`euintXX.unwrap(param) == euintXX.unwrap(stored)`). Otherwise a caller can submit a valid signature for a *different* publicly-decryptable handle and swap results.
8. Bit widths minimal? Constants reused? **Width fits the value range** (unchecked arithmetic wraps silently — e.g., euint64 in wei caps at 18.4 ETH; re-denominate or widen)?
9. Every read from an encrypted mapping guarded against uninitialized (handle 0) entries?
10. **Metadata audit:** ignoring ciphertexts, what does an observer learn from msg.value, deposit sizes, calldata, and call patterns? Any public quantity correlated with a secret (variable deposits, value-dependent paths) is a side channel — make it fixed/uniform.
11. FHE work done incrementally per-action (running aggregates), with no settlement-time loops over participants?
