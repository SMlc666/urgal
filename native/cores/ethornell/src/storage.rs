// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

use ethornell_vm::{
    archive::ArchiveSource,
    runtime::hosted_files::{ResourceFiles, UserStore},
};
use std::{
    collections::BTreeMap,
    io::{self, Read, Seek, SeekFrom},
    sync::Arc,
};
use urgal_core_host::{
    abi::*,
    vfs::{OwnedVfsRead, UrgalVfsClient, VfsError, VfsKind, sanitize_rel_path, vfs_err_to_io},
};

const MAX_ENTRIES: usize = 65_536;
const MAX_DEPTH: usize = 128;
const MAX_PATH_BYTES_TOTAL: usize = 32 * 1024 * 1024;
const MAX_SAVE_FILE: u64 = 64 * 1024 * 1024;
const MAX_RESTORED_BYTES: u64 = 256 * 1024 * 1024;

#[derive(Debug)]
struct Entry {
    actual: String,
    bytes: u64,
    overlay: bool,
}

fn normalize(path: &str) -> io::Result<String> {
    sanitize_rel_path(path, false)
        .map_err(vfs_err_to_io)?
        .into_string()
        .map_err(|_| io::ErrorKind::InvalidData.into())
}

fn collect_files(client: &UrgalVfsClient, root: &str) -> io::Result<BTreeMap<String, Entry>> {
    let mut pending = vec![(root.to_owned(), 0)];
    let mut files = BTreeMap::<String, Entry>::new();
    let mut visited = 0usize;
    let mut path_bytes = 0usize;
    while let Some((dir, depth)) = pending.pop() {
        if depth > MAX_DEPTH {
            return Err(io::ErrorKind::InvalidData.into());
        }
        for entry in client
            .list_dir_bounded(&dir, MAX_ENTRIES - visited)
            .map_err(vfs_err_to_io)?
        {
            visited += 1;
            if visited > MAX_ENTRIES
                || entry.name.is_empty()
                || matches!(entry.name.as_str(), "." | "..")
                || entry.name.contains(['/', '\\', ':'])
            {
                return Err(io::ErrorKind::InvalidData.into());
            }
            // The save capability is separate; never include it in the
            // resource-provider inventory, even if the host reports it.
            if dir.is_empty() && entry.name.eq_ignore_ascii_case("@save") {
                continue;
            }
            let path = if dir.is_empty() {
                entry.name
            } else {
                format!("{dir}/{}", entry.name)
            };
            let path = normalize(&path)?;
            path_bytes = path_bytes
                .checked_add(path.len())
                .ok_or(io::ErrorKind::FileTooLarge)?;
            if path_bytes > MAX_PATH_BYTES_TOTAL {
                return Err(io::ErrorKind::FileTooLarge.into());
            }
            match entry.kind {
                VfsKind::Dir => pending.push((path, depth + 1)),
                VfsKind::File => {
                    let st = client.stat(&path).map_err(vfs_err_to_io)?;
                    if st.kind != URGAL_VFS_KIND_FILE {
                        return Err(io::ErrorKind::InvalidData.into());
                    }
                    let key = path.to_ascii_lowercase();
                    let new = Entry {
                        actual: path,
                        bytes: st.size_bytes,
                        overlay: st.flags & URGAL_VFS_FLAG_FROM_OVERLAY_PATCH != 0,
                    };
                    match files.get(&key) {
                        None => {
                            files.insert(key, new);
                        }
                        Some(old) if new.overlay && !old.overlay => {
                            files.insert(key, new);
                        }
                        Some(old) if old.overlay && !new.overlay => {}
                        Some(_) => {
                            return Err(io::Error::new(
                                io::ErrorKind::InvalidData,
                                "ambiguous case-insensitive resource path",
                            ));
                        }
                    }
                }
                VfsKind::None => return Err(io::ErrorKind::InvalidData.into()),
            }
        }
    }
    Ok(files)
}

#[derive(Debug)]
struct Archive(OwnedVfsRead);
impl Read for Archive {
    fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
        self.0.read(out)
    }
}
impl Seek for Archive {
    fn seek(&mut self, from: SeekFrom) -> io::Result<u64> {
        self.0.seek(from)
    }
}
impl ArchiveSource for Archive {
    fn byte_len(&mut self) -> io::Result<u64> {
        Ok(self.0.len())
    }
}

pub struct HostResources {
    client: Arc<UrgalVfsClient>,
    files: BTreeMap<String, Entry>,
}

