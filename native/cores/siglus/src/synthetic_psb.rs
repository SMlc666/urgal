//! Zero-copyright synthetic PSB v3 binary encoder and E-mote test fixtures.
//!
//! Enables full end-to-end verification of unmodified upstream `eluna` +
//! `siglus_scene_vm::emote::SiglusEmoteRuntime` + `wgpu` `EmoteCompositor`
//! vs. Godot 4.7 Vulkan `RenderingDevice` without any commercial `.psb` assets.

use std::collections::{BTreeMap, HashMap, VecDeque};
use std::io::Write;
use std::sync::Arc;

use eluna::psb::{PSB_SIGNATURE, PsbValue, adler32};
use eluna::{EmoteDrawFrameInfo, EmoteDrawPass, EmoteStaticSprite};
use flate2::Compression;
use flate2::write::ZlibEncoder;
use siglus_scene_vm::emote::{EmoteDecodedTexture, EmoteRenderPacket, SiglusEmoteRuntime};

const PSB_TYPE_NULL: u8 = 0x01;
const PSB_TYPE_FALSE: u8 = 0x02;
const PSB_TYPE_TRUE: u8 = 0x03;
const PSB_TYPE_INTEGER_N: u8 = 0x04;
const PSB_TYPE_INTEGER_ARRAY_N: u8 = 0x0c;
const PSB_TYPE_STRING_N: u8 = 0x14;
const PSB_TYPE_RESOURCE_N: u8 = 0x18;
const PSB_TYPE_FLOAT0: u8 = 0x1d;
const PSB_TYPE_FLOAT: u8 = 0x1e;
const PSB_TYPE_DOUBLE: u8 = 0x1f;
const PSB_TYPE_LIST: u8 = 0x20;
const PSB_TYPE_OBJECT: u8 = 0x21;

fn uint_byte_width(v: u64) -> u8 {
    if v <= 0xff {
        1
    } else if v <= 0xffff {
        2
    } else if v <= 0x00ff_ffff {
        3
    } else if v <= 0xffff_ffff {
        4
    } else {
        8
    }
}

fn write_partial_u64(buf: &mut Vec<u8>, v: u64, width: u8) {
    let le = v.to_le_bytes();
    buf.extend_from_slice(&le[..width as usize]);
}

fn write_uint_array(buf: &mut Vec<u8>, values: &[u64]) {
    let len = values.len() as u64;
    let len_w = uint_byte_width(len);
    buf.push(PSB_TYPE_INTEGER_ARRAY_N + len_w);
    write_partial_u64(buf, len, len_w);

    let max_val = values.iter().copied().max().unwrap_or(0);
    let item_w = uint_byte_width(max_val);
    buf.push(PSB_TYPE_INTEGER_ARRAY_N + item_w);
    for &v in values {
        write_partial_u64(buf, v, item_w);
    }
}

fn collect_tables(
    val: &PsbValue,
    names: &mut BTreeMap<String, usize>,
    strings: &mut BTreeMap<String, usize>,
) {
    match val {
        PsbValue::String(s) => {
            if !strings.contains_key(s) {
                let id = strings.len();
                strings.insert(s.clone(), id);
            }
        }
        PsbValue::List(items) => {
            for item in items {
                collect_tables(item, names, strings);
            }
        }
        PsbValue::Object(fields) => {
            for (k, v) in fields {
                if !names.contains_key(k) {
                    let id = names.len();
                    names.insert(k.clone(), id);
                }
                collect_tables(v, names, strings);
            }
        }
        PsbValue::Null
        | PsbValue::Bool(_)
        | PsbValue::Int(_)
        | PsbValue::Float(_)
        | PsbValue::Double(_)
        | PsbValue::Resource(_)
        | PsbValue::ExtraResource(_)
        | PsbValue::Compiler(_) => {}
    }
}

fn encode_name_btree(names: &[String]) -> Vec<u8> {
    #[derive(Default)]
    struct TrieNode {
        children: BTreeMap<u8, usize>,
    }

    let mut nodes = vec![TrieNode::default()];
    let mut name_leaves = Vec::with_capacity(names.len());
    for name in names {
        let mut cur = 0usize;
        for &b in name.as_bytes() {
            if let Some(&next) = nodes[cur].children.get(&b) {
                cur = next;
            } else {
                let next = nodes.len();
                nodes.push(TrieNode::default());
                nodes[cur].children.insert(b, next);
                cur = next;
            }
        }
        name_leaves.push(cur);
    }

    let mut slot_of = vec![0usize; nodes.len()];
    let mut offsets: Vec<u64> = vec![0];
    let mut tree: Vec<u64> = vec![0];

    let mut queue = VecDeque::new();
    queue.push_back(0usize);
    while let Some(u) = queue.pop_front() {
        if nodes[u].children.is_empty() {
            continue;
        }
        let base = tree.len();
        let max_b = *nodes[u].children.keys().next_back().unwrap_or(&0) as usize;
        let needed = base + max_b + 1;
        if tree.len() < needed {
            tree.resize(needed, 0);
            offsets.resize(needed, 0);
        }
        let u_slot = slot_of[u];
        offsets[u_slot] = base as u64;
        for (&b, &child) in &nodes[u].children {
            let child_slot = base + b as usize;
            tree[child_slot] = u_slot as u64;
            slot_of[child] = child_slot;
            queue.push_back(child);
        }
    }

    let mut indexes = Vec::with_capacity(names.len());
    for leaf in name_leaves {
        let term_slot = tree.len();
        tree.push(slot_of[leaf] as u64);
        offsets.push(0);
        indexes.push(term_slot as u64);
    }

    let mut out = Vec::new();
    write_uint_array(&mut out, &offsets);
    write_uint_array(&mut out, &tree);
    write_uint_array(&mut out, &indexes);
    out
}

