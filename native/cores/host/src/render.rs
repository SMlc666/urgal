// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

//! Shared, immutable CPU texture ownership, not a software renderer.
//! Source formats, draw commands and compositing remain outside this module.

use std::any::{Any, TypeId};
use std::collections::{BTreeMap, BTreeSet, VecDeque};
use std::fmt;
use std::marker::PhantomData;
use std::rc::Rc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Weak};

pub const RECENT_IMAGE_HASHES: usize = 128;
const MIN_CACHED_IMAGE_BYTES: usize = 1024;

type ErasedPixels = dyn Any + Send + Sync;

/// A type-level read-only projection of an immutable allocation. An engine
/// can implement this for a local marker and its own resource type, without
/// putting that type or a VM dependency into the common host.
pub trait PixelProjection<T>: 'static {
    fn rgba(value: &T) -> &[u8];
}

pub struct VecRgba;
impl PixelProjection<Vec<u8>> for VecRgba {
    fn rgba(value: &Vec<u8>) -> &[u8] {
        value.as_slice()
    }
}

/// Arc-erased original allocation, without allocating a second wrapper or
/// copying the pixels. Type identity of the projection is part of the weak
/// memo key: two views of the same Arc are not silently treated as aliases.
#[derive(Clone)]
pub struct PixelLease {
    owner: Arc<ErasedPixels>,
    projection: TypeId,
    bytes: for<'a> fn(&'a ErasedPixels) -> &'a [u8],
}

impl PixelLease {
    pub fn from_arc<T, P>(source: Arc<T>) -> Self
    where
        T: Any + Send + Sync,
        P: PixelProjection<T>,
    {
        fn bytes<T: Any + Send + Sync, P: PixelProjection<T>>(source: &ErasedPixels) -> &[u8] {
            P::rgba(source.downcast_ref::<T>().expect("pixel allocation type"))
        }
        Self {
            owner: source,
            projection: TypeId::of::<P>(),
            bytes: bytes::<T, P>,
        }
    }

    pub fn from_vec(pixels: Vec<u8>) -> Self {
        Self::from_arc::<_, VecRgba>(Arc::new(pixels))
    }
    pub fn rgba(&self) -> &[u8] {
        (self.bytes)(&*self.owner)
    }
    pub fn same_allocation(&self, other: &Self) -> bool {
        self.projection == other.projection && Arc::ptr_eq(&self.owner, &other.owner)
    }
    pub fn weak_owner(&self) -> Weak<ErasedPixels> {
        Arc::downgrade(&self.owner)
    }
}

impl fmt::Debug for PixelLease {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PixelLease")
            .field("bytes", &self.rgba().len())
            .finish()
    }
}

#[derive(Debug, Clone)]
pub struct FrameTexture {
    pub width: u32,
    pub height: u32,
    pub hash: u64,
    owner: PixelLease,
}

impl FrameTexture {
    pub fn new(
        width: u32,
        height: u32,
        owner: PixelLease,
        memo: Option<&mut ImageHashMemo>,
    ) -> Self {
        let hash = match memo {
            Some(memo) => memo.hash_owner(&owner, width, height),
            None => hash_rgba_image(width, height, owner.rgba()),
        };
        Self {
            width,
            height,
            hash,
            owner,
        }
    }
    pub fn rgba(&self) -> &[u8] {
        self.owner.rgba()
    }
    pub fn pixel_lease(&self) -> PixelLease {
        self.owner.clone()
    }
    pub fn key(&self) -> String {
        format!("img_{:016x}", self.hash)
    }
    pub fn same_allocation(&self, other: &Self) -> bool {
        self.owner.same_allocation(&other.owner)
    }
    pub fn weak_owner(&self) -> Weak<ErasedPixels> {
        self.owner.weak_owner()
    }
    pub fn matches(&self, other: &Self) -> bool {
        self.width == other.width
            && self.height == other.height
            && (self.same_allocation(other) || self.rgba() == other.rgba())
    }
}

