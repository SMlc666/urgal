set_project("urgal_native")
set_version("0.2.0")
set_languages("c++20")
add_rules("mode.debug", "mode.release")

local mpeg1_sources = {
    "codecs/mpeg1/mpeg1_kernels_hwy.cpp",
    "codecs/mpeg1/mpeg1_video.cpp",
    "codecs/mpeg1/mp2_audio.cpp",
    "codecs/mpeg1/mpeg1_decoder.cpp",
}

target("urgal_native")
    set_kind("shared")
    if is_plat("android") then
        set_targetdir("bin/android/arm64-v8a")
        set_runtimes("c++_static")
        add_shflags("-Wl,--exclude-libs,ALL", "-Wl,-z,max-page-size=16384", {force = true})
    elseif is_plat("windows") then
        set_targetdir("bin/windows")
    elseif is_plat("macosx") then
        set_targetdir("bin/macos")
    else
        set_targetdir("bin/linux")
    end
    add_includedirs("include", "codecs/kogado_hy", "codecs/entis_gls", "codecs/mpeg1")
    add_files(
        "codecs/kogado_hy/hy_codec.cpp",
        "codecs/entis_gls/entis_codec.cpp",
        "src/urgal_core_loader.cpp",
        "src/urgal_gdext.cpp"
    )
    add_files(mpeg1_sources)
    if not is_plat("windows") then
        add_cxxflags("-fPIC", "-fvisibility=hidden", "-fvisibility-inlines-hidden", "-O3", "-Wall", "-Wextra")
        if is_plat("android") then
            add_syslinks("dl")
        else
            add_syslinks("dl", "pthread")
        end
    end

target("test_hy_codec")
    set_kind("binary")
    set_targetdir("build")
    add_includedirs("include", "codecs/kogado_hy")
    add_files("codecs/kogado_hy/hy_codec.cpp", "tests/test_hy_codec.cpp")
    if not is_plat("windows") then
        add_cxxflags("-O3", "-Wall", "-Wextra")
    end

target("test_mpeg1_codec")
    set_kind("binary")
    set_targetdir("build")
    add_includedirs("include", "codecs/mpeg1")
    add_files(mpeg1_sources)
    add_files("tests/test_mpeg1_codec.cpp")
    if not is_plat("windows") then
        add_cxxflags("-O3", "-Wall", "-Wextra")
    end

target("test_vfs_api")
    set_kind("binary")
    set_targetdir("build")
    add_includedirs("include")
    add_files("tests/test_vfs_api.cpp")
    if not is_plat("windows") then
        add_cxxflags("-O3", "-Wall", "-Wextra")
    end

target("urgal_mock_core")
    set_kind("shared")
    set_targetdir("build")
    add_includedirs("include")
    add_files("tests/mock_urgal_core.cpp")
    if not is_plat("windows") then
        add_cxxflags("-fPIC", "-fvisibility=hidden", "-fvisibility-inlines-hidden", "-O3", "-Wall", "-Wextra", "-Wpedantic", "-Werror")
    end

target("test_core_loader")
    set_kind("binary")
    set_targetdir("build")
    add_deps("urgal_mock_core")
    add_includedirs("include")
    add_files("src/urgal_core_loader.cpp", "tests/test_core_loader.cpp")
    if not is_plat("windows") then
        add_cxxflags("-O3", "-Wall", "-Wextra", "-Wpedantic", "-Werror")
        if is_plat("android") then
            add_syslinks("dl")
        else
            add_syslinks("dl", "pthread")
        end
    end

-- Phony Cargo / cargo-ndk orchestrator for the optional Rust cdylib Siglus core
-- (loaded selectively on demand by UrgalCoreLoader; never statically linked).
-- Android 15+ requires 16KB ELF LOAD segment alignment (-Wl,-z,max-page-size=16384).
target("urgal_siglus")
    set_kind("phony")
    set_default(false)
    on_build(function (target)
        local scriptdir = os.scriptdir()
        local crate_dir = path.join(scriptdir, "cores", "siglus")
        local manifest = path.join(crate_dir, "Cargo.toml")
        if not os.isfile(manifest) then
            raise("urgal_siglus crate not found at %s (expected in PR #3)", manifest)
        end

        if is_plat("android") then
            -- Android ARM64 API 24 + 16KB ELF page-size alignment for Android 15+ compliance.
            local outdir = path.join(scriptdir, "bin", "android", "arm64-v8a")
            os.mkdir(outdir)
            local rustflags = (os.getenv("RUSTFLAGS") or "")
            if not rustflags:find("max%-page%-size=16384") then
                rustflags = (rustflags .. " -C link-arg=-Wl,-z,max-page-size=16384"):trim()
            end
            os.execv(
                "cargo",
                {
                    "ndk", "-t", "arm64-v8a", "-p", "24",
                    "-o", path.join(scriptdir, "bin", "android"),
                    "build", "--release",
                    "--manifest-path", manifest,
                },
                { envs = { RUSTFLAGS = rustflags } }
            )
        else
            local outdir = path.join(scriptdir, "bin", is_plat("windows") and "windows" or (is_plat("macosx") and "macos" or "linux"))
            local libname = is_plat("windows") and "urgal_siglus_core.dll" or (is_plat("macosx") and "liburgal_siglus_core.dylib" or "liburgal_siglus_core.so")
            os.mkdir(outdir)
            os.execv("cargo", { "build", "--release", "--manifest-path", manifest })
            local built = path.join(crate_dir, "target", "release", libname)
            if not os.isfile(built) then
                raise("Expected built library at %s", built)
            end
            os.cp(built, path.join(outdir, libname))
        end
    end)
