// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Siglus's upstream GameFs provider adapter. Owner-thread callback handling
//! and stream leases are implemented by the common host crate.

use std::io;
use std::sync::Arc;
pub use urgal_core_host::vfs::{SAVE_NAMESPACE, UrgalVfsClient, VfsDirEntry, VfsError, VfsKind};
use urgal_core_host::vfs::{is_save_relative, sanitize_rel_path, vfs_err_to_io};

/// Bridges the host VFS (including Android documents)
/// directly into upstream `game_fs::GameFsProvider`.
pub struct UrgalGameFsAdapter {
    client: Arc<UrgalVfsClient>,
    virtual_root: String,
    writable: bool,
}

impl UrgalGameFsAdapter {
    pub fn new(client: Arc<UrgalVfsClient>, virtual_root: impl Into<String>) -> Self {
        let root = virtual_root.into().replace('\\', "/");
        let virtual_root = if root == "/" {
            root
        } else {
            root.trim_end_matches('/').to_owned()
        };
        Self {
            client,
            virtual_root,
            writable: false,
        }
    }

    pub(crate) fn with_writable_save(mut self, writable: bool) -> Self {
        self.writable = writable;
        self
    }

    fn to_rel_path(&self, path: &std::path::Path) -> io::Result<String> {
        let raw = path
            .to_str()
            .ok_or(io::ErrorKind::InvalidInput)?
            .replace('\\', "/");
        let trimmed = raw.trim_end_matches('/');
        if is_save_relative(trimmed) {
            if !self.writable {
                return Err(io::ErrorKind::PermissionDenied.into());
            }
            return sanitized_string(trimmed);
        }
        if trimmed == self.virtual_root
            || raw == self.virtual_root
            || raw.is_empty()
            || trimmed == "."
        {
            return Ok(String::new());
        }
        let within = if self.virtual_root == "/" {
            trimmed.strip_prefix('/')
        } else {
            trimmed
                .strip_prefix(&self.virtual_root)
                .and_then(|rest| rest.strip_prefix('/'))
        };
        let (source, rooted) = match within {
            Some(rel) => (rel, true),
            None if path.is_absolute() || trimmed.starts_with('/') || trimmed.contains(':') => {
                return Err(io::ErrorKind::PermissionDenied.into());
            }
            None => (trimmed, false),
        };
        let rel = sanitized_string(source)?;
        // Only a logical save-root path itself carries save authority. A
        // resource path beginning with the reserved name may not alias it.
        if is_save_relative(&rel) && (rooted || !is_save_relative(trimmed)) {
            return Err(io::ErrorKind::PermissionDenied.into());
        }
        Ok(rel)
    }

    fn writable_path(&self, path: &std::path::Path) -> io::Result<String> {
        let rel = self.to_rel_path(path)?;
        if !self.writable || !is_save_relative(&rel) {
            return Err(io::ErrorKind::PermissionDenied.into());
        }
        Ok(rel)
    }

    fn display_path(&self, rel: &str) -> std::path::PathBuf {
        if is_save_relative(rel) || self.virtual_root.is_empty() {
            return rel.into();
        }
        std::path::Path::new(&self.virtual_root).join(rel)
    }
}

fn sanitized_string(path: &str) -> io::Result<String> {
    sanitize_rel_path(path, true)
        .map_err(vfs_err_to_io)?
        .into_string()
        .map_err(|_| io::ErrorKind::InvalidInput.into())
}

impl game_fs::GameFsProvider for UrgalGameFsAdapter {
    fn read(&self, path: &std::path::Path) -> std::io::Result<Vec<u8>> {
        let rel = self.to_rel_path(path)?;
        self.client.read_all(&rel).map_err(vfs_err_to_io)
    }

    fn write(&self, path: &std::path::Path, bytes: &[u8]) -> std::io::Result<()> {
        let rel = self.writable_path(path)?;
        self.client.write_all(&rel, bytes).map_err(vfs_err_to_io)
    }

    fn create_dir_all(&self, path: &std::path::Path) -> io::Result<()> {
        self.client
            .create_dir_all(&self.writable_path(path)?)
            .map_err(vfs_err_to_io)
    }

    fn remove_file(&self, path: &std::path::Path) -> io::Result<()> {
        self.client
            .remove_file(&self.writable_path(path)?)
            .map_err(vfs_err_to_io)
    }

    fn remove_dir_all(&self, path: &std::path::Path) -> io::Result<()> {
        let rel = self.writable_path(path)?;
        if rel == SAVE_NAMESPACE {
            return Err(io::ErrorKind::PermissionDenied.into());
        }
        self.client.remove_dir_all(&rel).map_err(vfs_err_to_io)
    }

    fn read_dir(&self, path: &std::path::Path) -> std::io::Result<game_fs::ReadDir> {
        let rel = self.to_rel_path(path)?;
        let entries = self.client.list_dir(&rel).map_err(vfs_err_to_io)?;
        let base = self.display_path(&rel);
        let out: Vec<std::io::Result<game_fs::DirEntry>> = entries
            .into_iter()
            .map(|e| {
                let child_path = base.join(&e.name);
                Ok(game_fs::DirEntry::new(
                    child_path,
                    e.name,
                    e.kind == VfsKind::Dir,
                ))
            })
            .collect();
        Ok(out.into_iter())
    }

    fn is_file(&self, path: &std::path::Path) -> bool {
        let Ok(rel) = self.to_rel_path(path) else {
            return false;
        };
        self.client.file_exists(&rel)
    }

    fn is_dir(&self, path: &std::path::Path) -> bool {
        let Ok(rel) = self.to_rel_path(path) else {
            return false;
        };
        matches!(
            self.client.stat(&rel).map(|st| VfsKind::from_raw(st.kind)),
            Ok(VfsKind::Dir)
        )
    }

    fn path_kind(&self, path: &std::path::Path) -> io::Result<Option<game_fs::PathKind>> {
        let rel = self.to_rel_path(path)?;
        match self.client.stat(&rel) {
            Ok(st) => match VfsKind::from_raw(st.kind) {
                VfsKind::File => Ok(Some(game_fs::PathKind::File)),
                VfsKind::Dir => Ok(Some(game_fs::PathKind::Directory)),
                VfsKind::None => Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    "VFS successful stat did not report a file or directory",
                )),
            },
            Err(VfsError::Io(-2)) => Ok(None),
            Err(e) => Err(vfs_err_to_io(e)),
        }
    }

    fn file_len(&self, path: &std::path::Path) -> std::io::Result<u64> {
        let rel = self.to_rel_path(path)?;
        let st = self.client.stat(&rel).map_err(vfs_err_to_io)?;
        Ok(st.size_bytes)
    }

    fn open(&self, path: &std::path::Path) -> std::io::Result<Box<dyn game_fs::ReadSeek>> {
        let rel = self.to_rel_path(path)?;
        self.client
            .open(&rel)
            .map(|reader| Box::new(reader) as Box<dyn game_fs::ReadSeek>)
            .map_err(vfs_err_to_io)
    }

    fn open_detached_read(
        &self,
        path: &std::path::Path,
    ) -> std::io::Result<Box<dyn game_fs::ReadSeek + Send>> {
        let rel = self.to_rel_path(path)?;
        self.client
            .open_owned_read(&rel)
            .map(|reader| Box::new(reader) as Box<dyn game_fs::ReadSeek + Send>)
            .map_err(vfs_err_to_io)
    }

    fn canonicalize(&self, path: &std::path::Path) -> std::io::Result<std::path::PathBuf> {
        let rel = self.to_rel_path(path)?;
        Ok(self.display_path(&rel))
    }
}
