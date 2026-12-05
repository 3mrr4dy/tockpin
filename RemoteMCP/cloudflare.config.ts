import { bindings, defineConfig, exports as definitions } from "cf/config";
import * as entrypoint from "./src/index.mjs" with { type: "cf-worker" };

const oauthKvId = process.env.TOCKPIN_OAUTH_KV_ID?.trim();
if (oauthKvId && !/^[a-f0-9]{32}$/i.test(oauthKvId)) throw new Error("TOCKPIN_OAUTH_KV_ID must be a Workers KV namespace ID");

export default defineConfig({
  worker: {
    name: "tockpin-remote",
    entrypoint,
    workersDev: true,
    previewUrls: false,
    compatibilityDate: "2026-08-05",
    compatibilityFlags: ["nodejs_compat","global_fetch_strictly_public"],
    env: {
      SETUP_SECRET: bindings.secret(),
      OAUTH_KV: oauthKvId ? bindings.kv({ id: oauthKvId }) : bindings.kv(),
      DEVICE_ROOM: bindings.durableObject({ worker: "tockpin-remote", exportName: "DeviceRoom" }),
    },
    exports: { DeviceRoom: definitions.durableObject({ storage: "sqlite" }) },
  },
});