fn encode_value(
    val: &PsbValue,
    name_ids: &BTreeMap<String, usize>,
    string_ids: &BTreeMap<String, usize>,
    out: &mut Vec<u8>,
) {
    match val {
        PsbValue::Null => out.push(PSB_TYPE_NULL),
        PsbValue::Bool(false) => out.push(PSB_TYPE_FALSE),
        PsbValue::Bool(true) => out.push(PSB_TYPE_TRUE),
        PsbValue::Int(v) => {
            if *v == 0 {
                out.push(PSB_TYPE_INTEGER_N);
            } else if *v >= i8::MIN as i64 && *v <= i8::MAX as i64 {
                out.push(PSB_TYPE_INTEGER_N + 1);
                out.push(*v as i8 as u8);
            } else if *v >= i16::MIN as i64 && *v <= i16::MAX as i64 {
                out.push(PSB_TYPE_INTEGER_N + 2);
                out.extend_from_slice(&(*v as i16).to_le_bytes());
            } else if *v >= i32::MIN as i64 && *v <= i32::MAX as i64 {
                out.push(PSB_TYPE_INTEGER_N + 4);
                out.extend_from_slice(&(*v as i32).to_le_bytes());
            } else {
                out.push(PSB_TYPE_INTEGER_N + 8);
                out.extend_from_slice(&v.to_le_bytes());
            }
        }
        PsbValue::Float(f) => {
            if *f == 0.0 && !f.is_sign_negative() {
                out.push(PSB_TYPE_FLOAT0);
            } else {
                out.push(PSB_TYPE_FLOAT);
                out.extend_from_slice(&f.to_le_bytes());
            }
        }
        PsbValue::Double(d) => {
            out.push(PSB_TYPE_DOUBLE);
            out.extend_from_slice(&d.to_le_bytes());
        }
        PsbValue::String(s) => {
            let idx = string_ids[s] as u64;
            let w = uint_byte_width(idx);
            out.push(PSB_TYPE_STRING_N + w);
            write_partial_u64(out, idx, w);
        }
        PsbValue::Resource(idx) | PsbValue::ExtraResource(idx) => {
            let v = *idx as u64;
            let w = uint_byte_width(v);
            out.push(PSB_TYPE_RESOURCE_N + w);
            write_partial_u64(out, v, w);
        }
        PsbValue::List(items) => {
            out.push(PSB_TYPE_LIST);
            let mut offsets = Vec::with_capacity(items.len());
            let mut payload = Vec::new();
            for item in items {
                offsets.push(payload.len() as u64);
                encode_value(item, name_ids, string_ids, &mut payload);
            }
            write_uint_array(out, &offsets);
            out.extend_from_slice(&payload);
        }
        PsbValue::Object(fields) => {
            out.push(PSB_TYPE_OBJECT);
            let mut sorted: Vec<(&str, &PsbValue, u64)> = fields
                .iter()
                .map(|(k, v)| (k.as_str(), v, name_ids[k] as u64))
                .collect();
            sorted.sort_by_key(|&(_, _, id)| id);
            let mut key_ids = Vec::with_capacity(sorted.len());
            let mut offsets = Vec::with_capacity(sorted.len());
            let mut payload = Vec::new();
            for (_, v, id) in sorted {
                key_ids.push(id);
                offsets.push(payload.len() as u64);
                encode_value(v, name_ids, string_ids, &mut payload);
            }
            write_uint_array(out, &key_ids);
            write_uint_array(out, &offsets);
            out.extend_from_slice(&payload);
        }
        PsbValue::Compiler(_) => out.push(PSB_TYPE_NULL),
    }
}

