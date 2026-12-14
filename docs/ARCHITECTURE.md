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
  Discovery/    Steam, Ryujinx, nxnative and CrossOver readers, import matching
  Artwork/      Local art, SteamGridDB, store details, Keychain
  Saves/        Save location, backup, verification, restore
  Controllers/  Controller input, focus navigation, connection type
  System/       Bluetooth audio and Steam
  Views/        Interface
NexusTests/
```

## Data

Stored in `~/Switch Jailbreak/LauncherData/`. Each JSON file is wrapped as `{ "schemaVersion": 2, "data": ... }`.

- Writes are atomic, happen on every change, and run on one serial queue.
- Backups are made before changes (20 kept) and once a day (14 kept).
- A damaged file is set aside and the newest good backup restored.
- A file from a newer schema version is opened read-only.
- Version 2 only adds optional fields. Version 1 files are backed up (never pruned), then rewritten.
- Removing a game only hides it. Play history is kept.
- Imported time and corrections are separate records. Tracked sessions are not rewritten.

A game has one or more launch profiles. Each profile is its own card, with its own statistics.

## Launching

Both Mac apps and Ryujinx ROMs are opened with `NSWorkspace.openApplication` as a new instance. Compared with running `open -W`, this returns the process ID.

A launched app inherits the caller's environment, so Nexus removes `DM_*` and profile-defined variables from its own environment first, then passes only the chosen profile's enabled variables. Values are never passed through a shell.

## Discovery and import

Scans only read. Entries are matched by app path plus mod folders, Switch title ID, Steam app ID, or bottle plus program, so scanning again adds nothing.

Imported totals are time adjustments tagged with their source and account, never sessions. A new import replaces the old one. Time Nexus tracked itself is subtracted, because Steam and Ryujinx count it too. Totals are refreshed when Nexus becomes active.

## Steam and CrossOver

Steam games are opened with `steam://run/<id>`. Only processes running from the game's install folder count. Nexus waits up to five minutes for one, and allows ten seconds for a launcher to hand over.

CrossOver programs are started with its `wine` tool and recognised by the program name in their command line.

## Saves

- `nxnative`: every `save*` folder for the title, so all user slots. Backup folders and locks are left alone.
- Ryujinx: the numbered folders whose `ExtraData` names the title.
- Anything else: a folder the user chooses.

Backups are zip files with a manifest of SHA-256 hashes, extracted and checked after writing. Restore checks the archive again, backs up the current save, and puts the old files back if anything fails.

## Artwork

Only empty slots are filled. Order: Steam's local cache, Steam's image server, SteamGridDB (needs a key), then Nintendo's site search for Switch games. Online matches need the same title.

Steam games that are not installed are listed from the account's playtime, with names read from `appcache/appinfo.vdf`.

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
- A Steam game with its own launcher window counts the launcher's time.
- CrossOver support has not been run against a real CrossOver installation.
- Games started outside Nexus are not tracked.
- If Nexus is closed when a game ends, the session can be up to 30 seconds short.
- With two identical controllers, the connection type may not be shown.
- Mods share the game's save folder. `nxnative` user slots separate them only if a different user is chosen.
- No App Sandbox: a sandboxed app cannot pass arguments or variables to other apps.
