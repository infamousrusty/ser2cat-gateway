# Tests

Everything here runs on a workstation or in CI. Nothing connects to the Wyse
or to any other host of the site, and nothing here is installed on the Wyse.

```bash
tests/run.sh               # validate, lint, unit, iso
tests/run.sh integration   # the services under systemd, in containers
tests/run.sh sbom          # SBOMs and the vulnerability scan
tests/run.sh all           # everything
```

`tests/run.sh` needs x86-64 Linux with Docker or Podman, and network access
for its first step only (the integration suite needs Docker). It fetches the
pinned inputs, then runs each suite inside the tools image with **no network**.
`tests/run.sh --help` lists the settings.

## The suites

| Suite | What it proves | Files |
|---|---|---|
| `validate` | `tools/validate-offline.sh` with every tool present and no check skipped: placeholders, the 26.04 binaries' own syntax checks, documents and files agree (`tools/README.md`) | `tools/validate-offline.sh` |
| `lint` | The workflow files pass actionlint and zizmor. CI YAML, spelling and file hygiene are clean. gitleaks finds no secret in the working tree or in any commit | `tools/ci/`, `.codespellrc` |
| `unit` | The shell scripts, tested with bats and run under kcov. A script whose line coverage falls under its floor fails the suite | `tests/unit/*.bats`, `tests/coverage-floors.txt` |
| `iso` | The seed ISO's answers file keeps its rules and fits the installer's own schema. The ISO builds, a second build is identical, and its two late commands do what they claim against a mock installed system | `iso/`, `tests/iso/late-commands.sh` |
| `sbom` | The OTBR package's SBOM is written and readable, its bundled libraries are matched against known vulnerabilities, and the record of answered findings keeps its rules | `tools/sbom/` |
| `integration` | The repository's files work under real systemd 259: every service starts inside its sandbox, the firewall admits and drops the right sources, drops are counted and logged at a limited rate, and a forced UPS shutdown powers the gateway off | `tests/integration/` |

### Unit tests

| File | Subject | What the tests do |
|---|---|---|
| `health-collector.bats` | `health/wyse-health-collector` | Run it against a fake root (`tests/fixtures/`): every metric, each failure mode, and output the node exporter can parse |
| `runbook-helpers.bats` | The runbook's `fill` and `noph` helpers | Take the helpers from `docs/runbook.md` itself: values with `&`, `\|` and `\`, comments left alone, an empty value refused |
| `validate-offline.bats` | `tools/validate-offline.sh` | Break a copy of the repository in one way at a time (a leftover placeholder, a bad nftables rule, an unknown systemd setting, a broken link, a secret on a `sudo` line…) and expect that check to fail |
| `seed-iso.bats` | `iso/check-user-data.py`, `iso/build-seed-iso.sh` | Each rule refuses an answers file that breaks it (a password, an unattended disk choice, a late command that downloads). The build refuses a wrong package and leaves untracked files off the ISO |
| `otbr-sbom.bats` | `tools/sbom/otbr-sbom.sh` | Components and versions come from `otbr/PINNED`; a wrong package or build record is refused; the output is repeatable |
| `triage.bats` | `tools/sbom/check-triage.py` | An entry with no reason, a reason in another form, a pattern or a far-off date is refused; a lapsed acceptance warns on a push and fails a release or the weekly scan |
| `install-tools.bats` | `tools/ci/install-tools.sh` | A download with the wrong SHA-256 is refused and nothing is installed |
| `release-tool.bats` | `tools/ci/release-tool.sh` | A release is refused off `main` or with the wrong version; a tag is never moved; an API error creates nothing |

The tests change copies in a temporary directory, never the repository.
`gh` and `curl` are replaced by stand-ins: no test uses the network.

**Coverage** is line coverage of the shell scripts, measured by kcov while
the unit tests run. The report is `coverage/cobertura.xml`; the floors are in
`tests/coverage-floors.txt`. Coverage says which lines ran, not that their
results were checked: the negative tests above are what show that each check
can fail.

### Integration test

`tests/integration/run.sh` starts two containers on a private Docker network:

- **the gateway**: Ubuntu 26.04 with systemd as PID 1 and the packages the
  runbook installs. `gateway-setup.sh` installs this repository's files with
  the runbook's own commands and helpers, using `values.env` (test addresses,
  no secrets).
- **a simulated `ups-01`**: a NUT server with a dummy UPS.

