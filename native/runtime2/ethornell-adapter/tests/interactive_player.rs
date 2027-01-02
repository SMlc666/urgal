//! Actual generated interactive upstream engine -> host-owned GPU target.
use std::{sync::mpsc, time::Duration};
use urgal_ethornell_native_adapter::{EthornellGraphics, generated_player::InteractiveFixture};

const WIDTH: u32 = 320;
const HEIGHT: u32 = 240;
const ROW: u32 = WIDTH * 4;
const BYTES: u64 = (ROW * HEIGHT) as u64;
fn target(device: &wgpu::Device) -> wgpu::Texture {
    device.create_texture(&wgpu::TextureDescriptor {
        label: Some("generated direct Ethornell target"),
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
            | wgpu::TextureUsages::COPY_DST
            | wgpu::TextureUsages::COPY_SRC,
        view_formats: &[],
    })
}
fn readback(device: &wgpu::Device, queue: &wgpu::Queue, target: &wgpu::Texture) -> Vec<u8> {
    let buffer = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("generated target witness"),
        size: BYTES,
        usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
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
    device
        .poll(wgpu::PollType::Wait {
            submission_index: Some(submission),
            timeout: Some(Duration::from_secs(10)),
        })
        .unwrap();
    rx.recv_timeout(Duration::from_secs(2)).unwrap().unwrap();
    buffer.slice(..).get_mapped_range().unwrap().to_vec()
}
fn render_pixels(
    game: &mut InteractiveFixture,
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    target: &wgpu::Texture,
) -> Vec<u8> {
    queue.write_texture(
        target.as_image_copy(),
        &[255, 0, 255, 255].repeat((WIDTH * HEIGHT) as usize),
        wgpu::TexelCopyBufferLayout {
            offset: 0,
            bytes_per_row: Some(ROW),
            rows_per_image: Some(HEIGHT),
        },
        target.size(),
    );
    assert!(
        readback(device, queue, target)
            .as_chunks::<4>()
            .0
            .iter()
            .all(|p| *p == [255, 0, 255, 255])
    );
    let mut encoder = device.create_command_encoder(&Default::default());
    game.session_mut()
        .render_to(&target.create_view(&Default::default()), &mut encoder)
        .unwrap();
    queue.submit([encoder.finish()]);
    let pixels = readback(device, queue, target);
    assert_eq!(pixels.len(), BYTES as usize);
    pixels
}
fn render(
    game: &mut InteractiveFixture,
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    target: &wgpu::Texture,
) {
    let pixels = render_pixels(game, device, queue, target);
    assert_eq!(pixels.len(), BYTES as usize);
    assert!(
        pixels
            .as_chunks::<4>()
            .0
            .iter()
            .all(|p| p[..3] == [0, 0, 0]),
        "unexpected generated empty-scene GPU pixels"
    );
}
#[test]
fn generated_interactive_enter_controls_real_storage_and_close() {
    let instance =
        wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle().with_env());
    let adapter = pollster::block_on(instance.request_adapter(&Default::default())).unwrap();
    let info = adapter.get_info();
    assert_eq!(info.device_type, wgpu::DeviceType::Cpu);
    assert!(info.name.to_ascii_lowercase().contains("llvmpipe"));
    let (device, queue) = pollster::block_on(adapter.request_device(&Default::default())).unwrap();
    let mut game = InteractiveFixture::open(EthornellGraphics {
        device: &device,
        queue: &queue,
        format: wgpu::TextureFormat::Rgba8Unorm,
        width: WIDTH,
        height: HEIGHT,
    })
    .unwrap();
    let output = target(&device);
    for t in [0, 16_000_000, 32_000_000, 48_000_000] {
        game.session_mut().step(t).unwrap();
        assert_eq!(game.drain_events().unwrap(), 0);
        assert!(game.session_mut().take_pcm().iter().all(|p| *p == [0.0; 2]));
        assert!(
            !game.session_mut().is_closed() && !game.saved(),
            "untriggered scene prematurely saved or closed"
        );
    }
    render(&mut game, &device, &queue, &output);
    game.session_mut().input(4, 0.0, 0.0, 13, 0.0).unwrap();
    game.session_mut().input(5, 0.0, 0.0, 13, 0.0).unwrap();
    for t in [64_000_000, 80_000_000, 96_000_000] {
        game.session_mut().step(t).unwrap();
        assert_eq!(game.drain_events().unwrap(), 0);
        assert!(game.session_mut().take_pcm().iter().all(|p| *p == [0.0; 2]));
        assert!(!game.session_mut().is_closed());
    }
    assert!(
        game.saved(),
        "Enter must cause actual BP global storage write"
    );
    render(&mut game, &device, &queue, &output);
    game.session_mut().request_close().unwrap();
    assert_eq!(game.drain_events().unwrap(), 1);
    game.finish().unwrap();
    println!(
        "ETHORNELL_INTERACTIVE_GENERATED_PASS backend={:?} pixels={} input_to_store=1 closed=1",
        info.backend,
        WIDTH * HEIGHT * 2
    );
}

