# Contributing to BetterDock

Thanks for your interest in improving BetterDock. Bug reports, fixes, features and documentation are all welcome.

## Reporting issues

Open an issue at https://github.com/Henriqueprodr/BetterDock/issues. Helpful reports include:

- macOS version and Mac model
- BetterDock version (BetterDock → About BetterDock)
- Steps to reproduce
- A diagnostic bundle: Settings → Feedback builds one, reveals it in Finder and opens a pre-filled issue.

Security problems: please use [private vulnerability reporting](SECURITY.md) instead.

If the bug also happens in upstream [Docky](https://github.com/josejuanqm/docky), consider reporting it there too.

## Development setup

1. Fork and clone the repository.
2. Open `Docky.xcodeproj` in Xcode 26 or later and run the **Docky** scheme, or run `scripts/build.sh`.
3. Builds are signed ad hoc by default. To sign with your own team, copy `Config/Signing.local.xcconfig.example` to `Config/Signing.local.xcconfig` (gitignored).

The target, scheme and Swift module are still called `Docky` (inherited from upstream); the product is `BetterDock.app`.
The project uses Xcode's file-system-synchronized groups, so new files under `Docky/` are picked up without editing the project.

Useful while developing:
- `BETTERDOCK_DATA_DIR=/tmp/bd-test open -n build/.../BetterDock.app` runs against a throwaway data folder.
- `BetterDock.app/Contents/MacOS/BetterDock ctl selftest` runs the built-in checks (classifier rules, schedules, mode files, templates, icon cache). Add `--claude` or `--models` to include the Claude and Apple Intelligence checks.
- Identifiers (bundle id, data folder, URL scheme, keychain services, log subsystem) all live in `Docky/Services/AppIdentity.swift`.

## Pull requests

- Branch off `main` and keep changes focused.
- Match the surrounding code style: AppKit + SwiftUI, explanatory comments only where the reasoning isn't obvious (for example the private-API calls in `Docky/Private/`).
- Make sure it builds and the self-test passes:

  ```sh
  xcodebuild -project Docky.xcodeproj -scheme Docky -configuration Debug \
    -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
  build/Build/Products/Debug/BetterDock.app/Contents/MacOS/BetterDock ctl selftest
  ```

- Describe what changed and why; add before/after screenshots for UI changes.
- Commit messages follow `type(scope): summary` (`feat(widgets): …`, `fix(modes): …`).

## Private APIs

BetterDock relies on private SkyLight / CoreGraphics Services and Accessibility SPI. When touching `Docky/Private/`, document why a call is needed and what breaks without it.

## License

By contributing, you agree that your contributions are licensed under the GNU General Public License v3.0, the same licence that covers the project.
