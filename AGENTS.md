# Typewright

Native macOS Typst editor (SwiftUI + AppKit, macOS 26+, Liquid Glass). Edist is the design reference.

## Rules

- Typewright is macOS only: app changes go to `macApp/`. Everything stays local; there is no sync, sharing or web version.
- No markdown files besides `README.md` and `AGENTS.md`. Do not write docs or memory files.
- Keep code comments short (one line, explain why, not what).
- Match surrounding code style. Prefer native Apple controls and look over custom designs.
- Commit messages follow Conventional Commits (`feat:`, `fix:`, `chore:` …); release versions depend on it.

## Layout

Every module lives in its own top-level folder; `scripts/` is shared.

- `macApp/` the SwiftUI/AppKit app: `Typewright.xcodeproj`, `Sources/Typewright`, `Tests/TypewrightTests`, `Resources`. The project uses folder-synchronized groups: files added under `Sources/Typewright` or `Tests/TypewrightTests` are picked up automatically, no pbxproj edits.
  - `Sources/Typewright/App` app entry, window management (`Opener`, `MainWindowController`), spaces sidebar and selector.
  - `Sources/Typewright/Workspace` space model (files, autosave, compile scheduling) and space UI. A space is a folder in the library; `SpaceFolders` creates and imports them, `FileOperations` runs file tree changes with undo, `LibraryWatcher` (FSEvents through `FolderWatcher`) picks up changes made outside the app.
  - `Sources/Typewright/History` the library: `SpaceRepository` (the jj bridge's Swift side), `CommitScheduler`, file history, conflict resolution, Recently Deleted and the retention settings.
  - `Sources/Typewright/Compiler` built-in compiler (`BuiltinCompiler`), external typst download/selection (`CompilerManager`), `typst watch` driver, diagnostics parsing, font sources (`FontLibrary`).
  - `Sources/Typewright/Editor` NSTextView based editor, highlighting, line numbers, tinymist language server client (`LanguageClient`, completions, go to definition) and color literal swatches with the color wheel.
  - `Sources/Typewright/Editor/Markdown` the Markdown block editor (Notion-like, slash commands): `MarkdownEditor.js`/`.css` in a web view, bundled as resources. Markdown files open in it; their source shows in the preview's place ("Show Editor"). The bridge splits the file into blocks of whole lines (`tw_markdown_blocks`) and a block writes back only its own lines. Tables are grids of cells (`buildTable`), writing back only the rows an edit touched; tables inside lists or quotes, or with more cells than columns, stay raw Markdown. ```` ```solveng ```` blocks are calculation cells: all of a file's cells compile in order in one `#show: math` scope (`tw_markdown_notebook`, imports added for the bindings they use) and show the SVG results.
  - `Sources/Typewright/Preview` PDF (PDFKit), HTML and SVG previews of typst (shown as the inspector pane).
  - `Sources/Shared` code compiled into both the app and the Quick Look extension (font search, Markdown rendering); only system frameworks and `TypstBridge`.
  - `QuickLook` the Finder Quick Look extension (`TypewrightQuickLook.appex`, data based): `.typ` compiled to PDF in process, Markdown as HTML. Its Info.plist and entitlements live in `Resources`.
- `sharedCore/` Rust logic layer (`typewright-core`): diagnostics parsing, release picking, UTF-16 text positions and edits, file kinds, paths, space order, fuzzy matching, `.gitignore` rules, text merges, path references and highlighting of code in raw blocks. The Mac app gets the `TypewrightCore` Swift module from UniFFI: `scripts/build-sharedCore.sh` (an Xcode build phase) builds the static library, generates the bindings and compiles them with `swiftc`.
- `typstBridge/` Rust static library linking typst in process; its `World` serves unsaved buffers from memory. It also carries solveng's editor support (`solveng.rs`: highlighting (the `=`/`->` showing a result is token kind 11, set very bold), completions, hovers, concealing and math ⇄ code block conversions for solveng code blocks, calculated math and the strings and options of its calls), from the `solveng-ide` crate in the solveng repository (`editor/`, a git dependency on solveng's `main` in `typstBridge/Cargo.toml`; CI runs `scripts/update-solveng.sh`, so every run builds the newest commit on main). Working on that crate locally means an untracked `.cargo/config.toml` with `paths = ["../solveng/editor/ide"]` (committing it breaks CI, which has no sibling checkout; `paths` keeps the `Cargo.lock` files clean, where `[patch]` would rewrite them); the same crate powers the public `solveng-lsp`. Swift reaches it through `SolvengSupport`.
- `jjBridge/` Rust static library holding the library, one jj repository (jj-lib, Git backend, colocated on macOS) with every space as a top-level folder: commits, retention squashing (`retention.rs`, `squash.rs`), file history, whole-file versions of LFS files (`lfs_history.rs`), conflicts, deletions (`deleted.rs`), the managed jj config (`repo_config.toml`) and recovery from whatever the jj CLI left (`normalize.rs`). C API in `include/JJBridge.h` (JSON in and out).
- Both Rust bridges are built by `scripts/build-rust-bridge.sh <crate> <lib>` (needs `cargo`): the typst bridge in the Quick Look extension's build phase (the app depends on it, so it builds first), the jj bridge in the app's. Their C API lives in `ffi.rs`.
- `scripts/` build phases, icon generation, release build, version calculation, cask generation. Scripts for one module are named after it (`run-macApp.sh`, `build-sharedCore.sh`); `build-rust-bridge.sh` and `next-version.sh` serve several.

