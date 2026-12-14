# Nexus

A Mac game library, launcher and playtime tracker for `nxnative` ports, Ryujinx, Steam, Mac games and CrossOver.

## How to use it

The first time, open **Find Games**, tick what you want and press **Import**. Nothing is added on its own.

1. Open **Nexus** from Applications (or Spotlight: ⌘Space, type "Nexus").
2. Pick a game and press **Play**. A small check screen shows your controller and Steam; press **Play** again.
3. For Breath of the Wild, the game's own settings window opens. Press Play **there**. Nexus starts the timer when the game itself starts.
4. Quit the game as usual. The time is saved.

Keep Nexus open while you play. If you quit it, reopen it before the game ends so the rest is counted.

### Controls

| | Controller (PS5 / Switch Pro) | Keyboard | Mouse |
|---|---|---|---|
| Move | D-pad or left stick | Arrows | |
| Play / select | ✕ / A | Return | Click a card twice, or **Play** |
| Game details | □ / Y | I | **Details** |
| Back | ○ / B | Esc | |
| Switch platform (library) or tab | L / R | [ and ] | Click it |
| Favorite | △ / X | F | **Favorite** |
| Settings | Options / + | ⌘, | |

### Common things

- **Find installed games:** **Find Games** (⇧⌘F). Imports playtime from Ryujinx and Steam too.
- **Add a game by hand:** **Add Game** (⌘N). Mac app, Ryujinx ROM, Steam app or CrossOver program. Needs keyboard and mouse.
- **Add a mod:** open the game's details, **Add Profile…**, then add its environment variables.
- **Cover art:** fetched automatically, from Steam for Steam games and Nintendo's site for Switch games. Change it with **Artwork…**. A SteamGridDB key in Settings adds more choices.
- **Fill the screen:** double-click empty space at the top.
- **Back up a save:** game details → **Saves**. Close the game first. **Restore…** backs up the current save before replacing it.
- **Hours from before Nexus:** game details → **Add Past Playtime…**.
- **Fix a wrong session:** game details → **Correct** next to it.
- **Undo a removal or restore a backup:** Settings.

## Data

Everything is in `~/Switch Jailbreak/LauncherData/`, including save backups in `SaveBackups/`. The SteamGridDB key is kept in the Keychain.

Nexus goes online only for artwork and game details: the Steam store and image server, Nintendo's site search (sends the game's title), and SteamGridDB (with your key). Turn off automatic filling in Settings.

## Build

Open `Nexus.xcodeproj` in Xcode and press Run, or:

```bash
xcodebuild -project Nexus.xcodeproj -scheme Nexus -derivedDataPath build test
```

No team or special permissions are needed. The app is not sandboxed. Deployment target: macOS 15. Design notes: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
