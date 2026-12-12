# Autoinstall seed ISO

Optional. A small ISO (under 2 MB) for a **second** USB stick. It answers the
Ubuntu installer's questions the way runbook step 2 does by hand, and carries
this repository and the `otbr-agent` package to the Wyse. The installed
system is the same with or without it.

It is **not** an Ubuntu image. Ubuntu is installed from the unmodified
Ubuntu Server ISO named in `PINNED`, which you download and verify yourself
(runbook step 0.6). The seed never contains it and never replaces it.

## Why a seed and not a remastered Ubuntu ISO

| | Seed (this) | Remastered Ubuntu ISO |
|---|---|---|
| Ubuntu's own checksum and signature | Still valid: the Ubuntu stick is untouched | Lost: the image is no longer Canonical's |
| Size in a release | Under 2 MB | About 3 GB |
| Secrets needed for a full install | None: the installer asks for them | A password hash and a key would have to be inside the image |
| New Ubuntu point release | Change one pin | Rebuild and re-verify the whole image |

The installer supports this directly: it reads its answers from any volume
labelled `CIDATA` that holds `user-data` and `meta-data` (cloud-init's NoCloud
source).

## What is on it

| Path | What | From |
|---|---|---|
| `/user-data` | The installer's answers | `iso/user-data` at the commit, with the version and commit written in |
| `/meta-data` | Required by NoCloud; one fixed line | `iso/meta-data` |
| `/kit/wyse-radio-gateway.tar.gz` | The files the runbook uses: `config/`, `docs/`, `health/`, the OTBR pins and checksums, the placeholder list | `git archive` of the commit |
| `/kit/otbr-agent_…_amd64.deb` | The OTBR package, if given | Your build; refused unless its SHA-256 is the one in `otbr/SHA256SUMS` |
| `/kit/SHA256SUMS` | Checksums of the two files above | Written by the build |
| `/README.txt` | Version, commit and what the volume is | Written by the build |

Everything comes from the **commit**, never from the working tree. A local
values file, a key or any other untracked file cannot end up on the seed.

## What it decides, and what it leaves to you

| Decided by the seed (as runbook step 2) | Still asked on screen |
|---|---|
| Ubuntu Server (minimized), GA kernel, no third-party drivers | Keyboard |
| Whole eMMC, one ext4 root, no LVM, no encryption, no swap file | Network (check the address is `GW_IP`) |
| OpenSSH server installed, password login off | Hostname, user name and password |
| No snaps, no Ubuntu Pro token, security updates only | SSH key import |
| Locale `en_GB.UTF-8`, time zone UTC | **Confirm destructive action** |

It applies **no gateway configuration**. That stays in the runbook, as
commands you read and run (working rule 1; D-I26).

Safeguards:

- **No secret.** No password, hash, key or token is in the file, and
  `check-user-data.py` refuses one. The installer asks for them.
- **Nothing is written without a person agreeing.** Because some screens stay
  interactive, the installer shows its usual "Confirm destructive action"
  dialog before it touches a disk. The check refuses an answers file that
  would make the install unattended.
- **Only the eMMC can be chosen.** The storage answer matches `/dev/mmcblk*`
  only. With no such disk the installer stops with an error. It cannot pick a
  USB stick.
- **The two late commands** only check the EFI fallback path (open item O1)
  and copy files to `/opt/wyse-radio-gateway` after checking their checksums.
  They fetch nothing, install nothing, and cannot fail the installation. The
  check refuses a late command that downloads or installs.

## Build it

```bash
OTBR_DEB=../otbr-out/otbr-agent_2026.12.0+wyse2_amd64.deb tests/run.sh iso
```

This checks the answers file against its rules and against the installer's
own JSON schema (pinned in `PINNED`), builds `iso/out/wyse-radio-gateway-seed-VERSION.iso`
in the tools image, builds it a second time and compares the two, and runs
the late commands against a mock installed system. Without `OTBR_DEB` the
seed carries the repository only.

Commit first: the build uses the commit at `HEAD`.

The build is reproducible. One commit and one package give the same ISO,
byte for byte: file times are the commit's time, and the tools come from the
pinned image and archive snapshot. A release's `SHA256SUMS` therefore lets
you check a seed you built yourself against the released one.

`build-seed-iso.sh --help` lists the options for building without
`tests/run.sh`.

## Use it

Runbook step 0.7 writes it to the second stick; step 2, "With the seed", is
the install. In short: plug in both sticks, boot the Ubuntu one, answer four
screens, confirm, and read `/target/var/log/wyse-autoinstall.log` before the
reboot.

## Files here

| File | Purpose |
|---|---|
| `user-data` | The answers file. Read by the installer, not installed on the Wyse |
| `meta-data` | NoCloud's required second file |
| `PINNED` | The Ubuntu ISO the seed is written for (name, URL, SHA-256) and the installer schema's commit and SHA-256 |
| `check-user-data.py` | The rules above, as a check. `tools/validate-offline.sh` runs it; `tests/run.sh iso` adds the schema |
| `build-seed-iso.sh` | The build |

## What has and has not been tested

**Tested:** the rules; the schema of installer 26.04.1; two identical builds;
the ISO's label and contents read back; both late commands against a mock
`/target`, including a changed kit, a missing seed and a missing fallback
file. The behaviour described above (the confirmation dialog, the eMMC match
failing closed) was read in the installer's source at tag `26.04.1`.

**Not tested: an installation.** The seed has not been booted with the
installer, on a Wyse or in a virtual machine. The first install with it is
the test: if the installer shows a screen the table above says it should
not, stop before "Confirm destructive action" and install by hand.

## When Ubuntu publishes a new point release

Update `UBUNTU_ISO`, its URL and SHA-256 in `PINNED` from
`https://releases.ubuntu.com/26.04/SHA256SUMS` (verify the signature as in
runbook step 0.6). Then set the installer tag, commit and schema checksum to
the ones for that release, and run `tests/run.sh iso`. A schema change that
rejects `user-data` shows up there.
