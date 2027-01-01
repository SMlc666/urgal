//! Exact upstream generated fixture provider, shared by native host controls.
include!(env!("SIGLUS_FIXTURE_MODULE"));

use anyhow::{Context, Result};
use scene_fixture::{Code, gameexe, scene_chunk, scene_pack};
use siglus_scene_vm::storage::{
    self, Metadata, RemoteStorage, service::AssetReader, vfs::VfsProvider,
};
use std::{
    fs,
    path::PathBuf,
    sync::{
        Arc,
        atomic::{AtomicUsize, Ordering},
        mpsc,
    },
    time::Duration,
};

struct Memory(Arc<[u8]>);
impl AssetReader for Memory {
    fn len(&self) -> storage::Result<u64> {
        Ok(self.0.len() as u64)
    }
    fn read_at(&self, offset: u64, out: &mut [u8]) -> storage::Result<usize> {
        let src = usize::try_from(offset)
            .ok()
            .and_then(|offset| self.0.get(offset..))
            .unwrap_or_default();
        let n = src.len().min(out.len());
        out[..n].copy_from_slice(&src[..n]);
        Ok(n)
    }
}

// Only two generated files exist; unknown paths never consult host storage.
pub(super) struct Files {
    name: &'static str,
    data: [(&'static str, Arc<[u8]>); 2],
    pub(super) reads: AtomicUsize,
}
impl Files {
    pub(super) fn new(name: &'static str, line: i32) -> Arc<Self> {
        let start = Code::default().line(line).eof();
        let menu = Code::default().line(7).eof();
        Arc::new(Self {
            name,
            data: [
                (
                    "Scene.pck",
                    scene_pack(&[
                        ("start", scene_chunk(&start, &[])),
                        ("menu", scene_chunk(&menu, &[])),
                    ])
                    .into(),
                ),
                ("Gameexe.dat", gameexe(1280, "menu").into()),
            ],
            reads: AtomicUsize::new(0),
        })
    }
    fn get(&self, path: &str) -> storage::Result<&Arc<[u8]>> {
        self.data
            .iter()
            .find_map(|(name, bytes)| (*name == path).then_some(bytes))
            .ok_or(storage::Error::NotFound)
    }
}
impl VfsProvider for Files {
    fn kind(&self) -> &'static str {
        "generated-host"
    }
    fn read(&self, path: &str) -> storage::Result<Vec<u8>> {
        let data = self.get(path)?;
        self.reads.fetch_add(1, Ordering::Relaxed);
        Ok(data.to_vec())
    }
    fn open(&self, path: &str) -> storage::Result<Arc<dyn AssetReader>> {
        let data = self.get(path)?;
        self.reads.fetch_add(1, Ordering::Relaxed);
        Ok(Arc::new(Memory(data.clone())))
    }
    fn exists(&self, path: &str) -> bool {
        path.is_empty() || self.get(path).is_ok()
    }
    fn list_dir(&self, path: &str) -> storage::Result<Vec<String>> {
        if !path.is_empty() {
            return Err(storage::Error::NotFound);
        }
        Ok(self.data.iter().map(|(name, _)| name.to_string()).collect())
    }
}
impl RemoteStorage for Files {
    fn origin(&self) -> &str {
        self.name
    }
    fn metadata(&self, path: &str) -> storage::Result<Metadata> {
        if path.is_empty() {
            return Ok(Metadata {
                directory: true,
                len: 0,
            });
        }
        Ok(Metadata {
            directory: false,
            len: self.get(path)?.len() as u64,
        })
    }
}

pub(super) struct SaveRoots(PathBuf);
impl SaveRoots {
    pub(super) fn new() -> Result<Self> {
        static NEXT_ROOT: AtomicUsize = AtomicUsize::new(0);
        // Reserve a unique directory even for concurrent fixture tests in the
        // same process. A preexisting path is never adopted or removed.
        for _ in 0..16 {
            let nonce = NEXT_ROOT
                .try_update(Ordering::Relaxed, Ordering::Relaxed, |n| n.checked_add(1))
                .ok()
                .context("generated user directory IDs exhausted")?;
            let root = std::env::temp_dir().join(format!(
                "native2-siglus-generated-{}-{nonce}",
                std::process::id()
            ));
            match fs::create_dir(&root) {
                Ok(()) => return Ok(Self(root)),
                Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => continue,
                Err(error) => return Err(error).context("fresh generated user directory"),
            }
        }
        anyhow::bail!("generated user directory collision limit")
    }
    pub(super) fn root(&self, name: &str) -> PathBuf {
        self.0.join(name)
    }
}
impl Drop for SaveRoots {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

pub(super) const WIDTH: u32 = 320;
pub(super) const HEIGHT: u32 = 180;
const ROW: u32 = WIDTH * 4;
pub(super) const SIZE: u64 = (ROW * HEIGHT) as u64;
const SENTINEL: [u8; 4] = [255, 0, 255, 255];

pub(super) fn target(device: &wgpu::Device) -> wgpu::Texture {
    device.create_texture(&wgpu::TextureDescriptor {
        label: Some("generated Siglus host output"),
        size: wgpu::Extent3d {
            width: WIDTH,
            height: HEIGHT,
            depth_or_array_layers: 1,
        },
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format: wgpu::TextureFormat::Rgba8Unorm,
        usage: wgpu::TextureUsages::RENDER_ATTACHMENT
            | wgpu::TextureUsages::TEXTURE_BINDING
            | wgpu::TextureUsages::COPY_SRC
            | wgpu::TextureUsages::COPY_DST,
        view_formats: &[],
    })
}
pub(super) fn seed(queue: &wgpu::Queue, target: &wgpu::Texture) {
    queue.write_texture(
        target.as_image_copy(),
        &SENTINEL.repeat((WIDTH * HEIGHT) as usize),
        wgpu::TexelCopyBufferLayout {
            offset: 0,
            bytes_per_row: Some(ROW),
            rows_per_image: Some(HEIGHT),
        },
        target.size(),
    );
}
pub(super) fn readback(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    target: &wgpu::Texture,
) -> Result<Vec<u8>> {
    let buffer = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("generated Siglus target witness"),
        size: SIZE,
        usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    });
    let mut encoder = device.create_command_encoder(&Default::default());
    encoder.copy_texture_to_buffer(
        target.as_image_copy(),
        wgpu::TexelCopyBufferInfo {
            buffer: &buffer,
            layout: wgpu::TexelCopyBufferLayout {
                offset: 0,
                bytes_per_row: Some(ROW),
                rows_per_image: Some(HEIGHT),
            },
        },
        target.size(),
    );
    let submission = queue.submit([encoder.finish()]);
    let (tx, rx) = mpsc::sync_channel(1);
    buffer
        .slice(..)
        .map_async(wgpu::MapMode::Read, move |result| {
            let _ = tx.send(result);
        });
    device.poll(wgpu::PollType::Wait {
        submission_index: Some(submission),
        timeout: Some(Duration::from_secs(10)),
    })?;
    rx.recv_timeout(Duration::from_secs(2))
        .context("mapped target callback")??;
    let pixels = buffer.slice(..).get_mapped_range()?.to_vec();
    Ok(pixels)
}
pub(super) fn is_seed(pixels: &[u8]) -> bool {
    pixels.len() == SIZE as usize && pixels.as_chunks::<4>().0.iter().all(|p| *p == SENTINEL)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn generated_save_roots_are_distinct_while_live() -> Result<()> {
        let a = SaveRoots::new()?;
        let b = SaveRoots::new()?;
        assert_ne!(a.0, b.0);
        assert!(a.0.is_dir() && b.0.is_dir());
        let first = a.0.clone();
        drop(a);
        assert!(!first.exists() && b.0.is_dir());
        Ok(())
    }
}
