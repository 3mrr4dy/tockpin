// One home or office usually holds a whole IPv6 /64, so counting single addresses would limit nobody.
export function network(address) {
  if (!address?.includes(":") || address.includes(".")) return address ?? "unknown";
  const [head,tail] = address.toLowerCase().split("::");
  const groups = head ? head.split(":") : [];
  if (tail !== undefined) {
    const rest = tail ? tail.split(":") : [];
    while (groups.length + rest.length < 8) groups.push("0");
    groups.push(...rest);
  }
  return groups.slice(0,4).map(g=>g.replace(/^0+(?=.)/,"")).join(":")+"::/64";
}
