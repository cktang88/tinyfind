# TinyFind

Find any file in your home folder by name. Press ⌥Space, type, press ⏎.
Words can also match folders on the path: `readme collatz` finds `collatz/README.md`.
Words also match loosely, ranked below plain matches: letters in order with jumps like fzf (`rdme` finds `README.md`), or with typos (`tsiga` and `tiaga` find `taiga`; 1 typo from 4 letters, 2 from 8; swapped neighbors count as one).

Small on purpose: Apple frameworks only, no network code, no third-party packages, about 700 lines.

    ./build.sh               # makes TinyFind.app
    open TinyFind.app      # then add it to Login Items to keep it running
    TinyFind.app/Contents/MacOS/TinyFind --self-test   # opens, types in and hides the real panel 20 times, with timings

build.sh signs with a code-signing certificate named "TinyFind Local Signing" from your keychain if there is one (self-signed is fine), so macOS keeps folder permissions across rebuilds. Without it, each build asks again.

- ⏎ open · ⌘⏎ show in Finder · ↑↓ move · Esc hide
- Skips hidden files, git worktrees, anything in a `.gitignore`, and dependency, cache and build folders (see `Crawl.swift`).
- Builds its index once (about 4 s on all cores) and saves it. Later starts load it in about 0.3 s, then catch up on anything that changed while it was closed from macOS's file event history.
- Searches take 3–30 ms over 650k files on an M-series Mac. Ties go to the most recently modified file.
- If macOS drops file events (a very busy disk), it checks every folder's modified time (about 0.2 s on all cores) and re-lists only the folders that changed, instead of crawling everything again.

Checks and speed:

    swift build -c release && .build/release/fscheck
    .build/release/fsbench readme "package json"
