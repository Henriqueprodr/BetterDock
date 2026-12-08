# Third-party notices

BetterDock is distributed under the GNU General Public License v3.0 (see [LICENSE](LICENSE)).
It includes or links the following components.

| Component | Source | Licence | Files |
|---|---|---|---|
| Docky (upstream project this is a fork of) | [github.com/josejuanqm/docky](https://github.com/josejuanqm/docky), © 2026 Jose Quintero | GPL-3.0 | the whole tree; see [NOTICE.md](NOTICE.md) |
| Sparkle | [github.com/sparkle-project/Sparkle](https://github.com/sparkle-project/Sparkle) (Swift Package, 2.x) | MIT-style, see [LICENSES/Sparkle-LICENSE.txt](LICENSES/Sparkle-LICENSE.txt) | linked into `BetterDock.app/Contents/Frameworks/Sparkle.framework` |
| MediaRemoteAdapter | [github.com/ungive/mediaremote-adapter](https://github.com/ungive/mediaremote-adapter), © 2025 Jonas van den Berg | BSD-3-Clause, see [LICENSES/mediaremote-adapter-BSD-3-Clause.txt](LICENSES/mediaremote-adapter-BSD-3-Clause.txt) | `Frameworks/MediaRemoteAdapter.framework` (prebuilt), `Docky/mediaremote-adapter.pl` |
| Nudge engine | [github.com/Henriqueprodr/Nudge](https://github.com/Henriqueprodr/Nudge), © 2026 Henrique Rodrigues | MIT, included here under GPL-3.0 | `Docky/Nudge/Core/` |

App icon and artwork in `design/icon/` and `Docky/Assets.xcassets/AppIcon.appiconset/` are original to BetterDock (GPL-3.0 with the rest of the repository).
No fonts, sounds or third-party images are bundled. The "Taskbar" theme (`BundledThemes/windows`) contains only a theme description, no artwork.
