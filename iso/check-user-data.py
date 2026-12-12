#!/usr/bin/env python3
"""Check an autoinstall user-data file against this repository's rules.

    iso/check-user-data.py FILE [--schema SCHEMA.json] [--built]

The rules keep the seed ISO safe to hand around and safe to boot:

  * no account, password hash, SSH key, token or other secret in the file;
  * a person still confirms before any disk is written;
  * only an eMMC device can be chosen as the target disk;
  * the choices match runbook step 2 (architecture v2.0, section 3.2);
  * commands in the file fetch nothing and install nothing.

--schema also validates the file against the installer's own JSON schema
(Subiquity's autoinstall-schema.json, pinned in iso/PINNED).
--built is for the file as staged on the ISO: it must hold no build token.

Each rule prints PASS or FAIL. Exit status: 0 if nothing failed, 1 if a rule
failed, 2 if the file could not be read at all.
Runs on a workstation or in CI. It never runs on the Wyse.
"""
import argparse
import json
import re
import sys

import yaml

REQUIRED_INTERACTIVE = {"identity", "ssh"}
# Sections that would put a secret or an identity into the file.
FORBIDDEN_KEYS = {
    "identity": "account name and password hash",
    "user-data": "cloud-init user data for the installed system",
    "ubuntu-pro": "Ubuntu Pro token",
    "proxy": "proxy address, possibly with credentials",
    "early-commands": "commands that run before anyone has confirmed",
    "active-directory": "domain credentials",
    "packages": "extra packages (the runbook installs packages)",
    "reporting": "reports sent to another host",
    "debconf-selections": "preseeded answers",
}
SECRET_PATTERNS = [
    (r"\$(1|5|6|y|2[aby]|argon2[id]{1,2})\$[./A-Za-z0-9]", "password hash"),
    (r"ssh-(rsa|ed25519|dss)\s+AAAA", "SSH public key"),
    (r"ecdsa-sha2-nistp\d+\s+AAAA", "SSH public key"),
    (r"sk-(ssh-ed25519|ecdsa-sha2-nistp256)@openssh\.com\s+AAAA", "SSH public key"),
    (r"-----BEGIN [A-Z ]+-----", "PEM block"),
    (r"(?i)\b(password|passwd|token|secret)\s*[:=]\s*\S", "password or token value"),
]
# Late commands may copy and check files. They may not reach the network or
# change packages, services or accounts.
FORBIDDEN_IN_COMMANDS = [
    "curl", "wget", "apt", "apt-get", "dpkg", "snap", "pip", "git", "ssh", "scp",
    "nc", "systemctl", "useradd", "usermod", "adduser", "chpasswd", "passwd",
    "curtin", "chroot", "nsenter", "pro", "ua",
]


class Checker:
    def __init__(self):
        self.failed = 0

    def check(self, ok, text):
        print(("PASS  " if ok else "FAIL  ") + text)
        if not ok:
            self.failed += 1
        return ok


def code_lines(text):
    """Lines of the file that are not whole-line comments."""
    return [ln for ln in text.splitlines() if not ln.lstrip().startswith("#")]


