# Notice

BetterDock is a modified version of [Docky](https://github.com/josejuanqm/docky),
Copyright (C) 2026 Jose Quintero.

Modifications Copyright (C) 2026 Henrique Rodrigues.

This program is free software: you can redistribute it and/or modify it under the
terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.
It is distributed WITHOUT ANY WARRANTY; see [LICENSE](LICENSE) for details.

BetterDock is an independent fork. It is not affiliated with or endorsed by the
upstream Docky project or its author.

## Summary of modifications
- Rebranded to BetterDock (bundle id `io.github.henriqueprodr.betterdock`), with a new
  app icon, data folder, URL scheme and CLI name; settings from upstream Docky and from
  earlier builds of this fork are imported on first launch.
- AI modes: workspaces that change the dock's apps, hold notifications and detect drift,
  classified on-device (rules, Apple Intelligence) or optionally with Claude through the
  user's own Claude Code sign-in.
- The Nudge engine: Google Calendar and Google Tasks widgets, reminders and nags.
- New widgets: Notes, World Clock, Quick Timer, Recent Downloads, Git Repo Status,
  Shortcuts, Quick Links; a shared widget card surface.
- `betterdock` command-line tool and MCP server; dock templates.
- Live icon cache, start-menu file search, reworked window previews, reveal easing curves,
  Finder/Trash toggles and fullscreen fixes.
- Removed upstream's update feed and signing key, sponsorship links, marketplace endpoint,
  demo media and the Snow Leopard icon theme.
