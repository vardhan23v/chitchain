#!/usr/bin/env bash
# Set environment variables on a Render service by name, via the Render API.
# Existing variables are preserved (the API replaces the whole set, so this merges).
# Values are never printed.
#
# Usage:
#   export RENDER_API_KEY='...'   # Render dashboard -> API Keys, or the key in ~/.render/cli.yaml
#   scripts/render-env.sh chitchain-backend FRONTEND_ORIGIN=https://chitchain.vercel.app AI_AGENT_URL=https://...
set -euo pipefail

SERVICE_NAME="${1:?usage: render-env.sh <service-name> KEY=VALUE [...]}"
shift
[ "$#" -ge 1 ] || { echo "usage: render-env.sh <service-name> KEY=VALUE [...]" >&2; exit 1; }
: "${RENDER_API_KEY:?set RENDER_API_KEY (Render API key; never commit it)}"

SERVICE_NAME="$SERVICE_NAME" python3 - "$@" <<'PYEOF'
import json, os, urllib.request

API = "https://api.render.com/v1"
H = {"Authorization": "Bearer " + os.environ["RENDER_API_KEY"], "Content-Type": "application/json"}

def call(method, path, body=None):
    req = urllib.request.Request(API + path, method=method, headers=H,
                                 data=json.dumps(body).encode() if body is not None else None)
    with urllib.request.urlopen(req, timeout=30) as r:
        raw = r.read().decode()
        return json.loads(raw) if raw.strip() else None

name = os.environ["SERVICE_NAME"]
found = call("GET", f"/services?name={name}&limit=5")
sid = next((s["service"]["id"] for s in found if s["service"]["name"] == name), None)
if not sid:
    raise SystemExit(f"service not found by name: {name}")

existing = {}
for e in (call("GET", f"/services/{sid}/env-vars") or []):
    ev = e.get("envVar", e)  # GET wraps each var as {"envVar": {"key", "value"}, "cursor": ...}
    existing[ev["key"]] = ev.get("value", "")
for arg in __import__("sys").argv[1:]:
    k, _, v = arg.partition("=")
    if not k:
        raise SystemExit(f"bad KEY=VALUE: {arg!r}")
    existing[k] = v
call("PUT", f"/services/{sid}/env-vars", [{"key": k, "value": v} for k, v in sorted(existing.items())])
print(f"[render-env] {name}: set {', '.join(k for k, *_ in [a.partition('=') for a in __import__('sys').argv[1:]])} ({len(existing)} vars total)")
PYEOF
