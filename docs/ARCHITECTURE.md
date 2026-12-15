# Orbit: design notes

A native macOS launcher and playtime tracker. SwiftUI and AppKit, no third-party dependencies, macOS 15 or later.

## Structure

```
Orbit/
  App/          Entry point and app state (navigation, selection, input)
  Models/       Games, launch profiles, sessions, settings
  Persistence/  JSON storage, backups, artwork
  Library/      Library operations, collections, sorting, playtime identity
  Launching/    Validation, environment, launching
  Sessions/     Process tracking, sessions, statistics
  Discovery/    Steam, Ryujinx, nxnative, other launcher and CrossOver readers, import matching
  Artwork/      Local art, SteamGridDB, store details, Keychain
  Saves/        Save location, backup, verification, restore
  Controllers/  Controller input, focus navigation, connection type
  System/       Bluetooth audio and Steam
  Views/        Interface
OrbitTests/
```

## Data

Stored in `~/Library/Application Support/Orbit/`, or the folder named in `location.txt` there. Each JSON file is wrapped as `{ "schemaVersion": 3, "data": ... }`. A new library starts empty.

- Writes are atomic, happen on every change, and run on one serial queue.
- Backups are made before changes (20 kept) and once a day (14 kept).
- A damaged file is set aside and the newest good backup restored.
- A file from a newer schema version is opened read-only.
- Versions 2 and 3 only add optional fields and cases. Older files are backed up (never pruned), then rewritten.
- Removing a game only hides it. Play history is kept.
- Imported time and corrections are separate records. Tracked sessions are not rewritten.

A game has one or more launch profiles. Each profile is its own card, with its own statistics.

### Collections

`collections.json` holds an ordered list of collections, each with an ID, name, icon and game IDs. Membership is by game, so it covers every profile. Removed games keep their place and reappear if restored. A removed game found again at another path rejoins its old record when the title ID matches. Deleting a collection changes nothing else.

The sidebar choice and sort order are settings. The 1.1 "show" setting is read once: Favorites becomes the sidebar choice, the rest become the sort order.

## Launching

Both Mac apps and Ryujinx ROMs are opened with `NSWorkspace.openApplication` as a new instance. Compared with running `open -W`, this returns the process ID.

A launched app inherits the caller's environment, so Orbit removes `DM_*` and profile-defined variables from its own environment first, then passes only the chosen profile's enabled variables. Values are never passed through a shell.

## Discovery and import

Scans only read. Entries are matched by app path plus mod folders, Switch title ID, Steam app ID, or bottle plus program, so scanning again adds nothing.

Mac apps in `/Applications`, `~/Applications` and chosen folders (three levels) are offered when their category is a game or their bundle shows a game engine (Unity, Unreal, Godot, LÖVE, GameMaker, FNA, MonoGame) or the Steam library. An option lists all other non-Apple apps too. Mac apps are never ticked in advance.

Imported totals are time adjustments tagged with their source and account, never sessions. There is one per platform game, and a new import replaces it. Totals are refreshed when Orbit becomes active.

Steam and Ryujinx also count the time Orbit tracked, so it is subtracted. Sessions are matched by platform game (Steam app ID, or title ID with updates and add-ons folded into the base game), recorded on each new session, so other ROM paths, other profiles and removed profiles count once. Sessions under another Steam account are not subtracted. Corrections made in Orbit are not subtracted either, so they survive a refresh.

Ryujinx metadata is read from `timespan_played`, `time_played` or `TimePlayed` and `last_played_utc` or `last_played`, in any case, as numbers, text or time spans. Unusable values count as nothing.

## Other launchers

Epic games come from the launcher's `Manifests/*.item` files and are opened with its `com.epicgames.launcher://` link; processes under the install folder are timed. GOG games carry `goggame-<id>.info`. Battle.net and Gaijin games are told apart by bundle identifier. These three stores' games are ordinary apps and are launched as such. Launchers and emulators are listed separately and never imported unless ticked. A source switched off is left out of Find Games.

## Steam and CrossOver

Steam games are opened with `steam://run/<id>` without bringing Steam forward, starting it silently if it is closed. Games not installed are listed from the account's playtime and from the artwork Steam caches for its library. Only processes running from the game's install folder count. Orbit waits up to five minutes for one, and allows ten seconds for a launcher to hand over.

CrossOver programs are started with its `wine` tool. The process timed is the one whose first `.exe` argument is the game, or the name set on the profile. Wine's own processes and wrappers that only mention the game do not count. Installers, uninstallers and helpers are left out of discovery, and launchers are marked.

## Saves

- `nxnative`: every `save*` folder for the title, so all user slots. Backup folders and locks are left alone.
- Ryujinx: the numbered folders whose `ExtraData` names the title.
- Anything else: a folder the user chooses.

Backups are zip files with a manifest of SHA-256 hashes, extracted and checked after writing. They are never pruned.

A restore:

1. Checks the game and emulator are closed, then verifies the archive.
2. Backs up the current save.
3. Copies the new files into a hidden folder beside the save.
4. Writes `SaveBackups/restore-journal.json`.
5. Swaps files by renaming, then removes the journal.

A failure rolls back at once. A quit or crash leaves the journal, and the next launch rolls back once the game is closed. Until then no other backup or restore runs. Linked and unreadable files are refused. An `nxnative` user slot that the backup never held is left alone.

## Artwork

Only empty slots are filled. Order: Steam's local cache, Steam's image server, SteamGridDB (needs a key), then Nintendo's site search for Switch games. Online matches need the same title.

Steam games that are not installed are listed from the account's playtime, with names read from `appcache/appinfo.vdf`.

## Playtime

### Games started elsewhere

Every three seconds, while nothing is being tracked, the app in front and its parent processes are compared with the library: Mac and `nxnative` apps by bundle path (only `dmhost` for `nxnative`, with `DM_ROMFS_OVERLAY` telling mods apart), Steam by install folder, Ryujinx by the ROM on its command line, CrossOver by program name. Ambiguous matches are ignored. A game seen within a minute of starting is counted from its start, otherwise from when it was seen.

### Time away

Each second of a running game is dropped if another ordinary app or the lock screen is in front (not for CrossOver), or if there has been no input for the idle limit, in which case the whole quiet stretch is dropped. While a controller is connected but has not been heard from during the session, the idle rule is off, so a failure to receive controller input cannot erase play. The dropped time is stored as `idleSeconds` and still subtracted from Steam and Ryujinx totals, so it does not return through an import.

Steam and Ryujinx totals are added for library games that have none yet, unless the user deleted that total.

### Sessions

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
- CrossOver support has not been run against a real CrossOver installation. Its process names are assumed from how Wine behaves.
- A running Wine process of any kind blocks CrossOver save backups.
- Restoring has not been verified by loading a restored save in a real game.
- A save restore is not protected against a game started during the final renames.
- A collection editor needs a keyboard to type a custom name.
- Sessions recorded before 1.2 are matched through the profile they belong to.
- Nothing is tracked while Orbit is quit, and only one game at a time.
- Ryujinx games started from its own window are counted from Ryujinx's total, including pauses.
- Controller input while another app is in front has not been verified with a controller.
- If Orbit is closed when a game ends, the session can be up to 30 seconds short.
- With two identical controllers, the connection type may not be shown.
- Mods share the game's save folder. `nxnative` user slots separate them only if a different user is chosen.
- No App Sandbox: a sandboxed app cannot pass arguments or variables to other apps.
