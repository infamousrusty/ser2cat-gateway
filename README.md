# wyse-radio-gateway

Version 2.1.1 · 12 December 2026 · Ubuntu Server 26.04 LTS with Ubuntu Pro · MIT licence

A Dell Wyse 3040 (`wyse-usb-gw-01`) holds the site's four USB radios and serves
each one to a single named consumer on the HA/IoT VLAN. No radio then depends
on the Proxmox host or on USB passthrough, and Zigbee and Thread keep running
through outages of that host. The Wyse is on the UPS and shuts down cleanly in a long outage.

| Radio | Service on the Wyse | Port (gateway IP only) | Consumer |
|---|---|---|---|
| Zigbee coordinator | `ser2net`, raw TCP | 6638 | Home Assistant (ZHA) |
| Thread RCP (ESP32-C6) | `otbr-agent` (built here) | REST 8081, IPv6 route into the mesh | Home Assistant |
| Meshtastic node | `ser2net`, raw TCP | 4403 | One named consumer |
| RTL-SDR | `readsb` | Beast 30005, JSON 30047 | `apps-01` |
| Metrics | `prometheus-node-exporter` | 9100 | `mon-01` |

> **Public copy.** This repository is published from a private one, for
> others to read and reuse. Every address in it is a documentation example
> (RFC 5737), not the site's own, and the site's other documents are not
> published. Decision D-I31 in `docs/decisions.md` lists what was changed.

## How this repository works

There are no install scripts. `config/` holds every file exactly as it is
installed: `config/etc/ser2net.yaml` goes to `/etc/ser2net.yaml`. The runbook
copies each file, fills in the site values and checks the result, one step at
a time, with commands you can read before you run them.

Files keep **placeholders** (`GW_IP`, `HAOS_IP` and so on) until the runbook
fills them in on the device. A file with a placeholder left in fails its
check. The full list is `tools/placeholders.txt`.

## Using it

1. Read `ARCHITECTURE.md` (the design and the implementation status at its end)
   and `docs/decisions.md`.
2. Build the Thread border router package on any Linux machine with podman or
   docker: `otbr/README.md`. Compare its SHA-256 with `otbr/SHA256SUMS`.
3. Check the repository: `tools/validate-offline.sh`, or `tests/run.sh` for
   every test (workstation only; neither touches the Wyse).
4. Build the gateway: `docs/runbook.md`, sections 0–12. No radios yet. The
   optional seed ISO (`iso/README.md`) answers the installer's questions.
5. Move the radios in HA outage windows: `docs/migration.md` (M1–M4), which
   calls runbook sections 13–16.
6. Pass tests T1–T14 (runbook section 17).

## Documentation

| To find out | Read |
|---|---|
| What the gateway is and why it is built this way | `ARCHITECTURE.md`, then `docs/design-v1.1.md` (the base design it cites by section) |
| What each component does, and how it differs from Ubuntu's defaults | `docs/components.md` |
| Where each file goes, its mode, its placeholders and its runbook step | `docs/configuration.md` |
| Where each requirement of the specification is met, and its status | `docs/traceability.md` |
| Why something departs from the specification | `docs/decisions.md` |
| What was checked offline, and what only the device can prove | `docs/validation.md` |
| How to build the gateway, step by step | `docs/runbook.md`, then `docs/migration.md` |
| What changed in each version | `CHANGELOG.md` |
| How the OTBR package is built and verified | `otbr/README.md` |
| What the health collector exports, and proposed alert rules | `health/README.md` |
| What the offline validator checks | `tools/README.md` |
| What the tests cover, how to run them, and what CI does | `tests/README.md` |
| What the seed ISO holds, and how it is built and checked | `iso/README.md` |
| How to report a security problem | `SECURITY.md` |

## Layout

```
README.md               This file
CHANGELOG.md            What changed in each version
ARCHITECTURE.md         Architecture v2.0, plus implementation status
docs/runbook.md         Bare Wyse to passing T1–T14
docs/migration.md       Moving the radios (M1–M4)
docs/components.md      Each component, and its differences from Ubuntu's defaults
docs/configuration.md   Each installed file, and the placeholders
docs/traceability.md    Specification requirement → file, runbook step, test, status
docs/decisions.md       Owner decisions W1–W8, the OS decision, implementation decisions
docs/validation.md      What was checked offline, how, and what needs the device
docs/design-v1.1.md     Base design that ARCHITECTURE.md cites by section
config/                 Every file as installed; the folder path is the target path
otbr/                   OTBR build: pinned commits, build script, packaging, checksums
health/                 Health collector, its service and timer, metric reference
tools/                  Offline validator, sample values, placeholder list, yamllint rules
tools/ci/               Tools image and pinned tool downloads for the tests
tools/sbom/             SBOM of the OTBR package; vulnerability scan settings
iso/                    Optional autoinstall seed ISO: answers file, rules, build script
tests/                  Unit tests, integration test (containers), seed ISO test; tests/run.sh
.github/                CI, OTBR build, security scan and release workflows; Dependabot
VERSION                 The version number; the validator checks every document against it
LICENSE                 MIT licence for everything written here
SECURITY.md             How to report a security problem
```

## Tests and CI

```bash
tests/run.sh             # validate, lint, unit tests with coverage, seed ISO
tests/run.sh integration # the services under systemd, in containers
```

`tests/run.sh` needs only Docker or Podman. It builds a tools image from the
pinned Ubuntu 26.04 digest and archive snapshot and runs every check inside
it, so a workstation and CI give the same result. GitHub Actions runs the
same command on every push (`.github/workflows/ci.yml`). Nothing in the
tests or in CI connects to the Wyse or to any other host of the site
(`tests/README.md`). A pull request from a fork starts no workflow here: the
owner runs `tests/run.sh` on it before merging (D-I31).

A release is made only by its workflow, started by hand
(`.github/workflows/release.yml`): it runs the tests, rebuilds the OTBR
package and compares its checksum, builds the seed ISO and the SBOMs, and
only then creates the tag and the release.

## Secrets

None are in this repository, and none may be added. The Zigbee network key,
the Thread dataset and the Meshtastic channel keys go to the offline kit and
OpenBao KV. The Ubuntu Pro token and the NUT password live only in the password
manager. `.gitignore` blocks the usual file names as a second line of defence.
No secret is ever typed on a `sudo` command line, because `sudo` logs it: the
runbook pastes secrets into an editor or sends them on standard input, and
`tools/validate-offline.sh` checks the runbook for this.

## Changing something

Edit the file here, update its row in `docs/configuration.md` and its section
in `docs/components.md` if what it does changes, run
`tests/run.sh`, commit, then repeat that file's runbook step on
the Wyse. Record any change of design in
`docs/decisions.md`, and every release in `CHANGELOG.md`.

## Licence

MIT: see `LICENSE`. It covers everything written for this repository: the
configuration files, the runbook and the other documents, the scripts and the
tests.

The `otbr-agent` package built here is other people's code. It holds
ot-br-posix and OpenThread (BSD-3-Clause), Mbed TLS (Apache-2.0), cJSON and
cpp-httplib (MIT). Their licence texts are inside the package, in
`/usr/share/doc/otbr-agent/copyright` (`otbr/README.md`, D-I32).
