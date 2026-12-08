#pragma once

#include <stdint.h>

/// The one internal jj repository holding every space as a top-level folder; see `jjBridge/src/lib.rs`.
/// Paths are relative to the repository root with `/` separators (`Thesis/main.typ`); a space is its first component.
/// Every call returning `char *` returns JSON (free with `twj_string_free`); failures are `{"error": "…"}`, with
/// `"busy": true` when another jj process (the CLI) holds the working copy lock for over 2 s: retry later.
/// Calls block; the app calls them off the main thread. One repo handle may be used from one thread at a time.
/// The user may run the jj CLI on the repo at any time. Every mutating call first loads at head (merging concurrent
/// operations) and normalizes: recreates a forgotten workspace, resets sparse patterns to everything, and recovers a
/// stale working copy by snapshotting the disk and carrying its edits onto the current @ (the disk wins where both
/// changed), or with jj's recovery commit if the working copy's operation is gone. Files on disk are never lost.
/// Other workspaces whose @ a call rewrote are refreshed in place when their files still match; otherwise they're
/// left stale and the result gains `"staleWorkspaces": ["name", …]` (`jj workspace update-stale` fixes them).
/// `"wrote": true` when the call first repaired our stale working copy and so rewrote files on disk: reload editors.
/// Folders containing their own `.jj` or `.git` (nested workspaces or repos) are never tracked (jj skips them).
typedef struct TWJRepo TWJRepo;

/// Opens the repository at `root`, creating it (git backend, not colocated) if missing, and tracking the files there.
/// A `.jj` that can't be loaded is moved to `.jj.broken-<YYYYMMDD-HHMMSS>` and replaced by a fresh repository; files
/// are untouched. Writes the managed repo config where jj 0.46 reads it (`jj config path --repo`:
/// `$XDG_CONFIG_HOME/jj` or `~/.config/jj` + `/repos/<id>/config.toml`) unless the user edited it, and lists LFS files and
/// Finder litter in the backing repo's `info/exclude` so the CLI ignores them too. NULL if it can't.
TWJRepo *_Nullable twj_open(const char *_Nonnull root);
void twj_close(TWJRepo *_Nonnull repo);

/// Files above `bytes` are LFS files: never tracked by jj (no history, no diffs), synced whole by hash. Also written
/// to the repo config as `snapshot.max-new-file-size` for the CLI.
void twj_set_lfs_limit(TWJRepo *_Nonnull repo, uint64_t bytes);
/// The local UTC offset (minutes east) stamped on new commits, so retention counts local hours and days. Only needed
/// where the platform has no time zone (WASI reports UTC); call again when it changes (DST).
void twj_set_utc_offset(TWJRepo *_Nonnull repo, int32_t minutes);

/// Snapshots the working copy and, if anything changed, commits @ with `message` and starts a new empty change on it.
/// Commits on top of wherever the user moved @ (`jj new`/`jj edit`, merges); a description the user gave @ is kept,
/// otherwise the message gets the trailer `Typewright-Commit: auto` (hidden in `twj_file_history`).
/// `{"commit": "<id>" | null, "changed": ["Space/a.typ", …]}`; `changed` also lists LFS files that changed on disk
/// (with `commit` null if only those did). Finder and editor litter (`.DS_Store`, `._*`, swap files) is ignored.
/// Binary files (by extension or a NUL byte) and files above the LFS limit are LFS files, also when a tracked file grows
/// past it; they're listed in `.jj/typewright/state.json`, not in the user's folders.
char *_Nonnull twj_commit(TWJRepo *_Nonnull repo, const char *_Nonnull message);

/// Snapshots @ for immediate UI updates without ending the autosave change: {"changed": [path, …], "renamed": [{"from", "to"}, …]}.
char *_Nonnull twj_working_copy_changes(TWJRepo *_Nonnull repo);

