//! Qualified retained window/sprite lifecycle from legacy CsxHost.
//! Qualified blank geometry, solid back-fill and quantized bitmap cells.
//! No decoded external bitmap, command queue, input, form, or GPU renderer here.
use std::{
    cell::RefCell,
    fmt,
    rc::{Rc, Weak},
};

const MAX_OBJECTS: usize = 65_536;
const MAX_GRAPH_DEPTH: usize = 256;
// Source Image.MAX_WIDTH/MAX_HEIGHT in the tracked 4.8 oracle. Allocate
// no CPU image here: admitted blank owners are transparent by definition.
const SOURCE_IMAGE_EDGE: i64 = 16_777_216;
const MAX_SURFACE_EDGE: u32 = 16_384;
const MAX_SURFACE_PIXELS: u64 = 8_388_608;
const MAX_LAYER_PIXELS: u64 = 16_777_216;
const MAX_PAINT_NODES: usize = 1024;
const MAX_PAINT_DEPTH: usize = 64;
// Disjoint constant-color authored bitmap cells; no CPU pixel storage.
const MAX_BITMAP_CELLS: usize = 32;
const MAX_PROJECTED_CELLS: usize = 32768;

#[derive(Clone, Copy)]
struct BitmapCell {
    bounds: [u32; 4], // left, top, exclusive right, exclusive bottom
    rgb: u32,
    alpha: u8,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SceneError {
    Limit,
    ForeignOwner,
    Geometry,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct WindowRedrawRequest {
    pub window: u64,
    pub revision: i64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SpriteSnapshot {
    pub id: u64,
    pub z: i64,
    pub visible: bool,
    pub transparency: i64,
    pub parent: Option<u64>,
    pub window: Option<u64>,
    pub attachment_generation: i64,
    pub children: Vec<u64>,
    pub position: [i32; 2],
    pub size: [u32; 2],
    pub blank_bitmap: bool,
    pub back_color: u32,
    pub back_overridden: bool,
    pub fill_back_color: bool,
}
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WindowSnapshot {
    pub id: u64,
    pub revision: i64,
    pub roots: Vec<u64>,
    pub extent: [i32; 2],
}

type SpriteWeak = Weak<RefCell<SpriteState>>;
type WindowWeak = Weak<RefCell<WindowState>>;

struct SpriteState {
    id: u64,
    token: Rc<()>,
    z: i64,
    visible: bool,
    transparency: i64,
    parent: SpriteWeak,
    window: WindowWeak,
    attachment_generation: i64,
    children: Vec<Sprite>,
    position: [i32; 2],
    size: [u32; 2],
    blank_bitmap: bool,
    bitmap_cells: Vec<BitmapCell>,
    back_color: u32,
    back_overridden: bool,
    fill_back_color: bool,
}
struct WindowState {
    id: u64,
    token: Rc<()>,
    revision: i64,
    roots: Vec<SpriteWeak>,
    extent: [i32; 2],
}
#[derive(Clone)]
pub struct Sprite(Rc<RefCell<SpriteState>>);
#[derive(Clone)]
pub struct Window(Rc<RefCell<WindowState>>);
impl Sprite {
    pub fn id(&self) -> u64 {
        self.0.borrow().id
    }
    pub fn snapshot(&self) -> SpriteSnapshot {
        let s = self.0.borrow();
        SpriteSnapshot {
            id: s.id,
            z: s.z,
            visible: s.visible,
            transparency: s.transparency,
            parent: s.parent.upgrade().map(|p| p.borrow().id),
            window: s.window.upgrade().map(|w| w.borrow().id),
            attachment_generation: s.attachment_generation,
            children: s.children.iter().map(Sprite::id).collect(),
            position: s.position,
            size: s.size,
            blank_bitmap: s.blank_bitmap,
            back_color: s.back_color,
            back_overridden: s.back_overridden,
            fill_back_color: s.fill_back_color,
        }
    }
    fn parent(&self) -> Option<Sprite> {
        self.0.borrow().parent.upgrade().map(Sprite)
    }
    fn window(&self) -> Option<Window> {
        self.0.borrow().window.upgrade().map(Window)
    }
    fn set_window(&self, owner: Option<&Window>) {
        let mut s = self.0.borrow_mut();
        let current = s.window.upgrade();
        if match (&current, owner) {
            (None, None) => true,
            (Some(w), Some(o)) => Rc::ptr_eq(w, &o.0),
            _ => false,
        } {
            return;
        }
        s.window = owner.map_or_else(Weak::new, |w| Rc::downgrade(&w.0));
        s.attachment_generation = s.attachment_generation.wrapping_add(1);
    }
    pub(crate) fn move_position(&self, x: i64, y: i64) -> Result<(), SceneError> {
        let xy = [
            i32::try_from(x).map_err(|_| SceneError::Geometry)?,
            i32::try_from(y).map_err(|_| SceneError::Geometry)?,
        ];
        self.0.borrow_mut().position = xy;
        Ok(())
    }
    pub(crate) fn create_blank(&self, w: i64, h: i64) -> Result<i64, SceneError> {
        let w = w.max(1);
        let h = h.max(1);
        if w > SOURCE_IMAGE_EDGE || h > SOURCE_IMAGE_EDGE {
            return Ok(1);
        }
        // Source would allocate a real image. Admit only a bounded blank
        // domain; refusal does not overwrite the previous owner.
        if w as u64 * h as u64 > MAX_SURFACE_PIXELS
            || w > i64::from(MAX_SURFACE_EDGE)
            || h > i64::from(MAX_SURFACE_EDGE)
        {
            return Err(SceneError::Geometry);
        }
        let mut state = self.0.borrow_mut();
        state.size = [w as u32, h as u32];
        state.blank_bitmap = true;
        state.bitmap_cells.clear();
        Ok(0)
    }
    pub(crate) fn has_bitmap(&self) -> bool {
        self.0.borrow().blank_bitmap
    }
    /// Source FillRect replaces (not blends) the addressed image cells.
    /// Stored alpha is source RGBA8 rounding, distinct from sprite opacity.
    pub(crate) fn fill_bitmap(
        &self,
        rect: Option<[i64; 4]>,
        rgb: i64,
        transparency: i64,
    ) -> Result<(), SceneError> {
        let mut state = self.0.borrow_mut();
        if !state.blank_bitmap {
            return Ok(());
        }
        if transparency > 256 {
            return Err(SceneError::Geometry);
        }
        let extent = state.size.map(i64::from);
        let [l, t, r, b] = rect.unwrap_or([0, 0, extent[0], extent[1]]);
        // The source constructs a positive Rect2i only; nonpositive
        // dimensions leave the full-image default. Bound the exact i32
        // constructor domain before clipping.
        if [l, t, r, b].iter().any(|&v| i32::try_from(v).is_err())
            || i32::try_from(r - l).is_err()
            || i32::try_from(b - t).is_err()
        {
            return Err(SceneError::Geometry);
        }
        let [l, t, r, b] = if r <= l || b <= t {
            [0, 0, extent[0], extent[1]]
        } else {
            [
                l.clamp(0, extent[0]),
                t.clamp(0, extent[1]),
                r.clamp(0, extent[0]),
                b.clamp(0, extent[1]),
            ]
        };
        if r <= l || b <= t {
            return Ok(());
        }
        let cut = [l as u32, t as u32, r as u32, b as u32];
        let mut next = Vec::new();
        for old in &state.bitmap_cells {
            let [a, b, c, d] = old.bounds;
            let [x, y, z, w] = [a.max(cut[0]), b.max(cut[1]), c.min(cut[2]), d.min(cut[3])];
            if x >= z || y >= w {
                next.push(*old);
            } else {
                // Partition the surviving old area into disjoint cells.
                for bounds in [[a, b, c, y], [a, w, c, d], [a, y, x, w], [z, y, c, w]] {
                    if bounds[0] < bounds[2] && bounds[1] < bounds[3] {
                        next.push(BitmapCell {
                            bounds,
                            rgb: old.rgb,
                            alpha: old.alpha,
                        });
                    }
                }
            }
            if next.len() > MAX_BITMAP_CELLS {
                return Err(SceneError::Limit);
            }
        }
        if transparency < 256 {
            // Color.a is exact (256-trans)/256 for 1..255. Image.fill_rect
            // stores rounded RGBA8, not the original authored dyadic alpha.
            let alpha = ((256 - transparency.max(0)) * 255 + 128) / 256;
            next.push(BitmapCell {
                bounds: cut,
                rgb: (rgb & 0xffffff) as u32,
                alpha: alpha as u8,
            });
        }
        if next.len() > MAX_BITMAP_CELLS {
            return Err(SceneError::Limit);
        }
        // Source clears the hidden RGB too, but the qualified readback
        // ignores a zero-alpha source pixel. No raw bitmap read API here.
        state.bitmap_cells = next;
        Ok(())
    }
    pub(crate) fn set_back_color(&self, rgb: i64, enabled: bool) {
        let mut s = self.0.borrow_mut();
        s.back_color = (rgb & 0xffffff) as u32;
        s.back_overridden = true;
        s.fill_back_color = enabled;
    }
    pub(crate) fn visible(&self) -> bool {
        self.0.borrow().visible
    }
    pub(crate) fn set_visible(&self, value: i64) {
        self.0.borrow_mut().visible = value != 0;
    }
    pub(crate) fn transparency(&self) -> i64 {
        self.0.borrow().transparency
    }
    pub(crate) fn set_transparency(&self, value: i64) {
        self.0.borrow_mut().transparency = value.clamp(0, 256);
    }
    pub(crate) fn add(&self, z: i64, child: &Sprite) -> Result<(), SceneError> {
        // Source refuses self attachment and ancestors, without mutation.
        let mut ancestor = Some(self.clone());
        let mut depth = 0usize;
        while let Some(a) = ancestor {
            if a == *child {
                return Ok(());
            }
            depth += 1;
            if depth > MAX_GRAPH_DEPTH {
                return Err(SceneError::Limit);
            }
            ancestor = a.parent();
        }
        // Bound the entire resulting tree depth before retaining a new child.
        let mut pending = vec![(child.clone(), depth)];
        let mut visited = 0usize;
        while let Some((s, d)) = pending.pop() {
            if d >= MAX_GRAPH_DEPTH || visited >= MAX_OBJECTS {
                return Err(SceneError::Limit);
            }
            visited += 1;
            pending.extend(s.0.borrow().children.iter().cloned().map(|c| (c, d + 1)));
        }
        if let Some(parent) = child.parent()
            && parent != *self
        {
            parent.detach(child);
        }
        if let Some(window) = child.window() {
            window.detach(child);
        }
        child.0.borrow_mut().z = z;
        let mut state = self.0.borrow_mut();
        if !state.children.contains(child) {
            state.children.push(child.clone());
        }
        child.0.borrow_mut().parent = Rc::downgrade(&self.0);
        Ok(())
    }
    pub(crate) fn detach(&self, child: &Sprite) {
        self.0.borrow_mut().children.retain(|c| c != child);
        if child.parent().as_ref() == Some(self) {
            child.0.borrow_mut().parent = Weak::new();
        }
    }
    pub(crate) fn detach_all(&self) {
        let children = std::mem::take(&mut self.0.borrow_mut().children);
        for child in children {
            if child.parent().as_ref() == Some(self) {
                child.0.borrow_mut().parent = Weak::new();
            }
        }
    }
}
impl Window {
    pub fn id(&self) -> u64 {
        self.0.borrow().id
    }
    pub fn snapshot(&self) -> WindowSnapshot {
        let s = self.0.borrow();
        WindowSnapshot {
            id: s.id,
            revision: s.revision,
            roots: s
                .roots
                .iter()
                .filter_map(|w| w.upgrade().map(|r| r.borrow().id))
                .collect(),
            extent: s.extent,
        }
    }
    pub(crate) fn set_extent(&self, w: i64, h: i64, change: bool) -> Result<i64, SceneError> {
        if change && (w <= 0 || h <= 0) {
            return Ok(1);
        }
        let size = [
            i32::try_from(w).map_err(|_| SceneError::Geometry)?,
            i32::try_from(h).map_err(|_| SceneError::Geometry)?,
        ];
        self.0.borrow_mut().extent = size;
        Ok(0)
    }
    pub(crate) fn add(&self, z: i64, sprite: &Sprite) {
        if let Some(parent) = sprite.parent() {
            parent.detach(sprite);
        }
        if let Some(window) = sprite.window()
            && window != *self
        {
            window.detach(sprite);
        }
        sprite.0.borrow_mut().z = z;
        let mut s = self.0.borrow_mut();
        s.roots.retain(|w| w.strong_count() != 0);
        if !s.roots.iter().any(|w| w.ptr_eq(&Rc::downgrade(&sprite.0))) {
            s.roots.push(Rc::downgrade(&sprite.0));
        }
        drop(s);
        sprite.set_window(Some(self));
    }
    pub(crate) fn detach(&self, sprite: &Sprite) {
        self.0
            .borrow_mut()
            .roots
            .retain(|w| !w.ptr_eq(&Rc::downgrade(&sprite.0)));
        if sprite.window().as_ref() == Some(self) {
            sprite.set_window(None);
        }
    }
    pub(crate) fn detach_all(&self) {
        let roots = std::mem::take(&mut self.0.borrow_mut().roots);
        for root in roots.into_iter().filter_map(|w| w.upgrade().map(Sprite)) {
            if root.window().as_ref() == Some(self) {
                root.set_window(None);
            }
        }
    }
}
impl PartialEq for Sprite {
    fn eq(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.0, &other.0)
    }
}
impl PartialEq for Window {
    fn eq(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.0, &other.0)
    }
}
impl fmt::Debug for Sprite {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_tuple("HostSprite").field(&self.id()).finish()
    }
}
impl fmt::Debug for Window {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_tuple("HostWindow").field(&self.id()).finish()
    }
}

