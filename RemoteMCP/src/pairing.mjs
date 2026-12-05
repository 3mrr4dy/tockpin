const FORMAT = /^[a-f0-9]{64}$/;
const encoder = new TextEncoder();
export const validSecret = (value) => typeof value === "string" && FORMAT.test(value);
export const randomSecret = () => Array.from(crypto.getRandomValues(new Uint8Array(32)), n => n.toString(16).padStart(2, "0")).join("");
export async function digest(text) {
  const data = new Uint8Array(await crypto.subtle.digest("SHA-256", encoder.encode(text)));
  return Array.from(data, n => n.toString(16).padStart(2, "0")).join("");
}
export function equalDigest(a, b) {
  if (!validSecret(a) || !validSecret(b)) return false;
  let result = 0;
  for (let i = 0; i < 64; i++) result |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return result === 0;
}
export const PAIR_TTL = 120_000;
export function newPairing(hash, now) { return { hash, expires: now + PAIR_TTL }; }
export function permitsPairing(record, hash, now) {
  return !!record && now < record.expires && equalDigest(record.hash, hash);
}
