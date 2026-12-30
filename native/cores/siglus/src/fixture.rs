// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Asset-free runtime fixture generators for Siglus, AVG32, and UK2.
//!
//! Formats match upstream `xmoezzz/siglus_rs` (`scene_fixture.rs` and
//! `avg32/tests/synthetic.rs`) with zero copyrighted resources.

use std::fs;
use std::io;
use std::path::Path;

use siglus_scene_vm::formats::keys::GAMEEXE_KEY;
use siglus_scene_vm::runtime::constants::{cd, op};
use siglus_scene_vm::runtime::forms::codes;

fn put(out: &mut [u8], word: usize, value: usize) {
    out[word * 4..word * 4 + 4].copy_from_slice(&(value as i32).to_le_bytes());
}

fn put_at(out: &mut [u8], offset: usize, value: usize) {
    out[offset..offset + 4].copy_from_slice(&(value as i32).to_le_bytes());
}

/// Native LZSS container holding only literal runs.
pub fn literals(raw: &[u8]) -> Vec<u8> {
    let mut out = vec![0; 8];
    for chunk in raw.chunks(8) {
        out.push(((1u16 << chunk.len()) - 1) as u8);
        out.extend_from_slice(chunk);
    }
    let len = out.len();
    put(&mut out, 0, len);
    put(&mut out, 1, raw.len());
    out
}

/// Encrypted native `Gameexe.dat` with the given screen dimensions and menu scene.
pub fn gameexe_with_size(width: u32, height: u32, menu: &str) -> Vec<u8> {
    let text = format!(
        "#SCREEN_SIZE={width},{height}\r\n#START_SCENE=\"start\",0\r\n#MENU_SCENE=\"{menu}\",0\r\n"
    );
    gameexe_from_text(&text)
}

fn gameexe_from_text(text: &str) -> Vec<u8> {
    let utf16: Vec<u8> = text.encode_utf16().flat_map(u16::to_le_bytes).collect();
    let packed = literals(&utf16);
    let mut out = vec![0; 8]; // native header version=0, exe-key mode=0
    out.extend(
        packed
            .iter()
            .enumerate()
            .map(|(i, b)| b ^ GAMEEXE_KEY[i % 256]),
    );
    out
}

/// One compiled Siglus scene: `code` starts at z-label 0; strings use the native XOR codec.
pub fn scene_chunk(code: &[u8], strings: &[&str]) -> Vec<u8> {
    let index = 132 + code.len();
    let string_base = index + strings.len() * 8;
    let mut out = vec![0; string_base];
    out[132..index].copy_from_slice(code);
    let mut units = 0;
    for (id, text) in strings.iter().enumerate() {
        let chars: Vec<u16> = text.encode_utf16().collect();
        put_at(&mut out, index + id * 8, units);
        put_at(&mut out, index + id * 8 + 4, chars.len());
        for ch in &chars {
            out.extend_from_slice(&(ch ^ (28807u32.wrapping_mul(id as u32) as u16)).to_le_bytes());
        }
        units += chars.len();
    }
    let flags = out.len();
    out.extend_from_slice(&42i32.to_le_bytes());
    let labels = out.len();
    out.extend_from_slice(&0i32.to_le_bytes());
    let end = out.len();
    for word in [3, 5, 7, 9, 11, 13, 15, 17, 19, 21, 23, 25, 27, 29, 31] {
        put(&mut out, word, end);
    }
    put(&mut out, 0, 132);
    put(&mut out, 1, 132);
    put(&mut out, 2, code.len());
    put(&mut out, 3, index);
    put(&mut out, 4, strings.len());
    put(&mut out, 5, string_base);
    put(&mut out, 6, strings.len());
    put(&mut out, 7, labels);
    put(&mut out, 8, 1);
    put(&mut out, 9, labels);
    put(&mut out, 10, 1);
    put(&mut out, 31, flags);
    put(&mut out, 32, 1);
    out
}

/// Uncompressed easy-link `Scene.pck` containing the named scene chunks in order.
pub fn scene_pack(scenes: &[(&str, Vec<u8>)]) -> Vec<u8> {
    let name_index = 92;
    let name_data = name_index + scenes.len() * 8;
    let mut out = vec![0; name_data];
    let mut units = 0;
    for (i, (name, _)) in scenes.iter().enumerate() {
        put(&mut out, name_index / 4 + i * 2, units);
        put(&mut out, name_index / 4 + i * 2 + 1, name.len());
        for ch in name.encode_utf16() {
            out.extend_from_slice(&ch.to_le_bytes());
        }
        units += name.len();
    }
    let data_index = out.len();
    out.resize(data_index + scenes.len() * 8, 0);
    let data_base = out.len();
    for (i, (_, chunk)) in scenes.iter().enumerate() {
        let offset = out.len() - data_base;
        out[data_index + i * 8..data_index + i * 8 + 4]
            .copy_from_slice(&(offset as i32).to_le_bytes());
        out[data_index + i * 8 + 4..data_index + i * 8 + 8]
            .copy_from_slice(&(chunk.len() as i32).to_le_bytes());
        out.extend_from_slice(chunk);
    }
    put(&mut out, 0, 92);
    for word in [1, 3, 5, 7, 9, 11] {
        put(&mut out, word, 92);
    }
    put(&mut out, 13, name_index);
    put(&mut out, 14, scenes.len());
    put(&mut out, 15, name_data);
    put(&mut out, 16, scenes.len());
    put(&mut out, 17, data_index);
    put(&mut out, 18, scenes.len());
    put(&mut out, 19, data_base);
    put(&mut out, 20, scenes.len());
    out
}

/// Minimal Siglus bytecode assembler matching upstream `scene_fixture::Code`.
#[derive(Default)]
pub struct Code(pub Vec<u8>);

impl Code {
    fn word(&mut self, value: i32) -> &mut Self {
        self.0.extend_from_slice(&value.to_le_bytes());
        self
    }

    pub fn line(&mut self, line: i32) -> &mut Self {
        self.0.push(cd::NL);
        self.word(line)
    }

    /// `element(int args...)` as a void `CD_COMMAND`.
    pub fn command(&mut self, element: &[i32], args: &[i32]) -> &mut Self {
        self.typed_command(
            element,
            &args
                .iter()
                .map(|&value| (codes::FM_INT, value))
                .collect::<Vec<_>>(),
        )
    }

    /// Void integer command with a final integer-list argument, using the
    /// compiler's recursive FM_LIST operand descriptors.
    pub fn command_with_int_list(
        &mut self,
        element: &[i32],
        args: &[i32],
        list: &[i32],
    ) -> &mut Self {
        let typed = args
            .iter()
            .map(|&value| (codes::FM_INT, value))
            .collect::<Vec<_>>();
        self.typed_command_with_int_list(element, &typed, list)
    }

    pub fn typed_command_with_int_list(
        &mut self,
        element: &[i32],
        args: &[(i32, i32)],
        list: &[i32],
    ) -> &mut Self {
        self.typed_command_with_int_list_named(element, args, list, &[])
    }

    /// Append integer named arguments after the positional list; CD_COMMAND
    /// descriptors and named ids follow the VM's reverse stack order.
    pub fn typed_command_with_int_list_named(
        &mut self,
        element: &[i32],
        args: &[(i32, i32)],
        list: &[i32],
        named: &[(i32, i32)],
    ) -> &mut Self {
        self.0.push(cd::ELM_POINT);
        for &code in element {
            self.0.push(cd::PUSH);
            self.word(codes::FM_INT).word(code);
        }
        for &(form, value) in args {
            self.0.push(cd::PUSH);
            self.word(form).word(value);
        }
        for &value in list {
            self.0.push(cd::PUSH);
            self.word(codes::FM_INT).word(value);
        }
        for &(_, value) in named {
            self.0.push(cd::PUSH);
            self.word(codes::FM_INT).word(value);
        }
        self.0.push(cd::COMMAND);
        self.word(0).word((args.len() + 1 + named.len()) as i32);
        for _ in named {
            self.word(codes::FM_INT);
        }
        self.word(codes::FM_LIST).word(list.len() as i32);
        for _ in list {
            self.word(codes::FM_INT);
        }
        for &(form, _) in args.iter().rev() {
            self.word(form);
        }
        self.word(named.len() as i32);
        for &(id, _) in named.iter().rev() {
            self.word(id);
        }
        self.word(codes::FM_VOID)
    }

    fn typed_command(&mut self, element: &[i32], args: &[(i32, i32)]) -> &mut Self {
        self.typed_command_overload(element, 0, args)
    }

    /// Explicit overload for authored source-only oracle fixtures.
    pub fn typed_command_overload(
        &mut self,
        element: &[i32],
        overload: i32,
        args: &[(i32, i32)],
    ) -> &mut Self {
        self.0.push(cd::ELM_POINT);
        for &code in element {
            self.0.push(cd::PUSH);
            self.word(codes::FM_INT).word(code);
        }
        for &(form, value) in args {
            self.0.push(cd::PUSH);
            self.word(form).word(value);
        }
        self.0.push(cd::COMMAND);
        self.word(overload).word(args.len() as i32);
        // The compiled operand descriptors are popped from the value stack.
        for &(form, _) in args.iter().rev() {
            self.word(form);
        }
        self.word(0).word(codes::FM_VOID)
    }

