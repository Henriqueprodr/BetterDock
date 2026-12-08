# Homebrew cask

`betterdock.rb` is the cask for the `henriqueprodr/tap` tap.

1. Tag a release (`git tag v0.1.0 && git push origin v0.1.0`); the Release workflow uploads `BetterDock-<version>.zip` and `SHA256SUMS.txt`.
2. Copy `betterdock.rb` to `Casks/betterdock.rb` in github.com/Henriqueprodr/homebrew-tap, set `version` and replace `sha256 :no_check` with the zip's SHA-256.
3. `brew install --cask henriqueprodr/tap/betterdock` and check it launches.

The version's single source of truth is `MARKETING_VERSION` in `Docky.xcodeproj` (the Release workflow refuses a tag that doesn't match).
