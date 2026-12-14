# Nexus: design notes

A native macOS launcher and playtime tracker. SwiftUI and AppKit, no third-party dependencies, macOS 15 or later.

## Structure

```
Nexus/
  App/          Entry point and app state (navigation, selection, input)
  Models/       Games, launch profiles, sessions, settings
  Persistence/  JSON storage, backups, artwork
  Library/      Library operations and first-run data
  Launching/    Validation, environment, launching
  Sessions/     Process tracking, sessions, statistics
  Controllers/  Controller input, focus navigation, connection type
  System/       Bluetooth audio and Steam
  Views/        Interface
NexusTests/
```

## Data

Stored in `~/Switch Jailbreak/LauncherData/`. Each JSON file is wrapped as `{ "schemaVersion": 1, "data": ... }`.

- Writes are atomic, happen on every change, and run on one serial queue.
- Backups are made before changes (20 kept) and once a day (14 kept).
- A damaged file is set aside and the newest good backup restored.
- A file from a newer schema version is opened read-only.
- Removing a game only hides it. Play history is kept.
- Imported time and corrections are separate records. Tracked sessions are not rewritten.

A game has one or more launch profiles. Each profile is its own card, with its own statistics.

## Launching

Both Mac apps and Ryujinx ROMs are opened with `NSWorkspace.openApplication` as a new instance. Compared with running `open -W`, this returns the process ID.

A launched app inherits the caller's environment, so Nexus removes `DM_*` and profile-defined variables from its own environment first, then passes only the chosen profile's enabled variables. Values are never passed through a shell.

## Playtime

- Processes are identified by PID and start time, so a reused PID is not mistaken for the game.
- Descendants of the launched process, and processes running from inside its bundle, are tracked.
- Exit and fork events come from kqueue. A scan every second finds anything they miss.
- `nxnative` opens a settings window and then starts `dmhost`. Only `dmhost` counts as play.
- Time asleep is excluded.
- A heartbeat is saved every 30 seconds. On restart, a running game is re-attached; otherwise the session ends at its last heartbeat.

## Controllers

SwiftUI focus does not follow game controllers on macOS, so controller and keyboard share a small focus system that moves to the nearest control on screen. GameController does not report USB or Bluetooth, which is read from IOKit instead.

## Limitations

- Adding and editing games needs a keyboard and mouse.
- Games started outside Nexus are not tracked.
- If Nexus is closed when a game ends, the session can be up to 30 seconds short.
- With two identical controllers, the connection type may not be shown.
- Stock and modded Breath of the Wild share save data.
- No App Sandbox: a sandboxed app cannot pass arguments or variables to other apps.
