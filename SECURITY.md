# Security

This repository configures one device, `wyse-usb-gw-01`, at one site. It is
public so that others can read and reuse it, and it is still maintained for
that one device. Only the newest release is supported: fixes go into the
next version, and the runbook step for the changed file is repeated on the
Wyse.

## Reporting a problem

Report a security problem privately. On this repository's page on GitHub,
choose "Security", then "Report a vulnerability". Do not open a public
issue for it. Do not put a secret in any report: say which secret is
affected, not its value. Anything else can go in an ordinary issue.

This is a one-person project with no bounty. Reports are read as time allows.

Treat these as security problems: a secret in the repository or its history;
a file or runbook step that opens a port, widens the firewall or weakens a
sandbox beyond what `ARCHITECTURE.md` allows; a pinned input that cannot be
verified; a check that passes when it should fail.

## If a secret was committed

Deleting the file, or rewriting history, is **not** enough: assume it is
known.

1. **Rotate it first**, at its source:
   - NUT password: change it on `ups-01` and in `/etc/nut/upsmon.conf`
     (runbook steps 0.3 and 11).
   - Ubuntu Pro token: `sudo pro detach`, regenerate the token in your Ubuntu
     Pro account, attach again (runbook step 5).
   - Thread dataset: decision W5 names the response, a pending dataset with a
     new network key, set from Home Assistant.
   - Zigbee network key and Meshtastic channel keys: changed in ZHA and in
     the Meshtastic app. A new Zigbee key means re-pairing devices.

   This repository holds no step-by-step procedure for the three radio keys
   yet. Write one into the runbook's section 18 before it is needed.
2. Then remove the secret from the repository and its history, and record
   what happened in `docs/decisions.md`.

## How the repository defends itself

| Risk | Control |
|---|---|
| A secret is committed | None is needed here: files hold placeholders, and the runbook types secrets on the device only. `.gitignore` blocks the usual file names. gitleaks scans the working tree and every commit on each push and each week. GitHub's own secret scanning and push protection should be on too (below) |
| A secret reaches a log | The validator fails if the runbook expands a secret variable on a `sudo` command line |
| A changed file weakens the gateway | The validator runs the 26.04 binaries' own checks. The integration test probes every port from each kind of source and holds each unit to an exposure limit. A sandbox setting that systemd would ignore fails both |
| A tampered build input | Every input is pinned: commits, an image digest, an archive snapshot, tool downloads by SHA-256, GitHub Actions by commit ID. The OTBR package must reproduce the recorded SHA-256, on every release and every week |
| A vulnerable library inside `otbr-agent` | Ubuntu's updates do not reach it. Its SBOM is matched against known vulnerabilities on every push and every week; a High or Critical finding fails the weekly scan and blocks a release until it is answered in `tools/sbom/grype.yaml`: shown not to apply, with the evidence, or accepted for at most six months, with the controls that limit it. `tools/sbom/check-triage.py` holds the list to those rules, and a lapsed acceptance fails the scan again. Four findings are accepted today (below) |
| A workflow is abused | Least permissions, none by default; no credential left in the checkout; no workflow runs on outside input: a pull request from a fork starts none (D-I31); only the hand-started release workflow can write. actionlint and zizmor check every change |
| The published design helps an attacker | The gateway's security does not rest on the design being secret: it rests on the firewall, the sandboxes and the secrets rule, and reading them does not weaken them. What a reader does not need is left out: every address is a documentation example, and no key, token, serial number or real address of the site is here (D-I31) |
| The seed ISO does harm | No secret in it, nothing unattended, eMMC only, late commands that only check and copy. `iso/check-user-data.py` enforces each of these (`iso/README.md`) |

## Known and accepted risks

| Risk | Why it is accepted | Until |
|---|---|---|
| `otbr-agent`'s REST server (TCP 8081) can be made to use memory without limit: CVE-2025-46728, CVE-2025-53628, CVE-2025-53629, CVE-2026-45352 in the bundled cpp-httplib 0.19.0 | No release of ot-br-posix has a fixed library yet. Only `HAOS_IP` and the gateway itself can reach the port. The agent is limited to 256 MB and systemd restarts it, so the cost is Thread down for some seconds per request. Nothing is disclosed or changed (D-I30) | 12 March 2027, then reviewed |

Home Assistant is the one client that can use these flaws. If HAOS is taken
over, its attacker can already command every Thread device, so the flaws
give them little more.

## Repository settings the owner should keep

These are GitHub settings, not files, so nothing here can enforce them.

- Private vulnerability reporting: on. The reporting route above depends on
  it.
- Default branch `main`, protected: changes by pull request, the CI checks
  required, no force push, no deletion.
- A tag rule for `v*`: no update, no deletion. Tags are made by
  `release.yml` only.
- Actions: allow GitHub's own actions and the ones the workflows pin; default
  workflow token permission read-only; approval required before a workflow
  runs for any outside contributor.
- Secret scanning and push protection, and Dependabot alerts: on. They are
  free for a public repository.
- Two-factor authentication on the owner's account.

## Scope

Vulnerabilities in Ubuntu's packages are handled by Ubuntu Pro, unattended
security updates and Livepatch on the device (runbook step 5 and section 18),
not here. The design, with its hardening, firewall and secrets rules, is in
`ARCHITECTURE.md`.
