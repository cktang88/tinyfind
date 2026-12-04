# TinyFind

Find any file or app on your Mac by name. Press ⌥Space, type, hit Return.

<img src="docs/images/hero.png" width="560" alt="TinyFind searching for tax">

- Fast: searches 650k files in under 20 ms.
- Typos are fine: `resmue` finds `Resume.pdf`, `rdme` finds `README.md`.
- Folder names count: `japan tokyo` finds `Japan Trip/Tokyo skyline.jpg`.
- Apps show up first.
- Skips hidden files, `node_modules`, build folders and anything in a `.gitignore`.
- About 55 MB of memory. No network code, no dependencies.

Spotlight also searches inside files and the web. TinyFind only looks at names, so the results are just your files and apps.

<img src="docs/images/apps.png" width="400" alt="Apps first"> <img src="docs/images/typo.png" width="400" alt="Typo still finds the file">

## Install

Needs the Xcode 26 command line tools.

```sh
git clone https://github.com/cktang88/tinyfind.git && cd tinyfind
./build.sh
mv TinyFind.app /Applications/ && open /Applications/TinyFind.app
```

Allow access to Documents, Desktop and Downloads when macOS asks. Add it to Login Items to keep it running.

Tip: if your keychain has a code-signing certificate named "TinyFind Local Signing", `build.sh` uses it, so macOS doesn't ask for folder access again after every rebuild.

## Keys

⌥Space open/close · ↑↓ pick · Return open · ⌘Return show in Finder · Esc close

## Development

```sh
swift build -c release && .build/release/fscheck   # checks
.build/release/fsbench readme                      # speed and memory
```
