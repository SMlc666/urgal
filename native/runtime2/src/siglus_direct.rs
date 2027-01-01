//! Test-only direct host path. The fixture builder is the exact upstream public
//! generated source; the runner creates a module path, not a modified fixture.
include!(env!("SIGLUS_FIXTURE_MODULE"));

use anyhow::{Context, Result, ensure};
use siglus_scene_vm::{
    host::SiglusHostConfig,
    storage::{self, Metadata, RemoteStorage, service::AssetReader, vfs::VfsProvider},
};
use std::{
    fs,
    path::{Path, PathBuf},
    sync::{
        Arc,
        atomic::{AtomicUsize, Ordering},
        mpsc,
    },
    time::Duration,
};

use super::SiglusSession;
use scene_fixture::{Code, gameexe, scene_chunk, scene_pack};
use urgal_native_runtime::Session;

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
struct Files {
    name: &'static str,
    data: [(&'static str, Arc<[u8]>); 2],
    reads: AtomicUsize,
}
impl Files {
    fn new(name: &'static str, line: i32) -> Arc<Self> {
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

struct SaveRoots(PathBuf);
impl SaveRoots {
    fn new() -> Result<Self> {
        let root =
            std::env::temp_dir().join(format!("native2-siglus-generated-{}", std::process::id()));
        fs::create_dir(&root).context("fresh generated user directory")?;
        Ok(Self(root))
    }
    fn root(&self, name: &str) -> PathBuf {
        self.0.join(name)
    }
}
impl Drop for SaveRoots {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

const WIDTH: u32 = 320;
const HEIGHT: u32 = 180;
const ROW: u32 = WIDTH * 4;
const SIZE: u64 = (ROW * HEIGHT) as u64;
const SENTINEL: [u8; 4] = [255, 0, 255, 255];

fn target(device: &wgpu::Device) -> wgpu::Texture {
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
fn seed(queue: &wgpu::Queue, target: &wgpu::Texture) {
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
fn readback(device: &wgpu::Device, queue: &wgpu::Queue, target: &wgpu::Texture) -> Result<Vec<u8>> {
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
fn is_seed(pixels: &[u8]) -> bool {
    pixels.len() == SIZE as usize && pixels.chunks_exact(4).all(|p| p == SENTINEL)
}

// Constant opposite-sign channels, generated solely as an audio transport
// control. Not music, not obtained from or resembling a game sound.
fn transport_wav() -> Vec<u8> {
    const FRAMES: u32 = 4096;
    const BYTES: u32 = FRAMES * 4;
    let mut out = Vec::new();
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&(36 + BYTES).to_le_bytes());
    out.extend_from_slice(b"WAVEfmt ");
    out.extend_from_slice(&16u32.to_le_bytes());
    out.extend_from_slice(&1u16.to_le_bytes());
    out.extend_from_slice(&2u16.to_le_bytes());
    out.extend_from_slice(&48_000u32.to_le_bytes());
    out.extend_from_slice(&192_000u32.to_le_bytes());
    out.extend_from_slice(&4u16.to_le_bytes());
    out.extend_from_slice(&16u16.to_le_bytes());
    out.extend_from_slice(b"data");
    out.extend_from_slice(&BYTES.to_le_bytes());
    for _ in 0..FRAMES {
        out.extend_from_slice(&16_384i16.to_le_bytes());
        out.extend_from_slice(&(-8192i16).to_le_bytes());
    }
    out
}

#[test]
fn native2_direct_generated_sessions() -> Result<()> {
    let instance =
        wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle().with_env());
    let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
        apply_limit_buckets: false,
        power_preference: wgpu::PowerPreference::HighPerformance,
        compatible_surface: None,
        force_fallback_adapter: false,
    }))?;
    let info = adapter.get_info();
    ensure!(
        info.backend == wgpu::Backend::Vulkan
            && info.device_type == wgpu::DeviceType::Cpu
            && info.name.to_ascii_lowercase().contains("llvmpipe"),
        "expected signed Mesa Vulkan software device, got {info:?}"
    );
    let (device, queue) = pollster::block_on(adapter.request_device(&Default::default()))?;
    let roots = SaveRoots::new()?;
    let root_a = roots.root("a");
    let root_b = roots.root("b");
    let files_a = Files::new("generated-a", 1);
    let files_b = Files::new("generated-b", 2);
    let target_a = target(&device);
    let target_b = target(&device);
    let open = |files: Arc<Files>, target: &wgpu::Texture, user: &Path| {
        SiglusSession::open(
            &instance,
            &adapter,
            &device,
            &queue,
            target,
            SiglusHostConfig::new(user.to_owned()),
            files,
            user,
        )
    };
    let invalid = device.create_texture(&wgpu::TextureDescriptor {
        label: Some("invalid generated Siglus target"),
        size: wgpu::Extent3d {
            width: 1,
            height: 1,
            depth_or_array_layers: 1,
        },
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format: wgpu::TextureFormat::Rgba8UnormSrgb,
        usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::TEXTURE_BINDING,
        view_formats: &[],
    });
    let invalid_root = roots.root("invalid");
    ensure!(
        open(files_a.clone(), &invalid, &invalid_root).is_err()
            && files_a.reads.load(Ordering::Relaxed) == 0
            && !invalid_root.exists(),
        "invalid host format was not refused before resource/save admission"
    );
    let mut a = open(files_a.clone(), &target_a, &root_a)?;
    let mut b = open(files_b.clone(), &target_b, &root_b)?;
    ensure!(
        files_a.reads.load(Ordering::Relaxed) > 0 && files_b.reads.load(Ordering::Relaxed) > 0,
        "generated project provider was not consumed"
    );
    seed(&queue, &target_a);
    seed(&queue, &target_b);
    ensure!(
        is_seed(&readback(&device, &queue, &target_a)?)
            && is_seed(&readback(&device, &queue, &target_b)?),
        "host target seed failed"
    );

    let mut owner_a = Session::start(Duration::ZERO);
    let mut owner_b = Session::start(Duration::ZERO);
    a.host_mut().mouse_move(40.0, 24.0);
    let state = &a.host_mut().vm_mut().ctx.input;
    ensure!(
        state.has_mouse_position() && (state.mouse_x, state.mouse_y) == (40, 24),
        "ordinary host input did not reach A"
    );
    ensure!(
        !a.step(
            &owner_a
                .step(Duration::from_micros(16_500))?
                .context("first A step")?
        )?
    );
    ensure!(
        a.delivered_ms == 16 && b.delivered_ms == 0,
        "first owner clock delivery"
    );
    owner_a.set_running(false, Duration::from_micros(16_500))?;
    ensure!(
        owner_a.step(Duration::from_secs(2))?.is_none(),
        "suspended owner stepped"
    );
    owner_a.set_running(true, Duration::from_secs(5))?;
    ensure!(
        !a.step(
            &owner_a
                .step(Duration::from_micros(5_000_500))?
                .context("resumed A step")?
        )?
    );
    ensure!(
        a.delivered_ms == 17 && b.delivered_ms == 0,
        "pause leaked or fraction was lost"
    );
    let pixels_a = readback(&device, &queue, &target_a)?;
    ensure!(
        pixels_a.len() == SIZE as usize && !is_seed(&pixels_a),
        "A engine never painted the host target"
    );
    ensure!(
        is_seed(&readback(&device, &queue, &target_b)?),
        "A submission changed B target"
    );

    ensure!(
        !b.step(
            &owner_b
                .step(Duration::from_millis(16))?
                .context("first B step")?
        )?
    );
    ensure!(
        !b.step(
            &owner_b
                .step(Duration::from_millis(32))?
                .context("second B step")?
        )?
    );
    ensure!(
        a.delivered_ms == 17 && b.delivered_ms == 32,
        "B clock delivery affected A"
    );
    let pixels_b = readback(&device, &queue, &target_b)?;
    ensure!(
        pixels_b.len() == SIZE as usize && !is_seed(&pixels_b),
        "B engine never painted its own target"
    );
    ensure!(
        readback(&device, &queue, &target_a)? == pixels_a,
        "B submission changed A target"
    );

    let mut pcm = [[1.0; 2]; 768];
    a.render_pcm(&mut pcm)?;
    ensure!(
        pcm.iter().all(|p| *p == [0.0; 2]),
        "initial host mixer not silent"
    );
    {
        let ctx = &mut a.host_mut().vm_mut().ctx;
        ctx.se.play_decoded_wav_in_slot(
            &mut ctx.audio,
            0,
            "generated transport",
            transport_wav(),
            false,
        )?;
    }
    a.render_pcm(&mut pcm)?;
    ensure!(
        pcm.iter().any(|p| p[0] > 0.0 && p[1] < 0.0),
        "synthetic transport lost channel signs"
    );
    b.render_pcm(&mut pcm)?;
    ensure!(pcm.iter().all(|p| *p == [0.0; 2]), "A mixer leaked into B");

    a.host_mut().vm_mut().ctx.globals.syscom.total_play_time = 9876;
    b.host_mut().vm_mut().ctx.globals.syscom.total_play_time = 4321;
    a.save_before_exit()?;
    b.save_before_exit()?;
    ensure!(
        root_a.join("global.sav").is_file() && root_b.join("global.sav").is_file(),
        "explicit local saves absent"
    );
    drop(a);
    drop(b);
    let mut reopened_a = open(files_a, &target_a, &root_a)?;
    let mut reopened_b = open(files_b, &target_b, &root_b)?;
    ensure!(
        reopened_a
            .host_mut()
            .vm_mut()
            .ctx
            .globals
            .syscom
            .total_play_time
            == 9876,
        "A save reopen changed"
    );
    ensure!(
        reopened_b
            .host_mut()
            .vm_mut()
            .ctx
            .globals
            .syscom
            .total_play_time
            == 4321,
        "B save reopen changed"
    );
    ensure!(
        reopened_a.delivered_ms == 0 && reopened_b.delivered_ms == 0,
        "new session inherited stale owner clock"
    );
    Ok(())
}
