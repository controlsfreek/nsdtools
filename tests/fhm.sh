#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
expected_build=$("$ROOT_DIR/lib/bash/stamp_fhm_build.sh")
TEMP_DIR=$(mktemp -d)
MONITOR_PID=''
cleanup() {
    if [[ -n $MONITOR_PID ]]; then
        kill "$MONITOR_PID" 2>/dev/null || true
        wait "$MONITOR_PID" 2>/dev/null || true
    fi
    rm -rf -- "$TEMP_DIR"
}
trap cleanup EXIT

mkdir "$TEMP_DIR/bin"
cat >"$TEMP_DIR/bin/ping" <<'EOF'
#!/usr/bin/env bash
printf '64 bytes time=1.0 ms\n'
EOF
chmod +x "$TEMP_DIR/bin/ping"
cat >"$TEMP_DIR/bin/ip" <<'EOF'
#!/usr/bin/env bash
printf '1: lo    inet 127.0.0.1/8 scope host lo\n'
printf '2: eth0    inet 10.204.7.20/24 brd 10.204.7.255 scope global eth0\n'
EOF
chmod +x "$TEMP_DIR/bin/ip"
cat >"$TEMP_DIR/bin/dhcp-lease-list" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$TEMP_DIR/bin/dhcp-lease-list"

missing_status=0
PATH="$TEMP_DIR/bin:$PATH" "$ROOT_DIR/bin/fhm" \
    -g "$TEMP_DIR/missing.conf" >"$TEMP_DIR/missing.out" 2>"$TEMP_DIR/missing.err" || missing_status=$?
[[ $missing_status -eq 1 ]]
[[ ! -s $TEMP_DIR/missing.out ]]
grep -qF "No configuration files found at /etc/dhcp/dhcpd.conf or matching $TEMP_DIR/missing.conf" \
    "$TEMP_DIR/missing.err"
printf 'fhm missing dhcp config passed\n'

cat >"$TEMP_DIR/dhcp.conf" <<'EOF'
host c1n1r1e1 { hardware ethernet aa:bb:cc:dd:ee:ff; fixed-address 192.0.2.2; }
host c1n1r1e1sw { hardware ethernet 11:22:33:44:55:66; fixed-address 192.0.2.4; }
host c1n1r1e2 { fixed-address 192.0.2.5; }
host c1n1r1e2sw { fixed-address 192.0.2.6; }
host A_OCTE001 { hardware ethernet 00:11:22:33:44:55; fixed-address 192.0.2.1; }
host octe002 { fixed-address 192.0.2.3; }
host octe003 { fixed-address 10.8.8.1; }
host A_UPS001 { hardware ethernet 22:33:44:55:66:77; fixed-address 192.0.2.10; }
host ups003 { fixed-address 10.8.8.20; }
host ups999 { fixed-address 10.9.9.1; }
EOF

PATH="$TEMP_DIR/bin:$PATH" "$ROOT_DIR/bin/fhm" \
    -i 10 -g "$TEMP_DIR/dhcp.conf" >"$TEMP_DIR/output" 2>&1 &
MONITOR_PID=$!

for _ in {1..50}; do
    if grep -qF 'A_OCTE001' "$TEMP_DIR/output" && grep -qF 'octe002' "$TEMP_DIR/output" &&
        grep -qF 'A_UPS001' "$TEMP_DIR/output" && grep -qF 'ups999' "$TEMP_DIR/output"; then
        break
    fi
    sleep 0.1
done

if ! grep -qF 'A_OCTE001' "$TEMP_DIR/output" || ! grep -qF 'octe002' "$TEMP_DIR/output" ||
    ! grep -qF 'A_UPS001' "$TEMP_DIR/output" || ! grep -qF 'ups999' "$TEMP_DIR/output"; then
    cat "$TEMP_DIR/output" >&2
    exit 1
fi

kill "$MONITOR_PID" 2>/dev/null || true
wait "$MONITOR_PID" 2>/dev/null || true
MONITOR_PID=''

header_line=$(sed -n '1p' "$TEMP_DIR/output")
commit_count=$(git -C "$ROOT_DIR" rev-list --count HEAD)
[[ $expected_build -eq $((commit_count + 1)) ]]
[[ $header_line == 'Fluence Host Monitor'* ]]
[[ $header_line == *'build '"$expected_build"* ]]
[[ $header_line == *'dynamic'*'static up'*'static down'* ]]
if ! grep -qF 'Q quit' "$TEMP_DIR/output"; then
    printf 'footer missing Q quit hint\n' >&2
    cat "$TEMP_DIR/output" >&2
    exit 1
fi
if ! grep -qF 'R notes' "$TEMP_DIR/output"; then
    printf 'footer missing R notes hint\n' >&2
    cat "$TEMP_DIR/output" >&2
    exit 1
fi
printf 'fhm header title and build passed\n'

octe_header_line=$(grep -nF '[OCTE]' "$TEMP_DIR/output" | head -n 1 | cut -d: -f1)
octe_host_line=$(grep -nF 'octe002' "$TEMP_DIR/output" | head -n 1 | cut -d: -f1)
mixed_case_octe_line=$(grep -nF 'A_OCTE001' "$TEMP_DIR/output" | head -n 1 | cut -d: -f1)

[[ -n $octe_header_line && -n $octe_host_line && -n $mixed_case_octe_line ]]
((octe_header_line < octe_host_line))
((octe_header_line < mixed_case_octe_line))
printf 'fhm OCTE ordering passed\n'

octe001_line=$(grep -nE 'A_OCTE001[[:space:]]' "$TEMP_DIR/output" | head -n 1 | cut -d: -f1)
ups001_line=$(grep -nE 'A_UPS001[[:space:]]' "$TEMP_DIR/output" | head -n 1 | cut -d: -f1)
octe003_line=$(grep -nE 'octe003[[:space:]]' "$TEMP_DIR/output" | head -n 1 | cut -d: -f1)
ups003_line=$(grep -nE 'ups003[[:space:]]' "$TEMP_DIR/output" | head -n 1 | cut -d: -f1)
ups999_line=$(grep -nE 'ups999[[:space:]]' "$TEMP_DIR/output" | head -n 1 | cut -d: -f1)
[[ -n $octe001_line && -n $ups001_line && -n $octe003_line && -n $ups003_line && -n $ups999_line ]]
((octe001_line + 1 == ups001_line))
((octe003_line + 1 == ups003_line))
((ups001_line < octe_host_line))
((ups003_line < ups999_line))
if grep -qF '[UPS]' "$TEMP_DIR/output"; then
    printf 'UPS section should be inside [OCTE]\n' >&2
    cat "$TEMP_DIR/output" >&2
    exit 1