/// Encodes a `PsbValue::Object` root and binary resource blobs into a valid
/// unencrypted PSB v3 byte buffer with Adler-32 header checksum.
pub fn encode_psb_v3(root: &PsbValue, resources: &[Vec<u8>]) -> Vec<u8> {
    let mut name_map = BTreeMap::new();
    let mut string_map = BTreeMap::new();
    collect_tables(root, &mut name_map, &mut string_map);

    let names: Vec<String> = name_map.keys().cloned().collect();
    let name_ids: BTreeMap<String, usize> = names
        .iter()
        .enumerate()
        .map(|(i, s)| (s.clone(), i))
        .collect();
    let strings: Vec<String> = string_map.keys().cloned().collect();
    let string_ids: BTreeMap<String, usize> = strings
        .iter()
        .enumerate()
        .map(|(i, s)| (s.clone(), i))
        .collect();

    let name_btree_bytes = encode_name_btree(&names);

    let mut string_offsets = Vec::with_capacity(strings.len());
    let mut string_data = Vec::new();
    for s in &strings {
        string_offsets.push(string_data.len() as u64);
        string_data.extend_from_slice(s.as_bytes());
        string_data.push(0);
    }
    let mut string_offset_table = Vec::new();
    write_uint_array(&mut string_offset_table, &string_offsets);

    let mut res_offsets = Vec::with_capacity(resources.len());
    let mut res_lengths = Vec::with_capacity(resources.len());
    let mut res_data = Vec::new();
    for blob in resources {
        res_offsets.push(res_data.len() as u64);
        res_lengths.push(blob.len() as u64);
        res_data.extend_from_slice(blob);
    }
    let mut res_offset_table = Vec::new();
    write_uint_array(&mut res_offset_table, &res_offsets);
    let mut res_length_table = Vec::new();
    write_uint_array(&mut res_length_table, &res_lengths);

    let mut root_bytes = Vec::new();
    encode_value(root, &name_ids, &string_ids, &mut root_bytes);

    let header_size = 0x2cu32; // PSB v3: 0x28 + 4-byte Adler-32 checksum
    let name_offset = header_size;
    let string_offset = name_offset + name_btree_bytes.len() as u32;
    let string_data_offset = string_offset + string_offset_table.len() as u32;
    let resource_offset = string_data_offset + string_data.len() as u32;
    let resource_length_offset = resource_offset + res_offset_table.len() as u32;
    let resource_data_offset = resource_length_offset + res_length_table.len() as u32;
    let root_offset = resource_data_offset + res_data.len() as u32;

    let mut out = Vec::with_capacity(root_offset as usize + root_bytes.len());
    out.extend_from_slice(&PSB_SIGNATURE.to_le_bytes());
    out.extend_from_slice(&3u16.to_le_bytes()); // version 3
    out.extend_from_slice(&0u16.to_le_bytes()); // flags = 0 (plain)
    out.extend_from_slice(&header_size.to_le_bytes()); // header_offset
    out.extend_from_slice(&name_offset.to_le_bytes());
    out.extend_from_slice(&string_offset.to_le_bytes());
    out.extend_from_slice(&string_data_offset.to_le_bytes());
    out.extend_from_slice(&resource_offset.to_le_bytes());
    out.extend_from_slice(&resource_length_offset.to_le_bytes());
    out.extend_from_slice(&resource_data_offset.to_le_bytes());
    out.extend_from_slice(&root_offset.to_le_bytes());
    let checksum = adler32(&out[0x08..0x28]);
    out.extend_from_slice(&checksum.to_le_bytes());

    out.extend_from_slice(&name_btree_bytes);
    out.extend_from_slice(&string_offset_table);
    out.extend_from_slice(&string_data);
    out.extend_from_slice(&res_offset_table);
    out.extend_from_slice(&res_length_table);
    out.extend_from_slice(&res_data);
    out.extend_from_slice(&root_bytes);
    out
}

/// Wraps plain PSB bytes in an MDF zlib container (`mdf\0` + u32 len + zlib).
pub fn wrap_mdf(plain_psb: &[u8]) -> Vec<u8> {
    let mut encoder = ZlibEncoder::new(Vec::new(), Compression::default());
    encoder
        .write_all(plain_psb)
        .expect("zlib write to Vec cannot fail");
    let compressed = encoder.finish().expect("zlib finish cannot fail");
    let mut out = Vec::with_capacity(8 + compressed.len());
    out.extend_from_slice(b"mdf\0");
    out.extend_from_slice(&(plain_psb.len() as u32).to_le_bytes());
    out.extend_from_slice(&compressed);
    out
}

fn obj(fields: Vec<(&str, PsbValue)>) -> PsbValue {
    PsbValue::Object(fields.into_iter().map(|(k, v)| (k.to_owned(), v)).collect())
}

fn s(val: &str) -> PsbValue {
    PsbValue::String(val.to_owned())
}

fn make_gradient_rgba(width: u32, height: u32, r_base: u8, g_base: u8, b_base: u8) -> Vec<u8> {
    let mut rgba = vec![0u8; (width * height * 4) as usize];
    for y in 0..height {
        for x in 0..width {
            let idx = ((y * width + x) * 4) as usize;
            let r = r_base.saturating_add(((x * 96) / width.max(1)) as u8);
            let g = g_base.saturating_add(((y * 96) / height.max(1)) as u8);
            let b = b_base;
            let a = if x == 0 || y == 0 || x + 1 == width || y + 1 == height {
                220
            } else {
                255
            };
            rgba[idx] = r;
            rgba[idx + 1] = g;
            rgba[idx + 2] = b;
            rgba[idx + 3] = a;
        }
    }
    rgba
}

fn make_mask_rgba(width: u32, height: u32) -> Vec<u8> {
    let mut rgba = vec![0u8; (width * height * 4) as usize];
    let cx = width as f32 * 0.5;
    let cy = height as f32 * 0.5;
    let rad = width.min(height) as f32 * 0.42;
    for y in 0..height {
        for x in 0..width {
            let dx = x as f32 + 0.5 - cx;
            let dy = y as f32 + 0.5 - cy;
            let inside = dx * dx + dy * dy <= rad * rad;
            let idx = ((y * width + x) * 4) as usize;
            if inside {
                rgba[idx] = 255;
                rgba[idx + 1] = 255;
                rgba[idx + 2] = 255;
                rgba[idx + 3] = 255;
            }
        }
    }
    rgba
}