    pub fn eof(&mut self) -> Vec<u8> {
        self.0.push(cd::EOF);
        std::mem::take(&mut self.0)
    }
}

/// Write a real compiled asset-free Siglus project (`Gameexe.dat` + `Scene.pck`).
pub fn write_siglus_fixture(dir: &Path, width: u32, height: u32) -> io::Result<()> {
    fs::create_dir_all(dir)?;
    let start = Code::default().line(1).eof();
    let menu = Code::default().line(7).eof();
    fs::write(
        dir.join("Scene.pck"),
        scene_pack(&[
            ("start", scene_chunk(&start, &[])),
            ("menu", scene_chunk(&menu, &[])),
        ]),
    )?;
    fs::write(
        dir.join("Gameexe.dat"),
        gameexe_with_size(width, height, "menu"),
    )?;
    Ok(())
}

/// Generated authored startup and menu, with independently selectable default names.
pub fn write_siglus_boot_fixture(
    dir: &Path,
    start_name: &str,
    menu_name: &str,
    config: Option<&[u8]>,
    start_wait: bool,
) -> io::Result<()> {
    fs::create_dir_all(dir)?;
    let mut start = Code::default();
    start.line(1);
    if start_wait {
        start.command(&[codes::ELM_GLOBAL_KEY, codes::ELM_KEYLIST_WAIT_FORCE], &[]);
    }
    let wait = [codes::ELM_GLOBAL_KEY, codes::ELM_KEYLIST_WAIT_FORCE];
    let mut menu = Code::default();
    menu.line(7).command(&wait, &[]);
    menu.0.push(cd::EOF);
    let label_one = menu.0.len() as i32;
    menu.line(9).command(&wait, &[]);
    let mut menu_chunk = scene_chunk(&menu.eof(), &[]);
    let labels = menu_chunk.len();
    menu_chunk.extend([0_i32, label_one].into_iter().flat_map(i32::to_le_bytes));
    put(&mut menu_chunk, 9, labels);
    put(&mut menu_chunk, 10, 2);
    fs::write(
        dir.join("Scene.pck"),
        scene_pack(&[
            (menu_name, menu_chunk),
            (start_name, scene_chunk(&start.eof(), &[])),
        ]),
    )?;
    if let Some(config) = config {
        fs::write(dir.join("Gameexe.ini"), config)?;
    }
    Ok(())
}

/// Generated ordinary GLOBAL.RETURNMENU command. Its following instruction is
/// deliberately visible if a host ignores the native procedure boundary.
pub fn write_siglus_returnmenu_fixture(dir: &Path, target_warning: bool) -> io::Result<()> {
    write_siglus_returnmenu_layer_fixture(dir, target_warning, 0)
}

pub fn write_siglus_returnmenu_layer_fixture(
    dir: &Path,
    target_warning: bool,
    layer: i32,
) -> io::Result<()> {
    use codes::*;
    fs::create_dir_all(dir)?;
    let rect = [
        ELM_GLOBAL_FRONT,
        ELM_STAGE_OBJECT,
        ELM_ARRAY,
        0,
        ELM_OBJECT_CREATE_RECT,
    ];
    let wait = [ELM_GLOBAL_KEY, ELM_KEYLIST_WAIT_FORCE];
    let mut entry = Code::default();
    entry
        .line(1)
        .command(&rect, &[0, 0, 64, 64, 224, 32, 64, 255, 1]);
    entry.typed_command_overload(
        &[
            ELM_GLOBAL_FRONT,
            ELM_STAGE_OBJECT,
            ELM_ARRAY,
            0,
            ELM_OBJECT_LAYER,
        ],
        1,
        &[(FM_INT, layer)],
    );
    if target_warning {
        entry.typed_command_overload(&[ELM_GLOBAL_RETURNMENU], 1, &[(FM_STR, 0)]);
    } else {
        entry.command(&[ELM_GLOBAL_RETURNMENU], &[]);
    }
    entry
        .line(2)
        .command(&rect, &[0, 0, 64, 64, 32, 224, 64, 255, 1])
        // A host which ignores RETURNMENU must not accidentally look ready:
        // only the actual authored MENU contains an admitted input wait.
        .command(&[ELM_GLOBAL_TIMEWAIT], &[60_000]);
    let menu = Code::default()
        .line(7)
        .command(&rect, &[0, 0, 64, 64, 64, 32, 224, 255, 1])
        .command(&wait, &[])
        .eof();
    let target = Code::default().line(9).command(&wait, &[]).eof();
    fs::write(
        dir.join("Scene.pck"),
        scene_pack(&[
            ("entry", scene_chunk(&entry.eof(), &["other"])),
            ("title", scene_chunk(&menu, &[])),
            ("other", scene_chunk(&target, &[])),
        ]),
    )?;
    fs::write(dir.join("Gameexe.ini"), b"#SCREEN_SIZE=160,120\n#START_SCENE=\"entry\",0\n#MENU_SCENE=\"title\",0\n#LOAD.WIPE=0,96\n")
}

/// Authored empty message-reveal waits complete before the next DISP.
/// No time advances between these VM procedure boundaries.
pub fn write_siglus_empty_reveal_pump_fixture(dir: &Path) -> io::Result<()> {
    use codes::*;
    fs::create_dir_all(dir)?;
    let mut code = Code::default();
    let wait_msg = [
        ELM_GLOBAL_FRONT,
        ELM_STAGE_MWND,
        ELM_ARRAY,
        0,
        ELM_MWND_WAIT_MSG,
    ];
    let rect = [
        ELM_GLOBAL_FRONT,
        ELM_STAGE_OBJECT,
        ELM_ARRAY,
        0,
        ELM_OBJECT_CREATE_RECT,
    ];
    code.line(1).command(
        &[ELM_GLOBAL_STAGE, ELM_ARRAY, 1, ELM_STAGE_CREATE_MWND],
        &[1],
    );
    for line in 1..=4 {
        code.line(line).command(&wait_msg, &[]);
    }
    code.line(5)
        .command(&rect, &[0, 0, 64, 64, 20, 160, 240, 255, 1])
        .command(&[ELM_GLOBAL_DISP], &[])
        .line(6)
        .command(&[ELM_GLOBAL_KEY, ELM_KEYLIST_WAIT_FORCE], &[]);
    fs::write(
        dir.join("Scene.pck"),
        scene_pack(&[("entry", scene_chunk(&code.eof(), &[]))]),
    )?;
    fs::write(
        dir.join("Gameexe.ini"),
        b"#SCREEN_SIZE=160,120\n#START_SCENE=\"entry\",0\n#MENU_SCENE=\"entry\",0\n",
    )
}

/// Genuine authored DISP loop. Every submitted frame crosses a native proc
/// boundary but the program never offers input, for progression observation.
pub fn write_siglus_activity_progress_fixture(dir: &Path) -> io::Result<()> {
    fs::create_dir_all(dir)?;
    let mut code = Code::default();
    code.line(1).command(&[codes::ELM_GLOBAL_DISP], &[]);
    code.0.push(cd::GOTO);
    code.word(0);
    fs::write(
        dir.join("Scene.pck"),
        scene_pack(&[("start", scene_chunk(&code.eof(), &[]))]),
    )?;
    fs::write(
        dir.join("Gameexe.ini"),
        b"#SCREEN_SIZE=160,120\n#START_SCENE=\"start\",0\n#MENU_SCENE=\"start\",0\n",
    )
}

