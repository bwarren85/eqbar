# Security policy

## Reporting a vulnerability

Report it privately through GitHub: on this repository's **Security** tab, choose
**Report a vulnerability**. Please don't open a public issue.

Include the EQ Bar version (`eqbar-cli --version`), your macOS version, and the steps that
show the problem.

Problems in the audio engine itself may also affect upstream,
[dylenq/macos-parametric-eq](https://github.com/dylenq/macos-parametric-eq).

## What EQ Bar has access to

EQ Bar holds macOS's System Audio Recording permission so that it can equalize what your
Mac plays. It processes audio on your Mac only, makes no network connections, and stores
nothing but its profiles in `~/Library/Application Support/local.brad.eqbar/`.
