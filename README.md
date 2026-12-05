<div align="center">

# 🔎 TinyFind

**Find any file or app on your Mac by name.**<br>
Press <kbd>⌘</kbd> <kbd>Space</kbd>, type, hit <kbd>Return</kbd>.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-native-F05138?logo=swift&logoColor=white)
![No dependencies](https://img.shields.io/badge/dependencies-none-brightgreen)
![MIT License](https://img.shields.io/badge/license-MIT-blue)

<img src="docs/images/hero.png" width="560" alt="TinyFind searching for tax">

</div>

## ✨ Features

- ⚡ **Fast.** Searches 650k files in under 20 ms.
- ✍️ **Typo-proof.** `resmue` finds `Resume.pdf`.
- 📁 **Folder-aware.** `japan tokyo` finds `Japan Trip/Tokyo skyline.jpg`.
- 🚀 **Apps first.** Launch apps from the same box.
- ☁️ **iCloud Drive too**, without downloading anything.
- 👀 **Quick Look.** <kbd>⌘</kbd> <kbd>Y</kbd> previews the selected file.
- 🖱️ **Drag and drop.** Drag a result into Finder to move it, or into any app.
- 🧠 **Learns.** Among similarly matching results, the ones you open often and recently rank higher.
- 🧹 **No clutter.** Skips hidden files, `node_modules`, build folders and `.gitignore` matches.
- 🪶 **Tiny.** About 1k lines of Swift and 55 MB of memory.
- 🔒 **Private.** No network code. No dependencies.

## 🤔 Why not Spotlight?

- 🙈 **It misses files.** People get [no results at all](https://forums.macrumors.com/threads/what-the-hell-is-up-with-spotlight.2469857/), even for an [exact file name](https://osxdaily.com/2025/11/03/spotlight-cant-find-local-files-on-mac-a-fix-workaround/). A [years-old bug](https://eclecticlight.co/2025/10/26/last-week-on-my-mac-why-spotlight-cant-find-some-files/) skips some text files.
- 🔥 **It slows your Mac.** Indexing can let [`mds_stores` and `mdworker` take over](https://eclecticlight.co/2022/12/08/spotlight-problems-mds_stores-and-mdworker-in-trouble/).
- 📡 **It phones home.** Your searches [get sent to Apple](https://www.apple.com/legal/privacy/data/en/siri-suggestions-search/) for web suggestions.
- 🚫 **It ignores your settings.** Files can [still show up after you turn them off](https://developer.apple.com/forums/thread/845516).

TinyFind keeps its own small index of file names. It never touches the network. You see just your files and apps.

<p align="center">
  <img src="docs/images/apps.png" width="400" alt="Apps first">
  <img src="docs/images/typo.png" width="400" alt="Typo still finds the file">
</p>

## 📦 Install

Turn off **Show Spotlight search** in System Settings → Keyboard → Keyboard Shortcuts → Spotlight to free up <kbd>⌘</kbd> <kbd>Space</kbd> for TinyFind.

```sh
brew install cktang88/tap/tinyfind
ln -sf $(brew --prefix)/opt/tinyfind/TinyFind.app /Applications/TinyFind.app
open /Applications/TinyFind.app
```

Homebrew builds it on your Mac, so it needs up-to-date Xcode command line tools (26 or newer). Or build it yourself:

```sh
git clone https://github.com/cktang88/tinyfind.git && cd tinyfind
./build.sh
mv TinyFind.app /Applications/ && open /Applications/TinyFind.app
```

- Allow access to Documents, Desktop and Downloads when macOS asks.
- Add TinyFind to **Login Items** to keep it running.

> [!TIP]
> If your keychain has a code-signing certificate named `TinyFind Local Signing`, `build.sh` uses it. Then macOS stops asking for folder access after each rebuild.

## ⌨️ Shortcuts

| Key | Action |
| --- | --- |
| <kbd>⌘</kbd> <kbd>Space</kbd> | Open or close |
| <kbd>↑</kbd> <kbd>↓</kbd> | Move selection |
| <kbd>Return</kbd> | Open |
| <kbd>⌘</kbd> <kbd>Return</kbd> | Show in Finder |
| <kbd>⌘</kbd> <kbd>Y</kbd> | Preview with Quick Look |
| <kbd>Esc</kbd> | Close |

To use <kbd>⌥</kbd> <kbd>Space</kbd> instead, run `defaults write local.tinyfind CommandSpace -bool false`, then quit and reopen TinyFind.

## 🔮 Described search (opt-in)

Remember what a file says but not its name? Get the small blink-8M model (31 MB, from Hugging Face) and turn on described search:

```sh
scripts/get-models.sh
defaults write local.tinyfind SmartSearch -bool true
```

Then start a search with <kbd>?</kbd> and describe the file:

```
?paper that mentions bitter lesson
```

TinyFind reads the start of each file on your Mac and ranks files by shared words and by meaning.

For better ranking, also convert LiquidAI's LFM2.5-ColBERT-350M to Core ML (downloads about 700 MB, needs [uv](https://docs.astral.sh/uv/)):

```sh
uv run --with torch --with transformers --with coremltools --with safetensors scripts/convert-colbert.py
```

TinyFind then reorders the best 50 files with it, and reads date words: **last week**, **last year**, **this year**, a year like **2025**, and **latest**. It starts reading when it opens and saves what it read, so later it reads only new and changed files. Files in git repos count by their path only. TinyFind itself never goes online: only the script downloads.

To pick the right file first more often, also convert LiquidAI's d1-2B decision model (downloads about 4 GB, writes 1.6 GB of 8-bit weights, needs macOS 15):

```sh
uv run --with torch --with torchvision --with transformers==5.23.0 --with coremltools==9.0 --with safetensors scripts/convert-d1.py
```

TinyFind then shows d1 the start of the best 5 files and orders them by its pick. On an M4 Pro this adds about 1 second to a search (up to 3 for long files), and TinyFind uses about 5 GB more memory once it has run.

## 🛠️ Development

```sh
swift build -c release && .build/release/fscheck   # run checks
.build/release/fsbench readme                      # measure speed and memory
.build/release/fseval firstpass ~/Library/Application\ Support/TinyFind/models dump.json queries.json  # described search eval
.build/release/fseval profile ~/Library/Application\ Support/TinyFind/models  # where a described search spends its time
```

## 📄 License

[MIT](LICENSE)