/// Ordinary message-window GLOBAL.SEL with uncompressed generated rows.
/// Only the actual authored native choice may select its distinct successor.
pub fn write_siglus_mwnd_choice_fixture(dir: &Path, single: bool) -> io::Result<()> {
    use codes::*;
    fs::create_dir_all(dir)?;
    let mut code = Code::default();
    code.line(1);
    // Real normal GLOBAL.SEL command. Row 1 is a nonselectable item, so
    // the native result index must remain 0 or 2 rather than compressed 0/1.
    let args = if single {
        vec![(FM_STR, 0), (FM_INT, 1), (FM_STR, 1), (FM_INT, 0)]
    } else {
        vec![
            (FM_STR, 0),
            (FM_INT, 1),
            (FM_STR, 1),
            (FM_INT, 0),
            (FM_STR, 2),
            (FM_INT, 1),
        ]
    };
    code.typed_command(&[ELM_GLOBAL_SEL], &args);
    let end = code.0.len();
    code.0[end - 4..].copy_from_slice(&FM_INT.to_le_bytes());
    // MWND.SEL requests the authored native read-flag DWORD just as PRINT.
    code.word(0);
    for (label, index) in [(1, 0), (2, 2)] {
        code.0.push(cd::COPY);
        code.word(FM_INT);
        code.0.push(cd::PUSH);
        code.word(FM_INT).word(index);
        code.0.push(cd::OPERATE_2);
        code.word(FM_INT).word(FM_INT);
        code.0.push(op::EQUAL);
        code.0.push(cd::GOTO_TRUE);
        code.word(label);
    }
    code.0.push(cd::EOF);
    let a = code.0.len() as i32;
    code.0.push(cd::POP);
    code.word(FM_INT);
    code.line(2)
        .command(&[ELM_GLOBAL_KEY, ELM_KEYLIST_WAIT_FORCE], &[]);
    code.0.push(cd::EOF);
    let b = code.0.len() as i32;
    code.0.push(cd::POP);
    code.word(FM_INT);
    code.line(3)
        .command(&[ELM_GLOBAL_SCRIPT, ELM_SCRIPT_SET_KEY_DISABLE], &[13])
        .command(&[ELM_GLOBAL_KEY, ELM_KEYLIST_WAIT_FORCE], &[]);
    let mut body = scene_chunk(&code.eof(), &["Choice A", "Unselectable", "Choice B"]);
    let labels = body.len();
    for address in [0, a, b] {
        body.extend(address.to_le_bytes());
    }
    put(&mut body, 7, labels);
    put(&mut body, 8, 3);
    fs::write(dir.join("Scene.pck"), scene_pack(&[("start", body)]))?;
    fs::write(dir.join("Gameexe.ini"),b"#SCREEN_SIZE=800,600\r\n#START_SCENE=\"start\",0\r\n#MWND.CNT=1\r\n#MWND.DEFAULT_MWND_NO=0\r\n")
}

/// Ordinary front-stage GROUP.SEL, with two independent generated real buttons.
/// No scripted driver or test hooks execute inside the compiled scene.
pub fn write_siglus_group_startup_fixture(
    dir: &Path,
    single: bool,
    overlap: bool,
) -> io::Result<()> {
    write_siglus_group_startup_fixture_impl(dir, single, overlap, false)
}

#[cfg(test)]
pub(crate) fn write_siglus_clipped_group_startup_fixture(dir: &Path) -> io::Result<()> {
    write_siglus_group_startup_fixture_impl(dir, false, false, true)
}

fn write_siglus_group_startup_fixture_impl(
    dir: &Path,
    single: bool,
    overlap: bool,
    clip_first: bool,
) -> io::Result<()> {
    use codes::*;
    fs::create_dir_all(dir)?;
    let mut code = Code::default();
    code.line(1).command(
        &[ELM_GLOBAL_STAGE, ELM_ARRAY, 1, ELM_STAGE_CREATE_OBJECT],
        &[2],
    );
    for (slot, x, number) in [(0, 20, 7), (1, if overlap { 20 } else { 140 }, 43)] {
        if single && slot == 1 {
            break;
        }
        code.typed_command_overload(
            &[
                ELM_GLOBAL_FRONT,
                ELM_STAGE_OBJECT,
                ELM_ARRAY,
                slot,
                ELM_OBJECT_CREATE_RECT,
            ],
            2,
            &[0, 0, 80, 40, 200, 170, 30, 255, 1, x, 20].map(|v| (FM_INT, v)),
        );
        if clip_first && slot == 0 {
            // Native authored (use, left, top, right, bottom) local clip;
            // retain only first half of this 80x40 button, not a stretched crop.
            code.command(
                &[
                    ELM_GLOBAL_FRONT,
                    ELM_STAGE_OBJECT,
                    ELM_ARRAY,
                    slot,
                    ELM_OBJECT_SET_SRC_CLIP,
                ],
                &[1, 0, 0, 40, 40],
            );
        }
        code.typed_command_overload(
            &[
                ELM_GLOBAL_FRONT,
                ELM_STAGE_OBJECT,
                ELM_ARRAY,
                slot,
                ELM_OBJECT_SET_BUTTON,
            ],
            2,
            &[number, 0, 15, -1].map(|v| (FM_INT, v)),
        );
    }
    // GROUP.SEL has an ordinary int result. Two versions of the normal
    // hard wait can only be reached with respectively actual 7 and 43.
    code.0.push(cd::ELM_POINT);
    for elm in [
        ELM_GLOBAL_FRONT,
        STAGE_ELM_OBJBTNGROUP,
        ELM_ARRAY,
        0,
        ELM_GROUP_SEL,
    ] {
        code.0.push(cd::PUSH);
        code.word(FM_INT).word(elm);
    }
    code.0.push(cd::COMMAND);
    code.word(0).word(0).word(0).word(FM_INT);
    for (label, button) in [(1, 7), (2, 43)] {
        code.0.push(cd::COPY);
        code.word(FM_INT);
        code.0.push(cd::PUSH);
        code.word(FM_INT).word(button);
        code.0.push(cd::OPERATE_2);
        code.word(FM_INT).word(FM_INT);
        code.0.push(op::EQUAL);
        code.0.push(cd::GOTO_TRUE);
        code.word(label);
    }
    code.0.push(cd::EOF);
    let a = code.0.len() as i32;
    code.0.push(cd::POP);
    code.word(FM_INT);
    code.line(2)
        .command(&[ELM_GLOBAL_KEY, ELM_KEYLIST_WAIT_FORCE], &[]);
    code.0.push(cd::EOF);
    let b = code.0.len() as i32;
    code.0.push(cd::POP);
    code.word(FM_INT);
    code.line(3)
        .command(&[ELM_GLOBAL_SCRIPT, ELM_SCRIPT_SET_KEY_DISABLE], &[13])
        .command(&[ELM_GLOBAL_KEY, ELM_KEYLIST_WAIT_FORCE], &[]);
    let mut body = scene_chunk(&code.eof(), &[]);
    let labels = body.len();
    for address in [0, a, b] {
        body.extend(address.to_le_bytes());
    }
    put(&mut body, 7, labels);
    put(&mut body, 8, 3);
    fs::write(dir.join("Scene.pck"), scene_pack(&[("start", body)]))?;
    fs::write(
        dir.join("Gameexe.dat"),
        gameexe_with_size(320, 240, "start"),
    )
}

/// An authored scene playing a generated tone through the normal SE opcode.
pub fn write_siglus_audio_fixture(dir: &Path) -> io::Result<()> {
    write_siglus_fixture(dir, 320, 240)?;
    let name = "urgal-test-tone";
    let start = Code::default()
        .line(1)
        .typed_command(
            &[codes::ELM_GLOBAL_SE, codes::ELM_SE_PLAY_BY_FILE_NAME],
            &[(codes::FM_STR, 0)],
        )
        // Keep the authored scene alive while its cue plays. An exhausted
        // startup scene would normally retire its scene-local sound at MENU.
        .command(&[codes::ELM_GLOBAL_KEY, codes::ELM_KEYLIST_WAIT_FORCE], &[])
        .eof();
    let menu = Code::default().line(7).eof();
    fs::write(
        dir.join("Scene.pck"),
        scene_pack(&[
            ("start", scene_chunk(&start, &[name])),
            ("menu", scene_chunk(&menu, &[])),
        ]),
    )?;
    fs::create_dir_all(dir.join("wav"))?;
    fs::write(
        dir.join("wav").join(format!("{name}.wav")),
        encode_sine_wav_pcm16(48_000, 2, 440.0, 0.3, 4800),
    )
}

/// A normal MOV.PLAY_WAIT followed by a forced key wait. The test runner
/// creates its own mathematical color video (with or without a test tone).
pub fn write_siglus_mpeg_movie_fixture(dir: &Path) -> io::Result<()> {
    write_siglus_movie_fixture(dir, 1)
}

pub fn write_siglus_movie_repeat_fixture(dir: &Path) -> io::Result<()> {
    write_siglus_movie_fixture(dir, 2)
}

fn write_siglus_movie_fixture(dir: &Path, repeats: usize) -> io::Result<()> {
    write_siglus_fixture(dir, 320, 240)?;
    let mut code = Code::default();
    code.line(1);
    for _ in 0..repeats {
        code.typed_command(
            &[codes::ELM_GLOBAL_MOV, codes::ELM_MOV_PLAY_WAIT],
            &[
                (codes::FM_STR, 0),
                (codes::FM_INT, 0),
                (codes::FM_INT, 0),
                (codes::FM_INT, 160),
                (codes::FM_INT, 120),
            ],
        );
    }
    let start = code
        .command(&[codes::ELM_GLOBAL_KEY, codes::ELM_KEYLIST_WAIT_FORCE], &[])
        .eof();
    let menu = Code::default().line(7).eof();
    fs::write(
        dir.join("Scene.pck"),
        scene_pack(&[
            ("start", scene_chunk(&start, &["generated-cue"])),
            ("menu", scene_chunk(&menu, &[])),
        ]),
    )?;
    fs::create_dir_all(dir.join("mov"))
}

