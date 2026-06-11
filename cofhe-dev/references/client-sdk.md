# @cofhe/sdk — Client SDK Patterns

TypeScript client for encrypting inputs, managing permits, and decrypting outputs. Successor to `cofhejs` (deprecated — see migration section at bottom). Requirements: Node 18+, TS 5+, viem 2+ (ethers via adapter).

## Setup (three-step: config → client → connect)

```typescript
import { createCofheConfig, createCofheClient } from '@cofhe/sdk/web'; // or /node
import { chains } from '@cofhe/sdk/chains';

const config = createCofheConfig({
  supportedChains: [chains.sepolia, chains.baseSepolia], // multichain OK
});
const client = createCofheClient(config);
await client.connect(publicClient, walletClient); // viem clients
```

Ethers v6 users:
```typescript
import { Ethers6Adapter } from '@cofhe/sdk/adapters';
const { publicClient, walletClient } = await Ethers6Adapter(provider, signer);
await client.connect(publicClient, walletClient);
```

FHE keys + TFHE WASM load lazily on the first `encryptInputs` call (not at init). Expect the first encryption to be noticeably slower — surface this in UI.

## Encrypting inputs

```typescript
import { Encryptable, EncryptStep } from '@cofhe/sdk';

const [eAmount, eFlag] = await client
  .encryptInputs([Encryptable.uint64(42n), Encryptable.bool(true)])
  .onStep((step, ctx) => {           // progress: InitTfhe → FetchKeys → Pack → Prove → Verify
    if (ctx?.isStart) setCurrentStep(step);
    if (ctx?.isEnd) console.log(`${step}: ${ctx.duration}ms`);
  })
  .execute();

// pass eAmount directly as the InEuint64 argument of your contract call
```

Builder overrides: `.setAccount(...)`, `.setChainId(...)`, `.setUseWorker(...)`.
Factories: `Encryptable.uint8/16/32/64/128`, `.bool`, `.address`.
Encryption includes ZK proof-of-knowledge generation — this is why it takes seconds, and why secrets are safe to submit.

## Decrypting — two purpose-built paths

### decryptForView — UI display only, nothing on-chain

```typescript
import { FheTypes } from '@cofhe/sdk';

const ctHash = await contract.getBalance();
const balance = await client
  .decryptForView(ctHash, FheTypes.Uint64)
  .execute(); // bigint; uses active permit automatically
```

Requires the caller's address to have ACL permission on the handle (contract must have called `FHE.allow(handle, user)`).

### decryptForTx — plaintext + Threshold Network signature for on-chain use

```typescript
const { ctHash, decryptedValue, signature } = await client
  .decryptForTx(ctHash)
  .withoutPermit()      // for FHE.allowPublic'd handles
  // .withPermit()      // for restricted handles — exactly ONE of the two is required
  .execute();

await contract.revealWinner(ctHash, decryptedValue, signature);
// contract side: FHE.publishDecryptResult / FHE.verifyDecryptResult
```

`decryptedValue` is always `bigint` — range-check before passing to narrower Solidity types.

Decision rule: contract needs to act on the value → `decryptForTx`. Human just needs to see it → `decryptForView`.

## Permits (EIP-712 decryption authorization)

Never auto-generated. Scoped to `chainId + account` — the most common source of "mystery ACL errors" is being connected to the wrong chain or account.

```typescript
// Explicit creation (prompts wallet signature)
const permit = await client.permits.createSelf({ issuer: account, name: 'My dApp' });

// Convenience: create only if absent, set as active
await client.permits.getOrCreateSelfPermit();

// Sharing permits (grant another party decryption rights) also exist:
// client.permits.createSharing(...)
```

The active permit is used automatically by `decryptForView` and `decryptForTx(...).withPermit()`.

## Error handling

Typed errors, not Result wrappers:

```typescript
import { isCofheError, CofheErrorCode } from '@cofhe/sdk';

try {
  await client.encryptInputs([...]).execute();
} catch (err) {
  if (isCofheError(err)) {
    console.error(err.code, err.message); // CofheErrorCode enum
  }
}
```

## UX pattern for the async lifecycle

Every confidential dApp flow has these states — model them explicitly:

1. `encrypting` (client-side, seconds, show EncryptStep progress)
2. `submitting` (normal tx)
3. `computing` (FHE ops resolve asynchronously off-chain — poll or listen for your contract's settlement event)
4. `decrypt-pending` (decryptForTx round-trip to Threshold Network)
5. `publishing` (the publishDecryptResult tx)
6. `settled`

## Migrating from cofhejs (old projects)

```bash
npm uninstall cofhejs && npm install @cofhe/sdk
```

| Concern | cofhejs (old) | @cofhe/sdk (new) |
|---|---|---|
| Init | `cofhejs.initializeWithEthers/Viem(...)`, env string `'TESTNET'` | config → client → `connect()`, chain objects |
| Encrypt | `cofhejs.encrypt([...], cb)` → `Result<T>` | `client.encryptInputs([...]).onStep(cb).execute()` → throws CofheError |
| Decrypt | single `cofhejs.unseal(sealed, type)` | split: `decryptForView` / `decryptForTx` (sig for on-chain — didn't exist in cofhejs) |
| Permits | auto-generated at init | explicit via `client.permits.*` |
| Errors | `Result.success/.data/.error` | try/catch typed `CofheError` |
| Keys/WASM | eager at init | lazy at first encrypt |
| Imports | `cofhejs/node`, `cofhejs/web` | `@cofhe/sdk/node`, `/web`, plus `/permits`, `/adapters`, `/chains` |

Type renames: `CoFheInUint64` → `EncryptedUint64Input` (same pattern for all widths, bool, address). `Encryptable.*` factories unchanged.

Contract-side migration: replace any `FHE.decrypt()` usage with the `allowPublic` + `publishDecryptResult` pattern (see contract-patterns.md).