## Commands

Run from the repository root.

- Build: `xcodebuild -project macApp/Typewright.xcodeproj -scheme Typewright -derivedDataPath .build build`
- Run the dev app: `scripts/run-macApp.sh` (Debug build in the foreground, its logs in the terminal; also the T3 project's "Run Dev App" action)
- Test: `xcodebuild -project macApp/Typewright.xcodeproj -scheme Typewright -derivedDataPath .build test`
- Rust core tests: `cargo test --manifest-path sharedCore/Cargo.toml --target-dir .build/cargo`; the jj bridge's the same with `jjBridge/Cargo.toml` (some drive the `jj` CLI and skip without it)
- Release bundle: `scripts/build-macApp.sh <version>`
- Icon: `swift scripts/make-icon-macApp.swift`

## Gotchas

- Windows are AppKit-managed (`MainWindowController` + `NSHostingController`); one window switches between spaces, or shows none. Don't reintroduce SwiftUI `WindowGroup`.
- Settings use `NSTabViewController` (toolbar style); the SwiftUI `Settings` scene rebuilds its toolbar on tab switches.
- Questions and errors are palette dialogs, not `NSAlert`: `PaletteDialog` runs `message`, `choose`, `input` and `checklist` over the key window in the command palette's look. Spaces and import questions use the window's own overlay (`WindowState.ask`).
- Never create objects with side effects in a view `init` or `@State` default; SwiftUI re-inits views constantly.
- `NSViewRepresentable`s inside split views must implement `sizeThatFits`, or changing fitting sizes crash AppKit's constraint pass.
- New logic goes into `sharedCore/` when it doesn't need the platform. Annotate items with `#[uniffi::export]` (or `derive(uniffi::Record)`/`Enum`) for Swift; objects and functions taking callbacks live in `ffi.rs`. Swift sees free functions with Rust's names in camel case (`applyTextEdits(edits:text:)`), offsets as `Int32`, methods of records as functions (`range.end()`), and callbacks as `PathCheck` objects (`ExistsIn(root)` checks the disk).
- Core type names can clash with the app's (`Diagnostic`, `FileKind`, `TextEdit`); unqualified names resolve to the Swift ones, so qualify core ones as `TypewrightCore.X`. The same goes for core functions shadowed by a method of the same name.
- LFS files (binary, or above the limit in Settings › History, 1 MB default) are never in jj trees; the jj bridge keeps whole-file versions of them under `.jj/typewright/`.
- The library lives in `~/Library/Application Support/Typewright/Spaces` (the test host uses a temp folder and its own `XDG_CONFIG_HOME`; debug runs take `TYPEWRIGHT_SPACES_ROOT`). Edits are committed 5 s after the last change or every 60 s; old autosaves are thinned out by the retention policy. The bridge writes a managed jj config (`repo_config.toml`, versioned; bump the version line when changing it) explaining all this to people and agents running `jj` there. Folders holding `.jj` aren't spaces; ones holding `.git` stay spaces but jj skips them (no history).
- File operations (delete, rename, move, add, space rename and delete) commit at once with a descriptive message, and undo does the inverse on disk as a new commit, never `jj undo`. There's no trash: deletions are commits, listed in Recently Deleted (`twj_deleted`), with untracked LFS files kept in a stash under `.jj/typewright/deleted/` for 30 days.
- Moves post `SpaceRepository.didMove` (call `noteMoved` after moving anything yourself), so the library watcher doesn't report them again as outside moves.
- Relative font folders (Settings › Fonts, default `./fonts`) are looked up in the previewed file's folder and every folder above it (`FontSearch`). The app writes the folder settings to `~/Library/Application Support/Typewright/fonts/paths.json`, since the sandboxed Quick Look extension can't read its defaults; the extension reads files through temporary read-only exceptions and keeps typst's package cache in the real home.
- `scripts/build-macApp.sh` signs the extension with its own entitlements before the app; `--deep` would drop its sandbox.
- The built-in typst version is pinned in `typstBridge/Cargo.toml` (`typst = "=x.y.z"`); bump all typst crates together.
- typst's memoization crate, comemo, is vendored in `typstBridge/vendor/comemo` with a patch that frees evicted memory; a typst bump needing another comemo version must carry the patch over. The app empties that cache after compiles pause (`tw_trim`, `CacheTrim`) and runs with `MallocSpaceEfficient=1` (Info.plist's `LSEnvironment`), or freed memory stays dirty.
- External compilers only see the disk: edits are saved on every keystroke and `typst watch` recompiles. The built-in compiler reads buffers and autosaves every 30 s.
- solveng's settings and definitions can live in other files: `Workspace.solvengContext()` is a JSON string of the previewed main file and the local files it and the shown file `#import`/`#include`, the last compile's solveng report, the shown file's path and whether it's the main file; every solveng call takes it.
- solveng's `math` (`#show: math`, `#math[…]`, `#mathscope[…]`) leaves `<solveng>` metadata per equation and code element; the typst bridge collects it after each built-in compile (`solveng_report`, `tw_world_solveng`). Its integration decides what's calculated and its computed values become completion details; without a report nothing is (outside equations passed to `#math(…)` or `#mathscope(…)`). A shown file the preview doesn't reach, and the previewed file under an external compiler, are compiled by the built-in compiler without output (`TWFormatCheck`) just for the report (`fileReport` in the context).
- The typst CLI is downloaded to `~/Library/Application Support/Typewright/compilers/<version>/typst`.
- tinymist (the language server) is downloaded to `~/Library/Application Support/Typewright/tinymist/tinymist`; a Homebrew install wins. One process runs per open space and gets full-text `didChange`s.

## Releases

Run the `Release` workflow in GitHub Actions. Pick `alpha`, `rc` or `stable`, and tick `major` for breaking releases. It reuses the released commit's CI run (waiting for one in progress, testing itself only without one); tick `skip_tests` to release untested. CI caches the Rust build (`.build/cargo`), refreshed by pushes to main. `scripts/next-version.sh` computes the version from the last stable tag: a major bump if `major` is ticked, a minor bump if a `feat` commit landed since that tag, a patch bump otherwise. Pre-releases get `-alpha.N` / `-rc.N`. The workflow builds, signs and notarizes the app with the Developer ID secrets, creates the GitHub release and updates `Casks/typewright.rb` (stable) and `Casks/typewright@beta.rb` (every channel) in `BierDav/homebrew-tap`.
