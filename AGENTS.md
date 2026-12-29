# Typewright

Local-only macOS Typst editor. Keep native controls and AppKit window
management. Put platform-independent logic in `sharedCore/` and use UniFFI
to expose it. The Typst and jj bridges own compilation and history.
Use the [README](README.md) and module build scripts for setup.

- No Markdown files beyond README.md and AGENTS.md. Keep comments to one
  line explaining why. Use Conventional Commits for release versioning.
- Use palette dialogs and AppKit settings tabs. Avoid side effects in view
  initializers and state defaults. Implement `sizeThatFits` for split view
  representables. Do not reintroduce SwiftUI WindowGroup.
- Keep file operations immediate and undoable as new commits. Notify the
  watcher through `noteMoved`. Keep LFS payloads outside jj trees.
  Use temporary spaces for tests and keep the real library untouched.
- Preserve in-memory buffers for built-in compilation and disk saves for
  external compilers. Keep the Solveng report aligned with the previewed
  file and imports. Preserve font access in the sandboxed extension.
- Upgrade pinned Typst crates together and carry the vendored comemo
  eviction patch forward. Sign the extension separately before the app.
  Use the release workflow and `scripts/next-version.sh` for publishing.

## Commands

Run from the repository root.

- Build: `xcodebuild -project macApp/Typewright.xcodeproj -scheme Typewright -derivedDataPath .build build`
- Run the dev app: `scripts/run-macApp.sh` (Debug build in the foreground, its logs in the terminal; also the T3 project's "Run Dev App" action)
- Test: `xcodebuild -project macApp/Typewright.xcodeproj -scheme Typewright -derivedDataPath .build test`
- Rust core tests: `cargo test --manifest-path sharedCore/Cargo.toml`; the jj bridge's the same with `jjBridge/Cargo.toml` (some drive the `jj` CLI and skip without it)
- Release bundle: `scripts/build-macApp.sh <version>`
- Icon: `swift scripts/make-icon-macApp.swift`
