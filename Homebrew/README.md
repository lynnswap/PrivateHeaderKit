# Homebrew packaging

PrivateHeaderKit is packaged as a source-based Formula. Homebrew owns its
installation, upgrade, version selection, and removal. The public command and
four private helpers are installed together in the formula's `libexec`;
only `privateheaderkit` is linked into Homebrew's `bin`. Required Swift compatibility
libraries are collected with `swift-stdlib-tool` and installed in platform-specific
sibling directories. Each executable locates its libraries relative to itself,
so it can run without the build host's Xcode installation.

`privateheaderkit.rb.in` is the release formula template. `scripts/package_release.py`
verifies the public tag archive against the approved Git commit and fills the
template with that version's public tag URL and the downloaded archive's SHA-256. The archive includes
`Package.resolved` and the checked-in SwiftPM mirror configuration. Building it
does not require `.git`.

The start command creates the approved public source tag before package CI. The
release stays a Draft while validation, the Formula, and the tap are prepared. The source release workflow
uses tap CI for stable Formula builds and bottles. Core verification installs the
public bottle, runs the Formula's functional test and exercises the macOS and
iOS/watchOS Simulator helpers with local Objective-C fixtures before publishing the source release. Prereleases
retain isolated local Formula/bottle checks without requiring a stable tap update.

## Update the shared tap

[lynns-lab/homebrew-tap](https://github.com/lynns-lab/homebrew-tap) owns the shared
Formula and bottle workflows. Maintain those workflows in that repository.
For the first update to tag archives, download the prepared Actions artifact's
`privateheaderkit.rb`, verify it against `SHA256SUMS.txt`, and submit it under the
tap's `Formula/` directory in a PR before publishing the core stable release.
The previous release-asset URL requires this initial recipe migration.

The source formula works before a bottle is published, provided the build
requirements are installed. Enable the tap's scheduled Renovate and protected
bottle-publication workflows as described in its
[maintenance guide](https://github.com/lynns-lab/homebrew-tap/blob/main/CONTRIBUTING.md).
With the tag-archive Formula published, Renovate proposes later tag URL/checksum updates
using the tap's own `GITHUB_TOKEN`; formula installation requirements still need
an explicit update when they change.

The tap starts read-only bottle CI for its native Renovate proposals automatically.
Successful CI prepares a candidate from the exact PR head and immutable tested
artifact. The publisher revalidates that candidate, uploads the local bottles,
updates bottle metadata, and merges the Formula change automatically. It uses
the tap's own `GITHUB_TOKEN`. The tap guide documents Actions settings and recovery.

The tap builds on Apple Silicon macOS 26 with Xcode 26.6 and uses the normal
Homebrew bottle tag for that host. No older-OS tag substitution is performed.
The source release's published-bottle check uses the same host environment.
Before core stable publication, the release workflow checks the public Formula's
source URL/SHA-256 and the matching released bottle. A separate read-only macOS
job installs that bottle, verifies the CLI's version and runs the Formula test and
all macOS and iOS/watchOS Simulator helper smoke tests.
Tap metadata is checked again immediately before publication. Missing or changed
tap delivery keeps the core release a Draft. Normal preparation waits do not fail
the source workflow: the tap's publication notification and successful source-run
completion trigger delivery verification and its dependents after matching tap
publication, reusing SDK checks and immutable
prepared assets. Source-to-tap App-key approval is requested once, after the source tag and
assets are prepared and before immediate tap dispatch. It is inherited by the
source publisher; bottle publication has no second deployment approval. The tap's
separate notification key requires `source-notification` approval before use.

Upstream CI owns CLI/helper execution tests on macOS 26 and 27. macOS 14 remains
the executable deployment target, but older macOS versions are outside the
supported distribution and verification range. A successful build alone does not
establish compatibility with an older host.

The prepared Formula's source URL is public before core stable publication.
Its tap PR requires successful bottle CI and candidate verification before automatic publication.
Never publish a locally generated verification Formula or bottle as a stable release.
GitHub may change archive compression with advance notice; a changed checksum
requires a newly verified artifact and bottle build, rather than bypassing checks.

## Local verification

Run the package/release contract tests first:

```sh
scripts/test-release-scripts.sh
```

On an Apple Silicon Mac with Swift 6.3 or later, the iPhoneOS SDK, and both
Simulator SDKs, create
source assets from a committed revision using a version chosen for local testing:

```sh
python3 scripts/package_release.py create \
  --source-root . --commit "$(git rev-parse HEAD)" \
  --version v0.0.0-local --repo lynns-lab/PrivateHeaderKit \
  --output-dir .build/homebrew-release
scripts/test-homebrew.sh .build/homebrew-release --simulators
```

Without `--source-archive`, packaging creates a local archive for this cached
verification only; it is not the canonical public tag archive. Release CI supplies
that downloaded archive through `--source-archive` and verifies the approved tree.

This uses a temporary `privateheaderkit/verification` tap. It requires that no
Homebrew `privateheaderkit` installation already exists, and removes its own
installation and tap afterwards. On failure, generated bottle files are kept at
the path printed in the error log. It does not change an older standalone install
or generated data. `--simulators` creates and deletes temporary devices and
requires available iOS and watchOS runtimes; omit it for the host Formula test.

For ordinary development, build directly with `scripts/build-release.sh` as
described in [installation](../Docs/installation.md).

## Future homebrew/core submission

Keep the formula buildable from versioned source, retain the functional test,
and keep build requirements separate from per-command runtime requirements.
Homebrew can build from source where a matching bottle is unavailable and the
host can run the required Xcode.
Acceptance into `homebrew/core` still requires review against its current
platform, dependency, license, and maintenance requirements.