fn make_synthetic_emote_root(include_talk_motion: bool) -> PsbValue {
    let source = obj(vec![
        (
            "tex_body",
            obj(vec![
                (
                    "texture",
                    obj(vec![
                        ("pixel", PsbValue::Resource(0)),
                        ("width", PsbValue::Int(16)),
                        ("height", PsbValue::Int(16)),
                        ("type", s("RGBA")),
                        ("bitCount", PsbValue::Int(32)),
                    ]),
                ),
                (
                    "icon",
                    obj(vec![(
                        "body",
                        obj(vec![
                            ("left", PsbValue::Float(0.0)),
                            ("top", PsbValue::Float(0.0)),
                            ("width", PsbValue::Float(16.0)),
                            ("height", PsbValue::Float(16.0)),
                            ("originX", PsbValue::Float(8.0)),
                            ("originY", PsbValue::Float(8.0)),
                            ("resolution", PsbValue::Float(1.0)),
                        ]),
                    )]),
                ),
            ]),
        ),
        (
            "tex_accent",
            obj(vec![
                (
                    "texture",
                    obj(vec![
                        ("pixel", PsbValue::Resource(1)),
                        ("width", PsbValue::Int(16)),
                        ("height", PsbValue::Int(16)),
                        ("type", s("RGBA")),
                        ("bitCount", PsbValue::Int(32)),
                    ]),
                ),
                (
                    "icon",
                    obj(vec![(
                        "accent",
                        obj(vec![
                            ("left", PsbValue::Float(0.0)),
                            ("top", PsbValue::Float(0.0)),
                            ("width", PsbValue::Float(16.0)),
                            ("height", PsbValue::Float(16.0)),
                            ("originX", PsbValue::Float(8.0)),
                            ("originY", PsbValue::Float(8.0)),
                            ("resolution", PsbValue::Float(1.0)),
                        ]),
                    )]),
                ),
            ]),
        ),
    ]);

    let idle_motion = obj(vec![
        ("lastTime", PsbValue::Int(60)),
        (
            "layer",
            PsbValue::List(vec![
                obj(vec![
                    ("label", s("body_base")),
                    ("type", PsbValue::Int(0)),
                    (
                        "frameList",
                        PsbValue::List(vec![
                            obj(vec![
                                ("time", PsbValue::Int(0)),
                                (
                                    "content",
                                    obj(vec![
                                        ("src", s("tex_body")),
                                        ("icon", s("body")),
                                        (
                                            "coord",
                                            PsbValue::List(vec![
                                                PsbValue::Float(0.0),
                                                PsbValue::Float(0.0),
                                                PsbValue::Float(0.0),
                                            ]),
                                        ),
                                        ("opa", PsbValue::Float(255.0)),
                                    ]),
                                ),
                            ]),
                            obj(vec![
                                ("time", PsbValue::Int(30)),
                                (
                                    "content",
                                    obj(vec![
                                        ("src", s("tex_body")),
                                        ("icon", s("body")),
                                        (
                                            "coord",
                                            PsbValue::List(vec![
                                                PsbValue::Float(8.0),
                                                PsbValue::Float(-4.0),
                                                PsbValue::Float(0.0),
                                            ]),
                                        ),
                                        ("opa", PsbValue::Float(255.0)),
                                    ]),
                                ),
                            ]),
                        ]),
                    ),
                ]),
                obj(vec![
                    ("label", s("accent_overlay")),
                    ("type", PsbValue::Int(0)),
                    (
                        "frameList",
                        PsbValue::List(vec![
                            obj(vec![
                                ("time", PsbValue::Int(0)),
                                (
                                    "content",
                                    obj(vec![
                                        ("src", s("tex_accent")),
                                        ("icon", s("accent")),
                                        (
                                            "coord",
                                            PsbValue::List(vec![
                                                PsbValue::Float(4.0),
                                                PsbValue::Float(2.0),
                                                PsbValue::Float(0.0),
                                            ]),
                                        ),
                                        ("opa", PsbValue::Float(192.0)),
                                        ("bm", PsbValue::Int(1)),
                                    ]),
                                ),
                            ]),
                            obj(vec![
                                ("time", PsbValue::Int(30)),
                                (
                                    "content",
                                    obj(vec![
                                        ("src", s("tex_accent")),
                                        ("icon", s("accent")),
                                        (
                                            "coord",
                                            PsbValue::List(vec![
                                                PsbValue::Float(-4.0),
                                                PsbValue::Float(4.0),
                                                PsbValue::Float(0.0),
                                            ]),
                                        ),
                                        ("opa", PsbValue::Float(220.0)),
                                        ("bm", PsbValue::Int(1)),
                                    ]),
                                ),
                            ]),
                        ]),
                    ),
                ]),
            ]),
        ),
    ]);

    let mut motions = vec![("idle", idle_motion)];
    if include_talk_motion {
        let talk_motion = obj(vec![
            ("lastTime", PsbValue::Int(30)),
            (
                "layer",
                PsbValue::List(vec![obj(vec![
                    ("label", s("body_talk")),
                    ("type", PsbValue::Int(0)),
                    (
                        "frameList",
                        PsbValue::List(vec![
                            obj(vec![
                                ("time", PsbValue::Int(0)),
                                (
                                    "content",
                                    obj(vec![
                                        ("src", s("tex_body")),
                                        ("icon", s("body")),
                                        (
                                            "coord",
                                            PsbValue::List(vec![
                                                PsbValue::Float(-4.0),
                                                PsbValue::Float(2.0),
                                                PsbValue::Float(0.0),
                                            ]),
                                        ),
                                        ("opa", PsbValue::Float(255.0)),
                                    ]),
                                ),
                            ]),
                            obj(vec![
                                ("time", PsbValue::Int(15)),
                                (
                                    "content",
                                    obj(vec![
                                        ("src", s("tex_body")),
                                        ("icon", s("body")),
                                        (
                                            "coord",
                                            PsbValue::List(vec![
                                                PsbValue::Float(8.0),
                                                PsbValue::Float(-2.0),
                                                PsbValue::Float(0.0),
                                            ]),
                                        ),
                                        ("opa", PsbValue::Float(255.0)),
                                    ]),
                                ),
                            ]),
                        ]),
                    ),
                ])]),
            ),
        ]);
        motions.push(("talk", talk_motion));
    }

    let mut timelines = vec![obj(vec![
        ("label", s("idle")),
        ("loopBegin", PsbValue::Float(0.0)),
        ("loopEnd", PsbValue::Float(60.0)),
        ("lastTime", PsbValue::Float(60.0)),
        (
            "variableList",
            PsbValue::List(vec![obj(vec![
                ("label", s("face_talk")),
                (
                    "frameList",
                    PsbValue::List(vec![obj(vec![
                        ("time", PsbValue::Float(0.0)),
                        ("type", PsbValue::Int(1)),
                        (
                            "content",
                            obj(vec![
                                ("value", PsbValue::Float(0.0)),
                                ("easing", PsbValue::Float(0.0)),
                            ]),
                        ),
                    ])]),
                ),
            ])]),
        ),
    ])];
    if include_talk_motion {
        timelines.push(obj(vec![
            ("label", s("talk")),
            ("loopBegin", PsbValue::Float(-1.0)),
            ("loopEnd", PsbValue::Float(30.0)),
            ("lastTime", PsbValue::Float(30.0)),
            (
                "variableList",
                PsbValue::List(vec![obj(vec![
                    ("label", s("face_talk")),
                    (
                        "frameList",
                        PsbValue::List(vec![
                            obj(vec![
                                ("time", PsbValue::Float(0.0)),
                                ("type", PsbValue::Int(1)),
                                (
                                    "content",
                                    obj(vec![
                                        ("value", PsbValue::Float(0.0)),
                                        ("easing", PsbValue::Float(0.0)),
                                    ]),
                                ),
                            ]),
                            obj(vec![
                                ("time", PsbValue::Float(15.0)),
                                ("type", PsbValue::Int(1)),
                                (
                                    "content",
                                    obj(vec![
                                        ("value", PsbValue::Float(1.0)),
                                        ("easing", PsbValue::Float(0.0)),
                                    ]),
                                ),
                            ]),
                            obj(vec![
                                ("time", PsbValue::Float(30.0)),
                                ("type", PsbValue::Int(1)),
                                (
                                    "content",
                                    obj(vec![
                                        ("value", PsbValue::Float(0.0)),
                                        ("easing", PsbValue::Float(0.0)),
                                    ]),
                                ),
                            ]),
                        ]),
                    ),
                ])]),
            ),
        ]));
    }

    obj(vec![
        ("spec", s("COMMON")),
        (
            "metadata",
            obj(vec![
                (
                    "base",
                    obj(vec![("chara", s("all_parts")), ("motion", s("idle"))]),
                ),
                ("timelineControl", PsbValue::List(timelines)),
            ]),
        ),
        ("source", source),
        (
            "object",
            obj(vec![("all_parts", obj(vec![("motion", obj(motions))]))]),
        ),
    ])
}