def command_words(cmd):
    """Words in command position are hard to find in shell; check every word."""
    return set(re.findall(r"[A-Za-z_][A-Za-z0-9_.-]*", cmd))


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("file")
    ap.add_argument("--schema")
    ap.add_argument("--built", action="store_true")
    args = ap.parse_args()

    try:
        with open(args.file, encoding="utf-8") as fh:
            text = fh.read()
        doc = yaml.safe_load(text)
    except (OSError, yaml.YAMLError) as exc:
        print(f"FAIL  cannot read {args.file}: {exc}")
        return 2

    c = Checker()
    c.check(text.startswith("#cloud-config\n"), "first line is #cloud-config")
    if not c.check(isinstance(doc, dict) and set(doc) == {"autoinstall"},
                   "the only top-level key is autoinstall"):
        return 1
    ai = doc["autoinstall"]
    if not c.check(isinstance(ai, dict), "autoinstall is a mapping"):
        return 1
    c.check(ai.get("version") == 1, "version is 1")

    # No secrets, no identity
    for key, why in FORBIDDEN_KEYS.items():
        c.check(key not in ai, f"no '{key}' section ({why})")
    ssh = ai.get("ssh") or {}
    c.check(not ssh.get("authorized-keys"), "no SSH key in the file (ssh.authorized-keys empty)")
    body = "\n".join(code_lines(text))
    for pattern, what in SECRET_PATTERNS:
        found = re.search(pattern, body)
        c.check(found is None, f"no {what} in the file" + (f": '{found.group(0)[:24]}...'" if found else ""))

    # A person confirms, and types the account and key
    inter = ai.get("interactive-sections") or []
    c.check(isinstance(inter, list) and REQUIRED_INTERACTIVE <= set(inter),
            "identity and ssh are interactive (the installer stays interactive and asks before writing)")
    c.check("*" not in inter and "storage" not in inter,
            "storage is not interactive (the eMMC-only match below decides the disk)")

    # Disk: eMMC only, plain layout
    storage = ai.get("storage") or {}
    layout = storage.get("layout") or {}
    match = layout.get("match") or {}
    c.check("config" not in storage, "no custom storage config")
    c.check(layout.get("name") == "direct", "layout is direct (no LVM)")
    c.check("password" not in layout, "no disk encryption passphrase in the file")
    c.check(match.get("path") == "/dev/mmcblk*" and set(match) <= {"path", "size"},
            "the target disk must match /dev/mmcblk* (eMMC only, never a USB stick)")
    c.check(match.get("size") == "largest", "of the eMMC devices, the largest is used (not a boot partition)")
    c.check((storage.get("swap") or {}).get("size") == 0, "no swap file")

    # Choices of runbook step 2
    source = ai.get("source") or {}
    c.check(source.get("id") == "ubuntu-server-minimal", "source is ubuntu-server-minimal")
    c.check(source.get("search_drivers") is False, "no third-party driver search")
    c.check((ai.get("kernel") or {}) == {"flavor": "generic"}, "GA kernel (flavor generic)")
    for key in ("oem", "drivers", "codecs"):
        c.check((ai.get(key) or {}).get("install") is False, f"{key}.install is false")
    c.check((ai.get("refresh-installer") or {}).get("update") is False, "the installer does not update itself")
    c.check(ssh.get("install-server") is True, "OpenSSH server is installed")
    c.check(ssh.get("allow-pw") is False, "SSH password login is off")
    c.check(ai.get("snaps") == [], "no snaps")
    c.check(ai.get("updates") == "security", "security updates only during the install")
    c.check(ai.get("shutdown") == "poweroff", "the installer powers off when done")
    c.check(ai.get("timezone") == "Etc/UTC", "time zone is UTC")
    c.check("mirror" not in ai and set(ai.get("apt") or {}) <= {"geoip"},
            "no extra package source (Ubuntu's archive only)")

    # Commands
    late = ai.get("late-commands") or []
    c.check(isinstance(late, list) and all(isinstance(x, str) for x in late), "late-commands are strings")
    for i, cmd in enumerate(x for x in late if isinstance(x, str)):
        bad = sorted(command_words(cmd) & set(FORBIDDEN_IN_COMMANDS))
        c.check(not bad, f"late command {i + 1} fetches and installs nothing" + (f" (found: {', '.join(bad)})" if bad else ""))
        c.check(re.search(r"https?://|ftp://", cmd) is None, f"late command {i + 1} names no URL")
        c.check(cmd.rstrip().endswith("|| true"), f"late command {i + 1} cannot fail the installation")
    c.check("error-commands" not in ai, "no error-commands")

    tokens = sorted(set(re.findall(r"@[A-Z_]+@", text)))
    if args.built:
        c.check(not tokens, "no build token left" + (f" (found: {', '.join(tokens)})" if tokens else ""))
    else:
        c.check(set(tokens) <= {"@VERSION@", "@COMMIT@"}, "only the @VERSION@ and @COMMIT@ build tokens are used")

    if args.schema:
        import jsonschema
        try:
            with open(args.schema, encoding="utf-8") as fh:
                schema = json.load(fh)
            jsonschema.validate(ai, schema)
            c.check(True, "valid against the installer's autoinstall schema")
        except jsonschema.ValidationError as exc:
            where = "/".join(str(p) for p in exc.absolute_path) or "(top level)"
            c.check(False, f"installer schema: {where}: {exc.message}")
        except (OSError, ValueError) as exc:
            c.check(False, f"cannot use schema {args.schema}: {exc}")

    print()
    print("RESULT: all rules passed" if not c.failed else f"RESULT: {c.failed} rule(s) failed")
    return 1 if c.failed else 0


if __name__ == "__main__":
    sys.exit(main())