/// Authored non-musical, isolated calibration tones and ordinary audio
/// transition commands. No stock media or inferred game event sequence.
pub fn write_siglus_audio_transition_fixture(dir: &Path, mode: &str) -> io::Result<()> {
    use codes::*;
    write_siglus_fixture(dir, 160, 120)?;
    let tone = "urgal-transition-tone";
    let prepared = "urgal-ready-tone";
    let wait = [ELM_GLOBAL_KEY, ELM_KEYLIST_WAIT_FORCE];
    let pcm = |op| [ELM_GLOBAL_PCMCH, ELM_ARRAY, 0, op];
    let mut code = Code::default();
    code.line(1);
    match mode {
        "se-fade" => {
            code.typed_command(&[ELM_GLOBAL_SE, ELM_SE_PLAY_BY_FILE_NAME], &[(FM_STR, 0)])
                .command(&wait, &[])
                .line(2)
                .command(&[ELM_GLOBAL_SE, ELM_SE_STOP], &[500])
                .command(&wait, &[]);
        }
        "silent" => {
            code.command(&wait, &[])
                .line(2)
                .command(&[ELM_GLOBAL_SE, ELM_SE_STOP], &[500])
                .command(&wait, &[]);
        }
        "bgm-ready" => {
            code.typed_command(&[ELM_GLOBAL_BGM, ELM_BGM_READY], &[(FM_STR, 1)])
                .command(&[ELM_GLOBAL_BGM, ELM_BGM_SET_VOLUME], &[255, 0])
                .command(&wait, &[])
                .line(2)
                .command(&[ELM_GLOBAL_BGM, ELM_BGM_RESUME], &[0])
                .command(&wait, &[])
                .line(3)
                .command(&[ELM_GLOBAL_BGM, ELM_BGM_PAUSE], &[500])
                .command(&wait, &[])
                .line(4)
                .command(&[ELM_GLOBAL_BGM, ELM_BGM_RESUME], &[0])
                .command(&wait, &[])
                .line(5)
                .command(&[ELM_GLOBAL_BGM, ELM_BGM_STOP], &[500])
                .command(&wait, &[]);
        }
        "bgm-ready-overlap" => {
            code.typed_command(&[ELM_GLOBAL_SE, ELM_SE_PLAY_BY_FILE_NAME], &[(FM_STR, 0)])
                .typed_command(&[ELM_GLOBAL_BGM, ELM_BGM_READY], &[(FM_STR, 1)])
                .command(&[ELM_GLOBAL_BGM, ELM_BGM_SET_VOLUME], &[255, 0])
                .command(&wait, &[])
                .line(2)
                .command(&[ELM_GLOBAL_SE, ELM_SE_STOP], &[0])
                .command(&[ELM_GLOBAL_BGM, ELM_BGM_RESUME], &[0])
                .command(&wait, &[]);
        }
        "pcm-ready" => {
            code.typed_command(&pcm(ELM_PCMCH_READY), &[(FM_STR, 1)])
                .command(&pcm(ELM_PCMCH_SET_VOLUME), &[255, 0])
                .command(&wait, &[])
                .line(2)
                .command(&pcm(ELM_PCMCH_RESUME), &[0])
                .command(&wait, &[])
                .line(3)
                .command(&pcm(ELM_PCMCH_PAUSE), &[500])
                .command(&wait, &[])
                .line(4)
                .command(&pcm(ELM_PCMCH_RESUME), &[0])
                .command(&wait, &[])
                .line(5)
                .command(&pcm(ELM_PCMCH_STOP), &[500])
                .command(&wait, &[]);
        }
        "ready-overlap" => {
            code.typed_command(&[ELM_GLOBAL_SE, ELM_SE_PLAY_BY_FILE_NAME], &[(FM_STR, 0)])
                .typed_command(&pcm(ELM_PCMCH_READY), &[(FM_STR, 1)])
                .command(&pcm(ELM_PCMCH_SET_VOLUME), &[255, 0])
                .command(&wait, &[])
                .line(2)
                .command(&[ELM_GLOBAL_SE, ELM_SE_STOP], &[0])
                .command(&pcm(ELM_PCMCH_RESUME), &[0])
                .command(&wait, &[]);
        }
        _ => {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "audio transition fixture mode",
            ));
        }
    }
    code.command(&[ELM_GLOBAL_TIMEWAIT], &[60_000]);
    let menu = Code::default().line(7).eof();
    fs::write(
        dir.join("Scene.pck"),
        scene_pack(&[
            ("start", scene_chunk(&code.eof(), &[tone, prepared])),
            ("menu", scene_chunk(&menu, &[])),
        ]),
    )?;
    if mode != "silent" {
        fs::create_dir_all(dir.join("wav"))?;
        fs::write(
            dir.join("wav").join(format!("{tone}.wav")),
            encode_sine_wav_pcm16(48_000, 2, 400.0, 0.2, 240_000),
        )?;
        fs::write(
            dir.join("wav").join(format!("{prepared}.wav")),
            encode_sine_wav_pcm16(48_000, 2, 1200.0, 0.2, 240_000),
        )?;
    }
    if mode.starts_with("bgm-") {
        fs::create_dir_all(dir.join("bgm"))?;
        fs::write(
            dir.join("bgm").join(format!("{prepared}.wav")),
            encode_sine_wav_pcm16(48_000, 2, 1200.0, 0.2, 240_000),
        )?;
    }
    Ok(())
}

/// Generate a small file-backed Siglus frontier, using ordinary front-stage
/// rectangle, SE and forced key-wait commands. No observation code runs in
/// the fixture; the host receives exactly the normal authored formats.
pub fn write_siglus_explore_fixture(dir: &Path, short: bool, silent: bool) -> io::Result<()> {
    write_siglus_explore_scope(dir, short, silent, None)
}

/// Same owned waits and terminal, optionally with a real authored wipe.
pub fn write_siglus_explore_transition(dir: &Path, wipe_ms: i32) -> io::Result<()> {
    write_siglus_explore_scope(dir, false, true, Some(wipe_ms))
}

fn write_siglus_explore_scope(
    dir: &Path,
    short: bool,
    silent: bool,
    wipe_ms: Option<i32>,
) -> io::Result<()> {
    fs::create_dir_all(dir)?;
    let tone = "urgal-explore-tone";
    let rect = [
        codes::ELM_GLOBAL_FRONT,
        codes::ELM_STAGE_OBJECT,
        codes::ELM_ARRAY,
        0,
        codes::ELM_OBJECT_CREATE_RECT,
    ];
    // keylist.wait_force, not a time wait or a port-side timer.
    let wait = [codes::ELM_GLOBAL_KEY, codes::ELM_KEYLIST_WAIT_FORCE];
    let mut code = Code::default();
    code.line(1)
        .command(&rect, &[0, 0, 64, 64, 224, 32, 64, 255, 1])
        .command(&wait, &[]);
    if !short {
        code.line(2);
        if !silent {
            code.typed_command(
                &[codes::ELM_GLOBAL_SE, codes::ELM_SE_PLAY_BY_FILE_NAME],
                &[(codes::FM_STR, 0)],
            );
        }
        if let Some(duration) = wipe_ms {
            let mut incoming = rect;
            incoming[0] = codes::ELM_GLOBAL_BACK;
            code.command(
                &[
                    codes::ELM_GLOBAL_STAGE,
                    codes::ELM_ARRAY,
                    0,
                    codes::ELM_STAGE_CREATE_OBJECT,
                ],
                &[4],
            )
            .command(&incoming, &[16, 8, 64, 64, 48, 208, 96, 255, 1])
            .command(&[codes::ELM_GLOBAL_WIPE_ALL], &[0, duration, 0]);
        } else {
            code.command(&rect, &[0, 0, 64, 64, 48, 208, 96, 255, 1]);
        }
        code.command(&wait, &[]);
    }
    code.line(3)
        .command(&rect, &[0, 0, 64, 64, 64, 112, 224, 255, 1])
        .command(&wait, &[]);
    fs::write(
        dir.join("Scene.pck"),
        scene_pack(&[("start", scene_chunk(&code.eof(), &[tone]))]),
    )?;
    fs::write(
        dir.join("Gameexe.dat"),
        gameexe_with_size(160, 120, "start"),
    )?;
    if !short && !silent {
        fs::create_dir_all(dir.join("wav"))?;
        fs::write(
            dir.join("wav").join(format!("{tone}.wav")),
            encode_sine_wav_pcm16(48_000, 2, 440.0, 0.3, 1536),
        )?;
    }
    Ok(())
}

