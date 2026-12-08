//! The internal jj repository: spaces as top-level folders, local history and conflicts.
//! The C interface (`ffi.rs`, `include/JJBridge.h`) serves the Mac app.

mod agents;
mod changes;
#[cfg(target_os = "macos")]
mod colocation;
mod config;
mod conflicts;
mod deleted;
mod ffi;
mod fsutil;
mod history;
mod lfs;
mod lfs_history;
#[cfg(test)]
mod lfs_history_tests;
mod normalize;
mod repo;
pub mod retention;
mod squash;
#[cfg(test)]
mod cli_tests;
#[cfg(test)]
mod tests;

pub use ffi::*;
pub use repo::{Busy, Committed, Repo};
