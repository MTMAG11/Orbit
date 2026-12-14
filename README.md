# Nexus

A Mac game launcher and playtime tracker for `nxnative` ports and Ryujinx.

## How to use it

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
| Switch tabs | L / R | | Click the tab |
| Settings | Options / + | ⌘, | |

### Common things

- **Add a game:** **Add Game** (⌘N). Choose a Mac app, or a Ryujinx ROM. Needs keyboard and mouse.
- **Add a mod:** open the game's details, **Add Profile…**, then add its environment variables.
- **Cover art:** **Edit…** and drag an image onto Cover or Hero background.
- **Hours from before Nexus:** game details → **Add Past Playtime…**.
- **Fix a wrong session:** game details → **Correct** next to it.
- **Undo a removal or restore a backup:** Settings.

## Data

Everything is in `~/Switch Jailbreak/LauncherData/`.

## Build

Open `Nexus.xcodeproj` in Xcode and press Run, or:

```bash
xcodebuild -project Nexus.xcodeproj -scheme Nexus -derivedDataPath build test
```

No team or special permissions are needed. The app is not sandboxed. Deployment target: macOS 15. Design notes: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
