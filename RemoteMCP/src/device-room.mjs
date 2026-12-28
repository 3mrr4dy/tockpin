import { DurableObject } from "cloudflare:workers";
import { createCommand, DeviceRelay } from "./commands.mjs";

import { digest, equalDigest, newPairing, permitsPairing, randomSecret, validSecret } from "./pairing.mjs";

const DEVICE = "paired-device";
// A Mac only ever answers. One that keeps sending anything else is broken, so close it and let it reconnect.
const MAX_STRAYS = 20, STRAY_WINDOW_MS = 60_000;

// This class is reachable only through a private Durable Object binding. The public
// Worker must authorize the principal and derive their device room before forwarding.
// Never use a device ID supplied by the caller to pick a namespace here.
export class DeviceRoom extends DurableObject {
  relay = new DeviceRelay();
  #strays = 0;
  #strayUntil = 0;

  async fetch(request) {
    const path = new URL(request.url).pathname;
    const storage = this.ctx.storage;
    if (path === "/issue" && request.method === "POST") {
      const code = randomSecret();
      await storage.put("pairing", newPairing(await digest(code), Date.now()));
      return Response.json({ code });
    }

    if (path === "/pair-owner" && request.method === "POST") {
      const token = randomSecret();
      const tokenHash = await digest(token);
      await storage.transaction(async tx => {
        await tx.delete("pairing");
        await tx.put("device", tokenHash);
      });
      this.closeDevice("Pairing changed");
      return Response.json({ token }, { headers: { "Cache-Control": "no-store" } });
    }

    if (path === "/exchange" && request.method === "POST") {
      const { code } = await request.json().catch(() => ({}));
      if (!validSecret(code)) return new Response("Invalid pairing code", { status: 400 });
      const token = randomSecret();
      const [hash, tokenHash] = await Promise.all([digest(code), digest(token)]);
      const accepted = await storage.transaction(async tx => {
        if (!permitsPairing(await tx.get("pairing"), hash, Date.now())) return false;
        await tx.delete("pairing");
        await tx.put("device", tokenHash);
        return true;
      });
      if (!accepted) return new Response("Pairing expired or already used", { status: 401 });
      this.closeDevice("Pairing changed");
      return Response.json({ token });
    }

    if (path === "/revoke" && request.method === "POST") {
      await storage.transaction(async tx => { await tx.delete("pairing"); await tx.delete("device"); });
      this.closeDevice("Pairing revoked");
      return new Response(null, { status: 204 });
    }

    if (path === "/device" && request.method === "GET" && request.headers.get("Upgrade")?.toLowerCase() === "websocket") {
      const token = request.headers.get("Authorization")?.match(/^Bearer ([a-f0-9]{64})$/)?.[1];
      if (!token || !equalDigest(await digest(token), await storage.get("device"))) {
        return new Response("Pair this Mac first", { status: 401 });
      }
      const [client, server] = Object.values(new WebSocketPair());
      this.closeDevice("Device reconnected");
      this.ctx.acceptWebSocket(server, [DEVICE]);
      this.#strays = 0;
      return new Response(null, { status: 101, webSocket: client });
    }

    if (path === "/command" && request.method === "POST") {
      try {
        // Internal JSON from registered MCP tools. Create a fresh expiration only
        // when requested, not when an offline connection later comes back.
        const { tool, arguments: args } = await request.json();
        const command = createCommand(tool, args);
        const active = this.ctx.getWebSockets(DEVICE).filter(ws => ws.readyState === WebSocket.OPEN);
        return Response.json(await this.relay.send(active.length === 1 ? active[0] : null, command));
      } catch (error) {
        if (error instanceof TypeError || error instanceof SyntaxError) {
          return Response.json({ status: "invalid_request" }, { status: 400 });
        }
        return Response.json({ status: "relay_error" }, { status: 503 });
      }
    }

    return new Response("Not found", { status: 404 });
  }

  closeDevice(reason) {
    for (const socket of this.ctx.getWebSockets(DEVICE)) {
      this.relay.disconnected(socket);
      try { socket.close(1000, reason); } catch {}
    }
  }

  webSocketMessage(socket, message) {
    if (typeof message === "string" && message.length <= 24 * 1024) {
      try {
        const answer = JSON.parse(message);
        if (this.relay.receive(socket, answer) || this.relay.answersOld(answer?.id)) return;
      } catch {}
    }
    const now = Date.now();
    if (now > this.#strayUntil) { this.#strays = 0; this.#strayUntil = now + STRAY_WINDOW_MS; }
    if (++this.#strays > MAX_STRAYS) {
      this.relay.disconnected(socket);
      try { socket.close(1008, "Unexpected messages"); } catch {}
    }
  }

  webSocketClose(socket) { this.relay.disconnected(socket); }
  webSocketError(socket) { this.relay.disconnected(socket); }
}
