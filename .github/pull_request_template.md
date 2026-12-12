## What changes and why

## Checks

- [ ] `tests/run.sh` passes (validator, lint, unit tests, seed ISO).
- [ ] `tests/run.sh integration` passes if a unit file, the firewall, the
      health collector or the runbook's commands changed.
- [ ] Every new or changed file under `config/` or `health/` has its row in
      `docs/configuration.md`, and the runbook installs it.
- [ ] A departure from the architecture or the design is recorded in
      `docs/decisions.md`.
- [ ] `CHANGELOG.md` has a line under "Unreleased".
- [ ] No secret, key, token or dataset is in the change.
- [ ] Nothing here was applied to the Wyse to test it.
