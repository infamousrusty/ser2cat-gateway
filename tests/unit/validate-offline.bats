#!/usr/bin/env bats
# Unit tests for tools/validate-offline.sh.
#
# Each test runs the validator on its own copy of the repository
# (WYSE_REPO_ROOT). The first test expects a clean pass. Every other test
# breaks one thing and expects the validator to catch it: a check that cannot
# fail proves nothing.
#
# Run in the tools container (tests/run.sh), where every checker is installed.

load helpers

setup() {
    VALIDATE="${REPO}/tools/validate-offline.sh"
    C="${BATS_TEST_TMPDIR}/repo"
    copy_repo "${C}"
    export WYSE_REPO_ROOT="${C}"
}

validate() { run "${VALIDATE}"; }
failed()   { [ "${status}" -eq 1 ] && grep -qE -- "^FAIL  .*$1" <<<"${output}" || { echo "expected FAIL matching: $1"; echo "${output}"; return 1; }; }
need()     { command -v "$1" >/dev/null 2>&1 || skip "$1 is not installed here"; }
need_nft() { need nft; nft list tables >/dev/null 2>&1 || unshare -rn nft list tables >/dev/null 2>&1 || skip "no netfilter access here"; }

@test "the repository as it is passes every check" {
    validate
    echo "${output}"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"RESULT: all checks passed"* ]]
    ! grep -q '^FAIL' <<<"${output}"
}

@test "strict mode: with every tool present nothing is skipped" {
    need_nft
    WYSE_VALIDATE_STRICT=1 validate
    echo "${output}"
    [ "${status}" -eq 0 ]
    ! grep -q '^SKIP' <<<"${output}"
}

@test "a missing tool is a SKIP, never a pass, and fails a strict run" {
    need yamllint
    only_tools "${BATS_TEST_TMPDIR}/bin" yamllint
    PATH="${BATS_TEST_TMPDIR}/bin" validate
    [ "${status}" -eq 0 ]
    grep -qx 'SKIP  yamllint' <<<"${output}"
    ! grep -q '^PASS  yamllint' <<<"${output}"
    [[ "${output}" == *"skipped: not a full run"* ]]
    PATH="${BATS_TEST_TMPDIR}/bin" WYSE_VALIDATE_STRICT=1 validate
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"STRICT:"* ]]
}

@test "placeholders: one that the sample values do not fill is caught" {
    echo "NEW_THING" >>"${C}/tools/placeholders.txt"
    echo "option NEW_THING" >>"${C}/config/etc/default/readsb"
    validate
    failed "etc/default/readsb: placeholders left after rendering"
}

@test "placeholders: a placeholder in a comment is not an error" {
    echo "# set GW_IP and HAOS_IP above" >>"${C}/config/etc/default/readsb"
    validate
    [ "${status}" -eq 0 ]
}

@test "documentation: a new file under config/ without a row is caught" {
    echo "x" >"${C}/config/etc/new-file.conf"
    validate
    failed "files missing from docs/configuration.md"
    [[ "${output}" == *"not in docs/configuration.md: config/etc/new-file.conf"* ]]
}

@test "documentation: a new file under health/ without a row is caught" {
    echo "x" >"${C}/health/extra.timer"
    validate
    failed "files missing from docs/configuration.md"
}

@test "runbook references: a step that does not exist is caught" {
    echo "# See runbook step 99.9 for this." >>"${C}/config/etc/default/readsb"
    validate
    failed "references to runbook steps that do not exist"
    [[ "${output}" == *"no runbook step 99.9"* ]]
}

@test "runbook references: every number in 'steps A and B' is checked" {
    echo "See runbook steps 11 and 42 for the UPS." >>"${C}/docs/migration.md"
    validate
    failed "references to runbook steps that do not exist"
    [[ "${output}" == *"no runbook step 42"* ]]
    [[ "${output}" != *"no runbook step 11"* ]]
}

