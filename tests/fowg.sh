#!/usr/bin/env bash
# fowg (Fluence OPC Generator) CLI tests (no SSH).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="${ROOT}/bin/fowg"
CATALOG="${ROOT}/tests/fixtures/fowg/catalog"
SAMPLE="${ROOT}/tests/fixtures/fowg/sample"

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "ok  $*" ; }

help_out="$("$BIN" --help)"
[[ "$help_out" == *DeviceTemplate* ]] || fail "help mentions DeviceTemplate"
[[ "$help_out" == *ControlsTemplate* ]] || fail "help mentions ControlsTemplate"
[[ "$help_out" == *"Fluence OPC Generator"* ]] || fail "help mentions Fluence OPC Generator"
[[ "$help_out" == *SiteOPCUAConfigurations* ]] || fail "help mentions sudo output directory"
[[ "$help_out" == *OPCUAwhitelist-DD-MMM-YY.json* ]] || fail "help mentions dated sudo filename"
grep -q '%d-%b-%y' "$BIN" || fail "sudo filename date format is not DD-MMM-YY"
[[ "$help_out" != *"--password"* ]] || fail "help must not document --password"
[[ "$help_out" != *python* ]] || fail "help must not require python"
if grep -E '^[[:space:]]*source ' "$BIN" >/dev/null; then
  fail "fowg must be self-contained (no source)"
fi
pass "help"

! "$BIN" --password secret >/dev/null 2>&1 || fail "--password should be rejected"
pass "no password flag"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
OUT="$TMP/OPCUAwhitelist.json"
run_out="$("$BIN" --from-dir "$CATALOG" --sample "$SAMPLE" --out "$OUT")"
[[ -f "$OUT" ]] || fail "missing output"
[[ "$run_out" == *"output written to $OUT"* ]] || fail "did not notify output location: $run_out"
[[ "$run_out" == *"processing Inverter-Fluence-QA-0.3.0-Modbus.json"* ]] || fail "did not print catalog JSON filename"
[[ "$run_out" == *"processing sample-siteOPCUAConfiguration.json"* ]] || fail "did not print sample JSON filename"
grep -q 'SiteOPCUAConfigurations' "$OUT" || fail "schema missing"
grep -q 'templateName' "$OUT" || fail "templateName missing"
grep -q 'canonicalResourceName' "$OUT" || fail "canonicalResourceName missing"
grep -q 'Inverter.ActivePower' "$OUT" || fail "canonical resource missing"
grep -q '"templateName": "Inverter-Fluence-QA"' "$OUT" || fail "version/protocol not stripped from Inverter templateName"
grep -q 'Inverter-Fluence-QA-0.3.0-Modbus' "$OUT" && fail "raw filename leaked as templateName" || true
grep -q '"templateName": "Athos1N-GSP2K-Core"' "$OUT" || fail "version not stripped from Athos templateName"
grep -q '"templateName": "Enclosure-Fluence-GSP_2000_4h"' "$OUT" || fail "underscore version not stripped"
grep -q '"templateName": "BankBMS-mini"' "$OUT" || fail "name without version/protocol changed"
grep -q '"templateName": "SDU-Fluence-CORE"' "$OUT" || fail "ControlsTemplate name not stripped"
grep -q 'Core_hb' "$OUT" || fail "ControlsResources CanonicalResourceName missing"
grep -q 'Core.Spare' "$OUT" || fail "ControlsResources nested CanonicalResourceName missing"
grep -q 'Should.Not.Appear' "$OUT" && fail "non-template leaked" || true
grep -q 'ControlsInput.Should.Not.Appear' "$OUT" && fail "ControlsInput leaked" || true
grep -q 'sample-siteOPCUAConfiguration' "$OUT" || fail "sample SiteName not cloned"
grep -q '"readOnly": false' "$OUT" || fail "readOnly must be false"
grep -q '"readOnly": true' "$OUT" && fail "sample readOnly true leaked" || true
pass "from-dir sample clone"

NEST="$TMP/generated_new/flnc0001/downloads/device_catalog"
mkdir -p "$NEST"
cp "$CATALOG"/*.json "$NEST/"
OUT2="$TMP/nested.json"
"$BIN" --from-dir "$TMP/generated_new" --out "$OUT2" >/dev/null
grep -q 'BankBMS.SOC' "$OUT2" || fail "nested generated_new not scanned"
grep -q 'SiteOPCUAConfigurations' "$OUT2" || fail "default schema missing"
pass "generated_new tree"

# Duplicate CanonicalResourceName in Inverter / Controls fixtures must appear once
count="$(grep -c 'Inverter.ActivePower' "$OUT" || true)"
[[ "$count" == "1" ]] || fail "duplicate CanonicalResourceName count=$count"
count="$(grep -c 'Core_hb' "$OUT" || true)"
[[ "$count" == "1" ]] || fail "duplicate ControlsResources CanonicalResourceName count=$count"
pass "unique resources"