#[cfg(test)]
fn generated_font_face(name: &str, mirror: bool) -> Vec<u8> {
    fn words(values: &[u16]) -> Vec<u8> {
        values.iter().flat_map(|v| v.to_be_bytes()).collect()
    }

    fn sum(bytes: &[u8]) -> u32 {
        bytes.chunks(4).fold(0, |total, bytes| {
            let mut word = [0; 4];
            word[..bytes.len()].copy_from_slice(bytes);
            total.wrapping_add(u32::from_be_bytes(word))
        })
    }

    // Two simple glyphs: missing-glyph is empty; A is a visibly sided shape.
    // The alternate face mirrors its outline but uses the same advance and bounds.
    let mut x = [80i16, 0, 110, 0, 360, 0];
    if mirror {
        x[0] = 550;
        x[1..].iter_mut().for_each(|dx| *dx = -*dx);
    }
    let y = [0i16, 700, 0, -585, 0, -115];
    let mut glyf = words(&[1, 80, 0, 550, 700, 5, 0]); // One contour, no instructions.
    glyf.extend([1; 6]); // Six on-curve points encoded with signed coordinate deltas.
    glyf.extend(x.into_iter().chain(y).flat_map(i16::to_be_bytes));

    let utf16: Vec<_> = name.encode_utf16().collect();
    let mut family = words(&[0, 1, 18, 3, 1, 0x0409, 1, (2 * utf16.len()) as u16, 0]);
    family.extend(words(&utf16));
    let loca = words(&[0, 0, (glyf.len() / 2) as u16]);
    // Compact SFNT table fields, grouped by table; no external font bits.
    #[rustfmt::skip]
    let tables = [
        (b"cmap", words(&[0, 1, 3, 1, 0, 12, 4, 32, 0, 4, 4, 1, 0, 65, 0xffff, 0, 65, 0xffff, 0xffc0, 1, 0, 0])), // U+0041 -> glyph 1.
        (b"glyf", glyf),
        (b"head", words(&[1, 0, 1, 0, 0, 0, 0x5f0f, 0x3cf5, 0, 1000, 0, 0, 0, 0, 0, 0, 0, 0, 80, 0, 550, 700, 0, 8, 2, 0, 0])),
        (b"hhea", words(&[1, 0, 820, (-180i16) as u16, 0, 620, 80, 70, 550, 1, 0, 0, 0, 0, 0, 0, 0, 2])),
        (b"hmtx", words(&[620, 0, 620, 80])),
        (b"loca", loca),
        (b"maxp", words(&[1, 0, 2, 6, 1, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0])),
        (b"name", family),
    ];
    let mut font = words(&[1, 0, 8, 128, 3, 0]); // Standard 8-table SFNT directory.
    font.resize(12 + 16 * tables.len(), 0);
    let mut head = 0;
    for (idx, (tag, table)) in tables.into_iter().enumerate() {
        let offset = font.len();
        if tag == b"head" {
            head = offset;
        }
        let pos = 12 + 16 * idx;
        font[pos..pos + 4].copy_from_slice(tag);
        for (i, value) in [sum(&table), offset as u32, table.len() as u32]
            .into_iter()
            .enumerate()
        {
            font[pos + 4 + i * 4..pos + 8 + i * 4].copy_from_slice(&value.to_be_bytes());
        }
        font.extend(table);
        font.resize(font.len().next_multiple_of(4), 0);
    }
    let adjustment = 0xb1b0_afbau32.wrapping_sub(sum(&font));
    font[head + 8..head + 12].copy_from_slice(&adjustment.to_be_bytes());
    font
}

#[cfg(test)]
pub fn write_siglus_font_switch_fixture(dir: &Path, face_ids: &[i32]) -> io::Result<()> {
    let names = ["AuditLeft", "AuditRight", "@AuditRight", "AAAA"];
    let fonts = dir.join("font");
    fs::create_dir_all(&fonts)?;
    for (i, name) in names[..2].iter().enumerate() {
        fs::write(
            fonts.join(format!("{name}.ttf")),
            generated_font_face(name, i != 0),
        )?;
    }
    fs::write(
        dir.join("Gameexe.ini"),
        b"#SCREEN_SIZE=320,240\r\n#START_SCENE=\"start\",0\r\n",
    )?;

    use codes::*;
    let mut code = Code::default();
    code.line(1).command(
        &[ELM_GLOBAL_STAGE, ELM_ARRAY, 1, ELM_STAGE_CREATE_OBJECT],
        &[1],
    );
    let create_string = [
        ELM_GLOBAL_STAGE,
        ELM_ARRAY,
        1,
        ELM_STAGE_OBJECT,
        ELM_ARRAY,
        0,
        ELM_OBJECT_CREATE_STRING,
    ];
    for &face in face_ids {
        code.typed_command(
            &[ELM_GLOBAL_SCRIPT, ELM_SCRIPT_SET_FONT_NAME],
            &[(FM_STR, face)],
        );
        code.typed_command_overload(
            &create_string,
            2,
            &[(FM_STR, 3), (FM_INT, 1), (FM_INT, 48), (FM_INT, 37)],
        );
        code.command(&[ELM_GLOBAL_KEY, ELM_KEYLIST_WAIT_FORCE], &[]);
    }
    fs::write(
        dir.join("Scene.pck"),
        scene_pack(&[("start", scene_chunk(&code.eof(), &names))]),
    )
}

/// Same submitted background at every wait: the generated native observation
/// control cannot discover its changing offers by matching a color phase.
pub fn write_siglus_observe_inputs_fixture(dir: &Path, short: bool) -> io::Result<()> {
    fs::create_dir_all(dir)?;
    let mut code = Code::default();
    let wait = [codes::ELM_GLOBAL_KEY, codes::ELM_KEYLIST_WAIT_FORCE];
    code.line(1)
        .command(
            &[
                codes::ELM_GLOBAL_FRONT,
                codes::ELM_STAGE_OBJECT,
                codes::ELM_ARRAY,
                0,
                codes::ELM_OBJECT_CREATE_RECT,
            ],
            &[0, 0, 64, 64, 224, 32, 64, 255, 1],
        )
        .command(&wait, &[]);
    if !short {
        code.line(2)
            .command(
                &[codes::ELM_GLOBAL_SCRIPT, codes::ELM_SCRIPT_SET_KEY_DISABLE],
                &[0x0d],
            )
            .command(&wait, &[]);
    }
    // This fixture tests leaving the supported input scope on an unchanged
    // canvas, not completing START_SCENE (which restarts the authored menu).
    // Let the actual VM enter an ordinary non-admitted timed wait instead.
    code.command(&[codes::ELM_GLOBAL_TIMEWAIT], &[60_000]);
    fs::write(
        dir.join("Scene.pck"),
        scene_pack(&[("start", scene_chunk(&code.eof(), &[]))]),
    )?;
    fs::write(
        dir.join("Gameexe.dat"),
        gameexe_with_size(160, 120, "start"),
    )
}

// An ordinary compiled selector command: each row is a string followed by
// its original native item type. All labels intentionally share string 0.
fn write_selbtn_command(c: &mut Code, kinds: [i32; 4], read_flag: i32) {
    c.0.push(cd::ELM_POINT);
    c.0.push(cd::PUSH);
    c.word(codes::FM_INT).word(codes::ELM_GLOBAL_SELBTN);
    for kind in kinds {
        c.0.push(cd::PUSH);
        c.word(codes::FM_STR).word(0);
        c.0.push(cd::PUSH);
        c.word(codes::FM_INT).word(kind);
    }
    c.0.push(cd::COMMAND);
    c.word(0).word(8);
    for _ in kinds {
        c.word(codes::FM_INT).word(codes::FM_STR);
    }
    c.word(0).word(codes::FM_INT).word(read_flag);
}

fn write_selbtn_config(dir: &Path, late: bool, (width, height): (u32, u32)) -> io::Result<()> {
    let close = if late { "1,500" } else { "0,0" };
    let config = format!(
        "#SCREEN_SIZE={width},{height}\r\n#START_SCENE=\"start\",0\r\n#MENU_SCENE=\"start\",0\r\n#SELBTN.CNT=1\r\n#SELBTN.0.BASE_POS=12,12\r\n#SELBTN.0.REP_POS=0,30\r\n#SELBTN.0.OPEN_ANIME=0,0\r\n#SELBTN.0.DECIDE_ANIME=0,0\r\n#SELBTN.0.CLOSE_ANIME={close}\r\n"
    );
    fs::write(dir.join("Gameexe.dat"), gameexe_from_text(&config))
}

