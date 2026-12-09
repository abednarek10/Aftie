#!/usr/bin/env bash
# Fails if anything that grants privileged access is present in the given path.
#
#   scripts/check-no-secrets.sh ios                                  # source tree
#   scripts/check-no-secrets.sh ~/Library/.../Aftie.app              # built app bundle (run in CI after build)
#
# Allowed: the Supabase project URL and *publishable* key (public by design; RLS is the boundary).
# Forbidden: Supabase secret / service_role keys, the setlist.fm, Ticketmaster and Anthropic keys,
# APNs keys, and other common cloud/API tokens.
set -euo pipefail
TARGET="${1:-.}"
SCRATCH="$(mktemp -d)"
trap 'rm -rf "$SCRATCH"' EXIT

# Collect printable strings from every file (works for source trees and compiled binaries alike).
find "$TARGET" -type f \
  ! -path '*/.git/*' ! -name '*.example.xcconfig' ! -name '.env.example' ! -name 'check-no-secrets.sh' \
  ! -path '*/node_modules/*' -print0 |
  while IFS= read -r -d '' f; do
    if file -b --mime "$f" 2>/dev/null | grep -q 'charset=binary'; then
      strings -n 8 "$f" | sed "s|^|$f: |"
    else
      sed "s|^|$f: |" "$f"
    fi
  done > "$SCRATCH/all.txt"

python3 - "$SCRATCH/all.txt" <<'PY'
import base64, json, re, sys

hits = []
patterns = {
    "Supabase secret key": re.compile(r"sb_secret_[A-Za-z0-9_\-]{10,}"),
    "setlist.fm key assignment": re.compile(r"SETLISTFM_API_KEY\s*[=:]\s*['\"]?[0-9a-fA-F\-]{20,}"),
    "x-api-key header in client code": re.compile(r"x-api-key\"?\s*[:=]\s*\"[0-9A-Za-z\-]{16,}"),
    "AWS key": re.compile(r"AKIA[0-9A-Z]{16}"),
    "Private key": re.compile(r"-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----"),
    "Anthropic API key": re.compile(r"sk-ant-[A-Za-z0-9_\-]{20,}"),
    "Ticketmaster key assignment": re.compile(r"(TICKETMASTER|TM)_API_KEY\s*[=:]\s*['\"]?[A-Za-z0-9]{20,}"),
    "Google API key": re.compile(r"AIza[0-9A-Za-z_\-]{35}"),
    "GitHub token": re.compile(r"gh[pousr]_[A-Za-z0-9]{36,}"),
    "Slack token": re.compile(r"xox[abprs]-[A-Za-z0-9\-]{10,}"),
    "Stripe live key": re.compile(r"[sr]k_live_[0-9A-Za-z]{20,}"),
    "APNs auth key file": re.compile(r"AuthKey_[A-Z0-9]{10}\.p8"),
}
jwt = re.compile(r"eyJ[A-Za-z0-9_\-]+\.(eyJ[A-Za-z0-9_\-]+)\.[A-Za-z0-9_\-]+")

for line in open(sys.argv[1], errors="ignore"):
    for name, rx in patterns.items():
        if rx.search(line):
            hits.append(f"{name}: {line.strip()[:160]}")
    for m in jwt.finditer(line):
        try:
            body = m.group(1) + "=" * (-len(m.group(1)) % 4)
            claims = json.loads(base64.urlsafe_b64decode(body))
        except Exception:
            continue
        if claims.get("role") not in (None, "anon", "authenticated"):
            hits.append(f"privileged JWT (role={claims.get('role')}): {line.split(':', 1)[0]}")

if hits:
    print("SECRET SCAN FAILED")
    for h in hits:
        print("  -", h)
    sys.exit(1)
print("secret scan: clean")
PY
