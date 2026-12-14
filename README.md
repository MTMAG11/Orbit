# Nexus

A Mac game library, launcher and playtime tracker for `nxnative` ports, Ryujinx, Steam, Mac games and CrossOver.

## How to use it

The first time, open **Find Games**, tick what you want and press **Import**. Nothing is added on its own.

1. Open **Nexus** from Applications (or Spotlight: ⌘Space, type "Nexus").
2. Pick a game and press **Play**. A small check screen shows your controller and Steam; press **Play** again.
3. For Breath of the Wild, the game's own settings window opens. Press Play **there**. Nexus starts the timer when the game itself starts.
4. Quit the game as usual. The time is saved.

### Automatic tracking

While Nexus is running, a library game is timed however you start it: from Nexus, the Dock, Finder or Steam. You can close the window; Nexus keeps running. Turn on **Settings → Playtime → Open Nexus at login** so you never have to think about it.

Time is not counted while another app is in front, while the screen is locked, or after 5 minutes with no key, mouse or controller input (the whole quiet stretch is removed). A short pause with the game in front still counts. All three can be changed in Settings.

Games started in Ryujinx's own window can't be told apart while running; their time arrives from Ryujinx afterwards. Nothing can be recorded while Nexus is quit.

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

- **Find installed games:** **Find Games** (⇧⌘F). Imports playtime from Ryujinx and Steam too. Steam games come from the Steam app's own files on this Mac, so there is nothing to sign in to in Nexus; unplayed ones are listed unticked. Missing a Mac game? **Show Other Apps** lists the rest, unticked, or use **Add Folder…**.
- **Add a game by hand:** **Add Game** (⌘N). Mac app, Ryujinx ROM, Steam app or CrossOver program. Needs keyboard and mouse.
- **Add a mod:** open the game's details, **Add Profile…**, then add its environment variables.
- **Cover art:** fetched automatically, from Steam for Steam games and Nintendo's site for Switch games. Change it with **Artwork…**. A SteamGridDB key in Settings adds more choices.
- **Fill the screen:** double-click empty space at the top.
- **Back up a save:** game details → **Saves**. Close the game first. **Restore…** backs up the current save before replacing it, and a restore cut short is undone the next time Nexus opens.
- **CrossOver game not timed:** **Edit…** and enter the name of the game's own `.exe` under "Game process".
- **Hours from before Nexus:** game details → **Add Past Playtime…**.
- **Fix a wrong session:** game details → **Correct** next to it.
- **Undo a removal or restore a backup:** Settings.

## Data

Everything is in `~/Switch Jailbreak/LauncherData/`, including save backups in `SaveBackups/`. The SteamGridDB key is kept in the Keychain.

Nexus goes online only for artwork and game details: the Steam store and image server, Nintendo's site search (sends the game's title), and SteamGridDB (with your key). Turn off automatic filling in Settings.

## Known limitations

- Away time cannot detect a pause while you are still using the game's menus or sitting within the idle limit.
- Tracking outside Nexus has not been tried with a real game or controller.
- CrossOver support has not been tried on a real CrossOver installation.
- Save restore has been tested with made-up saves, including failures, not by loading a restored save in a game.
- Saves reached through links are refused.
- Mac games are recognised by their category or engine; some need **Show Other Apps**.

More in the [design notes](docs/ARCHITECTURE.md#limitations).

## Build

Open `Nexus.xcodeproj` in Xcode and press Run, or:

```bash
xcodebuild -project Nexus.xcodeproj -scheme Nexus -derivedDataPath build test
```

No team or special permissions are needed. The app is not sandboxed. Deployment target: macOS 15. Design notes: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
