// SPDX-License-Identifier: MPL-2.0
// Generated-only interactive fixture, based on the existing public embedded
// provider and exact upstream BP control/input/close contracts. No game files.
use crate::{
    ArchiveSource, EthornellGraphics, EthornellSession, HostConfig, ResourceFiles, UserStore,
};
use std::collections::BTreeMap;
use std::io::{self, Cursor, Read, Seek, SeekFrom};
use std::sync::{Arc, Mutex};

#[derive(Debug)]
struct Bytes(Cursor<Arc<[u8]>>);
impl Read for Bytes {
    fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
        self.0.read(out)
    }
}
impl Seek for Bytes {
    fn seek(&mut self, from: SeekFrom) -> io::Result<u64> {
        self.0.seek(from)
    }
}
impl ArchiveSource for Bytes {
    fn byte_len(&mut self) -> io::Result<u64> {
        Ok(self.0.get_ref().len() as u64)
    }
}

struct Files(Arc<[u8]>);
impl ResourceFiles for Files {
    fn list(&self) -> Vec<(String, u64)> {
        vec![("system.arc".into(), self.0.len() as u64)]
    }
    fn open(&self, path: &str) -> io::Result<Box<dyn ArchiveSource>> {
        if path != "system.arc" {
            return Err(io::Error::from(io::ErrorKind::NotFound));
        }
        Ok(Box::new(Bytes(Cursor::new(self.0.clone()))))
    }
}

#[derive(Default)]
struct Saves(Mutex<BTreeMap<String, Vec<u8>>>);
impl UserStore for Saves {
    fn persist(&self, path: &str, data: Option<&[u8]>) {
        let mut files = self.0.lock().unwrap();
        if let Some(data) = data {
            files.insert(path.to_owned(), data.to_vec());
        } else {
            files.remove(path);
        }
    }
}

fn archive(bp: &[u8]) -> Arc<Files> {
    let mut arc = b"BURIKO ARC20".to_vec();
    arc.extend_from_slice(&1u32.to_le_bytes());
    let mut entry = [0; 128];
    entry[..7].copy_from_slice(b"ipl._bp");
    entry[100..104].copy_from_slice(&(bp.len() as u32).to_le_bytes());
    arc.extend_from_slice(&entry);
    arc.extend_from_slice(bp);
    Arc::new(Files(arc.into()))
}

const READY_TITLE: &str = "Urgal generated ready";
const INPUT_VISUAL_TITLE: &str = "Urgal generated input visual authored";

fn push_int(bp: &mut Vec<u8>, value: i32) {
    bp.push(0x02);
    bp.extend_from_slice(&value.to_le_bytes());
}

fn colored_background(bp: &mut Vec<u8>, bitmap: i32) {
    // Actual upstream BackN binding and full redraw; no host-composited color.
    push_int(bp, bitmap);
    bp.extend_from_slice(&[0x90, 0x40]);
    push_int(bp, 1);
    bp.extend_from_slice(&[0x90, 0x00]);
}

