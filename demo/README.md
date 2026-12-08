# Demo data

`scripts/demo.sh` copies `demo/data/` to a temporary folder and launches a renamed copy of
BetterDock (`io.github.henriqueprodr.betterdock.demo`) against it with `BETTERDOCK_DATA_DIR`,
so screenshots and recordings never show anyone's real dock, modes, accounts or notifications.

- `data/` starts empty on purpose: on first launch BetterDock writes its starter modes
  (Writing, Building, Studying, Social, Admin, Break), which only use built-in or popular apps.
- `defaults.plist` (optional) is imported into the demo's preferences domain before launch.
- Pick a look after launch, e.g.
  `"$TMPDIR/betterdock-demo/BetterDock Demo.app/Contents/MacOS/BetterDock" ctl template apply ai-native`.

Don't sign the demo into Google or Claude; the widgets that need an account show their
signed-out state.
