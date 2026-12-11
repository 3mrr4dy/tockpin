// Signatures for the Mac's approval of an assistant. The Mac signs the same transcript (HostedApproval.swift).
const encoder = new TextEncoder();
const publicKey = /^04[a-f0-9]{128}$/;
const sig = /^[a-f0-9]{128}$/;
const hex = bytes => Array.from(bytes, b => b.toString(16).padStart(2, "0")).join("");
const unhex = s => Uint8Array.from(s.match(/../g), b => Number.parseInt(b, 16));
export const hash = async s => hex(new Uint8Array(await crypto.subtle.digest("SHA-256", encoder.encode(s))));

export const signedApproval = ({audience, id, client, challenge, scopes, expiresAt, key}) =>
  encoder.encode(JSON.stringify(["tockpin.hosted.approve.v1", audience, id, client, challenge, scopes, expiresAt, key]));

export async function verify(key, proof, transcript) {
  if (typeof key !== "string" || !publicKey.test(key) || typeof proof !== "string" || !sig.test(proof)) return false;
  try {
    const handle = await crypto.subtle.importKey("raw", unhex(key), {name:"ECDSA", namedCurve:"P-256"}, false, ["verify"]);
    return await crypto.subtle.verify({name:"ECDSA", hash:"SHA-256"}, handle, unhex(proof), transcript);
  } catch { return false; }
}
