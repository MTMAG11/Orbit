<img src="docs/icon.png" width="96" alt="Orbit icon">

# Orbit

A Mac game library, launcher and playtime tracker for Steam, Epic Games, GOG, Battle.net, Gaijin, Ryujinx, `nxnative` ports, Mac games and CrossOver.

## Install

Orbit was called Nexus in version 1.3. I renamed it because I'm using the name Nexus for another project. It copies your library over the first time it opens.

Needs macOS 15 or later, on Apple silicon or Intel.

1. Download the zip from this repository's **Releases** page and open it.
2. Drag **Orbit** to Applications and open it. macOS will block it, because it is not registered with Apple.
3. Open **System Settings → Privacy & Security**, scroll down and press **Open Anyway**. This is needed once.
4. Orbit shows what it found on your Mac. Switch off any source you don't want and press **Add to Library**.

## How to use it

After setup, **Find Games** adds anything new. Nothing is added on its own.

1. Open **Orbit** from Applications (or Spotlight: ⌘Space, type "Orbit").
2. Pick a game and press **Play**. A small check screen shows your controller and Steam; press **Play** again.
3. Some `nxnative` ports open their own settings window first. Press Play **there**. Orbit starts the timer when the game itself starts.
4. Quit the game as usual. The time is saved.

### Where games are found

| Source | What Orbit reads |
|---|---|
| Steam | The Steam app's library, playtime and artwork |
| Epic Games | The Epic launcher's list of installed games |
| GOG | The info file GOG puts inside each game |
| Battle.net, Gaijin | Their games among your installed apps |
| Ryujinx | Its game folders and playtime |
| `nxnative` | Ports in Applications, a `Games` folder, or a folder you add |
| CrossOver | Windows programs in its bottles (off to start with) |

Ubisoft Connect and Xbox have no Mac app; their Windows versions can be run in CrossOver. Games streamed from GeForce NOW are not on the Mac, so only the GeForce NOW app itself can be added. Choose sources in **Settings → Game Sources**.

### Automatic tracking

While Orbit is running, a library game is timed however you start it: from Orbit, the Dock, Finder or Steam. You can close the window; Orbit keeps running. Turn on **Settings → Playtime → Open Orbit at login** so you never have to think about it.

Time is not counted while another app is in front, while the screen is locked, or after 5 minutes with no key, mouse or controller input (the whole quiet stretch is removed). A short pause with the game in front still counts. All three can be changed in Settings.

Games started in Ryujinx's own window can't be told apart while running; their time arrives from Ryujinx afterwards. Nothing can be recorded while Orbit is quit.

### Controls

| | Controller (PS5 / Switch Pro) | Keyboard | Mouse |
|---|---|---|---|
| Move | D-pad or left stick | Arrows | |
| Play / select | ✕ / A | Return | Click a card twice, or **Play** |
| Game details | □ / Y | I | **Details** |
| Back | ○ / B | Esc | |
| Switch platform (library) or tab | L / R | [ and ] | Click it |
| Collections | Move left to the sidebar | Arrows | Click one |
| Edit a collection | □ / Y on it | I on it | Right-click it |
| Favorite | △ / X | F | **Favorite** |
| Settings | Options / + | ⌘, | |

### Collections and sorting

The sidebar holds **All Games**, **Favorites** and your own collections, such as Backlog or Finished.

- **Create:** **New Collection**. Pick a ready-made name or type one, choose an icon, tick games, **Save**.
- **Add games:** edit the collection to tick several at once, use a game's **Collections** panel, or right-click a card.
- **Rename, reorder, delete:** edit the collection. Deleting one never deletes games or playtime.
- **Sort:** the menu at the top right: My Order, Alphabetical, Most Played, Recently Played, Recently Added, Favorites First.

A game can be in any number of collections. Platform filters, search and sorting work inside each one.

### Common things

- **Find installed games:** **Find Games** (⇧⌘F). Imports playtime from Ryujinx and Steam too. Steam games come from the Steam app's own files on this Mac, so there is nothing to sign in to in Orbit; unplayed ones are listed unticked. Missing a Mac game? **Show Other Apps** lists the rest, unticked, or use **Add Folder…**.
- **Add a game by hand:** **Add Game** (⌘N). Mac app, Ryujinx ROM, Steam app or CrossOver program. Needs keyboard and mouse.
- **Add a mod:** open the game's details, **Add Profile…**, then add its environment variables.
- **Cover art:** fetched automatically, from Steam for Steam games and Nintendo's site for Switch games. Change it with **Artwork…**. A SteamGridDB key in Settings adds more choices.
- **Fill the screen:** double-click empty space at the top.
- **Back up a save:** game details → **Saves**. Close the game first. **Restore…** backs up the current save before replacing it, and a restore cut short is undone the next time Orbit opens.
- **CrossOver game not timed:** **Edit…** and enter the name of the game's own `.exe` under "Game process".
- **Hours from before Orbit:** game details → **Add Past Playtime…**.
- **Fix a wrong session:** game details → **Correct** next to it.
- **Undo a removal or restore a backup:** Settings.

## Data

Everything is in `~/Library/Application Support/Orbit/`, including save backups in `SaveBackups/`. To keep it somewhere else, put that folder's path in a file there named `location.txt`. The SteamGridDB key is kept in the Keychain.

Orbit goes online only for artwork and game details: the Steam store and image server, Nintendo's site search (sends the game's title), and SteamGridDB (with your key). Turn off automatic filling in Settings.

## Known limitations

- Away time cannot detect a pause while you are still using the game's menus or sitting within the idle limit.
- Tracking outside Orbit has not been tried with a real game or controller.
- CrossOver support has not been tried on a real CrossOver installation.
- Epic, Battle.net and Gaijin support is built from how those launchers store games, and has not been tried with a real installed game.
- Save restore has been tested with made-up saves, including failures, not by loading a restored save in a game.
- Saves reached through links are refused.
- Mac games are recognised by their category or engine; some need **Show Other Apps**.

More in the [design notes](docs/ARCHITECTURE.md#limitations).

## Build

Open `Orbit.xcodeproj` in Xcode and press Run, or:

```bash
xcodebuild -project Orbit.xcodeproj -scheme Orbit -derivedDataPath build test
```

No team or special permissions are needed. The app is not sandboxed. Deployment target: macOS 15. Design notes: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
