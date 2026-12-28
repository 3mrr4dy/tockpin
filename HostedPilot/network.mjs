// One home or office usually holds an IPv6 /56 or /64, so single addresses say little. Count by /56.
export function network(address) {
  if (!address?.includes(":") || address.includes(".")) return address ?? "unknown";
  const [head,tail] = address.toLowerCase().split("::");
  const groups = head ? head.split(":") : [];
  if (tail !== undefined) {
    const rest = tail ? tail.split(":") : [];
    while (groups.length + rest.length < 8) groups.push("0");
    groups.push(...rest);
  }
  const prefix = groups.slice(0,4).map(g=>Number.parseInt(g,16) || 0);
  prefix[3] &= 0xff00;
  return prefix.map(n=>n.toString(16)).join(":")+"::/56";
}
