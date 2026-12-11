# Nodi

A small desktop fox that shows Claude Code permission prompts in a speech bubble, so you can allow or deny them without switching windows. macOS only.

[한국어](README.ko.md)

<img src="docs/screenshot.png" width="449" alt="A fox showing a Claude Code permission prompt with Deny, Add note, Allow and Always allow buttons">

## Features

- A speech bubble with **Deny**, **Add note** (deny with a message to Claude), **Always allow** (applies exactly the scope Claude Code suggested, shown on the button) and **Allow**. No keyboard shortcuts, so nothing is approved by accident.
- Commands such as `rm`, `sudo` or `git push`, and paths such as `.env` or settings files, get a red border and a warning. This is only a hint; nothing is blocked automatically.
- Several pending requests can be browsed with ◀ ▶. The remaining time is shown.
- A short notice and sound when Claude finishes its work.
- A fox with 14 animations: idle, sleep, mouse following, drag and more.
- Connect individual project folders, or all sessions, from a window in the app.
- Bubble and windows follow the system language (English or Korean). The menu is in English.

## Safety

- **Nothing is ever allowed automatically.** Only your click sends an answer.
- If the app is not running, cannot be reached, or you do not answer within about 2 minutes, Claude Code shows its usual terminal prompt.
- Communication stays on your computer (`127.0.0.1`, port 47821). The app and the hook verify each other with a per-launch secret that only your user account can read; the secret itself is never sent.
- **Limitation:** Nodi cannot stop a malicious program that is already running with your own user permissions.

## Requirements

- macOS 13 or later
- Claude Code
- `/usr/bin/python3`
- Xcode Command Line Tools (`xcode-select --install`), which also provides `python3`

## Install

```sh
git clone https://github.com/minjinlee-dev/nodi.git
cd nodi
./build.sh
```

1. Double-click `build/Nodi.app`. You may move it to Applications. There is no Dock icon; the fox appears at the bottom right and an icon appears in the menu bar.
2. Open the menu (menu bar icon, or right-click the fox) and choose **Manage Connections…**.
3. Click **Add Folder** and pick a project folder, or check **Turn on for all Claude Code sessions**.
4. Start a new Claude Code session. Permission prompts now appear in Nodi.

Nodi adds only its own hook entries (`PermissionRequest` and `Stop`) to `.claude/settings.local.json` in the folder, or to `~/.claude/settings.json` for all sessions. The previous file is kept next to it as `.nodi-backup`. A broken settings file is left untouched. The hook script is copied to `~/Library/Application Support/Nodi/`.

## Turn off or uninstall

1. In **Manage Connections…**, select each folder and click **Disconnect**, and uncheck **Turn on for all Claude Code sessions**.
2. Turn off **Start at Login** if you enabled it, then choose **Quit Nodi**.
3. Delete `Nodi.app` and `~/Library/Application Support/Nodi/`.
4. Optionally delete the `.nodi-backup` files.

## Limitations

- Claude Code only. Permission prompts in the claude.ai chat app are not captured.
- macOS only.
- The app is signed ad hoc for your own machine and is not notarized, so build it yourself.
- The reason sent to Claude when you deny a request is written in Korean.

## Development

Hold **Option** while opening the menu to see **Motion Test**. Animations are configured in `Nodi_Assets/config/animations.json`. Run `build/Nodi.app/Contents/MacOS/Nodi --selftest` to check the animation rules without a window.

## License

[MIT](LICENSE). See [CREDITS.md](CREDITS.md) for artwork.

Nodi is an independent project and is not affiliated with or endorsed by Anthropic.
