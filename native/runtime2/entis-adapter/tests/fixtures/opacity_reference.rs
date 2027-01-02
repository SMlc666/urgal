//! Test-only legacy source-over byte reference. Never a production renderer.
//! Actual Godot4.8 generated probe qualified separate f32 operations, not
//! rational rounding, reciprocal multiplication or fused multiply-add.
pub fn source_over(dst: [u8; 4], src: [u8; 4], opacity_bits: u32) -> [u8; 4] {
    let a = f32::from_bits(opacity_bits);
    if a == 1.0 {
        return src;
    } // source opaque fill fast path
    if a == 0.0 {
        return dst;
    } // source skips zero-alpha pixel
    let da = f32::from(dst[3]) / 255.0;
    let rem = 1.0 - a;
    let next_alpha = da * rem + a;
    let quantize = |v: f32| (v * 255.0).round().clamp(0.0, 255.0) as u8;
    let mut result = [0; 4];
    for i in 0..3 {
        let d = f32::from(dst[i]) / 255.0;
        let s = (f64::from(src[i]) / 255.0) as f32;
        result[i] = quantize((d * da * rem + s * a) / next_alpha);
    }
    result[3] = quantize(next_alpha);
    result
}
