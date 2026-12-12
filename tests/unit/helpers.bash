# Shared helpers for the unit tests. Loaded with: load helpers

REPO="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
export REPO

# commit_all DIR: commit everything in DIR (a fixed date, so builds from it
# are repeatable).
commit_all() {
    git -C "$1" -c user.name=test -c user.email=test@invalid add -A
    GIT_AUTHOR_DATE='2026-12-12T00:00:00Z' GIT_COMMITTER_DATE='2026-12-12T00:00:00Z' \
        git -C "$1" -c user.name=test -c user.email=test@invalid commit -q --allow-empty -m "$2"
}

# copy_repo DIR: copy this repository (tracked files and new, not ignored,
# files) into DIR as its own Git repository with one commit. Tests change the
# copy, never the repository.
copy_repo() {
    mkdir -p "$1"
    (cd "${REPO}" && git ls-files -co --exclude-standard -z | tar --null -T - -cf -) | tar -xf - -C "$1"
    git -C "$1" init -q
    commit_all "$1" "copy for a test"
}

# only_tools DIR EXCLUDED...: fill DIR with links to every command on PATH
# except the excluded ones, for tests of a missing tool.
only_tools() {
    local dir="$1" d f name skip
    shift
    mkdir -p "${dir}"
    local IFS=:
    for d in ${PATH}; do
        [ -d "${d}" ] || continue
        for f in "${d}"/*; do
            [ -x "${f}" ] && [ ! -d "${f}" ] || continue
            name="${f##*/}"
            skip=0
            for x in "$@"; do [ "${name}" = "${x}" ] && skip=1; done
            [ "${skip}" -eq 1 ] || [ -e "${dir}/${name}" ] || ln -s "${f}" "${dir}/${name}"
        done
    done
}
