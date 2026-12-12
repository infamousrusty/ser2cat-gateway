# Offline validation record

12 December 2026, updated for v2.1.1. What was checked before anything
reaches the Wyse, how, and what can only be checked on the device. Re-run
`tests/run.sh` after any change (`tools/validate-offline.sh` for the quick
check). The v2.1.0 and v2.1.1 checks are in their own sections below.

Everything up to v2.1.0 was checked in the private development repository.
The commit IDs, pull requests, tags and workflow runs named in those parts
are that repository's and are not in this one. The addresses quoted are the
documentation examples that replaced the site's own (D-I31).

## How

- **Package facts:** the `resolute`, `resolute-updates` and `resolute-security`
  package indexes (main, universe) and file indexes from archive.ubuntu.com.
- **A real Ubuntu 26.04 root:** built with `debootstrap` from archive.ubuntu.com,
  with ser2net, readsb, rtl-sdr, chrony, nftables, usbguard,
  prometheus-node-exporter, nut-client, systemd-zram-generator, openssh-server
  and netplan.io installed. Every config file was rendered with
  `tools/sample-values.env` and checked with the 26.04 binaries in that root.
- **OTBR source:** `ot-br-posix` at the pinned commit, read directly.

## Results

| Item | Check | Result |
|---|---|---|
| `nftables.conf` | 26.04 `nft -c -f`, rendered and unrendered; load, reload, delete in a scratch network namespace | Passes rendered; fails while a placeholder is left; reload is idempotent; delete leaves no table |
| `ser2net.yaml` | 26.04 `ser2net` 4.6.5 started on loopback | Both ports listen on the given address; an unlisted client is refused ("Accessed denied"); unfilled `remaddr` placeholders stop it starting. The first draft's `uucplock=false` option was rejected; the fixed form `serialdev(uucplock=false),…` is accepted |
| Units and drop-ins | 26.04 `systemd-analyze verify` (systemd 259) of ser2net, readsb, otbr-agent, nftables, rtl-tcp, wyse-health service and timer, prometheus-node-exporter, nut-monitor and chrony, with every drop-in in place | No errors |
| `sshd` drop-in | 26.04 `sshd -t` and `sshd -T` (OpenSSH 10.2) | Passes; effective values as intended |
| `ssh.socket` | 26.04 `sshd-socket-generator` with a `ListenAddress` drop-in | Writes `ListenStream=<addr>:22`; the packaged socket keeps `FreeBind=yes` |
| `chrony.conf` | 26.04 `chronyd -p` (chrony 4.8) | Parses; only the `ups-01` source |
| `60-wyse.yaml` | 26.04 `netplan get`; strings in `libnetplan` | Parses; netplan writes `IPv6AcceptRA=yes` for `accept-ra: true` |
| udev rules | 26.04 `udevadm verify` | 1 success, 0 failures |
| zram | 26.04 `zram-generator` run against the config | Generates `dev-zram0.swap`, priority 100 |
| apt settings | 26.04 `apt-config dump` | Values as intended |
| `/etc/default/readsb` | 26.04 `readsb` 3.16 started with the rendered options | All options accepted; autogain on; "location accuracy: rounded to 2 decimals" |
| `readsb` stats | 26.04 `readsb` run without a dongle | `stats.json` has `last1min.messages` and `aircraft_with_pos`; it also writes `stats.prom` |
| Health collector | Run in the 26.04 root; output read by 26.04 node exporter's textfile collector | `node_textfile_scrape_error 0` (after fixing a HELP line with backslashes, which the parser rejected) |
| `otbr-agent` package | v2.0.0: `otbr/build-in-container.sh` run twice in a 26.04 root from the live archive | Builds; identical SHA-256 both times (`67d95e57…`); installs; `--version` prints `v2026.12.0`; the rendered options are accepted (the run then stopped only because the build machine's kernel had no IPv6) |
| `otbr-agent` package, pinned (v2.0.1) | The v2.0.1 script run twice, in two separate fresh 26.04 roots bootstrapped from snapshot `20261212T000000Z`, with tools installed through `APT::Snapshot` using the official image's own apt sources | Same SHA-256 both times, equal to v2.0.0's (`67d95e57…6047`). Toolchain in `otbr/SHA256SUMS`. The package installs with the 26.04 packages. Not run: the podman/docker path with the pinned image (no container runtime on the build machine) |
| OTBR source pins | `git ls-remote` and a clone of tag `v2026.12.0` | The tag is `5b0d7319…`. The OpenThread, cJSON, cpp-httplib and mbedTLS commits recorded in the tree match `PINNED` |
| `ubuntu:26.04` image | Registry manifest and config, blob digests checked | The linux/amd64 manifest is `sha256:59ece4bf…`, created 23 November 2026. It has no `ca-certificates`, so the build script installs that first, then switches to the HTTPS-only snapshot service |
| OTBR runtime paths (D-I14) | The pinned source | Control socket and lock at `/run/openthread-wpan0.sock` and `.lock`, fixed in OpenThread's `openthread-posix-daemon-config.h` and ot-br-posix's `cli_daemon.cpp`. Settings at `/var/lib/thread` |
| REST dataset load (D-I16) | The pinned source (`rest_web_server.cpp`) | `PUT /node/dataset/active` takes the hex TLVs with `Content-Type: text/plain`, only while the role is `disabled` (else 409), and answers 200 or 201 |
| `otbr-agent` hardening drop-in (v2.0.1) | 26.04 `systemd-analyze verify` with the built package installed; debug output read; a misspelt key injected as a control | No errors; `ReadWritePaths=/run` and the `ReadOnlyPaths` list load as written; the injected key is reported |
| Scripts | shellcheck 0.11.0 (26.04) and 0.9.0 (24.04) | No findings (v2.0.1 fixes an SC2015 note that 0.9.0 reports) |
| Secrets on `sudo` lines (D-I16) | `tools/validate-offline.sh` against v2.0.0's and v2.0.1's runbook | Flags v2.0.0's two lines (NUT password, Thread dataset); passes v2.0.1 |
| YAML | yamllint 1.38 with `tools/yamllint.yaml` | No findings |
| Service sandboxing (docs) | 26.04 `systemd-analyze security --offline=yes` on each unit, with and without the repository's drop-ins | ser2net 9.4 → 1.9, readsb 9.0 → 2.1, otbr-agent 9.4 → 4.0, rtl-tcp 3.1; node exporter 9.0 and nut-monitor 9.6 unchanged (`docs/components.md`, C1, C2) |
| Package defaults (docs) | The shipped files, units and sysctl drop-ins in the 26.04 root, and the pinned OTBR source (`script/_otbr`, `examples/platforms/ubuntu/default`, `etc/cmake/options.cmake`) | Recorded in `docs/components.md` |
| `tools/validate-offline.sh` | v2.0.1, run inside the 26.04 root with every tool installed, and on Ubuntu 24.04 | 26.04: every check passes, none skipped except the drop-in note. 24.04: passes, but chronyd 4.5 cannot parse `leapseclist` and is now reported as a skip. v2.0.0's "all pass on 24.04" can only have held with chronyd absent |

## v2.1.0: under systemd, in containers, and in CI

How: Docker on a build machine, with the pinned `ubuntu:26.04` image. The
tools image (`tools/ci/Dockerfile`) ran every suite of `tests/run.sh` with no
network. The integration test ran the gateway's services under systemd 259 as
PID 1 in a privileged container, next to a simulated `ups-01`. GitHub Actions
then repeated all of it on its own runners (last table of this section).

Two limits of the build machine, both lifted on GitHub. It could not reach
`snapshot.ubuntu.com` from a container build, so its tools and test images
took their packages from the current archive, not the pinned snapshot (the
OTBR builds did use the snapshot). And three checks were skipped there and
first ran on GitHub: its kernel gave containers no memory controller and no
loop devices, and it could not download the vulnerability database.

| Item | Check | Result |
|---|---|---|
| `otbr-agent` package, container path | `otbr/README.md`'s documented command, Docker, pinned image and snapshot, run twice; the second time with v2.1.0's script, which reads the bundled libraries' release numbers from their headers | Same SHA-256 both times, equal to `otbr/SHA256SUMS` (`67d95e57…6047`). This closes v2.0.1's "not run: the podman/docker path". Headers: mbedTLS 3.6.8, cJSON 1.7.13, cpp-httplib 0.19.0 |
| Drop rules (D-I21) | Integration test: 60 UDP packets from a disallowed address, then the counter and the kernel log | v2.0.1's order (`log` before `limit`): 60 log lines, counter 5. v2.1.0's order: counter +60, at most 10 log lines |
| Firewall, every port (T3) | Integration test: TCP connects to all seven ports from five source addresses (HAOS with its MAC, `apps-01`, `mon-01`, MGMT, a stranger) | Each source reaches only its own ports; everything else gets no answer |
| `nut-monitor` sandbox (D-I22) | Integration test: unit properties, exposure, then `upsmon -c fsd` on the simulated `ups-01` | Exposure 9.6 → 2.7; three capabilities; the network-facing child runs as `nut`; the forced shutdown powers the container off within 90 s |
| Node exporter sandbox (D-I24) | Integration test: exposure, scrape, textfile collector | Exposure 9.0 → 2.0; no capabilities; `mon-01`'s address scrapes it; the collector's metrics are served |
| Every unit and drop-in | Integration test: `systemd-analyze verify` warnings for ser2net, readsb, rtl-tcp, node exporter, nut-monitor, otbr-agent (with the built package), the health service and timer | systemd ignores no setting in any of the repository's unit files |
| Exposure limits | Integration test against `tests/integration/exposure-limits.txt`, and the runbook's own T11 overview command | ser2net 1.9, readsb 2.1, node exporter 2.0, nut-monitor 2.7, otbr-agent 4.0, rtl-tcp 3.1: all under their limits |
| SSH policy | Integration test: `sshd -T` in the gateway container | Listens on `GW_IP` only; keys only; no root; no forwarding; only the repository's drop-in |
| Runbook commands | Integration test: `gateway-setup.sh` installs every file with the runbook's commands, with `fill` and `noph` read from `docs/runbook.md` | Every step's check passes. Differences from the device are marked `TEST-ONLY` in the script |
| `fill` helper (D-I23) | Unit tests on the helper as written in the runbook | An empty or unset value is refused and the file is left unchanged; `&`, `\|` and `\` in a value survive; comments keep their placeholders |
| Validator (D-I27) | Unit tests: one deliberate fault per check, in a copy of the repository | Every check fails when it should. Two faults were first missed and are fixed: a systemd setting that systemd ignores, and the same check passing wherever the units' programs are not installed (the script trusted an exit status) |
| Health collector | Unit tests against a fake root, and the integration test under systemd | Every metric and each failure mode; the node exporter parses the output |
| Unit tests | bats, in the tools image with no network | 121 tests pass |
| Line coverage (kcov) | Lines of each script run by the unit tests | Collector 96.8 %, validator 91.8 %, ISO build 94.3 %, SBOM script 100 %, tool installer 97.4 %, release tool 92.3 %; 94.8 % of 496 lines in all |
| Seed ISO answers file | `iso/check-user-data.py`, and the installer's JSON schema from Subiquity tag `26.04.1` | 51 rules pass; valid against the schema |
| Seed ISO build | Two builds of one commit, compared; label and contents read back with `xorriso` and `blkid` | Byte-for-byte identical; label `CIDATA`; `user-data`, `meta-data`, the kit and its checksums present; an untracked file does not reach the ISO |
| Seed ISO late commands | `tests/iso/late-commands.sh`: both commands run with `/bin/sh` against a mock `/target` | Fallback present, missing and different; kit copied; changed kit and missing seed both refused; neither command can fail the install |
| Installer behaviour the seed relies on | Subiquity's source at tag `26.04.1` (commit `f759e0a…`) | With `interactive-sections` set, the install is interactive and shows "Confirm destructive action" before writing; a `match` that finds no disk is an error; `shutdown` is not honoured in an interactive install |
| Ubuntu ISO pin | `iso/PINNED` against `https://releases.ubuntu.com/26.04/SHA256SUMS` | `ubuntu-26.04.1-live-server-amd64.iso` matches |
| SBOM | `tools/sbom/otbr-sbom.sh`, twice; CycloneDX 1.6 JSON schema (once, by hand); `syft convert` | Identical output; valid; converts to SPDX. Six components |
| Bundled libraries' known flaws (D-I30) | The 23 findings of the first scan, each read in its official CVE record (`CVEProject/cvelistV5`) and against the pinned sources of ot-br-posix, cpp-httplib and cJSON; the installed binary checked for the names and libraries involved | 17 High or Critical: 13 cannot be reached in this build, 4 can (memory exhaustion through the REST port). Evidence per finding in `tools/sbom/grype.yaml`. This is a reading of the source: no attack was attempted |
| Restart after SIGKILL (D-I30) | systemd 259 in a container: one unit with upstream's `RestartPreventExitStatus=SIGKILL`, one with the list cleared, each sent SIGKILL; then the list cleared by a drop-in and `daemon-reload` on a running unit | Upstream's setting: stays `failed`, 0 restarts. Cleared: restarted. The reload applies to the running unit, same process, no restart needed |
| Triage record (D-I30) | Unit tests on `tools/sbom/check-triage.py` | An entry without a reason, with a pattern, or accepted for more than six months is refused; a lapsed acceptance warns on a push and fails with the gate on |
| Workflows | actionlint 1.7.12; zizmor 1.33.1, offline audits | No findings (three `self-repository` notes answered in the files: D-I28) |
| Secrets | gitleaks 8.30.1 on the working tree and on every commit | None |
| Tag tooling | Unit tests with a stand-in for `gh`; a dry run against the real repository (read only) | A tag is created only when absent, never moved, and not off `main`. Neither `v2.0.0` nor `v2.0.1` exists on GitHub yet; both commits are on `main` |

**On GitHub Actions** (`ci.yml`, `ubuntu-24.04` runners; the last run named is
of commit `fbcb37b`). Every job ran with `WYSE_REQUIRE_ALL=1`, so a skipped
check would have failed it.

| Item | Result on GitHub |
|---|---|
| OTBR package, built from the pinned sources on a GitHub runner | SHA-256 `67d95e57…6047`, equal to `otbr/SHA256SUMS`. A third machine, the same bytes. Later runs reuse that package from the cache and compare it again |
| Tools and test images from the pinned snapshot `20261212T000000Z` | Both build. Validator, lint and 121 unit tests pass; coverage as in the table above |
| Seed ISO | Two builds identical. For commit `2a191d3` the SHA-256 on GitHub equals the build machine's (`6d37992c…08ba`): the ISO is reproducible across machines |
| Seed ISO late commands with a real loop mount | Pass (skipped on the build machine) |
| Vulnerability scan, first run (commit `2a191d3`) | 23 findings, 17 High or Critical, none answered yet |
| Vulnerability scan with D-I30's record | 0 High or Critical open; 17 answered (13 not affected, 4 accepted until 12 March 2027) |
| Out-of-memory restart (D-I30) | A stand-in unit at a 32 MB limit is killed by the kernel in both cases. With upstream's setting it stays down; with `otbr-agent`'s settings from this repository systemd starts it again |
| Weekly scan (`security-scan.yml`), started once by hand on commit `8449332`, with the gate that fails on an unanswered finding | Passes. 0 High or Critical open; no secret in the tree or the history; no workflow finding. Its full rebuild of the OTBR package, without the cache, gives `67d95e57…6047` again. Every pin is its upstream's newest release |
| Integration test | 99 checks pass, none skipped, with the pinned snapshot's packages. Exposure: ser2net 1.9, readsb 2.1, node exporter 2.0, nut-monitor 2.7, otbr-agent 4.0, rtl-tcp 3.1 |

Two test faults were found by these runs and fixed. The first out-of-memory
test used `tail /dev/zero`, which on 26.04 never grows, so nothing was
killed; the test now proves the kill before it judges the restart. And the
test image's console login unit failed on a runner; a container has no
console, so the image masks it.

**After the merge** (12 December 2026, started by the owner on `main`).
`tag-history.yml` created `v2.0.0` and `v2.0.1`, and was then removed from
the repository. `release.yml` ran for 2.1.0 and all four of its jobs passed,
the full package rebuild and the vulnerability gate included. Read back
through the GitHub API: `v2.0.0` points at `b9a240a`, `v2.0.1` at `4d29a09`
and `v2.1.0` at `6b9a3fc`, the merge commit on `main`. The release holds
eight files: the seed ISO, the package and its build record, three SBOM
files, the scan result and `SHA256SUMS`.

## v2.1.1: the public copy

Checked on 12 December 2026 on the build machine, after the replacements of
D-I31 and the package change of D-I32. Its limits are the ones named in the
v2.1.0 section.

| Item | How | Result |
|---|---|---|
| Nothing is left of the old address plan, the private documents' names or the host's identifiers | A search of every file for each replaced string | None found |
| No secret, and nothing that names a person | gitleaks on the tree; a search for e-mail addresses, keys and tokens | None. The only name is the owner's GitHub handle, in `LICENSE` and `.github/CODEOWNERS` |
| Every suite passes with the example addresses | `tests/run.sh validate lint unit iso sbom`, then `tests/run.sh integration`, both with the `+wyse2` package | All pass. 121 unit tests; coverage as in the v2.1.0 table. Integration: 95 checks pass, none fail. Skipped on the build machine, as for v2.1.0: the vulnerability scan (no database), the kernel mount of the seed ISO, the IPv6 sysctl keys and the out-of-memory restart |
| `otbr-agent` `+wyse2` is reproducible | Two runs of the documented build, each in a fresh container of the pinned image, with the pinned snapshot | SHA-256 `6c6003cc…79a6` both times |
| `+wyse2` changes nothing that runs | `cmp` of each installed file against `+wyse1` | `otbr-agent`, `ot-ctl` and the unit are identical. The one new file is `/usr/share/doc/otbr-agent/copyright`: the list of parts, then seven licence and notice texts |
| The build's two licence checks | The build log and the script | Both passed: tcplp is compiled (`libtcplp-ftd.a`) and none of its symbols is in either program. Only the passing case ran; neither check has been seen to stop a build |

**On GitHub Actions, in this repository** (`ci.yml`, the run of the first
commit, `12e3a16`). Every job ran with `WYSE_REQUIRE_ALL=1`, so a skipped
check would have failed it. All four jobs passed.

| Item | Result on GitHub |
|---|---|
| `otbr-agent` `+wyse2` | Built from the pinned sources on a GitHub runner, just before publication: SHA-256 `6c6003cc…79a6`, equal to `otbr/SHA256SUMS`. A second machine, the same bytes. The run named here took that package from the cache and compared it again; the run that built it is no longer in the Actions history. A release and the weekly scan build it in full |
| Validator, lint and unit tests, with the tools image from the pinned snapshot | Pass. 121 unit tests; coverage 94.76 % of 496 lines; gitleaks, actionlint and zizmor report nothing |
| Seed ISO | Two builds identical. SHA-256 `985f8de8…ce0c`, equal to the build machine's for the same commit. The late commands pass with a real loop mount |
| Vulnerability scan | 0 High or Critical open; 17 answered (13 not affected, 4 accepted until 12 March 2027) |
| Integration test | 99 checks pass, none skipped, the out-of-memory restart among them. Exposure as for v2.1.0 |

## Open items, checked against Ubuntu 26.04

| # | Item | Finding |
|---|---|---|
| O1 | EFI fallback path | 26.04's `grub-install` writes the signed shim to `\EFI\BOOT\BOOTX64.EFI` by default; only `--no-extra-removable` stops it, and `grub-multi-install` (used by the GRUB and shim package scripts) does not pass it. Debconf `grub2/no_efi_extra_removable` defaults to false. Not yet seen on a 3040: the runbook checks it in the installer shell, and the health collector exports `wyse_efi_fallback_current` |
| O2 | OTBR in 26.04 | **No package** (only unrelated `libopenthreads` and a Python client library). The off-device .deb build is **tested** (see above); running it on the Wyse is not |
| O3 | readsb 3.16 | `--net-json-port` exists. `/etc/default/readsb` uses `RECEIVER_OPTIONS`, `DECODER_OPTIONS`, `NET_OPTIONS`, `JSON_OPTIONS`; the unit adds `--write-json /run/readsb` and runs as user `readsb` |
| O4 | Time daemon | `chrony` (the minimal metapackages depend on `chrony \| time-daemon`). Default sources: `/etc/chrony/sources.d/ubuntu-ntp-pools.sources` (NTS pools), `/run/chrony-dhcp` (DHCP), and `/etc/chrony/conf.d/ubuntu-nts.conf`. The repository's `chrony.conf` drops all three directives |
| O5 | Livepatch and Secure Boot | Ubuntu's Livepatch FAQ: kernels from April 2021 onwards include the Livepatch key, so no MOK import is expected on 26.04's 7.0 kernel. Confirmed only on the device (T12) |
| O6 | zram | `systemd-zram-generator` 1.2.1 (universe). Its packaged default already creates zram0 at min(50% of RAM, 4 GiB); the repository's file makes it explicit |
| O7 | W8 | **Decided by the owner**: the Wyse is behind the UPS. The third NUT user and `ups-01`'s firewall rule are runbook step 0.3 |
| O8 | ESP32-C6 RCP on USB; Omada RA guard and MLD snooping | Device-only. Migration M2 step 4 and test T5 |

## Also found and settled

- 26.04 kernels have no `linux-modules-extra`: the USB-serial drivers
  (`cp210x`, `ch341`, `ftdi_sio`, `cdc_acm`) and the DVB drivers are all in
  `linux-modules`. TUN is built in.
- `cloud-init` is an empty package on 26.04; the software is in
  `cloud-init-base`, so the runbook purges both. Its purge script leaves
  `/etc/netplan/` alone.
- `ubuntu-server-minimal` depends on `cloud-init`, `multipath-tools`,
  `open-iscsi` and `snapd`. Purging the first three removes the metapackage,
  so the runbook marks the needed packages manual first.
- `motd-news-config` belongs to `ubuntu-server`, not the minimal metapackage:
  it may be absent, and the runbook checks before changing it.
- systemd-resolved on 26.04 already ships `MulticastDNS=no`, so it does not
  compete with OTBR's built-in mDNS on UDP 5353.
- The packaged `nftables.service` stops with `nft flush ruleset`; the drop-in
  replaces that with `nft delete table inet gw`.

## Not validated offline (device only)

- Anything with the hardware: BIOS, Secure Boot, the EFI path on a 3040,
  USB power and resets (T1), the four radios themselves.
- systemd sandboxing under real load: ser2net with the radios' ttys, readsb with
  the SDR, the `otbr-agent` hardening drop-in (applied last for that reason).
  The v2.0.1 `/run` fix comes from the source and `systemd.exec(5)`. The agent
  has not been started under the sandbox. v2.1.0's containers show that the
  sandboxed services start, listen and (for `nut-monitor`) shut the system
  down; they have no radios and no real UPS.
- **The seed ISO in a real installation.** It has not been booted with the
  installer, on a Wyse or in a virtual machine. What it should do was read in
  the installer's source; the first install with it is the test (runbook
  step 2, "With the seed").
