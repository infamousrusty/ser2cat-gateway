# otbr-agent build

Ubuntu 26.04 does not package the OpenThread Border Router (checked against
the `resolute`, `resolute-updates` and `resolute-security` package indexes
on 12 December 2026: no `otbr-agent` or `ot-br-posix`). This folder builds it
as a .deb, off the device, from pinned commits.

## What is built

| Item | Value |
|---|---|
| Source | `openthread/ot-br-posix`, tag `v2026.12.0`, commit `5b0d731…` (full list in `PINNED`) |
| Package | `otbr-agent_2026.12.0+wyse2_amd64.deb`, about 1.3 MB |
| Contents | `/usr/sbin/otbr-agent`, `/usr/sbin/ot-ctl`, `/usr/lib/systemd/system/otbr-agent.service`, and the licence texts in `/usr/share/doc/otbr-agent/copyright`. Nothing under `/etc` |
| Depends | `libc6`, `libgcc-s1`, `libreadline8t64`, `libstdc++6`, `dbus` (the upstream unit requires `dbus.socket`) |
| Maintainer scripts | None. The runbook runs `systemctl daemon-reload` and enables the unit itself |

Build options, checked against `etc/cmake/options.cmake` and `script/_otbr`
at the pinned commit:

| Option | Value | Why |
|---|---|---|
| `OTBR_BORDER_ROUTING` | ON | Route between Thread and the LAN |
| `OTBR_REST` | ON | Home Assistant's OTBR integration uses it (port 8081) |
| `OTBR_MDNS` | `openthread` | OpenThread's built-in mDNS: no extra daemon. Upstream's default; Avahi is no longer supported |
| `OTBR_WEB` | OFF | No web UI (it has no authentication) |
| `OTBR_DBUS` | OFF | No D-Bus API; `ot-ctl` is the admin tool |
| `OTBR_BACKBONE_ROUTER` | OFF | Not needed for one border router |
| `OTBR_NAT64` | OFF | Thread devices get no route to the IPv4 internet |
| `OTBR_TREL` | OFF | No Thread-over-Ethernet link: there is only one border router |
| `OTBR_DHCP6_PD` | OFF | No prefix delegation |
| `OT_FIREWALL`, `OTBR_NFTABLES` | OFF | nftables table `inet gw` is the only firewall |

The setup-script names in the architecture (`WEB_GUI`, `REST_API`,
`FIREWALL`, `NAT64`, `BACKBONE_ROUTER`, `BORDER_ROUTING`) map to the CMake
options above. `DNS64` no longer exists at this commit. The build calls CMake
directly instead of `script/setup`, which would also change the build host
(sysctl, services, firewall packages).

## Build it

On any Linux host with podman or docker, from the repository root. The image
is pinned by digest (`BASE_IMAGE` in `PINNED`). The script installs the build
tools from a pinned snapshot of the Ubuntu archive (`APT_SNAPSHOT`), so every
build uses the same compiler and libraries.

```bash
mkdir -p ../otbr-out
IMAGE="$(sed -n 's/^BASE_IMAGE=//p' otbr/PINNED)"
podman pull "${IMAGE}"
podman run --rm \
  -v "$PWD":/src:ro,Z \
  -v "$PWD/../otbr-out":/out:Z \
  "${IMAGE}" \
  bash /src/otbr/build-in-container.sh
```

With docker, use the same commands with `docker` in place of `podman`, and
drop the `,Z` and `:Z` suffixes. The build takes about 6 minutes on two cores. It needs HTTPS to `snapshot.ubuntu.com` and
`github.com`, and HTTP to `archive.ubuntu.com` once, for `ca-certificates`.

**Check:** the last line reads `OK: /out/otbr-agent_2026.12.0+wyse2_amd64.deb`,
and `../otbr-out/build-record.txt` lists the commits, the snapshot, the
toolchain and the SHA-256. That SHA-256 must equal the one in `SHA256SUMS`.

## Licences

