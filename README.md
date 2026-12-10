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
- 🔒 **Private.** Never goes online, except to download the models when you turn on described search. No dependencies, apart from llama.cpp for d1's pick.

## 🤔 Why not Spotlight?

- 🙈 **It misses files.** People get [no results at all](https://forums.macrumors.com/threads/what-the-hell-is-up-with-spotlight.2469857/), even for an [exact file name](https://osxdaily.com/2025/11/03/spotlight-cant-find-local-files-on-mac-a-fix-workaround/). A [years-old bug](https://eclecticlight.co/2025/10/26/last-week-on-my-mac-why-spotlight-cant-find-some-files/) skips some text files.
- 🔥 **It slows your Mac.** Indexing can let [`mds_stores` and `mdworker` take over](https://eclecticlight.co/2022/12/08/spotlight-problems-mds_stores-and-mdworker-in-trouble/).
- 📡 **It phones home.** Your searches [get sent to Apple](https://www.apple.com/legal/privacy/data/en/siri-suggestions-search/) for web suggestions.
- 🚫 **It ignores your settings.** Files can [still show up after you turn them off](https://developer.apple.com/forums/thread/845516).

TinyFind keeps its own small index of file names. It never sends your searches anywhere. You see just your files and apps.

<p align="center">
  <img src="docs/images/apps.png" width="400" alt="Apps first">
  <img src="docs/images/typo.png" width="400" alt="Typo still finds the file">
</p>

## 📦 Install

Download [TinyFind.zip](https://github.com/cktang88/tinyfind/releases/latest/download/TinyFind.zip) from the [latest release](https://github.com/cktang88/tinyfind/releases/latest), unzip it, and move `TinyFind.app` to Applications. Or install it with Homebrew:

```sh
brew trust --cask cktang88/tap/tinyfind
brew install --cask cktang88/tap/tinyfind
```

TinyFind is not notarized by Apple, so macOS blocks the first open. Open System Settings → Privacy & Security and click **Open Anyway**. Then turn off **Show Spotlight search** in System Settings → Keyboard → Keyboard Shortcuts → Spotlight to free up <kbd>⌘</kbd> <kbd>Space</kbd> for TinyFind.

GitHub builds each release from its tag. To check that your zip came from this source:

```sh
gh attestation verify TinyFind.zip --repo cktang88/tinyfind
```

Or build it yourself:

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
| <kbd>Tab</kbd> | Switch between name and described search |
| <kbd>⌘</kbd> <kbd>,</kbd> | Settings |
| <kbd>Esc</kbd> | Close |

TinyFind also has a menu bar icon with Open, Settings and Quit. To use <kbd>⌥</kbd> <kbd>Space</kbd> instead, turn off **Open with ⌘Space** in Settings, then quit and reopen TinyFind.

## 🔮 Described search (opt-in)

Remember what a file says but not its name? Turn on **Described search** in Settings. TinyFind downloads two models from Hugging Face (743 MB), each checked against a pinned SHA-256: minishlab's blink-8M and LiquidAI's [LFM2.5-ColBERT-350M](https://huggingface.co/LiquidAI/LFM2.5-ColBERT-350M) ([LFM Open License v1.0](https://huggingface.co/LiquidAI/LFM2.5-ColBERT-350M/blob/main/LICENSE)).

Click **Describe** at the right end of the search bar to open Settings if setup is incomplete. Once the models are ready, click **Describe** or press <kbd>Tab</kbd> and describe the file. Or start a search with <kbd>?</kbd>:

```
?paper that mentions bitter lesson
```

TinyFind indexes up to 16,000 readable characters from the start of each file. It ranks by shared words and by meaning, using blink-8M on a shorter excerpt. It then reorders the best 50 files with LFM2.5-ColBERT on the GPU, and reads date words: **last week**, **last year**, **this year**, a year like **2025**, and **latest**. It starts reading when it opens and saves what it read, so later it reads only new and changed files. Files in git repos count by their path only.

To skip files that mention a word, try `resume without foxglade`, `resume not foxglade`, `resume except for foxglade`, or `resume -foxglade`. TinyFind checks the path and up to the first 16,000 readable characters. Use a separate clause for each word, as in `resume without foxglade -internship`.

To pick the right file first more often, install [llama.cpp](https://github.com/ggml-org/llama.cpp) (`brew install llama.cpp`). TinyFind then also downloads LiquidAI's [d1-2B](https://huggingface.co/LiquidAI/d1-2B-GGUF) decision model (1.8 GB, same license and pinned SHA-256) and runs it with llama.cpp's `llama-server`, on 127.0.0.1 only. It shows d1 the start of the best 5 files and orders them by its pick. On an M2 this adds about 1 second to a search with short files, and up to 5 for long ones. The server uses up to about 2 GB while you search, most of it the model file mapped from disk, and unloads the model after 5 minutes without a described search.

## 🛠️ Development

```sh
swift build -c release && .build/release/fscheck   # run checks
.build/release/fsbench readme                      # measure speed and memory
.build/release/fseval firstpass ~/Library/Application\ Support/TinyFind/models dump.json queries.json  # described search eval
.build/release/fseval profile ~/Library/Application\ Support/TinyFind/models  # where a described search spends its time
```

## 📄 License

[MIT](LICENSE)
