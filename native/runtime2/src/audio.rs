use std::{
    sync::{
        Arc,
        atomic::{AtomicBool, AtomicUsize, Ordering},
    },
    thread,
    time::{Duration, Instant},
};

use anyhow::{Result, ensure};
use miniaudio::{Backend, Context, Device, DeviceConfig, DeviceType, Format};
use rtrb::RingBuffer;

const SAMPLE_RATE: u32 = 48_000;
const WITNESS_FRAMES: usize = 1_024;

// Non-musical transport witness. The independent channel pattern detects swapped
// channels, lost frames and duplicates; its amplitude is intentionally low.
fn witness_frame(index: usize) -> [f32; 2] {
    [
        ((index % 31) as f32 - 15.0) / 2_048.0,
        ((index % 23) as f32 - 11.0) / 4_096.0,
    ]
}

/// Tests a real miniaudio playback callback. Null is selected explicitly for CI,
/// never implicitly accepted as proof of a physical output device.
pub(crate) fn smoke(null: bool) -> Result<()> {
    let (mut producer, mut consumer) = RingBuffer::<[f32; 2]>::new(WITNESS_FRAMES);
    for index in 0..WITNESS_FRAMES {
        producer
            .push(witness_frame(index))
            .map_err(|_| anyhow::anyhow!("PCM ring filled unexpectedly"))?;
    }

    let backends: &[Backend] = if null { &[Backend::Null] } else { &[] };
    let context =
        Context::new(backends, None).map_err(|e| anyhow::anyhow!("miniaudio context: {e:?}"))?;
    let mut config = DeviceConfig::new(DeviceType::Playback);
    config.playback_mut().set_format(Format::F32);
    config.playback_mut().set_channels(2);
    config.set_sample_rate(SAMPLE_RATE);
    let mut device = Device::new(Some(context), &config)
        .map_err(|e| anyhow::anyhow!("miniaudio playback device: {e:?}"))?;
    let backend = device.context().backend();
    ensure!(
        null == (backend == Backend::Null),
        "unexpected miniaudio backend: {backend:?}"
    );

    let count = Arc::new(AtomicUsize::new(0));
    let error = Arc::new(AtomicBool::new(false));
    let callback_count = Arc::clone(&count);
    let callback_error = Arc::clone(&error);
    let mut cursor = 0;
    device.set_data_callback(move |_, output, _| {
        let samples = output.as_samples_mut::<f32>();
        let (frames, remainder) = samples.as_chunks_mut::<2>();
        if !remainder.is_empty() {
            remainder.fill(0.0);
            callback_error.store(true, Ordering::Relaxed);
        }
        for stereo in frames {
            let pcm = if let Ok(frame) = consumer.pop() {
                if frame != witness_frame(cursor) {
                    callback_error.store(true, Ordering::Relaxed);
                }
                cursor += 1;
                frame
            } else {
                [0.0; 2]
            };
            *stereo = pcm;
        }
        callback_count.store(cursor, Ordering::Release);
    });
    device
        .start()
        .map_err(|e| anyhow::anyhow!("start miniaudio playback: {e:?}"))?;
    let start = Instant::now();
    while count.load(Ordering::Acquire) < WITNESS_FRAMES && start.elapsed() < Duration::from_secs(3)
    {
        thread::sleep(Duration::from_millis(2));
    }
    device
        .stop()
        .map_err(|e| anyhow::anyhow!("stop miniaudio playback: {e:?}"))?;
    let delivered = count.load(Ordering::Acquire);
    ensure!(
        delivered == WITNESS_FRAMES && !error.load(Ordering::Relaxed),
        "audio witness got {delivered}/{WITNESS_FRAMES} exact stereo frames"
    );
    println!("audio PASS backend={backend:?} rate={SAMPLE_RATE} frames={delivered}");
    Ok(())
}