fn interactive_bp(colored: bool) -> Vec<u8> {
    // Source-derived BP: set native close mode then emit the actual title
    // event after initialization. Optional neutral visual fixture uses the
    // upstream generated default logical 800x600 format-1 bitmap creation/fill and BackN
    // ordinary rendering. Desktop black fixture remains unchanged.
    let mut bp = vec![0x02, 1, 0, 0, 0, 0x80, 0x68];
    if colored {
        // Native background manager starts inactive (draws black).
        // Its real Graph90:4C(1,1) enables content, as in upstream tests.
        push_int(&mut bp, 1);
        push_int(&mut bp, 1);
        bp.extend_from_slice(&[0x90, 0x4c]);
        for (bitmap, rgb) in [(1, 0x0000ff), (2, 0xffff00)] {
            for value in [bitmap, 800, 600, 1] {
                push_int(&mut bp, value);
            }
            bp.extend_from_slice(&[0x90, 0x11]);
            push_int(&mut bp, bitmap);
            push_int(&mut bp, rgb);
            bp.extend_from_slice(&[0x90, 0x13]);
        }
        colored_background(&mut bp, 1);
    }
    let title_opcode = bp.len();
    bp.extend_from_slice(&[0x05, 0, 0, 0x80, 0x66]);
    // Yield before sampling the actual Enter class, loop while zero. The
    // colored fixture changes its real graph binding before storing; an
    // independent authored marker follows both operations. The marker proves
    // the script reached the transition, not that the GPU deadline has passed.
    bp.extend_from_slice(&[
        0x80, 0x5f, 0x02, 0, 1, 0, 0, 0x80, 0x1c, 0x06, 0xf7, 0xff, 0x15, 1,
    ]);
    if colored {
        colored_background(&mut bp, 2);
    }
    bp.extend_from_slice(&[0x80, 0x81]); // real global storage
    let visual_title_opcode = if colored {
        let offset = bp.len();
        bp.extend_from_slice(&[0x05, 0, 0, 0x80, 0x66]);
        Some(offset)
    } else {
        None
    };
    bp.extend_from_slice(&[0x80, 0x5f, 0x06, 0xfe, 0xff, 0x14]);
    // PushString displacement is signed from its actual opcode address.
    let literal = i16::try_from(bp.len() - title_opcode).expect("small generated BP");
    bp[title_opcode + 1..title_opcode + 3].copy_from_slice(&literal.to_le_bytes());
    bp.extend_from_slice(READY_TITLE.as_bytes());
    bp.push(0);
    if let Some(opcode) = visual_title_opcode {
        let literal = i16::try_from(bp.len() - opcode).expect("small generated BP");
        bp[opcode + 1..opcode + 3].copy_from_slice(&literal.to_le_bytes());
        bp.extend_from_slice(INPUT_VISUAL_TITLE.as_bytes());
        bp.push(0);
    }
    bp
}

// Source-generated one-pixel RGBX counterexample expanded to a 5x5 tile
// so a 320x240 host target observes an exact 2x2 patch at 0.4x game scale.
fn cached_transition_bp() -> Vec<u8> {
    fn sprite_ptr(bp: &mut Vec<u8>) {
        bp.extend_from_slice(&[0x04, 4, 0]); // u16 frame offset
    }
    fn push_sprite(bp: &mut Vec<u8>) {
        sprite_ptr(bp);
        bp.extend_from_slice(&[0x08, 2]);
    }
    fn new_sprite(bp: &mut Vec<u8>) {
        sprite_ptr(bp);
        bp.extend_from_slice(&[0x90, 0x50, 0x0c, 2, 1]);
        push_sprite(bp);
    }
    fn enable_sprite(bp: &mut Vec<u8>) {
        push_sprite(bp);
        push_int(bp, 1);
        bp.extend_from_slice(&[0x90, 0x54]);
    }

    let mut bp = Vec::new();
    push_int(&mut bp, 1);
    bp.extend_from_slice(&[0x80, 0x68]); // native close mode
    push_int(&mut bp, 4);
    bp.push(0x11); // reserve guest frame space for the sprite handle
    for value in [1, 1] {
        push_int(&mut bp, value);
    }
    bp.extend_from_slice(&[0x90, 0x4c]); // enable the real background manager
    for (bitmap, width, height, format, color) in [
        (1, 800, 600, 1, 0x000a_0a0a),
        (4, 5, 5, 1, 0x000a_0a0a),
        (2, 5, 5, 2, 0xffc8_0000u32 as i32),
        (3, 5, 5, 2, 0x8028_0000u32 as i32),
    ] {
        for value in [bitmap, width, height, format] {
            push_int(&mut bp, value);
        }
        bp.extend_from_slice(&[0x90, 0x11]);
        push_int(&mut bp, bitmap);
        push_int(&mut bp, color);
        bp.extend_from_slice(&[0x90, 0x13]); // format 2 preserves all four ARGB bytes
    }
    // Actual upstream BP 7F fuses the two inputs into the RGBX bitmap.
    for value in [4, 2, 3, 128, 0] {
        push_int(&mut bp, value);
    }
    bp.push(0x7f);
    // Graph90:58 materializes the cache; the ordinary renderer composites it.
    new_sprite(&mut bp);
    for value in [200, 100, 2, 3, 128, 0, 123, 1] {
        push_int(&mut bp, value);
    }
    bp.extend_from_slice(&[0x90, 0x58]);
    enable_sprite(&mut bp);
    // Show the actual fused control through a separate ordinary opaque sprite.
    new_sprite(&mut bp);
    for value in [400, 100, 4, 128, 0, 124] {
        push_int(&mut bp, value);
    }
    bp.extend_from_slice(&[0x90, 0x56]);
    enable_sprite(&mut bp);
    colored_background(&mut bp, 1);
    let title_opcode = bp.len();
    bp.extend_from_slice(&[0x05, 0, 0, 0x80, 0x66]);
    bp.extend_from_slice(&[0x80, 0x5f, 0x06, 0xfe, 0xff, 0x14]);
    let literal = i16::try_from(bp.len() - title_opcode).expect("small generated BP");
    bp[title_opcode + 1..title_opcode + 3].copy_from_slice(&literal.to_le_bytes());
    bp.extend_from_slice(READY_TITLE.as_bytes());
    bp.push(0);
    bp
}

