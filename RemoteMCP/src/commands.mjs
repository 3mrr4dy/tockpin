export const MAX_DELIVERY_MS = 5000;
export const MAX_TITLE_SCALARS = 160;
export const MAX_DEVICE_OUTSTANDING = 8;
const REMEMBER_MS = 120_000;
export const TITLE_RULE = `Provide a one-line reminder title (1–${MAX_TITLE_SCALARS} characters)`;
// Count Unicode scalars, as the Mac app does, so emoji and Arabic count once per character.
export function validTitle(value) {
  const title = typeof value === "string" ? value.trim() : "";
  return title.length > 0 && [...title].length <= MAX_TITLE_SCALARS && !/\p{Cc}/u.test(title);
}
const uuidV4 = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;

export function createCommand(name, input, now = Date.now(), id = crypto.randomUUID()) {
  if (!uuidV4.test(id)) throw new TypeError("Invalid request ID");
  const base = { version: 1, id, issuedAtMs: now, expiresAtMs: now + MAX_DELIVERY_MS };
  if (name === "list_active_timers" || name === "get_mac_status") return { ...base, type: name };
  if (name === "cancel_reminder") {
    if (typeof input?.reminderId !== "string" || !uuidV4.test(input.reminderId)) throw new TypeError("Use a reminder ID from list_active_timers");
    return { ...base, type: name, reminderId: input.reminderId };
  }
  if (name !== "create_reminder") throw new TypeError("Unknown tool");
  const title = typeof input?.title === "string" ? input.title.trim() : "";
  if (!validTitle(title)) throw new TypeError(TITLE_RULE);
  const minutes = input?.minutes;
  if (!Number.isInteger(minutes) || minutes < 1 || minutes > 999) {
    throw new TypeError("Provide an integer number of minutes between 1 and 999");
  }
  return { ...base, type: name, title, minutes };
}

// Only the socket that received an instruction can confirm it. No offline backlog.
export class DeviceRelay {
  #inflight = new Map();
  #sent = new Map();

  /** An answer to a command that was sent but no longer waits, such as one from a slow Mac. */
  answersOld(id, now = Date.now()) { return (this.#sent.get(id) ?? 0) > now; }

  async send(socket, command, { now = Date.now, timeout = setTimeout, cancel = clearTimeout } = {}) {
    if (!socket || command.expiresAtMs <= now()) return { status: "not_sent" };
    if (this.#inflight.size >= MAX_DEVICE_OUTSTANDING) return { status: "busy" };
    if (this.#inflight.has(command.id)) return { status: "busy" };

    return new Promise((resolve) => {
      const finish = (outcome) => {
        this.#inflight.delete(command.id);
        cancel(alarm);
        resolve(outcome);
      };
      const alarm = timeout(() => finish({ status: "unconfirmed" }), command.expiresAtMs - now());
      this.#inflight.set(command.id, { socket, command, finish });
      for (const [id, until] of this.#sent) if (until <= now()) this.#sent.delete(id);
      this.#sent.set(command.id, now() + REMEMBER_MS);
      try { socket.send(JSON.stringify(command)); }
      catch { finish({ status: "not_sent" }); }
    });
  }

  receive(socket, ack) {
    if (!ack || ack.version !== 1) return false;
    const p = this.#inflight.get(ack.id);
    if (!p || socket !== p.socket) return false;
    if (ack.status === "rejected") {
      p.finish({ status: "rejected" });
      return true;
    }
    if (p.command.type === "create_reminder" && ack.status === "saved" &&
        Number.isSafeInteger(ack.dueAtMs) &&
        ack.dueAtMs >= p.command.issuedAtMs &&
        ack.dueAtMs <= p.command.expiresAtMs + p.command.minutes * 60000) {
      p.finish({ status: "saved", reminderId: p.command.id, dueAtMs: ack.dueAtMs });
      return true;
    }
    if (p.command.type === "get_mac_status" && ack.status === "online") {
      p.finish({ status: "online" });
      return true;
    }
    if (p.command.type === "cancel_reminder" && ack.status === "cancelled" &&
        ack.reminderId === p.command.reminderId) {
      p.finish({ status: "cancelled", reminderId: ack.reminderId });
      return true;
    }
    if (p.command.type === "list_active_timers" && ack.status === "listed" &&
        Array.isArray(ack.timers) && ack.timers.length <= 50 &&
        ack.timers.every(t => t && typeof t.title === "string" &&
          [...t.title].length <= 160 && ["Reminder", "Task"].includes(t.kind) &&
          Number.isSafeInteger(t.dueAtMs))) {
      p.finish({ status: "listed", timers: ack.timers.map(({ id, title, kind, dueAtMs }) => ({ ...(kind === "Reminder" && typeof id === "string" && uuidV4.test(id) ? { id } : {}), title, kind, dueAtMs })) });
      return true;
    }
    return false;
  }

  disconnected(socket) {
    for (const pending of this.#inflight.values()) {
      if (pending.socket === socket) pending.finish({ status: "unconfirmed" });
    }
  }
}