It then checks listeners and addresses, each unit's sandbox (user,
capabilities, and an exposure limit from `exposure-limits.txt`), the SSH
policy, the metrics, every port from each kind of source address (test T3),
the drop counter against the drop log (D-I21), and a forced UPS shutdown
(test T14). With `OTBR_DEB` set it also installs the built package and checks
`otbr-agent`'s unit and sandbox. A stand-in unit with the agent's restart
settings is then run out of memory at a 32 MB limit: it must come back, and
with upstream's setting (the control case) it must not (D-I30).

The gateway container is privileged: systemd and nftables need it. Run this
suite on a CI runner or a disposable VM, not on a machine you care about.

**What it cannot show:** anything about the hardware or the radios, `otbr-agent`
actually running (it needs the RCP and IPv6), USB, Secure Boot, the real
`ups-01`, or the installer. Those are the runbook's tests T1–T14 on the Wyse.

## Where a check is skipped

A check that cannot run prints `SKIP`, never `PASS`. With `WYSE_REQUIRE_ALL=1`
(set in CI) a skip is a failure. On a workstation these may be skipped:

| Check | Needs |
|---|---|
| Seed ISO: kernel mount of the ISO | ISO 9660 and loop devices in the host kernel, and a privileged container |
| Vulnerability scan | The vulnerability database (downloaded from `grype.anchore.io`) |
| Integration: kernel log line count | `net.netfilter.nf_log_all_netns=1` on the host, or root |
| Integration: `otbr-agent` | `OTBR_DEB` pointing at the built package |
| Integration: restart after an out-of-memory kill | A host that gives the container the cgroup memory controller |
| Secret scan of the history | A full clone, not a shallow one |

## Pinned inputs

| Input | Pinned in | Checked by |
|---|---|---|
| Tools image: Ubuntu 26.04 digest and archive snapshot | `otbr/PINNED` | Docker (digest); apt (snapshot) |
| actionlint, zizmor, gitleaks, syft, grype | `tools/ci/tools.lock` | SHA-256, by `tools/ci/install-tools.sh` |
| The installer's autoinstall schema | `iso/PINNED` | SHA-256, by `tests/run.sh` |
| GitHub Actions | The workflow files, by full commit ID | GitHub; Dependabot proposes updates |

`APT_SNAPSHOT=current tests/run.sh` uses today's archive instead of the
snapshot, for a machine that cannot reach `snapshot.ubuntu.com`.
`tools/ci/pins-report.sh` lists newer upstream releases.

## CI (GitHub Actions)

| Workflow | When | What |
|---|---|---|
| `ci.yml` | Every push to a branch | `validate`, `lint`, `unit` (coverage to Codecov if set up), the OTBR package, then `iso`, `sbom` and `integration` with that package. Nothing may be skipped. Vulnerability findings are reported, not fatal |
| `otbr.yml` | Called by the others; by hand | Builds the package in the pinned container and fails unless its SHA-256 is the one in `otbr/SHA256SUMS`. `ci.yml` reuses a package built from the same `otbr/` files; it is checked against the same SHA-256 either way |
| `security-scan.yml` | Mondays 04:23 UTC; by hand | Vulnerability scan that **fails** on a High or Critical finding not answered in `tools/sbom/grype.yaml`, or on an acceptance there that has lapsed; secret scan; workflow audit; full package rebuild; list of newer upstream releases |
| `release.yml` | By hand, on `main` | Checks the version, rebuilds the package, runs every suite with nothing skipped and the vulnerability gate on, then creates the tag and the release |

How the workflows are hardened: every action is pinned to a full commit ID;
each job has the least permissions it needs and the default is none; the
checkout leaves no credential behind; no workflow runs on `pull_request_target`
or on input from outside, so a pull request from a fork starts none (D-I31);
nothing typed into a form reaches a shell except
through an environment variable. Only one job can write to the repository:
the publishing job of `release.yml`. It does not run the repository's build
or test code.

### Codecov

Optional. To turn it on: install the Codecov GitHub app for this repository,
copy the repository's upload token from Codecov, and save it as the Actions
secret `CODECOV_TOKEN`. Without the secret the upload step is left out and
nothing else changes: the coverage floors are enforced by `tests/run.sh`
itself. Settings are in `codecov.yml`. Codecov receives the coverage report
(file names and line numbers of the shell scripts), not the files.

### Making a release

1. On a branch: raise `VERSION`, move the "Unreleased" notes in
   `CHANGELOG.md` under a dated heading for the new version, add its link at
   the foot, update the documents' version lines (`tests/run.sh validate`
   names any that disagree). Merge to `main`.
2. Actions → "Release" → "Run workflow", branch `main`, and type the version.
3. The release holds the seed ISO, the OTBR package and its build record, the
   SBOMs, the scan result and `SHA256SUMS`.

A tag is never moved or reused. If a release is wrong, fix it and release the
next version.
