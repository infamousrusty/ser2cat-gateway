#!/usr/bin/env bats
# Unit tests for tools/ci/release-tool.sh. No network and no GitHub: gh is
# replaced by a stub that answers from files and logs every call, and the
# script works on a small test repository.

load helpers

setup() {
    TOOL="${REPO}/tools/ci/release-tool.sh"
    T="${BATS_TEST_TMPDIR}"
    R="${T}/repo"
    mkdir -p "${R}" "${T}/stub" "${T}/gh"
    git -C "${R}" init -q -b main
    echo "2.1.0" >"${R}/VERSION"
    cat >"${R}/CHANGELOG.md" <<'EOF'
# Changelog

## [Unreleased]

## [2.1.0] - 2026-12-12

### Added

- The thing that was added.

## [2.0.1] - 2026-12-12

### Fixed

- An older fix.

[Unreleased]: https://example.invalid/compare/v2.1.0...HEAD
[2.1.0]: https://example.invalid/compare/v2.0.1...v2.1.0
[2.0.1]: https://example.invalid/compare/v2.0.0...v2.0.1
EOF
    commit_all "${R}" "release 2.1.0"
    ON_MAIN="$(git -C "${R}" rev-parse HEAD)"
    git -C "${R}" checkout -q -b side
    echo x >"${R}/side.txt"
    commit_all "${R}" "not on main"
    OFF_MAIN="$(git -C "${R}" rev-parse HEAD)"
    git -C "${R}" checkout -q main
    export WYSE_REPO_ROOT="${R}" WYSE_RELEASE_BRANCH=main GITHUB_REPOSITORY=owner/repo
    # gh stub. "gh api PATH ..." answers from ${T}/gh/<PATH with / as _>;
    # a missing file is a 404. Calls with fields (-f) are writes: logged, and
    # the tag-object call returns a fixed ID.
    cat >"${T}/stub/gh" <<STUB
#!/usr/bin/env bash
echo "\$*" >>"${T}/gh.log"
[ "\$1" = "api" ] || exit 2
path="\$2"
case " \$* " in
    *" -f "*)
        [ -e "${T}/gh-write-fails" ] && { echo "gh: Forbidden (HTTP 403)" >&2; exit 1; }
        case "\${path}" in */git/tags) echo "1111111111111111111111111111111111111111" ;; esac
        exit 0 ;;
esac
[ -e "${T}/gh-broken" ] && { echo "gh: Bad credentials (HTTP 401)" >&2; exit 1; }
f="${T}/gh/\$(printf '%s' "\${path}" | tr '/' '_')"
[ -f "\${f}" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
cat "\${f}"
STUB
    chmod +x "${T}/stub/gh"
    OLDPATH="${PATH}"
    export PATH="${T}/stub:${PATH}"
}

teardown() { export PATH="${OLDPATH}"; }

answer() { printf '%s\n' "$2" >"${T}/gh/$(printf '%s' "$1" | tr '/' '_')"; }
writes() { grep -c -- ' -f ' "${T}/gh.log" 2>/dev/null || true; }

# ---- check ---------------------------------------------------------------

@test "check: passes when VERSION, the changelog and its link agree" {
    run "${TOOL}" check 2.1.0 refs/heads/main
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"release check passed: 2.1.0"* ]]
}

@test "check: refuses a version that is not the VERSION file" {
    run "${TOOL}" check 2.2.0
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"the VERSION file says 2.1.0, not 2.2.0"* ]]
}

@test "check: refuses when the newest dated changelog entry is another version" {
    echo "2.0.1" >"${R}/VERSION"
    run "${TOOL}" check 2.0.1
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"newest dated entry in CHANGELOG.md is 2.1.0"* ]]
}

@test "check: refuses a changelog entry without a date" {
    sed -i 's/^## \[2\.1\.0\] - 2026-12-12$/## [2.1.0]/' "${R}/CHANGELOG.md"
    run "${TOOL}" check 2.1.0
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"newest dated entry"* ]]
}

@test "check: refuses a changelog without the version's link line" {
    sed -i '/^\[2\.1\.0\]: /d' "${R}/CHANGELOG.md"
    run "${TOOL}" check 2.1.0
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"no link line for [2.1.0]"* ]]
}

@test "check: refuses a release from any branch but main" {
    run "${TOOL}" check 2.1.0 refs/heads/feature
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"releases are made from main"* ]]
}

@test "check: refuses a version that is not MAJOR.MINOR.PATCH" {
    run "${TOOL}" check v2.1
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"MAJOR.MINOR.PATCH"* ]]
}

# ---- notes ---------------------------------------------------------------

