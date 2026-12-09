#!/usr/bin/env bash
# Fails if the app or the Edge Functions reference a network host that isn't in
# scripts/egress-allowlist.txt (ARCHITECTURE §7.5). Host literals are extracted from:
#   app:  Swift sources and plists under ios/ (tests excluded)
#   edge: TypeScript under supabase/functions/ (tests and fixtures excluded)
#
#   scripts/check-egress.sh            # from the repo root
#   scripts/check-egress.sh <root>     # another checkout
set -euo pipefail
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
ALLOW="$(dirname "$0")/egress-allowlist.txt"

python3 - "$ROOT" "$ALLOW" <<'PY'
import fnmatch, os, re, sys

root, allow_path = sys.argv[1], sys.argv[2]
allow = {"app": [], "edge": [], "link": []}
for raw in open(allow_path):
    line = raw.split("#", 1)[0].strip()
    if not line:
        continue
    scope, host = line.split()[:2]
    if scope not in allow:
        sys.exit(f"egress-allowlist.txt: unknown scope '{scope}'")
    allow[scope].append(host.lower())

URL = re.compile(r"""https?://([A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?)(?=[:/"'`\s)?]|$)""")
TEST_DIR = re.compile(r"(^|/)(AftieTests|AftieUITests|Tests|tests|fixtures|__fixtures__|build|DerivedData|\.build)(/|$)")

def files(base, exts, exclude_suffixes=()):
    for d, dirs, fs in os.walk(base):
        rel = os.path.relpath(d, root)
        if TEST_DIR.search(rel) or "/." in "/" + rel:
            dirs[:] = []
            continue
        for f in fs:
            if f.endswith(exts) and not f.endswith(exclude_suffixes):
                yield os.path.join(d, f)

def scan(paths):
    found = {}
    for p in paths:
        for n, line in enumerate(open(p, errors="ignore"), 1):
            for m in URL.finditer(line):
                found.setdefault(m.group(1).lower(), []).append(f"{os.path.relpath(p, root)}:{n}")
    return found

def allowed(host, scopes):
    return any(fnmatch.fnmatch(host, g) for s in scopes for g in allow[s])

failures = []
app = scan(files(os.path.join(root, "ios"), (".swift", ".plist", ".entitlements")))
edge = scan(files(os.path.join(root, "supabase", "functions"), (".ts", ".js"), ("_test.ts", ".test.ts")))
for host, where in sorted(app.items()):
    if not allowed(host, ("app", "link")):
        failures.append(f"app  {host}  ({', '.join(where[:3])})")
for host, where in sorted(edge.items()):
    if not allowed(host, ("edge", "link")):
        failures.append(f"edge {host}  ({', '.join(where[:3])})")

print(f"egress: app hosts {sorted(app) or '[]'}; edge hosts {sorted(edge) or '[]'}")
if failures:
    print("EGRESS CHECK FAILED: hosts not in scripts/egress-allowlist.txt")
    for f in failures:
        print("  -", f)
    sys.exit(1)
print("egress check: clean")
PY
