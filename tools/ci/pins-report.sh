#!/usr/bin/env bash
# pins-report.sh: list the pins that Dependabot cannot see, next to the newest
# upstream release of each. It changes nothing and never fails because a pin
# is old: moving a pin is a decision (rebuild, re-check, record the checksum).
# It reads tag names only, over HTTPS, from each project's repository.
#
#   tools/ci/pins-report.sh
#
# Covers: ot-br-posix (otbr/PINNED), the tools in tools/ci/tools.lock and the
# installer (iso/PINNED). The Ubuntu ISO, the base image digest and the
# archive snapshot have no tag to compare; check those by hand when you move
# the others (docs/runbook.md, section 18, "Moving a pinned input").
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "${ROOT}"
# shellcheck source=otbr/PINNED
. otbr/PINNED
# shellcheck source=iso/PINNED
. iso/PINNED

# newest REPO_URL PATTERN: the highest version-sorted tag that matches
newest() {
    git ls-remote --tags --refs "$1" 2>/dev/null |
        sed -n 's|.*refs/tags/||p' | grep -E "$2" | sort -V | tail -n 1
}

row() { # row NAME PINNED REPO_URL PATTERN
    local latest
    latest="$(newest "$3" "$4")" || true
    if [ -z "${latest}" ]; then printf '%-12s %-14s %-14s %s\n' "$1" "$2" "?" "could not read ${3}"
    elif [ "${latest#v}" = "${2#v}" ]; then printf '%-12s %-14s %-14s %s\n' "$1" "$2" "${latest}" "current"
    else printf '%-12s %-14s %-14s %s\n' "$1" "$2" "${latest}" "NEWER RELEASE"; fi
}

printf '%-12s %-14s %-14s %s\n' "pin" "pinned" "newest" "state"
row ot-br-posix "${OTBR_TAG}" "${OTBR_REPO}" '^v[0-9]{4}\.[0-9]{2}\.[0-9]+$'
row subiquity "${SUBIQUITY_TAG}" https://github.com/canonical/subiquity '^26\.04(\.[0-9]+)*$'
while read -r name version _ _ url; do
    case "${name}" in '' | \#*) continue ;; esac
    repo="$(printf '%s' "${url}" | sed -E 's|^(https://github\.com/[^/]+/[^/]+)/.*|\1|')"
    row "${name}" "${version}" "${repo}" '^v?[0-9]+\.[0-9]+\.[0-9]+$'
done <tools/ci/tools.lock
