/** Which sidebar destination matches the current path. Only the longest match is active. */

export function normalizeAdminPath(pathname: string) {
  if (pathname.length > 1 && pathname.endsWith("/")) return pathname.slice(0, -1);
  return pathname;
}

export function activeNavTarget(pathname: string, targets: readonly string[]) {
  const path = normalizeAdminPath(pathname);
  let best: string | null = null;
  let bestLength = -1;
  for (const target of targets) {
    const to = normalizeAdminPath(target);
    const matches = to === "/admin" ? path === "/admin" : path === to || path.startsWith(`${to}/`);
    if (!matches || to.length <= bestLength) continue;
    best = target;
    bestLength = to.length;
  }
  return best;
}
