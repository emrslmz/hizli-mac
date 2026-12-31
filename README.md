<p align="center"><img src="assets/icon.png" width="128" alt="HızlıMac icon"></p>
<h1 align="center">HızlıMac</h1>
<p align="center">A small menu bar app that shows what is weighing your Mac down, and helps fix it.<br><a href="README.tr.md">Türkçe</a></p>

<p align="center"><img src="assets/screenshot.png" width="360" alt="The HızlıMac panel, with sample data"></p>

*Hızlı* is Turkish for *fast*.

## What it does

<img src="assets/runner.png" width="128" align="right" alt="A laptop running with a lightning bolt behind it">

- **Shows the essentials.** Heat, fan, memory, free disk, and download and upload speed.
- **Shows live status in the menu bar.** You see CPU temperature, fan mode and memory use.
- **Controls the fans.** Pick Automatic or Full. Full switches back to Automatic when the Mac or its screen goes to sleep.
- **Cleans up with one button.** A progress bar while it works, then free disk and used memory before and after. It also stops idle Gradle and Kotlin processes.
- **Closes local servers.** It lists development servers with their port and folder, and says whether anything is connected.
- **Closes emulators.** Booted iOS simulators and running Android emulators.
- **Quits heavy apps.** The four apps using the most memory, including their child processes.
- **Switches graphics.** On Intel MacBook Pros with two GPUs, the gear menu can keep you on the cooler integrated one.

It has no tracking and makes no network connections. The interface is in English and Turkish.

## Install

You need macOS 14 or later.

### Download

1. Download `HizliMac.zip` from the [latest release](https://github.com/emrslmz/hizli-mac/releases/latest) and unzip it.
2. Move `HizliMac.app` to your Applications folder and open it.
3. macOS will block it the first time, because the app is not notarized by Apple. Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.

### Build it yourself

This avoids the macOS warning. You need the Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/emrslmz/hizli-mac.git
cd hizli-mac
./build.sh
open ~/Applications/HizliMac.app
```

### First launch

On Macs with fans, the app asks for your password once. It installs a small helper, because macOS only lets root control the fans. You can cancel, and everything except fan and graphics control still works.

## Compatibility

| | Intel | Apple silicon (M series) |
|---|---|---|
| Cleanup, memory, quitting apps | Yes | Yes |
| CPU temperature | Yes | Should work, not yet tested on a real Mac |
| Fan control | Yes | Experimental, not yet tested on a real Mac |
| Graphics switching | Macs with two GPUs | Not needed |

It was developed and tested on a 2019 16-inch MacBook Pro with macOS 15. If you have an M series Mac, please [open an issue](https://github.com/emrslmz/hizli-mac/issues) with your model and the output of this command:

```sh
/Applications/HizliMac.app/Contents/MacOS/HizliMac --scan
```

The output includes the names of your open apps, so remove any you don't want to share.

## What it deletes

It only deletes caches that can be recreated, and it skips a cache while its app is open. Files are deleted permanently, not moved to the Trash.

| Cache | Deleted |
|---|---|
| Xcode builds of deleted projects | Always |
| Homebrew downloads | Always |
| pip cache | Always |
| VS Code extension installers | Always |
| Chrome cache | Over 1 GB |
| npm cache | Less than 30 GB of free disk space |
| Gradle build cache | Less than 30 GB of free disk space |
| All Xcode builds | Less than 30 GB of free disk space |

The last three make your next build or install slower, so they are only offered when the disk is low, behind a second button that asks first. The daily cleanup never touches them, and it is off until you turn it on.

## The helper

The helper is about 100 lines of C in [`src/helper.c`](src/helper.c). It runs as root, but it only understands four fixed settings: fans automatic or full, and graphics automatic or integrated. It accepts no numbers, paths or commands. When it stops normally, it hands the fans back to Apple.

## Uninstall

Remove the helper first, then quit the app and delete it:

```sh
sudo sh /Applications/HizliMac.app/Contents/Resources/helper.sh uninstall
```

If you built it yourself, the app is in `~/Applications`.

## Development

```sh
./build.sh --universal --no-install                       # Intel + Apple silicon, in build/
build/HizliMac.app/Contents/MacOS/HizliMac --test         # checks the deletion rules in a temporary folder
build/HizliMac.app/Contents/MacOS/HizliMac --scan         # prints a report, deletes nothing
```

Issues and pull requests are welcome, especially from people with M series Macs.

## License

[MIT](LICENSE)
