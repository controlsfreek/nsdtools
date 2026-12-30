# nsdtools

Host monitor and OPC UA whitelist generator.

## fhm

`bin/fhm` continuously pings static hosts from ISC DHCP configs. It reads `/etc/dhcp/dhcpd.conf` plus files matching `/etc/dhcp/ansible*.conf`. Each `host` block needs a `fixed-address`. OCTE hosts appear first under `[OCTE]`. UPS hosts (names with a `ups` token) are listed inside that section, indented under the OCTE whose IPv4 address shares the same first three octets. UPS hosts that match no OCTE subnet stay at the end of `[OCTE]` (or under `[UPS]` if there is no OCTE). Other hosts are grouped by core (`c`), then node (`n`), with extra indent for rack (`r`) and enclosure (`e`). Names that do not match that pattern go under `[Unclassified]`.

Active hosts from `dhcp-lease-list` are added when that command is on `PATH`. The lease list is read again every 5 minutes; new and expired leases move into or out of the matching core without renumbering static hosts. A lease is placed in the core that already has a static host on the same IPv4 /24. If that /24 belongs to more than one core, `10.(100+N).x.x` addresses go to core N (the same scheme as the core PCS), except `10.198.x.x`. Anything else goes under `[Unclassified]`. Lease hosts are sorted by IP and listed under the core header, after the core switch and core PCS. On a TTY their names and addresses are blue. Press `D` to hide or show them. `-d` starts with them hidden. A lease whose IP is already a static host is not added again.

Each core also shows a core switch (`cN-core-switch`) and a core PCS (`cN-core-pcs`) directly under its core header. The core switch address uses the first three octets of the first local IPv4 address in `10.204.x.x` or `10.198.x.x`, with fourth octet `133 + N` (core 1 is `.134`, core 2 is `.135`). If no such local address exists, core switches are omitted. The core PCS address is always `10.(100+N).8.151` (core 1 is `10.101.8.151`, core 2 is `10.102.8.151`). `-c` (toggle with `C`) hides node and enclosure hosts under any core whose core switch is not pingable; the core header, core-switch, and core-pcs rows stay visible.

Within a node section, enclosure switches (host names containing `sw`) appear immediately above the matching enclosure controller (`c…n…r…e…`). The controller is indented one extra space.

On a TTY it uses the alternate screen, colors static UP hosts green and static DOWN hosts red, and colors DHCP lease hosts blue. The banner ends with that color key: `dynamic N`, `static up N`, and `static down N`. It paginates when the list is taller than the terminal. Page 2 and later start at the top of a core (`[cN]`), not in the middle of one. The first grid line of each page is only the section header (`[OCTE]`, `[cN]`, or `[Unclassified]`); host names and addresses stay on later rows, including when the layout uses multiple columns. Extra columns are added only after the current columns are filled to the available height. The top banner shows `Fluence Host Monitor`, the build number, the timestamp, and the percentage of hosts that are UP (`UP 87% (174/200)`), then the color key. `BUILD` in `bin/fhm` is written from the git commit count plus one when `tests/fhm.sh` runs and by the pre-commit hook (enable with `git config core.hooksPath .githooks`). The commit-msg hook prepends that commit's subject to the revision notes embedded in `bin/fhm` only when the commit changes fhm, and the post-commit hook includes that note in the same commit. A build-number bump from an unrelated commit is not a note. Press `R` to show those notes (press `R` again to return to the monitor). Left/Right arrows, `M`, `C`, and `R` redraw immediately and do not wait for the refresh interval. Left/Right arrows change pages. Press `M` to show each host's DHCP `hardware ethernet` MAC next to the IP (press again to hide). `-m` starts with MACs visible. Press `D` to hide or show dynamic hosts (press again to toggle). Press `C` to collapse cores whose core switch is down (press again to expand). `-c` starts with that collapse on. Press `Q` or Ctrl-C to stop. Off a TTY it prints a snapshot each interval. If neither `dhcpd.conf` nor the config glob matches any file, it prints an error to stderr and exits 1 without starting the monitor loop.

```bash
./bin/fhm
./bin/fhm -i 5 -t 1
./bin/fhm -g '/etc/dhcp/ansible*.conf'
./bin/fhm -m
./bin/fhm -c
./bin/fhm -d
```

Needs `ping` and `awk`. `dhcp-lease-list` is optional.

## fowg (Fluence OPC Generator)

`bin/fowg` is a self-contained bash script that builds a Site OPC UA whitelist from Fluence DeviceTemplate catalog JSON. Default output is `$HOME/OPCUAwhitelist.json`. When run with sudo (root), it writes to `/opt/fluence/docker-compose/device_catalog/catalog/v0.1.0/SiteOPCUAConfigurations/OPCUAwhitelist-DD-MMM-YY.json` (for example `OPCUAwhitelist-11-Dec-26.json`). The script prints the output path when it finishes. `--out` overrides the default.

It scans `/opt/fluence/docker-compose/configuration_generator/generated_new/flnc*/downloads/device_catalog`. For each `.json` file whose `SchemaIdentifier` / `schemaIdentifier` is `DeviceTemplate` or `ControlsTemplate`, the template name is the filename without `.json`, trailing version (`1.0.0` / `1_0_0`), and protocol (`Modbus`, `ModbusTCP`, `MQTT`, …). DeviceTemplates contribute `CanonicalResourceName` from `DeviceResources`; ControlsTemplates contribute `CanonicalResourceName` from `ControlsResources`. The output is a `SiteOPCUAConfigurations` document with a flat `OPCUAWhitelist` of `{templateName, canonicalResourceName}` pairs, matching `sample-siteOPCUAConfiguration` under `/opt/fluence/docker-compose/device_catalog/catalog/v0.1.0/SiteOPCUAConfigurations/` when that sample is present (math-operation sections from the sample are kept).

- **Local (on the OCTE):** `./bin/fowg`
- **Read-only SSH:** `--host` prompts on a TTY for username (if omitted) and password. The password is not stored, not logged, and cannot be passed as a flag.
- **Offline:** `--from-dir` skips SSH (used by tests).

```bash
./bin/fowg
./bin/fowg --host 10.204.31.4 --user tlivingston.admin
./bin/fowg --from-dir tests/fixtures/fowg/catalog \
  --sample tests/fixtures/fowg/sample --out /tmp/OPCUAwhitelist.json
```

Requires `bash`, `awk`, `grep`, and `sed` (no Python). SSH mode also needs `ssh`, `sshpass`, and `tar`. Type the password in your own terminal; do not put it in chat, argv, or files.

```bash
bash tests/fowg.sh
```
