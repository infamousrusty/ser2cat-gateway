# Changelog

All notable changes to this repository. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Versions follow
[Semantic Versioning](https://semver.org/): a patch release fixes the
repository without changing the agreed architecture.

## [Unreleased]

## [2.1.1] - 2026-12-12

The first public version. It is one commit in a new repository; versions
2.0.0 to 2.1.0 were made in a private one, which keeps their history, tags
and release files. A patch release: nothing installed on the gateway
changes, and the agreed architecture is unchanged. Decisions D-I31 and D-I32
in `docs/decisions.md`.

**If you already followed the runbook with v2.1.0:** there is nothing to
repeat. The programs in `otbr-agent_2026.12.0+wyse2_amd64.deb` are the same
bytes as in `+wyse1`, so an installed `+wyse1` can stay.

### Added

- `LICENSE`: the repository is under the MIT licence.
- **Licence texts in the `otbr-agent` package** (D-I32). The package is
  ot-br-posix, OpenThread, Mbed TLS, cJSON and cpp-httplib, and each of
  their licences asks that its text goes with a binary copy. The build now
  writes them to `/usr/share/doc/otbr-agent/copyright`, from the pinned
  sources. It stops if it compiled a bundled part that has no notice, or if
  either program holds any of OpenThread's TCP library, which is compiled
  but not linked. The package version is `2026.12.0+wyse2`, with a new
  SHA-256 in `otbr/SHA256SUMS`.

### Changed

- **Addresses are documentation examples** (D-I31). Every address in the
  documents, the sample values and the test fixtures now comes from the
  RFC 5737 ranges: `192.0.2.0/24` for the HA/IoT VLAN, `203.0.113.0/24` for
  MGMT, `198.51.100.20` and `.40` for `apps-01` and `mon-01`. Nothing depends
  on the numbers: the runbook fills in the site's own.
- The site's other documents are cited as "not published", without names or
  paths. The Proxmox host is named by role, and `docs/migration.md` has
  `HAOS_VMID` and `ADSB_CTID` where the two guest IDs were. `ARCHITECTURE.md`
  and `docs/design-v1.1.md` say at the top that this, and nothing else, was
  changed in the agreed text.
- `SECURITY.md` is written for a public repository: problems are reported
  through GitHub's private vulnerability reporting, and the settings list
  names what a public repository needs.
- The repository's default branch is `main`. The weekly scan starts from it.

### Removed

- `.github/workflows/tag-history.yml`. It was a one-off: it created the tags
  `v2.0.0` and `v2.0.1` in the private repository on 12 December 2026.
  `release.yml` tags every later version. No workflow but `release.yml` can
  write to the repository.

## [2.1.0] - 2026-12-12

A second review, this time with the repository's files running under real
systemd in containers. Nothing had been applied to the Wyse. Decisions D-I21
to D-I30 in `docs/decisions.md`. A minor release: it adds files to install
(two sandbox drop-ins) and an optional install path (the seed ISO); the
agreed architecture is unchanged.

**If you already followed the runbook with v2.0.1:** repeat step 9 (new
`nftables.conf`), step 11's two new lines (the `nut-monitor` drop-in) and
step 12 (the node exporter drop-in and the new collector), and reload the
`fill` helper from step 3.4. If `otbr-agent` is installed, repeat step 15.1's
`install` line for `10-wyse.conf` and its `daemon-reload`: the change applies
to the running agent, with no restart.

### Security

- **`otbr-agent` now comes back after an out-of-memory kill.** Upstream's
  unit never restarts the agent after SIGKILL, and the kernel's
  out-of-memory killer uses SIGKILL. With the sandbox's 256 MB limit, one
  oversized request to the REST port would have left Thread down until
  someone restarted the agent by hand. `10-wyse.conf` clears that setting.
  Measured: 0 restarts before, restarted after (D-I30).
- **The bundled libraries' known flaws are answered one by one.** The first
  scan listed 23 in cJSON 1.7.13 and cpp-httplib 0.19.0, 17 of them High or
  Critical. Thirteen cannot be reached in this build. Four can, and are
  accepted until 12 March 2027: memory exhaustion through the REST port,
  which only `HAOS_IP` and the gateway itself can reach. The evidence for
  each is in `tools/sbom/grype.yaml` (D-I30).
- **Dropped packets no longer flood the log.** In v1.1 §6.1's drop rules the
  `log` statement came before `limit`, so every dropped packet was logged and
  the counter stopped at the limit. Measured: 60 packets, 60 log lines, a
  counter of 5. A port scan could fill the journal. The order is now
  `counter limit rate 5/minute log`: 5 log lines, a counter of 59 (D-I21).
- `nut-monitor` runs sandboxed: read-only system, three capabilities,
  `@system-service` system calls. Exposure 9.6 → 2.7. A forced UPS shutdown
  still powers the gateway off (tested in a container; T14 on the Wyse)
  (D-I22). Closes open item C2.
- `prometheus-node-exporter` runs sandboxed: no capabilities, read-only
  system. Exposure 9.0 → 2.0 (D-I24). Closes open item C1.
- The runbook's `fill` helper refuses an empty or unset value. An empty
  `GW_IP` would have made node exporter listen on every address, and `noph`
  would have passed the file (D-I23).
- `tools/validate-offline.sh` now fails when systemd warns about a unit
  setting. Before, a misspelt sandbox setting passed, and systemd would have
  ignored it silently (D-I27).

### Added

- **Tests** (`tests/`, `tests/run.sh`): unit tests for the health collector,
  the validator (one deliberate fault per check), the runbook's helpers, the
  seed ISO tooling and the SBOM script; line coverage with kcov; an
  integration test that installs the files with the runbook's own commands
  in an Ubuntu 26.04 container under systemd, probes every port from an
  allowed and a disallowed address, and forces a UPS shutdown.
- **CI** (`.github/workflows/`): the same tests on every push with nothing
  skipped, coverage to Codecov (optional), a secret scan of the whole
  history, workflow linting, the reproducible OTBR build with a checksum
  comparison, and a weekly scan that fails on a High or Critical
  vulnerability in the OTBR package's bundled libraries. Actions are pinned
  to commit IDs, other tools by SHA-256; the default token permission is
  none (D-I28). `tests/README.md` describes the suites and the workflows.
- **Releases and tags**: `release.yml`, started by the owner on `main`,
  checks the version, rebuilds the OTBR package, runs every suite, then
  creates the tag and a release holding the seed ISO, the package, the SBOMs
  and `SHA256SUMS`. `tag-history.yml` creates the two tags that v2.0.0 and
  v2.0.1 never got. `tools/ci/release-tool.sh` holds the logic, with tests:
  a tag is never moved.
- `tools/sbom/check-triage.py` holds the list of answered scanner findings
  to its rules: one vulnerability and one package per entry, a reason that
  is either "not affected" with a VEX justification or "accepted risk" with
  an end date at most six months ahead. A lapsed acceptance fails a release
  and the weekly scan (D-I30).
- `tools/ci/pins-report.sh` and runbook section 18, "Moving a pinned input":
  the pins Dependabot cannot see, next to the newest upstream release.
- **Seed ISO** (`iso/`): an optional second USB stick that answers the
  installer's questions of runbook step 2 and carries the repository and the
  OTBR package. No account, password, key or token is on it; only an eMMC
  can be the target disk; the build is byte-for-byte reproducible (D-I26).
- **SBOM** (`tools/sbom/`): CycloneDX and SPDX for the `otbr-agent` package,
  stating the libraries compiled into it. Their release numbers are pinned in
  `otbr/PINNED` and checked by the build (D-I29).
- Health metrics `wyse_firewall_loaded` and
  `wyse_firewall_dropped_packets_total{chain}`, with proposed alerts (D-I25).
- `VERSION`: one version number, checked against every document.
- `SECURITY.md`, `.github/dependabot.yml`, `.github/CODEOWNERS`, a pull
  request checklist.
- Validator checks: runbook step references, links between documents, the
  version number, the seed ISO's rules, shellcheck on every script; a strict
  mode in which a skipped check fails the run.
- Documentation (written after v2.0.1, first released here):
  - `docs/components.md`: each component, what it changes from the Ubuntu
    26.04 package defaults (read from the packages themselves) and why, and
    a comparison of service sandboxing with `systemd-analyze security`
    scores.
  - `docs/configuration.md`: every installed file with target, mode, owner,
    placeholders, runbook step and specification source; a placeholder
    reference.
  - `docs/traceability.md`: every requirement of architecture v2.0 and
    design v1.1 mapped to files, runbook steps, tests and status.
  - `health/README.md`: metric reference and proposed `mon-01` alert rules
    for phase 8.
  - `tools/README.md`: what the offline validator checks.
  - `tools/validate-offline.sh` fails if a file under `config/` or
    `health/` is missing from `docs/configuration.md`.
  - D-I20: three differences from design v1.1 that v2.0.0 made but did not
    record (health metric names, SDR presence source, DHCP reply rules).

### Changed

- `otbr/build-in-container.sh` reads the bundled libraries' release numbers
  from their headers and stops if they differ from `otbr/PINNED`. The
  package is unchanged: rebuilt, same SHA-256.
- `otbr/SHA256SUMS`: the documented container path has now been run (Docker,
  pinned image): same SHA-256.
- The health collector takes an optional path prefix (`WYSE_HEALTH_ROOT`),
  used only by the tests.

### Fixed

- Five comments in `config/` named runbook steps that no longer exist (left
  over from an earlier numbering). The validator now checks every reference.

### Found, not fixed

- ot-br-posix `v2026.12.0` bundles cJSON 1.7.13 and cpp-httplib 0.19.0,
  both far behind their current releases (1.7.19 and 0.70.0), and its `main`
  branch still does. Four memory-exhaustion flaws in the REST server stay
  open, limited as described under Security. The cure is an ot-br-posix
  release with newer libraries; none exists yet. Worth reporting upstream
  (D-I29, D-I30).
- The agent's REST API has no login, and answers every request with
  `Access-Control-Allow-Origin: *` (upstream's default, a build constant).
  It can read and replace the Thread dataset, network key included. The
  nftables rule that admits only `HAOS_IP` to TCP 8081 is the one control
  in front of it: keep `HAOS_IP` exact, and never widen that rule.
- The seed ISO has not been booted, on a Wyse or in a VM. Its answers file is
  valid against the installer's schema, and its two late commands are tested
  against a mock target (`tests/iso/`).
- There is no written procedure for rotating the Zigbee network key, the
  Thread dataset or the Meshtastic channel keys after a leak or a theft
  (decision W5 names the response for Thread only). `SECURITY.md` says so.
- The GitHub repository's default branch is not `main`. Scheduled workflows
  run from the default branch, and `release.yml` only releases from `main`:
  set the default branch to `main` (`SECURITY.md`, "Repository settings").

## [2.0.1] - 2026-12-12

Fixes from a review of v2.0.0. Nothing had been applied to the Wyse.
Decisions D-I14 to D-I19 in `docs/decisions.md`.

### Security

- **Secrets no longer reach the logs.** v2.0.0 put the NUT password
  (runbook 11) and the Thread active dataset, which holds the network key
  (runbook 15.2), on `sudo` command lines. `sudo` logs those to the journal,
  and from phase 8 the journal goes to `mon-01`. The password is now pasted
  into an editor. The dataset goes to the agent's REST API on standard input,
  without `sudo`. Each step checks the `sudo` log afterwards (D-I16).
- `tools/validate-offline.sh` fails if a runbook line puts a secret variable on
  a `sudo` command line. It flags both v2.0.0 lines.
- SSH drop-in renamed `10-wyse-gateway.conf`, so it wins over any
  installer-written drop-in. Runbook step 8 moves other drop-ins aside and
  checks the effective settings (D-I17).
- IPv6 echo requests to the Wyse are rate-limited, as IPv4 already was (D-I15).
- `otbr-agent` sandbox: `RestrictSUIDSGID=yes`; the system's own subtrees
  under `/run` are read-only (D-I14).

### Fixed

- The `otbr-agent` hardening drop-in made `/run` read-only, but the agent
  creates its control socket there. The agent would have failed to start at
  runbook 15.3 (D-I14).
- `tools/validate-offline.sh` reports chrony older than 4.8 (Ubuntu 24.04 has
  4.5, which rejects `leapseclist`) as a skip, not a failure. It also fixes a
  shellcheck note in the health collector.

### Changed

- OTBR build: base image pinned by digest, and build tools installed from a
  pinned Ubuntu archive snapshot. Two independent builds gave the same
  SHA-256, which `otbr/SHA256SUMS` now records. A checksum mismatch now stops
  the installation, instead of being recorded as the owner's own build
  (D-I18). The package contents and build options are unchanged.
- Runbook section 18: firewall reloads empty the learnt `haos6` set; USBGuard
  blocks radios in bootloader mode and replacement radios; how to handle
  secrets.

## [2.0.0] - 2026-12-12

First release: Ubuntu Server 26.04 LTS radio gateway built from architecture
v2.0. Configuration files, runbook (T1–T14), migration (M1–M4), OTBR build,
health collector and offline validator.

Versions 2.0.0 to 2.1.0 have no link: their tags are in the private
repository, not in this one.

[Unreleased]: https://github.com/infamousrusty/ser2cat-gateway/compare/v2.1.1...HEAD
[2.1.1]: https://github.com/infamousrusty/ser2cat-gateway/releases/tag/v2.1.1