/// Builds a valid, zero-copyright MDF-wrapped PSB v3 E-mote model with two
/// RGBA32 textures and two animated timelines (`idle`, `talk`).
pub fn build_synthetic_emote_psb_mdf() -> Vec<u8> {
    let root = make_synthetic_emote_root(true);
    let tex0 = make_gradient_rgba(16, 16, 110, 50, 40);
    let tex1 = make_gradient_rgba(16, 16, 40, 120, 140);
    let plain = encode_psb_v3(&root, &[tex0, tex1]);
    wrap_mdf(&plain)
}

/// Builds a 2-file PSB source pair (`base_psb`, `extra_tl_psb`) to test
/// `SiglusEmoteRuntime::from_psb_sources`.
pub fn build_synthetic_emote_psb_sources() -> (Vec<u8>, Vec<u8>) {
    let base_root = make_synthetic_emote_root(false);
    let tex0 = make_gradient_rgba(16, 16, 110, 50, 40);
    let tex1 = make_gradient_rgba(16, 16, 40, 120, 140);
    let base_psb = encode_psb_v3(&base_root, &[tex0, tex1]);

    let extra_timeline = obj(vec![
        ("label", s("extra_nod")),
        ("loopBegin", PsbValue::Float(-1.0)),
        ("loopEnd", PsbValue::Float(20.0)),
        ("lastTime", PsbValue::Float(20.0)),
        (
            "variableList",
            PsbValue::List(vec![obj(vec![
                ("label", s("face_talk")),
                (
                    "frameList",
                    PsbValue::List(vec![
                        obj(vec![
                            ("time", PsbValue::Float(0.0)),
                            ("type", PsbValue::Int(1)),
                            (
                                "content",
                                obj(vec![
                                    ("value", PsbValue::Float(0.0)),
                                    ("easing", PsbValue::Float(0.0)),
                                ]),
                            ),
                        ]),
                        obj(vec![
                            ("time", PsbValue::Float(10.0)),
                            ("type", PsbValue::Int(1)),
                            (
                                "content",
                                obj(vec![
                                    ("value", PsbValue::Float(1.0)),
                                    ("easing", PsbValue::Float(0.0)),
                                ]),
                            ),
                        ]),
                        obj(vec![
                            ("time", PsbValue::Float(20.0)),
                            ("type", PsbValue::Int(1)),
                            (
                                "content",
                                obj(vec![
                                    ("value", PsbValue::Float(0.0)),
                                    ("easing", PsbValue::Float(0.0)),
                                ]),
                            ),
                        ]),
                    ]),
                ),
            ])]),
        ),
    ]);

    let extra_root = obj(vec![
        ("spec", s("COMMON")),
        (
            "metadata",
            obj(vec![
                (
                    "base",
                    obj(vec![("chara", s("all_parts")), ("motion", s("idle"))]),
                ),
                ("timelineControl", PsbValue::List(vec![extra_timeline])),
            ]),
        ),
        ("source", obj(vec![])),
        (
            "object",
            obj(vec![(
                "all_parts",
                obj(vec![(
                    "motion",
                    obj(vec![(
                        "extra_nod",
                        obj(vec![
                            ("lastTime", PsbValue::Int(20)),
                            ("layer", PsbValue::List(vec![])),
                        ]),
                    )]),
                )]),
            )]),
        ),
    ]);
    let extra_psb = encode_psb_v3(&extra_root, &[]);
    (base_psb, extra_psb)
}

