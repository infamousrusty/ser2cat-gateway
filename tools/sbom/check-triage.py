#!/usr/bin/env python3
"""Check the triage record in tools/sbom/grype.yaml (D-I29, D-I30).

Usage: check-triage.py [--gate] [--scan GRYPE.json] GRYPE.yaml

Every entry of the "ignore" list must name one vulnerability and one package
and give a reason that starts "Not affected (JUSTIFICATION):" or
"Accepted risk until YYYY-MM-DD:". An accepted risk lapses on its date: after
it this check warns, and with --gate (a release, the weekly scan) it fails.
With --scan, entries that matched no finding in that grype report are named:
they are left over from an older pin and should be removed.

WYSE_TODAY=YYYY-MM-DD replaces today's date (tests only).
"""
import datetime
import json
import os
import re
import sys

import yaml

JUSTIFICATIONS = {
    "vulnerable_code_not_present",
    "vulnerable_code_not_in_execute_path",
    "vulnerable_code_cannot_be_controlled_by_adversary",
    "inline_mitigations_already_exist",
}
MAX_DAYS = 184  # an acceptance runs at most six months
ID = re.compile(r"^(CVE-\d{4}-\d{4,}|GHSA(-[23456789cfghjmpqrvwx]{4}){3})$")
NOT_AFFECTED = re.compile(r"^Not affected \(([a-z_]+)\): \S")
ACCEPTED = re.compile(r"^Accepted risk until (\d{4}-\d{2}-\d{2}): \S")


def main(argv):
    gate = "--gate" in argv
    argv = [a for a in argv if a != "--gate"]
    scan = None
    if "--scan" in argv:
        i = argv.index("--scan")
        scan = argv[i + 1]
        del argv[i:i + 2]
    if len(argv) != 1:
        sys.exit(__doc__)
    today = datetime.date.fromisoformat(os.environ.get("WYSE_TODAY") or datetime.date.today().isoformat())

    with open(argv[0], encoding="utf-8") as fh:
        config = yaml.safe_load(fh) or {}
    entries = config.get("ignore") or []
    errors, warnings, seen, accepted = [], [], set(), 0
    if not isinstance(entries, list):
        sys.exit(f"FAIL  {argv[0]}: 'ignore' is not a list")

    for n, e in enumerate(entries, 1):
        vuln = e.get("vulnerability") if isinstance(e, dict) else None
        where = f"entry {n} ({vuln or 'no vulnerability named'})"
        if not isinstance(e, dict) or set(e) != {"vulnerability", "package", "reason"}:
            errors.append(f"{where}: needs exactly 'vulnerability', 'package' and 'reason'")
            continue
        pkg = e["package"]
        if not isinstance(pkg, dict) or set(pkg) != {"name"} or not isinstance(pkg["name"], str) or not pkg["name"]:
            errors.append(f"{where}: 'package' needs exactly a 'name'")
            continue
        if not isinstance(vuln, str) or not ID.match(vuln):
            errors.append(f"{where}: 'vulnerability' is not one CVE or GHSA identifier")
            continue
        key = (vuln, pkg["name"])
        if key in seen:
            errors.append(f"{where}: listed twice for {pkg['name']}")
        seen.add(key)
        reason = e["reason"] if isinstance(e["reason"], str) else ""
        not_affected, risk = NOT_AFFECTED.match(reason), ACCEPTED.match(reason)
        if not_affected:
            if not_affected.group(1) not in JUSTIFICATIONS:
                errors.append(f"{where}: unknown justification '{not_affected.group(1)}'")
        elif risk:
            accepted += 1
            try:
                until = datetime.date.fromisoformat(risk.group(1))
            except ValueError:
                errors.append(f"{where}: '{risk.group(1)}' is not a date")
                continue
            if until < today:
                (errors if gate else warnings).append(f"{where}: the acceptance lapsed on {until}; look again")
            elif (until - today).days > MAX_DAYS:
                errors.append(f"{where}: accepted until {until}, more than {MAX_DAYS} days ahead")
        else:
            errors.append(f"{where}: the reason must start 'Not affected (JUSTIFICATION): ' "
                          "or 'Accepted risk until YYYY-MM-DD: '")

    if scan:
        with open(scan, encoding="utf-8") as fh:
            report = json.load(fh)
        used = {(m.get("vulnerability", {}).get("id"), m.get("artifact", {}).get("name"))
                for m in report.get("ignoredMatches") or []}
        for vuln, name in sorted(seen - used):
            warnings.append(f"{vuln} ({name}): matches no finding now; remove the entry")

    for w in warnings:
        print(f"WARN  triage record: {w}")
    for err in errors:
        print(f"FAIL  triage record: {err}")
    if errors:
        return 1
    print(f"PASS  triage record: {len(entries)} entries follow the rules "
          f"({len(entries) - accepted} not affected, {accepted} accepted for a limited time)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