/// FNV-1a over dimensions and tightly packed RGBA8: preserves the existing
/// Urgal C++ texture content key. A hash is not by itself a collision proof.
pub fn hash_rgba_image(width: u32, height: u32, rgba: &[u8]) -> u64 {
    let mut hash = 0xcbf2_9ce4_8422_2325;
    for byte in width
        .to_le_bytes()
        .into_iter()
        .chain(height.to_le_bytes())
        .chain(rgba.iter().copied())
    {
        hash ^= u64::from(byte);
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    hash
}

type WeakHash = (Weak<ErasedPixels>, TypeId, u32, u32, u64);
/// A weak key reserves allocation identity but never retains its pixels.
#[derive(Default)]
pub struct ImageHashMemo {
    recent: VecDeque<WeakHash>,
}

impl ImageHashMemo {
    pub fn hash_owner(&mut self, owner: &PixelLease, width: u32, height: u32) -> u64 {
        if owner.rgba().len() < MIN_CACHED_IMAGE_BYTES {
            return hash_rgba_image(width, height, owner.rgba());
        }
        if let Some(index) = self.recent.iter().position(|(weak, projection, w, h, _)| {
            *w == width
                && *h == height
                && *projection == owner.projection
                && std::ptr::addr_eq(weak.as_ptr(), Arc::as_ptr(&owner.owner))
        }) {
            let entry = self.recent.remove(index).expect("known recent image");
            let hash = entry.4;
            self.recent.push_front(entry);
            return hash;
        }
        let hash = hash_rgba_image(width, height, owner.rgba());
        if self.recent.len() == RECENT_IMAGE_HASHES {
            self.recent.pop_back();
        }
        self.recent
            .push_front((owner.weak_owner(), owner.projection, width, height, hash));
        hash
    }

    pub fn len(&self) -> usize {
        self.recent.len()
    }
    pub fn is_empty(&self) -> bool {
        self.recent.is_empty()
    }
    pub fn contains_allocation<T>(&self, witness: &Weak<T>) -> bool {
        self.recent
            .iter()
            .any(|(owner, ..)| std::ptr::addr_eq(owner.as_ptr(), witness.as_ptr()))
    }
}

/// Shared native ABI packet owner. The view arrays and complete command
/// bytes are owned together with immutable source pixels. The owner may
/// step or destroy its current resources while an acquired lease remains
/// alive; the packet never acquires a renderer/device handle.
pub struct RenderTextureSource {
    id: u32,
    width: u32,
    height: u32,
    pixels: PixelLease,
}

impl RenderTextureSource {
    pub fn new(id: u32, width: u32, height: u32, pixels: PixelLease) -> Self {
        Self {
            id,
            width,
            height,
            pixels,
        }
    }
    pub fn from_frame(id: u32, frame: &FrameTexture) -> Self {
        Self::new(id, frame.width, frame.height, frame.pixel_lease())
    }
}

pub const MAX_RENDER_IR_BYTES: usize = 64 * 1024 * 1024;

pub struct RenderIrLease {
    pub view: crate::abi::UrgalRenderIrViewV1,
    pub textures: Box<[crate::abi::UrgalTextureViewV1]>,
    _commands: Arc<Vec<u8>>,
    _sources: Vec<RenderTextureSource>,
}

impl RenderIrLease {
    pub fn new(
        version: u32,
        command_count: u32,
        generation: u64,
        commands: Arc<Vec<u8>>,
        sources: Vec<RenderTextureSource>,
    ) -> Result<Self, TextureStoreError> {
        use crate::abi::*;
        if version == 0 || generation == 0 || commands.is_empty() {
            return Err(TextureStoreError::Invalid);
        }
        if commands.len() > MAX_RENDER_IR_BYTES || sources.len() > HOST_TEXTURE_LIMITS.max_count {
            return Err(TextureStoreError::Budget);
        }
        let mut total = 0usize;
        let mut ids = BTreeSet::new();
        let mut textures = Vec::with_capacity(sources.len());
        for source in &sources {
            if source.id == 0
                || source.width == 0
                || source.height == 0
                || source.width > HOST_TEXTURE_LIMITS.max_dimension
                || source.height > HOST_TEXTURE_LIMITS.max_dimension
            {
                return Err(TextureStoreError::Invalid);
            }
            if !ids.insert(source.id) {
                return Err(TextureStoreError::Duplicate);
            }
            let stride = source
                .width
                .checked_mul(4)
                .ok_or(TextureStoreError::Budget)?;
            let bytes = (stride as usize)
                .checked_mul(source.height as usize)
                .ok_or(TextureStoreError::Budget)?;
            if source.pixels.rgba().len() != bytes {
                return Err(TextureStoreError::Invalid);
            }
            total = total.checked_add(bytes).ok_or(TextureStoreError::Budget)?;
            if total > HOST_TEXTURE_LIMITS.max_bytes {
                return Err(TextureStoreError::Budget);
            }
            textures.push(UrgalTextureViewV1 {
                struct_size: std::mem::size_of::<UrgalTextureViewV1>() as u32,
                texture_id: source.id,
                width: source.width,
                height: source.height,
                stride_bytes: stride,
                pixel_format: URGAL_PIXEL_FORMAT_RGBA8888,
                generation,
                pixels: source.pixels.rgba().as_ptr(),
                byte_len: bytes,
            });
        }
        let textures = textures.into_boxed_slice();
        let view = UrgalRenderIrViewV1 {
            struct_size: std::mem::size_of::<UrgalRenderIrViewV1>() as u32,
            ir_version: version,
            command_count,
            texture_count: textures.len() as u32,
            generation,
            command_bytes: commands.as_ptr(),
            command_byte_len: commands.len(),
            textures: if textures.is_empty() {
                std::ptr::null()
            } else {
                textures.as_ptr()
            },
        };
        Ok(Self {
            view,
            textures,
            _commands: commands,
            _sources: sources,
        })
    }

    pub fn matches_view(&self, view: &crate::abi::UrgalRenderIrViewV1) -> bool {
        self.view.generation == view.generation && self.view.command_bytes == view.command_bytes
    }

    pub fn texture(&self, id: u32) -> Option<&crate::abi::UrgalTextureViewV1> {
        self.textures
            .iter()
            .find(|texture| texture.texture_id == id)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TextureLimits {
    pub max_count: usize,
    pub max_bytes: usize,
    pub max_dimension: u32,
}

// Same existing native IR/renderer input bounds (logical bytes, not device
// staging allocations or immutable frames still retained by a consumer).
pub const HOST_TEXTURE_LIMITS: TextureLimits = TextureLimits {
    max_count: 512,
    max_bytes: 128 * 1024 * 1024,
    max_dimension: 16384,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TextureStoreError {
    Invalid,
    Budget,
    ForeignOwner,
    Stale,
    Duplicate,
    Exhausted,
}
impl fmt::Display for TextureStoreError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "native texture store: {self:?}")
    }
}
impl std::error::Error for TextureStoreError {}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TextureRevision {
    pub stream: u64,
    pub id: u32,
    pub revision: u64,
    pub width: u32,
    pub height: u32,
    pub opaque: bool,
}

#[derive(Debug, Clone)]
pub struct RevisionTextureLease {
    info: TextureRevision,
    frame: FrameTexture,
}
impl RevisionTextureLease {
    pub fn info(&self) -> TextureRevision {
        self.info
    }
    pub fn frame(&self) -> &FrameTexture {
        &self.frame
    }
    pub fn rgba(&self) -> &[u8] {
        self.frame.rgba()
    }
}

/// An ordinary host-side texture inventory with stable IDs and revision
/// snapshots. Mutation is creator-only; immutable leases may be transferred
/// to render consumers without retaining the core, device or this store.
pub struct RevisionTextureStore {
    limits: TextureLimits,
    stream: u64,
    next_id: u32,
    bytes: usize,
    entries: BTreeMap<u32, RevisionTextureLease>,
    memo: ImageHashMemo,
    _owner_only: PhantomData<Rc<()>>,
}

impl RevisionTextureStore {
    pub fn new(limits: TextureLimits) -> Result<Self, TextureStoreError> {
        static NEXT_STREAM: AtomicU64 = AtomicU64::new(1);
        if limits.max_count == 0 || limits.max_bytes == 0 || limits.max_dimension == 0 {
            return Err(TextureStoreError::Invalid);
        }
        let mut stream = NEXT_STREAM.load(Ordering::Relaxed);
        loop {
            let next = stream.checked_add(1).ok_or(TextureStoreError::Exhausted)?;
            match NEXT_STREAM.compare_exchange_weak(
                stream,
                next,
                Ordering::Relaxed,
                Ordering::Relaxed,
            ) {
                Ok(_) => break,
                Err(actual) => stream = actual,
            }
        }
        Ok(Self {
            limits,
            stream,
            next_id: 0,
            bytes: 0,
            entries: BTreeMap::new(),
            memo: ImageHashMemo::default(),
            _owner_only: PhantomData,
        })
    }
    pub fn stream(&self) -> u64 {
        self.stream
    }
    pub fn limits(&self) -> TextureLimits {
        self.limits
    }
    pub fn retained_bytes(&self) -> usize {
        self.bytes
    }
    pub fn len(&self) -> usize {
        self.entries.len()
    }
    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }
    pub fn info(&self, id: u32) -> Option<TextureRevision> {
        self.entries.get(&id).map(RevisionTextureLease::info)
    }

    fn image_bytes(&self, width: u32, height: u32) -> Result<usize, TextureStoreError> {
        if width == 0
            || height == 0
            || width > self.limits.max_dimension
            || height > self.limits.max_dimension
        {
            return Err(TextureStoreError::Invalid);
        }
        (width as usize)
            .checked_mul(height as usize)
            .and_then(|p| p.checked_mul(4))
            .filter(|&bytes| bytes <= self.limits.max_bytes)
            .ok_or(TextureStoreError::Budget)
    }

    pub fn reserve_new_bytes(
        &self,
        bytes: usize,
        temporary_bytes: usize,
    ) -> Result<(), TextureStoreError> {
        if bytes == 0 || temporary_bytes < bytes {
            return Err(TextureStoreError::Invalid);
        }
        if self.entries.len() >= self.limits.max_count
            || self
                .bytes
                .checked_add(temporary_bytes)
                .is_none_or(|v| v > self.limits.max_bytes)
        {
            return Err(TextureStoreError::Budget);
        }
        Ok(())
    }

    /// Validate a source revision and admission *before* a borrowed caller
    /// makes its own immutable copy. Updating requires the exact old
    /// descriptor, not just its reusable numeric ID.
    pub fn check_put(
        &self,
        previous: Option<TextureRevision>,
        width: u32,
        height: u32,
        byte_len: usize,
    ) -> Result<(), TextureStoreError> {
        let bytes = self.image_bytes(width, height)?;
        if bytes != byte_len {
            return Err(TextureStoreError::Invalid);
        }
        let old = match previous {
            Some(info) => {
                let entry = self.require(info)?;
                entry.rgba().len()
            }
            None => {
                if self.entries.len() >= self.limits.max_count {
                    return Err(TextureStoreError::Budget);
                }
                0
            }
        };
        if self
            .bytes
            .checked_sub(old)
            .and_then(|v| v.checked_add(bytes))
            .is_none_or(|v| v > self.limits.max_bytes)
        {
            return Err(TextureStoreError::Budget);
        }
        Ok(())
    }

    pub fn put(
        &mut self,
        previous: Option<TextureRevision>,
        width: u32,
        height: u32,
        owner: PixelLease,
        known_opaque: bool,
    ) -> Result<TextureRevision, TextureStoreError> {
        self.check_put(previous, width, height, owner.rgba().len())?;
        let (id, revision, prior) = if let Some(info) = previous {
            (
                info.id,
                info.revision
                    .checked_add(1)
                    .ok_or(TextureStoreError::Exhausted)?,
                self.entries[&info.id].rgba().len(),
            )
        } else {
            self.next_id = self
                .next_id
                .checked_add(1)
                .ok_or(TextureStoreError::Exhausted)?;
            (self.next_id, 1, 0)
        };
        let opaque = known_opaque
            || owner
                .rgba()
                .as_chunks::<4>()
                .0
                .iter()
                .all(|pixel| pixel[3] == 255);
        let frame = FrameTexture::new(width, height, owner, Some(&mut self.memo));
        self.bytes = self.bytes - prior + frame.rgba().len();
        let info = TextureRevision {
            stream: self.stream,
            id,
            revision,
            width,
            height,
            opaque,
        };
        self.entries
            .insert(id, RevisionTextureLease { info, frame });
        Ok(info)
    }

    fn require(&self, info: TextureRevision) -> Result<&RevisionTextureLease, TextureStoreError> {
        if info.stream != self.stream {
            return Err(TextureStoreError::ForeignOwner);
        }
        self.entries
            .get(&info.id)
            .filter(|entry| entry.info == info)
            .ok_or(TextureStoreError::Stale)
    }

    pub fn remove(&mut self, info: TextureRevision) -> Result<(), TextureStoreError> {
        self.require(info)?;
        let old = self
            .entries
            .remove(&info.id)
            .expect("checked texture revision");
        self.bytes -= old.rgba().len();
        Ok(())
    }

    /// A complete immutable per-frame view. Check every stream/revision,
    /// duplicate and aggregate limit before returning any frame leases.
    pub fn snapshot(
        &self,
        used: &[TextureRevision],
    ) -> Result<Vec<RevisionTextureLease>, TextureStoreError> {
        if used.len() > self.limits.max_count {
            return Err(TextureStoreError::Budget);
        }
        let mut seen = BTreeSet::new();
        let mut bytes = 0usize;
        for &info in used {
            let entry = self.require(info)?;
            if !seen.insert(info.id) {
                return Err(TextureStoreError::Duplicate);
            }
            bytes = bytes
                .checked_add(entry.rgba().len())
                .filter(|&n| n <= self.limits.max_bytes)
                .ok_or(TextureStoreError::Budget)?;
        }
        Ok(used
            .iter()
            .map(|info| self.entries[&info.id].clone())
            .collect())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn abi_packet_retains_exact_commands_and_pixel_allocation() {
        let commands = Arc::new(br#"{"frame":1}"#.to_vec());
        let pixels = Arc::new(vec![17u8; 16]);
        let lease = RenderIrLease::new(
            2,
            1,
            9,
            commands.clone(),
            vec![RenderTextureSource::new(
                7,
                2,
                2,
                PixelLease::from_arc::<_, VecRgba>(pixels.clone()),
            )],
        )
        .unwrap();
        assert_eq!(lease.view.command_bytes, commands.as_ptr());
        assert_eq!(lease.texture(7).unwrap().pixels, pixels.as_ptr());
        assert_eq!(lease.texture(7).unwrap().generation, 9);
        assert!(lease.texture(8).is_none());
        let copied = lease.view;
        assert!(lease.matches_view(&copied));
        assert!(!lease.matches_view(&crate::abi::UrgalRenderIrViewV1 {
            generation: 10,
            ..copied
        }));
        drop(commands);
        drop(pixels);
        // SAFETY: this exact packet still owns both allocations.
        assert_eq!(
            unsafe {
                std::slice::from_raw_parts(lease.view.command_bytes, lease.view.command_byte_len)
            },
            br#"{"frame":1}"#
        );
        let texture = lease.texture(7).unwrap();
        assert_eq!(
            unsafe { std::slice::from_raw_parts(texture.pixels, texture.byte_len) },
            &[17; 16]
        );
    }

    #[test]
    fn abi_packet_rejects_duplicate_malformed_and_zero_identity() {
        let commands = Arc::new(br#"{"frame":1}"#.to_vec());
        let source = |id, n| RenderTextureSource::new(id, 2, 2, PixelLease::from_vec(vec![0; n]));
        for (sources, expected) in [
            (
                vec![source(1, 16), source(1, 16)],
                TextureStoreError::Duplicate,
            ),
            (vec![source(1, 15)], TextureStoreError::Invalid),
            (vec![source(0, 16)], TextureStoreError::Invalid),
        ] {
            assert!(
                matches!(RenderIrLease::new(1, 1, 1, commands.clone(), sources), Err(e) if e == expected)
            );
        }
        assert!(matches!(
            RenderIrLease::new(1, 1, 0, commands, vec![]),
            Err(TextureStoreError::Invalid)
        ));
    }

    #[test]
    fn source_projection_shares_original_arc_and_does_not_alias_other_view() {
        struct ArchivePixels {
            first: Vec<u8>,
            second: Vec<u8>,
        }
        struct First;
        struct Second;
        impl PixelProjection<ArchivePixels> for First {
            fn rgba(p: &ArchivePixels) -> &[u8] {
                &p.first
            }
        }
        impl PixelProjection<ArchivePixels> for Second {
            fn rgba(p: &ArchivePixels) -> &[u8] {
                &p.second
            }
        }
        let owner = Arc::new(ArchivePixels {
            first: vec![1; 1024],
            second: vec![2; 1024],
        });
        let weak = Arc::downgrade(&owner);
        let a = PixelLease::from_arc::<_, First>(owner.clone());
        let b = PixelLease::from_arc::<_, Second>(owner.clone());
        assert_eq!(a.rgba().as_ptr(), owner.first.as_ptr());
        assert!(!a.same_allocation(&b));
        let mut memo = ImageHashMemo::default();
        assert_ne!(memo.hash_owner(&a, 16, 16), memo.hash_owner(&b, 16, 16));
        assert_eq!(memo.len(), 2);
        drop((a, b, owner));
        assert!(weak.upgrade().is_none()); // weak hash memo never retains pixels.
    }

    #[test]
    fn revisions_are_exact_complete_and_outlive_store() {
        let mut store = RevisionTextureStore::new(TextureLimits {
            max_count: 2,
            max_bytes: 32,
            max_dimension: 2,
        })
        .unwrap();
        let first = vec![1; 16];
        let first_ptr = first.as_ptr();
        let a = store
            .put(None, 2, 2, PixelLease::from_vec(first), false)
            .unwrap();
        let old = store.snapshot(&[a]).unwrap();
        assert_eq!(old[0].rgba().as_ptr(), first_ptr);
        let b = store
            .put(Some(a), 2, 2, PixelLease::from_vec(vec![255; 16]), false)
            .unwrap();
        assert_eq!((a.id, b.revision), (b.id, a.revision + 1));
        assert!(!a.opaque && b.opaque);
        assert_eq!(store.snapshot(&[a]).unwrap_err(), TextureStoreError::Stale);
        assert_eq!(store.remove(a), Err(TextureStoreError::Stale));
        assert_eq!(
            store.snapshot(&[b, b]).unwrap_err(),
            TextureStoreError::Duplicate
        );
        let other = RevisionTextureStore::new(HOST_TEXTURE_LIMITS).unwrap();
        assert_eq!(
            other.snapshot(&[b]).unwrap_err(),
            TextureStoreError::ForeignOwner
        );
        assert_eq!(
            store.check_put(None, 3, 1, 12),
            Err(TextureStoreError::Invalid)
        );
        assert_eq!(
            store.check_put(None, 2, 2, 15),
            Err(TextureStoreError::Invalid)
        );
        assert_eq!(
            store.reserve_new_bytes(16, 17),
            Err(TextureStoreError::Budget)
        );
        let c = store
            .put(None, 2, 2, PixelLease::from_vec(vec![3; 16]), true)
            .unwrap();
        assert!(c.opaque && c.id != b.id);
        assert_eq!(
            store.reserve_new_bytes(4, 4),
            Err(TextureStoreError::Budget)
        );
        let new = store.snapshot(&[b, c]).unwrap();
        store.remove(c).unwrap();
        let d = store
            .put(None, 1, 1, PixelLease::from_vec(vec![4; 4]), false)
            .unwrap();
        assert!(d.id > c.id);
        drop(store);
        std::thread::spawn(move || {
            assert_eq!(old[0].rgba(), &[1; 16]);
            assert_eq!(new[0].rgba(), &[255; 16]);
            assert_eq!(new[1].rgba(), &[3; 16]);
        })
        .join()
        .unwrap();
    }
}
