# TinyFind

Find any file in your home folder by name. Press ⌥Space, type, press ⏎.

Small on purpose: Apple frameworks only, no network code, no third-party packages, about 400 lines.

    ./build.sh               # makes TinyFind.app
    open TinyFind.app      # then add it to Login Items to keep it running

- ⏎ open · ⌘⏎ show in Finder · ↑↓ move · Esc hide
- Skips hidden files, git worktrees, anything in a `.gitignore`, and dependency, cache and build folders (see `Crawl.swift`).
- Builds its index once (about 4 s on all cores) and saves it. Later starts load it in about 0.3 s, then catch up on anything that changed while it was closed from macOS's file event history.
- Searches take 3–10 ms over 650k files on an M-series Mac.

Checks and speed:

    swift build -c release && .build/release/fscheck
    .build/release/fsbench readme "package json"
