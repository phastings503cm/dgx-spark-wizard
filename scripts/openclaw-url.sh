#!/usr/bin/env bash
# openclaw-url.sh — print a usable OpenClaw dashboard URL, discovered entirely at runtime.
#
# Nothing is hardcoded: gateway port, auth token, LAN address, and the TLS front
# are all detected live, so this keeps working after a port change, a DHCP change,
# a reboot, or an OpenClaw upgrade.
#
#   openclaw-url.sh              pretty output
#   openclaw-url.sh --quiet      just the URL (for scripts / clipboard)
#   openclaw-url.sh --json       machine-readable
#   openclaw-url.sh --fix-origin add the URL's origin to allowedOrigins if missing
#
# The URL contains your gateway token. Treat it like a password.
set -uo pipefail
export PATH="$HOME/.npm-global/bin:$HOME/.local/bin:$PATH"

QUIET=0; JSON=0; FIX=0
for a in "$@"; do case "$a" in
  --quiet|-q) QUIET=1 ;;
  --json)     JSON=1 ;;
  --fix-origin) FIX=1 ;;
  -h|--help)  sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) echo "unknown option: $a (try --help)" >&2; exit 2 ;;
esac; done

die(){ echo "error: $*" >&2; exit 1; }
note(){ [ "$QUIET" = 1 ] || [ "$JSON" = 1 ] || echo "$@"; }

command -v openclaw >/dev/null 2>&1 || die "openclaw not on PATH (try: export PATH=\$HOME/.npm-global/bin:\$PATH)"

# cfg <dot.path> — last non-empty line, quotes stripped (config get can emit warnings first)
cfg(){ openclaw config get "$1" 2>/dev/null | grep -v '^\s*$' | tail -1 | sed -E 's/^\s*"?//; s/"?,?\s*$//'; }

# ---------- 1. gateway port (dynamic; do not assume 18789) ----------
GW_PORT="$(cfg gateway.port)"
case "$GW_PORT" in ''|*[!0-9]*)
  # fall back: whatever openclaw itself reports it is using
  GW_PORT="$(openclaw dashboard --no-open 2>/dev/null | grep -oE 'https?://[^ ]+' | head -1 | sed -E 's#.*:([0-9]+).*#\1#')"
esac
case "$GW_PORT" in ''|*[!0-9]*) GW_PORT=18789 ;; esac

# ---------- 2. is the gateway actually up? ----------
gw_code(){ curl -s -o /dev/null -w '%{http_code}' --max-time 4 "http://127.0.0.1:$GW_PORT/" 2>/dev/null; }
GW_CODE="$(gw_code)"
if [ "$GW_CODE" = "000" ] || [ -z "$GW_CODE" ]; then
  die "gateway is not answering on 127.0.0.1:$GW_PORT
      start it with:  openclaw gateway start     (or: openclaw gateway run)"
fi

# ---------- 3. token ----------
# NOTE: `openclaw config get gateway.auth.token` returns a REDACTED placeholder,
# so read the real value out of the config file itself.
cfg_file(){ openclaw config file 2>/dev/null | tail -1 | sed "s#^~#$HOME#"; }
token_from_file(){
  local f; f="$(cfg_file)"; [ -f "$f" ] || return 1
  if command -v jq >/dev/null 2>&1; then jq -r '.gateway.auth.token // empty' "$f" 2>/dev/null
  else python3 -c 'import json,sys
d=json.load(open(sys.argv[1]))
print(d.get("gateway",{}).get("auth",{}).get("token") or "")' "$f" 2>/dev/null; fi
}
TOKEN="${OPENCLAW_GATEWAY_TOKEN:-}"
[ -n "$TOKEN" ] || TOKEN="$(token_from_file)"
[ -n "$TOKEN" ] && [ "$TOKEN" != "null" ] || die "no gateway token found (checked \$OPENCLAW_GATEWAY_TOKEN and $(cfg_file))"
case "$TOKEN" in *REDACT*|*redact*|*'***'*) die "got a redacted token — read it from $(cfg_file) instead" ;; esac

# ---------- 4. LAN address (dynamic; survives DHCP changes) ----------
LAN_IP="$(ip route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}')"
[ -n "$LAN_IP" ] || LAN_IP="$(hostname -I 2>/dev/null | awk '{print $1}')"
[ -n "$LAN_IP" ] || LAN_IP="127.0.0.1"

# ---------- 5. find a TLS front that really proxies THIS gateway ----------
# Identify the gateway's page so we can prove a candidate fronts it (not some other service).
sig(){ # $1=url, $2=extra curl args
  local body; body="$(curl -s ${2:-} --max-time 4 "$1" 2>/dev/null)" || return 1
  local title; title="$(printf '%s' "$body" | grep -oiE '<title>[^<]*</title>' | head -1)"
  if [ -n "$title" ]; then printf '%s' "$title"; else printf '%s' "$body" | head -c 200; fi
}
GW_SIG="$(sig "http://127.0.0.1:$GW_PORT/")"