/// Normal authored native menu; identical labels and an OFF hole ensure
/// only the real original integer slot can reach the exact script successor.
/// The late-sync variant leaves native pending delivery but not a same-step
/// VM return. The wrong-index variant deliberately refuses slot 2.
pub fn write_siglus_selbtn_fixture(dir: &Path, late: bool, wrong_index: bool) -> io::Result<()> {
    fs::create_dir_all(dir)?;
    let mut c = Code::default();
    c.line(42);
    write_selbtn_command(&mut c, [1, 0, 1, 2], 0);
    c.0.push(cd::COPY);
    c.word(codes::FM_INT);
    c.0.push(cd::GOTO_FALSE);
    c.word(1);
    c.0.push(cd::PUSH);
    c.word(codes::FM_INT).word(if wrong_index { 1 } else { 2 });
    c.0.push(cd::OPERATE_2);
    c.word(codes::FM_INT).word(codes::FM_INT);
    c.0.push(op::EQUAL);
    c.0.push(cd::GOTO_TRUE);
    c.word(2);
    c.line(999);
    c.0.push(cd::EOF);
    let zero = c.0.len() as i32;
    c.0.push(cd::POP);
    c.word(codes::FM_INT);
    let wait = [codes::ELM_GLOBAL_KEY, codes::ELM_KEYLIST_WAIT_FORCE];
    c.line(100)
        .command(&wait, &[])
        .command(&[codes::ELM_GLOBAL_TIMEWAIT], &[60_000]);
    c.0.push(cd::EOF);
    let second = c.0.len() as i32;
    c.line(200)
        .command(
            &[codes::ELM_GLOBAL_SCRIPT, codes::ELM_SCRIPT_SET_KEY_DISABLE],
            &[13],
        )
        .command(&wait, &[])
        .command(&[codes::ELM_GLOBAL_TIMEWAIT], &[60_000]);
    let mut body = scene_chunk(&c.eof(), &["row"]);
    let labels = body.len();
    for address in [0, zero, second] {
        body.extend(address.to_le_bytes());
    }
    put(&mut body, 7, labels);
    put(&mut body, 8, 3);
    fs::write(dir.join("Scene.pck"), scene_pack(&[("start", body)]))?;
    write_selbtn_config(dir, late, (160, 120))
}

// Author a script branch that accepts either genuine original slot and
// stops on any other integer (e.g. an observer's compressed index).
fn require_selbtn_result(c: &mut Code, labels: &mut Vec<i32>, slots: [i32; 2]) {
    let label = labels.len() as i32;
    for slot in slots {
        c.0.push(cd::COPY);
        c.word(codes::FM_INT);
        c.0.push(cd::PUSH);
        c.word(codes::FM_INT).word(slot);
        c.0.push(cd::OPERATE_2);
        c.word(codes::FM_INT).word(codes::FM_INT);
        c.0.push(op::EQUAL);
        c.0.push(cd::GOTO_TRUE);
        c.word(label);
    }
    c.0.push(cd::EOF);
    labels.push(c.0.len() as i32);
    c.0.push(cd::POP);
    c.word(codes::FM_INT);
}

/// Different real native selectors in one ordinary file-backed script.
/// The authored program verifies each returned integer, independently of
/// whichever live action the owned explorer chooses.
pub fn write_siglus_selbtn_continuous_fixture(dir: &Path, single: bool) -> io::Result<()> {
    write_siglus_selbtn_authored_fixture(dir, single, (160, 120), 0)
}

/// Same real native script at an authored resolution and with a normal
/// timed operation between two selector scopes. No simulated input or frame.
pub fn write_siglus_selbtn_authored_fixture(
    dir: &Path,
    single: bool,
    size: (u32, u32),
    delay_ms: i32,
) -> io::Result<()> {
    fs::create_dir_all(dir)?;
    let mut c = Code::default();
    let mut labels = vec![0i32];
    let wait = [codes::ELM_GLOBAL_KEY, codes::ELM_KEYLIST_WAIT_FORCE];
    if single {
        // One genuinely live offer per wait allows the shared left-led
        // continuous explorer to retain its independently owned pair.
        c.line(41).command(
            &[codes::ELM_GLOBAL_SCRIPT, codes::ELM_SCRIPT_SET_KEY_DISABLE],
            &[13],
        );
    }
    c.line(42);
    write_selbtn_command(&mut c, if single { [0, 2, 1, 2] } else { [1, 0, 1, 2] }, 0);
    require_selbtn_result(&mut c, &mut labels, if single { [2, 2] } else { [0, 2] });
    if delay_ms > 0 {
        c.command(&[codes::ELM_GLOBAL_TIMEWAIT], &[delay_ms]);
    }
    c.line(43);
    write_selbtn_command(&mut c, if single { [2, 1, 0, 2] } else { [0, 1, 2, 1] }, 1);
    require_selbtn_result(&mut c, &mut labels, if single { [1, 1] } else { [1, 3] });
    c.line(44).command(&wait, &[]);
    c.line(45);
    write_selbtn_command(&mut c, if single { [2, 0, 2, 1] } else { [1, 2, 0, 1] }, 2);
    require_selbtn_result(&mut c, &mut labels, if single { [3, 3] } else { [0, 3] });
    // Like the decide fixture's final unknown scope, keep the authored
    // program alive after its last accepted input rather than return to MENU.
    c.line(46)
        .command(&wait, &[])
        .command(&[codes::ELM_GLOBAL_TIMEWAIT], &[60_000]);
    let mut body = scene_chunk(&c.eof(), &["row"]);
    let label_base = body.len();
    for &address in &labels {
        body.extend(address.to_le_bytes());
    }
    put(&mut body, 7, label_base);
    put(&mut body, 8, labels.len());
    let flag_base = body.len();
    for line in [42i32, 43, 45] {
        body.extend(line.to_le_bytes());
    }
    put(&mut body, 31, flag_base);
    put(&mut body, 32, 3);
    fs::write(dir.join("Scene.pck"), scene_pack(&[("start", body)]))?;
    write_selbtn_config(dir, false, size)
}

// ---------------------------------------------------------------------------
// AVG32 & UK2 Minimal Synthetic Fixtures (matching upstream `avg32/tests/synthetic.rs`)
// ---------------------------------------------------------------------------

fn avg32_encode(value: u32, variable: bool) -> Vec<u8> {
    let mut length = 1;
    while length < 5 && (value >> 4) >> (8 * (length - 1)) != 0 {
        length += 1;
    }
    let mut out =
        vec![((length as u8) << 4) | (value & 0x0f) as u8 | if variable { 0x80 } else { 0 }];
    for byte in 0..length - 1 {
        out.push(((value >> 4) >> (8 * byte)) as u8);
    }
    out
}

fn avg32_num(value: i32) -> Vec<u8> {
    avg32_encode(value as u32, false)
}

fn avg32_tpc32_scene(code: &[u8]) -> Vec<u8> {
    let mut bytes = b"TPC32".to_vec();
    bytes.extend_from_slice(&[0; 0x13]);
    bytes.extend_from_slice(&0u32.to_le_bytes());
    bytes.extend_from_slice(&0u32.to_le_bytes());
    let mut fixed = [0u8; 0x30];
    fixed[0x08..0x0c].copy_from_slice(&1u32.to_le_bytes());
    bytes.extend_from_slice(&fixed);
    let mut trailer = [0u8; 0x13];
    trailer[0x0f..0x13].copy_from_slice(&1u32.to_le_bytes());
    bytes.extend_from_slice(&trailer);
    bytes.extend_from_slice(code);
    bytes
}

/// Write a minimal valid AVG32 project (`GAMEEXE.INI` + `DAT/SEEN001.TXT` `TPC32`).
pub fn write_avg32_fixture(dir: &Path) -> io::Result<()> {
    fs::create_dir_all(dir.join("DAT"))?;
    fs::create_dir_all(dir.join("PDT"))?;
    fs::write(
        dir.join("GAMEEXE.INI"),
        "#SEEN_START=001\n#DIRC.TXT=\"DAT\" =N\n#DIRC.PDT=\"PDT\" =N\n#MESSAGE_SIZE=020,003\n\
#MSG_MOJI_SIZE=012,024\n#WINDOW_MSG_POS=020,340\n#SEL_BLINK_COUNT=000\n#SEL_BLINK_SPEED=000\n",
    )?;
    // V1 = 40; V1 += 2; quit (0x60:20).
    let mut code = Vec::new();
    code.extend(
        [0x3b]
            .iter()
            .chain(avg32_num(1).iter())
            .chain(avg32_num(40).iter()),
    );
    code.extend(
        [0x3c]
            .iter()
            .chain(avg32_num(1).iter())
            .chain(avg32_num(2).iter()),
    );
    code.extend_from_slice(&[0x60, 0x20]);
    fs::write(
        dir.join("DAT").join("SEEN001.TXT"),
        avg32_tpc32_scene(&code),
    )?;
    Ok(())
}

/// Write a minimal asset-free UK2 directory (`UK2.CFG` + `START.MES`) for UK2 VM tests.
pub fn write_uk2_fixture(dir: &Path) -> io::Result<()> {
    fs::create_dir_all(dir)?;
    fs::write(
        dir.join("UK2.CFG"),
        b"MIDI_EXT=MMD\nFM_EXT=MMM\nLIB=OFF\nSTART=start.mes1\n",
    )?;
    let mut mes = Vec::with_capacity(24);
    mes.extend_from_slice(b"<< UK2 TEXT Ver1.00 >>\0");
    mes.push(0x00); // SingleOpcode::End
    fs::write(dir.join("START.MES"), mes)?;
    Ok(())
}

