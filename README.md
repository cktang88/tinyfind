# FileSearch

Find any file in your home folder by name. Press ⌥Space, type, press ⏎.

Small on purpose: Apple frameworks only, no network code, no third-party packages, about 400 lines.

    ./build.sh               # makes FileSearch.app
    open FileSearch.app      # then add it to Login Items to keep it running

- ⏎ open · ⌘⏎ show in Finder · ↑↓ move · Esc hide
- Skips hidden files, git worktrees, anything in a `.gitignore`, and dependency, cache and build folders (see `Crawl.swift`).
- Keeps up with changes live through FSEvents. The first index takes about 20 s.

Checks and speed:

    swift build -c release && .build/release/fscheck
    .build/release/fsbench readme "package json"