use ethornell_vm::core::{EthornellError, Result};

/// The exact generated-only interactive scene and its exclusive in-memory
/// store. This module is absent from the default independent adapter build.
pub struct InteractiveFixture {
    session: EthornellSession,
    store: Arc<Saves>,
    ready: bool,
    colored: bool,
    input_visual_authored: bool,
}
impl InteractiveFixture {
    pub fn open(graphics: EthornellGraphics<'_>) -> Result<Self> {
        Self::open_impl(graphics, false)
    }

    /// Authored generated visual control, no external bitmap/audio assets.
    pub fn open_colored(graphics: EthornellGraphics<'_>) -> Result<Self> {
        Self::open_impl(graphics, true)
    }

    /// Generated-only cached mode-1 and fused bitmap witness.
    pub fn open_cached_transition(graphics: EthornellGraphics<'_>) -> Result<Self> {
        Self::open_bp(graphics, &cached_transition_bp(), false)
    }

    fn open_impl(graphics: EthornellGraphics<'_>, colored: bool) -> Result<Self> {
        Self::open_bp(graphics, &interactive_bp(colored), colored)
    }

    fn open_bp(graphics: EthornellGraphics<'_>, bp: &[u8], colored: bool) -> Result<Self> {
        let store = Arc::new(Saves::default());
        let session = EthornellSession::open(
            HostConfig::new("game", "user"),
            "system.arc:ipl._bp",
            archive(bp),
            store.clone(),
            vec![],
            graphics,
        )?;
        Ok(Self {
            session,
            store,
            ready: false,
            colored,
            input_visual_authored: false,
        })
    }
    pub fn session_mut(&mut self) -> &mut EthornellSession {
        &mut self.session
    }
    pub fn ready(&self) -> bool {
        self.ready
    }
    pub fn input_visual_authored(&self) -> bool {
        self.input_visual_authored
    }
    pub fn saved(&self) -> bool {
        self.store
            .0
            .lock()
            .unwrap()
            .iter()
            .any(|(key, data)| key.eq_ignore_ascii_case("BGI.gdb") && !data.is_empty())
    }
    /// This authored fixture never requests a confirmation or host dialog.
    /// Fail explicitly if it does; never fabricate a response.
    pub fn drain_events(&mut self) -> Result<usize> {
        let mut closed = 0;
        while let Some(event) = self.session.poll_event() {
            match event.kind {
                1 => (),
                4 if event.text == READY_TITLE && !self.ready => self.ready = true,
                4 if event.text == INPUT_VISUAL_TITLE
                    && self.colored
                    && self.ready
                    && !self.input_visual_authored
                    && self.saved() =>
                {
                    self.input_visual_authored = true;
                }
                4 => {
                    return Err(EthornellError::Other(
                        "unexpected generated readiness title".into(),
                    ));
                }
                3 => closed += 1,
                _ => {
                    return Err(EthornellError::Other(format!(
                        "unexpected generated host event {}",
                        event.kind
                    )));
                }
            }
        }
        Ok(closed)
    }
    pub fn finish(self) -> Result<()> {
        if !self.session.is_closed() {
            return Err(EthornellError::Other("generated fixture not closed".into()));
        }
        drop(self.session);
        if Arc::strong_count(&self.store) != 1 {
            return Err(EthornellError::Other(
                "generated upstream store still owned".into(),
            ));
        }
        Ok(())
    }
}
