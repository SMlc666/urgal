set_project("urgal_native")
set_version("0.2.0")
set_languages("c++20")
add_rules("mode.debug", "mode.release")

-- Compatibility only. Native target definitions and the Highway default live
-- in CMake; do not maintain a second set of sources/flags here.
target("urgal_native")
    set_kind("phony")
    on_build(function (target)
        local root = os.scriptdir()
        if is_plat("android") then
            os.execv("bash", {path.join(root, "build_android.sh")})
            return
        end
        if not is_plat(os.host()) then
            raise("Cross-compile with an explicit CMake toolchain; xmake wraps native builds only.")
        end
        local config = is_mode("debug") and "Debug" or "Release"
        local build = path.join(root, "build", "xmake-" .. target:plat() .. "-" .. target:arch())
        local args = {"-S", root, "-B", build, "-DCMAKE_BUILD_TYPE=" .. config,
            "-DURGAL_CODEC_USE_HIGHWAY=" .. (os.getenv("URGAL_CODEC_USE_HIGHWAY") or "OFF")}
        if is_plat("windows") then
            table.insert(args, "-A")
            table.insert(args, target:arch() == "x64" and "x64" or target:arch())
        elseif is_plat("macosx") then
            table.insert(args, "-DCMAKE_OSX_ARCHITECTURES=" .. target:arch())
        end
        os.execv("cmake", args)
        os.execv("cmake", {"--build", build, "--config", config, "--parallel", os.getenv("URGAL_BUILD_JOBS") or "3"})
        if is_plat("windows") then
            local dest = path.join(root, "bin", "windows")
            os.mkdir(dest)
            os.cp(path.join(build, config, "urgal_native.dll"), dest)
        end
    end)

-- Keep previous explicit test target names for existing xmake callers.
for _, name in ipairs({"test_hy_codec", "test_mpeg1_codec", "test_entis_codec", "test_vfs_api", "test_core_loader", "urgal_mock_core"}) do
    target(name)
        set_kind("phony")
        set_default(false)
        add_deps("urgal_native")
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
                    "build", "--release", "--lib",
                    "--manifest-path", manifest,
                },
                { envs = { RUSTFLAGS = rustflags } }
            )
        else
            local outdir = path.join(scriptdir, "bin", is_plat("windows") and "windows" or (is_plat("macosx") and "macos" or "linux"))
            local libname = is_plat("windows") and "urgal_siglus_core.dll" or (is_plat("macosx") and "liburgal_siglus_core.dylib" or "liburgal_siglus_core.so")
            os.mkdir(outdir)
            os.execv("cargo", { "build", "--release", "--lib", "--manifest-path", manifest })
            local built = path.join(crate_dir, "target", "release", libname)
            if not os.isfile(built) then
                raise("Expected built library at %s", built)
            end
            os.cp(built, path.join(outdir, libname))
        end
    end)
