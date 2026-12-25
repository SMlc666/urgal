// Generated diagnostic only. Never loaded by the production renderer.
@group(0) @binding(0) var source: texture_2d<f32>;
@group(0) @binding(1) var linear_clamp: sampler;
@group(0) @binding(2) var<storage, read> cases: array<vec4<f32>>;
@group(0) @binding(3) var<storage, read_write> results: array<vec4<f32>>;

fn exact_linear_alpha(uv: vec2<f32>) -> f32 {
    let size = vec2<i32>(textureDimensions(source, 0));
    let last = size - vec2<i32>(1);
    let cell = clamp(uv, vec2<f32>(0), vec2<f32>(1)) * vec2<f32>(size) - vec2<f32>(0.5);
    let lo = vec2<i32>(floor(cell));
    let fraction = fract(cell);
    let a = clamp(lo, vec2<i32>(0), last);
    let b = clamp(lo + vec2<i32>(1), vec2<i32>(0), last);
    let c00 = textureLoad(source, a, 0).a;
    let c10 = textureLoad(source, vec2<i32>(b.x, a.y), 0).a;
    let c01 = textureLoad(source, vec2<i32>(a.x, b.y), 0).a;
    let c11 = textureLoad(source, b, 0).a;
    return mix(mix(c00, c10, fraction.x), mix(c01, c11, fraction.x), fraction.y);
}

@compute @workgroup_size(1)
fn main(@builtin(global_invocation_id) id: vec3<u32>) {
    let entry = cases[id.x];
    let uv = (entry.xy + vec2<f32>(0.5)) / vec2<f32>(2.0);
    // Single-mip RGBA8Unorm texture, same sampler descriptor as E-mote.
    // SampleLevel at LOD 0 isolates filtering from geometry, rasterization,
    // derivatives, stencil state, blend, color-target quantization, and wipe.
    let sampled = textureSampleLevel(source, linear_clamp, uv, 0.0).a;
    let manual = exact_linear_alpha(uv);
    results[id.x] = vec4<f32>(sampled, manual, sampled * entry.z, manual * entry.z);
}
