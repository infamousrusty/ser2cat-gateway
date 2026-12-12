#!/usr/bin/env bats
# tools/sbom/check-triage.py: the rules for the list of accepted scanner
# findings in tools/sbom/grype.yaml (D-I29, D-I30).

load helpers

setup() {
    T="${BATS_TEST_TMPDIR}"
    CHECK="${REPO}/tools/sbom/check-triage.py"
    export WYSE_TODAY=2026-12-12
}

# record REASON...: a triage file with one entry per reason, CVE-2026-1000N
record() {
    local n=0
    printf 'check-for-app-update: false\nignore:\n' >"${T}/grype.yaml"
    for reason in "$@"; do
        n=$((n + 1))
        printf '  - vulnerability: CVE-2026-1000%s\n    package:\n      name: cpp-httplib\n    reason: "%s"\n' \
            "${n}" "${reason}" >>"${T}/grype.yaml"
    done
}

@test "the repository's own record follows the rules" {
    WYSE_TODAY="$(date -u +%F)" run "${CHECK}" "${REPO}/tools/sbom/grype.yaml"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"PASS  triage record:"* ]]
}

@test "an empty list passes" {
    printf 'check-for-app-update: false\nignore: []\n' >"${T}/grype.yaml"
    run "${CHECK}" "${T}/grype.yaml"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"0 entries"* ]]
}

@test "both kinds of reason are accepted and counted" {
    record "Not affected (vulnerable_code_not_present): not built." "Accepted risk until 2027-03-01: one client only."
    run "${CHECK}" "${T}/grype.yaml"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"2 entries follow the rules (1 not affected, 1 accepted for a limited time)"* ]]
}

@test "an entry without a reason, or with a reason in another form, fails" {
    printf 'ignore:\n  - vulnerability: CVE-2026-10001\n    package:\n      name: cjson\n' >"${T}/grype.yaml"
    run "${CHECK}" "${T}/grype.yaml"
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"needs exactly 'vulnerability', 'package' and 'reason'"* ]]

    record "We do not think this matters."
    run "${CHECK}" "${T}/grype.yaml"
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"the reason must start"* ]]

    record "Not affected (we_looked): fine."
    run "${CHECK}" "${T}/grype.yaml"
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"unknown justification 'we_looked'"* ]]
}

@test "ignoring by package alone, by severity or by a pattern fails" {
    printf 'ignore:\n  - package:\n      name: cjson\n    reason: "Not affected (vulnerable_code_not_present): x"\n' \
        >"${T}/grype.yaml"
    run "${CHECK}" "${T}/grype.yaml"
    [ "${status}" -eq 1 ]

    printf 'ignore:\n  - vulnerability: CVE-2026-10001\n    package:\n      name: cjson\n      type: deb\n    reason: "Not affected (vulnerable_code_not_present): x"\n' \
        >"${T}/grype.yaml"
    run "${CHECK}" "${T}/grype.yaml"
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"'package' needs exactly a 'name'"* ]]

    printf 'ignore:\n  - vulnerability: "CVE-2026-*"\n    package:\n      name: cjson\n    reason: "Not affected (vulnerable_code_not_present): x"\n' \
        >"${T}/grype.yaml"
    run "${CHECK}" "${T}/grype.yaml"
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"not one CVE or GHSA identifier"* ]]

    printf 'ignore:\n  - vulnerability: CVE-2026-10001\n    package:\n      name: cjson\n    fix-state: unknown\n    reason: "Not affected (vulnerable_code_not_present): x"\n' \
        >"${T}/grype.yaml"
    run "${CHECK}" "${T}/grype.yaml"
    [ "${status}" -eq 1 ]
}

@test "the same vulnerability listed twice for a package fails" {
    record "Not affected (vulnerable_code_not_present): a."
    sed -n '3,$p' "${T}/grype.yaml" >"${T}/again"
    cat "${T}/again" >>"${T}/grype.yaml"
    run "${CHECK}" "${T}/grype.yaml"
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"listed twice"* ]]
}

@test "a lapsed acceptance warns on a push and fails a release or the weekly scan" {
    record "Accepted risk until 2026-12-11: one client only."
    run "${CHECK}" "${T}/grype.yaml"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"WARN  triage record: entry 1 (CVE-2026-10001): the acceptance lapsed on 2026-12-11"* ]]
    run "${CHECK}" --gate "${T}/grype.yaml"
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"FAIL  triage record: entry 1 (CVE-2026-10001): the acceptance lapsed"* ]]
    # The last day still counts
    record "Accepted risk until 2026-12-12: one client only."
    run "${CHECK}" --gate "${T}/grype.yaml"
    [ "${status}" -eq 0 ]
}

@test "an acceptance more than six months ahead, or with no real date, fails" {
    record "Accepted risk until 2099-01-01: for ever."
    run "${CHECK}" "${T}/grype.yaml"
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"more than 184 days ahead"* ]]
    record "Accepted risk until 2027-02-30: no such day."
    run "${CHECK}" "${T}/grype.yaml"
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"is not a date"* ]]
}

@test "with a scan report, an entry that matches no finding is named" {
    record "Not affected (vulnerable_code_not_present): a." "Not affected (vulnerable_code_not_present): b."
    printf '{"matches": [], "ignoredMatches": [{"vulnerability": {"id": "CVE-2026-10001"}, "artifact": {"name": "cpp-httplib"}}]}\n' \
        >"${T}/scan.json"
    run "${CHECK}" --scan "${T}/scan.json" "${T}/grype.yaml"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"WARN  triage record: CVE-2026-10002 (cpp-httplib): matches no finding now; remove the entry"* ]]
    [[ "${output}" != *"CVE-2026-10001 (cpp-httplib): matches no finding"* ]]
}

@test "bad arguments print the usage" {
    run "${CHECK}"
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"Usage: check-triage.py"* ]]
}
