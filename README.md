<h1 align="center">TinyFind</h1>

<p align="center">
  <strong>Find any file or app on your Mac as fast as you can type.</strong><br>
  Press <kbd>⌥</kbd> <kbd>Space</kbd>, type a few letters, press <kbd>Return</kbd>.
</p>

<p align="center">
  <img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <img alt="No dependencies" src="https://img.shields.io/badge/dependencies-none-2ea44f">
  <img alt="No network code" src="https://img.shields.io/badge/network-none-2ea44f">
  <img alt="About 55 MB of memory" src="https://img.shields.io/badge/memory-~55%20MB-2563eb">
</p>

<p align="center">
  <img src="docs/images/hero.png" width="640" alt="TinyFind showing folders and files that match tax">
</p>

TinyFind is a small, native search bar for your files. It knows the name of every file in your
home folder and every app on your Mac, so results show up while you type, even with
hundreds of thousands of files. It forgives typos, and it skips the clutter you never want to see.

## Why TinyFind

- **Instant.** Each search takes under 20 ms over 650,000 files on an Apple silicon Mac.
  Results update with every key you press.
- **Forgiving.** A typo still finds the file: `resmue` finds `Resume.pdf`. Letters can skip
  ahead: `rdme` finds `README.md`.
- **Knows your folders.** Words can match folder names, too: `japan tokyo` finds
  `Japan Trip 2026/Tokyo skyline.jpg`.
- **Finds apps, too.** Apps in `/Applications` come first, so `cal` shows Calendar and
  Calculator before any file.
- **No clutter.** It skips hidden files, `node_modules`, build and cache folders, and anything
  your `.gitignore` files leave out.
- **Always up to date.** It follows file changes as they happen. When it starts, it catches up
  on what changed while it was closed, so it does not have to look through every folder again.
- **Light.** About 55 MB of memory while it waits in the background. It doesn't show a Dock icon or a
  menu bar item.
- **Private.** It contains no network code at all. It uses only Apple's own frameworks and has no
  third-party code. Your file list stays in one file on your Mac.
- **Small enough to read.** About 1,300 lines of Swift.

## Screenshots

<table>
  <tr>
    <td align="center"><img src="docs/images/apps.png" width="400" alt="Apps first for cal"><br><sub>Apps come first</sub></td>
    <td align="center"><img src="docs/images/typo.png" width="400" alt="resmue finds Resume"><br><sub>Typos still find the file</sub></td>
  </tr>
  <tr>
    <td align="center" colspan="2"><img src="docs/images/folders.png" width="400" alt="japan tokyo finds a photo in the Japan Trip folder"><br><sub>Words can match the folders a file is in</sub></td>
  </tr>
</table>

## How it compares

| | TinyFind | Spotlight | Tinycast |
| --- | :---: | :---: | :---: |
| Finds files by name as you type | ✅ | ✅ | ✅ once turned on in Settings |
| Finds apps | ✅ | ✅ | ✅ |
| Searches inside documents | – | ✅ | – |
| Skips dependency and build folders by default | ✅ | – | ✅ |
| Skips what your `.gitignore` files leave out | ✅ | – | |
| Needs Full Disk Access | – | – | ✅ for file search |
| Open source | ✅ | – | ✅ |
| Runs on | macOS 14+ | built in | macOS 26+ |

Use **Spotlight** to search inside documents, mail and the web. Use **Tinycast** for a full launcher
with commands and Raycast extensions. Use **TinyFind** to jump straight to a file by its name, fast,
without your projects' dependencies and build output in the way. It works well next to either of
them.

## Keys

| Key | Does |
| --- | --- |
| <kbd>⌥</kbd> <kbd>Space</kbd> | Open TinyFind from any app. Press it again to close it. |
| <kbd>↑</kbd> <kbd>↓</kbd> | Pick a result |
| <kbd>Return</kbd> | Open the file or app |
| <kbd>⌘</kbd> <kbd>Return</kbd> | Show it in Finder |
| <kbd>Esc</kbd> | Close TinyFind and go back to where you were |

## Install

TinyFind is built from source with the Xcode 26 command line tools (`xcode-select --install`).

```sh
git clone https://github.com/cktang88/tinyfind.git
cd tinyfind
./build.sh
mv TinyFind.app /Applications/
open /Applications/TinyFind.app
```

The first time, macOS asks whether TinyFind may read your Documents, Desktop and Downloads
folders. Say yes, so it can list the files there. The first full look through your home folder
takes a few seconds. After that TinyFind loads its saved list in about a quarter of a second.

To start TinyFind when you log in, add it in **System Settings → General → Login Items**.

<details>
<summary>Keep macOS from asking again after each rebuild</summary>

macOS remembers folder permissions per signed app. `build.sh` signs with a code-signing
certificate named **TinyFind Local Signing** if your keychain has one, so permissions stay across
rebuilds. Make one in **Keychain Access → Certificate Assistant → Create a Certificate**: give it
that name, and set Certificate Type to **Code Signing**. Without it, each build is signed ad hoc
and macOS asks again.
</details>

## How it works

- TinyFind keeps the name of every file in memory: one list of names plus about 32 bytes per
  file. A search checks every name on all CPU cores at once.
- The list is saved to `~/Library/Application Support/TinyFind/index.bin`. macOS keeps a history
  of file changes, so on the next start TinyFind replays only what changed since the save.
- If macOS loses track of changes (on a very busy disk), TinyFind checks each folder's modified
  time and lists again only the folders that changed.
- Results rank exact matches first, then matches at the start of a word, then folder matches,
  then loose and typo matches. Ties go to the most recently changed file.

## Development

```sh
swift build -c release && .build/release/fscheck         # checks search, ranking, saving and updates
MallocLargeCache=0 .build/release/fsbench readme "package json"   # speed and memory on your own files
TinyFind.app/Contents/MacOS/TinyFind --self-test         # opens, types in and hides the real panel 20 times
```

What it skips is listed at the top of `Sources/SearchCore/Crawl.swift`.
