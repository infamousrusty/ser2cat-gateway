# Tools

Workstation tools. **Nothing here runs on the Wyse** (working rule 1).

| File | Purpose |
|---|---|
| `validate-offline.sh` | Checks the repository before anything reaches the Wyse |
| `placeholders.txt` | Every placeholder name, one per line. The validator and the runbook's `noph` helper read it |
| `sample-values.env` | Sample values for rendering the files offline. **Not** the gateway's real values, which runbook step 0.1 records |
| `yamllint.yaml` | yamllint rules for `ser2net.yaml` and the netplan file. Duplicate `connection:` keys are allowed on purpose: ser2net reads each one as a separate connection |
| `ci/Dockerfile` | The tools image `tests/run.sh` builds: Ubuntu 26.04 at the digest in `otbr/PINNED`, with the checkers and test tools from the pinned archive snapshot |
| `ci/tools.lock`, `ci/install-tools.sh` | Test and release tools that are not in the Ubuntu archive (actionlint, zizmor, gitleaks, syft, grype), each pinned by version and SHA-256. The installer refuses an archive whose checksum differs |
| `ci/release-tool.sh` | The release steps that need care, as tested commands: check the version against `VERSION` and the changelog, print the release notes, create a tag through the GitHub API (never moving one). Used by `release.yml` |
| `ci/pins-report.sh` | Lists the pins Dependabot cannot see (`otbr/PINNED`, `iso/PINNED`, `ci/tools.lock`) next to the newest upstream release. Changes nothing |
| `ci/yamllint-ci.yaml` | yamllint rules for the workflow files and other CI YAML |
| `sbom/otbr-sbom.sh`, `sbom/otbr-sbom.jq` | Write the SBOM of the `otbr-agent` package from `otbr/PINNED` (below) |
| `sbom/grype.yaml` | Vulnerability scan settings, and the triage record: every High or Critical finding, with why it does not apply or why it is accepted and until when (D-I30) |
| `sbom/check-triage.py` | Holds the triage record to its rules: one vulnerability and one package per entry, a reason in one of two forms, no acceptance past its date or more than six months ahead. Names entries that match nothing any more |

## validate-offline.sh

```bash
tools/validate-offline.sh        # from the repository root
```

It writes only to a temporary directory, which it removes. Each check prints
`PASS`, `FAIL` or `SKIP`. The exit status is 0 when nothing failed and 1
otherwise. A missing tool is a `SKIP`, never a pass. With
`WYSE_VALIDATE_STRICT=1` a skip fails the run: `tests/run.sh validate` and CI
use that, in the tools image, where every tool is present (D-I27).

| Group | Check | Fails when |
|---|---|---|
| Placeholders | Every file under `config/` that holds a placeholder fails as committed, then passes once rendered with `sample-values.env` | A placeholder is left in a non-comment line after rendering |
| Documentation | Every file under `config/` and `health/` is listed in `docs/configuration.md` | A file is added without documenting it |
| Runbook references | Every "runbook step N" or "runbook section N" in a file or document names a numbered heading of `docs/runbook.md` | A step is renumbered and a comment still points at the old number |
| Links | Every relative link in a Markdown file points at a file that exists | A document is moved or renamed |
| Version | The `VERSION` file is the version on line 3 of the README and the four references, in `ARCHITECTURE.md`'s status heading, and in the newest changelog entry | A release changes one and not the others |
| Secrets | No line in `docs/*.md` puts a secret variable (`NUT_PASSWORD`, `DS`, `TOKEN`, `PASSWORD` and similar) on a `sudo` command line | `sudo` would log the secret (D-I16) |
| nftables | `nft -c` accepts the rendered ruleset and rejects the unrendered one. A skip where `nft` cannot reach the kernel (a container without `CAP_NET_ADMIN`) | A syntax error, or a placeholder that `nft` would accept |
| YAML | yamllint on `ser2net.yaml` and `60-wyse.yaml` | Bad YAML |
| SSH | `sshd -t` on the rendered drop-in, with a throwaway host key | A bad option |
| chrony | `chronyd -p` on the rendered file; a skip on chrony older than 4.8 (`leapseclist`) | A bad directive |
| udev | `udevadm verify` on the rendered rules | A bad rule |
| systemd | `systemd-analyze verify` on `rtl-tcp.service` and the health service and timer, at the default log level | A bad unit, or a setting systemd warns about and ignores (D-I27). Drop-ins need the packaged units, so `tests/integration/run.sh` checks them under a running systemd |
| Scripts | shellcheck on every file with a shell shebang under `config/`, `health/`, `iso/`, `otbr/`, `tests/` and `tools/` | Any finding |
| Seed ISO | `iso/check-user-data.py` on `iso/user-data` | A secret, an account, a non-eMMC target or another broken rule (D-I26) |

**Where to run it.** Any Linux workstation runs it, with fewer checks where
tools are missing. For every check, run `tests/run.sh validate`: it runs the
validator in the tools image (Ubuntu 26.04 with `nftables`, `yamllint`,
`openssh-server`, `chrony`, `udev`, `systemd`, `shellcheck` and PyYAML) in
strict mode. `tests/unit/validate-offline.bats` breaks one thing at a time in
a copy of the repository and expects each check to catch it.

## The OTBR package's SBOM

```bash
tools/sbom/otbr-sbom.sh --deb ../otbr-out/otbr-agent_2026.12.0+wyse2_amd64.deb \
  --build-record ../otbr-out/build-record.txt
```

Writes `sbom/out/otbr-agent.cdx.json` (CycloneDX 1.6). OpenThread, mbedTLS,
cJSON and cpp-httplib are compiled into the package's two binaries, so no
scanner can find them there. The script states them from `otbr/PINNED`, and
the build has already checked each commit and release number against the
source. `tests/run.sh sbom` also converts it to SPDX, adds an SBOM of the
repository itself (the GitHub Actions it uses), and scans for known
vulnerabilities (D-I29). The same inputs give the same file.

The scan's answer to each finding lives in `sbom/grype.yaml`. Its header
says how to write one. A finding is never ignored by severity, by package
alone or by a pattern, and an accepted risk carries an end date:
`sbom/check-triage.py` enforces both (D-I30).

## Adding a placeholder

1. Use it in the file in upper case. In `nftables.conf`, keep the nft
   variable in lower case (D-I10).
2. Add the name to `placeholders.txt` and a sample to `sample-values.env`.
3. Add a row to the placeholder table in `docs/configuration.md`.
4. Name it in that file's `fill` line in `docs/runbook.md`.
5. Run `validate-offline.sh`.
