#!/usr/bin/env bats
# Unit tests for the two helpers the runbook defines in step 3.4, fill and
# noph. They are read from docs/runbook.md itself, so the tests run the text
# an admin pastes. sudo is replaced by a pass-through.

load helpers

setup() {
    cd "${BATS_TEST_TMPDIR}"
    mkdir -p tools
    cp "${REPO}/tools/placeholders.txt" tools/
    sudo() { "$@"; }
    helpers="$(awk '
        /^### 3\.4 /            { insec = 1; next }
        insec && /^##/           { exit }
        insec && /^```bash$/     { block++; inblock = 1; next }
        insec && /^```$/         { inblock = 0; next }
        insec && inblock && block == 2 { print }' "${REPO}/docs/runbook.md" |
        grep -vE '^(cd |set -a)')"
    eval "${helpers}"
}

@test "the runbook's helper block defines PH, fill and noph" {
    [ -n "${PH}" ]
    declare -F fill
    declare -F noph
    # PH is every name in tools/placeholders.txt
    [ "$(tr '|' '\n' <<<"${PH}" | wc -l)" -eq "$(wc -l <tools/placeholders.txt)" ]
}

@test "fill replaces only the named placeholders, as whole words" {
    GW_IP=192.0.2.5 HAOS_IP=192.0.2.10
    printf 'listen GW_IP\npeer HAOS_IP\nother MON01_IP\nNOT_GW_IPX GW_IP_EXTRA\n' >f
    fill f GW_IP
    [ "$(sed -n 1p f)" = "listen 192.0.2.5" ]
    [ "$(sed -n 2p f)" = "peer HAOS_IP" ]
    [ "$(sed -n 3p f)" = "other MON01_IP" ]
    [ "$(sed -n 4p f)" = "NOT_GW_IPX GW_IP_EXTRA" ]
}

@test "fill replaces every occurrence and several names in one call" {
    GW_IP=192.0.2.5 LAN_IF=enp1s0
    printf 'a GW_IP b GW_IP\nif LAN_IF GW_IP\n' >f
    fill f GW_IP LAN_IF
    [ "$(cat f)" = "$(printf 'a 192.0.2.5 b 192.0.2.5\nif enp1s0 192.0.2.5')" ]
}

@test "fill leaves comment lines as they are (# and //)" {
    GW_IP=192.0.2.5
    printf '# set GW_IP here\n  # indented GW_IP\n// GW_IP\nreal GW_IP # trailing GW_IP\n' >f
    fill f GW_IP
    [ "$(sed -n 1p f)" = "# set GW_IP here" ]
    [ "$(sed -n 2p f)" = "  # indented GW_IP" ]
    [ "$(sed -n 3p f)" = "// GW_IP" ]
    [ "$(sed -n 4p f)" = "real 192.0.2.5 # trailing 192.0.2.5" ]
}

@test "fill refuses an empty or unset value and leaves the file unchanged (D-I23)" {
    GW_IP=192.0.2.5 MON01_IP=""
    unset HAOS_MAC
    printf 'a GW_IP\nb MON01_IP\nc HAOS_MAC\n' >f
    cp f before
    run fill f GW_IP MON01_IP
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"MON01_IP has no value"* ]]
    cmp f before
    run fill f HAOS_MAC
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"HAOS_MAC has no value"* ]]
    cmp f before
}

@test "fill inserts a value literally, whatever characters it holds (D-I23)" {
    MGMT_NET='203.0.113.0/24' ZIGBEE_SERIAL='a&b|c\d' THREAD_SERIAL='x y'
    printf 'net MGMT_NET\nserial ZIGBEE_SERIAL\nother THREAD_SERIAL\n' >f
    fill f MGMT_NET ZIGBEE_SERIAL THREAD_SERIAL
    [ "$(sed -n 1p f)" = 'net 203.0.113.0/24' ]
    [ "$(sed -n 2p f)" = 'serial a&b|c\d' ]
    [ "$(sed -n 3p f)" = 'other x y' ]
}

@test "noph passes a file with no placeholder and names the file" {
    printf 'listen 192.0.2.5\n# GW_IP in a comment is fine\n' >f
    run noph f
    [ "${status}" -eq 0 ]
    [ "${output}" = "OK  f" ]
}

@test "noph fails and shows the line when a placeholder is left" {
    printf 'listen 192.0.2.5\npeer HAOS_IP\n' >f
    run noph f
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"2:peer HAOS_IP"* ]]
    [[ "${output}" == *"PLACEHOLDER LEFT in f"* ]]
}

@test "noph knows every placeholder name in tools/placeholders.txt" {
    while IFS= read -r name; do
        printf 'value %s\n' "${name}" >f
        run noph f
        [ "${status}" -ne 0 ] || { echo "not caught: ${name}"; return 1; }
    done <tools/placeholders.txt
}

@test "every config file fills completely with the names its runbook fill line gives" {
    # Each 'fill /etc/... NAMES' line in the runbook must name every
    # placeholder its file holds, or noph would stop the admin later.
    # Two files are filled in more than one step, as the runbook says:
    # the udev rules (one radio per migration) and upsmon.conf (the password
    # is typed in an editor, never on a command line).
    set -a
    # shellcheck source=tools/sample-values.env
    . "${REPO}/tools/sample-values.env"
    set +a
    found=0
    while IFS= read -r line; do
        # shellcheck disable=SC2086
        set -- ${line%%#*}
        target="$2"
        shift 2
        src="${REPO}/config${target}"
        [ -f "${src}" ] || { echo "runbook fills ${target}, which is not under config/"; return 1; }
        cp "${src}" f
        case "${target}" in
            */90-wyse-radios.rules) set -- "$@" THREAD_VID THREAD_PID THREAD_SERIAL MESH_VID MESH_PID MESH_SERIAL ;;
        esac
        fill f "$@"
        run noph f
        case "${target}" in
            */upsmon.conf)
                [ "${status}" -ne 0 ]
                [ "$(grep -c NUT_PASSWORD <<<"${output}")" -eq 1 ]
                sed -i 's/NUT_PASSWORD/typed-in-the-editor/' f
                run noph f ;;
        esac
        [ "${status}" -eq 0 ] || { echo "${target}: ${output}"; return 1; }
        found=$((found + 1))
    done < <(grep -E '^fill /' "${REPO}/docs/runbook.md")
    [ "${found}" -ge 11 ]
}
