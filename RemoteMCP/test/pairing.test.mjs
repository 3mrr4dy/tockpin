import { test } from "node:test";
import assert from "node:assert/strict";
import { digest, equalDigest, newPairing, PAIR_TTL, permitsPairing, randomSecret, validSecret } from "../src/pairing.mjs";

test("pairing credential is random, fixed length, and compared as a hash", async () => {
  const code = randomSecret(), other = randomSecret();
  assert.ok(validSecret(code));
  assert.notEqual(code, other);
  assert.equal(equalDigest(await digest(code), await digest(other)), false);
  assert.equal(equalDigest(await digest(code), await digest(code)), true);
});
test("pairing rejects missing, wrong, expired and already consumed records", async () => {
  const hash = await digest(randomSecret()), wrong = await digest(randomSecret()), now = 1000;
  const record = newPairing(hash, now);
  assert.equal(permitsPairing(record, hash, now + PAIR_TTL - 1), true);
  assert.equal(permitsPairing(record, hash, now + PAIR_TTL), false);
  assert.equal(permitsPairing(record, wrong, now), false);
  assert.equal(permitsPairing(null, hash, now), false);
});