@test "notes: prints that version's section and nothing from its neighbours" {
    run "${TOOL}" notes 2.1.0
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"The thing that was added."* ]]
    [[ "${output}" != *"An older fix."* ]]
    [[ "${output}" != *"## ["* ]]
}

@test "notes: the oldest section stops before the link lines" {
    run "${TOOL}" notes 2.0.1
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"An older fix."* ]]
    [[ "${output}" != *"example.invalid"* ]]
}

@test "notes: a version with no section is an error" {
    run "${TOOL}" notes 9.9.9
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"no text for 9.9.9"* ]]
}

# ---- tag -----------------------------------------------------------------

@test "tag: creates the tag object and then the ref when the tag does not exist" {
    run "${TOOL}" tag 2.1.0 "${ON_MAIN}" "wyse-radio-gateway v2.1.0"
    echo "${output}"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"created annotated tag v2.1.0 at ${ON_MAIN}"* ]]
    grep -q -- "api repos/owner/repo/git/tags -f tag=v2.1.0 -f message=wyse-radio-gateway v2.1.0 -f object=${ON_MAIN} -f type=commit" "${T}/gh.log"
    grep -q -- "api repos/owner/repo/git/refs -f ref=refs/tags/v2.1.0 -f sha=1111111111111111111111111111111111111111" "${T}/gh.log"
}

@test "tag: --dry-run checks everything and writes nothing" {
    run "${TOOL}" tag 2.1.0 "${ON_MAIN}" "message" --dry-run
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"dry run: would create annotated tag v2.1.0"* ]]
    [ "$(writes)" -eq 0 ]
}

@test "tag: an annotated tag already at the commit is left alone" {
    answer repos/owner/repo/git/ref/tags/v2.1.0 "tag 2222222222222222222222222222222222222222"
    answer repos/owner/repo/git/tags/2222222222222222222222222222222222222222 "${ON_MAIN}"
    run "${TOOL}" tag 2.1.0 "${ON_MAIN}" "message"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"already points at ${ON_MAIN}: nothing to do"* ]]
    [ "$(writes)" -eq 0 ]
}

@test "tag: a lightweight tag already at the commit is left alone" {
    answer repos/owner/repo/git/ref/tags/v2.1.0 "commit ${ON_MAIN}"
    run "${TOOL}" tag 2.1.0 "${ON_MAIN}" "message"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"nothing to do"* ]]
    [ "$(writes)" -eq 0 ]
}

@test "tag: a tag that points at another commit is an error, and is not moved" {
    answer repos/owner/repo/git/ref/tags/v2.1.0 "commit 3333333333333333333333333333333333333333"
    run "${TOOL}" tag 2.1.0 "${ON_MAIN}" "message"
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"Tags are never moved"* ]]
    [ "$(writes)" -eq 0 ]
}

@test "tag: refuses a commit that is not on main" {
    run "${TOOL}" tag 2.1.0 "${OFF_MAIN}" "message"
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"only commits on main are tagged"* ]]
    [ ! -e "${T}/gh.log" ]
}

@test "tag: refuses a short or unknown commit ID" {
    run "${TOOL}" tag 2.1.0 "${ON_MAIN:0:12}" "message"
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"full 40-character commit ID"* ]]
    run "${TOOL}" tag 2.1.0 4444444444444444444444444444444444444444 "message"
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"no such commit here"* ]]
}

@test "tag: an API error that is not 'no such tag' creates nothing" {
    touch "${T}/gh-broken"
    run "${TOOL}" tag 2.1.0 "${ON_MAIN}" "message"
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"cannot tell whether v2.1.0 exists"* ]]
    [ "$(writes)" -eq 0 ]
}

@test "tag: a refused write is a failure, not a success message" {
    touch "${T}/gh-write-fails"
    run "${TOOL}" tag 2.1.0 "${ON_MAIN}" "message"
    [ "${status}" -ne 0 ]
    [[ "${output}" != *"created annotated tag"* ]]
}

@test "tag: needs a message, a known option and GITHUB_REPOSITORY" {
    run "${TOOL}" tag 2.1.0 "${ON_MAIN}" ""
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"needs a message"* ]]
    run "${TOOL}" tag 2.1.0 "${ON_MAIN}" "message" --force
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"unknown argument"* ]]
    unset GITHUB_REPOSITORY
    run "${TOOL}" tag 2.1.0 "${ON_MAIN}" "message"
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"GITHUB_REPOSITORY is not set"* ]]
}

@test "an unknown command prints the usage and fails; --help prints the header" {
    run "${TOOL}" publish
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"usage: release-tool.sh"* ]]
    run "${TOOL}" --help
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Tags are never moved"* || "${output}" == *"tags are never moved"* ]]
}