impl HostResources {
    pub fn new(client: Arc<UrgalVfsClient>) -> io::Result<Self> {
        let files = collect_files(&client, "")?;
        // Authoritatively recognize a native bootstrap instead of trying
        // arbitrary archives or copying all game data into a temp directory.
        if !files
            .values()
            .any(|entry| ethornell_vm::is_bootstrap_archive(&entry.actual))
        {
            return Err(io::ErrorKind::NotFound.into());
        }
        Ok(Self { client, files })
    }
    pub fn verify_bootstrap(&self) -> io::Result<()> {
        let entry = self
            .files
            .values()
            .find(|entry| ethornell_vm::is_bootstrap_archive(&entry.actual))
            .ok_or(io::ErrorKind::NotFound)?;
        drop(self.open(&entry.actual)?);
        Ok(())
    }
}
impl ResourceFiles for HostResources {
    fn list(&self) -> Vec<(String, u64)> {
        self.files
            .values()
            .map(|entry| (entry.actual.clone(), entry.bytes))
            .collect()
    }

    fn open(&self, path: &str) -> io::Result<Box<dyn ArchiveSource>> {
        let path = normalize(path)?;
        let entry = self
            .files
            .get(&path.to_ascii_lowercase())
            .ok_or(io::ErrorKind::NotFound)?;
        // Open on the creator thread. The detached descriptor itself has
        // no host callback, so decoder workers can seek/read safely later.
        let reader = self
            .client
            .open_owned_read(&entry.actual)
            .map_err(vfs_err_to_io)?;
        if reader.len() != entry.bytes {
            return Err(io::ErrorKind::InvalidData.into());
        }
        Ok(Box::new(Archive(reader)))
    }
}

pub struct HostSaves {
    client: Arc<UrgalVfsClient>,
    writable: bool,
}
impl HostSaves {
    pub fn new(client: Arc<UrgalVfsClient>, writable: bool) -> Self {
        Self { client, writable }
    }

    pub fn restore(&self) -> io::Result<Vec<(String, Vec<u8>)>> {
        if !self.writable {
            return Ok(Vec::new());
        }
        match self.client.stat("@save") {
            Ok(st) if st.kind == URGAL_VFS_KIND_DIR => {}
            Ok(st) if st.kind == URGAL_VFS_KIND_NONE => return Ok(Vec::new()),
            Err(VfsError::Io(-2)) => return Ok(Vec::new()),
            Ok(_) => return Err(io::ErrorKind::NotADirectory.into()),
            Err(e) => return Err(vfs_err_to_io(e)),
        }
        let files = collect_files(&self.client, "@save")?;
        let mut restored = Vec::new();
        let mut total = 0u64;
        for entry in files.into_values() {
            total = total
                .checked_add(entry.bytes)
                .ok_or(io::ErrorKind::FileTooLarge)?;
            if entry.bytes > MAX_SAVE_FILE || total > MAX_RESTORED_BYTES {
                return Err(io::ErrorKind::FileTooLarge.into());
            }
            let mut data = Vec::new();
            data.try_reserve_exact(entry.bytes as usize)
                .map_err(|_| io::ErrorKind::OutOfMemory)?;
            self.client
                .open(&entry.actual)
                .map_err(vfs_err_to_io)?
                .take(entry.bytes + 1)
                .read_to_end(&mut data)?;
            if data.len() as u64 != entry.bytes {
                return Err(io::ErrorKind::InvalidData.into());
            }
            let name = entry
                .actual
                .strip_prefix("@save/")
                .ok_or(io::ErrorKind::InvalidData)?;
            restored.push((name.to_owned(), data));
        }
        Ok(restored)
    }
}
impl UserStore for HostSaves {
    fn overlay_install_root(&self) -> bool {
        true
    }

    fn persist(&self, path: &str, bytes: Option<&[u8]>) {
        // The normal HostedRoots path calls try_persist and propagates
        // errors; the trait's legacy void method cannot report them.
        let _ = self.try_persist(path, bytes);
    }
    fn try_persist(&self, path: &str, bytes: Option<&[u8]>) -> io::Result<()> {
        if !self.writable {
            return Err(io::ErrorKind::PermissionDenied.into());
        }
        let path = format!("@save/{}", normalize(path)?);
        match bytes {
            Some(data) => {
                if data.len() as u64 > MAX_SAVE_FILE {
                    return Err(io::ErrorKind::FileTooLarge.into());
                }
                if let Some((parent, _)) = path.rsplit_once('/') {
                    self.client.create_dir_all(parent).map_err(vfs_err_to_io)?;
                }
                self.client.write_all(&path, data).map_err(vfs_err_to_io)
            }
            None => match self.client.remove_file(&path) {
                Ok(()) | Err(VfsError::Io(-2)) => Ok(()),
                Err(e) => Err(vfs_err_to_io(e)),
            },
        }
    }
}
