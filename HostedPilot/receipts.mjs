// SQLite analog of the Mac ledger for the isolated reliability test.
// Both effects and their receipts commit atomically. Do not use this store on the relay.
import {DatabaseSync} from "node:sqlite";
import {createHash} from "node:crypto";
const identifier = /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/;
export class LocalReceiptProbe {
  constructor(path, device) {
    this.device = device;
    this.db = new DatabaseSync(path);
    this.db.exec(`CREATE TABLE IF NOT EXISTS local_reminders (
      device TEXT, id TEXT, title TEXT, due INTEGER, cancelled INTEGER DEFAULT 0, PRIMARY KEY (device,id));
      CREATE TABLE IF NOT EXISTS local_receipts (
      device TEXT, op TEXT, digest TEXT, result TEXT, PRIMARY KEY (device,op));`);
  }
  close() { this.db.close(); }
  list() {
    return this.db.prepare("SELECT id, title, due FROM local_reminders WHERE device=? AND cancelled=0").all(this.device);
  }
  apply(c, now) {
    if (!Number.isSafeInteger(now) || !identifier.test(c?.operationID) || c.device !== this.device ||
        !Number.isSafeInteger(c.deadline) || !Number.isSafeInteger(c.issued) ||
        c.deadline - c.issued < 1 || c.deadline - c.issued > 5000) return {status:"rejected"};
    if (c.type === "create" && (typeof c.title !== "string" || !c.title.trim() ||
        [...c.title].length > 160 || /\p{Cc}/u.test(c.title) ||
        !Number.isInteger(c.minutes) || c.minutes < 1 || c.minutes > 999)) return {status:"rejected"};
    if (c.type === "cancel" && !identifier.test(c.reminderID)) return {status:"rejected"};
    if (!["create","cancel"].includes(c.type)) return {status:"rejected"};
    const digest = createHash("sha256").update(JSON.stringify([c.type,c.issued,c.deadline,c.title,c.minutes,c.reminderID])).digest("hex");
    this.db.exec("BEGIN IMMEDIATE");
    try {
      const old = this.db.prepare("SELECT digest,result FROM local_receipts WHERE device=? AND op=?").get(this.device,c.operationID);
      let result;
      if (old) result = old.digest === digest ? JSON.parse(old.result) : {status:"conflict"};
      else if (now >= c.deadline || now < c.issued - 2000) result = {status:"expired"};
      else {
        if (c.type === "create") {
          const due = c.issued + c.minutes * 60_000;
          if (!Number.isSafeInteger(due)) { this.db.exec("ROLLBACK"); return {status:"rejected"}; }
          this.db.prepare("INSERT INTO local_reminders (device,id,title,due) VALUES (?,?,?,?)").run(this.device,c.operationID,c.title,due);
          result = {status:"saved",id:c.operationID,due};
        } else {
          const changes = this.db.prepare("UPDATE local_reminders SET cancelled=1 WHERE device=? AND id=? AND cancelled=0").run(this.device,c.reminderID).changes;
          result = changes ? {status:"cancelled",id:c.reminderID} : {status:"not_found"};
        }
        this.db.prepare("INSERT INTO local_receipts VALUES (?,?,?,?)").run(this.device,c.operationID,digest,JSON.stringify(result));
      }
      this.db.exec("COMMIT");
      return result;
    } catch (e) { this.db.exec("ROLLBACK"); throw e; }
  }
}
