# Nexus 1.2 plan

Reliability fixes, custom collections and sorting. Work happens on `v1.2-development`; `main` stays at 1.1.1.

## Problems found in 1.1.1

| Area | Problem |
|---|---|
| Playtime | Tracked time is matched to imports by exact launch target, so a second ROM path or a removed profile counts twice |
| Playtime | Refreshing a total subtracts corrected session lengths, which undoes corrections |
| Ryujinx | Only one playtime key and date style are reliably read |
| Steam | A process with "crash" anywhere in its name is ignored, including real games |
| CrossOver | `mygame.exe` matches `game.exe`; wrapper processes that name the game count as the game |
| Saves | A restore interrupted by a quit or crash is never finished or undone |
| Saves | The file list is read when the screen opens, so it can be stale at backup time |
| Saves | Unreadable folders can be skipped silently; links are not handled |
| Saves | A restore removes user slots that the backup never contained |
| Saves | Backups filed under a game's internal ID vanish once its title ID is known |

## Changes

| Step | Files |
|---|---|
| Ryujinx parsing and playtime identity | `RyujinxService`, new `Library/PlaytimeIdentity`, `Models`, `GameLibraryManager`, `SessionManager`, `SteamService` |
| Mac discovery | `GameDiscovery`, `DiscoverView`, settings |
| CrossOver | `CrossOverService`, `GameTracker`, `LaunchService`, `EditorSheet` |
| Saves | `SaveBackupManager`, `SaveLocator`, `SavePanel`, `AppModel` |
| Collections | new `Library/Collections`, `PersistenceManager`, sidebar and editor views, `AppModel`, controller input |
| Sorting | `LibraryFilter`, settings, `LibraryView` |

## Data

- Collections go in a new `collections.json`, so existing files keep their format.
- New fields (`PlaySession.identity` and `account`, `LaunchProfile.processName`, new settings) are optional. The schema stays at 2.
- The 1.1 "show" setting maps to the new sort order or the Favorites section.

## Status

All changes above are implemented and unit tested. The sidebar, collection editor, keyboard navigation, detail panels, save backup and Mac app listing were checked on a copy of a real library.

Not verified: a game controller, CrossOver, launching and tracking a real game with this build, and restoring a real save.