#[allow(clippy::too_many_arguments)]
fn make_dfi(
    template: &EmoteDrawFrameInfo,
    key: Vec<u64>,
    draw_index: usize,
    pass: EmoteDrawPass,
    stencil_type: i64,
    stencil_phase: i64,
    stencil_parent: Option<Vec<u64>>,
    clip_rect: Option<[f32; 4]>,
    wipe: Option<(f32, f32)>,
) -> EmoteDrawFrameInfo {
    let mut info = template.clone();
    info.layer_label = Some(format!("matrix_{draw_index}"));
    info.native_draw_key = key;
    info.draw_index = draw_index;
    info.path = format!("matrix/{draw_index}");
    info.layer_type = 2;
    info.ready_to_draw = true;
    info.submitted_to_draw_frame = true;
    info.clip_rect = clip_rect;
    info.stencil_type = stencil_type;
    info.stencil_phase = stencil_phase;
    info.stencil_composite_item = false;
    info.stencil_wipe_enabled = wipe.is_some();
    info.stencil_wipe_reverse = false;
    info.stencil_wipe_scale = wipe.map_or(0.0, |w| w.0);
    info.stencil_wipe_bias = wipe.map_or(0.0, |w| w.1);
    info.stencil_composite_mask_layer_list.clear();
    info.stencil_composite_target_paths.clear();
    info.parent_mask_path = None;
    info.stencil_parent_path = None;
    info.stencil_parent_native_key = stencil_parent;
    info.pass = pass;
    info
}

#[allow(clippy::too_many_arguments)]
fn make_sprite(
    tex_idx: u32,
    feedback_history: bool,
    center_x: f32,
    center_y: f32,
    width: f32,
    height: f32,
    opacity: f32,
    blend_mode: u32,
    corner_color: u32,
    info: EmoteDrawFrameInfo,
) -> EmoteStaticSprite {
    EmoteStaticSprite {
        label: info.layer_label.clone(),
        motion_name: "feature_matrix".to_owned(),
        texture_name: format!("tex_{tex_idx}"),
        texture_resource_index: tex_idx,
        texture_width: 16,
        texture_height: 16,
        texture_format: Some("RGBA".to_owned()),
        icon_name: "icon".to_owned(),
        feedback_history,
        z: 0.0,
        opacity,
        blend_mode,
        blend_parameter: 0.0,
        corner_colors: [corner_color; 4],
        visible: true,
        center_x,
        center_y,
        width,
        height,
        scale_x: 1.0,
        scale_y: 1.0,
        rotation_degrees: 0.0,
        world_transform: [1.0, 0.0, 0.0, 1.0, 0.0, 0.0],
        uv_left: 0.0,
        uv_top: 0.0,
        uv_right: 1.0,
        uv_bottom: 1.0,
        mesh: None,
        draw_frame_info: info,
    }
}

