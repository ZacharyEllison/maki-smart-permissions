# Security

smart-permissions decides which bash commands run without asking, so a way to get a
harmful command auto-allowed is a security bug.

## Reporting

Report privately through GitHub: **Security → Report a vulnerability** on this repo.
Please don't open a public issue for a bypass.

Useful to include:

- the exact command and the score the scorer gave it
  (`smart-permissions score …` in `maki.log`)
- your OS, maki version, backend (MLX or llama-server) and plugin version

## Known limits

These are documented, not bugs:

- The 0.8B scorer reads the command as text and can be persuaded. The pre-scorer filter
  blocks the tricks listed in the README, but other phrasings may still get through.
- The identity check stops an unrelated server on port 47318 from being trusted, not a
  local program built to impersonate the scorer.

## Supported versions

Only the latest release gets fixes. Release tags are protected and releases are
immutable, so a version you pin cannot change under you.
