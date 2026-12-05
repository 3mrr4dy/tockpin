// Loopback test fixture only. Do not deploy: it intentionally has no OAuth
// middleware and exposes calls to the internal storage adapter.
import {Rendezvous} from "../rendezvous.mjs";
export class EnrollmentTestObject {
  constructor(state) { this.enrollment = new Rendezvous(state.storage); }
  async fetch(request) {
    const {method, input, now} = await request.json();
    this.enrollment.now = () => now;
    if (!["start","bindBrowser","poll","consumeApproved"].includes(method)) return new Response(null, {status:404});
    return Response.json(await this.enrollment[method](input));
  }
}
export default {
  fetch(request, env) {
    return env.ENROLLMENTS.getByName(new URL(request.url).pathname).fetch(request);
  }
};
