#!/usr/bin/env bash
# Prints the UDID of the pinned CI simulator: "iPhone 16" on the newest installed iOS runtime,
# falling back to the newest available iPhone so a runner image change degrades instead of failing.
#   scripts/pick-simulator.sh ["iPhone 16"]
set -euo pipefail
WANT="${1:-iPhone 16}"
xcrun simctl list devices available -j | python3 -c '
import json, re, sys
want = sys.argv[1]
devices = json.load(sys.stdin)["devices"]
def version(runtime):
    m = re.search(r"iOS-(\d+)-(\d+)", runtime)
    return (int(m.group(1)), int(m.group(2))) if m else (0, 0)
ios = sorted(((version(k), v) for k, v in devices.items() if "iOS" in k), key=lambda kv: kv[0], reverse=True)
for _, devs in ios:
    for d in devs:
        if d["name"] == want:
            print(d["udid"]); sys.exit(0)
for _, devs in ios:
    for d in devs:
        if d["name"].startswith("iPhone"):
            name = d["name"]
            print(d["udid"])
            print("pick-simulator: " + want + " not found, using " + name, file=sys.stderr)
            sys.exit(0)
sys.exit("pick-simulator: no iPhone simulator available")
' "$WANT"
