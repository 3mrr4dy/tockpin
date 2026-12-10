import {test} from "node:test";
import assert from "node:assert/strict";
import vm from "node:vm";
import {setupScript} from "../setup-ui.mjs";

test("approval browser waits for Mac and submits the existing OAuth form once", async()=>{
  const timers=new Map(), requests=[], events = {};
  let timerID=0;
  let submitted=0;
  const form = { dataset:{assistant:"ChatGPT"}, requestSubmit(){ submitted++; } };
  const hint = {};
  const states = [202,202,204];
  vm.runInNewContext(setupScript,{
    document:{getElementById(id){return {approval:form,"wait-hint":hint}[id];},
      addEventListener(type,fn){events[type]=fn;}},
    window:{addEventListener(type,fn){events[type]=fn;}},
    FormData: class { constructor(elem){ assert.equal(elem,form); } *[Symbol.iterator](){ yield ["handle","fixed-consent"]; yield ["client","fixed-client"]; } },
    fetch:async (path,opts)=>{ requests.push([path,JSON.parse(opts.body)]); return {status:states.shift()}; },
    setTimeout(fn){ timers.set(++timerID,fn); return timerID; },
    clearTimeout(id){ timers.delete(id); },
  });
  await new Promise(setImmediate);
  assert.equal(submitted,0);
  const foreground = events.visibilitychange();
  await foreground;
  await new Promise(setImmediate);
  assert.equal(submitted,0);
  assert.equal(requests.length,2);
  await Promise.all([events.pageshow(),events.pageshow()]);
  assert.equal(submitted,1);
  assert.equal(timers.size,0);
  assert.equal(hint.textContent,"Returning to ChatGPT…");
  assert.deepEqual(requests[0],["/authorize/status",{handle:"fixed-consent",client:"fixed-client"}]);
});
