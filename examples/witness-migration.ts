// ===== BEFORE (cofhejs, The Witness-era code) =====
// import { cofhejs, Encryptable, FheTypes } from 'cofhejs/web';
//
// await cofhejs.initializeWithViem({
//   viemClient: publicClient,
//   viemWalletClient: walletClient,
//   environment: 'TESTNET',
// });
//
// const enc = await cofhejs.encrypt([Encryptable.uint32(suspectId)]);
// if (!enc.success) throw new Error(enc.error);
// await contract.write.accuse([enc.data[0]]);
//
// const sealed = await contract.read.getClueValue();
// const clue = await cofhejs.unseal(sealed, FheTypes.Uint32);
// if (!clue.success) throw new Error(clue.error);
// console.log(clue.data);

// ===== AFTER (@cofhe/sdk) =====
import { createCofheConfig, createCofheClient } from '@cofhe/sdk/web';
import { Encryptable, FheTypes, isCofheError } from '@cofhe/sdk';
import { chains } from '@cofhe/sdk/chains';

// 1. config -> client -> connect (replaces initializeWithViem; env string -> chain objects)
const config = createCofheConfig({ supportedChains: [chains.baseSepolia] });
const client = createCofheClient(config);
await client.connect(publicClient, walletClient);

// 2. permits are no longer auto-generated — create explicitly before any decryptForView
await client.permits.getOrCreateSelfPermit();

try {
  // 3. encrypt: builder pattern, throws CofheError instead of Result wrapper.
  //    First call lazy-loads TFHE WASM + keys — show progress in UI.
  const [encSuspect] = await client
    .encryptInputs([Encryptable.uint32(BigInt(suspectId))])
    .onStep((step, ctx) => { if (ctx?.isStart) setStatus(step); })
    .execute();

  await contract.write.accuse([encSuspect]);

  // 4. unseal -> decryptForView (UI display; active permit used automatically)
  const ctHash = await contract.read.getClueValue();
  const clue = await client
    .decryptForView(ctHash, FheTypes.Uint32)
    .execute(); // bigint

  console.log(clue);
} catch (err) {
  if (isCofheError(err)) console.error(err.code, err.message);
  else throw err;
}

// Contract side: if the old contract used FHE.decrypt(), it must migrate to
// allowPublic + FHE.publishDecryptResult (see contract-patterns.md).