/// Builds a two-frame high-order E-mote feature matrix (`Packet A`, `Packet B`)
/// cloned from a genuine `SiglusEmoteRuntime` packet so `Packet B` samples
/// `Packet A` via `feedback_history = true`.
///
/// Covers:
/// - All 6 native blend modes (`0`=Normal, `1`=Add, `2`=Sub, `3`=Mul, `4`=Screen, `5`=Invert)
/// - `rgb_mul_2` (`blend_mode = 0x10`) + `clip_rect`
/// - Nested inner (`phase=1`) + outer (`phase=2`) stencil clipping + `stencil_wipe_enabled`
/// - Previous-frame `feedback_history = true` texture sampling
pub fn build_emote_feature_matrix_packets(
    width: u32,
    height: u32,
) -> anyhow::Result<(Arc<EmoteRenderPacket>, Arc<EmoteRenderPacket>)> {
    let mdf = build_synthetic_emote_psb_mdf();
    let rt = SiglusEmoteRuntime::from_psb_bytes(&mdf, None)?;
    let base_pkt = rt.packet(i64::from(width), i64::from(height), 0, 0, false);
    let base_scene = base_pkt.scene.as_ref();
    let template_layer = base_scene
        .layer_states
        .first()
        .ok_or_else(|| anyhow::anyhow!("synthetic PSB produced empty layer_states"))?
        .clone();
    let template_dfi = template_layer.draw_frame_info.clone();

    let mut textures = HashMap::new();
    textures.insert(
        0u32,
        EmoteDecodedTexture {
            width: 16,
            height: 16,
            rgba: Arc::new(make_gradient_rgba(16, 16, 90, 70, 110)),
        },
    );
    textures.insert(
        1u32,
        EmoteDecodedTexture {
            width: 16,
            height: 16,
            rgba: Arc::new(make_gradient_rgba(16, 16, 120, 80, 40)),
        },
    );
    textures.insert(
        2u32,
        EmoteDecodedTexture {
            width: 16,
            height: 16,
            rgba: Arc::new(make_mask_rgba(16, 16)),
        },
    );
    let textures = Arc::new(textures);

    let info_base = make_dfi(
        &template_dfi,
        vec![1],
        0,
        EmoteDrawPass::Normal,
        0,
        0,
        None,
        None,
        None,
    );
    let info_add = make_dfi(
        &template_dfi,
        vec![2],
        1,
        EmoteDrawPass::Normal,
        0,
        0,
        None,
        None,
        None,
    );
    let info_sub = make_dfi(
        &template_dfi,
        vec![3],
        2,
        EmoteDrawPass::Normal,
        0,
        0,
        None,
        None,
        None,
    );
    let info_mul = make_dfi(
        &template_dfi,
        vec![4],
        3,
        EmoteDrawPass::Normal,
        0,
        0,
        None,
        None,
        None,
    );
    let info_scr = make_dfi(
        &template_dfi,
        vec![5],
        4,
        EmoteDrawPass::Normal,
        0,
        0,
        None,
        None,
        None,
    );
    let info_mul2_clip = make_dfi(
        &template_dfi,
        vec![6],
        5,
        EmoteDrawPass::Normal,
        0,
        0,
        None,
        Some([-24.0, -18.0, 0.0, 2.0]),
        None,
    );
    let info_inner_mask = make_dfi(
        &template_dfi,
        vec![7],
        6,
        EmoteDrawPass::MaskGeneration,
        1,
        1,
        None,
        None,
        None,
    );
    let info_outer_mask = make_dfi(
        &template_dfi,
        vec![8],
        7,
        EmoteDrawPass::MaskGeneration,
        2,
        2,
        Some(vec![7]),
        None,
        None,
    );
    let info_stenciled = make_dfi(
        &template_dfi,
        vec![9],
        8,
        EmoteDrawPass::Normal,
        0,
        0,
        Some(vec![8]),
        None,
        Some((0.8, 0.1)),
    );

    let infos_a = vec![
        info_base.clone(),
        info_add.clone(),
        info_sub.clone(),
        info_mul.clone(),
        info_scr.clone(),
        info_mul2_clip.clone(),
        info_inner_mask.clone(),
        info_outer_mask.clone(),
        info_stenciled.clone(),
    ];

    let mut scene_a = base_scene.clone();
    scene_a.sprites = vec![
        make_sprite(
            0,
            false,
            0.0,
            0.0,
            60.0,
            44.0,
            1.0,
            0,
            0xFFFF_FFFF,
            info_base,
        ),
        make_sprite(
            1,
            false,
            -19.0,
            -11.0,
            14.0,
            14.0,
            0.75,
            1,
            0xFFFF_FFFF,
            info_add,
        ),
        make_sprite(
            1,
            false,
            -1.0,
            -11.0,
            14.0,
            14.0,
            0.60,
            2,
            0xFFFF_FFFF,
            info_sub,
        ),
        make_sprite(
            1,
            false,
            17.0,
            -11.0,
            14.0,
            14.0,
            0.85,
            3,
            0xFFFF_FFFF,
            info_mul,
        ),
        make_sprite(
            1,
            false,
            -19.0,
            9.0,
            14.0,
            14.0,
            0.70,
            4,
            0xFFFF_FFFF,
            info_scr,
        ),
        make_sprite(
            1,
            false,
            -12.0,
            -7.0,
            32.0,
            26.0,
            0.65,
            0x10,
            0x8080_80FF,
            info_mul2_clip,
        ),
        make_sprite(
            2,
            false,
            13.0,
            11.0,
            22.0,
            22.0,
            1.0,
            0,
            0xFFFF_FFFF,
            info_inner_mask,
        ),
        make_sprite(
            2,
            false,
            16.0,
            12.0,
            10.0,
            10.0,
            1.0,
            0,
            0xFFFF_FFFF,
            info_outer_mask,
        ),
        make_sprite(
            1,
            false,
            13.0,
            10.0,
            26.0,
            24.0,
            1.0,
            0,
            0xE0C0_FFFF,
            info_stenciled,
        ),
    ];
    scene_a.layer_states = infos_a
        .iter()
        .map(|info| {
            let mut ls = template_layer.clone();
            ls.path = info.path.clone();
            ls.draw_frame_info = info.clone();
            ls
        })
        .collect();
    scene_a.draw_frame_info = infos_a;
    scene_a.composite_mask_owners.clear();
    scene_a.composite_mask_sources_by_key.clear();

    let mut packet_a = base_pkt.as_ref().clone();
    packet_a.version = 100;
    packet_a.width = width;
    packet_a.height = height;
    packet_a.rep_x = 0.0;
    packet_a.rep_y = 0.0;
    packet_a.scene = Arc::new(scene_a);
    packet_a.textures = Arc::clone(&textures);

    // Packet B: feedback_history = true sampling Packet A's output + blend_mode 5 (Invert)
    let info_fb = make_dfi(
        &template_dfi,
        vec![10],
        0,
        EmoteDrawPass::Normal,
        0,
        0,
        None,
        None,
        None,
    );
    let info_inv = make_dfi(
        &template_dfi,
        vec![11],
        1,
        EmoteDrawPass::Normal,
        0,
        0,
        None,
        None,
        None,
    );
    let infos_b = vec![info_fb.clone(), info_inv.clone()];

    let mut scene_b = base_scene.clone();
    scene_b.sprites = vec![
        make_sprite(
            0,
            true,
            0.0,
            0.0,
            width as f32,
            height as f32,
            1.0,
            0,
            0xFFFF_FFFF,
            info_fb,
        ),
        make_sprite(
            1,
            false,
            0.0,
            0.0,
            20.0,
            16.0,
            0.50,
            5,
            0xFFFF_FFFF,
            info_inv,
        ),
    ];
    scene_b.layer_states = infos_b
        .iter()
        .map(|info| {
            let mut ls = template_layer.clone();
            ls.path = info.path.clone();
            ls.draw_frame_info = info.clone();
            ls
        })
        .collect();
    scene_b.draw_frame_info = infos_b;
    scene_b.composite_mask_owners.clear();
    scene_b.composite_mask_sources_by_key.clear();

    let mut packet_b = packet_a.clone();
    packet_b.version = 101;
    packet_b.scene = Arc::new(scene_b);
    packet_b.textures = textures;

    Ok((Arc::new(packet_a), Arc::new(packet_b)))
}