#[test]
fn generated_authored_visual_changes_only_after_ordinary_enter() {
    let instance =
        wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle().with_env());
    let adapter = pollster::block_on(instance.request_adapter(&Default::default())).unwrap();
    let info = adapter.get_info();
    assert_eq!(info.device_type, wgpu::DeviceType::Cpu);
    assert!(info.name.to_ascii_lowercase().contains("llvmpipe"));
    let (device, queue) = pollster::block_on(adapter.request_device(&Default::default())).unwrap();
    let mut game = InteractiveFixture::open_colored(EthornellGraphics {
        device: &device,
        queue: &queue,
        format: wgpu::TextureFormat::Rgba8Unorm,
        width: WIDTH,
        height: HEIGHT,
    })
    .unwrap();
    let output = target(&device);
    for t in [0, 16_000_000] {
        game.session_mut().step(t).unwrap();
        assert_eq!(game.drain_events().unwrap(), 0);
        assert!(!game.saved());
        assert!(!game.input_visual_authored());
    }
    assert!(game.ready());
    assert_eq!(game.session_mut().logical_size(), [800, 600]);
    let center = (HEIGHT as usize / 2 * WIDTH as usize + WIDTH as usize / 2) * 4;
    let before = render_pixels(&mut game, &device, &queue, &output);

    assert!(
        before
            .as_chunks::<4>()
            .0
            .iter()
            .all(|p| *p == [0, 0, 255, 255]),
        "actual authored blue background differs: first={:?} center={:?}",
        &before[..4],
        &before[center..center + 4]
    );
    game.session_mut().input(4, 0.0, 0.0, 13, 0.0).unwrap();
    game.session_mut().input(5, 0.0, 0.0, 13, 0.0).unwrap();
    // Input arrives one millisecond after the initial actual retained
    // frame. The real store and authored transition can complete before the
    // pinned 16ms scene redraw deadline. Do not equate either with pixels.
    game.session_mut().step(17_000_000).unwrap();
    assert_eq!(game.drain_events().unwrap(), 0);
    assert!(game.saved() && game.input_visual_authored());
    let early = render_pixels(&mut game, &device, &queue, &output);
    assert_eq!(
        early, before,
        "the pre-deadline encoded frame is still retained blue"
    );
    game.session_mut().step(33_000_000).unwrap();
    assert_eq!(game.drain_events().unwrap(), 0);
    let after = render_pixels(&mut game, &device, &queue, &output);
    assert!(
        after
            .as_chunks::<4>()
            .0
            .iter()
            .all(|p| *p == [255, 255, 0, 255]),
        "actual authored yellow background differs: first={:?} center={:?}",
        &after[..4],
        &after[center..center + 4]
    );
    game.session_mut().request_close().unwrap();
    assert_eq!(game.drain_events().unwrap(), 1);
    game.finish().unwrap();
    println!(
        "ETHORNELL_AUTHORED_DEADLINE_PASS backend={:?} retained_pixels={} due_pixels={}",
        info.backend,
        WIDTH * HEIGHT,
        WIDTH * HEIGHT
    );
    println!(
        "ETHORNELL_AUTHORED_COLOR_PASS backend={:?} pixels=153600 input_to_store=1 closed=1",
        info.backend
    );
}

#[test]
fn generated_cached_transition_and_fused_bitmap_replay() {
    let instance =
        wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle().with_env());
    let adapter = pollster::block_on(instance.request_adapter(&Default::default())).unwrap();
    let info = adapter.get_info();
    assert_eq!(info.device_type, wgpu::DeviceType::Cpu);
    assert!(info.name.to_ascii_lowercase().contains("llvmpipe"));
    let (device, queue) = pollster::block_on(adapter.request_device(&Default::default())).unwrap();
    let mut fixture = InteractiveFixture::open_cached_transition(EthornellGraphics {
        device: &device,
        queue: &queue,
        format: wgpu::TextureFormat::Rgba8Unorm,
        width: WIDTH,
        height: HEIGHT,
    })
    .unwrap();
    for t in [0, 16_000_000, 32_000_000] {
        fixture.session_mut().step(t).unwrap();
        assert_eq!(fixture.drain_events().unwrap(), 0);
    }
    assert!(fixture.ready());
    assert_eq!(fixture.session_mut().logical_size(), [800, 600]);
    let output = target(&device);
    let pixels = render_pixels(&mut fixture, &device, &queue, &output);
    let mut witnesses = [0, 0];
    for (i, pixel) in pixels.as_chunks::<4>().0.iter().enumerate() {
        let x = i as u32 % WIDTH;
        let y = i as u32 / WIDTH;
        let expected = match (x, y) {
            (80..=81, 40..=41) => {
                witnesses[0] += 1;
                // The cached bitmap is [146,0,0,191]. The actual direct
                // renderer blends normalized attachment bytes, not the
                // CPU bitmap kernel's 7-bit integer truncation.
                [112, 3, 3, 255]
            }
            (160..=161, 40..=41) => {
                witnesses[1] += 1;
                [111, 2, 2, 255]
            }
            _ => [10, 10, 10, 255],
        };
        assert_eq!(*pixel, expected, "generated pixel at {x},{y}");
    }
    assert_eq!(witnesses, [4, 4]);
    fixture.session_mut().request_close().unwrap();
    assert_eq!(fixture.drain_events().unwrap(), 1);
    fixture.finish().unwrap();
    println!(
        "ETHORNELL_CACHED_TRANSITION_PASS backend={:?} pixels=76800 cached=112,3,3,255 fused=111,2,2,255",
        info.backend,
    );
}