@test "links: a relative link to a missing file is caught, web links are left alone" {
    printf '\nSee [this](docs/nowhere.md), [that](https://example.org/x) and [here](#top).\n' >>"${C}/README.md"
    validate
    failed "broken links"
    [[ "${output}" == *"link to missing file docs/nowhere.md"* ]]
    [[ "${output}" != *"example.org"* ]]
}

@test "version: a document that names another version is caught" {
    sed -i '3s/[0-9]\+\.[0-9]\+\.[0-9]\+/9.9.9/' "${C}/docs/runbook.md"
    validate
    failed "version numbers disagree"
    [[ "${output}" == *"docs/runbook.md: line 3 does not name version"* ]]
}

@test "version: a VERSION file without a changelog entry is caught" {
    echo "9.9.9" >"${C}/VERSION"
    validate
    failed "version numbers disagree"
    [[ "${output}" == *"CHANGELOG.md: the newest entry is"* ]]
}

@test "version: a malformed VERSION file is caught" {
    echo "two" >"${C}/VERSION"
    validate
    failed "VERSION file is missing or not MAJOR.MINOR.PATCH"
}

@test "secrets: a secret variable on a sudo command line in the documents is caught (D-I16)" {
    # shellcheck disable=SC2016
    printf '\n```bash\nsudo upsmon -u "$NUT_PASSWORD"\n```\n' >>"${C}/docs/runbook.md"
    validate
    failed "secret variable on a sudo command line"
}

@test "secrets: sudo without a secret variable, and a secret without sudo, are not flagged" {
    # shellcheck disable=SC2016
    printf '\n```bash\nsudo systemctl restart nut-monitor\nread -rs NUT_PASSWORD\necho "${#NUT_PASSWORD}"\n```\n' >>"${C}/docs/migration.md"
    validate
    [ "${status}" -eq 0 ]
}

@test "nftables: a syntax error in the ruleset is caught" {
    need_nft
    echo "table inet broken { chain c { this is not nft } }" >>"${C}/config/etc/nftables.conf"
    validate
    failed "nft -c rendered nftables.conf"
}

@test "YAML: a broken ser2net.yaml is caught" {
    need yamllint
    printf 'connection: &bad\n  accepter: [unclosed\n' >>"${C}/config/etc/ser2net.yaml"
    validate
    failed "yamllint"
}

@test "SSH: an option sshd does not know is caught" {
    need sshd
    echo "NoSuchOption yes" >>"${C}/config/etc/ssh/sshd_config.d/10-wyse-gateway.conf"
    validate
    failed "sshd -t"
}

@test "chrony: a directive chronyd does not know is caught" {
    need chronyd
    echo "nosuchdirective 1" >>"${C}/config/etc/chrony/chrony.conf"
    validate
    failed "chronyd -p"
}

@test "udev: a malformed rule is caught" {
    need udevadm
    echo 'SUBSYSTEM=="tty", NOSUCHKEY{x}=="1", SYMLINK+="radio/bad"' >>"${C}/config/etc/udev/rules.d/90-wyse-radios.rules"
    validate
    failed "udevadm verify"
}

@test "systemd: an unknown setting in a unit is caught" {
    need systemd-analyze
    sed -i 's/^\[Service\]$/[Service]\nNoSuchSetting=yes/' "${C}/health/wyse-health.service"
    validate
    failed "systemd-analyze verify"
}

@test "scripts: a shellcheck finding in any script is caught" {
    need shellcheck
    # shellcheck disable=SC2016
    printf '#!/usr/bin/env bash\necho $1\n' >"${C}/tools/new-script.sh"
    validate
    failed "shellcheck"
}

@test "seed ISO: an account in the answers file is caught" {
    python3 -c 'import yaml' 2>/dev/null || skip "python3 with PyYAML is not installed here"
    printf '  identity:\n    hostname: h\n    username: u\n    password: x\n' >>"${C}/iso/user-data"
    validate
    failed "iso/user-data breaks a rule"
    [[ "${output}" == *"no 'identity' section"* ]]
}