#[derive(Debug, Clone, PartialEq)]
pub enum HostObject {
    Sprite(Sprite),
    Window(Window),
}
impl HostObject {
    pub fn id(&self) -> u64 {
        match self {
            Self::Sprite(s) => s.id(),
            Self::Window(w) => w.id(),
        }
    }
    pub fn class(&self) -> &'static str {
        match self {
            Self::Sprite(_) => "Sprite",
            Self::Window(_) => "Window",
        }
    }
}

/// A live scene owns weak registries only, never an extra script ownership
/// reference. Children are retained by sprites, but CSX window roots are weak.
pub struct HostScene {
    token: Rc<()>,
    next_sprite: u64,
    next_window: u64,
    sprites: Vec<SpriteWeak>,
    windows: Vec<WindowWeak>,
    on_redraw: Box<dyn FnMut(WindowRedrawRequest)>,
}
impl HostScene {
    pub fn new(on_redraw: impl FnMut(WindowRedrawRequest) + 'static) -> Self {
        Self {
            token: Rc::new(()),
            next_sprite: 1,
            next_window: 1,
            sprites: vec![],
            windows: vec![],
            on_redraw: Box::new(on_redraw),
        }
    }
    pub(crate) fn create(&mut self, class: &str) -> Result<Option<HostObject>, SceneError> {
        match class {
            "Sprite" | "SuperSprite" | "MessageSprite" | "MovieSprite" => {
                if self.sprites.len() >= MAX_OBJECTS {
                    self.sprites.retain(|w| w.strong_count() != 0);
                }
                if self.sprites.len() >= MAX_OBJECTS {
                    return Err(SceneError::Limit);
                }
                let id = self.next_sprite;
                self.next_sprite = id.checked_add(1).ok_or(SceneError::Limit)?;
                let sprite = Sprite(Rc::new(RefCell::new(SpriteState {
                    id,
                    token: self.token.clone(),
                    z: 0,
                    visible: false,
                    transparency: 0,
                    parent: Weak::new(),
                    window: Weak::new(),
                    attachment_generation: 0,
                    children: vec![],
                    position: [0, 0],
                    size: [0, 0],
                    blank_bitmap: false,
                    bitmap_cells: Vec::new(),
                    back_color: 0,
                    back_overridden: false,
                    fill_back_color: true,
                })));
                self.sprites.push(Rc::downgrade(&sprite.0));
                Ok(Some(HostObject::Sprite(sprite)))
            }
            "Window" => {
                if self.windows.len() >= MAX_OBJECTS {
                    self.windows.retain(|w| w.strong_count() != 0);
                }
                if self.windows.len() >= MAX_OBJECTS {
                    return Err(SceneError::Limit);
                }
                let id = self.next_window;
                self.next_window = id.checked_add(1).ok_or(SceneError::Limit)?;
                let window = Window(Rc::new(RefCell::new(WindowState {
                    id,
                    token: self.token.clone(),
                    revision: 0,
                    roots: vec![],
                    extent: [800, 600],
                })));
                self.windows.push(Rc::downgrade(&window.0));
                Ok(Some(HostObject::Window(window)))
            }
            _ => Ok(None),
        }
    }
    pub(crate) fn owns(&self, object: &HostObject) -> bool {
        match object {
            HostObject::Sprite(s) => Rc::ptr_eq(&self.token, &s.0.borrow().token),
            HostObject::Window(w) => Rc::ptr_eq(&self.token, &w.0.borrow().token),
        }
    }
    pub(crate) fn redraw(&mut self, window: &Window) {
        let mut state = window.0.borrow_mut();
        state.revision = state.revision.wrapping_add(1);
        let req = WindowRedrawRequest {
            window: state.id,
            revision: state.revision,
        };
        drop(state);
        (self.on_redraw)(req);
    }
    pub fn sprites(&self) -> Vec<SpriteSnapshot> {
        self.sprites
            .iter()
            .filter_map(|w| w.upgrade().map(|r| Sprite(r).snapshot()))
            .collect()
    }
    pub fn windows(&self) -> Vec<WindowSnapshot> {
        self.windows
            .iter()
            .filter_map(|w| w.upgrade().map(|r| Window(r).snapshot()))
            .collect()
    }
}