/// Write a minimal synthetic RealLive fixture (`Gameexe.ini` + loose `SEEN0000.TXT`)
/// recognized by `engine_detect::detect_game_root` and opened by `reallive::engine::Engine`.
pub fn write_synthetic_reallive_fixture(dir: &Path) -> io::Result<()> {
    fs::create_dir_all(dir)?;
    fs::write(
        dir.join("Gameexe.ini"),
        "#REGNAME = \"UrgalFixture\"\n#CAPTION = \"Urgal RealLive Fixture\"\n#SCREENSIZE_MOD = 0\n#SEEN_START = 0\n",
    )?;
    // An authored, one-second full-screen color cue blocks until it is
    // finished. A separator-only fixture halts on the first actual launcher
    // tick and the headless reference can misleadingly render idle frames
    // afterwards. Use a noticeable CPU frame without importing any artwork.
    let mut raw_code = reallive::bytecode::asm::command(
        reallive::bytecode::Opcode {
            modtype: 1,
            module: 41,
            opcode: 0,
            overload: 0,
        },
        4,
        &[48, 96, 144, 1000].map(reallive::expr::encode::int),
    );
    // Keep the return IP inside the script while the timed operation is
    // active; advancing directly to EOF marks RealLive halted on frame one.
    raw_code.push(0x00);
    let packed = reallive::compression::compress_literal(&raw_code);
    let mut seen = vec![0u8; 0x1d0];
    seen[0x00..0x04].copy_from_slice(&(0x1d0i32).to_le_bytes());
    seen[0x04..0x08].copy_from_slice(&(10002i32).to_le_bytes());
    seen[0x08..0x0c].copy_from_slice(&(0x1d0i32).to_le_bytes());
    seen[0x14..0x18].copy_from_slice(&(0x1d0i32).to_le_bytes());
    seen[0x20..0x24].copy_from_slice(&(0x1d0i32).to_le_bytes());
    seen[0x24..0x28].copy_from_slice(&(raw_code.len() as i32).to_le_bytes());
    seen[0x28..0x2c].copy_from_slice(&(packed.len() as i32).to_le_bytes());
    seen.extend_from_slice(&packed);
    fs::write(dir.join("SEEN.TXT"), [])?;
    fs::write(dir.join("SEEN0000.TXT"), seen)?;
    Ok(())
}

/// Encode a deterministic stereo 16-bit PCM RIFF WAVE sine wave (copyright-free
/// test fixture helper for Kira decode & pull verification).
pub fn encode_sine_wav_pcm16(
    sample_rate: u32,
    channels: u16,
    freq_hz: f32,
    amplitude: f32,
    frames: usize,
) -> Vec<u8> {
    let ch = channels.clamp(1, 2);
    let bits_per_sample: u16 = 16;
    let block_align = ch * (bits_per_sample / 8);
    let byte_rate = sample_rate * u32::from(block_align);
    let data_bytes = (frames * usize::from(block_align)) as u32;
    let riff_size = 36u32.saturating_add(data_bytes);

    let mut out = Vec::with_capacity(44 + data_bytes as usize);
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&riff_size.to_le_bytes());
    out.extend_from_slice(b"WAVE");
    out.extend_from_slice(b"fmt ");
    out.extend_from_slice(&16u32.to_le_bytes());
    out.extend_from_slice(&1u16.to_le_bytes()); // PCM
    out.extend_from_slice(&ch.to_le_bytes());
    out.extend_from_slice(&sample_rate.to_le_bytes());
    out.extend_from_slice(&byte_rate.to_le_bytes());
    out.extend_from_slice(&block_align.to_le_bytes());
    out.extend_from_slice(&bits_per_sample.to_le_bytes());
    out.extend_from_slice(b"data");
    out.extend_from_slice(&data_bytes.to_le_bytes());

    let amp = amplitude.clamp(0.0, 1.0);
    for i in 0..frames {
        let phase = 2.0 * core::f32::consts::PI * freq_hz * (i as f32) / (sample_rate as f32);
        let sample = (phase.sin() * amp * 32767.0)
            .round()
            .clamp(-32768.0, 32767.0) as i16;
        for _ in 0..ch {
            out.extend_from_slice(&sample.to_le_bytes());
        }
    }
    out
}

/// Three small texture objects arrive on successive ordinary VM time waits.
/// The Godot test writes the same three generated colors as G00, PNG or JPEG.
pub fn write_siglus_raster_fixture(dir: &Path) -> io::Result<()> {
    use codes::*;

    fs::create_dir_all(dir)?;
    let mut code = Code::default();
    code.line(1).command(
        &[ELM_GLOBAL_STAGE, ELM_ARRAY, 1, ELM_STAGE_CREATE_OBJECT],
        &[3],
    );
    let names = ["red_tile", "green_tile", "blue_tile"];
    for i in 0..3 {
        let x = 32 + 64 * i;
        code.typed_command_overload(
            &[
                ELM_GLOBAL_STAGE,
                ELM_ARRAY,
                1,
                ELM_STAGE_OBJECT,
                ELM_ARRAY,
                i,
                ELM_OBJECT_CREATE,
            ],
            2,
            &[(FM_STR, i), (FM_INT, 1), (FM_INT, x), (FM_INT, 32)],
        );
        code.command(&[ELM_GLOBAL_TIMEWAIT], &[if i == 2 { 16_000 } else { 30 }]);
    }
    fs::write(
        dir.join("Scene.pck"),
        scene_pack(&[("start", scene_chunk(&code.eof(), &names))]),
    )?;
    fs::write(
        dir.join("Gameexe.ini"),
        b"#SCREEN_SIZE=640,480\r\n#START_SCENE=\"start\",0\r\n",
    )
}

/// Ordinary VM create -> draw -> free using the generated plain E-mote PSB.
pub fn write_siglus_emote_fixture(dir: &Path) -> io::Result<()> {
    write_siglus_emote_fixture_variant(dir, false, false, false)
}

/// The same authored scene requesting stateful E-mote alpha hit readback.
pub fn write_siglus_emote_hit_fixture(dir: &Path) -> io::Result<()> {
    write_siglus_emote_fixture_variant(dir, true, false, false)
}

/// Ordinary startup: real initial CPU frames, a short generated E-mote
/// interval requesting unsupported stateful alpha hit readback, which the
/// CPU compositor explicitly marks omitted, then a real input wait.
/// The next admitted native scope must be rediscovered, not inferred from a gap.
pub fn write_siglus_emote_startup_gap_fixture(dir: &Path) -> io::Result<()> {
    write_siglus_emote_fixture_variant(dir, false, true, false)
}

/// Real closed TIMEWAIT while every stateful alpha-hit E-mote frame remains
/// truthfully CPU-omitted. Tests runtime refusal independent of visual proof.
pub fn write_siglus_activity_omitted_wait_fixture(dir: &Path) -> io::Result<()> {
    write_siglus_emote_fixture_variant(dir, true, false, true)
}

fn write_siglus_emote_fixture_variant(
    dir: &Path,
    hit_test: bool,
    startup_gap: bool,
    hold_omitted: bool,
) -> io::Result<()> {
    use codes::*;
    let data = dir.join("dat");
    fs::create_dir_all(&data)?;
    fs::write(
        data.join("material.psb"),
        crate::synthetic_psb::build_synthetic_emote_psb_mdf(),
    )?;
    let mut code = Code::default();
    code.line(1).command(
        &[ELM_GLOBAL_STAGE, ELM_ARRAY, 1, ELM_STAGE_CREATE_OBJECT],
        &[1],
    );
    if startup_gap {
        code.command(&[ELM_GLOBAL_TIMEWAIT], &[120]);
    }
    code.typed_command_overload(
        &[
            ELM_GLOBAL_FRONT,
            ELM_STAGE_OBJECT,
            ELM_ARRAY,
            0,
            ELM_OBJECT_CREATE_EMOTE,
        ],
        2,
        &[
            (FM_INT, 64),
            (FM_INT, 48),
            (FM_STR, 0),
            (FM_INT, 1),
            (FM_INT, 32),
            (FM_INT, 24),
        ],
    );
    if hit_test || startup_gap {
        code.command(
            &[
                ELM_GLOBAL_FRONT,
                ELM_STAGE_OBJECT,
                ELM_ARRAY,
                0,
                ELM_OBJECT_SET_BUTTON_ALPHA_TEST,
            ],
            &[1],
        );
    }
    code.command(
        &[ELM_GLOBAL_TIMEWAIT],
        &[if hold_omitted {
            120_000
        } else if startup_gap {
            120
        } else {
            48
        }],
    );
    code.command(
        &[
            ELM_GLOBAL_FRONT,
            ELM_STAGE_OBJECT,
            ELM_ARRAY,
            0,
            ELM_OBJECT_FREE,
        ],
        &[],
    );
    if startup_gap {
        code.command(&[ELM_GLOBAL_KEY, ELM_KEYLIST_WAIT_FORCE], &[]);
    } else {
        code.command(&[ELM_GLOBAL_TIMEWAIT], &[10000]);
    }
    fs::write(
        dir.join("Scene.pck"),
        scene_pack(&[("start", scene_chunk(&code.eof(), &["material"]))]),
    )?;
    fs::write(
        dir.join("Gameexe.ini"),
        b"#SCREEN_SIZE=64,48\r\n#START_SCENE=\"start\",0\r\n",
    )
}

