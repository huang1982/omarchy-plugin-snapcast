#!/usr/bin/env bash
# Functional checks for the two helper scripts. The network, the audio tools
# and the service manager are replaced by stubs, so this runs offline and
# never touches the real snapcast service.
#
#   tests/run-tests.sh
#
# Covers the two findings from the marketplace review (issue #18059):
#   * settings are written atomically, app mode refuses a missing target, and
#     a failed write never claims success;
#   * discovery bounds its input (bytes per reply, candidate count, deadline).
set -uo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf 'FAIL %s\n' "$1"; }
check() { # check <name> <condition...>
  local name="$1"
  shift
  if "$@"; then ok "$name"; else bad "$name"; fi
}

stubs="$tmp/bin"
mkdir -p "$stubs"

# avahi-browse: $AVAHI_COUNT distinct IPv4 candidates.
cat > "$stubs/avahi-browse" <<'EOF'
#!/usr/bin/env bash
for i in $(seq 1 "${AVAHI_COUNT:-1}"); do
  printf '=;eth0;IPv4;srv%d;Snapcast;local;srv%d.local;10.0.0.%d;1704;0;txt\n' "$i" "$i" "$i"
done
EOF

# curl: a valid Server.GetStatus reply, padded to $CURL_PAD bytes and delayed
# by $CURL_SLEEP seconds.
cat > "$stubs/curl" <<'EOF'
#!/usr/bin/env bash
sleep "${CURL_SLEEP:-0}"
printf '{"jsonrpc":"2.0","id":1,"result":{"server":{"streams":[{"id":"s","uri":{"scheme":"tcp","host":"10.0.0.9:1704"},"pad":"'
head -c "${CURL_PAD:-0}" /dev/zero | tr '\0' 'x'
printf '"}]}}}\n'
EOF

# The audio tools just record that they were called.
for tool in pw-record parec socat; do
  printf '#!/usr/bin/env bash\necho "%s $*" >> "%s/calls"\ncat > /dev/null 2>/dev/null || true\n' \
    "$tool" "$tmp" > "$stubs/$tool"
done
chmod +x "$stubs"/*

export PATH="$stubs:$PATH"
export XDG_CONFIG_HOME="$tmp/config"
mkdir -p "$XDG_CONFIG_HOME"

discover() { "$repo/bin/snapcast-discover"; }
count() { jq 'length' 2>/dev/null; }

# --- discovery bounds ------------------------------------------------------
export AVAHI_COUNT=50 CURL_PAD=0 CURL_SLEEP=0
start=$(date +%s)
out=$(discover)
elapsed=$(( $(date +%s) - start ))
n=$(count <<< "$out")
check "discover caps candidates at 16 (got $n)" test "$n" -eq 16
check "discover with 50 candidates finishes fast (${elapsed}s)" test "$elapsed" -lt 10

export AVAHI_COUNT=50 CURL_SLEEP=1
start=$(date +%s)
out=$(discover)
elapsed=$(( $(date +%s) - start ))
n=$(count <<< "$out")
check "discover stops at its deadline (${elapsed}s, $n results)" test "$elapsed" -lt 16
check "deadline cuts the scan short ($n < 16)" test "$n" -lt 16

export AVAHI_COUNT=1 CURL_SLEEP=0 CURL_PAD=4194304
start=$(date +%s)
out=$(discover)
elapsed=$(( $(date +%s) - start ))
check "4 MiB reply is truncated to the byte cap, not buffered" test "$elapsed" -lt 10
check "truncated reply yields a valid array" test "$(count <<< "$out")" -le 1

export AVAHI_COUNT=0
check "no candidates prints []" test "$(discover)" = "[]"

# --- push: configuration ---------------------------------------------------
env="$XDG_CONFIG_HOME/snapcast-push.env"
rm -f "$env" "$tmp/calls"

"$repo/bin/snapcast-push" configure 10.0.0.5 5532 app "" 2>/dev/null
check "configure refuses app mode without a target" test "$?" -eq 2
check "refused configure writes no env file" test ! -e "$env"

"$repo/bin/snapcast-push" configure 10.0.0.5 5532 system "" 2>/dev/null
check "configure accepts system mode" test "$?" -eq 0
check "env file has the four settings" test "$(grep -c '^SNAPCAST_' "$env")" -eq 4
check "no temp file left behind" test -z "$(find "$XDG_CONFIG_HOME" -name '*.XXXXXX' -print -quit)"

"$repo/bin/snapcast-push" configure 10.0.0.5 5532 app "YouTube Music" 2>/dev/null
check "configure accepts app mode with a target" test "$?" -eq 0

# --- push: streaming mode --------------------------------------------------
rm -f "$tmp/calls"
"$repo/bin/snapcast-push" start 2>/dev/null
check "app mode uses pw-record" grep -q '^pw-record ' "$tmp/calls"
check "app mode does not fall back to parec" bash -c "! grep -q '^parec ' '$tmp/calls'"

"$repo/bin/snapcast-push" configure 10.0.0.5 5532 system "" 2>/dev/null
rm -f "$tmp/calls"
"$repo/bin/snapcast-push" start 2>/dev/null
check "system mode uses parec" grep -q '^parec ' "$tmp/calls"

# App mode with the target stripped from the env file must refuse to run
# rather than silently stream the whole system.
printf 'SNAPCAST_MODE=app\nSNAPCAST_TARGET=\n' > "$env"
rm -f "$tmp/calls"
"$repo/bin/snapcast-push" start 2>/dev/null
check "start refuses app mode with an empty target" test "$?" -eq 2
check "refused start captures nothing" test ! -e "$tmp/calls"

# Start gating (issue #18059): a Start must wait for the selected settings to
# be applied, and re-apply them after a failed write. Gate.js is a plain
# function library, so it can be checked without a running shell.
if command -v node >/dev/null 2>&1; then
  gate_out=$(node -e '
    const fs = require("fs")
    const src = fs.readFileSync(process.argv[1], "utf8").replace(/^\.pragma library\s*/, "")
    eval(src)
    const cases = [
      ["clean settings start now", { running: false, dirty: false }, "start"],
      ["a write in flight waits", { running: true, dirty: false }, "wait"],
      ["a failed write re-applies first", { running: false, dirty: true }, "reapply"],
      ["a write in flight outranks a failed one", { running: true, dirty: true }, "wait"],
      ["no state starts", null, "start"]
    ]
    let bad = 0
    for (const [name, state, want] of cases) {
      const got = startGate(state)
      if (got === want) console.log(`ok   ${name}`)
      else { bad++; console.log(`FAIL ${name}: got ${got}, want ${want}`) }
    }
    process.exit(bad === 0 ? 0 : 1)
  ' "$repo/Gate.js" 2>&1)
  gate_rc=$?
  printf '%s\n' "$gate_out"
  if [ "$gate_rc" -eq 0 ]; then
    pass=$((pass + 5))
  else
    fail=$((fail + 1))
  fi
else
  printf 'skip start gating checks (node not installed)\n'
fi

printf '\n%d passed, %d failed\n' "$pass" "$fail"
(( fail == 0 ))
