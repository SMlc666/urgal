#![forbid(unsafe_code)]

//! Entis CSX source admission, native VM semantics and explicit host capabilities.
//! No engine renderer is implemented here; the independent generated wgpu
//! blank/opacity witness lives in `native/runtime2/tests/entis_blank_gpu.rs`.

pub mod image;

pub mod container;

pub mod storage;

pub mod pure_vm;

pub mod host_scene;
