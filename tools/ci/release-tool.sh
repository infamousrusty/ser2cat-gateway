#!/usr/bin/env bash
# release-tool.sh: the release steps that need care, as commands that can be
# tested. Used by .github/workflows/release.yml. It never runs on the Wyse.
#
#   tools/ci/release-tool.sh check VERSION [REF]
#       VERSION must be the VERSION file and the newest dated entry in
#       CHANGELOG.md, with its link at the foot. With REF (a Git ref such as
#       refs/heads/main), REF must be refs/heads/main.
#
#   tools/ci/release-tool.sh notes VERSION
#       Print that version's section of CHANGELOG.md (the release notes).
#
#   tools/ci/release-tool.sh tag VERSION COMMIT MESSAGE [--dry-run]
#       Create the annotated tag vVERSION at COMMIT through the GitHub API.
#       COMMIT must be a full commit ID on main. A tag that already points at
#       COMMIT is left alone; a tag that points anywhere else is an error:
#       tags are never moved. Needs gh, GH_TOKEN and GITHUB_REPOSITORY.
#       --dry-run makes every check and creates nothing.
set -euo pipefail

# WYSE_REPO_ROOT and WYSE_RELEASE_BRANCH are for the unit tests only.
ROOT="${WYSE_REPO_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
cd "${ROOT}"
MAIN="${WYSE_RELEASE_BRANCH:-origin/main}"
die() { printf 'release-tool: %s\n' "$*" >&2; exit 1; }
is_version() { [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; }

cmd_check() {
    local version="${1:-}" ref="${2:-}" have newest
    is_version "${version}" || die "the version must be MAJOR.MINOR.PATCH, for example 2.1.0"
    have="$(cat VERSION)"
    [ "${have}" = "${version}" ] || die "the VERSION file says ${have}, not ${version}"
    newest="$(sed -nE 's/^## \[([0-9]+\.[0-9]+\.[0-9]+)\] - [0-9]{4}-[0-9]{2}-[0-9]{2}$/\1/p' CHANGELOG.md | head -n 1)"
    [ "${newest}" = "${version}" ] ||
        die "the newest dated entry in CHANGELOG.md is ${newest:-missing}, not ${version}"
    grep -qE "^\[${version//./\\.}\]: https://" CHANGELOG.md ||
        die "CHANGELOG.md has no link line for [${version}] at its foot"
    if [ -n "${ref}" ] && [ "${ref}" != "refs/heads/main" ]; then
        die "releases are made from main, not from ${ref}"
    fi
    echo "release check passed: ${version}"
}

cmd_notes() {
    local version="${1:-}" notes
    is_version "${version}" || die "the version must be MAJOR.MINOR.PATCH"
    notes="$(awk -v v="${version}" '
        index($0, "## [" v "]") == 1 { on = 1; next }
        on && /^## \[/ { exit }
        on && /^\[[^]]+\]: https?:/ { exit }
        on { print }' CHANGELOG.md)"
    [ -n "$(printf '%s' "${notes}" | tr -d '[:space:]')" ] || die "CHANGELOG.md has no text for ${version}"
    printf '%s\n' "${notes}"
}

cmd_tag() {
    local version="${1:-}" commit="${2:-}" message="${3:-}" dry="${4:-}"
    local tag found err type sha obj
    is_version "${version}" || die "the version must be MAJOR.MINOR.PATCH"
    [[ "${commit}" =~ ^[0-9a-f]{40}$ ]] || die "the commit must be a full 40-character commit ID"
    [ -n "${message}" ] || die "the tag needs a message"
    [ -z "${dry}" ] || [ "${dry}" = "--dry-run" ] || die "unknown argument: ${dry}"
    [ -n "${GITHUB_REPOSITORY:-}" ] || die "GITHUB_REPOSITORY is not set"
    command -v gh >/dev/null 2>&1 || die "gh is not installed"
    git cat-file -e "${commit}^{commit}" 2>/dev/null || die "no such commit here: ${commit} (the full history is needed)"
    git merge-base --is-ancestor "${commit}" "${MAIN}" 2>/dev/null ||
        die "${commit} is not on ${MAIN}: only commits on main are tagged"
    tag="v${version}"
    err="$(mktemp)"
    if found="$(gh api "repos/${GITHUB_REPOSITORY}/git/ref/tags/${tag}" --jq '.object.type + " " + .object.sha' 2>"${err}")"; then
        rm -f "${err}"
        read -r type sha <<<"${found}"
        # An annotated tag is its own object: follow it to the commit
        if [ "${type}" = "tag" ]; then
            sha="$(gh api "repos/${GITHUB_REPOSITORY}/git/tags/${sha}" --jq '.object.sha')"
        fi
        [ "${sha}" = "${commit}" ] ||
            die "${tag} already exists and points at ${sha}, not ${commit}. Tags are never moved"
        echo "${tag} already points at ${commit}: nothing to do"
        return 0
    fi
    # Only "there is no such tag" may lead to creating one
    if ! grep -q 'HTTP 404' "${err}"; then
        cat "${err}" >&2
        rm -f "${err}"
        die "cannot tell whether ${tag} exists"
    fi
    rm -f "${err}"
    if [ "${dry}" = "--dry-run" ]; then
        echo "dry run: would create annotated tag ${tag} at ${commit}"
        return 0
    fi
    obj="$(gh api "repos/${GITHUB_REPOSITORY}/git/tags" -f "tag=${tag}" -f "message=${message}" \
        -f "object=${commit}" -f "type=commit" --jq '.sha')"
    [[ "${obj}" =~ ^[0-9a-f]{40}$ ]] || die "GitHub did not return a tag object"
    gh api "repos/${GITHUB_REPOSITORY}/git/refs" -f "ref=refs/tags/${tag}" -f "sha=${obj}" --silent
    echo "created annotated tag ${tag} at ${commit}"
}

case "${1:-}" in
    check) shift; cmd_check "$@" ;;
    notes) shift; cmd_notes "$@" ;;
    tag) shift; cmd_tag "$@" ;;
    -h | --help) sed -n '2,/^set -euo/{/^set -euo/d;s/^# \{0,1\}//;p}' "$0" ;;
    *) die "usage: release-tool.sh check|notes|tag ... (see --help)" ;;
esac