/// The qualified source-specific blank sprite projection. It describes only
/// authored solid back fills and current quantized bitmap cells in paint order;
/// fully transparent bitmap cells add no pixels. This is not a common renderer IR or a presentation acknowledgment.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SolidRect {
    pub x: u32,
    pub y: u32,
    pub width: u32,
    pub height: u32,
    pub rgba: [u8; 4],
    /// Exact effective source Color.a f32 bits after inherited f64 opacity.
    /// The stored source bitmap alpha is in rgba[3]; authored opacity
    /// multiplies it to form the effective source alpha.
    pub opacity_bits: u32,
}
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BlankWindowProjection {
    pub request: WindowRedrawRequest,
    pub extent: [u32; 2],
    pub regions: Vec<SolidRect>,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ProjectionError {
    MissingWindow,
    StaleRevision,
    Empty,
    SurfaceLimit,
    LayerLimit,
    NodeLimit,
    DepthLimit,
    Transparency,
    Geometry,
}
struct PaintBudget {
    nodes: usize,
    pixels: u64,
}
impl HostScene {
    /// Consume only the current live authored redraw revision. Retained
    /// geometry is sampled at owner projection time, as in the source.
    pub fn project_blank_window(
        &self,
        request: WindowRedrawRequest,
    ) -> Result<BlankWindowProjection, ProjectionError> {
        let window = self
            .windows
            .iter()
            .filter_map(|w| w.upgrade())
            .find(|w| w.borrow().id == request.window)
            .ok_or(ProjectionError::MissingWindow)?;
        let w = window.borrow();
        if request.revision <= 0 || request.revision != w.revision {
            return Err(ProjectionError::StaleRevision);
        }
        if w.extent.iter().any(|n| *n <= 0) {
            return Err(ProjectionError::Empty);
        }
        let extent = [w.extent[0] as u32, w.extent[1] as u32];
        if extent.iter().any(|n| *n > MAX_SURFACE_EDGE)
            || u64::from(extent[0]) * u64::from(extent[1]) > MAX_SURFACE_PIXELS
        {
            return Err(ProjectionError::SurfaceLimit);
        }
        let roots = w
            .roots
            .iter()
            .filter_map(|r| r.upgrade().map(Sprite))
            .collect::<Vec<_>>();
        let mut budget = PaintBudget {
            nodes: MAX_PAINT_NODES - 1,
            pixels: MAX_LAYER_PIXELS,
        };
        let mut regions = Vec::new();
        paint_children(&roots, [0, 0], 1.0, extent, 1, &mut budget, &mut regions)?;
        Ok(BlankWindowProjection {
            request,
            extent,
            regions,
        })
    }
}
fn paint_children(
    sprites: &[Sprite],
    parent: [i64; 2],
    parent_opacity: f64,
    surface: [u32; 2],
    depth: usize,
    budget: &mut PaintBudget,
    regions: &mut Vec<SolidRect>,
) -> Result<(), ProjectionError> {
    if sprites.len() > budget.nodes {
        return Err(ProjectionError::NodeLimit);
    }
    // Source sorts by descending z, then descending insertion index. It
    // draws the parent fill first and does NOT clip descendants to parent.
    let mut indices = (0..sprites.len()).collect::<Vec<_>>();
    indices.sort_by_key(|i| std::cmp::Reverse((sprites[*i].0.borrow().z, *i)));
    for i in indices {
        let s = sprites[i].0.borrow();
        if !s.visible || s.transparency >= 256 {
            continue;
        }
        // Source GDScript opacity is double; Color.a receives f32.
        let opacity = parent_opacity * (256 - s.transparency) as f64 / 256.0;
        if depth >= MAX_PAINT_DEPTH {
            return Err(ProjectionError::DepthLimit);
        }
        budget.nodes = budget
            .nodes
            .checked_sub(1)
            .ok_or(ProjectionError::NodeLimit)?;
        let mut translated = [0i64; 2];
        for axis in 0..2 {
            translated[axis] = parent[axis]
                .checked_add(i64::from(s.position[axis]))
                .ok_or(ProjectionError::Geometry)?;
            // Source Transform2D placement uses float32. The bounded
            // integer domain is exact for every partial translation.
            if i64::from(s.position[axis]).abs() > 1_048_576 || translated[axis].abs() > 1_048_576 {
                return Err(ProjectionError::Geometry);
            }
        }
        let visible = clip_rect(translated, s.size, surface);
        if let Some([x, y, width, height]) = visible {
            let area = u64::from(width) * u64::from(height);
            if s.back_overridden && s.fill_back_color {
                // The measured source arithmetic covers all ordinary
                // one-level and two-level dyadic alpha products. Deeper
                // products qualify only if exactly on the same 1/65536
                // grid; no subnormal or approximate alpha is synthesized.
                let grid = opacity * 65_536.0;
                if grid < 1.0 || grid.fract() != 0.0 {
                    return Err(ProjectionError::Transparency);
                }
                budget.pixels = budget
                    .pixels
                    .checked_sub(area)
                    .ok_or(ProjectionError::LayerLimit)?;
                if regions.len() >= MAX_PROJECTED_CELLS {
                    return Err(ProjectionError::NodeLimit);
                }
                regions.push(SolidRect {
                    x,
                    y,
                    width,
                    height,
                    rgba: [
                        (s.back_color >> 16) as u8,
                        (s.back_color >> 8) as u8,
                        s.back_color as u8,
                        255,
                    ],
                    opacity_bits: (opacity as f32).to_bits(),
                });
            }
            // Even a zero-alpha bitmap consumes the source compositor's
            // bounded layer budget. It contributes no pixels.
            if s.blank_bitmap {
                budget.pixels = budget
                    .pixels
                    .checked_sub(area)
                    .ok_or(ProjectionError::LayerLimit)?;
                // Large translucent bitmap layers may take the source
                // native codec fast path, not the measured affine path.
                if opacity < 1.0 && area >= 16_384 && !s.bitmap_cells.is_empty() {
                    return Err(ProjectionError::Transparency);
                }
                // Every cell is disjoint: one source layer contributes
                // at most once per pixel, after the authored backdrop.
                for cell in &s.bitmap_cells {
                    let [l, t, r, b] = cell.bounds;
                    let position = [translated[0] + i64::from(l), translated[1] + i64::from(t)];
                    if let Some([x, y, width, height]) =
                        clip_rect(position, [r - l, b - t], surface)
                    {
                        let grid = opacity * 65_536.0;
                        if grid < 1.0 || grid.fract() != 0.0 {
                            return Err(ProjectionError::Transparency);
                        }
                        if regions.len() >= MAX_PROJECTED_CELLS {
                            return Err(ProjectionError::NodeLimit);
                        }
                        regions.push(SolidRect {
                            x,
                            y,
                            width,
                            height,
                            rgba: [
                                (cell.rgb >> 16) as u8,
                                (cell.rgb >> 8) as u8,
                                cell.rgb as u8,
                                cell.alpha,
                            ],
                            // Source Image.get_pixel yields f32 channel values;
                            // GDScript multiplies that alpha by inherited f64.
                            opacity_bits: ((f64::from(f32::from(cell.alpha) / 255.0) * opacity)
                                as f32)
                                .to_bits(),
                        });
                    }
                }
            }
        }
        paint_children(
            &s.children,
            translated,
            opacity,
            surface,
            depth + 1,
            budget,
            regions,
        )?;
    }
    Ok(())
}
fn clip_rect(position: [i64; 2], size: [u32; 2], surface: [u32; 2]) -> Option<[u32; 4]> {
    let mut start = [0u32; 2];
    let mut end = [0u32; 2];
    for axis in 0..2 {
        let a = position[axis].clamp(0, i64::from(surface[axis]));
        let b = position[axis]
            .checked_add(i64::from(size[axis]))?
            .clamp(0, i64::from(surface[axis]));
        if b <= a {
            return None;
        }
        start[axis] = a as u32;
        end[axis] = b as u32;
    }
    Some([start[0], start[1], end[0] - start[0], end[1] - start[1]])
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn native_bitmap_stored_alpha_and_effective_opacity() {
        let mut scene = HostScene::new(|_| {});
        let Some(HostObject::Sprite(sprite)) = scene.create("Sprite").unwrap() else {
            panic!()
        };
        let Some(HostObject::Window(window)) = scene.create("Window").unwrap() else {
            panic!()
        };
        window.set_extent(2, 2, false).unwrap();
        window.add(0, &sprite);
        sprite.create_blank(1, 1).unwrap();
        sprite.set_visible(1);
        sprite.set_transparency(127);
        scene.redraw(&window);
        let request = WindowRedrawRequest {
            window: window.id(),
            revision: 1,
        };
        for t in 0..=256 {
            sprite.fill_bitmap(None, 0x123456, t).unwrap();
            let plan = scene.project_blank_window(request).unwrap();
            if t == 256 {
                assert!(plan.regions.is_empty());
            } else {
                let a = (((256 - t) * 255 + 128) / 256) as u8;
                let region = &plan.regions[0];
                assert_eq!(plan.regions.len(), 1);
                assert_eq!(region.rgba, [0x12, 0x34, 0x56, a]);
                assert_eq!(
                    region.opacity_bits,
                    ((f64::from(f32::from(a) / 255.0) * 129.0 / 256.0) as f32).to_bits()
                );
            }
        }
    }
    #[test]
    fn native_bitmap_cells_overwrite_clear_limit_and_reset() {
        let mut scene = HostScene::new(|_| {});
        let Some(HostObject::Sprite(sprite)) = scene.create("Sprite").unwrap() else {
            panic!()
        };
        assert_eq!(sprite.fill_bitmap(None, 7, 128), Ok(())); // no bitmap, no effect
        sprite.create_blank(64, 64).unwrap();
        sprite.fill_bitmap(None, 0x123456, 0).unwrap();
        sprite.fill_bitmap(Some([2, 2, 4, 4]), 0x987654, 0).unwrap();
        assert_eq!(sprite.0.borrow().bitmap_cells.len(), 5);
        sprite.fill_bitmap(None, 0, 256).unwrap();
        assert!(sprite.0.borrow().bitmap_cells.is_empty());
        for x in 0..32 {
            sprite
                .fill_bitmap(Some([2 * x, 0, 2 * x + 1, 1]), 0x123456, 0)
                .unwrap();
        }
        assert_eq!(
            sprite.fill_bitmap(Some([0, 2, 1, 3]), 0, 0),
            Err(SceneError::Limit)
        );
        assert_eq!(sprite.fill_bitmap(None, 0, 257), Err(SceneError::Geometry));
        assert_eq!(sprite.0.borrow().bitmap_cells.len(), 32);
        assert_eq!(sprite.create_blank(16_777_217, 1), Ok(1));
        assert_eq!(sprite.0.borrow().bitmap_cells.len(), 32);
        assert_eq!(sprite.create_blank(1, 1), Ok(0));
        assert!(sprite.0.borrow().bitmap_cells.is_empty());
    }
}