#[cfg(test)]
mod tests {
    use super::*;
    use eluna::psb::{PsbFile, PsbNormalizeOptions};

    #[test]
    fn synthetic_psb_mdf_roundtrips_through_upstream_siglus_emote_runtime() {
        let mdf_bytes = build_synthetic_emote_psb_mdf();
        let (_plain, psb) = PsbFile::parse_normalized(&mdf_bytes, &PsbNormalizeOptions::default())
            .expect("synthetic MDF PSB must parse cleanly in upstream eluna");
        assert_eq!(psb.version, 3);
        assert_eq!(psb.resources.len(), 2);

        let mut rt = SiglusEmoteRuntime::from_psb_bytes(&mdf_bytes, None)
            .expect("upstream SiglusEmoteRuntime::from_psb_bytes must succeed");
        let p0 = rt.packet(64, 48, 0, 0, false);
        assert!(!p0.scene.sprites.is_empty(), "idle scene must emit sprites");
        assert_eq!(p0.textures.len(), 2);
        let pos0 = (
            p0.scene.sprites[0].center_x,
            p0.scene.sprites[0].world_transform[4],
        );

        rt.progress_ms(250)
            .expect("progress_ms must advance timeline");
        let p1 = rt.packet(64, 48, 0, 0, false);
        assert!(p1.version > p0.version);
        let pos1 = (
            p1.scene.sprites[0].center_x,
            p1.scene.sprites[0].world_transform[4],
        );
        assert!(
            (pos1.0 - pos0.0).abs() > 0.1 || (pos1.1 - pos0.1).abs() > 0.1,
            "timeline progression must move sprite: pos0={pos0:?} pos1={pos1:?}"
        );

        rt.play_timeline("talk", 0)
            .expect("play_timeline(talk) must succeed");
        rt.set_face_talk(0.75).expect("set_face_talk must succeed");
        rt.progress_ms(125)
            .expect("progress_ms on talk must succeed");

        let cloned = rt.clone_for_object();
        let pc = cloned.packet(64, 48, 0, 0, false);
        assert_ne!(
            pc.render_id, p0.render_id,
            "clone_for_object must allocate fresh render_id"
        );
        assert!(!pc.alpha_hit_test(-1, -1));
    }

    #[test]
    fn synthetic_psb_multi_source_merge_works() {
        let (base, extra) = build_synthetic_emote_psb_sources();
        let mut rt = SiglusEmoteRuntime::from_psb_sources(&[&base, &extra], None)
            .expect("from_psb_sources must merge base + extra timeline PSB");
        rt.play_timeline("extra_nod", 0)
            .expect("merged extra_nod timeline must be playable");
        rt.progress_ms(100)
            .expect("progress_ms on merged runtime must succeed");
    }

    #[test]
    fn emote_feature_matrix_packets_build_cleanly() {
        let (pa, pb) =
            build_emote_feature_matrix_packets(64, 48).expect("feature matrix must build");
        assert_eq!(pa.render_id, pb.render_id);
        assert_ne!(pa.version, pb.version);
        assert_eq!(pa.scene.sprites.len(), 9);
        assert_eq!(pb.scene.sprites.len(), 2);
        assert!(pb.scene.sprites[0].feedback_history);
    }
}
