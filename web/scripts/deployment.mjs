// Builds imd-deployment.json from the workflow handoff (../deployments/handoff.json) and the vetted
// chain table (../deployments/network.json), both copied unchanged from the assignment inputs.
import { readFileSync } from "node:fs";
import { keccak256, toHex } from "viem";

const here = new URL("..", import.meta.url);
const read = (p) => readFileSync(new URL(p, here));

/** Canonical ABI hash: keccak256 of compact JSON with object keys sorted, no 0x. */
export function canonicalAbiHash(abi) {
  const sort = (v) => Array.isArray(v) ? v.map(sort) : v && typeof v === "object" ? Object.fromEntries(Object.keys(v).sort().map((k) => [k, sort(v[k])])) : v;
  return keccak256(toHex(JSON.stringify(sort(abi)))).slice(2);
}

export function buildManifest(assets) {
  const handoff = JSON.parse(read("../deployments/handoff.json"));
  const networkFile = JSON.parse(read("../deployments/network.json"));
  const contracts = handoff.contracts.map((c) => {
    const abiPath = `abi/${c.name}.json`;
    const abi = JSON.parse(read(`public/${abiPath}`));
    if (!Array.isArray(abi)) throw new Error(`${abiPath} is not a raw ABI array`);
    const h = canonicalAbiHash(abi);
    if (h !== c.abiHash) throw new Error(`${abiPath} hash ${h} differs from handoff ${c.abiHash}`);
    return { name: c.name, address: c.address, abiHash: c.abiHash, abiPath };
  });
  const m = {
    version: 1,
    launchId: handoff.launchId,
    chainId: handoff.chainId,
    sourceCommit: handoff.sourceCommit,
    attestationHash: handoff.attestationHash,
    contracts,
    assets,
  };
  if (handoff.poolKey) m.poolKey = handoff.poolKey;
  if (networkFile.network) m.network = networkFile.network;
  if (networkFile.walletAddChain) m.walletAddChain = networkFile.walletAddChain;
  if (m.network && m.network.chainId !== m.chainId) throw new Error("network.json chain differs from handoff chain");
  return m;
}