/// A real authored nonblocking wipe that is restarted, explicitly ended,
/// then followed by a fresh default-wait wipe. Solid colors expose whether a
/// cloned NEXT stage survived an interruption; no runtime state injection.
pub fn wipe_lifecycle_code(width: u32, height: u32) -> Code {
    let mut code = Code::default();
    code.line(1).command(
        &[
            codes::ELM_GLOBAL_STAGE,
            codes::ELM_ARRAY,
            0,
            codes::ELM_STAGE_CREATE_OBJECT,
        ],
        &[1],
    );
    let rect = |code: &mut Code, stage, red| {
        code.command(
            &[
                stage,
                codes::ELM_STAGE_OBJECT,
                codes::ELM_ARRAY,
                0,
                codes::ELM_OBJECT_CREATE_RECT,
            ],
            &[
                0,
                0,
                width as i32,
                height as i32,
                red,
                50,
                110,
                255,
                1,
                0,
                0,
            ],
        );
    };
    rect(&mut code, codes::ELM_GLOBAL_FRONT, 41);
    for red in [167, 95] {
        rect(&mut code, codes::ELM_GLOBAL_BACK, red);
        code.typed_command_with_int_list_named(
            &[codes::ELM_GLOBAL_WIPE_ALL],
            &[
                (codes::FM_INT, 40),
                (codes::FM_INT, 192),
                (codes::FM_INT, 0),
            ],
            &[0, 5, 7],
            &[(8, 0)], // wait_flag=false: the script can interrupt this wipe.
        );
        code.command(&[codes::ELM_GLOBAL_TIMEWAIT], &[48]);
    }
    code.command(&[codes::ELM_GLOBAL_WIPE_END], &[]);
    code.command(&[codes::ELM_GLOBAL_TIMEWAIT], &[48]);
    rect(&mut code, codes::ELM_GLOBAL_BACK, 211);
    code.command_with_int_list(&[codes::ELM_GLOBAL_WIPE_ALL], &[40, 96, 0], &[0, 5, 7]);
    code.command(&[codes::ELM_GLOBAL_KEY, codes::ELM_KEYLIST_WAIT_FORCE], &[]);
    code
}

/// Real ordinary VM WIPE 0/1/2 with a restricted native sorter order range, two
/// overlapping opaque rectangles per affected stage, uncovered pixels, and
/// promoted lower order and independent OVER owner. No direct RenderFrame construction.
pub fn basic_wipe_control_frames(
    dir: &Path,
    width: u32,
    height: u32,
) -> anyhow::Result<(
    siglus_scene_vm::image_manager::ImageManager,
    Vec<siglus_scene_vm::layer::RenderFrame>,
)> {
    use anyhow::{Context, bail};
    use siglus_assets::scene_pck::ScenePck;
    use siglus_scene_vm::platform_time::advance_virtual_clock;
    use siglus_scene_vm::resource::load_scene_pck_decode_options;
    use siglus_scene_vm::runtime::CommandContext;
    use siglus_scene_vm::scene_stream::SceneStream;
    use siglus_scene_vm::vm::{SceneVm, VmConfig};
    use std::time::Duration;

    if width < 10 || height < 4 || width > 8192 || height > 8192 {
        bail!("basic wipe control dimensions outside authored bounds");
    }
    let (w, h) = (width as i32, height as i32);
    let span = w / 5;
    let mut code = Code::default();
    code.line(1).command(
        &[
            codes::ELM_GLOBAL_STAGE,
            codes::ELM_ARRAY,
            0,
            codes::ELM_STAGE_CREATE_OBJECT,
        ],
        &[4],
    );
    let rect = |code: &mut Code, stage, id, order, x, y, rw, rh, rgb: [i32; 3]| {
        code.command(
            &[
                stage,
                codes::ELM_STAGE_OBJECT,
                codes::ELM_ARRAY,
                id,
                codes::ELM_OBJECT_CREATE_RECT,
            ],
            &[0, 0, rw, rh, rgb[0], rgb[1], rgb[2], 255, 1, x, y],
        );
        code.typed_command_overload(
            &[
                stage,
                codes::ELM_STAGE_OBJECT,
                codes::ELM_ARRAY,
                id,
                codes::ELM_OBJECT_ORDER,
            ],
            1,
            &[(codes::FM_INT, order)],
        );
    };
    let pattern = |code: &mut Code, stage, a: bool| {
        if a {
            rect(code, stage, 1, 10, 0, 0, 3 * span, h, [198, 0, 0]);
            rect(code, stage, 2, 11, span, 0, span, h, [78, 42, 162]);
        } else {
            rect(code, stage, 1, 10, span, 0, 3 * span, h, [0, 198, 0]);
            rect(code, stage, 2, 11, 2 * span, 0, span, h, [120, 78, 0]);
        }
    };
    rect(
        &mut code,
        codes::ELM_GLOBAL_FRONT,
        0,
        0,
        0,
        0,
        span,
        h,
        [0, 0, 240],
    );
    pattern(&mut code, codes::ELM_GLOBAL_FRONT, true);
    rect(
        &mut code,
        codes::ELM_GLOBAL_FRONT,
        3,
        20,
        4 * span,
        h / 2,
        w - 4 * span,
        1,
        [12, 24, 36],
    );
    for kind in 0..3 {
        code.line(kind + 2);
        pattern(&mut code, codes::ELM_GLOBAL_BACK, kind == 1);
        code.typed_command_with_int_list_named(
            &[codes::ELM_GLOBAL_WIPE],
            &[
                (codes::FM_INT, kind),
                (codes::FM_INT, 96),
                (codes::FM_INT, 0),
            ],
            &[],
            &[(4, 10), (5, 11), (6, 0), (7, 0)],
        );
    }
    code.command(&[codes::ELM_GLOBAL_KEY, codes::ELM_KEYLIST_WAIT_FORCE], &[]);
    fs::create_dir_all(dir)?;
    fs::write(
        dir.join("Scene.pck"),
        scene_pack(&[("start", scene_chunk(&code.eof(), &[]))]),
    )?;
    fs::write(
        dir.join("Gameexe.dat"),
        gameexe_with_size(width, height, "start"),
    )?;
    let pck = ScenePck::load_lazy(&dir.join("Scene.pck"), &load_scene_pck_decode_options(dir)?)?;
    let (owner, range) = pck
        .scn_data_shared(0)
        .context("generated basic wipe scene")?;
    let mut stream =
        SceneStream::new_shared_range_with_string_codec(owner, range, pck.string_codec)?;
    stream.jump_to_z_label(0)?;
    let mut ctx = CommandContext::new(dir.to_path_buf());
    let append_dir = ctx.globals.append_dir.clone();
    ctx.install_scene_metadata(&append_dir, &pck)?;
    ctx.screen_w = width;
    ctx.screen_h = height;
    let mut vm = SceneVm::with_config(VmConfig::from_env(), stream, ctx);
    vm.install_initial_scene_pck(pck, append_dir);
    vm.restart_scene_name("start", 0)?;
    let mut counts = [0; 3];
    let mut previous_progress = [None; 3];
    let mut frames = Vec::new();
    for _ in 0..45 {
        advance_virtual_clock(Duration::from_millis(16));
        vm.run_script_proc()?;
        vm.tick_frame()?;
        let frame = vm.ctx.render_frame_with_effects();
        let Some(wipe) = frame.wipe.as_ref() else {
            if counts == [6; 3] {
                break;
            }
            continue;
        };
        if !(0..=2).contains(&wipe.wipe_type)
            || !wipe.under.is_empty()
            || wipe.over.len() != 1
            || wipe.current.len() != 3
            || wipe.next.len() != 3
        {
            bail!(
                "real basic wipe did not yield its independent native sorter partitions: type={} under={} current={} next={} over={}",
                wipe.wipe_type,
                wipe.under.len(),
                wipe.current.len(),
                wipe.next.len(),
                wipe.over.len()
            );
        }
        let orders = |items: &[siglus_scene_vm::layer::RenderSprite]| {
            items
                .iter()
                .map(|item| item.wipe_sorter_order)
                .collect::<Vec<_>>()
        };
        if orders(&wipe.current) != [0, 10, 11]
            || orders(&wipe.next) != [0, 10, 11]
            || orders(&wipe.over) != [20]
            || wipe.current[0].sprite.image_id != wipe.next[0].sprite.image_id
        {
            bail!(
                "native basic wipe did not preserve its promoted shared lower order and overlap order"
            );
        }
        let kind = wipe.wipe_type as usize;
        if wipe.progress >= 0.0
            && wipe.progress < 1.0
            && previous_progress[kind] != Some(wipe.progress)
        {
            previous_progress[kind] = Some(wipe.progress);
            counts[kind] += 1;
            frames.push(frame);
        }
    }
    if counts != [6; 3] {
        bail!(
            "authored basic wipe did not deliver the actual initial and every interior sample: {counts:?}"
        );
    }
    Ok((vm.ctx.images, frames))
}
