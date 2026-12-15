# Orbit 1.1 plan

## Existing architecture (1.0)

`GameLibraryManager` owns games, sessions and settings and saves through `PersistenceManager` (versioned JSON, backups). `LaunchService` starts a profile, `SessionManager` and `GameTracker` turn processes into sessions, `ControllerManager` and `FocusCoordinator` drive navigation. 20 tests.

## Files to change

Models, PersistenceManager, GameLibraryManager, LaunchService, GameTracker, SessionManager, ControllerManager, AppModel, and the library, detail, editor, settings and overlay views.

## New files

- `Discovery/`: VDF parser, Steam, Ryujinx, nxnative and CrossOver readers, candidate matching and import
- `Artwork/`: local art, SteamGridDB, Steam store metadata, Keychain
- `Saves/`: save location, backup, verification, restore
- Views for finding games, picking artwork and managing saves

## Compatibility

- New data fields are optional, so 1.0 files load unchanged. Files move to schema 2, after a backup that is never pruned. 1.0 opens schema 2 read-only.
- Steam and Ryujinx totals include time Orbit tracked itself, so tracked time is subtracted on import.
- Steam games are not child processes of Orbit. They are found by their install folder, and waiting is allowed before anything appears.
- L/R now switch platforms on the library screen and tabs elsewhere.

## Order

1.1.1 discovery, 1.1.2 historical data and Steam, 1.1.3 unified library, 1.1.4 artwork, 1.1.5 saves, 1.1.6 CrossOver.

## Not yet verified

- Launching a real Steam game and its process tree
- CrossOver paths, launch and process names (not installed on the development Mac)
- SteamGridDB with a real API key
- Restoring over a real save (covered by tests on sample files)
