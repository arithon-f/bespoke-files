<p align="center">
  <img src="images/icon.png" width="108" alt="">
</p>

<h1 align="center">Bespoke Files</h1>

<p align="center">
  A single-pane file manager for Mac.
</p>

<p align="center">
  <a href="https://github.com/arithon-f/bespoke-files/releases/latest"><strong>Download for Apple silicon</strong></a>
  &nbsp; · &nbsp; <a href="#installation">Installation</a>
  &nbsp; · &nbsp; <a href="#build-from-source">Build from source</a>
</p>

<p align="center"><sub>macOS 14 or later &nbsp; · &nbsp; English and Spanish &nbsp; · &nbsp; Swift, AppKit and SwiftUI &nbsp; · &nbsp; <a href="LICENSE">MIT License</a></sub></p>

![Bespoke Files in list view with tabs, a folder tree and a path bar](images/list.png)

## Why I built it

Bespoke Files is the file manager I built for myself. I couldn’t find one with quite the right combination of interface, features, and focus on single-pane browsing. So I made one.

As the name suggests, it’s bespoke. I built it around what I like and what I actually use, so I’m not planning to add many more features. I’ll keep fixing bugs as I find them or as you [report them](https://github.com/arithon-f/bespoke-files/issues). Please do!

I made this repository public because the app works too well to keep to myself. It felt like a waste not to share it with anyone who might want to use it or build on it.

> [!NOTE]
> I’m not a programmer. I vibe-coded this app. I use it every day, but I’ve only tested it on one Mac. Please keep backups of anything you can’t afford to lose.

## A different view for each folder

Open Downloads in a list, newest files first. Switch to a photography folder and browse large thumbnails. Go back to Downloads and the list is just as you left it.

Press **⌘J** to change the current folder. Choose **Use as Default** to apply that layout to folders without a custom view. You can always return an individual folder to the default.

<details>
<summary><strong>See the icon grid in the second dark palette</strong></summary>

![Bespoke Files in icon view with the sort order beside the item count](images/grid.png)

</details>

## Everyday details

- **Keep your place.** Drag files onto a tab, hover over a folder to open it, or use the path bar to jump back several levels. Reopen any of the last 20 closed tabs.
- **Find the right copy.** Filter search results by file type or date. The location column helps distinguish files that share a name.
- **Review transfers.** Follow copies and moves in the queue. When names collide, review the conflicts together and decide which versions to keep.
- **Bring storage together.** Browse local disks, iCloud Drive, Google Drive for desktop and mounted SMB shares. If you use Synology Download Station, you can send downloads to your NAS.
- **Make it yours.** Choose a dark palette, accent color, font and sidebar spacing. Give favorite locations their own names, symbols and colors.

## Installation

1. Download **Bespoke-Files-1.0-arm64.zip** from the [1.0 release](https://github.com/arithon-f/bespoke-files/releases/tag/v1.0).
2. Unzip it and move **Bespoke Files.app** to your Applications folder.
3. Open the app. You can try it alongside Finder before deciding whether to enable Finder integration.

> [!IMPORTANT]
> The download is ad hoc signed and has not been notarized by Apple. macOS may block it on first launch. See [Apple’s guide to opening downloaded apps](https://support.apple.com/en-us/102445) or build from source below. The release includes a SHA-256 checksum.

**Tested on one Apple silicon Mac running macOS 27.3.** The deployment target is macOS 14. Earlier supported systems and other hardware configurations have not been tested.

Finder integration is optional. It can change which app opens folders, and some features request Accessibility or Automation access. You can review those choices in Settings. Google Drive requires Google Drive for desktop.

## Keyboard shortcuts

| Action | Shortcut |
| --- | --- |
| Preview the selection with Quick Look | Space |
| Open a tab | ⌘T |
| Reopen a closed tab | ⇧⌘T |
| Go to a folder by path | ⇧⌘G |
| Create a folder from the selection | ⌃⌘N |
| Show or hide hidden files | ⇧⌘. |
| Change the current folder’s view | ⌘J |

## Build from source

On an Apple silicon Mac with the Xcode Command Line Tools installed, run the following in Terminal.

```sh
git clone https://github.com/arithon-f/bespoke-files.git
cd bespoke-files
FIRMA=- ./build.sh
open "$HOME/Builds/bespoke-files/Bespoke Files.app"
```

The build uses `swiftc` directly. There are no package dependencies. Omit `FIRMA=-` to sign with an Apple Development identity in your keychain.

<details>
<summary><strong>Running the tests</strong></summary>

Run `./pruebas.sh interfaz lista ventanas` for the interface tests or `./pruebas.sh` for the full suite. The full suite mounts temporary disk images and exercises the macOS Trash with test files. Build and test artifacts live under `~/Builds/bespoke-files/`.

</details>

## Reporting a problem

[Open an issue](https://github.com/arithon-f/bespoke-files/issues) with your macOS version, the storage type and the steps that reproduce the problem. Please remove personal paths, server addresses and account details from screenshots and logs.