/// Thins out @'s first-parent history like a backup prune. `policy` is JSON
/// `{"last": 100, "hourly": 48, "daily": 14, "weekly": 8, "monthly": 12, "yearly": -1}` (missing keys take these
/// defaults, `null` or negative = unlimited, 0 = rule off): the newest `last` commits stay, then the newest commit of
/// each of the most recent N hours/days/ISO weeks/months/years that have commits and whose newest isn't kept yet
/// (local time of each commit). Every other commit is squashed into the next newer kept one, which stays an exact
/// snapshot. `{"squashed": n, "kept": n}`; running it again right after squashes nothing.
/// Only Typewright's own linear autosaves along @'s first parents: never commits with the user's description,
/// bookmarks or tags, merges, conflicts, divergent changes or ancestors of tags and remote bookmarks, and nothing is
/// squashed across them. Trees and timestamps don't change; descendants and bookmarks follow.
char *_Nonnull twj_squash(TWJRepo *_Nonnull repo, const char *_Nonnull policy);

/// Versions of a file along the app workspace's @ (first parents, whichever workspace made them), newest first, at most `limit`:
/// `[{"commit", "time" (unix seconds), "description", "kind": "added"|"modified"|"deleted"|"renamed", "from"?: old path,
///    "added": lines, "removed": lines}]`. Follows the file across renames inside one commit.
char *_Nonnull twj_file_history(TWJRepo *_Nonnull repo, const char *_Nonnull path, uint32_t limit);
/// The file's content in `commit` (any commit, also hidden or abandoned ones): `{"text": "…"}` for UTF-8, `{"data": "<base64>"}` otherwise, `{"missing": true}` if absent
/// (LFS files are always missing). A conflicted file comes with conflict markers.
char *_Nonnull twj_file_at(TWJRepo *_Nonnull repo, const char *_Nonnull commit, const char *_Nonnull path);
/// Writes the file's content from `commit` into the working copy (atomically) and commits "Restore <path>". `{"commit"}`.
char *_Nonnull twj_restore_file(TWJRepo *_Nonnull repo, const char *_Nonnull commit, const char *_Nonnull path);

/// Deletes files and folders (JSON array of paths) from disk and commits `message`; there is no trash. LFS files among
/// them are stashed in `.jj/typewright/deleted/` for 30 days, since jj never had them. Pending edits are committed
/// first. `{"commit", "deleted": [entry, …]}` with entries as `twj_deleted` lists them, for undo.
char *_Nonnull twj_delete(TWJRepo *_Nonnull repo, const char *_Nonnull paths, const char *_Nonnull message);
/// Files and folders under `prefix` ("" for all) deleted in the history and not back, newest deletion first, at most
/// `limit`: `[{"path", "kind": "file"|"folder", "files": n, "commit": deleting commit, "lastCommit": its parent (still
/// has it), "stash"?: id of stashed LFS files, "time", "description"}]`. A folder deleted as a whole is one entry;
/// each path shows once, at its last deletion. An entry may have only a stash (LFS files deleted on their own).
char *_Nonnull twj_deleted(TWJRepo *_Nonnull repo, const char *_Nonnull prefix, uint32_t limit);
/// Puts a deleted entry (JSON, from `twj_deleted` or `twj_delete`) back at `dest` (may differ from its path) and
/// commits "Restore <dest>". `{"commit", "files": n}`; `{"error", "exists": true}` if something is at `dest` already.
char *_Nonnull twj_restore_deleted(TWJRepo *_Nonnull repo, const char *_Nonnull entry, const char *_Nonnull dest);

/// Conflicted files of the working-copy commit under `prefix` ("" for all): `["Space/a.typ", …]`.
char *_Nonnull twj_conflicts(TWJRepo *_Nonnull repo, const char *_Nonnull prefix);
/// A conflicted file split into hunks: `{"path", "binary": bool, "sides": ["This Mac", "Laptop"], "hunks": [
///   {"text": "…"} | {"conflict": {"base": "…", "sides": ["…", "…"]}}]}`; more than two sides are possible (`base` is then
///   the first base). Side 0 is the working copy.
char *_Nonnull twj_conflict(TWJRepo *_Nonnull repo, const char *_Nonnull path);
/// Resolves a conflict with `text` (or for binary files `side` index if `text` is NULL) and commits "Resolve <path>".
char *_Nonnull twj_resolve(TWJRepo *_Nonnull repo, const char *_Nonnull path, const char *_Nullable text, int32_t side);

void twj_string_free(char *_Nullable string);