TLS_PORT=""
# candidate ports = everything listening, minus the gateway port itself
CANDS="$(ss -tlnH 2>/dev/null | awk '{print $4}' | sed -E 's/.*:([0-9]+)$/\1/' | sort -un)"
for p in $CANDS; do
  [ "$p" = "$GW_PORT" ] && continue
  # must speak TLS at all
  curl -sk -o /dev/null --max-time 3 "https://127.0.0.1:$p/" 2>/dev/null || continue
  # ...and must serve the same thing the gateway does
  if [ -n "$GW_SIG" ] && [ "$(sig "https://127.0.0.1:$p/" -k)" = "$GW_SIG" ]; then TLS_PORT="$p"; break; fi
done

# ---------- 6. compose ----------
if [ -n "$TLS_PORT" ]; then
  ORIGIN="https://$LAN_IP:$TLS_PORT"; SCHEME="https (TLS front on :$TLS_PORT)"
else
  # No TLS front found. Only offer the LAN URL if the gateway is actually bound beyond loopback.
  if ss -tlnH 2>/dev/null | awk '{print $4}' | grep -qE "^(0\.0\.0\.0|\[::\]):$GW_PORT$"; then
    ORIGIN="http://$LAN_IP:$GW_PORT"; SCHEME="http (PLAINTEXT — no TLS front found)"
  else
    ORIGIN="http://127.0.0.1:$GW_PORT"; SCHEME="loopback only (use the ssh tunnel below)"
  fi
fi
URL="$ORIGIN/#token=$TOKEN"

# ---------- 7. origin allow-list check (this is what silently breaks the web UI) ----------
ORIGINS="$(openclaw config get gateway.controlUi.allowedOrigins 2>/dev/null | tr -d ' ",[]')"
ORIGIN_OK=1
printf '%s\n' "$ORIGINS" | grep -qx "$ORIGIN" || ORIGIN_OK=0
if [ "$ORIGIN_OK" = 0 ] && [ "$FIX" = 1 ]; then
  cur="$(openclaw config get gateway.controlUi.allowedOrigins 2>/dev/null | tail -n +1 | tr -d '\n')"
  case "$cur" in '['*) new="$(printf '%s' "$cur" | sed -E "s#\]\$#, \"$ORIGIN\"]#")" ;; *) new="[\"$ORIGIN\"]" ;; esac
  printf '{ gateway: { controlUi: { allowedOrigins: %s } } }' "$new" \
    | openclaw config patch --stdin --replace-path gateway.controlUi.allowedOrigins >/dev/null 2>&1 \
    && { ORIGIN_OK=1; note "added $ORIGIN to allowedOrigins (restart the gateway to apply)"; }
fi

# ---------- 8. output ----------
if [ "$JSON" = 1 ]; then
  printf '{"url":"%s","origin":"%s","gatewayPort":%s,"tlsPort":%s,"lanIp":"%s","originAllowed":%s}\n' \
    "$URL" "$ORIGIN" "$GW_PORT" "${TLS_PORT:-null}" "$LAN_IP" "$([ "$ORIGIN_OK" = 1 ] && echo true || echo false)"
  exit 0
fi
if [ "$QUIET" = 1 ]; then echo "$URL"; exit 0; fi

echo
echo "  OpenClaw dashboard"
echo "  ------------------"
echo "  $URL"
echo
echo "  transport : $SCHEME"
echo "  gateway   : 127.0.0.1:$GW_PORT  (HTTP $GW_CODE)"
echo "  host      : $LAN_IP"
if [ "$ORIGIN_OK" = 1 ]; then
  echo "  origin    : allow-listed"
else
  echo "  origin    : NOT allow-listed — the page will load but never reply."
  echo "              fix with:  $(basename "$0") --fix-origin   then: openclaw gateway restart"
fi
if [ -n "$TLS_PORT" ]; then
  fp="$(echo | openssl s_client -connect "127.0.0.1:$TLS_PORT" 2>/dev/null | openssl x509 -noout -fingerprint -sha256 2>/dev/null | cut -d= -f2)"
  [ -n "$fp" ] && echo "  cert      : ${fp:0:29}...  (self-signed; verify this in the browser warning)"
fi
[ -z "$TLS_PORT" ] && { echo; echo "  no TLS front detected. safest access from another machine:"; echo "    ssh -L $GW_PORT:127.0.0.1:$GW_PORT $USER@$LAN_IP"; echo "    then open http://127.0.0.1:$GW_PORT/#token=..."; }
echo
echo "  The token above is a password. Do not paste this URL into chats or tickets."
echo