The package is other people's code, so it carries their licence texts
(D-I32). The build writes `/usr/share/doc/otbr-agent/copyright`: a list of
the parts and their commits, from `debian/copyright.in`, then each licence
text, copied unchanged from the pinned sources.

| Part | Licence | Texts copied |
|---|---|---|
| ot-br-posix | BSD-3-Clause | `LICENSE`, `NOTICE` |
| OpenThread | BSD-3-Clause | `LICENSE`, `NOTICE` |
| Mbed TLS 3.6.8 | Apache-2.0 OR GPL-2.0-or-later; used here under Apache-2.0 | `LICENSE` |
| cJSON 1.7.13 | MIT | `LICENSE` |
| cpp-httplib 0.19.0 | MIT | `LICENSE` |

The build stops in two cases, so that a later pin cannot ship code without
its notice. First, if it compiled a bundled part that is not in this table.
Second, if either program holds any of OpenThread's TCP library
(`third_party/tcplp`, BSD code from FreeBSD): OpenThread always compiles it,
but ot-br-posix sets `OT_TCP` off, so none of it is linked. The check
compares the symbols of `libtcplp-ftd.a` with those of the two programs
before they are stripped.

`ot-ctl` loads GNU Readline (`libreadline8t64`, GPL-3.0-or-later) from Ubuntu
at run time. The package does not hold it.

**Check:** `dpkg-deb --fsys-tarfile otbr-agent_2026.12.0+wyse2_amd64.deb | tar -xO ./usr/share/doc/otbr-agent/copyright | head -n 45`
prints the list of parts with the commits in `PINNED`.

## What the checksum proves

- **Source integrity:** the script refuses to build unless every commit
  (`ot-br-posix` and four submodules) matches `PINNED`, and unless the
  bundled libraries' headers state the release numbers in `PINNED`. This is
  the main control, and it does not depend on the checksum.
- **Build integrity:** with the image digest and the archive snapshot fixed,
  an independent build gives the same bytes. A match with `SHA256SUMS` shows
  that the package was built from those sources by that toolchain, and was
  not changed afterwards.
- **A mismatch is a stop.** Do not record your own hash and carry on. Compare
  `build-record.txt` with the record in `SHA256SUMS` (snapshot, toolchain,
  commits). Find the cause before you install anything on the Wyse.

## Bundled libraries

The package's two binaries contain OpenThread, mbedTLS, cJSON and
cpp-httplib. Ubuntu's security updates do not reach them: a fix arrives only
when `PINNED` moves to a newer ot-br-posix release and the package is rebuilt.
`PINNED` records each library's release number, and the build stops if a
source header says otherwise. `tools/sbom/otbr-sbom.sh` writes them into an
SBOM, and a weekly job (`.github/workflows/security-scan.yml`) matches that
SBOM against known vulnerabilities (D-I29).

**State on 12 December 2026.** The scan lists 23 known flaws in cJSON 1.7.13
and cpp-httplib 0.19.0, 17 of them High or Critical. `tools/sbom/grype.yaml`
answers each of the 17 from the pinned sources. Thirteen cannot be reached
in this build. Four can: a client on the REST port can exhaust the agent's
memory. Only `HAOS_IP` and the gateway itself reach that port, the agent is
limited to 256 MB, and systemd starts it again (D-I30). ot-br-posix `main`
still bundles the same two releases, so no newer pin cures this yet. The
acceptance of the four lapses on 12 March 2027; the weekly scan then fails
until someone looks again.

## CI

`.github/workflows/otbr.yml` runs the command above on GitHub Actions and
fails unless the SHA-256 equals `SHA256SUMS`. It then keeps the .deb and the
build record as build artefacts. A release and the weekly scan always build
from the pinned sources. An ordinary push may reuse a package built earlier
from the same `otbr/` files; it is compared with `SHA256SUMS` either way
(D-I28). From phase 6, a Forgejo Actions job on `runner-01` can run the same
container command: nothing in the script depends on the host beyond a
container runtime.