fi
octe001_row=$(sed -n "${octe001_line}p" "$TEMP_DIR/output")
ups001_row=$(sed -n "${ups001_line}p" "$TEMP_DIR/output")
octe001_indent=${octe001_row%%[! ]*}
ups001_indent=${ups001_row%%[! ]*}
((${#ups001_indent} == ${#octe001_indent} + 1))
core_after_ups=$(grep -nF '[c1]' "$TEMP_DIR/output" | head -n 1 | cut -d: -f1)
[[ -n $core_after_ups ]]
((octe_header_line < ups999_line))
((ups999_line < core_after_ups))
printf 'fhm UPS under matching OCTE passed\n'

core_line=$(grep -nF '[c1]' "$TEMP_DIR/output" | head -n 1 | cut -d: -f1)
switch_line=$(grep -nF '10.204.7.134' "$TEMP_DIR/output" | head -n 1 | cut -d: -f1)
pcs_line=$(grep -nE 'c1-core-pcs[[:space:]]' "$TEMP_DIR/output" | head -n 1 | cut -d: -f1)
host_line=$(grep -nE 'c1n1r1e1[[:space:]]' "$TEMP_DIR/output" | head -n 1 | cut -d: -f1)
[[ -n $core_line && -n $switch_line && -n $pcs_line && -n $host_line ]]
((core_line < switch_line))
((switch_line < pcs_line))
((pcs_line < host_line))
if ! grep -qE 'c1-core-pcs[[:space:]].*10\.101\.8\.151' "$TEMP_DIR/output"; then
    printf 'core PCS missing or wrong address\n' >&2
    cat "$TEMP_DIR/output" >&2
    exit 1
fi
pcs_row=$(sed -n "${pcs_line}p" "$TEMP_DIR/output")
switch_row=$(sed -n "${switch_line}p" "$TEMP_DIR/output")
pcs_indent=${pcs_row%%[! ]*}
switch_indent=${switch_row%%[! ]*}
((${#pcs_indent} == ${#switch_indent}))
if grep -qF 'aa:bb:cc:dd:ee:ff' "$TEMP_DIR/output"; then
    printf 'MAC shown without -m\n' >&2
    cat "$TEMP_DIR/output" >&2
    exit 1
fi
printf 'fhm core switch passed\n'
printf 'fhm core pcs passed\n'

e1sw_line=$(grep -nE 'c1n1r1e1sw[[:space:]]' "$TEMP_DIR/output" | head -n 1 | cut -d: -f1)
e1_line=$(grep -nE 'c1n1r1e1[[:space:]]' "$TEMP_DIR/output" | head -n 1 | cut -d: -f1)
e2sw_line=$(grep -nE 'c1n1r1e2sw[[:space:]]' "$TEMP_DIR/output" | head -n 1 | cut -d: -f1)
e2_line=$(grep -nE 'c1n1r1e2[[:space:]]' "$TEMP_DIR/output" | head -n 1 | cut -d: -f1)
[[ -n $e1sw_line && -n $e1_line && -n $e2sw_line && -n $e2_line ]]
((e1sw_line + 1 == e1_line))
((e2sw_line + 1 == e2_line))
((e1_line < e2sw_line))
e1sw_row=$(sed -n "${e1sw_line}p" "$TEMP_DIR/output")
e1_row=$(sed -n "${e1_line}p" "$TEMP_DIR/output")
e1sw_indent=${e1sw_row%%[! ]*}
e1_indent=${e1_row%%[! ]*}
((${#e1_indent} == ${#e1sw_indent} + 1))
printf 'fhm enclosure switch order passed\n'

PATH="$TEMP_DIR/bin:$PATH" "$ROOT_DIR/bin/fhm" \
    -m -i 10 -g "$TEMP_DIR/dhcp.conf" >"$TEMP_DIR/mac.out" 2>&1 &
MONITOR_PID=$!

for _ in {1..50}; do
    if grep -qF 'aa:bb:cc:dd:ee:ff' "$TEMP_DIR/mac.out" && grep -qF '192.0.2.2' "$TEMP_DIR/mac.out"; then
        break
    fi
    sleep 0.1
done

if ! grep -qF 'aa:bb:cc:dd:ee:ff' "$TEMP_DIR/mac.out" || ! grep -qF '192.0.2.2' "$TEMP_DIR/mac.out"; then
    cat "$TEMP_DIR/mac.out" >&2
    exit 1
fi
if ! grep -qF '00:11:22:33:44:55' "$TEMP_DIR/mac.out"; then
    cat "$TEMP_DIR/mac.out" >&2
    exit 1
fi
if ! grep -qE 'octe002[[:space:]].*192\.0\.2\.3[[:space:]]+-[[:space:]]' "$TEMP_DIR/mac.out"; then
    cat "$TEMP_DIR/mac.out" >&2
    exit 1
fi

kill "$MONITOR_PID" 2>/dev/null || true
wait "$MONITOR_PID" 2>/dev/null || true
MONITOR_PID=''
printf 'fhm MAC display passed\n'

{
    printf 'host A_OCTE001 { fixed-address 192.0.2.1; }\n'
    for core in 1 2 3 4 5 6; do
        for node in 1 2; do
            for enclosure in 1 2 3 4; do
                printf 'host c%sn%sr1e%s { fixed-address 10.0.%s.%s%s; }\n' \
                    "$core" "$node" "$enclosure" "$core" "$node" "$enclosure"
            done
        done
    done
} >"$TEMP_DIR/pages.conf"

PATH="$TEMP_DIR/bin:$PATH" \
    FHM_TEST_ROWS=12 FHM_TEST_COLS=80 FHM_TEST_PAGE=2 \
    "$ROOT_DIR/bin/fhm" -i 10 -g "$TEMP_DIR/pages.conf" >"$TEMP_DIR/page2.out" 2>&1 &
MONITOR_PID=$!

for _ in {1..50}; do
    if grep -qE '\[c[0-9]+\]' "$TEMP_DIR/page2.out"; then
        break
    fi
    sleep 0.1
done

kill "$MONITOR_PID" 2>/dev/null || true
wait "$MONITOR_PID" 2>/dev/null || true
MONITOR_PID=''

if ! grep -qE '\[c[0-9]+\]' "$TEMP_DIR/page2.out"; then
    cat "$TEMP_DIR/page2.out" >&2
    exit 1
fi

grid_start=$(awk 'NR > 2 && $0 ~ /[^[:space:]]/ { print NR; exit }' "$TEMP_DIR/page2.out")
[[ -n $grid_start ]]
first_grid_line=$(sed -n "${grid_start}p" "$TEMP_DIR/page2.out")
if [[ $first_grid_line != *\[c[0-9]*\]* ]]; then
    printf 'page 2 did not start at a core header: %s\n' "$first_grid_line" >&2
    cat "$TEMP_DIR/page2.out" >&2
    exit 1
fi
if [[ $first_grid_line == *\[n[0-9]*\]* ]]; then
    printf 'page 2 started with a node header: %s\n' "$first_grid_line" >&2
    cat "$TEMP_DIR/page2.out" >&2
    exit 1
fi
printf 'fhm page starts at core top passed\n'

assert_first_grid_line_has_no_hosts() {
    local output=$1
    local label=$2
    local grid_start first_grid_line
    grid_start=$(awk 'NR > 2 && $0 ~ /[^[:space:]]/ { print NR; exit }' "$output")
    [[ -n $grid_start ]]
    first_grid_line=$(sed -n "${grid_start}p" "$output")
    if [[ $first_grid_line =~ [0-9]+\.[0-9]+\.[0-9]+\.[0-9]+ ]]; then
        printf '%s first grid line included a host address: %s\n' "$label" "$first_grid_line" >&2
        cat "$output" >&2
        exit 1
    fi
    if [[ $first_grid_line == *octe002* || $first_grid_line == *A_OCTE* || $first_grid_line == *c[0-9]n* || $first_grid_line == *-core-switch* || $first_grid_line == *-core-pcs* ]]; then
        printf '%s first grid line included a host name: %s\n' "$label" "$first_grid_line" >&2
        cat "$output" >&2
        exit 1
    fi
}

PATH="$TEMP_DIR/bin:$PATH" \
    FHM_TEST_ROWS=12 FHM_TEST_COLS=120 \
    "$ROOT_DIR/bin/fhm" -i 10 -g "$TEMP_DIR/dhcp.conf" >"$TEMP_DIR/wide.out" 2>&1 &
MONITOR_PID=$!

for _ in {1..50}; do
    if grep -qF '[OCTE]' "$TEMP_DIR/wide.out"; then
        break
    fi
    sleep 0.1
done

kill "$MONITOR_PID" 2>/dev/null || true
wait "$MONITOR_PID" 2>/dev/null || true
MONITOR_PID=''

if ! grep -qF '[OCTE]' "$TEMP_DIR/wide.out"; then
    cat "$TEMP_DIR/wide.out" >&2
    exit 1
fi
assert_first_grid_line_has_no_hosts "$TEMP_DIR/wide.out" 'wide page 1'

PATH="$TEMP_DIR/bin:$PATH" \
    FHM_TEST_ROWS=12 FHM_TEST_COLS=120 FHM_TEST_PAGE=2 \
    "$ROOT_DIR/bin/fhm" -i 10 -g "$TEMP_DIR/pages.conf" >"$TEMP_DIR/wide-page2.out" 2>&1 &
MONITOR_PID=$!

for _ in {1..50}; do
    if grep -qE '\[c[0-9]+\]' "$TEMP_DIR/wide-page2.out"; then
        break
    fi
    sleep 0.1
done

kill "$MONITOR_PID" 2>/dev/null || true
wait "$MONITOR_PID" 2>/dev/null || true
MONITOR_PID=''

if ! grep -qE '\[c[0-9]+\]' "$TEMP_DIR/wide-page2.out"; then
    cat "$TEMP_DIR/wide-page2.out" >&2
    exit 1
fi
assert_first_grid_line_has_no_hosts "$TEMP_DIR/wide-page2.out" 'wide page 2'
printf 'fhm first grid line has no hosts passed\n'

PATH="$TEMP_DIR/bin:$PATH" \
    FHM_TEST_ROWS=12 FHM_TEST_COLS=140 \
    "$ROOT_DIR/bin/fhm" -i 10 -g "$TEMP_DIR/pages.conf" >"$TEMP_DIR/span.out" 2>&1 &
MONITOR_PID=$!

for _ in {1..50}; do
    if grep -qF '[c1]' "$TEMP_DIR/span.out"; then
        break
    fi
    sleep 0.1
done

kill "$MONITOR_PID" 2>/dev/null || true
wait "$MONITOR_PID" 2>/dev/null || true
MONITOR_PID=''

if ! grep -qF '[c1]' "$TEMP_DIR/span.out" || ! grep -qE 'c1n1r1e1[[:space:]]' "$TEMP_DIR/span.out"; then
    cat "$TEMP_DIR/span.out" >&2
    exit 1
fi
if grep -qF '[c2]' "$TEMP_DIR/span.out" || grep -qF 'c2-core-switch' "$TEMP_DIR/span.out" ||
    grep -qF 'c2-core-pcs' "$TEMP_DIR/span.out" || grep -qE 'c2n1r1e1[[:space:]]' "$TEMP_DIR/span.out"; then
    printf 'page 1 leaked the next core onto the bottom of the columns\n' >&2
    cat "$TEMP_DIR/span.out" >&2
    exit 1
fi
printf 'fhm page does not leak next core passed\n'

PATH="$TEMP_DIR/bin:$PATH" \
    FHM_TEST_ROWS=12 FHM_TEST_COLS=140 FHM_TEST_PAGE=2 \
    "$ROOT_DIR/bin/fhm" -i 10 -g "$TEMP_DIR/pages.conf" >"$TEMP_DIR/span2.out" 2>&1 &
MONITOR_PID=$!

for _ in {1..50}; do
    if grep -qF '[c2]' "$TEMP_DIR/span2.out"; then
        break
    fi
    sleep 0.1
done

kill "$MONITOR_PID" 2>/dev/null || true
wait "$MONITOR_PID" 2>/dev/null || true
MONITOR_PID=''

if ! grep -qF '[c2]' "$TEMP_DIR/span2.out" || ! grep -qF 'c2-core-switch' "$TEMP_DIR/span2.out" ||
    ! grep -qE 'c2-core-pcs[[:space:]].*10\.102\.8\.151' "$TEMP_DIR/span2.out"; then
    cat "$TEMP_DIR/span2.out" >&2
    exit 1
fi
if grep -qE 'c1n1r1e1[[:space:]]' "$TEMP_DIR/span2.out"; then
    printf 'page 2 included the previous core\n' >&2
    cat "$TEMP_DIR/span2.out" >&2
    exit 1
fi
printf 'fhm next page starts at snapped core passed\n'

PATH="$TEMP_DIR/bin:$PATH" "$ROOT_DIR/bin/fhm" \
    -c -i 10 -g "$TEMP_DIR/dhcp.conf" >"$TEMP_DIR/collapse-up.out" 2>&1 &
MONITOR_PID=$!

for _ in {1..50}; do
    if grep -qE 'c1n1r1e1[[:space:]]' "$TEMP_DIR/collapse-up.out"; then
        break
    fi
    sleep 0.1
done

if ! grep -qE 'c1n1r1e1[[:space:]]' "$TEMP_DIR/collapse-up.out"; then
    cat "$TEMP_DIR/collapse-up.out" >&2
    exit 1
fi

kill "$MONITOR_PID" 2>/dev/null || true
wait "$MONITOR_PID" 2>/dev/null || true
MONITOR_PID=''
printf 'fhm collapse keeps pingable cores passed\n'

cat >"$TEMP_DIR/bin/ping" <<'EOF'
#!/usr/bin/env bash
addr=${!#}
if [[ $addr == 10.204.7.134 ]]; then
    printf '100%% packet loss\n'
    exit 1
fi
printf '64 bytes time=1.0 ms\n'
EOF
chmod +x "$TEMP_DIR/bin/ping"

cat >"$TEMP_DIR/collapse.conf" <<'EOF'
host c1n1r1e1 { hardware ethernet aa:bb:cc:dd:ee:ff; fixed-address 192.0.2.2; }
host c1n1r1e1sw { hardware ethernet 11:22:33:44:55:66; fixed-address 192.0.2.4; }
host c2n1r1e1 { fixed-address 192.0.2.20; }
host A_OCTE001 { hardware ethernet 00:11:22:33:44:55; fixed-address 192.0.2.1; }
EOF

PATH="$TEMP_DIR/bin:$PATH" "$ROOT_DIR/bin/fhm" \
    -i 10 -g "$TEMP_DIR/collapse.conf" >"$TEMP_DIR/collapse-off.out" 2>&1 &
MONITOR_PID=$!

for _ in {1..50}; do
    if grep -qE 'c1n1r1e1[[:space:]]' "$TEMP_DIR/collapse-off.out" &&
        grep -qE 'c2n1r1e1[[:space:]]' "$TEMP_DIR/collapse-off.out"; then
        break
    fi
    sleep 0.1
done

if ! grep -qE 'c1n1r1e1[[:space:]]' "$TEMP_DIR/collapse-off.out" ||
    ! grep -qE 'c2n1r1e1[[:space:]]' "$TEMP_DIR/collapse-off.out"; then
    cat "$TEMP_DIR/collapse-off.out" >&2
    exit 1
fi

kill "$MONITOR_PID" 2>/dev/null || true
wait "$MONITOR_PID" 2>/dev/null || true
MONITOR_PID=''
printf 'fhm down core switch still shows hosts without -c passed\n'

PATH="$TEMP_DIR/bin:$PATH" "$ROOT_DIR/bin/fhm" \
    -c -i 10 -g "$TEMP_DIR/collapse.conf" >"$TEMP_DIR/collapse-down.out" 2>&1 &
MONITOR_PID=$!

for _ in {1..50}; do
    if grep -qF '[c1]' "$TEMP_DIR/collapse-down.out" &&
        grep -qF '10.204.7.134' "$TEMP_DIR/collapse-down.out" &&
        grep -qE 'c2n1r1e1[[:space:]]' "$TEMP_DIR/collapse-down.out" &&
        grep -qF 'A_OCTE001' "$TEMP_DIR/collapse-down.out"; then
        break
    fi
    sleep 0.1
done

if ! grep -qF '[c1]' "$TEMP_DIR/collapse-down.out" ||
    ! grep -qF '10.204.7.134' "$TEMP_DIR/collapse-down.out" ||
    ! grep -qE 'c1-core-pcs[[:space:]].*10\.101\.8\.151' "$TEMP_DIR/collapse-down.out" ||
    ! grep -qE 'c2n1r1e1[[:space:]]' "$TEMP_DIR/collapse-down.out" ||
    ! grep -qF 'A_OCTE001' "$TEMP_DIR/collapse-down.out"; then
    cat "$TEMP_DIR/collapse-down.out" >&2
    exit 1
fi
if grep -qE 'c1n1r1e1[[:space:]]' "$TEMP_DIR/collapse-down.out" ||
    grep -qE 'c1n1r1e1sw[[:space:]]' "$TEMP_DIR/collapse-down.out"; then
    printf 'collapsed core still listed enclosure hosts\n' >&2
    cat "$TEMP_DIR/collapse-down.out" >&2
    exit 1
fi

kill "$MONITOR_PID" 2>/dev/null || true
wait "$MONITOR_PID" 2>/dev/null || true
MONITOR_PID=''
printf 'fhm collapse hides unpingable cores passed\n'

cat >"$TEMP_DIR/bin/ping" <<'EOF'
#!/usr/bin/env bash
printf '64 bytes time=1.0 ms\n'
EOF
chmod +x "$TEMP_DIR/bin/ping"

{
    for enclosure in 1 2 3 4 5 6 7 8; do
        printf 'host c1n1r1e%s { fixed-address 192.0.2.%s; }\n' "$enclosure" "$enclosure"
    done
} >"$TEMP_DIR/fill.conf"

PATH="$TEMP_DIR/bin:$PATH" \
    FHM_TEST_ROWS=12 FHM_TEST_COLS=140 \
    "$ROOT_DIR/bin/fhm" -i 10 -g "$TEMP_DIR/fill.conf" >"$TEMP_DIR/fill.out" 2>&1 &
MONITOR_PID=$!

for _ in {1..50}; do
    if grep -qF 'c1-core-switch' "$TEMP_DIR/fill.out" && grep -qE 'c1n1r1e8[[:space:]]' "$TEMP_DIR/fill.out"; then
        break
    fi
    sleep 0.1
done

kill "$MONITOR_PID" 2>/dev/null || true
wait "$MONITOR_PID" 2>/dev/null || true
MONITOR_PID=''

if ! grep -qF 'c1-core-switch' "$TEMP_DIR/fill.out" || ! grep -qE 'c1n1r1e8[[:space:]]' "$TEMP_DIR/fill.out"; then
    cat "$TEMP_DIR/fill.out" >&2
    exit 1
fi

c1_line=$(grep -nF '[c1]' "$TEMP_DIR/fill.out" | head -n 1 | cut -d: -f1)
[[ -n $c1_line ]]
first_body_line=$(sed -n "$((c1_line + 1))p" "$TEMP_DIR/fill.out")
if [[ $first_body_line != *c1-core-switch* ]]; then
    printf 'expected core switch on the first body row: %s\n' "$first_body_line" >&2
    cat "$TEMP_DIR/fill.out" >&2
    exit 1
fi
if [[ $first_body_line != *c1n1r1e5* ]]; then
    printf 'column was not filled before adding another column: %s\n' "$first_body_line" >&2
    cat "$TEMP_DIR/fill.out" >&2
    exit 1
fi
if [[ $first_body_line == *c1n1r1e4* ]]; then
    printf 'columns were height-balanced instead of filled: %s\n' "$first_body_line" >&2
    cat "$TEMP_DIR/fill.out" >&2
    exit 1
fi
printf 'fhm fills columns before adding more passed\n'

if ! python3 -c 'import pty, select' >/dev/null 2>&1; then
    printf 'fhm hotkey refresh skipped (no pty)\n'
else
    mkdir -p "$TEMP_DIR/hotkey-bin"
    cat >"$TEMP_DIR/hotkey-bin/ping" <<'EOF'
#!/usr/bin/env bash
sleep 3
printf '64 bytes time=1.0 ms\n'
EOF
    chmod +x "$TEMP_DIR/hotkey-bin/ping"
    PATH="$TEMP_DIR/hotkey-bin:$TEMP_DIR/bin:$PATH" \
        TERM=xterm \
        FHM_TEST_ROWS=12 \
        FHM_TEST_COLS=140 \
        python3 - "$ROOT_DIR" "$TEMP_DIR/pages.conf" <<'PY'
import os
import pty
import select
import signal
import sys
import time

root, config = sys.argv[1], sys.argv[2]
pid, fd = pty.fork()
if pid == 0:
    os.execv(os.path.join(root, "bin", "fhm"), ["fhm", "-i", "30", "-t", "1", "-g", config])

sent_at = None
buf = b""
deadline = time.time() + 12
try:
    while time.time() < deadline:
        ready, _, _ = select.select([fd], [], [], 0.1)
        if not ready:
            continue
        try:
            chunk = os.read(fd, 8192)
        except OSError:
            break
        if not chunk:
            break
        buf += chunk
        if sent_at is None:
            if b"c1n1r1e1" in buf and b"c2n1r1e1" not in buf and b"Page:" in buf:
                os.write(fd, b"\x1b[C")
                sent_at = time.time()
                buf = b""
            continue
        if b"c2n1r1e1" in buf:
            elapsed = time.time() - sent_at
            if elapsed > 1.5:
                sys.stderr.write("hotkey page refresh waited %.2fs\n" % elapsed)
                sys.exit(1)
            sys.exit(0)
    sys.stderr.write("timed out waiting for hotkey refresh\n")
    sys.stderr.buffer.write(buf[-2000:])
    sys.stderr.write("\n")
    sys.exit(1)
finally:
    try:
        os.kill(pid, signal.SIGTERM)
    except OSError:
        pass
    os.waitpid(pid, 0)
PY
    printf 'fhm hotkey refresh passed\n'
fi

cp "$ROOT_DIR/bin/fhm" "$TEMP_DIR/fhm-notes"
note_build=$(sed -n 's/^BUILD=\([0-9][0-9]*\)$/\1/p' "$TEMP_DIR/fhm-notes" | head -n 1)
"$ROOT_DIR/lib/bash/stamp_fhm_revision.sh" "$TEMP_DIR/fhm-notes" "Added a test revision note" >/dev/null
"$ROOT_DIR/lib/bash/stamp_fhm_revision.sh" "$TEMP_DIR/fhm-notes" "Added a test revision note" >/dev/null
note_count=$(grep -cF "# ${note_build}	Added a test revision note" "$TEMP_DIR/fhm-notes")
[[ $note_count -eq 1 ]]
first_note=$(awk '/^# --- fhm revision notes ---$/ { found=1; next } /^# --- end fhm revision notes ---$/ { exit } found && /^# / { print; exit }' "$TEMP_DIR/fhm-notes")
[[ $first_note == "# ${note_build}	Added a test revision note" ]]
"$ROOT_DIR/lib/bash/stamp_fhm_revision.sh" "$TEMP_DIR/fhm-notes" "Replaced the test revision note" >/dev/null
if grep -qF "# ${note_build}	Added a test revision note" "$TEMP_DIR/fhm-notes"; then
    printf 'revision note for the current build was duplicated\n' >&2
    exit 1
fi
first_note=$(awk '/^# --- fhm revision notes ---$/ { found=1; next } /^# --- end fhm revision notes ---$/ { exit } found && /^# / { print; exit }' "$TEMP_DIR/fhm-notes")
[[ $first_note == "# ${note_build}	Replaced the test revision note" ]]
printf 'fhm revision note stamp passed\n'

notes_block=$(awk '/^# --- fhm revision notes ---$/ { found=1; next } /^# --- end fhm revision notes ---$/ { exit } found { print }' "$ROOT_DIR/bin/fhm")
if grep -qE 'fowg|Initial commit|EPC M10' <<<"$notes_block"; then
    printf 'revision notes include a non-fhm commit\n' >&2
    printf '%s\n' "$notes_block" >&2
    exit 1
fi
grep -qF 'Redraw fhm immediately when a hotkey is pressed.' <<<"$notes_block"
grep -qF 'Add core switches to fhm' <<<"$notes_block"
printf 'fhm revision notes are fhm-only passed\n'

printf -- '-BUILD=1\n+BUILD=2\n' >"$TEMP_DIR/build-only.diff"
if "$ROOT_DIR/lib/bash/stamp_fhm_revision.sh" --relevant \
    'Show JSON files processed by fowg' "$TEMP_DIR/build-only.diff" bin/fhm bin/fowg; then
    printf 'unrelated commit was treated as an fhm revision\n' >&2
    exit 1
fi
printf -- '-    old\n+    skip_ping=1\n' >"$TEMP_DIR/fhm-code.diff"
"$ROOT_DIR/lib/bash/stamp_fhm_revision.sh" --relevant \
    'Fix paging' "$TEMP_DIR/fhm-code.diff" bin/fhm
"$ROOT_DIR/lib/bash/stamp_fhm_revision.sh" --relevant \
    'Adjust the monitor tests' /dev/null tests/fhm.sh
if "$ROOT_DIR/lib/bash/stamp_fhm_revision.sh" --relevant \
    'Adjust the generator' /dev/null bin/fowg tests/fowg.sh; then
    printf 'fowg-only commit was treated as an fhm revision\n' >&2
    exit 1
fi
printf 'fhm revision relevance passed\n'

mkdir -p "$TEMP_DIR/lease-bin"
cat >"$TEMP_DIR/lease-bin/dhcp-lease-list" <<'EOF'
#!/usr/bin/env bash
cat <<'OUT'
MAC                IP              hostname       valid until         manufacturer
===============================================================================================
aa:bb:cc:dd:ee:01  10.1.1.9        early          2026-12-27 00:00:00 Test
aa:bb:cc:dd:ee:02  10.1.1.50       laptop         2026-12-27 00:00:00 Test
aa:bb:cc:dd:ee:03  10.1.1.2        duplicate      2026-12-27 00:00:00 Test
aa:bb:cc:dd:ee:04  10.102.4.8      meter          2026-12-27 00:00:00 Test
aa:bb:cc:dd:ee:05  10.103.1.5      onlycore       2026-12-27 00:00:00 Test
aa:bb:cc:dd:ee:06  10.9.9.40       stranger       2026-12-27 00:00:00 Test
MAC aa:bb:cc:dd:ee:07 IP 10.1.1.40 HOSTNAME parsed BEGIN 2026-12-27 00:00:00 END 2026-12-27 01:00:00 MANUFACTURER Test
OUT
EOF
chmod +x "$TEMP_DIR/lease-bin/dhcp-lease-list"
cat >"$TEMP_DIR/lease.conf" <<'EOF'
host c1n1r1e1 { hardware ethernet aa:bb:cc:dd:ee:ff; fixed-address 10.1.1.2; }
host c2n1r1e1 { fixed-address 10.2.2.2; }
host A_OCTE001 { fixed-address 10.8.8.1; }
EOF
PATH="$TEMP_DIR/lease-bin:$TEMP_DIR/bin:$PATH" "$ROOT_DIR/bin/fhm" \
    -i 30 -g "$TEMP_DIR/lease.conf" >"$TEMP_DIR/lease.out" 2>"$TEMP_DIR/lease.err" &
MONITOR_PID=$!
for _ in {1..50}; do
    if grep -qF 'laptop' "$TEMP_DIR/lease.out" && grep -qF 'onlycore' "$TEMP_DIR/lease.out"; then
        break
    fi
    sleep 0.1
done
kill "$MONITOR_PID" 2>/dev/null || true
wait "$MONITOR_PID" 2>/dev/null || true
MONITOR_PID=''
if ! grep -qF 'laptop' "$TEMP_DIR/lease.out" || ! grep -qF 'D dynamic' "$TEMP_DIR/lease.out"; then
    printf 'lease hosts were not shown\n' >&2
    cat "$TEMP_DIR/lease.out" "$TEMP_DIR/lease.err" >&2
    exit 1
fi
early_line=$(grep -nF 'early' "$TEMP_DIR/lease.out" | head -n 1 | cut -d: -f1)
parsed_line=$(grep -nF 'parsed' "$TEMP_DIR/lease.out" | head -n 1 | cut -d: -f1)
laptop_line=$(grep -nF 'laptop' "$TEMP_DIR/lease.out" | head -n 1 | cut -d: -f1)
c1_line=$(grep -nF '[c1]' "$TEMP_DIR/lease.out" | head -n 1 | cut -d: -f1)
pcs_line=$(grep -nF 'c1-core-pcs' "$TEMP_DIR/lease.out" | head -n 1 | cut -d: -f1)
c1_host_line=$(grep -nE 'c1n1r1e1[[:space:]]' "$TEMP_DIR/lease.out" | head -n 1 | cut -d: -f1)
c2_line=$(grep -nF '[c2]' "$TEMP_DIR/lease.out" | head -n 1 | cut -d: -f1)
meter_line=$(grep -nF 'meter' "$TEMP_DIR/lease.out" | head -n 1 | cut -d: -f1)
c3_line=$(grep -nF '[c3]' "$TEMP_DIR/lease.out" | head -n 1 | cut -d: -f1)
only_line=$(grep -nF 'onlycore' "$TEMP_DIR/lease.out" | head -n 1 | cut -d: -f1)
unclassified_line=$(grep -nF '[Unclassified]' "$TEMP_DIR/lease.out" | head -n 1 | cut -d: -f1)
stranger_line=$(grep -nF 'stranger' "$TEMP_DIR/lease.out" | head -n 1 | cut -d: -f1)
[[ -n $early_line && -n $parsed_line && -n $laptop_line && -n $c1_line && -n $pcs_line ]]
[[ -n $c1_host_line && -n $c2_line && -n $meter_line && -n $c3_line && -n $only_line ]]
[[ -n $unclassified_line && -n $stranger_line ]]
((c1_line < pcs_line && pcs_line < early_line && early_line < parsed_line && parsed_line < laptop_line))
((laptop_line < c1_host_line && c1_host_line < c2_line && c2_line < meter_line))
((meter_line < c3_line && c3_line < only_line && only_line < unclassified_line && unclassified_line < stranger_line))
if ! grep -qF 'dynamic 6  static up 7  static down 0' "$TEMP_DIR/lease.out"; then
    printf 'lease color key counts were wrong\n' >&2
    grep -F 'dynamic ' "$TEMP_DIR/lease.out" | head -n 1 >&2
    exit 1
fi
if grep -qF 'duplicate' "$TEMP_DIR/lease.out"; then
    printf 'lease duplicated a static IP\n' >&2
    exit 1
fi
c1_host_count=$(grep -cE 'c1n1r1e1[[:space:]]' "$TEMP_DIR/lease.out")
[[ $c1_host_count -eq 1 ]]
PATH="$TEMP_DIR/lease-bin:$TEMP_DIR/bin:$PATH" "$ROOT_DIR/bin/fhm" \
    -d -i 30 -g "$TEMP_DIR/lease.conf" >"$TEMP_DIR/lease-hidden.out" 2>"$TEMP_DIR/lease-hidden.err" &
MONITOR_PID=$!
for _ in {1..50}; do
    if grep -qF 'c1n1r1e1' "$TEMP_DIR/lease-hidden.out"; then
        break
    fi
    sleep 0.1
done
kill "$MONITOR_PID" 2>/dev/null || true
wait "$MONITOR_PID" 2>/dev/null || true
MONITOR_PID=''
if grep -qF 'laptop' "$TEMP_DIR/lease-hidden.out" || grep -qF 'onlycore' "$TEMP_DIR/lease-hidden.out" ||
    grep -qF '[c3]' "$TEMP_DIR/lease-hidden.out" || grep -qF 'stranger' "$TEMP_DIR/lease-hidden.out"; then
    printf 'hidden lease hosts were still shown\n' >&2
    cat "$TEMP_DIR/lease-hidden.out" >&2
    exit 1
fi
if ! grep -qF 'c1n1r1e1' "$TEMP_DIR/lease-hidden.out" || ! grep -qF 'c2n1r1e1' "$TEMP_DIR/lease-hidden.out"; then
    printf 'hiding lease hosts removed static hosts\n' >&2
    cat "$TEMP_DIR/lease-hidden.out" >&2
    exit 1
fi
printf 'fhm dhcp lease hosts passed\n'

if ! python3 -c 'import pty, select' >/dev/null 2>&1; then
    printf 'fhm dhcp lease key skipped (no pty)\n'
else
    PATH="$TEMP_DIR/lease-bin:$TEMP_DIR/bin:$PATH" \
        TERM=xterm \
        FHM_TEST_ROWS=40 \
        FHM_TEST_COLS=100 \
        python3 - "$ROOT_DIR" "$TEMP_DIR/lease.conf" <<'PY'
import os
import pty
import select
import signal
import sys
import time

root, config = sys.argv[1], sys.argv[2]
pid, fd = pty.fork()
if pid == 0:
    os.execv(os.path.join(root, "bin", "fhm"), ["fhm", "-i", "30", "-g", config])

sent_at = None
buf = b""
deadline = time.time() + 12
try:
    while time.time() < deadline:
        ready, _, _ = select.select([fd], [], [], 0.1)
        if not ready:
            continue
        try:
            chunk = os.read(fd, 8192)
        except OSError:
            break
        if not chunk:
            break
        buf += chunk
        if sent_at is None:
            if (
                b"laptop" in buf
                and b"\x1b[34mdynamic" in buf
                and b"\x1b[32mstatic up" in buf
                and b"\x1b[31mstatic down" in buf
                and b"c1n1r1e1" in buf
            ):
                os.write(fd, b"d")
                sent_at = time.time()
                buf = b""
            continue
        if b"c1n1r1e1" in buf and b"D dynamic" in buf and b"laptop" not in buf:
            elapsed = time.time() - sent_at
            if elapsed > 1.5:
                sys.stderr.write("lease hide waited %.2fs\n" % elapsed)
                sys.exit(1)
            sys.exit(0)
    sys.stderr.write("timed out waiting to hide lease hosts\n")
    sys.stderr.buffer.write(buf[-2000:])
    sys.stderr.write("\n")
    sys.exit(1)
finally:
    try:
        os.kill(pid, signal.SIGTERM)
    except OSError:
        pass
    os.waitpid(pid, 0)
PY
    printf 'fhm dhcp lease key passed\n'
fi

cat >"$TEMP_DIR/lease-source.txt" <<'EOF'
MAC                IP              hostname       valid until         manufacturer
===============================================================================================
aa:bb:cc:dd:ee:02  10.1.1.50       laptop         2026-12-27 00:00:00 Test
EOF
cat >"$TEMP_DIR/lease-bin/dhcp-lease-list" <<EOF
#!/usr/bin/env bash
cat "$TEMP_DIR/lease-source.txt"
EOF
chmod +x "$TEMP_DIR/lease-bin/dhcp-lease-list"
FHM_LEASE_REFRESH_SECONDS=0 PATH="$TEMP_DIR/lease-bin:$TEMP_DIR/bin:$PATH" "$ROOT_DIR/bin/fhm" \
    -i 1 -g "$TEMP_DIR/lease.conf" >"$TEMP_DIR/lease-refresh.out" 2>"$TEMP_DIR/lease-refresh.err" &
MONITOR_PID=$!
for _ in {1..50}; do
    if grep -qF 'laptop' "$TEMP_DIR/lease-refresh.out"; then
        break
    fi
    sleep 0.1
done
if ! grep -qF 'laptop' "$TEMP_DIR/lease-refresh.out"; then
    printf 'lease refresh did not show the initial host\n' >&2
    cat "$TEMP_DIR/lease-refresh.out" "$TEMP_DIR/lease-refresh.err" >&2
    exit 1
fi
cat >"$TEMP_DIR/lease-source.txt" <<'EOF'
MAC                IP              hostname       valid until         manufacturer
===============================================================================================
aa:bb:cc:dd:ee:08  10.1.1.60       freshhost      2026-12-27 00:00:00 Test
EOF
refreshed=0
for _ in {1..80}; do
    if grep -qF 'freshhost' "$TEMP_DIR/lease-refresh.out"; then
        refreshed=1
        break
    fi
    sleep 0.2
done
kill "$MONITOR_PID" 2>/dev/null || true
wait "$MONITOR_PID" 2>/dev/null || true
MONITOR_PID=''
if ((refreshed == 0)); then
    printf 'lease hosts were not refreshed\n' >&2
    cat "$TEMP_DIR/lease-refresh.out" "$TEMP_DIR/lease-refresh.err" >&2
    exit 1
fi
last_snapshot=$(awk '
    index($0, "Fluence Host Monitor") { buf = $0; next }
    { buf = buf ORS $0 }
    END { printf "%s", buf }
' "$TEMP_DIR/lease-refresh.out")
if ! grep -qF 'freshhost' <<<"$last_snapshot" || grep -qF 'laptop' <<<"$last_snapshot"; then
    printf 'refreshed lease list did not replace the previous hosts\n' >&2
    printf '%s\n' "$last_snapshot" >&2
    exit 1
fi
if ! grep -qF 'dynamic 1  static up 7  static down 0' <<<"$last_snapshot"; then
    printf 'refreshed lease counts were wrong\n' >&2
    printf '%s\n' "$last_snapshot" >&2
    exit 1
fi
pcs_line=$(grep -nF 'c1-core-pcs' <<<"$last_snapshot" | head -n 1 | cut -d: -f1)
fresh_line=$(grep -nF 'freshhost' <<<"$last_snapshot" | head -n 1 | cut -d: -f1)
c1_host_line=$(grep -nE 'c1n1r1e1[[:space:]]' <<<"$last_snapshot" | head -n 1 | cut -d: -f1)
[[ -n $pcs_line && -n $fresh_line && -n $c1_host_line ]]
((pcs_line < fresh_line && fresh_line < c1_host_line))
printf 'fhm dhcp lease refresh passed\n'

note_repo=$TEMP_DIR/note-repo
mkdir -p "$note_repo/bin" "$note_repo/lib/bash" "$note_repo/.githooks"
cat >"$note_repo/bin/fhm" <<'EOF'
#!/usr/bin/env bash
BUILD=0
# --- fhm revision notes ---
# --- end fhm revision notes ---
EOF
cp "$ROOT_DIR/lib/bash/stamp_fhm_build.sh" "$ROOT_DIR/lib/bash/stamp_fhm_revision.sh" \
    "$note_repo/lib/bash/"
cp "$ROOT_DIR/.githooks/pre-commit" "$ROOT_DIR/.githooks/commit-msg" \
    "$ROOT_DIR/.githooks/post-commit" "$note_repo/.githooks/"
chmod +x "$note_repo/.githooks/"*
git -C "$note_repo" init -q
git -C "$note_repo" config user.email 'fhm-test@example.com'
git -C "$note_repo" config user.name 'fhm test'
git -C "$note_repo" config core.hooksPath .githooks
git -C "$note_repo" add bin/fhm lib/bash .githooks
git -C "$note_repo" commit -q --no-verify -m "Initial fhm snapshot"
printf '\n# host grid\n' >>"$note_repo/bin/fhm"
git -C "$note_repo" add bin/fhm
git -C "$note_repo" commit -q -m "Show fhm test note."
if ! git -C "$note_repo" show HEAD:bin/fhm | grep -qF 'Show fhm test note.'; then
    printf 'revision note was not part of the commit\n' >&2
    git -C "$note_repo" show HEAD:bin/fhm >&2
    git -C "$note_repo" status --short >&2
    exit 1
fi
if ! git -C "$note_repo" diff --cached --quiet; then
    printf 'revision note was left staged after commit\n' >&2
    git -C "$note_repo" status --short >&2
    exit 1
fi
printf 'other\n' >"$note_repo/other.txt"
git -C "$note_repo" add other.txt
git -C "$note_repo" commit -q -m "Adjust the generator"
if git -C "$note_repo" show HEAD:bin/fhm | grep -qF 'Adjust the generator'; then
    printf 'unrelated commit recorded an fhm revision note\n' >&2
    exit 1
fi
printf 'fhm revision note lands in the commit passed\n'

if ! python3 -c 'import pty, select' >/dev/null 2>&1; then
    printf 'fhm revision notes key skipped (no pty)\n'
else
    PATH="$TEMP_DIR/bin:$PATH" \
        TERM=xterm \
        FHM_TEST_ROWS=24 \
        FHM_TEST_COLS=100 \
        python3 - "$ROOT_DIR" "$TEMP_DIR/dhcp.conf" <<'PY'
import os
import pty
import select
import signal
import sys
import time

root, config = sys.argv[1], sys.argv[2]
pid, fd = pty.fork()
if pid == 0:
    os.execv(os.path.join(root, "bin", "fhm"), ["fhm", "-i", "30", "-g", config])

sent_at = None
buf = b""
deadline = time.time() + 8
try:
    while time.time() < deadline:
        ready, _, _ = select.select([fd], [], [], 0.1)
        if not ready:
            continue
        try:
            chunk = os.read(fd, 8192)
        except OSError:
            break
        if not chunk:
            break
        buf += chunk
        if sent_at is None:
            if b"R notes" in buf and b"A_OCTE001" in buf:
                os.write(fd, b"r")
                sent_at = time.time()
                buf = b""
            continue
        if b"Revision notes" in buf and b"Redraw fhm immediately when a hotkey is pressed." in buf:
            elapsed = time.time() - sent_at
            if elapsed > 1.5:
                sys.stderr.write("revision notes waited %.2fs\n" % elapsed)
                sys.exit(1)
            sys.exit(0)
    sys.stderr.write("timed out waiting for revision notes\n")
    sys.stderr.buffer.write(buf[-2000:])
    sys.stderr.write("\n")
    sys.exit(1)
finally:
    try:
        os.kill(pid, signal.SIGTERM)
    except OSError:
        pass
    os.waitpid(pid, 0)
PY
    printf 'fhm revision notes key passed\n'
fi