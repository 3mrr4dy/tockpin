import {build} from "../RemoteMCP/node_modules/esbuild/lib/main.js";
const path = relative => new URL(relative,import.meta.url).pathname;
await build({
  entryPoints:[path("./worker.mjs")],outfile:path("./build/worker.mjs"),
  nodePaths:[path("../RemoteMCP/node_modules")],bundle:true,
  format:"esm",platform:"neutral",mainFields:["module","main"],
  conditions:["workerd","worker"],external:["cloudflare:*","node:*"]
});