- GitHub settings (branch and tag rules, secret scanning, the Codecov token):
  the owner's to set (`SECURITY.md`).
- `security-scan.yml` has not run in this repository. Its weekly schedule
  has not fired yet, and nobody has started it by hand here. In the private
  repository it passed when started by hand (v2.1.0 section).
- The files of the v2.1.0 release (private repository) were not downloaded
  and compared with its `SHA256SUMS` here. `sha256sum -c SHA256SUMS` on a
  workstation does that.
- **No release has been made from this repository yet.** `release.yml` has
  not run here, so v2.1.1 has no tag and no release files until the owner
  starts it.
- **`otbr-agent` itself running out of memory.** The restart was shown with a
  stand-in unit that has the agent's restart settings, not with the agent,
  which cannot run without its radio. None of the four accepted flaws was
  exercised against a running agent.
- Loading the Thread dataset over REST from standard input (runbook 15.2):
  checked in the source, not run against a live agent.
- OTBR on a real IPv6 LAN with HAOS: RA and RIO handling, the nftables forward
  rules and the learnt `haos6` set (T5, T6), Omada RA guard and MLD snooping.
- Livepatch status JSON field names (`Status[0].Supported`,
  `Status[0].Livepatch.State`): taken from Canonical's bug tracker and docs; the
  collector reports `unknown` if they differ. Check in T12.
- NUT with `ups-01`, and whether the UPS power-cycles its output so the Wyse
  starts again (T14).
- USBGuard policy generation and blocking (section 16).
