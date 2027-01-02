// Source-authored BURIKO ARC20/BP, ordinary core loader and production VFS.
#include "core_host_render_textures.hpp"
#include "core_host_state.hpp"
#include "urgal_core_loader.hpp"
#include "urgal_local_vfs_path.hpp"
#include "fixture_document_provider.hpp"

#include <algorithm>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <string_view>
#include <fstream>
#include <iomanip>
#include <sstream>
#include <iostream>
#include <iterator>
#include <array>
#include <initializer_list>
#include <limits>
#include <string>
#include <thread>
#include <vector>

namespace {
namespace fs = std::filesystem;
using urgal::gdext::UrgalCoreHostInstance;
using urgal::local_vfs::to_utf8;
using Bytes = std::vector<uint8_t>;

struct Scratch {
    fs::path path;
    Scratch() {
        path = fs::temp_directory_path() / ("urgal-ethornell-core-" +
               std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()));
        assert(fs::create_directory(path));
        path = fs::canonical(path);
    }
    ~Scratch() {
        std::error_code ec;
        fs::remove_all(path, ec);
    }
};

Bytes read(const fs::path& path) {
    std::ifstream file(path, std::ios::binary);
    assert(file);
    return {std::istreambuf_iterator<char>(file), {}};
}
void write(const fs::path& path, const Bytes& bytes) {
    fs::create_directories(path.parent_path());
    std::ofstream file(path, std::ios::binary);
    file.write(reinterpret_cast<const char*>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
    assert(file);
}
void u32(Bytes& data, size_t at, uint32_t v) {
    assert(at + 4 <= data.size());
    for (size_t i = 0; i < 4; ++i) data[at + i] = static_cast<uint8_t>(v >> (i * 8));
}

void write_bp_archive(const fs::path& root, const Bytes& bp, const Bytes* tone) {
    const size_t entries = tone ? 2 : 1;
    Bytes arc(16 + 128 * entries);
    const std::string magic = "BURIKO ARC20";
    std::copy(magic.begin(), magic.end(), arc.begin());
    u32(arc, 12, static_cast<uint32_t>(entries));
    const std::string name = "ipl._bp";
    std::copy(name.begin(), name.end(), arc.begin() + 16);
    u32(arc, 16 + 100, static_cast<uint32_t>(bp.size()));
    if (tone) {
        const std::string audio_name = "tone.ogg";
        std::copy(audio_name.begin(), audio_name.end(), arc.begin() + 16 + 128);
        u32(arc, 16 + 128 + 96, static_cast<uint32_t>(bp.size()));
        u32(arc, 16 + 128 + 100, static_cast<uint32_t>(tone->size()));
    }
    arc.insert(arc.end(), bp.begin(), bp.end());
    if (tone) arc.insert(arc.end(), tone->begin(), tone->end());
    write(root / "system.arc", arc);
}

void fixture(const fs::path& root, uint8_t first_call, const Bytes* tone = nullptr,
             bool interactive = false, bool blue = false, bool modal = false, bool touch = false) {
    // Real BP graph calls create an opaque, authored 800x600 solid bitmap
    // and bind it as the native background. No external game asset is used.
    Bytes bp{0x00, 10, 0x01, 0x20, 0x03, 0x01, 0x58, 0x02, 0x00, 1, 0x90, 0x11,
             0x00, 10, 0x02, 0x00, 0x00, 0xc8, 0x00, 0x90, 0x13,
             0x00, 10, 0x90, 0x40, 0x00, 1, 0x00, 1, 0x90, 0x4c};
    if (blue) { bp[15] = 200; bp[17] = 0; } // same native bitmap call, authored blue
    if (!interactive && !modal) bp.insert(bp.end(), {0x80, first_call});
    size_t text_opcode = 0;
    if (tone) {
        text_opcode = bp.size() + 2;
        bp.insert(bp.end(), {0x00, 0x00, 0x05, 0, 0, 0x01, 0x80, 0x00, 0xa0, 0x10,
                             0x00, 0, 0x00, 1, 0xa0, 0x14});
    }
    if (modal) {
        // Ordinary native confirmation request. A host without response
        // capability must not manufacture an answer and reach the save.
        const size_t string_opcode = bp.size();
        bp.insert(bp.end(), {0x05, 0, 0, 0x00, 0, 0xb0, 0x81,
                             0x80, 0x81, 0x80, 0x5f, 0x17});
        const auto offset = static_cast<uint16_t>(bp.size() - string_opcode);
        bp[string_opcode + 1] = static_cast<uint8_t>(offset);
        bp[string_opcode + 2] = static_cast<uint8_t>(offset >> 8);
        const std::string prompt = "Generated confirmation";
        bp.insert(bp.end(), prompt.begin(), prompt.end());
        bp.push_back(0);
    } else if (interactive) {
        // Ordinary genuine native authored wait: VM queries current Enter
        // descriptor. Until it is held, yield and loop; neither idle nor
        // unrelated pointer/key activity saves or advances.
        const size_t loop = bp.size();
        bp.insert(bp.end(), {0x80, 0x5f, 0x00, static_cast<uint8_t>(touch ? 1 : 13), 0x80, 0x11});
        const auto rel = static_cast<uint16_t>(static_cast<int16_t>(
            static_cast<int64_t>(loop) - static_cast<int64_t>(bp.size())));
        bp.insert(bp.end(), {0x15, 0x09, static_cast<uint8_t>(rel), static_cast<uint8_t>(rel >> 8),
                             0x80, 0x81});
        // A second real bitmap mutation after accepted key input.
        bp.insert(bp.end(), {0x00, 10, 0x02, 0x00, 0xc8, 0x00, 0x00, 0x90, 0x13,
                             0x00, 10, 0x90, 0x40, 0x00, 1, 0x90, 0x00, 0x80, 0x5f, 0x17});
    } else {
        bp.insert(bp.end(), {0x80, 0x5f, 0x00, 1, 0x91, 0,
                             0x80, 0x5f, 0x80, 0x5f, 0x17});
    }
    if (tone) {
        const auto offset = static_cast<uint16_t>(bp.size() - text_opcode);
        bp[text_opcode + 1] = static_cast<uint8_t>(offset);
        bp[text_opcode + 2] = static_cast<uint8_t>(offset >> 8);
        const std::string name = "tone.ogg";
        bp.insert(bp.end(), name.begin(), name.end());
        bp.push_back(0);
    }
    write_bp_archive(root, bp, tone);
}

// Real authored BP/User message opcodes, with script-visible response
// selecting independently colored branch and save. No stock resources.
void host_message_fixture(const fs::path& root, int form, bool default_first) {
    assert(form >= 0 && form <= 4);
    Bytes bp{0x00, 10, 0x01, 0x20, 0x03, 0x01, 0x58, 0x02, 0x00, 1, 0x90, 0x11,
             0x00, 10, 0x02, 0x00, 0x00, 0xc8, 0x00, 0x90, 0x13,
             0x00, 10, 0x90, 0x40, 0x00, 1, 0x00, 1, 0x90, 0x4c,0x80,0x5f};
    const auto message = bp.size();
    bp.insert(bp.end(),{0x05,0,0});
    const auto def = static_cast<uint8_t>(default_first);
    bool ack = false;
    switch (form) {
    case 0: bp.insert(bp.end(),{0x00,def,0x78}); break; // BP Yes/No
    case 1: bp.push_back(0x79); ack=true; break;       // BP acknowledgement
    case 2: bp.insert(bp.end(),{0xb0,0x80}); ack=true; break;
    case 3: bp.insert(bp.end(),{0x00,def,0xb0,0x81}); break;
    case 4: bp.insert(bp.end(),{0x00,1,0x00,def,0xb0,0x82}); break;
    }
    const auto branch=bp.size();
    if (!ack) bp.insert(bp.end(),{0x15,0x09,0,0});
    const auto paint = [&](uint8_t blue,uint8_t green,uint8_t red) {
        bp.insert(bp.end(),{0x00,10,0x02,blue,green,red,0,0x90,0x13,
            0x00,10,0x90,0x40,0x00,1,0x90,0x00,0x80,0x5f});
    };
    paint(0,200,0);
    bp.insert(bp.end(),{0x80,0x81,0x80,0x5f,0x17});
    if (!ack) {
        const auto relative=static_cast<uint16_t>(bp.size()-branch);
        bp[branch+2]=static_cast<uint8_t>(relative);
        bp[branch+3]=static_cast<uint8_t>(relative>>8);
        paint(200,0,0);
        bp.insert(bp.end(),{0x80,0x5f,0x17});
    }
    const auto relative=static_cast<uint16_t>(bp.size()-message);
    bp[message+1]=static_cast<uint8_t>(relative);
    bp[message+2]=static_cast<uint8_t>(relative>>8);
    const std::string text = "Generated \"message\"\nLiteral [b] plain text";
    bp.insert(bp.end(),text.begin(),text.end());
    bp.push_back(0);
    write_bp_archive(root,bp,nullptr);
}

void timed_fixture(const fs::path& root, int32_t duration, bool native_f0 = false) {
    assert(duration == 128 || duration == 160);
    Bytes bp;
    const auto push = [&](int32_t value) {
        if (value >= -128 && value <= 127) {
            bp.insert(bp.end(), {0, static_cast<uint8_t>(value)});
        } else if (value >= -32768 && value <= 32767) {
            bp.insert(bp.end(), {1, static_cast<uint8_t>(value), static_cast<uint8_t>(static_cast<uint32_t>(value) >> 8)});
        } else {
            bp.push_back(2);
            for (unsigned i=0;i<4;++i) bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value) >> (i*8)));
        }
    };
    const auto call = [&](uint8_t group, uint8_t op, std::initializer_list<int32_t> args = {}) {
        for (auto value : args) push(value);
        bp.insert(bp.end(), {group, op});
    };
    // Native source contract: Graph90:11/13 bitmap and fill, 40/4C
    // background/render controls. An actual VM yield separates the red frame.
    call(0x90,0x11,{10,800,600,1});
    call(0x90,0x13,{10,0x00c80000});
    call(0x90,0x40,{10});
    call(0x90,0x4c,{1,1});
    call(0x80,0x5f);
    call(0x90,0x11,{11,800,600,1});
    call(0x90,0x13,{11,0x0000c800});
    // Graph90:50 returns the actual first native sprite, used as the
    // first operand to :56. Its initial transparency is 256 (hidden).
    constexpr int32_t sprite = std::numeric_limits<int32_t>::min();
    call(0x90,0x50);
    // Original plain copy (0x80) ignores p. Keep the prior generated
    // portable WGPU fade as an independent control; the real native
    // timed fade uses F0, whose integer p=256 endpoint is a no-op.
    call(0x90,0x56,{0,0,11,native_f0 ? 0xf0 : 128,256,100});
    call(0x90,0x54,{sprite,1});
    // :22 owns a real CProcCtrlDspObj wait; linear alpha 256→0,
    // duration in ms, numerator=0 samples elapsed host clock.
    call(0x90,0x22,{sprite,0,duration,128,0,0,0});
    call(0x80,0x5f);
    call(0x80,0x5f);
    call(0x90,0x51,{sprite}); // actual release, not a renderer-only hide
    call(0x80,0x5f);
    call(0x80,0x5f);
    bp.push_back(0x17);
    write_bp_archive(root,bp,nullptr);
}


// Same actual native authored Graph90 calls as the timed fixture. At the
// third frame a plain Sprite and a real Window's retained private bitmap
// use the recovered RGBX selector at the exact native 27/256 coverage.
void blend_selector_fixture(const fs::path& root, int32_t selector=1, int32_t format=2, int32_t arithmetic_parameter=-1, bool transformed_negative=false, bool identity_mode2=false) {
    Bytes bp;
    const auto push = [&](int32_t value) {
        if (value >= -128 && value <= 127) {
            bp.insert(bp.end(), {0, static_cast<uint8_t>(value)});
        } else if (value >= -32768 && value <= 32767) {
            bp.insert(bp.end(), {1, static_cast<uint8_t>(value), static_cast<uint8_t>(static_cast<uint32_t>(value) >> 8)});
        } else {
            bp.push_back(2);
            for (unsigned i=0;i<4;++i) bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value) >> (i*8)));
        }
    };
    const auto call = [&](uint8_t group, uint8_t op, std::initializer_list<int32_t> args = {}) {
        for (auto value : args) push(value);
        bp.insert(bp.end(), {group, op});
    };
    const auto yield = [&] { call(0x80,0x5f); };
    call(0x90,0x11,{10,800,600,1});
    call(0x90,0x13,{10,0x00c80000});
    call(0x90,0x40,{10});
    call(0x90,0x4c,{1,1});
    yield();
    call(0x90,0x11,{11,80,70,1});
    call(0x90,0x13,{11,0x0000c800});
    call(0x90,0x11,{12,80,60,format});
    call(0x90,0x13,{12,format==1 ? 0x000000c8 : static_cast<int32_t>(0xc80000c8u)});
    constexpr int32_t first=std::numeric_limits<int32_t>::min(), second=first+1;
    call(0x90,0x50);
    call(0x90,0x56,{-20,10,11,128,0,100});
    call(0x90,0x54,{first,1});
    call(0x90,0x50);
    call(0x90,0x56,{30,40,12,128,128,200});
    call(0x90,0x54,{second,1});
    yield();yield();
    if(transformed_negative) {
        // Raw multiply is now supported for the plain sprite and direct
        // Window. The unqualified native format3 transformed source remains unrecovered.
        call(0x90,0x11,{13,40,22,3});
        call(0x90,0x59,{second,760,550,13,0,0,65536,131072,65536,0,selector,229,200});
        call(0x90,0x54,{second,1});yield();yield();bp.push_back(0x17);write_bp_archive(root,bp,nullptr);return;
    }
    if(identity_mode2)call(0x90,0x59,{second,767,553,12,7,3,0,65536,65536,1,selector,arithmetic_parameter,200});
    else call(0x90,0x56,{second,760,550,12,selector,arithmetic_parameter<0?229:arithmetic_parameter,200});
    call(0x90,0x54,{second,1});
    if(arithmetic_parameter>=0) {
        // The exact plain Sprite arithmetic path is distinct from Window
        // backing, masks and transformed modes. Exercise real native
        // clipping and hold the object using the existing clock procedure.
        call(0x90,0x22,{second,arithmetic_parameter,64,128,0,0,0});
        yield();yield();
        call(0x90,0x51,{first});call(0x90,0x51,{second});
        yield();yield();bp.push_back(0x17);write_bp_archive(root,bp,nullptr);return;
    }
    constexpr int32_t window=static_cast<int32_t>(0xb0000000u);
    call(0x90,0x80,{40,22});
    call(0x90,0x86,{0,0,12}); // actual window result + three source operands
    call(0x90,0x85,{window,745,540,selector,229,0,300});
    call(0x90,0x0c,{1,0});
    // Keep the real native graph alive across a bounded clock procedure;
    // bare yields can coalesce before presentation when a Window is created.
    call(0x90,0x22,{second,213,64,128,0,0,0});
    yield();yield();
    if(format==2 && selector==1) {
        // Actual native mode-1 two-ARGB transition, with a live clock
        // procedure updating only its transition value (not base alpha).
        call(0x90,0x11,{13,80,60,2});
        call(0x90,0x13,{13,static_cast<int32_t>(0x80c8c800u)});
        call(0x90,0x58,{second,760,550,12,13,128,0,200,1});
        call(0x90,0x54,{second,1});
        call(0x90,0x22,{second,200,64,128,0,0,0});
        yield();yield();
    }
    call(0x90,0x81,{window});
    call(0x90,0x51,{first});call(0x90,0x51,{second});
    yield();yield();
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);
}

// Genuine native BackB configuration sequence. The independent ordinary
// resident test computes every full RGBA frame from these authored colors,
// not from portable CPU/WGPU compositing or a hand-authored fake plan.
struct BackgroundPhase {int primary,secondary,parameter,primary_format,secondary_format;int px=0,py=0,sx=0,sy=0;int mask=-1,mask_parameter=0,mask_byte=0,control=0,control_mode=0;};
constexpr std::array<BackgroundPhase,8> BACKB_PHASES{{
    {11,12,27,1,2}, {13,14,27,2,1},
    {13,0x7000,27,2,0}, {11,0x7001,27,1,0},
    {13,0x7001,0,2,0}, {11,0x7000,256,1,0},
    {13,14,256,2,1}, {11,12,0,1,2}
}};
constexpr std::array<BackgroundPhase,8> BACKF_PHASES{{
    {11,12,27,1,2,1,0,0,1}, {13,14,27,2,1,0,1,1,0},
    {11,14,1,1,1,2,0,0,0}, {13,12,0,2,2,0,0,0,0},
    {11,12,256,1,2,0,0,1,1}, {13,14,256,2,1,0,0,0,0},
    {11,11,128,1,1,1,0,0,1}, {13,13,128,2,2,0,1,1,0}
}};
constexpr std::array<BackgroundPhase,8> BACKF_SENTINEL_PHASES{{
    {11,0x7001,1,1,0}, {13,0x7001,27,2,0},
    {13,0x7001,27,2,0,1,0,0,0}, {13,0x7000,27,2,0},
    {11,0x7000,256,1,0,1,0,0,0}, {11,0x7001,128,1,0,1,0,0,0},
    {13,-1,0,2,0}, {11,0x7fff,128,1,0,0,1,0,0}
}};
constexpr std::array<BackgroundPhase,8> BACKF_MASKED_PHASES{{
    {11,12,128,1,2,1,0,0,1,15,0,86,0,0},
    {11,14,128,1,1,-1,-1,0,0,15,9,86,0,0},
    {11,0x7001,128,1,0,0,0,0,0,15,9,86,1,0},
    {11,0x7000,27,1,0,-2,0,0,0,15,2,193,1,1},
    {13,14,128,2,1,0,0,0,0,15,15,144,0,0},
    {13,0x7001,0,2,0,0,0,0,0,15,0,255,0,0},
    {11,12,255,1,2,0,0,0,0,15,0,0,0,0},
    {11,0x7000,0,1,0,0,0,0,0,15,15,255,1,1}
}};
enum class BackgroundFixture {BackB,BackF,BackFSentinel,BackFMasked};
const std::array<BackgroundPhase,8>& background_phases(BackgroundFixture fixture) {
    return fixture==BackgroundFixture::BackB?BACKB_PHASES:
        fixture==BackgroundFixture::BackF?BACKF_PHASES:
        fixture==BackgroundFixture::BackFSentinel?BACKF_SENTINEL_PHASES:BACKF_MASKED_PHASES;
}
void background_fixture(const fs::path& root,BackgroundFixture fixture=BackgroundFixture::BackB) {
    Bytes bp;
    const auto push=[&](int32_t value) {
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else {bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}) {
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    call(0x90,0x11,{11,800,600,1});call(0x90,0x13,{11,0x00be0b50});
    call(0x90,0x11,{12,800,600,2});call(0x90,0x13,{12,static_cast<int32_t>(0x80146e28u)});
    call(0x90,0x11,{13,800,600,2});call(0x90,0x13,{13,static_cast<int32_t>(0xc8c80000u)});
    call(0x90,0x11,{14,800,600,1});call(0x90,0x13,{14,0x0000c80a});
    call(0x90,0x4c,{1,1});
    if(fixture==BackgroundFixture::BackFMasked)call(0x90,0x11,{15,5,3,3});
    for(const auto& phase:background_phases(fixture)) {
        if(fixture==BackgroundFixture::BackFMasked)call(0x90,0x13,{phase.mask,phase.mask_byte});
        if(fixture!=BackgroundFixture::BackB)call(0x90,0x43,{phase.px,phase.py,phase.primary,phase.sx,phase.sy,phase.secondary,phase.mask,phase.mask_parameter,phase.parameter});
        if(fixture==BackgroundFixture::BackFMasked)call(0x90,0x38,{0,0x40000000,phase.control,phase.control_mode});
        if(fixture==BackgroundFixture::BackB)call(0x90,0x41,{phase.primary,phase.secondary,phase.parameter});
        call(0x80,0x5f);call(0x80,0x5f);
    }
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);
}

// Actual native BackN literal raw128/p0 across RGBX and ARGB, a known
// non-copy format, stale source generation, inactivity and draw disable.
void write_bgi_version_resource(const fs::path& root,uint16_t build,uint16_t compatibility);
constexpr std::array<BackgroundPhase,13> CURRENT_DIRECT_PAIR_PHASES{{
    {11,12,27,1,2},{13,14,0,2,1},{13,0x7000,27,2,0},{13,0x7001,0,2,0},
    {13,12,128,2,2},{13,13,256,2,2},
    {11,12,27,1,2,1,0,0,1},{13,14,0,2,1,0,1,1,0},{13,12,0,2,2,0,0,0,0},
    {13,13,128,2,2,0,1,1,0},
    {13,0x7001,27,2,0},{13,0x7000,27,2,0,-1,1},{13,-1,0,2,0,1,-1}
}};
constexpr std::array<BackgroundPhase,12> CURRENT_MASKED_PAIR_PHASES{{
    {11,12,128,1,2,1,0,0,1,16,0,86,0,0},
    {11,13,128,1,2,-1,-1,1,0,16,9,86,0,0},
    {11,0x7001,128,1,0,0,0,0,0,16,9,86,1,0},
    {11,0x7000,27,1,0,-2,0,0,0,16,2,193,1,1},
    {13,12,128,2,2,0,0,0,0,16,15,144,0,0},
    {13,0x7001,0,2,0,0,0,0,0,16,0,255,0,0},
    {11,12,255,1,2,0,0,0,0,16,0,0,0,0},
    {11,11,128,1,1,1,0,0,1,16,15,255,1,1},
    {11,-1,27,1,0,0,0,0,0,16,7,22,0,0},
    {11,13,128,1,2,-5,0,1,0,16,9,128,1,0},
    {13,13,128,2,2,0,1,1,0,16,15,200,1,1},
    {11,12,0,1,2,0,0,0,0,16,2,255,0,0}
}};
void current_back_pair_fixture(const fs::path& root,bool masked=false){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){for(auto value:args)push(value);bp.insert(bp.end(),{group,op});};
    call(0x80,0x60,{2,0,0});
    call(0x90,0x11,{11,5,3,1});call(0x90,0x13,{11,0x00be0b50});
    call(0x90,0x11,{14,5,3,1});call(0x90,0x13,{14,0x0000c80a});
    call(0x90,0x11,{12,5,3,2});call(0x90,0x11,{13,5,3,2});call(0x90,0x11,{15,1,1,2});
    constexpr std::array<uint32_t,5> alphas{254,127,255,1,0};
    for(int i=0;i<15;++i){
        const uint32_t a=alphas.at(static_cast<size_t>(i%5));
        const uint32_t first=(a<<24)|(uint32_t(17*i+1)<<16)|(uint32_t(200-7*i)<<8)|uint32_t(3+11*i);
        const uint32_t second=(alphas.at(static_cast<size_t>((i+2)%5))<<24)|(uint32_t(223-13*i)<<16)|(uint32_t(50+9*i)<<8)|uint32_t(17+11*i);
        call(0x90,0x13,{15,static_cast<int32_t>(first)});call(0x90,0x18,{12,i%5,i/5,15,128,0});
        call(0x90,0x13,{15,static_cast<int32_t>(second)});call(0x90,0x18,{13,i%5,i/5,15,128,0});
    }
    call(0x90,0x4c,{1,1});
    if(masked){
        call(0x90,0x11,{16,4,2,3});
        for(const auto& p:CURRENT_MASKED_PAIR_PHASES){
            call(0x90,0x13,{p.mask,p.mask_byte});
            call(0x90,0x43,{p.px,p.py,p.primary,p.sx,p.sy,p.secondary,p.mask,p.mask_parameter,p.parameter});
            call(0x90,0x38,{0,0x40000000,p.control,p.control_mode});
            call(0x80,0x5f);call(0x80,0x5f);
        }
    }else for(size_t i=0;i<CURRENT_DIRECT_PAIR_PHASES.size();++i){
        const auto& p=CURRENT_DIRECT_PAIR_PHASES.at(i);
        if(i<6)call(0x90,0x41,{p.primary,p.secondary,p.parameter});
        else call(0x90,0x43,{p.px,p.py,p.primary,p.sx,p.sy,p.secondary,-1,0,p.parameter});
        call(0x80,0x5f);call(0x80,0x5f);
    }
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,2,72);
}

void backn_fixture(const fs::path& root,bool current=false) {
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    if(current)call(0x80,0x60,{2,0,0});
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x0000c800});
    call(0x90,0x11,{11,800,600,1});call(0x90,0x13,{11,0x00c80000});
    call(0x90,0x11,{12,current?5:800,current?3:600,2});call(0x90,0x13,{12,static_cast<int32_t>(0x800000c8u)});
    if(current){
        call(0x90,0x11,{14,1,1,2});
        constexpr std::array<uint32_t,5> alphas{254,127,255,1,0};
        for(int i=0;i<15;++i){
            const uint32_t rgb=(uint32_t(17*i+1)<<16)|(uint32_t(200-7*i)<<8)|uint32_t(3+11*i);
            call(0x90,0x13,{14,static_cast<int32_t>((alphas.at(static_cast<size_t>(i%5))<<24)|rgb)});
            call(0x90,0x18,{12,i%5,i/5,14,128,0});
        }
    }
    call(0x90,0x11,{13,3,2,3});call(0x90,0x13,{13,86});
    call(0x90,0x50);call(0x90,0x56,{0,0,10,128,0,10});call(0x90,0x54,{std::numeric_limits<int32_t>::min(),1});
    call(0x90,0x09,{100});
    call(0x90,0x40,{11});call(0x90,0x4c,{1,1});
    call(0x90,0x38,{0,1,4,0});call(0x90,0x38,{0,2,256,0});wait(); // actual Draw ignores stored 4/p256
    call(0x90,0x40,{12});wait();
    call(0x90,0x40,{13});wait(); // source format3 raw128 is a native no-op
    call(0x90,0x40,{12});call(0x90,0x11,{12,current?5:800,current?3:600,2});call(0x90,0x13,{12,current?static_cast<int32_t>(0xfec80000u):0x40c80000});wait(); // stale generation
    call(0x90,0x40,{12});wait();
    call(0x90,0x4c,{1,0});wait(); // inactive native subclass clears black
    call(0x90,0x4c,{0,1});wait(); // draw-disabled does not clear lower sprite
    call(0x90,0x40,{11});call(0x90,0x4c,{1,1});wait();
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);if(current)write_bgi_version_resource(root,2,72);
}

struct WindowPhase {int32_t raw,p,global,x,y;bool enabled;bool opaque;int32_t mask=0,multiplier=256;};
std::vector<WindowPhase> window_phases(bool current=false){
    std::vector<WindowPhase> result;
    for(int32_t mode:{0,1,2,3,4,5,6,7,8,9,0x20,0x21,0x22,0x23,0x24,0x25,0x26,0x27,0x40,0x41,0x80,0xc0,0xc1,0xf0,0xff}){
        result.push_back({mode,0,0,8,12,true,false});
        result.push_back({mode,27,64,current?-1:-3,20,true,false});
        result.push_back({mode,256,0,current?797:781,current?598:590,true,false});
    }
    for(int32_t p:{1,2,3,4})result.push_back({0xff,p,0,6,6,true,false});
    result.push_back({5,128,32,5,4,true,false,64,128});
    result.push_back({0xc0,128,32,5,4,true,false,64,128});
    result.push_back({5,128,0,5,4,true,false,256,256});
    result.push_back({5,128,0,5,4,true,false,0,0});
    result.push_back({0x80,0,0,10,10,false,false});
    result.push_back({0x80,128,256,3,5,true,true});
    return result;
}
void write_bgi_version_resource(const fs::path& root,uint16_t build,uint16_t compatibility);
void window_selector_fixture(const fs::path& root,bool current=false){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    if(current)call(0x80,0x60,{2,0,0}); // versioned BP must explicitly select the 800x600 display
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x001eb45a});
    call(0x90,0x40,{10});call(0x90,0x4c,{1,1});
    const int w=current?5:40,h=current?3:22;
    call(0x90,0x11,{12,w,h,2});call(0x90,0x13,{12,static_cast<int32_t>(0xc8be5018u)});
    call(0x90,0x11,{13,w,h,1});call(0x90,0x13,{13,0x00be5018});
    if(current){
        call(0x90,0x11,{14,1,1,2});
        constexpr std::array<uint32_t,5> alphas{254,127,255,1,0};
        for(int i=0;i<w*h;++i){
            const uint32_t rgb=(uint32_t(17*i+1)<<16)|(uint32_t(200-7*i)<<8)|uint32_t(3+11*i);
            call(0x90,0x13,{14,static_cast<int32_t>((alphas.at(static_cast<size_t>(i%5))<<24)|rgb)});
            call(0x90,0x18,{12,i%w,i/w,14,128,0});
        }
    }
    constexpr int32_t window=static_cast<int32_t>(0xb0000000u);
    call(0x90,0x80,{current?33:w,current?21:h});call(0x90,0x86,{0,0,12});
    for(const auto& phase:window_phases(current)){
        if(phase.opaque)call(0x90,0x86,{window,0,0,13});
        call(0x90,0x85,{window,phase.x,phase.y,phase.raw,phase.p,0,300});
        call(0x90,0x34,{window,phase.mask});call(0x90,0x39,{window,phase.multiplier});
        call(0x90,0x0c,{phase.enabled?1:0,phase.global});wait();
    }
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);if(current)write_bgi_version_resource(root,2,72);
}

struct Mode2NearestPhase {
    int32_t raw,p,x,y,scale_x,scale_y=1,raster=0;
    int32_t pivot_x=0,pivot_y=0,rotation=0,fixed_x=0,fixed_y=0;
    std::array<int32_t,4> rect{},destination{};
    std::array<int32_t,2> start{},step_x{},step_y{};
    int32_t source_format=2;
};
constexpr std::array<Mode2NearestPhase,76> MODE2_NEAREST_PHASES{{
    {0x80,256,8,12,2},{0x80,27,-2,20,4},{4,128,795,599,8},{2,256,20,11,16},
    {5,85,10,5,2},{0xc0,85,10,5,4},{0xff,3,4,4,2},{0x40,0,5,8,4},
    {0x40,1,5,8,4},{0x41,0,799,12,8},{0xc1,27,6,3,2},{0xf0,256,6,3,2},
    {0,0,8,12,2},{0,27,-2,20,4},{0,256,10,10,2},
    {1,0,797,599,2},{1,27,20,11,8},{1,256,0,0,2},
    {0x20,0,6,3,4},{0x20,27,10,11,2},{0x20,256,0,0,2},
    {0x80,256,8,-1,1,2},{4,128,-2,598,2,4},{1,27,799,-2,4,2},
    {0,0,10,10,1,8},{0x20,27,2,3,2,4},{5,85,12,14,8,16},
    {0x80,0,8,12,2,2,1},{4,128,-1,-1,4,2,1},{0,27,796,598,4,4,1},
    {1,0,7,7,2,4,1},{0x20,256,0,0,1,2,1},{0xff,3,10,10,8,2,1},
    // Synthetic receipts independently computed by original pure raster and inverse math.
    {4,128,-1,12,0,0,0,1,0,0,98304,163840,{-3,12,4,3},{0,12,1,3},{109226,0},{43690,0},{0,26214}},
    {0,27,1,1,0,0,1,1,1,5898240,131072,65536,{0,-1,2,5},{0,0,2,4},{98304,0},{0,65536},{-32768,0}},
    {1,0,795,590,0,0,0,-1,1,-5898240,131072,65536,{795,592,2,5},{795,592,2,5},{0,65536},{0,-65536},{32768,0}},
    {32,27,3,3,0,0,1,1,0,2949120,131072,131072,{1,1,5,5},{1,1,5,5},{65535,-92681},{23170,23170},{-23170,23170}},
    {128,256,799,598,0,0,1,1,-1,-1966080,196608,98304,{794,597,7,6},{794,597,6,3},{-39979,5853},{18918,-21845},{10922,37837}},
    {240,27,-1,0,0,0,0,0,0,65536,131072,65536,{-1,-1,5,2},{0,0,4,1},{32763,1143},{32763,1143},{-571,65526}},
    {64,1,4,7,0,0,1,0,1,-8847360,81920,98304,{2,7,4,3},{2,7,4,3},{74145,127323},{-37072,-30893},{37072,-30893}},
    {255,4,14,12,0,0,0,1,0,11796480,131072,65536,{12,11,5,2},{12,11,5,2},{131072,65535},{-32768,0},{0,-65536}},
    {4,128,23,25,0,0,1,0,0,0,49152,98304,{23,25,2,2},{23,25,2,2},{0,0},{87381,0},{0,43690}},
    {6,256,791,591,0,0,1,1,1,1474560,114688,147456,{788,588,5,4},{788,588,5,4},{4734,-48633},{34598,11146},{-14331,26909}},
    {193,27,4,7,0,0,1,1,0,-2949120,131072,131072,{1,5,5,5},{1,5,5,5},{-50316,23170},{23170,-23170},{23170,23170}},
    {0,256,3,3,0,0,1,1,0,2949120,131072,131072,{1,1,5,5},{1,1,5,5},{65535,-92681},{23170,23170},{-23170,23170}},
    {65,0,2,599,0,0,0,0,1,8847360,131072,163840,{-3,596,6,5},{0,596,3,4},{115852,84072},{-23170,18536},{-23170,-18536}},
    {128,0,-1,5,0,0,1,0,1,-98304,131072,131072,{-1,3,5,3},{0,3,4,3},{31041,-835},{32756,-857},{857,32756}},
    // Native RGB source always samples into a real ARGB intermediate.
    {0,256,3,3,0,0,1,1,0,2949120,131072,131072,{1,1,5,5},{1,1,5,5},{65535,-92681},{23170,23170},{-23170,23170},1},
    {1,256,23,25,0,0,1,0,0,0,49152,98304,{23,25,2,2},{23,25,2,2},{0,0},{87381,0},{0,43690},1},
    {32,27,-1,5,0,0,1,0,1,-98304,131072,131072,{-1,3,5,3},{0,3,4,3},{31041,-835},{32756,-857},{857,32756},1},
    {0,27,799,598,0,0,1,1,-1,-1966080,196608,98304,{794,597,7,6},{794,597,6,3},{-39979,5853},{18918,-21845},{10922,37837},1},
    {1,0,791,591,0,0,1,1,1,1474560,114688,147456,{788,588,5,4},{788,588,5,4},{4734,-48633},{34598,11146},{-14331,26909},1},
    {32,256,-1,12,0,0,0,1,0,0,98304,163840,{-3,12,4,3},{0,12,1,3},{109226,0},{43690,0},{0,26214},1},
    {2,256,-1,0,0,0,0,0,0,65536,131072,65536,{-1,-1,5,2},{0,0,4,1},{32763,1143},{32763,1143},{-571,65526},1},
    {3,128,4,7,0,0,1,1,0,-2949120,131072,131072,{1,5,5,5},{1,5,5,5},{-50316,23170},{23170,-23170},{23170,23170},1},
    {4,128,1,1,0,0,1,1,1,5898240,131072,65536,{0,-1,2,5},{0,0,2,4},{98304,0},{0,65536},{-32768,0},1},
    {5,85,4,7,0,0,1,0,1,-8847360,81920,98304,{2,7,4,3},{2,7,4,3},{74145,127323},{-37072,-30893},{37072,-30893},1},
    {6,256,3,3,0,0,1,1,0,2949120,131072,131072,{1,1,5,5},{1,1,5,5},{65535,-92681},{23170,23170},{-23170,23170},1},
    {7,128,795,590,0,0,0,-1,1,-5898240,131072,65536,{795,592,2,5},{795,592,2,5},{0,65536},{0,-65536},{32768,0},1},
    {8,128,14,12,0,0,0,1,0,11796480,131072,65536,{12,11,5,2},{12,11,5,2},{131072,65535},{-32768,0},{0,-65536},1},
    {9,128,2,599,0,0,0,0,1,8847360,131072,163840,{-3,596,6,5},{0,596,3,4},{115852,84072},{-23170,18536},{-23170,-18536},1},
    {33,27,3,3,0,0,1,1,0,2949120,131072,131072,{1,1,5,5},{1,1,5,5},{65535,-92681},{23170,23170},{-23170,23170},1},
    {34,85,23,25,0,0,1,0,0,0,49152,98304,{23,25,2,2},{23,25,2,2},{0,0},{87381,0},{0,43690},1},
    {35,128,-1,5,0,0,1,0,1,-98304,131072,131072,{-1,3,5,3},{0,3,4,3},{31041,-835},{32756,-857},{857,32756},1},
    {36,27,799,598,0,0,1,1,-1,-1966080,196608,98304,{794,597,7,6},{794,597,6,3},{-39979,5853},{18918,-21845},{10922,37837},1},
    {37,85,791,591,0,0,1,1,1,1474560,114688,147456,{788,588,5,4},{788,588,5,4},{4734,-48633},{34598,11146},{-14331,26909},1},
    {38,128,-1,12,0,0,0,1,0,0,98304,163840,{-3,12,4,3},{0,12,1,3},{109226,0},{43690,0},{0,26214},1},
    {39,27,-1,0,0,0,0,0,0,65536,131072,65536,{-1,-1,5,2},{0,0,4,1},{32763,1143},{32763,1143},{-571,65526},1},
    {64,1,4,7,0,0,1,1,0,-2949120,131072,131072,{1,5,5,5},{1,5,5,5},{-50316,23170},{23170,-23170},{23170,23170},1},
    {65,0,1,1,0,0,1,1,1,5898240,131072,65536,{0,-1,2,5},{0,0,2,4},{98304,0},{0,65536},{-32768,0},1},
    {255,3,4,7,0,0,1,0,1,-8847360,81920,98304,{2,7,4,3},{2,7,4,3},{74145,127323},{-37072,-30893},{37072,-30893},1},
    {255,4,3,3,0,0,1,1,0,2949120,131072,131072,{1,1,5,5},{1,1,5,5},{65535,-92681},{23170,23170},{-23170,23170},1},
    {128,256,795,590,0,0,0,-1,1,-5898240,131072,65536,{795,592,2,5},{795,592,2,5},{0,65536},{0,-65536},{32768,0},1},
    {240,27,14,12,0,0,0,1,0,11796480,131072,65536,{12,11,5,2},{12,11,5,2},{131072,65535},{-32768,0},{0,-65536},1},
    {192,85,2,599,0,0,0,0,1,8847360,131072,163840,{-3,596,6,5},{0,596,3,4},{115852,84072},{-23170,18536},{-23170,-18536},1},
    {193,27,3,3,0,0,1,1,0,2949120,131072,131072,{1,1,5,5},{1,1,5,5},{65535,-92681},{23170,23170},{-23170,23170},1}
}};
// Original bounded pure dynamic-transform arithmetic on generated parameters.
constexpr std::array<Mode2NearestPhase,15> MODE2_DYNAMIC_PHASES{{
    {4,128,0,0,0,0,1,0,0,0,1,1,{5,6,5,3},{5,6,5,3},{0,0},{32768,0},{0,32768},2},
    {4,128,0,0,0,0,1,0,0,0,1,1,{5,6,5,3},{5,6,5,3},{0,0},{32768,0},{0,32768},2},
    {4,128,0,0,0,0,1,0,0,0,1,1,{2,3,5,5},{2,3,5,5},{65535,-73486},{23170,23170},{-23170,23170},2},
    {4,128,0,0,0,0,1,0,0,0,1,1,{2,3,5,5},{2,3,5,5},{65535,-73486},{23170,23170},{-23170,23170},2},
    {4,128,0,0,0,0,1,0,0,0,1,1,{2,3,5,5},{2,3,5,5},{65535,-73486},{23170,23170},{-23170,23170},2},
    {4,128,0,0,0,0,1,0,0,0,1,1,{2,3,4,6},{2,3,4,6},{139505,-47857},{5023,29557},{-26949,5509},2},
    {4,128,0,0,0,0,1,0,0,0,1,1,{2,3,5,7},{2,3,5,7},{170500,-3525},{-7447,26495},{-22079,-8936},2},
    {4,128,0,0,0,0,1,0,0,0,1,1,{1,2,7,10},{1,2,7,10},{166281,-1016},{-5319,18925},{-15771,-6383},2},
    {4,128,0,0,0,0,1,0,0,0,1,1,{1,2,7,10},{1,2,7,10},{164963,10418},{-5236,14611},{-15524,-4928},2},
    {4,128,0,0,0,0,1,0,0,0,1,1,{5,6,7,5},{5,6,7,5},{0,0},{21845,0},{0,16384},2},
    {4,128,0,0,0,0,1,0,0,0,1,1,{5,6,7,5},{5,6,7,5},{0,0},{21845,0},{0,16384},2},
    {4,128,0,0,0,0,1,0,0,0,1,1,{5,6,5,3},{5,6,5,3},{0,0},{32768,0},{0,32768},2},
    {4,128,0,0,0,0,1,0,0,0,1,1,{0,0,5,3},{0,0,5,3},{0,0},{32768,0},{0,32768},2},
    {4,128,0,0,0,0,1,0,0,0,1,1,{-1,2,5,5},{0,2,4,5},{-63183,-3276},{37837,-13107},{21845,22702},2},
    {4,128,0,0,0,0,1,0,0,0,1,1,{-2,2,5,5},{0,2,3,5},{-30415,-19660},{37837,-13107},{21845,22702},2}
}};
constexpr auto MODE2_TOTAL_PHASES=MODE2_NEAREST_PHASES.size()+MODE2_DYNAMIC_PHASES.size();
// Reuse independent fixed16 receipts only where exact integral projected
// position and equal positive perspective stretch select raw level zero.
constexpr std::array<size_t,12> MODE5_RAW_PHASES{27,29,36,43,44,46,47,49,54,57,61,68};
// Native 42E2D0 bounds and 419A10 inverse on independent fractional
// projected vectors. Here x/y are the actual constructor Q16 values.
constexpr std::array<Mode2NearestPhase,3> MODE5_FRACTION_PHASES{{
    {4,128,-12926976,-9625600,0,0,1,0,0,0,131072,131072,{5,6,5,3},{5,6,5,3},{-16384,-8192},{32768,0},{0,32768},2},
    {0,256,-13123584,-9756672,0,0,1,0,0,0,131072,131072,{-1,2,5,3},{0,2,4,3},{16384,-8192},{32768,0},{0,32768},1},
    {1,27,13090816,9773056,0,0,1,1,0,2949120,131072,131072,{797,596,6,6},{797,596,3,4},{59743,-110059},{23170,23170},{-23170,23170},2}
}};
constexpr auto MODE5_TOTAL_PHASES=MODE5_RAW_PHASES.size()+MODE5_FRACTION_PHASES.size();
// Actual native projected raster and inverse sampler with selected
// 1..4 mip-level source. scale_x records the mip level here.
constexpr std::array<Mode2NearestPhase,8> MODE5_MIP_PHASES{{
    {4,128,5,7,1,1,0,0,0,0,32768,32768,{5,7,17,18},{5,7,17,18},{0,0},{65536,0},{0,65536},2},
    {1,27,797,596,2,2,1,2,1,2949120,16384,16384,{796,590,13,13},{796,590,4,10},{264472,-308002},{46340,46340},{-46340,46340},2},
    {128,0,0,5,3,3,0,1,2,-5898240,8192,8192,{-4,4,5,6},{0,4,1,6},{-57344,16383},{0,-65536},{65536,0},2},
    {0,128,3,2,4,4,1,0,0,-2949120,4096,4096,{1,2,4,4},{1,2,4,4},{-92681,92681},{46340,-46340},{46340,46340},2},
    {0,256,4,6,1,1,1,2,1,2949120,32768,32768,{2,-5,25,24},{2,0,25,19},{250899,-337959},{46340,46340},{-46340,46340},1},
    {2,256,-1,0,2,2,0,0,1,0,16384,16384,{-1,-1,9,10},{0,0,8,9},{65536,16384},{65536,0},{0,65536},1},
    {255,3,10,11,3,3,0,3,2,8847360,8192,8192,{7,5,7,8},{7,5,7,8},{441644,155406},{-46340,46340},{-46340,-46340},1},
    {192,85,799,599,4,4,1,1,1,0,4096,4096,{798,598,4,4},{798,598,2,2},{-61440,-61440},{65536,0},{0,65536},1}
}};

// Actual original 42E2D0/419A10 and 41D3D0 receipts for a generated
// 5x4 source. The row table is a source parameter, never a baked raster.
struct Mode5DeformPhase {
    int sf,mode,p,phase,amplitude,x,y,px,py,rotation,scale,filter;
    std::array<int32_t,4> rect,dest;
    std::array<int32_t,2> start,dx,dy;
    uint32_t virtual_width;
    int level=0;
    int mix=-1;
};
constexpr std::array<Mode5DeformPhase,12> MODE5_DEFORM_PHASES{{
    {2,4,128,0,32768,5,7,0,0,0,65536,0,{3,7,8,4},{3,7,8,4},{-65536,0},{65536,0},{0,65536},7},
    {2,1,27,1,32768,797,596,2,1,2949120,131072,1,{790,589,15,15},{790,589,10,11},{196607,-258850},{23170,23170},{-23170,23170},7},
    {2,128,0,2,65536,0,5,1,2,-5898240,65536,0,{-1,1,4,10},{0,1,3,10},{0,131071},{0,-65536},{65536,0},11},
    {2,0,128,3,32768,3,2,0,0,-2949120,131072,1,{-4,0,15,14},{0,0,11,14},{-50316,23170},{23170,-23170},{23170,23170},7},
    {1,0,256,0,32768,4,6,2,1,2949120,131072,1,{-3,-1,15,15},{0,0,12,14},{242948,-166168},{23170,23170},{-23170,23170},7},
    {1,2,256,1,65536,-1,0,0,1,0,65536,0,{-4,-1,10,4},{0,0,6,3},{262144,65536},{65536,0},{0,65536},11},
    {1,255,3,2,32768,10,11,3,2,8847360,65536,0,{6,8,8,8},{6,8,8,8},{586530,84731},{-46340,46340},{-46340,-46340},7},
    {1,192,85,3,65536,799,599,1,1,0,131072,1,{792,597,19,7},{792,597,8,3},{32768,0},{32768,0},{0,32768},11},
    {2,1,27,1,32768,5,7,0,0,0,32768,1,{3,7,8,4},{3,7,8,4},{-65536,0},{65536,0},{0,65536},7,1},
    {1,4,128,3,65536,799,598,2,1,2949120,32768,1,{796,593,9,10},{796,593,4,7},{354825,-337959},{46340,46340},{-46340,46340},11,1},
    {2,128,0,2,65536,-1,0,1,2,-5898240,16384,0,{-4,-3,5,9},{0,0,1,6},{212992,-32768},{0,-65536},{65536,0},11,2},
    {1,0,256,0,32768,10,11,3,2,8847360,16384,1,{6,6,8,8},{6,6,8,8},{531756,79108},{-46340,46340},{-46340,-46340},7,2}
}};
constexpr std::array<Mode5DeformPhase,8> MODE5_DUAL_PHASES{{
    {1,4,128,0,0,5,7,0,0,0,131072,0,{5,7,9,7},{5,7,9,7},{0,0},{32768,0},{0,32768},5,0,0},
    {1,1,27,0,0,797,596,2,1,2949120,131072,1,{792,591,11,11},{792,591,8,9},{131071,-166168},{23170,23170},{-23170,23170},5,0,1},
    {1,128,0,0,0,0,5,1,2,-5898240,65536,0,{-1,4,4,5},{0,4,3,5},{0,131072},{0,-65536},{65536,0},5,0,27},
    {1,0,256,0,0,3,2,0,0,-2949120,131072,1,{-2,2,11,10},{0,2,9,10},{-69511,69511},{23170,-23170},{23170,23170},5,0,128},
    {1,2,256,0,0,-1,0,0,1,0,32768,0,{-1,-1,5,4},{0,0,4,3},{65536,32768},{65536,0},{0,65536},5,1,255},
    {1,255,3,0,0,10,11,3,2,8847360,32768,0,{7,7,6,7},{7,7,6,7},{422690,111876},{-46340,46340},{-46340,-46340},5,1,256},
    {1,192,85,1,32768,799,599,1,1,0,131072,1,{794,597,14,7},{794,597,6,3},{-32768,0},{32768,0},{0,32768},7,0,64},
    {1,4,128,3,65536,799,598,2,1,2949120,32768,1,{796,593,9,10},{796,593,4,7},{354825,-337959},{46340,46340},{-46340,46340},11,1,192}
}};

void mode2_nearest_fixture(const fs::path& root,bool projected=false){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x001eb45a});
    call(0x90,0x40,{10});call(0x90,0x4c,{1,1});
    call(0x90,0x11,{12,3,2,2});call(0x90,0x13,{12,static_cast<int32_t>(0x80c80000u)});
    call(0x90,0x11,{13,1,2,2});call(0x90,0x13,{13,static_cast<int32_t>(0xff00c800u)});
    call(0x90,0x11,{14,1,2,2});call(0x90,0x13,{14,0x400000c8});
    // Actual script-visible raw copy into a single nonuniform source.
    call(0x90,0x18,{12,1,0,13,128,0});call(0x90,0x18,{12,2,0,14,128,0});
    call(0x90,0x11,{15,3,1,2});call(0x90,0x13,{15,static_cast<int32_t>(0xfe792bb5u)});
    call(0x90,0x18,{12,0,1,15,128,0});
    // Independently authored native RGB bitmap: unused source alpha is
    // not coverage until the native transformed ARGB promotion.
    call(0x90,0x11,{16,3,2,1});call(0x90,0x13,{16,0x00c80000});
    call(0x90,0x11,{17,1,2,1});call(0x90,0x13,{17,0x0000c800});
    call(0x90,0x11,{18,1,2,1});call(0x90,0x13,{18,0x000000c8});
    call(0x90,0x18,{16,1,0,17,128,0});call(0x90,0x18,{16,2,0,18,128,0});
    call(0x90,0x11,{19,3,1,1});call(0x90,0x13,{19,0x00792bb5});call(0x90,0x18,{16,0,1,19,128,0});
    constexpr int32_t sprite=std::numeric_limits<int32_t>::min();
    call(0x90,0x50);
    auto first=true;
    for(size_t index=0;index<MODE2_NEAREST_PHASES.size();++index){
        if(projected&&std::find(MODE5_RAW_PHASES.begin(),MODE5_RAW_PHASES.end(),index)==MODE5_RAW_PHASES.end())continue;
        const auto& phase=MODE2_NEAREST_PHASES[index];
        const auto sx=phase.fixed_x?phase.fixed_x:phase.scale_x*65536;
        const auto sy=phase.fixed_y?phase.fixed_y:phase.scale_y*65536;
        const auto bitmap=phase.source_format==1?16:12;
        if(projected){
            assert(sx==sy&&sx>=65536&&(sx%65536)==0);
            const int32_t scale=sx/65536;
            // The actual constructor projects the 16.16 vector around
            // the 800x600 centre; z=-640*(scale-1) yields exact scale.
            const int32_t x=(phase.x-400)*65536/scale,y=(phase.y-300)*65536/scale,z=-640*65536*(scale-1);
            if(first)call(0x90,0x5c,{x,y,z,bitmap,-1,0,0,phase.pivot_x,phase.pivot_y,phase.rotation,640,1,phase.raster,phase.raw,phase.p,300});
            else call(0x90,0x5c,{sprite,x,y,z,bitmap,-1,0,0,phase.pivot_x,phase.pivot_y,phase.rotation,640,1,phase.raster,phase.raw,phase.p,300});
        }else if(first)call(0x90,0x59,{phase.x,phase.y,bitmap,phase.pivot_x,phase.pivot_y,phase.rotation,sx,sy,phase.raster,phase.raw,phase.p,300});
        else call(0x90,0x59,{sprite,phase.x,phase.y,bitmap,phase.pivot_x,phase.pivot_y,phase.rotation,sx,sy,phase.raster,phase.raw,phase.p,300});
        first=false;call(0x90,0x54,{sprite,1});wait();
    }
    if(projected){
        for(const auto& phase:MODE5_FRACTION_PHASES){
            const auto bitmap=phase.source_format==1?16:12;
            call(0x90,0x5c,{sprite,phase.x,phase.y,-640*65536,bitmap,-1,0,0,phase.pivot_x,phase.pivot_y,phase.rotation,640,1,phase.raster,phase.raw,phase.p,300});
            call(0x90,0x54,{sprite,1});wait();
        }
        bp.push_back(0x17);write_bp_archive(root,bp,nullptr);return;
    }
    // Keep the same authentic Sprite across native property events,
    // including writes which are pending until the next rebuild, and a
    // rebuild whose 1x1 raster is refused without replacing applied state.
    call(0x90,0x59,{sprite,5,6,12,0,0,0,131072,131072,1,4,128,300});call(0x90,0x54,{sprite,1});wait();
    call(0x90,0x38,{sprite,0x40,1,1});wait();
    call(0x90,0x38,{sprite,0x41,2949120,0});wait();
    call(0x90,0x38,{sprite,0x80,32768,-32768});wait();
    call(0x90,0x38,{sprite,0x81,5898240,32768});call(0x90,0x38,{sprite,0x82,32768,-16384});call(0x90,0x38,{sprite,0x8f,2,0});wait();
    call(0x90,0x35,{sprite,64});wait();
    call(0x90,0x35,{sprite,128});wait();
    call(0x90,0x38,{sprite,0x42,98304,0});wait();
    call(0x90,0x38,{sprite,0x42,98304,131072});wait();
    for(auto property:{0x40,0x80,0x81,0x82,0x8f,0x41})call(0x90,0x38,{sprite,property,0,0});
    wait();
    call(0x90,0x38,{sprite,0x42,0,0});wait();
    call(0x90,0x38,{sprite,0x42,65536,65536});wait();
    call(0x90,0x33,{sprite,0,0});wait();
    call(0x90,0x38,{sprite,0x80,65536,-32768});
    call(0x90,0x59,{sprite,6,2,12,2,-1,-1966080,98304,163840,1,4,128,300});call(0x90,0x54,{sprite,1});wait();
    call(0x90,0x35,{sprite,256});wait();
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);
}

void mode5_mip_fixture(const fs::path& root){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x001eb45a});call(0x90,0x40,{10});call(0x90,0x4c,{1,1});
    // Actual authored raw bitmap, including every odd edge and byte lane.
    for(const int32_t sf:{1,2}){
        const auto bitmap=sf==1?16:12,tile=sf==1?17:13;
        call(0x90,0x11,{bitmap,33,35,sf});call(0x90,0x11,{tile,1,1,sf});
        for(int32_t y=0;y<35;++y)for(int32_t x=0;x<33;++x){
            const uint32_t color=(((x*9+y*2+4)&255u)<<24)|(((x*17+y*3+1)&255u)<<16)|(((x*5+y*13+2)&255u)<<8)|((x*7+y*11+3)&255u);
            call(0x90,0x13,{tile,static_cast<int32_t>(color)});call(0x90,0x18,{bitmap,x,y,tile,128,0});
        }
    }
    constexpr int32_t sprite=std::numeric_limits<int32_t>::min();
    call(0x90,0x50);bool first=true;
    for(const auto& phase:MODE5_MIP_PHASES){
        const auto bitmap=phase.source_format==1?16:12;
        const int32_t x=(phase.x-400)*65536,y=(phase.y-300)*65536,z=64*65536*((1<<phase.scale_x)-1);
        if(first)call(0x90,0x5c,{x,y,z,bitmap,-1,0,0,phase.pivot_x,phase.pivot_y,phase.rotation,64,0,phase.raster,phase.raw,phase.p,300});
        else call(0x90,0x5c,{sprite,x,y,z,bitmap,-1,0,0,phase.pivot_x,phase.pivot_y,phase.rotation,64,0,phase.raster,phase.raw,phase.p,300});
        first=false;call(0x90,0x54,{sprite,1});call(0x80,0x5f);call(0x80,0x5f);
    }
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);
}

void write_bgi_version_resource(const fs::path& root,uint16_t build,uint16_t compatibility);

template<size_t N> void mode5_virtual_fixture(const fs::path& root,const std::array<Mode5DeformPhase,N>& phases,bool dual,bool argb=false,bool filtered=false){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    if(argb)call(0x80,0x60,{2,0,0});
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x001eb45a});call(0x90,0x40,{10});call(0x90,0x4c,{1,1});
    for(const int32_t sf:{1,2})for(int level=0;level<=2;++level)for(int role=0;role<(dual?2:1);++role){
        if(dual&&(sf!=(argb?2:1)||level>1))continue;
        const auto bitmap=(sf==1?16:12)+level*8+role*64,tile=bitmap+1;
        const auto w=(4<<level)+1,h=(3<<level)+1;
        call(0x90,0x11,{bitmap,w,h,sf});call(0x90,0x11,{tile,1,1,sf});
        for(int32_t y=0;y<h;++y)for(int32_t x=0;x<w;++x){
            const uint32_t color=role?(((255-x*7-y*3)&255u)<<24)|(((190-x*9+y*3)&255u)<<16)|(((31+x*7-y*4)&255u)<<8)|((220-x*13-y*5)&255u):
                (((x*9+y*2+4)&255u)<<24)|(((x*17+y*3+1)&255u)<<16)|(((x*5+y*13+2)&255u)<<8)|((x*7+y*11+3)&255u);
            call(0x90,0x13,{tile,static_cast<int32_t>(color)});call(0x90,0x18,{bitmap,x,y,tile,128,0});
        }
    }
    constexpr int32_t sprite=std::numeric_limits<int32_t>::min();
    call(0x90,0x50);bool first=true;size_t phase_index=0;
    for(const auto& q:phases){
        const auto bitmap=((argb?2:q.sf)==1?16:12)+q.level*8;
        const auto x=(q.x-400)*65536,y=(q.y-300)*65536,z=q.level>0?640*65536*((1<<q.level)-1):(q.scale==131072?-640*65536:0);
        const int32_t secondary=dual?bitmap+64:-1,mix=dual?q.mix:0,param=dual?3:0;
        const int raw=filtered?(phase_index%3==0?1:phase_index%3==1?0:0x20):q.mode;
        const int parameter=filtered?(phase_index==3?256:27):q.p;
        if(first)call(0x90,0x5c,{x,y,z,bitmap,secondary,mix,param,q.px,q.py,q.rotation,640,0,q.filter,raw,parameter,300});
        else call(0x90,0x5c,{sprite,x,y,z,bitmap,secondary,mix,param,q.px,q.py,q.rotation,640,0,q.filter,raw,parameter,300});
        if(filtered){
            constexpr std::array<uint32_t,5> strength{256,128,127,255,129};
            constexpr std::array<uint32_t,5> color{0xef3801,0x13f1ce,0,0x19c07f,0x80f00419};
            if(phase_index>=1&&phase_index<=5){const auto j=phase_index-1;
                call(0x90,0x38,{sprite,0x11,static_cast<int32_t>((strength[j]<<16)|((j+1)<<8)|j),static_cast<int32_t>(color[j])});}
            if(phase_index==7)for(int slot=0;slot<5;++slot)call(0x90,0x38,{sprite,0x11,slot,0});
        }
        ++phase_index;
        first=false;
        // Native 0x60 stores pending row parameters; 0x41 applies them
        // via the original projected rebuild, not a test-only renderer.
        call(0x90,0x38,{sprite,0x60,(4<<(16+q.level))|(q.phase<<q.level),q.amplitude});
        call(0x90,0x38,{sprite,0x41,q.rotation,0});
        call(0x90,0x54,{sprite,1});call(0x80,0x5f);call(0x80,0x5f);
    }
    if(filtered){
        // The current raw final LUT saturates alpha254/255 globally,
        // even beside partial alpha. This actual mixed pair cannot be
        // qualified by the earlier low-alpha dual/filter cases alone.
        for(int i=0;i<20;++i){
            constexpr std::array<uint32_t,5> alpha{255,127,254,1,255};
            const uint32_t color=(alpha[i%5]<<24)|(uint32_t(20+i*9)<<16)|(uint32_t(180-i*5)<<8)|uint32_t(200-i*7);
            call(0x90,0x13,{13,static_cast<int32_t>(color)});call(0x90,0x18,{12,i%5,i/5,13,128,0});
        }
        const auto configure=[&](int raw,int p){call(0x90,0x5c,{sprite,-400*65536,(7-300)*65536,-640*65536,12,76,0,3,0,0,0,640,0,0,raw,p,300});
            call(0x90,0x38,{sprite,0x60,0,0});call(0x90,0x38,{sprite,0x41,0,0});call(0x90,0x54,{sprite,1});};
        configure(0,0);call(0x90,0x38,{sprite,0x11,1<<8,0x010203});call(0x80,0x5f);call(0x80,0x5f);
        configure(1,1);call(0x80,0x5f);call(0x80,0x5f);
        configure(0,0);call(0x90,0x38,{sprite,0x11,0,0});call(0x80,0x5f);call(0x80,0x5f);
    }
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);if(argb)write_bgi_version_resource(root,2,72);
}

void mode5_deform_fixture(const fs::path& root){mode5_virtual_fixture(root,MODE5_DEFORM_PHASES,false);}
void mode5_dual_fixture(const fs::path& root,bool argb=false,bool filtered=false){mode5_virtual_fixture(root,MODE5_DUAL_PHASES,true,argb,filtered);}

constexpr std::array<std::array<int32_t,4>,11> SPRITE_MASK_PHASES{{
    {0,27,1,27},{7,128,0,128},{31,0,0x20,0},{15,1,0x80,0},{31,0,0x80,0},{6,255,0x80,0},{0,256,0x80,0},{6,0,0xff,0},{31,1,0xff,0},{6,128,0xff,3},{6,128,2,256}
}};
constexpr std::array<uint8_t,6> SPRITE_MASK_VALUES{1,27,128,254,63,255};
constexpr std::array<uint32_t,6> SPRITE_MASK_SOURCE{0xc8dc1950u,0xff0adcc8u,0x01c828fau,0x80055ac8u,0xfe325a0au,0x00645a3cu};

void sprite_mask_fixture(const fs::path& root){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x001eb45a});call(0x90,0x40,{10});call(0x90,0x4c,{1,1});
    for(int32_t sf:{1,2}){
        const auto bitmap=sf==1?16:12,tile=bitmap+1;
        call(0x90,0x11,{bitmap,3,2,sf});call(0x90,0x11,{tile,1,1,sf});
        for(int32_t i=0;i<6;++i){call(0x90,0x13,{tile,static_cast<int32_t>(SPRITE_MASK_SOURCE.at(static_cast<size_t>(i)))});call(0x90,0x18,{bitmap,i%3,i/3,tile,128,0});}
    }
    constexpr int32_t sprite=std::numeric_limits<int32_t>::min();
    call(0x90,0x50);bool first=true;
    for(int32_t sf:{1,2})for(const auto& q:SPRITE_MASK_PHASES){
        const auto bitmap=sf==1?16:12;
        call(0x90,0x11,{20,3,2,3});call(0x90,0x11,{21,1,1,3});
        for(int32_t i=0;i<6;++i){call(0x90,0x13,{21,SPRITE_MASK_VALUES.at(static_cast<size_t>(i))});call(0x90,0x18,{20,i%3,i/3,21,128,0});}
        if(first)call(0x90,0x5a,{-1,0,bitmap,20,q[0],q[1],q[2],q[3],300});
        else call(0x90,0x5a,{sprite,-1,0,bitmap,20,q[0],q[1],q[2],q[3],300});
        first=false;
        // Mutate the original descriptor after configuration. The Sprite
        // retains the original mask allocation even though the source changed.
        call(0x90,0x13,{20,255});call(0x90,0x54,{sprite,1});
        call(0x80,0x5f);call(0x80,0x5f);
    }
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);
}

// Current original mask temporary plus in-place property11 and final raw router.
void sprite_mask_current_filter_fixture(const fs::path& root,int variant=0){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    call(0x80,0x60,{2,0,0});
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x001eb45a});call(0x90,0x40,{10});call(0x90,0x4c,{1,1});
    for(int32_t sf:{1,2}){
        const auto bitmap=sf==1?16:12,tile=bitmap+1;
        call(0x90,0x11,{bitmap,3,2,sf});call(0x90,0x11,{tile,1,1,sf});
        for(int32_t i=0;i<6;++i){call(0x90,0x13,{tile,static_cast<int32_t>(SPRITE_MASK_SOURCE.at(static_cast<size_t>(i)))});call(0x90,0x18,{bitmap,i%3,i/3,tile,128,0});}
    }
    constexpr int32_t sprite=std::numeric_limits<int32_t>::min();
    call(0x90,0x50);
    const auto filter=[&](int slot,int kind,uint32_t strength,uint32_t color){
        call(0x90,0x38,{sprite,0x11,static_cast<int32_t>((strength<<16)|(uint32_t(kind)<<8)|uint32_t(slot)),static_cast<int32_t>(color)});
    };
    filter(0,1,256,0xef3801);filter(1,3,127,0);filter(2,5,129,0x80f00419);
    constexpr std::array<int32_t,25> raw_modes{1,0,0x20,2,3,4,5,6,7,8,9,0x21,0x22,0x23,0x24,0x25,0x26,0x27,0x40,0x41,0x80,0xc0,0xc1,0xf0,0xff};
    constexpr std::array<int32_t,5> thresholds{128,1,27,255,0};
    constexpr std::array<int32_t,5> parameters{27,128,0,255,1};
    for(int32_t sf:{1,2})for(size_t i=0;i<raw_modes.size();++i){
        const auto bitmap=sf==1?16:12;
        call(0x90,0x11,{20,3,2,3});call(0x90,0x11,{21,1,1,3});
        for(int32_t j=0;j<6;++j){call(0x90,0x13,{21,SPRITE_MASK_VALUES.at(static_cast<size_t>(j))});call(0x90,0x18,{20,j%3,j/3,21,128,0});}
        const auto mode=raw_modes[i],p=mode==0xff?3:(mode==0xc1?128:parameters[i%5]);
        call(0x90,0x5a,{sprite,i%2==0?-1:7,2,bitmap,20,static_cast<int32_t>(i%2==0?31:2),variant==2?256:thresholds[i%5],mode,p,300});
        call(0x90,0x13,{20,255});call(0x90,0x54,{sprite,1});wait();
        if(variant!=0){bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,variant==1?3:2,72);return;}
    }
    // A live mask threshold/filter-only change, then actual plain endpoint.
    call(0x90,0x35,{sprite,128});wait();
    filter(1,4,257,0x7f0102);wait();
    call(0x90,0x35,{sprite,256});wait();
    // Clear only the active filters while retaining the original mask state.
    for(int slot=0;slot<3;++slot)filter(slot,0,0,0);
    wait();
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,2,72);
}

constexpr std::array<std::array<int32_t,4>,6> SPRITE_VECTOR_PHASES{{
    {0,0,256,0},{0,1,128,1},{1,0,256,0},{2,1,128,1},{3,0,27,0},{3,1,256,1}
}};
void sprite_vector_fixture(const fs::path& root){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x001eb45a});call(0x90,0x40,{10});call(0x90,0x4c,{1,1});
    for(int32_t sf:{1,2}){
        const auto bitmap=sf==1?16:12,tile=bitmap+1;
        call(0x90,0x11,{bitmap,5,3,sf});call(0x90,0x11,{tile,1,1,sf});
        for(int32_t i=0;i<15;++i){
            const uint32_t color=(uint32_t(20+13*i)<<24)|(uint32_t(17*i+1)<<16)|(uint32_t(200-7*i)<<8)|uint32_t(3+11*i);
            call(0x90,0x13,{tile,static_cast<int32_t>(color)});call(0x90,0x18,{bitmap,i%5,i/5,tile,128,0});
        }
    }
    call(0x90,0x11,{20,5,3,6});call(0x92,0x00,{0,4,6,1,2});call(0x92,0x11,{20,0});
    constexpr int32_t sprite=std::numeric_limits<int32_t>::min();
    call(0x90,0x50);bool first=true;
    for(int32_t sf:{1,2}){
        const auto bitmap=sf==1?16:12;
        if(first)call(0x90,0x5b,{-1,0,bitmap,20,5,0,256,128,300});
        else {
            call(0x92,0x11,{20,0});
            call(0x90,0x5b,{sprite,-1,0,bitmap,20,5,0,256,128,300});
        }
        first=false;int32_t mode=0;
        for(const auto& q:SPRITE_VECTOR_PHASES){
            if(mode!=q[0])call(0x92,0x11,{20,q[0]});
            mode=q[0];
            call(0x91,0x0a,{static_cast<int32_t>(0x80111600u),q[1]});
            call(0x90,0x38,{sprite,0x100,q[2],q[3]});
            call(0x90,0x54,{sprite,1});call(0x80,0x5f);call(0x80,0x5f);
        }
    }
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);
}

// Exact current Sprite mode4 ignores property11 and uses same-format
// vector intermediate before the native raw1 opacity callback.
void sprite_vector_current_fixture(const fs::path& root,int variant=0){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    call(0x80,0x60,{2,0,0});
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x001eb45a});call(0x90,0x40,{10});call(0x90,0x4c,{1,1});
    for(int32_t sf:{1,2}){
        const auto bitmap=sf==1?16:12,tile=bitmap+1;
        call(0x90,0x11,{bitmap,5,3,sf});call(0x90,0x11,{tile,1,1,sf});
        constexpr std::array<uint32_t,5> alpha{0,254,255,1,127};
        for(int32_t i=0;i<15;++i){
            const uint32_t color=(alpha.at(static_cast<size_t>(i)%5)<<24)|(uint32_t(17*i+1)<<16)|(uint32_t(200-7*i)<<8)|uint32_t(3+11*i);
            call(0x90,0x13,{tile,static_cast<int32_t>(color)});call(0x90,0x18,{bitmap,i%5,i/5,tile,128,0});
        }
    }
    call(0x90,0x11,{20,5,3,6});call(0x92,0x00,{0,4,6,1,2});call(0x92,0x11,{20,0});
    constexpr int32_t sprite=std::numeric_limits<int32_t>::min();call(0x90,0x50);
    const auto filter=[&](int slot,int kind,uint32_t strength,uint32_t color){
        call(0x90,0x38,{sprite,0x11,static_cast<int32_t>((strength<<16)|(uint32_t(kind)<<8)|uint32_t(slot)),static_cast<int32_t>(color)});
    };
    filter(0,1,256,0xef3801);filter(1,5,129,0x80f00419);
    constexpr std::array<std::array<int32_t,5>,7> stages{{
        {0,1,0,0,0},{0,0,256,0,1},{1,1,128,1,27},{2,0,256,0,128},
        {3,1,27,1,255},{3,0,256,1,0},{2,1,256,0,128}
    }};
    for(int32_t sf:{1,2}){
        const auto bitmap=sf==1?16:12;
        for(size_t i=0;i<stages.size();++i){
            const auto& q=stages[i];call(0x92,0x11,{20,q[0]});
            call(0x90,0x5b,{sprite,i%2==0?-1:7,2,bitmap,20,5,0,256,q[4],300});
            call(0x91,0x0a,{static_cast<int32_t>(0x80111600u),q[1]});
            call(0x90,0x38,{sprite,0x100,q[2],q[3]});call(0x90,0x54,{sprite,1});wait();
            if(variant!=0){bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,3,72);return;}
            if(sf==1&&i==0){filter(1,3,127,0);wait();} // property11-only must not change pixels
        }
    }
    for(int slot=0;slot<2;++slot)filter(slot,0,0,0);
    wait(); // ignored filter clear
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,2,72);
}

// Actual main-display BackMsc. Both selected bitmap generations and
// native mosaic style0/1, both endpoint copies, alias and sentinels.
constexpr std::array<std::array<uint8_t,3>,12> BACKMSC_COLORS{{
    {255,253,199},{17,211,93},{90,3,241},{255,35,99},
    {7,150,64},{201,120,5},{111,111,199},{251,19,37},
    {11,239,201},{61,79,200},{230,125,27},{4,93,117}
}};
void backmsc_fixture(const fs::path& root){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    const auto configure=[&](int32_t back,int32_t style,int32_t level,int32_t linked){call(0x90,0x4a,{10,back,style,level,linked});};
    call(0x90,0x11,{10,800,600,1});call(0x90,0x11,{11,800,600,1});
    call(0x90,0x11,{12,200,200,1});call(0x90,0x11,{13,800,600,1});call(0x90,0x13,{13,0x0050b432});
    for(size_t i=0;i<BACKMSC_COLORS.size();++i){
        const auto& rgb=BACKMSC_COLORS[i];
        const uint32_t color=0x99000000u|(uint32_t(rgb[0])<<16)|(uint32_t(rgb[1])<<8)|uint32_t(rgb[2]);
        call(0x90,0x13,{12,static_cast<int32_t>(color)});
        call(0x90,0x18,{10,static_cast<int32_t>(i%4)*200,static_cast<int32_t>(i/4)*200,12,128,0});
        const auto j=11-i;
        call(0x90,0x18,{11,static_cast<int32_t>(j%4)*200,static_cast<int32_t>(j/4)*200,12,128,0});
    }
    call(0x90,0x50);call(0x90,0x56,{0,0,13,128,0,10});call(0x90,0x54,{std::numeric_limits<int32_t>::min(),1});
    call(0x90,0x09,{100});configure(11,0,0,0);call(0x90,0x4c,{1,1});wait();
    call(0x90,0x32,{0,31});wait();call(0x90,0x32,{0,256});wait();
    configure(11,1,31,0);wait();call(0x90,0x32,{0,255});wait();call(0x90,0x32,{0,256});wait();
    configure(11,0,27,1);wait();configure(11,1,128,1);wait();configure(10,1,255,1);wait();
    configure(0x7000,1,64,1);wait();configure(0x7001,1,64,1);wait();
    configure(11,0,256,1);wait();configure(11,1,27,1);wait();
    call(0x90,0x11,{11,800,600,1});call(0x90,0x13,{11,0x00dcaa0a});wait(); // stale secondary skips only back
    configure(11,1,27,1);wait();configure(11,1,27,0);wait();
    call(0x90,0x11,{11,800,600,1});call(0x90,0x13,{11,0x000b2233});wait(); // quiet unlinked secondary
    call(0x90,0x4c,{1,0});wait(); // inactive black
    call(0x90,0x4c,{0,1});wait(); // draw disabled lower sprite
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x0014a050});call(0x90,0x4c,{1,1});wait(); // stale primary black
    configure(11,0,0,0);wait(); // new primary generation
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);
}

// Actual BackS four source roles. The raw full tiles survive ordinary
// clipping; source generation and seam changes remain independent.
constexpr std::array<uint8_t,3> backs_color(int32_t role,int32_t tile){
    return {static_cast<uint8_t>(17+role*41+tile*11),static_cast<uint8_t>(211-role*29+tile*23),static_cast<uint8_t>(31+role*19+tile*37)};
}
void backs_fixture(const fs::path& root){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    const auto configure=[&](int32_t b,int32_t x,int32_t y){call(0x90,0x42,{10,b,12,13,x,y});};
    call(0x90,0x11,{20,400,300,1});
    for(int32_t role=0;role<4;++role){
        call(0x90,0x11,{10+role,800,600,1});
        for(int32_t tile=0;tile<4;++tile){
            const auto rgb=backs_color(role,tile);
            call(0x90,0x13,{20,static_cast<int32_t>(uint32_t(rgb[0])<<16|uint32_t(rgb[1])<<8|uint32_t(rgb[2]))});
            call(0x90,0x18,{10+role,(tile%2)*400,(tile/2)*300,20,128,0});
        }
    }
    call(0x90,0x11,{21,800,600,1});call(0x90,0x13,{21,0x0050b432});
    call(0x90,0x50);call(0x90,0x56,{0,0,21,128,0,10});call(0x90,0x54,{std::numeric_limits<int32_t>::min(),1});
    call(0x90,0x09,{100});configure(11,0,0);call(0x90,0x4c,{1,1});wait();
    call(0x90,0x38,{0,0,321,211});wait();call(0x90,0x38,{0,0,800,600});wait();
    configure(10,321,211);wait();call(0x90,0x13,{10,0x00997755});wait();
    configure(11,0,0);wait();call(0x90,0x11,{13,800,600,1});call(0x90,0x13,{13,0x005e17be});wait();
    configure(11,800,600);wait();call(0x90,0x4c,{1,0});wait();call(0x90,0x4c,{0,1});wait();
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);
}

// BackML: ordered raw source roles and literal virtual temporary. Tiny
// front bitmap makes out-of-bounds nearest/Q4 taps observable on full target.
constexpr std::array<std::array<int32_t,4>,12> BACKML_PHASES{{
    {0,0,0,65536},{1,128,0,65536},{0x20,27,0,65536},{1,256,0,65536},
    {2,128,0,65536},{5,27,0,65536},{0x80,0,0,65536},{0xc1,128,0,65536},
    {0xf0,128,0,65536},{0xf0,256,0,65536},{1,128,1,32768},{2,128,1,32768}
}};
void backml_fixture(const fs::path& root){
    Bytes bp;
    const auto push=[&](int32_t v){
        if(v>=-128&&v<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(v)});
        else if(v>=-32768&&v<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(v),static_cast<uint8_t>(static_cast<uint32_t>(v)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(v)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto v:args)push(v);
        bp.insert(bp.end(),{group,op});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x0064503c});
    call(0x90,0x11,{11,3,2,1});call(0x90,0x13,{11,0x00c8640a});
    call(0x90,0x4c,{1,1});call(0x91,0x40,{0,0,10,0,0,0,65536,65536,0});
    call(0x91,0x45,{0,64});call(0x91,0x46,{1,11,0,0});call(0x91,0x42,{1,1});
    for(const auto& q:BACKML_PHASES){
        call(0x91,0x43,{1,q[3],0});call(0x91,0x47,{1,0,65536,65536,q[2]});
        call(0x91,0x44,{1,q[0]});call(0x91,0x45,{1,q[1]});wait();
    }
    // Same key but two ordered roles; reallocation invalidates both.
    call(0x91,0x46,{1,10,0,0});call(0x91,0x43,{1,0,0});
    call(0x91,0x47,{1,0,65536,65536,0});call(0x91,0x44,{1,1});call(0x91,0x45,{1,27});wait();
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x0044aa11});wait();
    // Only layer one is rebound. Native missing base clears then draws it.
    call(0x91,0x46,{1,11,0,0});call(0x91,0x44,{1,2});call(0x91,0x45,{1,128});wait();
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);
}

// Same native BackML direct selector with format2 source. The fully
// covered fast crop and scaled LUT deliberately produce different p0 images.
constexpr std::array<std::array<int32_t,6>,12> BACKML_ARGB_PHASES{{
    {11,0,0,0,0,65536},{11,1,1,0,0,65536},{11,0x20,27,0,0,65536},
    {11,1,128,0,0,65536},{11,1,255,0,0,65536},{11,1,256,0,0,65536},
    {13,1,0,0,65536,65536},{13,0x20,27,0,65536,65536},
    {13,1,0,1,32768,65536},{13,1,128,1,32768,65536},
    {11,0,0,1,0,65536},{11,1,0,0,0,65535}
}};
void backml_argb_fixture(const fs::path& root){
    Bytes bp;
    const auto push=[&](int32_t v){
        if(v>=-128&&v<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(v)});
        else if(v>=-32768&&v<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(v),static_cast<uint8_t>(static_cast<uint32_t>(v)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(v)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto v:args)push(v);
        bp.insert(bp.end(),{group,op});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x0064503c});
    call(0x90,0x11,{11,800,600,2});call(0x90,0x13,{11,static_cast<int32_t>(0x80c86428u)});
    call(0x90,0x11,{12,1,600,2});
    constexpr std::array<uint32_t,4> full_alpha{255,254,127,255};
    for(int x=0;x<4;++x){
        call(0x90,0x13,{12,static_cast<int32_t>((full_alpha.at(x)<<24)|0x00c86428u)});
        call(0x90,0x18,{11,x,0,12,128,0});
    }
    call(0x90,0x11,{13,3,2,2});call(0x90,0x11,{14,1,1,2});
    constexpr std::array<uint32_t,6> small_alpha{254,255,128,27,0,1};
    for(int i=0;i<6;++i){
        call(0x90,0x13,{14,static_cast<int32_t>((small_alpha.at(i)<<24)|0x00c86428u)});
        call(0x90,0x18,{13,i%3,i/3,14,128,0});
    }
    call(0x90,0x4c,{1,1});call(0x91,0x40,{0,0,10,0,0,0,65536,65536,0});
    call(0x91,0x42,{1,1});
    int prior=-1;size_t phase=0;
    for(const auto& q:BACKML_ARGB_PHASES){
        if(prior!=q[0]){call(0x91,0x46,{1,q[0],0,0});prior=q[0];}
        call(0x91,0x43,{1,q[4],0});call(0x91,0x47,{1,phase==10?360*65536:0,q[5],65536,q[3]});
        call(0x91,0x44,{1,q[1]});call(0x91,0x45,{1,q[2]});wait();++phase;
    }
    call(0x90,0x11,{11,800,600,2});call(0x90,0x13,{11,0x00112233});wait();
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);
}

// A data-only authored PE resource. No executed native code or game
// executable is needed to exercise the production bounded version parser.
void write_bgi_version_resource(const fs::path& root,uint16_t build,uint16_t compatibility){
    const auto word=[](Bytes& b,size_t pos,uint16_t v){assert(pos+2<=b.size());b[pos]=static_cast<uint8_t>(v);b[pos+1]=static_cast<uint8_t>(v>>8);};
    const auto wide=[](std::string_view v){Bytes b;for(const char ch:v)b.insert(b.end(),{static_cast<uint8_t>(ch),0});b.insert(b.end(),{0,0});return b;};
    const auto align=[](Bytes& b){while(b.size()%4)b.push_back(0);};
    const auto block=[&](std::string_view key,const Bytes& value,uint16_t length,uint16_t type,const std::vector<Bytes>& children={}){
        Bytes b(6);const auto k=wide(key);b.insert(b.end(),k.begin(),k.end());align(b);
        b.insert(b.end(),value.begin(),value.end());
        for(const auto& child:children){align(b);b.insert(b.end(),child.begin(),child.end());}
        assert(b.size()<=65535);word(b,0,static_cast<uint16_t>(b.size()));word(b,2,length);word(b,4,type);return b;
    };
    const auto name=wide("Ethornell");
    const auto version=wide("Version : 1.656."+std::to_string(build)+" - Compatibility : 1."+std::to_string(compatibility));
    const auto strings=block("StringFileInfo",{},0,1,{block("040904B0",{},0,1,{
        block("InternalName",name,static_cast<uint16_t>(name.size()/2),1),
        block("FileVersion",version,static_cast<uint16_t>(version.size()/2),1)})});
    const auto translation=block("VarFileInfo",{},0,1,{block("Translation",Bytes{9,4,0xb0,4},4,0)});
    Bytes fixed(52);u32(fixed,0,0xfeef04bd);u32(fixed,4,0x10000);u32(fixed,8,0x00010290);u32(fixed,12,uint32_t(build)<<16);
    u32(fixed,16,0x00010290);u32(fixed,20,uint32_t(build)<<16);u32(fixed,24,0x3f);u32(fixed,32,0x40004);u32(fixed,36,1);
    const Bytes info=block("VS_VERSION_INFO",fixed,52,0,{strings,translation});
    Bytes pe(2048);pe[0]='M';pe[1]='Z';u32(pe,0x3c,0x80);
    pe[0x80]='P';pe[0x81]='E';word(pe,0x84,0x14c);word(pe,0x86,1);word(pe,0x94,224);word(pe,0x96,0x102);
    constexpr size_t opt=0x98;word(pe,opt,0x10b);u32(pe,opt+8,1536);u32(pe,opt+28,0x400000);
    u32(pe,opt+32,0x1000);u32(pe,opt+36,0x200);word(pe,opt+40,4);word(pe,opt+48,4);
    u32(pe,opt+56,0x2000);u32(pe,opt+60,0x200);word(pe,opt+68,2);
    u32(pe,opt+72,0x100000);u32(pe,opt+76,0x1000);u32(pe,opt+80,0x100000);u32(pe,opt+84,0x1000);
    u32(pe,opt+92,16);u32(pe,opt+112,0x1000);u32(pe,opt+116,static_cast<uint32_t>(88+info.size()));
    constexpr size_t section=opt+224,raw=512;
    const std::string_view resource=".rsrc";std::copy(resource.begin(),resource.end(),pe.begin()+section);
    u32(pe,section+8,static_cast<uint32_t>(88+info.size()));u32(pe,section+12,0x1000);u32(pe,section+16,1536);
    u32(pe,section+20,raw);u32(pe,section+36,0x40000040);
    word(pe,raw+14,1);u32(pe,raw+16,16);u32(pe,raw+20,0x80000018);
    word(pe,raw+24+14,1);u32(pe,raw+40,1);u32(pe,raw+44,0x80000030);
    word(pe,raw+48+14,1);u32(pe,raw+64,1033);u32(pe,raw+68,72);
    u32(pe,raw+72,0x1000+88);u32(pe,raw+76,static_cast<uint32_t>(info.size()));u32(pe,raw+80,1200);
    assert(raw+88+info.size()<=pe.size());std::copy(info.begin(),info.end(),pe.begin()+raw+88);
    write(root/"fixture.exe",pe);
    const std::string_view config="[game]\napi-set = \"amachoco\"\n";
    write(root/"config.toml",Bytes(config.begin(),config.end()));
}

// Actual plain ARGB2 property11 writes an independent first-slot bitmap,
// then filters it in place. Unknown first-slot scratch behavior refuses.
void plain_filter_fixture(const fs::path& root,int variant=0,bool raw_matrix=false,bool transformed=false){
    Bytes bp;
    const auto push=[&](int32_t v){
        if(v>=-128&&v<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(v)});
        else if(v>=-32768&&v<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(v),static_cast<uint8_t>(static_cast<uint32_t>(v)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(v)>>(8*i)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto v:args)push(v);
        bp.insert(bp.end(),{group,op});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    call(0x80,0x60,{2,0,0});
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x0064503c});call(0x90,0x40,{10});call(0x90,0x4c,{1,1});
    for(int fmt:{1,2}){
        const int bitmap=10+fmt,tile=13;
        call(0x90,0x11,{bitmap,3,2,fmt});call(0x90,0x11,{tile,1,1,fmt});
        const std::array<uint32_t,6> alpha{0,0,1,127,254,255};
        for(int i=0;i<6;++i){
            const uint32_t color=(fmt==2?alpha.at(static_cast<size_t>(i))<<24:0u)
                |uint32_t((17*i+5)&255)<<16|uint32_t((201-5*i)&255)<<8|uint32_t((11*i+3)&255);
            call(0x90,0x13,{tile,static_cast<int32_t>(color)});call(0x90,0x18,{bitmap,i%3,i/3,tile,128,0});
        }
    }
    call(0x90,0x50);constexpr int32_t sprite=std::numeric_limits<int32_t>::min();
    const auto filter=[&](int slot,int kind,uint32_t strength,uint32_t color){
        call(0x90,0x38,{sprite,0x11,static_cast<int32_t>((strength<<16)|(uint32_t(kind)<<8)|uint32_t(slot)),static_cast<int32_t>(color)});
    };
    if(raw_matrix){
        constexpr std::array<int,28> selectors{2,0,1,0x20,3,4,5,6,7,8,9,0x21,0x22,0x23,0x24,0x25,0x26,0x27,0x40,0x41,0x80,0xc0,0xc1,0xf0,0xff,0x21,0x27,0xf0};
        constexpr std::array<int,6> parameters{0,1,27,128,255,256};
        for(size_t i=0;i<selectors.size();++i){
            const int raw=selectors.at(i),p=i>=25?256:raw==0xff?3:
                (raw==0x21||raw==0x27||raw==0xf0)?127:parameters.at(i%parameters.size());
            const int x=i%3==0?-1:i%3==1?799:6,y=i%3==0?0:i%3==1?598:8;
            if(transformed){
                const int source=11+int((i/2)%2),raster=int((i/4)%2);
                if(i%2==0)call(0x90,0x59,{sprite,x,y,source,0,0,0,131072,131072,raster,raw,p,100});
                else call(0x90,0x5c,{sprite,(x-400)*65536,(y-300)*65536,-320*65536,source,-1,0,0,0,0,0,640,0,raster,raw,p,100});
            }else if(i%3==0)call(0x90,0x56,{sprite,x,y,12,raw,p,100});
            else if(i%3==1)call(0x90,0x59,{sprite,x,y,12,0,0,0,65536,65536,0,raw,p,100});
            else call(0x90,0x5c,{sprite,(x-400)*65536,(y-300)*65536,0,12,-1,0,0,0,0,0,640,0,0,raw,p,100});
            filter(0,1,256,0xef3801);filter(1,3,127,0);filter(2,5,129,0x80f00419);
            call(0x90,0x54,{sprite,1});wait();
        }
        bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,2,72);return;
    }
    if(variant==3)call(0x90,0x59,{sprite,2,3,12,0,0,0,65536,65536,0,1,0,100});
    else call(0x90,0x56,{sprite,2,3,variant==1?11:12,1,0,100});
    call(0x90,0x54,{sprite,1});wait();
    if(variant==2||variant==3)filter(0,3,127,0);
    else filter(0,1,256,0xef3801);
    wait();
    if(variant!=0){bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,variant==4?3:2,72);return;}
    filter(1,3,127,0);wait();
    filter(2,5,129,0x80f00419);wait();
    call(0x90,0x33,{sprite,-1,598});call(0x90,0x34,{sprite,27});wait();
    filter(2,5,129,0x80f00419);wait(); // unchanged slot: quiet
    filter(0,3,0,0);call(0x90,0x33,{sprite,798,598});wait(); // deterministic first black zero-strength copy
    call(0x90,0x59,{sprite,5,6,12,0,0,0,65536,65536,0,1,0,100});call(0x90,0x54,{sprite,1});wait();
    filter(0,4,256,0xff19384f);wait();
    call(0x90,0x56,{sprite,6,8,12,1,0,100});call(0x90,0x54,{sprite,1});wait();
    call(0x90,0x11,{12,3,2,2});call(0x90,0x13,{12,static_cast<int32_t>(0xfe3f7fa9)});wait();
    call(0x90,0x57,{sprite,12});wait(); // explicit mode0 generation rebind
    for(int slot=0;slot<16;++slot)filter(slot,0,0,0);
    wait();
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,2,72);
}

// Current unlinked plain Sprite auxiliary bitmap, real source and mask
// allocations and property11 applied after the clipped native copy/mask.
constexpr std::array<int,25> CURRENT_AUX_SELECTORS{0,1,0x20,2,3,4,5,6,7,8,9,0x21,0x22,0x23,0x24,0x25,0x26,0x27,0x40,0x41,0x80,0xc0,0xc1,0xf0,0xff};
void current_plain_aux_fixture(const fs::path& root){
    Bytes bp;
    const auto push=[&](int32_t v){
        if(v>=-128&&v<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(v)});
        else if(v>=-32768&&v<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(v),static_cast<uint8_t>(static_cast<uint32_t>(v)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(v)>>(8*i)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){for(auto v:args)push(v);bp.insert(bp.end(),{group,op});};
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    call(0x80,0x60,{2,0,0});call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x0064503c});call(0x90,0x40,{10});call(0x90,0x4c,{1,1});
    constexpr std::array<uint32_t,5> alpha{254,127,255,1,0};
    for(int fmt:{1,2}){
        call(0x90,0x11,{10+fmt,5,3,fmt});call(0x90,0x11,{13,1,1,fmt});
        for(int i=0;i<15;++i){
            const uint32_t color=((fmt==2?alpha.at(static_cast<size_t>(i%5)):0u)<<24)|(uint32_t(17*i+1)<<16)|(uint32_t(200-7*i)<<8)|uint32_t(3+11*i);
            call(0x90,0x13,{13,static_cast<int32_t>(color)});call(0x90,0x18,{10+fmt,i%5,i/5,13,128,0});
        }
    }
    call(0x90,0x11,{16,4,2,3});call(0x90,0x11,{17,4,2,2});call(0x90,0x11,{18,1,1,2});
    for(int i=0;i<8;++i){
        const uint32_t color=(alpha.at(static_cast<size_t>((i+1)%5))<<24)|(uint32_t(19*i+2)<<16)|(uint32_t(180-9*i)<<8)|uint32_t(13*i+7);
        call(0x90,0x13,{18,static_cast<int32_t>(color)});call(0x90,0x18,{17,i%4,i/4,18,128,0});
    }
    call(0x90,0x50);constexpr int32_t sprite=std::numeric_limits<int32_t>::min();
    const auto filter=[&](int slot,int kind,uint32_t strength,uint32_t color){call(0x90,0x38,{sprite,0x11,static_cast<int32_t>((strength<<16)|(uint32_t(kind)<<8)|uint32_t(slot)),static_cast<int32_t>(color)});};
    for(int sf:{1,2})for(size_t i=0;i<CURRENT_AUX_SELECTORS.size();++i){
        const int raw=CURRENT_AUX_SELECTORS.at(i),p=raw==0xff?3:std::array<int,5>{0,1,27,128,255}.at(i%5);
        const int x=std::array<int,4>{-1,0,2,3}.at(i%4),y=std::array<int,3>{-1,0,1}.at(i%3);
        call(0x90,0x56,{sprite,x,y,10+sf,raw,p,100});
        call(0x90,0x13,{16,int(alpha.at(i%5))});call(0x90,0x55,{sprite,(i%2==0?16:17)});
        if(i%3==0){filter(0,3,127,0);filter(1,1,256,0xef3801);filter(2,5,129,0x80f00419u);}
        else{filter(0,0,0,0);filter(1,0,0,0);filter(2,0,0,0);}
        call(0x90,0x54,{sprite,1});wait();
    }
    filter(0,0,0,0);filter(1,0,0,0);filter(2,0,0,0);
    call(0x90,0x56,{sprite,0,0,12,1,0,100});call(0x90,0x55,{sprite,16});call(0x90,0x54,{sprite,1});call(0x90,0x13,{16,255});wait();
    call(0x90,0x13,{16,128});wait(); // same bound generation, new mask content
    call(0x90,0x13,{16,128});wait(); // explicit same-value write is a new source revision
    call(0x90,0x33,{sprite,8,0});wait(); // disjoint mask, genuine no-draw
    call(0x90,0x33,{sprite,0,0});wait();
    call(0x90,0x11,{16,4,2,3});call(0x90,0x13,{16,127});wait(); // stale mask generation
    call(0x90,0x55,{sprite,16});wait(); // explicit rebind
    call(0x90,0x55,{sprite,-1});wait(); // ordinary unmasked again
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,2,72);
}

// Native RGB1 modes2/5 use a format2 transformed intermediate before
// property11; source2 direct-alpha is intentionally a separate branch.
void fixed16_filter_fixture(const fs::path& root,int variant=0){
    Bytes bp;
    const auto push=[&](int32_t v){
        if(v>=-128&&v<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(v)});
        else if(v>=-32768&&v<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(v),static_cast<uint8_t>(static_cast<uint32_t>(v)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(v)>>(8*i)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto v:args)push(v);
        bp.insert(bp.end(),{group,op});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    call(0x80,0x60,{2,0,0});
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x0064503c});call(0x90,0x40,{10});call(0x90,0x4c,{1,1});
    const int32_t bitmap=11,second=12,tile=13;
    const int32_t format=variant==1?2:1;
    call(0x90,0x11,{bitmap,9,7,format});call(0x90,0x11,{second,9,7,1});call(0x90,0x11,{tile,1,1,format});
    for(int32_t i=0;i<63;++i){
        constexpr std::array<uint32_t,7> alpha{0,0,1,127,254,255,64};
        const uint32_t color=uint32_t(variant==1?alpha.at(static_cast<size_t>(i)%alpha.size()):0)<<24|uint32_t((17*i+5)&255)<<16|uint32_t((201-5*i)&255)<<8|uint32_t((11*i+3)&255);
        call(0x90,0x13,{tile,static_cast<int32_t>(color)});call(0x90,0x18,{bitmap,i%9,i/9,tile,128,0});
    }
    call(0x90,0x11,{tile,1,1,1});
    for(int32_t i=0;i<63;++i){
        const uint32_t color=uint32_t((193-7*i)&255)<<16|uint32_t((17+11*i)&255)<<8|uint32_t((220-5*i)&255);
        call(0x90,0x13,{tile,static_cast<int32_t>(color)});call(0x90,0x18,{second,i%9,i/9,tile,128,0});
    }
    call(0x90,0x50);constexpr int32_t object=std::numeric_limits<int32_t>::min();
    const auto filter=[&](int slot,int kind,uint32_t strength,uint32_t color){
        call(0x90,0x38,{object,0x11,static_cast<int32_t>((strength<<16)|(uint32_t(kind)<<8)|uint32_t(slot)),static_cast<int32_t>(color)});
    };
    const int32_t scale=variant==3?65536:131072;
    call(0x90,0x59,{object,10,11,bitmap,1,1,0,scale,scale,0,1,0,300});call(0x90,0x54,{object,1});wait();
    filter(0,1,256,0xef3801);wait();
    if(variant>1){bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,variant==2?3:2,72);return;}
    filter(1,2,128,0x13f1ce);wait();
    filter(2,3,127,0x3070d2);wait();
    call(0x90,0x59,{object,798,597,bitmap,2,1,45*65536,131072,98304,1,1,27,300});call(0x90,0x54,{object,1});filter(2,3,127,0);wait();
    filter(3,4,255,0x19c07f);filter(4,5,129,0x80f00419);wait();
    call(0x90,0x5c,{object,-390*65536,-289*65536,0,bitmap,-1,0,0,1,1,30*65536,640,0,1,1,0,300});
    call(0x90,0x54,{object,1});wait();
    filter(1,2,65535,0xc9138f);wait();
    call(0x90,0x5c,{object,-390*65536,-289*65536,640*65536,bitmap,variant==1?-1:second,variant==1?0:128,3,1,1,0,640,0,1,1,0,300});
    call(0x90,0x38,{object,0x60,4<<17,32768});call(0x90,0x38,{object,0x41,0,0});call(0x90,0x54,{object,1});wait();
    filter(5,1,32768,0xa153e7);wait();
    filter(5,1,32768,0xa153e7);wait();
    for(int slot=0;slot<16;++slot)filter(slot,0,0,0);
    wait();
    call(0x90,0x11,{variant==1?bitmap:second,9,7,format});wait();
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,2,72);
}

// Actual authored native projected Sprite mode6 on the qualified
// 1.656.2 reference. Every phase genuinely configures a native VM
// object's raw source and three-axis projection coefficients.
struct Mode6Phase{int32_t format,mode,parameter,x,y,z,anchor_x,anchor_y,pitch,heading,bank,order,distance;};
constexpr std::array<Mode6Phase,10> MODE6_PHASES{{
    {1,1,0,10,11,0,0,0,0,0,0,0,256},
    {2,1,0,10,11,0,0,0,0,0,0,1,256},
    {2,1,27,12,14,0,1,2,0,25,0,2,256},
    {1,0,128,14,17,0,2,1,35,20,15,3,256},
    {2,0x20,128,797,597,0,1,1,25,35,45,4,256},
    {1,1,255,1,1,0,2,2,0,-35,-25,5,256},
    {2,1,27,18,19,256,0,0,0,0,0,0,256}, // true native retained mip
    {1,1,0,22,23,256,1,1,15,10,15,1,256},
    {2,1,128,30,31,-128,1,2,10,25,-15,2,256},
    {1,1,0,40,41,0,1,1,0,0,90,3,0},
}};
void mode6_native_fixture(const fs::path& root,uint16_t version=2,uint16_t compatibility=72,bool deform=false,bool filters=false,int raw_matrix=0){
    Bytes bp;
    const auto push=[&](int32_t v){
        if(v>=-128&&v<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(v)});
        else if(v>=-32768&&v<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(v),static_cast<uint8_t>(static_cast<uint32_t>(v)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(v)>>(8*i)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto v:args)push(v);
        bp.insert(bp.end(),{group,op});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    call(0x80,0x60,{2,0,0});
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x0064503c});
    call(0x90,0x11,{11,6,5,1});call(0x90,0x11,{12,6,5,2});
    call(0x90,0x11,{13,1,1,1});call(0x90,0x11,{14,1,1,2});
    for(int i=0;i<30;++i){
        const uint32_t r=uint32_t(17*i+5)&255,g=uint32_t(201-5*i)&255,b=uint32_t(11*i+3)&255;
        const uint32_t rgb=(r<<16)|(g<<8)|b,a=uint32_t(31*i+13)&255;
        call(0x90,0x13,{13,static_cast<int32_t>(rgb)});
        call(0x90,0x13,{14,static_cast<int32_t>((a<<24)|rgb)});
        call(0x90,0x18,{11,i%6,i/6,13,128,0});call(0x90,0x18,{12,i%6,i/6,14,128,0});
    }
    call(0x90,0x50);call(0x90,0x56,{0,0,10,128,0,0});
    call(0x90,0x54,{std::numeric_limits<int32_t>::min(),1});
    call(0x90,0x50);
    constexpr int32_t object=std::numeric_limits<int32_t>::min()+1;
    if(raw_matrix){
        constexpr std::array<int,25> raw_modes{2,0,1,0x20,3,4,5,6,7,8,9,0x21,0x22,0x23,0x24,0x25,0x26,0x27,0x40,0x41,0x80,0xc0,0xc1,0xf0,0xff};
        constexpr std::array<int,5> raw_parameters{0,27,128,255,1};
        const auto filter=[&](int slot,int kind,uint32_t strength,uint32_t color){
            call(0x90,0x38,{object,0x11,static_cast<int32_t>((strength<<16)|(uint32_t(kind)<<8)|uint32_t(slot)),static_cast<int32_t>(color)});
        };
        for(int sf:{1,2})for(size_t i=0;i<raw_modes.size();++i){
            const int raw=raw_matrix==2?0xff:raw_modes.at(i);
            const int parameter=raw_matrix==2?3:raw==0xff?(sf==1?2:3):raw==2||raw==0xc1?128:raw_parameters.at(i%raw_parameters.size());
            const bool clipped=i%3==1,active=(i+size_t(sf))%2==0;
            const int x=clipped?797:10,y=clipped?597:11;
            call(0x90,0x5d,{object,(x-400)*65536,(y-300)*65536,0,sf==1?11:12,-1,0,-1,1,1,15*65536,(clipped?35:25)*65536,(clipped?45:15)*65536,3,256,0,0,raw,parameter,100});
            filter(0,active?1:0,active?256:0,active?0xef3801u:0u);
            filter(1,active?3:0,active?127:0,0);
            filter(2,active?5:0,active?129:0,active?0x80f00419u:0u);
            call(0x90,0x54,{object,1});wait();
            if(raw_matrix==2){bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,version,compatibility);return;}
        }
        bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,version,compatibility);return;
    }
    if(filters){
        const auto configure=[&](int32_t bitmap,int32_t x,int32_t y,int32_t heading,int32_t bank,int32_t parameter){
            call(0x90,0x5d,{object,(x-400)*65536,(y-300)*65536,0,bitmap,-1,0,-1,1,1,15*65536,heading*65536,bank*65536,3,256,0,0,1,parameter,100});
            call(0x90,0x54,{object,1});
        };
        const auto filter=[&](int slot,int kind,uint32_t strength,uint32_t color){
            call(0x90,0x38,{object,0x11,static_cast<int32_t>((strength<<16)|(uint32_t(kind)<<8)|uint32_t(slot)),static_cast<int32_t>(color)});
        };
        configure(11,10,11,25,15,0);wait();
        filter(0,1,256,0xef3801);wait();
        filter(1,2,128,0x13f1ce);wait();
        filter(2,3,127,0x3070d2);wait();
        filter(3,4,255,0x19c07f);wait();
        filter(4,5,129,0x80f00419);wait();
        filter(0,1,0,0x334488);wait();
        filter(1,2,65535,0xc9138f);wait();
        filter(5,1,32768,0xa153e7);wait();
        filter(2,0,256,0);wait();
        configure(12,797,597,35,45,27);wait();
        filter(15,3,256,0);wait();
        filter(15,3,256,0);wait(); // exact unchanged slot
        filter(4,0,0,0);wait();
        for(int slot:{0,1,3,5,15})filter(slot,0,0,0);
        wait();
        call(0x90,0x11,{12,6,5,2});wait(); // exact source generation retirement
        bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,version,compatibility);return;
    }
    size_t phase=0;
    for(const auto& q:MODE6_PHASES){
        call(0x90,0x5d,{object,(q.x-400)*65536,(q.y-300)*65536,q.z*65536,q.format==1?11:12,-1,0,-1,
            q.anchor_x,q.anchor_y,q.pitch*65536,q.heading*65536,q.bank*65536,q.order,q.distance,0,0,q.mode,q.parameter,100});
        if(deform){
            const int level=q.z==256?1:0;
            const int packed=(4<<(16+level))|((static_cast<int>(phase)%4)<<level);
            call(0x90,0x38,{object,0x60,packed,phase%2==0?32768:65536});
            call(0x90,0x38,{object,0x41,q.bank*65536,0});
        }
        call(0x90,0x54,{object,1});wait();
        ++phase;
    }
    call(0x90,0x38,{object,0x43,20*65536,15*65536});call(0x90,0x35,{object,0});wait();
    call(0x90,0x34,{object,27});wait(); // pure alpha, same row receipt
    if(!deform){call(0x90,0x13,{11,0x00c81428});wait();} // raw same-step in-place mutation
    call(0x90,0x11,{11,6,5,1});wait(); // replacement generation, stale display retired
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,version,compatibility);
}

// Exact full-source RGB1 dual Mode6, level0 only. The actual
// fixed parameter setter changes mix; the secondary pixel mutation
// reprojects the same geometry without a configure-time CPU cache.
void mode6_dual_fixture(const fs::path& root,int variant=0,bool argb=false,bool filtered=false){
    const int32_t format=argb?2:1;
    Bytes bp;
    const auto push=[&](int32_t v){
        if(v>=-128&&v<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(v)});
        else if(v>=-32768&&v<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(v),static_cast<uint8_t>(static_cast<uint32_t>(v)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(v)>>(8*i)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto v:args)push(v);
        bp.insert(bp.end(),{group,op});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    call(0x80,0x60,{2,0,0});
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x0064503c});
    call(0x90,0x11,{11,6,5,variant==4?2:format});call(0x90,0x11,{15,variant==3?7:6,5,(variant==1||variant==4)?2:format});call(0x90,0x11,{13,1,1,format});
    for(int i=0;i<30;++i){
        const uint32_t r=uint32_t(17*i+5)&255,g=uint32_t(201-5*i)&255,b=uint32_t(11*i+3)&255;
        const uint32_t rr=uint32_t(193-7*i)&255,gg=uint32_t(17+11*i)&255,bb=uint32_t(220-5*i)&255;
        call(0x90,0x13,{13,static_cast<int32_t>((uint32_t(argb?std::array<int,5>{0,1,127,254,255}[i%5]:0)<<24)|(r<<16)|(g<<8)|b)});call(0x90,0x18,{11,i%6,i/6,13,128,0});
        call(0x90,0x13,{13,static_cast<int32_t>((uint32_t(argb?std::array<int,7>{0,255,1,254,127,0,27}[i%7]:0)<<24)|(rr<<16)|(gg<<8)|bb)});call(0x90,0x18,{15,i%6,i/6,13,128,0});
    }
    call(0x90,0x50);call(0x90,0x56,{0,0,10,128,0,0});
    call(0x90,0x54,{std::numeric_limits<int32_t>::min(),1});call(0x90,0x50);
    constexpr int32_t object=std::numeric_limits<int32_t>::min()+1;
    const auto configure=[&](int32_t secondary,int32_t mix,int32_t heading){
        call(0x90,0x5d,{object,-390*65536,-289*65536,variant==2?256*65536:0,11,secondary,mix,3,0,0,0,heading*65536,0,0,256,0,0,1,0,100});
        call(0x90,0x54,{object,1});
    };
    configure(15,0,0);wait();
    if(variant!=0){bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,variant==4?3:2,72);return;}
    size_t slot=0;
    for(int32_t mix:{1,27,128,255,256}){
        call(0x90,0x35,{object,mix});
        if(filtered){constexpr std::array<uint32_t,5> strength{256,128,127,255,129};constexpr std::array<uint32_t,5> color{0xef3801,0x13f1ce,0,0x19c07f,0x80f00419};
            call(0x90,0x38,{object,0x11,static_cast<int32_t>((strength[slot]<<16)|((slot+1)<<8)|slot),static_cast<int32_t>(color[slot])});++slot;}
        wait();
    }
    call(0x90,0x38,{object,0x60,4<<16,32768});
    call(0x90,0x38,{object,0x41,0,0});call(0x90,0x35,{object,128});wait();
    call(0x90,0x13,{15,argb?int32_t(0x80c81428u):0x00c81428});wait(); // live secondary mutation
    call(0x90,0x34,{object,27});wait();
    configure(11,128,25);wait(); // same source allocation in both roles
    if(filtered)for(int index=0;index<5;++index)call(0x90,0x38,{object,0x11,index,0});
    configure(15,27,25);wait(); // distinct owner rebind
    call(0x90,0x11,{15,6,5,format});wait(); // exact secondary generation retires
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,2,72);
}

// Selected Mode6 dual mip keeps both per-role configure-time source
// pyramids until actual Graph90:53 invalidation, unlike raw level zero.
void mode6_dual_mip_fixture(const fs::path& root,bool argb=false,bool filtered=false){
    const int32_t format=argb?2:1;
    Bytes bp;
    const auto push=[&](int32_t v){
        if(v>=-128&&v<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(v)});
        else if(v>=-32768&&v<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(v),static_cast<uint8_t>(static_cast<uint32_t>(v)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(v)>>(8*i)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto v:args)push(v);
        bp.insert(bp.end(),{group,op});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    call(0x80,0x60,{2,0,0});
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x0064503c});
    call(0x90,0x11,{11,33,33,format});call(0x90,0x11,{15,33,33,format});call(0x90,0x11,{13,1,1,format});
    for(int i=0;i<33*33;++i){
        const uint32_t r=uint32_t(17*i+5)&255,g=uint32_t(201-5*i)&255,b=uint32_t(11*i+3)&255;
        const uint32_t rr=uint32_t(193-7*i)&255,gg=uint32_t(17+11*i)&255,bb=uint32_t(220-5*i)&255;
        call(0x90,0x13,{13,static_cast<int32_t>((uint32_t(argb?std::array<int,5>{0,1,127,254,255}[i%5]:0)<<24)|(r<<16)|(g<<8)|b)});call(0x90,0x18,{11,i%33,i/33,13,128,0});
        call(0x90,0x13,{13,static_cast<int32_t>((uint32_t(argb?std::array<int,7>{0,255,1,254,127,0,27}[i%7]:0)<<24)|(rr<<16)|(gg<<8)|bb)});call(0x90,0x18,{15,i%33,i/33,13,128,0});
    }
    call(0x90,0x50);call(0x90,0x56,{0,0,10,128,0,0});
    call(0x90,0x54,{std::numeric_limits<int32_t>::min(),1});call(0x90,0x50);
    constexpr int32_t object=std::numeric_limits<int32_t>::min()+1;
    const auto configure=[&](int32_t secondary,int32_t mix,int32_t depth){
        call(0x90,0x5d,{object,-390*65536,-289*65536,depth*65536,11,secondary,mix,3,0,0,0,0,0,0,256,0,0,1,0,100});
        call(0x90,0x54,{object,1});
    };
    const auto depth=[&](int32_t z){call(0x91,0x33,{object,-390*65536,-289*65536,z*65536});};
    configure(15,27,0);wait();
    call(0x90,0x13,{15,argb?int32_t(0x80c81428u):0x00c81428});wait(); // actual live raw secondary changes
    if(filtered)call(0x90,0x38,{object,0x11,(256<<16)|(1<<8),0xef3801});
    depth(256);wait(); // select old per-role level1 snapshots
    if(filtered)call(0x90,0x38,{object,0x11,(128<<16)|(2<<8)|1,0x13f1ce});
    call(0x90,0x35,{object,128});wait();
    call(0x90,0x13,{11,argb?0x7f3c11d2:0x003c11d2});wait(); // selected mip still retained
    call(0x90,0x53,{object,0,0,33,33});wait(); // explicit full update
    if(filtered)call(0x90,0x38,{object,0x11,(127<<16)|(3<<8)|2,0});
    depth(768);wait(); // level2
    call(0x90,0x38,{object,0x60,16<<16,32768});call(0x90,0x38,{object,0x41,0,0});wait();
    call(0x90,0x13,{15,argb?int32_t(0xfe0564ebu):0x000564eb});wait(); // unselected raw change
    call(0x90,0x53,{object,1,1,7,9});wait(); // exact partial update in both pyramids
    if(filtered)call(0x90,0x38,{object,0x11,(255<<16)|(4<<8)|3,0x19c07f});
    depth(1792);wait(); // level3
    if(filtered)call(0x90,0x38,{object,0x11,(129<<16)|(5<<8)|4,static_cast<int32_t>(0x80f00419u)});
    depth(3840);wait(); // level4
    call(0x90,0x38,{object,0x60,0,0});call(0x90,0x38,{object,0x41,0,0});depth(0);wait(); // current raw roles
    if(filtered)for(int index=0;index<5;++index)call(0x90,0x38,{object,0x11,index,0});
    configure(11,128,256);wait(); // selected same original source in both roles
    call(0x90,0x11,{11,33,33,format});wait(); // stale generation release
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,2,72);
}

// Native non-direct BackML modes. Format1/2 use distinct 1.656.2 bitmap
// routers, not the previous portable presentation selector family.
struct BackmlVersionPhase{int32_t format,mode,parameter,anchor,linear;};
constexpr std::array<BackmlVersionPhase,30> BACKML_VERSION_PHASES{{
    {1,2,128,65536,0},{1,3,128,65536,0},{1,4,27,32768,1},{1,5,255,65536,0},
    {1,6,128,32768,1},{1,7,27,65536,0},{1,8,256,65536,0},{1,9,127,32768,1},
    {1,0x21,0,65536,0},{1,0x26,27,32768,1},{1,0x27,255,65536,0},{1,0x40,0,65536,0},
    {1,0x41,0,65536,0},{1,0xff,4,32768,1},
    {2,2,128,65536,0},{2,3,27,32768,1},{2,4,255,65536,0},{2,5,0,65536,0},
    {2,6,256,32768,1},{2,7,27,65536,0},{2,8,256,65536,0},{2,9,127,32768,1},
    {2,0x22,0,65536,0},{2,0x24,0,32768,1},{2,0x26,27,32768,1},
    {2,0x40,0,65536,0},{2,0x80,17,65536,0},{2,0xc1,0,65536,0},
    {2,0xff,3,65536,0},{2,0xff,4,65536,0}
}};
void backml_version_fixture(const fs::path& root,uint16_t build=2,uint16_t compatibility=72){
    Bytes bp;
    const auto push=[&](int32_t v){
        if(v>=-128&&v<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(v)});
        else if(v>=-32768&&v<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(v),static_cast<uint8_t>(static_cast<uint32_t>(v)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(v)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto v:args)push(v);
        bp.insert(bp.end(),{group,op});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    call(0x80,0x60,{2,0,0});
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x0064503c});
    call(0x90,0x11,{11,3,2,1});call(0x90,0x11,{12,3,2,2});
    call(0x90,0x11,{13,1,1,1});call(0x90,0x11,{14,1,1,2});
    constexpr std::array<uint32_t,6> rgb{0xc86428,0x14f0be,0xff007f,0x01fa05,0,0x50a0f0};
    constexpr std::array<uint32_t,6> alphas{254,255,128,27,0,1};
    for(int i=0;i<6;++i){
        call(0x90,0x13,{13,static_cast<int32_t>(rgb.at(i))});
        call(0x90,0x13,{14,static_cast<int32_t>((alphas.at(i)<<24)|rgb.at(i))});
        call(0x90,0x18,{11,i%3,i/3,13,128,0});call(0x90,0x18,{12,i%3,i/3,14,128,0});
    }
    call(0x90,0x11,{15,800,600,1});call(0x90,0x13,{15,0x0050b432});
    call(0x90,0x50);call(0x90,0x56,{0,0,15,128,0,10});call(0x90,0x54,{std::numeric_limits<int32_t>::min(),1});
    call(0x90,0x09,{100});call(0x90,0x4c,{1,1});
    call(0x91,0x40,{0,0,10,0,0,0,65536,65536,0});call(0x91,0x42,{1,1});
    int source=0;int phase=0;
    for(const auto& q:BACKML_VERSION_PHASES){
        // Separate base level toggles force a genuine new ordered plan even
        // when the tested overlay selector is a native no-op.
        call(0x91,0x45,{0,phase%2});
        const int bitmap=q.format==1?11:12;
        if(source!=bitmap){call(0x91,0x46,{1,bitmap,0,0});source=bitmap;}
        call(0x91,0x43,{1,q.anchor,0});call(0x91,0x47,{1,0,65536,65536,q.linear});
        call(0x91,0x44,{1,q.mode});call(0x91,0x45,{1,q.parameter});wait();++phase;
    }
    // The source-format mismatch in the replacing base has true distinct
    // clear and no-op routes; the lower native background makes them visible.
    call(0x91,0x42,{1,0});call(0x90,0x11,{16,800,600,2});call(0x90,0x13,{16,static_cast<int32_t>(0xffaa4422u)});
    call(0x91,0x46,{0,16,0,0});call(0x91,0x45,{0,128});wait(); // outer full cover clears
    call(0x91,0x46,{0,12,0,0});call(0x91,0x45,{0,0});wait(); // scaled mismatch preserves lower
    call(0x91,0x46,{0,16,0,0});call(0x91,0x47,{0,360*65536,65536,65536,0});wait(); // inner p0 clear
    call(0x91,0x45,{0,128});wait(); // inner p>0 mismatch preserves lower
    call(0x90,0x11,{16,800,600,2});wait(); // stale base clears
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,build,compatibility);
}

// Authored real BackSTR / BackRTT, a source extent unlike the target.
void backaffine_fixture(const fs::path& root){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    const auto target=[&](int32_t x,int32_t y,int32_t w,int32_t h){
        call(0x90,0x38,{0,0x102,static_cast<int32_t>(uint32_t(uint16_t(x))|(uint32_t(uint16_t(y))<<16)),(h<<16)|w});
    };
    const auto level=[&](int32_t p){call(0x90,0x32,{0,p});};
    call(0x90,0x11,{10,9,7,1});call(0x90,0x11,{11,1,1,1});call(0x90,0x11,{12,9,7,2});
    for(int32_t i=0;i<63;++i){
        const uint32_t color=(uint32_t((17*i+1)&255)<<16)|(uint32_t((200-7*i)&255)<<8)|uint32_t((3+11*i)&255);
        call(0x90,0x13,{11,static_cast<int32_t>(color)});call(0x90,0x18,{10,i%9,i/9,11,128,0});
    }
    call(0x90,0x13,{12,0x7f334455});call(0x90,0x11,{13,800,600,1});call(0x90,0x13,{13,0x0050b432});
    call(0x90,0x50);call(0x90,0x56,{0,0,13,128,0,10});call(0x90,0x54,{std::numeric_limits<int32_t>::min(),1});
    call(0x90,0x09,{100});call(0x90,0x48,{10,-1,1,9,7});call(0x90,0x4c,{1,1});level(0);wait();
    target(1,-1,5,9);level(27);wait();level(128);wait();level(256);wait();
    call(0x90,0x48,{10,2,-2,8,5});level(0);wait();
    call(0x90,0x49,{10,80*65536,0});level(0);wait();
    call(0x90,0x38,{0,0x101,110*65536,30*65536});wait();
    call(0x90,0x38,{0,0x80,-32768,-60*65536});level(128);wait();level(256);wait();
    call(0x90,0x38,{0,0x101,64*65536,-90*65536});level(0);wait();
    call(0x90,0x49,{12,80*65536,0});wait(); // mismatching source format does not draw
    call(0x90,0x49,{10,80*65536,0});wait();
    call(0x90,0x11,{10,9,7,1});call(0x90,0x13,{10,0x00bc3f80});wait(); // stale generation black
    call(0x90,0x49,{10,80*65536,0});wait();
    call(0x90,0x4c,{1,0});wait();call(0x90,0x4c,{0,1});wait();
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);
}

// Native BackDST uses raw signed format-4 displacement maps, generated
// by real Graph91:10. Exercise all wrapper branches and map ownership.
void backdst_fixture(const fs::path& root){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    const auto configure=[&](int32_t second,int32_t level,int32_t bilinear){call(0x90,0x45,{10,20,second,level,bilinear});};
    const auto zoom=[&](int32_t map,int32_t cx,int32_t cy,int32_t sx,int32_t sy){call(0x91,0x10,{map,cx,cy,sx,sy});};
    call(0x90,0x11,{10,800,600,1});call(0x90,0x11,{12,200,200,1});
    for(size_t i=0;i<BACKMSC_COLORS.size();++i){
        const auto& rgb=BACKMSC_COLORS[i];
        const uint32_t color=0x99000000u|(uint32_t(rgb[0])<<16)|(uint32_t(rgb[1])<<8)|uint32_t(rgb[2]);
        call(0x90,0x13,{12,static_cast<int32_t>(color)});
        call(0x90,0x18,{10,static_cast<int32_t>(i%4)*200,static_cast<int32_t>(i/4)*200,12,128,0});
    }
    call(0x90,0x11,{20,800,600,4});call(0x90,0x11,{21,800,600,4});
    zoom(20,-2,1,801,599);zoom(21,3,-2,799,603);
    call(0x90,0x4c,{1,1});
    configure(-1,0,0);wait();
    call(0x90,0x32,{0,1});wait();call(0x90,0x32,{0,27});wait();call(0x90,0x32,{0,256});wait();
    configure(-1,256,1);wait();call(0x90,0x32,{0,128});wait();
    configure(21,0,1);wait();call(0x90,0x32,{0,27});wait();call(0x90,0x32,{0,256});wait();
    zoom(20,2,-3,805,597);wait(); // unselected endpoint map mutation is quiet
    zoom(21,-5,4,797,605);wait(); // selected endpoint map mutation is fresh
    call(0x90,0x32,{0,128});wait();configure(21,128,0);wait();
    call(0x90,0x32,{0,256});wait();
    call(0x90,0x11,{20,800,600,4});wait(); // original checks unselected allocation too: black
    zoom(20,2,-3,805,597);configure(21,0,0);wait();
    configure(21,255,1);wait();call(0x90,0x4c,{1,0});wait();
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);
}

// Actual BackGRD native source: eight full-height RGBX stripes with
// odd byte values, including boundaries across 64-pixel shader blocks.
constexpr std::array<std::array<uint8_t,3>,8> BACKGRD_COLORS{{
    {1,200,255},{17,211,93},{90,3,241},{255,35,99},{7,150,64},{201,120,5},{111,111,199},{251,19,37}
}};
constexpr std::array<int32_t,6> BACKGRD_LEVELS{0,1,31,64,255,256};
void backgrd_fixture(const fs::path& root){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    call(0x90,0x11,{10,800,600,1});call(0x90,0x11,{11,100,600,1});
    for(size_t i=0;i<BACKGRD_COLORS.size();++i){
        const auto& rgb=BACKGRD_COLORS[i];
        const uint32_t color=0x99000000u|(uint32_t(rgb[0])<<16)|(uint32_t(rgb[1])<<8)|uint32_t(rgb[2]);
        call(0x90,0x13,{11,static_cast<int32_t>(color)});call(0x90,0x18,{10,static_cast<int32_t>(i)*100,0,11,128,0});
    }
    call(0x90,0x4c,{1,1});
    for(int32_t edge:{0,1}){
        call(0x90,0x46,{10,edge,0});wait();
        for(const auto level:BACKGRD_LEVELS){if(level==0)continue;call(0x90,0x32,{0,level});wait();}
    }
    // Original 420810 effective parameter, independent of final RGBX.
    call(0x90,0x38,{0,1,1,0});call(0x90,0x32,{0,27});call(0x90,0x34,{0,64});call(0x90,0x39,{0,128});wait();
    call(0x90,0x38,{0,1,2,0});wait();
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);
}

// Real BP pointer table passed to Graph90:44. Select only the active
// frame's generation; a stale unselected entry must not blank it.
void backd_fixture(const fs::path& root){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    std::vector<size_t> tables;
    const auto configure=[&](int32_t index){
        push(3);tables.push_back(bp.size());bp.insert(bp.end(),{0x05,0,0});push(index);bp.insert(bp.end(),{0x90,0x44});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    const std::array<int32_t,4> colors{0x00a0141e,0x001ea014,0x00141ea0,0x0050b432};
    for(size_t i=0;i<colors.size();++i){const int32_t id=static_cast<int32_t>(10+i);call(0x90,0x11,{id,800,600,1});call(0x90,0x13,{id,colors[i]});}
    call(0x90,0x50);call(0x90,0x56,{0,0,13,128,0,10});call(0x90,0x54,{std::numeric_limits<int32_t>::min(),1});
    call(0x90,0x09,{100});configure(0);call(0x90,0x4c,{1,1});wait();
    call(0x90,0x32,{0,1});wait();
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x00dcaa0a});wait(); // unselected replacement keeps frame1
    call(0x90,0x32,{0,0});wait(); // stale selected: black
    call(0x90,0x32,{0,2});wait();
    call(0x90,0x32,{0,3});wait(); // out of range: black
    call(0x90,0x32,{0,2});call(0x90,0x4c,{1,0});wait(); // inactive: black
    call(0x90,0x4c,{0,1});wait(); // draw disabled: reveal lower solid
    configure(0);call(0x90,0x4c,{1,1});wait(); // new table acquires new generation
    bp.push_back(0x17);
    const size_t table=bp.size();
    for(uint32_t id:{10u,11u,12u})for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(id>>(8*i)));
    for(const size_t at:tables){
        const size_t relative=table-at;assert(relative<32768);
        bp[at+1]=static_cast<uint8_t>(relative);bp[at+2]=static_cast<uint8_t>(relative>>8);
    }
    write_bp_archive(root,bp,nullptr);
}

// Actual main-display direct BackRPL with a larger retained format6
// vector map, much smaller full primary, native shift and filter controls.
constexpr std::array<std::array<int32_t,7>,8> BACKRPL_PHASES{{
    {0,0,0,0,0,256,0},{0,1,1,2,1,128,1},{1,0,0,-2,1,256,0},{1,1,1,-2,-1,128,1},
    {2,0,1,7,0,27,0},{2,1,0,1,3,256,1},{3,0,0,1,-4,256,0},{3,1,1,2,1,0,1}
}};
void backrpl_fixture(const fs::path& root){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    call(0x90,0x11,{10,6,4,1});call(0x90,0x11,{11,1,1,1});
    for(int32_t i=0;i<24;++i){
        const uint32_t color=(uint32_t((20+13*i)&255)<<24)|(uint32_t((17*i+1)&255)<<16)|(uint32_t((200-7*i)&255)<<8)|uint32_t((3+11*i)&255);
        call(0x90,0x13,{11,static_cast<int32_t>(color)});call(0x90,0x18,{10,i%6,i/6,11,128,0});
    }
    call(0x90,0x11,{20,802,602,6});call(0x92,0x00,{0,4,6,1,204});call(0x92,0x11,{20,0});
    call(0x90,0x47,{10,20,802,0,256});call(0x90,0x4c,{1,1});
    int32_t previous=0;
    for(const auto& q:BACKRPL_PHASES){
        if(q[0]!=previous)call(0x92,0x11,{20,q[0]});
        previous=q[0];
        call(0x91,0x0a,{static_cast<int32_t>(0x80111600u),q[1]});
        call(0x90,0x38,{0,256,q[5],q[6]});call(0x90,0x38,{0,255,q[2],0});
        call(0x90,0x33,{0,q[3],q[4]});
        call(0x80,0x5f);call(0x80,0x5f);
    }
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);
}

// first/second native format families: 0=A RGB, 1=B RGB, 2=A ARGB,
// 3=B ARGB; raw, transition mix and actual object parameter.
constexpr std::array<std::array<int32_t,5>,16> SPRITE_MODE1_PHASES{{
    {0,1,1,27,27},{0,1,0x80,0,128},{0,1,0,256,256},{0,1,0x80,27,0},{0,3,0x20,128,0},
    {0,1,0x80,128,0},{2,3,1,0,27},{0,1,0x80,255,0},{2,3,1,128,27},{0,1,0x80,256,0},
    {0,1,0xf0,27,128},{2,3,0,255,256},{2,3,0x20,256,0},{0,1,2,128,256},{0,1,0xc1,27,128},{0,1,0xff,128,0}
}};
constexpr std::array<uint32_t,6> MODE1_A{0xc8dc1950u,0xff0adcc8u,0x01c828fau,0x80055ac8u,0xfe325a0au,0x00645a3cu};
constexpr std::array<uint32_t,6> MODE1_B{0x0014c896u,0x80b4141eu,0xff5a3c0au,0x01d32824u,0xc8c80ad2u,0xfdf0dca0u};
// Actual authored native Rain state, independent of the synthetic GPU
// router oracle; retained-plane source hashes are independently checked.
// Same actual current retained Snow generator/control as the native VM
// contract. Vary display-only raw selector and clipping on one committed
// screen, then explicitly commit the advanced world; never synthesize a
// separate render command or alter the source bitmap from the test host.
void particle_current_fixture(const fs::path& root){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
    constexpr int32_t particle=static_cast<int32_t>(0xc0000000u);
    call(0x80,0x60,{2,0,0});call(0x80,0x00,{1});
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x001eb45a});call(0x90,0x40,{10});call(0x90,0x4c,{1,1});
    call(0x90,0x11,{30,7,5,2});call(0x90,0x13,{30,static_cast<int32_t>(0xfeb06020u)});
    call(0xc0,0x00,{64,48});call(0xc0,0x24,{0,30});
    call(0xc0,0x25,{0,0,0,0,256*256,0,0,0,0,0,0});
    call(0xc0,0x0b,{particle,0,0,0,0,0,0,80,32,24});
    call(0xc0,0x20,{particle,0,1,0});call(0xc0,0x09,{particle,0});
    call(0xc0,0x05,{particle,0,0,0x80,0,10});wait();
    call(0xc0,0x08,{particle});wait();
    constexpr std::array<std::array<int32_t,2>,8> controls{{{0,27},{1,0},{0x20,128},{0x80,0},{6,27},{8,128},{0xff,3},{0xc1,128}}};
    size_t index=0;
    for(const auto& q:controls){
        if(index==4){call(0xc0,0x08,{particle});wait();}
        call(0xc0,0x05,{particle,index&1?5:-31,index%3?3:-20,q[0],q[1],100});wait();
        ++index;
    }
    call(0xc0,0x05,{particle,5,3,1,0,100});wait();
    call(0xc0,0x08,{particle});wait();
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,2,72);
}

void rain_owned_fixture(const fs::path& root){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){for(auto value:args)push(value);bp.insert(bp.end(),{group,op});};
    const auto wait=[&](){call(0x80,0x5f);};
    constexpr int32_t rain=static_cast<int32_t>(0xc1000000u);
    call(0x80,0x60,{2,0,0});call(0x80,0x00,{1});
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x001eb45a});call(0x90,0x40,{10});call(0x90,0x4c,{1,1});
    call(0xc0,0x40,{64,48});call(0xc0,0x46,{rain,-100,300,1000,100,-1000,2000});
    call(0xc0,0x47,{rain,60});call(0xc0,0x48,{rain,350});call(0xc0,0x49,{rain,static_cast<int32_t>(0xffc05a28u)});
    call(0xc0,0x4a,{rain,4});call(0xc0,0x4b,{rain,20});call(0xc0,0x4c,{rain,0,0,0});call(0xc0,0x4d,{rain,0,0,0});
    call(0xc0,0x4e,{rain,100});call(0xc0,0x42,{rain,40});call(0xc0,0x44,{rain,1});call(0xc0,0x45,{rain,0,0,1,0,100});
    call(0xc0,0x4f,{1,60});wait();wait();
    call(0x90,0x11,{30,64,48,3});call(0x90,0x13,{30,0});call(0xc0,0x43,{rain,30});wait();
    call(0x90,0x13,{30,255});call(0xc0,0x45,{rain,0,0,1,128,100});wait();
    call(0xc0,0x45,{rain,0,0,128,37,100});wait();
    call(0x90,0x12,{30});call(0x90,0x11,{30,64,48,3});call(0x90,0x13,{30,1});wait();
    call(0xc0,0x43,{rain,30});call(0xc0,0x45,{rain,0,0,2,64,100});wait();
    call(0xc0,0x44,{rain,0});wait();
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,2,72);
}

// Generated ordinary BP, not a constructed render packet. A qualified
// current effect has no extra framebuffer texture in the complete C ABI
// receipt, and consecutive effects retain true owner order.
void prefix_gradient_fixture(const fs::path& root,int phase){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){for(auto value:args)push(value);bp.insert(bp.end(),{group,op});};
    call(0x80,0x60,{2,0,0});
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x00284464});call(0x90,0x4c,{1,1});
    call(0x90,0x11,{11,400,600,1});call(0x90,0x13,{11,0x00dc0f6a});
    call(0x90,0x18,{10,400,0,11,128,0});call(0x90,0x46,{10,0,4});
    if(phase==1||phase==2||phase==4||phase==7||phase==12){
        call(0x91,0x60);call(0x91,0x66,{static_cast<int32_t>(0x91000000u),1,7,100});
        if(phase==2){call(0x91,0x60);call(0x91,0x66,{static_cast<int32_t>(0x91000001u),0,256,101});}
    }
    if(phase==3||phase==4){
        call(0x91,0x60);
        call(0x91,0x68,{static_cast<int32_t>(phase==3?0x91000000u:0x91000001u),
            (phase==3?399:400)<<16,300<<16,0,65536,phase==3?65536:131072,phase==3?0:1,256,phase==3?100:101});
    }
    if(phase>=5&&phase<=9){
        call(0x90,0x11,{30,804,603,4});call(0x91,0x10,{30,2,-1,804,603});
        const auto second_width=phase==8?805:804;
        call(0x90,0x11,{31,second_width,603,4});call(0x91,0x10,{31,-3,2,second_width,603});
        call(0x91,0x60);
        call(0x91,0x65,{static_cast<int32_t>(phase==7?0x91000001u:0x91000000u),30,phase==5?-1:31,
            phase==7?0:(phase==9?256:128),phase==6||phase==9?1:0,phase==7?101:100});
    }
    if(phase>=10&&phase<=14){
        call(0x90,0x11,{30,800,600,6});
        if(phase==13)call(0x92,0x01,{0,4,16,1,1,1,200});
        else call(0x92,0x00,{0,4,16,1,600});
        call(0x92,0x11,{30,phase==11?2:(phase==12?3:(phase==13?1:0))});
        call(0x91,0x60);
        const auto owner=static_cast<int32_t>(phase==12?0x91000001u:0x91000000u);
        call(0x91,0x67,{owner,30,800,0,256,phase==12?101:100});
        call(0x90,0x38,{owner,255,phase==10||phase==13?0:1,0});
        call(0x91,0x0a,{static_cast<int32_t>(0x80111600u),phase==11||phase==13?1:0});
        if(phase==14)call(0x90,0x12,{30});
    }
    if(phase>=15){
        call(0x91,0x60);call(0x91,0x69,{static_cast<int32_t>(0x91000000u),phase==15?128:(phase==16?0:256),100});
        if(phase==18){call(0x91,0x60);call(0x91,0x69,{static_cast<int32_t>(0x91000001u),64,101});}
    }
    call(0x80,0x5f);call(0x80,0x5f);
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,2,72);
}

void bitmap_work_fixture(const fs::path& root,bool alias,int priority_case=-1,bool stateless=false){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){for(auto value:args)push(value);bp.insert(bp.end(),{group,op});};
    call(0x80,0x60,{2,0,0});
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x00284464});
    if(priority_case>=0){call(0x90,0x11,{11,400,600,1});call(0x90,0x13,{11,0x00dc0f6a});call(0x90,0x18,{10,400,0,11,128,0});}
    call(0x90,0x40,{10});call(0x90,0x4c,{1,1});
    const auto owner=static_cast<int32_t>(0x91000000u);
    // Create in reverse priority order. Actual packed native draw order
    // is gradient50, included private feedback100, excluded feedback200.
    if(!stateless){
        if(priority_case>=0){call(0x91,0x60);call(0x91,0x69,{owner,128,200});}
        call(0x91,0x60);call(0x91,0x69,{priority_case>=0?owner+1:owner,128,100});
    }
    const int32_t pure=stateless?owner:owner+2;
    if(priority_case>=0){
        if(priority_case==0){
            call(0x90,0x11,{40,804,603,4});call(0x91,0x10,{40,2,-1,804,603});
            call(0x91,0x60);call(0x91,0x65,{pure,40,-1,128,0,50});
        }else if(priority_case==1){
            call(0x91,0x60);call(0x91,0x66,{pure,1,3,50});
        }else if(priority_case==2){
            call(0x90,0x11,{40,800,600,6});call(0x92,0x00,{0,4,16,1,600});call(0x92,0x11,{40,0});
            call(0x91,0x60);call(0x91,0x67,{pure,40,800,0,256,50});
            call(0x90,0x38,{pure,255,0,0});call(0x91,0x0a,{static_cast<int32_t>(0x80111600u),0});
        }else{
            assert(priority_case==3);call(0x91,0x60);call(0x91,0x68,{pure,399<<16,300<<16,0,65536,65536,0,256,50});
        }
    }
    call(0x80,0x5f);
    if(stateless){
        // Current source changes after the actual previous ordinary pure
        // image. Prior retained read must not recompose this new source.
        call(0x90,0x13,{10,0x005a2cc8});call(0x90,0x13,{11,0x0012147d});call(0x90,0x18,{10,400,0,11,128,0});
    }
    call(0x90,0x05,{alias?10:30,stateless?50:100});
    // Release the only pure owner *before* the retained copy. The
    // accepted native scene still has the old pure effect.
    if(stateless)call(0x91,0x61,{pure});
    call(0x90,0x04,{31});
    if(!stateless){
        call(0x91,0x61,{owner});
        if(priority_case>=0){call(0x91,0x61,{owner+1});call(0x91,0x61,{owner+2});}
    }
    call(0x90,0x40,{30});call(0x90,0x4c,{1,1});call(0x80,0x5f);
    call(0x90,0x40,{31});call(0x90,0x4c,{1,1});call(0x80,0x5f);
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,2,72);
}

// Plain BackN has the same actual retained-copy opcode as any native
// prefix. Mutate the same source after the previous frame was accepted.
void plain_retained_fixture(const fs::path& root,bool cold){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){for(auto value:args)push(value);bp.insert(bp.end(),{group,op});};
    call(0x80,0x60,{2,0,0});
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x00284464});
    call(0x90,0x40,{10});call(0x90,0x4c,{1,1});
    if(!cold)call(0x80,0x5f);
    call(0x90,0x13,{10,0x005a2cc8});call(0x90,0x04,{30});
    call(0x90,0x40,{30});call(0x90,0x4c,{1,1});call(0x80,0x5f);
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,2,72);
}

// The current native background is a singleton. Each admitted class must
// itself fully overwrite the new uninitialized work bitmap; no fake BackN.
void background_work_fixture(const fs::path& root,int family,bool excluded=false,bool alias=false,bool unqualified=false,int missing_base=0){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){for(auto value:args)push(value);bp.insert(bp.end(),{group,op});};
    call(0x80,0x60,{2,0,0});
    call(0x90,0x11,{10,800,600,(unqualified&&family==5)?2:1});call(0x90,0x13,{10,0x00284464});
    call(0x90,0x11,{11,400,600,1});call(0x90,0x13,{11,0x00dc0f6a});call(0x90,0x18,{10,400,0,11,128,0});
    call(0x90,0x09,{100});
    size_t table_at=0;
    if(family==0)call(0x90,0x40,{10});
    else if(family==1){
        call(0x90,0x11,{12,800,600,1});call(0x90,0x13,{12,0x004081f0});
        call(0x90,0x11,{13,800,600,1});call(0x90,0x13,{13,0x00a08020});
        push(3);table_at=bp.size();bp.insert(bp.end(),{0x05,0,0});push(1);bp.insert(bp.end(),{0x90,0x44});
    }else if(family==2)call(0x90,0x46,{10,1,3});
    else if(family==3){
        call(0x90,0x11,{40,800,600,4});call(0x91,0x10,{40,2,-1,800,600});
        call(0x90,0x45,{10,40,-1,128,0});
    }else if(family==4){
        call(0x90,0x11,{40,800,600,6});call(0x92,0x00,{0,4,16,1,600});call(0x92,0x11,{40,0});
        call(0x90,0x47,{10,40,800,0,256});call(0x90,0x38,{0,255,0,0});
        call(0x91,0x0a,{static_cast<int32_t>(0x80111600u),0});
    }else if(family==5){call(0x90,0x48,{10,0,0,800,600});call(0x90,0x32,{0,0});}
    else if(family==6){call(0x90,0x49,{10,131072,0});call(0x90,0x32,{0,0});}
    else if(family==7){
        call(0x90,0x11,{12,800,600,1});call(0x90,0x13,{12,0x004081f0});
        call(0x90,0x4a,{10,12,0,26,unqualified?1:0});
    }else if(family==8||family==9){
        call(0x90,0x11,{12,800,600,1});call(0x90,0x13,{12,0x004081f0});
        if(family==8)call(0x90,0x41,{10,unqualified?0x7001:12,128});
        else call(0x90,0x43,{0,0,10,unqualified?1:0,0,12,-1,0,128});
    }else if(family==10){
        for(int32_t id=12;id<=14;++id){
            call(0x90,0x11,{id,800,600,1});
            call(0x90,0x13,{id,id==12?0x004081f0:(id==13?0x00a08020:0x001d8042)});
        }
        call(0x90,0x42,{10,12,13,14,400,300});
    }else if(family==11){
        call(0x90,0x11,{12,800,600,2});call(0x90,0x13,{12,static_cast<int32_t>(0xffaa4422u)});
        call(0x91,0x40,{0,0,12,0,0,0,65536,65536,0});call(0x91,0x42,{1,1});
        call(0x91,0x46,{1,10,0,0});call(0x91,0x43,{1,0,0});
        call(0x91,0x47,{1,0,65536,65536,0});call(0x91,0x44,{1,1});call(0x91,0x45,{1,128});
        call(0x91,0x45,{0,128});
    }else if(family==12){
        call(0x91,0x40,{0,0,10,0,0,0,65536,65536,0});call(0x91,0x45,{0,128});
    }else assert(false);
    call(0x90,0x4c,{1,1});call(0x80,0x5f);
    if(unqualified&&family==10)call(0x90,0x11,{14,800,600,1});
    // Full-turn inner mismatch with p128 does not initialize the target.
    if(unqualified&&family==11)call(0x91,0x47,{0,360*65536,65536,65536,0});
    if(unqualified&&family==12)call(0x91,0x47,{0,0,32768,65536,0});
    if(missing_base==1&&family==11)call(0x91,0x42,{0,0});
    if(missing_base==2&&family==11)call(0x90,0x11,{12,800,600,2});
    if(unqualified&&family==4)call(0x90,0x33,{0,1,0});
    call(0x90,0x13,{10,0x005a2cc8});call(0x90,0x13,{11,0x0012147d});call(0x90,0x18,{10,400,0,11,128,0});
    call(0x90,0x05,{alias?10:30,excluded?99:100});
    call(0x90,0x40,{30});call(0x90,0x4c,{1,1});call(0x80,0x5f);bp.push_back(0x17);
    if(table_at){
        const auto relative=bp.size()-table_at;assert(relative<32768);
        bp[table_at+1]=static_cast<uint8_t>(relative);bp[table_at+2]=static_cast<uint8_t>(relative>>8);
        for(uint32_t id:{12u,10u,13u})for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(id>>(8*i)));
        // The strict generated BP profile scanner also walks the data
        // tail. Align its final zero push without modifying table bytes.
        bp.push_back(0);
    }
    write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,2,72);
}

// Current source-specific 40D1D0 cache followed by the exact raw
// 40B6B0 non-direct selector, with clipped and same-key roles.
constexpr std::array<std::array<int32_t,5>,27> SPRITE_MODE1_ARGB_CACHE_PHASES{{
    {2,3,2,0,256},{2,3,3,1,128},{2,3,4,27,27},{2,3,5,128,0},
    {2,3,6,255,255},{2,3,7,256,1},{2,3,8,128,256},{2,3,9,27,128},
    {2,3,0x21,128,0},{2,3,0x22,255,27},{2,3,0x23,1,128},{2,3,0x24,27,255},
    {2,3,0x25,128,1},{2,3,0x26,255,128},{2,3,0x27,256,0},
    {2,3,0x40,128,128},{2,3,0x41,27,27},{2,3,0x80,128,256},
    {2,3,0xc0,255,128},{2,3,0xc1,27,128},{2,3,0xf0,128,27},{2,3,0xff,255,3},
    {2,3,0xf0,0,0},{2,3,0xff,27,4},{2,3,0xc0,256,0},{2,3,0x80,0,0},
    {2,2,0x80,128,0}
}};
// Current projected identity with authored fractional signed pivot
// offsets; source-confirmed native 42E2D0 ceil origin, unchanged extent.
void mode5_fractional_identity_fixture(const fs::path& root){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    call(0x80,0x60,{2,0,0});
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x001eb45a});call(0x90,0x40,{10});call(0x90,0x4c,{1,1});
    constexpr std::array<uint32_t,6> first{0xfedc1950,0x7f0adcc8,0xffc828fa,0x01055ac8,0xfe325a0a,0x00645a3c};
    constexpr std::array<uint32_t,6> second{0xff14c896,0x80b4141e,0xff5a3c0a,0x01d32824,0xc8c80ad2,0xfdf0dca0};
    for(int f=0;f<3;++f){
        int bitmap=12+f*2,format=f==0?2:1;
        call(0x90,0x11,{bitmap,3,2,format});call(0x90,0x11,{bitmap+1,1,1,format});
        for(int i=0;i<6;++i){call(0x90,0x13,{bitmap+1,static_cast<int32_t>((f==2?second:first).at(static_cast<size_t>(i)))});call(0x90,0x18,{bitmap,i%3,i/3,bitmap+1,128,0});}
    }
    constexpr int32_t sprite=std::numeric_limits<int32_t>::min();
    call(0x90,0x50);
    constexpr std::array<std::array<int32_t,5>,6> phases{{{32768,-32768,0,0,0},{-98304,98304,0,0,0},
        {1,-1,798,599,1},{131071,-65537,1,1,1},{-65537,65535,0,599,0},{65537,-131071,799,0,1}}};
    bool initial=true;
    for(const auto& q:phases){
        const int primary=q[4]?14:12,secondary=q[4]?16:-1;
        if(initial)call(0x90,0x5c,{(q[2]-400)*65536,(q[3]-300)*65536,0,primary,secondary,128,0,0,0,0,640,0,0,0x80,0,300});
        else call(0x90,0x5c,{sprite,(q[2]-400)*65536,(q[3]-300)*65536,0,primary,secondary,128,0,0,0,0,640,0,0,0x80,0,300});
        initial=false;call(0x90,0x38,{sprite,0x80,q[0],q[1]});call(0x90,0x35,{sprite,256});
        call(0x90,0x54,{sprite,1});call(0x80,0x5f);call(0x80,0x5f);
    }
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);write_bgi_version_resource(root,2,72);
}

void sprite_mode1_fixture(const fs::path& root,bool argb_cache=false,bool mixed=false,bool filtered=false,bool mode5_identity=false){
    Bytes bp;
    const auto push=[&](int32_t value){
        if(value>=-128&&value<=127)bp.insert(bp.end(),{0,static_cast<uint8_t>(value)});
        else if(value>=-32768&&value<=32767)bp.insert(bp.end(),{1,static_cast<uint8_t>(value),static_cast<uint8_t>(static_cast<uint32_t>(value)>>8)});
        else{bp.push_back(2);for(unsigned i=0;i<4;++i)bp.push_back(static_cast<uint8_t>(static_cast<uint32_t>(value)>>(i*8)));}
    };
    const auto call=[&](uint8_t group,uint8_t op,std::initializer_list<int32_t> args={}){
        for(auto value:args)push(value);
        bp.insert(bp.end(),{group,op});
    };
    if(argb_cache||filtered)call(0x80,0x60,{2,0,0}); // actual 800x600 main viewport
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x001eb45a});call(0x90,0x40,{10});call(0x90,0x4c,{1,1});
    for(int32_t family=0;family<4;++family){
        const auto bitmap=12+family*2,tile=bitmap+1,sf=family<2?1:2;
        const auto& source=family%2==0?MODE1_A:MODE1_B;
        call(0x90,0x11,{bitmap,3,2,sf});call(0x90,0x11,{tile,1,1,sf});
        for(int32_t i=0;i<6;++i){
            call(0x90,0x13,{tile,static_cast<int32_t>(source.at(static_cast<size_t>(i)))});
            call(0x90,0x18,{bitmap,i%3,i/3,tile,128,0});
        }
    }
    call(0x90,0x11,{22,3,2,1});call(0x90,0x13,{22,0x00782864});
    constexpr int32_t sprite=std::numeric_limits<int32_t>::min(),other=sprite+1;
    // First Sprite will vary. A second owner shares exactly the same RGB
    // primary but not its secondary or mix, catching key-based alias.
    call(0x90,0x50);call(0x90,0x58,{-1,0,12,14,27,27,300,0});
    call(0x90,0x50);call(0x90,0x58,{3,0,12,22,128,0,301,0});
    call(0x90,0x38,{other,1,0x80,0});call(0x90,0x54,{other,1});
    const auto emit_phase=[&](const auto& q,int x){
        call(0x90,0x58,{sprite,x,0,12+q[0]*2,mixed&&q[2]==3?14:12+q[1]*2,q[3],q[4],300,0});
        call(0x90,0x38,{sprite,1,q[2],0});call(0x90,0x54,{sprite,1});
        call(0x80,0x5f);call(0x80,0x5f);
    };
    if(filtered){
        const auto wait=[&](){call(0x80,0x5f);call(0x80,0x5f);};
        const auto filter=[&](int slot,int kind,uint32_t strength,uint32_t color){
            call(0x90,0x38,{sprite,0x11,static_cast<int32_t>((strength<<16)|(uint32_t(kind)<<8)|uint32_t(slot)),static_cast<int32_t>(color)});
        };
        const auto configure=[&](int a,int b,int raw,int mix,int p,int x,int selector=0){
            if(mode5_identity)call(0x90,0x5c,{sprite,(x-400)*65536,-300*65536,0,12+a*2,12+b*2,mix,3,0,0,0,640,0,0,raw,p,300});
            else{call(0x90,0x58,{sprite,x,0,12+a*2,12+b*2,mix,p,300,selector});call(0x90,0x38,{sprite,1,raw,0});}
            call(0x90,0x54,{sprite,1});
        };
        configure(2,3,1,128,27,-1);wait(); // direct native two ARGB
        filter(0,1,256,0xef3801);wait(); // active property11 forces real same-format cache
        filter(1,2,128,0x13f1ce);wait();
        filter(2,3,127,0);wait(); // defined in-place prior cache, unlike plain first-slot
        filter(3,4,255,0x19c07f);wait();
        filter(4,5,129,0x80f00419);wait();
        configure(2,3,0,128,256,-1);wait();
        configure(0,1,0,27,0,799);wait(); // same active slots, RGB1 raw cache
        filter(2,3,256,0);wait();
        filter(2,3,128,0x3070d2);wait();
        for(int slot:{0,1,2,3,4})filter(slot,0,0,0);
        configure(0,1,1,27,27,799);wait(); // source1 direct native no-op
        configure(2,3,1,255,0,10,1);
        filter(0,1,1,0xffabcdef);filter(1,2,65535,0xc9138f);wait();
        call(0x90,mode5_identity?0x35:0x32,{sprite,27});wait(); // change only live mix via actual mode-specific setter
        call(0x90,0x13,{18,static_cast<int32_t>(0x80c81428u)});wait(); // live secondary only
        filter(1,2,65535,0xc9138f);wait(); // exact unchanged slot
        filter(0,0,0,0);filter(1,0,0,0);wait(); // return to real direct ARGB
        call(0x90,0x11,{18,3,2,2});wait(); // stale secondary generation
    }else if(argb_cache){
        size_t phase=0;
        for(const auto& q:SPRITE_MODE1_ARGB_CACHE_PHASES){
            const int x=phase%3==0?-1:phase%3==1?799:10;
            emit_phase(q,x);++phase;
        }
    }else for(const auto& q:SPRITE_MODE1_PHASES)emit_phase(q,-1);
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);
    if(argb_cache||filtered)write_bgi_version_resource(root,2,72);
}

struct Session {
    const UrgalCoreApiV1& api;
    UrgalCoreHostInstance host;
    uint32_t render_mode;
    Session(const UrgalCoreApiV1& api, const fs::path& game, const fs::path& save, uint32_t mode = URGAL_RENDER_MODE_CPU_FRAMEBUFFER) : api(api), render_mode(mode) {
        host.api = &api;
        host.game_dir = to_utf8(game);
        host.save_dir = save.empty() ? "" : to_utf8(save);
        if (!save.empty()) fs::create_directories(save);
        urgal::gdext::core_host::init_host_tables(&host);
    }
    UrgalCreateDescV1 desc() {
        return {sizeof(UrgalCreateDescV1), URGAL_ENGINE_ETHORNELL, URGAL_NLS_SHIFT_JIS,
            render_mode, 320, 240, 48000, 2, host.game_dir.c_str(),
            host.save_dir.c_str(), &host.vfs.owned_read.base, &host.host_cb};
    }
    int create() {
        auto d = desc();
        return api.create(&d, &host.core_instance);
    }
    UrgalStepResultV1 step(uint64_t us) {
        UrgalStepResultV1 result{sizeof(result), 0, 0, 0, 0};
        const auto status = api.step(host.core_instance, us, &result);
        if (status) std::fprintf(stderr, "step %d: %s\n", status, api.last_error(host.core_instance));
        assert(status == 0);
        return result;
    }
    UrgalFramebufferViewV1 acquire() {
        UrgalFramebufferViewV1 view{};
        view.struct_size = sizeof(view);
        assert(api.acquire_framebuffer(host.core_instance, &view) == 0);
        assert(view.width && view.height && view.stride_bytes == view.width * 4 &&
               view.byte_len == static_cast<size_t>(view.stride_bytes) * view.height &&
               view.pixel_format == URGAL_PIXEL_FORMAT_RGBA8888 && view.pixels);
        return view;
    }
    void release(const UrgalFramebufferViewV1& view) { api.release_framebuffer(host.core_instance, &view); }
    std::vector<float> pcm(uint32_t frames) {
        std::vector<float> samples(frames * 2, 9.0f);
        const auto got = api.audio_pull_f32(host.core_instance, samples.data(), frames, 2);
        assert(got >= 0 && got <= static_cast<int32_t>(frames));
        samples.resize(static_cast<size_t>(got) * 2);
        return samples;
    }
};
}

static void check_prefix_gradient_contract(const UrgalCoreApiV1& api,const fs::path& root){
    uint64_t base_hash=0;
    for(int phase=0;phase<19;++phase){
        const auto game=root/("gradient-"+std::to_string(phase));
        prefix_gradient_fixture(game,phase);
        Session strict(api,game,root/("gradient-save-"+std::to_string(phase)),URGAL_RENDER_MODE_RENDER_IR);
        assert(strict.create()==0);
        const auto step=strict.step(16000);
        assert((step.flags&URGAL_STEP_FLAG_IR_DIRTY)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
        UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
        const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
        const auto count_key=[&](std::string_view key){size_t count=0,pos=0;while((pos=json.find(key,pos))!=std::string_view::npos){++count;pos+=key.size();}return count;};
        const auto displacement=phase>=5&&phase<=9&&phase!=8;
        const auto ripple=phase>=10&&phase<14;
        assert(view.texture_count==static_cast<uint32_t>(phase==6||ripple?3:(displacement?2:1))&&count_key("\"op\":\"texture\"")==1);
        const auto source=std::find_if(view.textures,view.textures+view.texture_count,[](const auto& item){return item.width==800&&item.height==600;});
        assert(source!=view.textures+view.texture_count);const auto& tex=*source;assert(tex.byte_len==800*600*4);
        uint64_t source_hash=0xcbf29ce484222325ULL;for(size_t j=0;j<tex.byte_len;++j)source_hash=(source_hash^tex.pixels[j])*0x100000001b3ULL;
        if(phase==0)base_hash=source_hash;else assert(source_hash==base_hash);
        const size_t gradients=phase<3?static_cast<size_t>(phase):static_cast<size_t>(phase==4||phase==7||phase==12);
        assert(count_key("\"op\":\"native_rgbx_prefix_gradient\"")==gradients);
        assert(count_key("\"profile\":\"bgi16562_rgbx_horizontal\"")==gradients);
        if(gradients>0){
            assert(json.find("\"op\":\"texture\"")<json.find("\"op\":\"native_rgbx_prefix_gradient\""));
            const auto first=json.find("\"radius\":7");assert(first!=std::string_view::npos&&json.find("\"clamp_edges\":true")<first);
            if(gradients==2){const auto second=json.find("\"radius\":256");assert(second>first&&second!=std::string_view::npos&&json.find("\"clamp_edges\":false",first)<second);}
        }
        const auto affines=static_cast<size_t>(phase==3||phase==4);
        assert(count_key("\"op\":\"native_rgbx_prefix_affine\"")==affines);
        if(affines){
            const auto affine=json.find("\"op\":\"native_rgbx_prefix_affine\"");
            assert(json.find("\"op\":\"texture\"")<affine);
            if(phase==4)assert(json.find("\"op\":\"native_rgbx_prefix_gradient\"")<affine);
            assert(json.find("\"profile\":\"bgi16562_rgbx_partition_invariant_fixed16\"")!=std::string_view::npos);
            assert(json.find(phase==3?"\"start\":[-65536,0]":"\"start\":[0,9830400]")!=std::string_view::npos);
            assert(json.find(phase==3?"\"step_y\":[0,65536]":"\"step_y\":[0,32768]")!=std::string_view::npos);
            assert(json.find(phase==3?"\"filter\":\"nearest\"":"\"filter\":\"bilinear_q4\"")!=std::string_view::npos);
        }
        assert(count_key("\"op\":\"native_rgbx_prefix_displacement\"")==static_cast<size_t>(displacement));
        if(displacement){
            const auto at=json.find("\"op\":\"native_rgbx_prefix_displacement\"");
            assert(json.find("\"op\":\"texture\"")<at&&json.find("\"profile\":\"bgi16562_rgbx_displacement\"")!=std::string_view::npos);
            assert(json.find(phase==7||phase==9?"\"level\":256":"\"level\":128")!=std::string_view::npos);
            assert(json.find(phase==6||phase==9?"\"bilinear\":true":"\"bilinear\":false")!=std::string_view::npos);
            assert(count_key("\"format\":4")==static_cast<size_t>(phase==6?2:1));
            if(phase==7)assert(json.find("\"op\":\"native_rgbx_prefix_gradient\"")<at);
            size_t first_count=0,second_count=0;
            for(uint32_t i=0;i<view.texture_count;++i){const auto& map=view.textures[i];if(&map==source)continue;
                assert(map.width==804&&map.height==603&&map.byte_len==804*603*4);
                const bool first=map.pixels[0]==32;
                const std::array<uint8_t,4> expected=first?std::array<uint8_t,4>{32,0,240,255}:std::array<uint8_t,4>{208,255,32,0};
                if(first)++first_count;else ++second_count;
                for(size_t j=0;j<map.byte_len;++j)assert(map.pixels[j]==expected[j%4]);
            }
            assert(first_count==static_cast<size_t>(phase!=9)&&second_count==static_cast<size_t>(phase==6||phase==9));
        }
        assert(count_key("\"op\":\"native_rgbx_prefix_ripple\"")==static_cast<size_t>(ripple));
        if(ripple){
            const auto at=json.find("\"op\":\"native_rgbx_prefix_ripple\"");
            assert(json.find("\"op\":\"texture\"")<at&&json.find("\"profile\":\"bgi16562_rgbx_ripple\"")!=std::string_view::npos);
            assert(json.find("\"wave_count\":3200")!=std::string_view::npos);
            assert(json.find(phase==10||phase==13?"\"filter\":\"nearest\"":"\"filter\":\"bilinear_q4\"")!=std::string_view::npos);
            assert(json.find(phase==11||phase==13?"\"clip_xy\":true":"\"clip_xy\":false")!=std::string_view::npos);
            if(phase==12)assert(json.find("\"op\":\"native_rgbx_prefix_gradient\"")<at);
            const auto map=std::find_if(view.textures,view.textures+view.texture_count,[](const auto& item){return item.width==8192&&item.height==118;});
            const auto waves=std::find_if(view.textures,view.textures+view.texture_count,[](const auto& item){return item.width==256&&item.height==13;});
            assert(map!=view.textures+view.texture_count&&waves!=view.textures+view.texture_count);
            assert(map->byte_len==8192*118*4&&waves->byte_len==256*13*4);
            const int mode=phase==11?2:(phase==12?3:(phase==13?1:0));
            for(size_t i=0;i<800u*600u;++i){
                const auto p=map->pixels+i*8;const auto x_axis=mode==0||mode==2;
                assert(p[0]==(x_axis?255:0)&&p[1]==(x_axis?127:0)&&p[2]==(x_axis?0:255)&&p[3]==(x_axis?0:127));
                const auto expected_phase=static_cast<uint16_t>((mode==1||mode==2?i%800:i/800)*4);
                assert(p[4]==static_cast<uint8_t>(expected_phase)&&p[5]==static_cast<uint8_t>(expected_phase>>8)&&p[6]==0&&p[7]==0);
            }
            constexpr std::array<int16_t,16> cycle{0,6,11,14,16,14,11,6,0,-6,-11,-14,-16,-14,-11,-6};
            for(size_t i=0;i<3200;++i){const auto q=waves->pixels+i*4;
                auto word=cycle[i%16];if(phase==13&&(i/16)%3!=1)word=static_cast<int16_t>(word/2);
                assert(q[0]==static_cast<uint8_t>(word)&&q[1]==static_cast<uint8_t>(static_cast<uint16_t>(word)>>8)&&q[2]==0&&q[3]==0);
            }
        }
        const size_t feedback=phase>=15?static_cast<size_t>(phase==18?2:1):0;
        assert(count_key("\"op\":\"native_rgbx_prefix_feedback\"")==feedback);
        if(feedback){
            const auto at=json.find("\"op\":\"native_rgbx_prefix_feedback\"");
            assert(json.find("\"op\":\"texture\"")<at);
            assert(count_key("\"profile\":\"bgi16562_rgbx_feedback\"")==feedback);
            assert(json.find("\"retained_scene\":false")!=std::string_view::npos);
            assert(json.find("\"alpha\":"+std::to_string(phase==15?128:(phase==16?0:256)))!=std::string_view::npos);
            assert(count_key("\"epoch\":\"1\"")==2);
            if(feedback==2)assert(count_key("\"epoch\":\"2\"")==2&&json.find("\"alpha\":64")!=std::string_view::npos);
        }
        api.release_render_ir(strict.host.core_instance,&view);
    }
    std::puts("ETHORNELL_NATIVE_PREFIX_FEEDBACK_ABI=PASS FOUR_ORDINARY_BP_PHASES ALPHA_ZERO_STILL_WRITES OWNER_ROSTER NO_CPU_TARGET_TEXTURE");
    std::puts("ETHORNELL_NATIVE_PREFIX_GRADIENT_ABI=PASS THREE_ORDINARY_BP_PHASES EXACT_PREFIX_SOURCE NO_CPU_TARGET_TEXTURE");
    std::puts("ETHORNELL_NATIVE_PREFIX_AFFINE_ABI=PASS TWO_ORDINARY_BP_PHASES SHARED_GRADIENT_ORDER EXACT_PREFIX_SOURCE");
    std::puts("ETHORNELL_NATIVE_PREFIX_DISPLACEMENT_ABI=PASS FIVE_ORDINARY_BP_PHASES RAW_LARGER_MAPS ENDPOINTS NO_CPU_TARGET_TEXTURE");
    std::puts("ETHORNELL_NATIVE_PREFIX_RIPPLE_ABI=PASS FIVE_ORDINARY_BP_PHASES EXACT_VECTOR_WAVE_LAYOUT STALE_NO_WRITE NO_CPU_TARGET_TEXTURE");
}

// Source-derived generated provider verifies the C ABI and native BP
// consumption. It is not a claim of hardware readback; that is the actual
// Godot resident oracle's independent responsibility.
struct BitmapWorkProof {
    unsigned calls=0;
    bool nonopaque=false,stateless=false;
    int priority_case=-1;
    uint64_t frame=0;
    Bytes prior,redrawn;
    static int32_t execute(void* opaque,const UrgalHostBitmapWorkRequestV1* r){
        auto& self=*static_cast<BitmapWorkProof*>(opaque);assert(r&&r->struct_size==sizeof(*r)&&r->request_id==self.calls+1);
        assert(r->frame_index==self.frame&&r->width==800&&r->height==600&&r->output_len==800*600*4&&r->output_rgba8);
        if(self.calls==0){
            assert(r->kind==URGAL_HOST_BITMAP_WORK_DRAW&&r->draw_plan&&r->draw_plan->texture_count==(self.priority_case==0?2u:(self.priority_case==2?3u:1u))&&r->draw_plan->command_count==(self.priority_case>=0&&!self.stateless?4u:3u));
            const auto begin=r->draw_plan->textures,end=begin+r->draw_plan->texture_count;
            const auto base=std::find_if(begin,end,[](const auto& t){return t.width==800&&t.height==600;});
            assert(base!=end);const auto& t=*base;assert(t.byte_len==r->output_len);
            const auto authored=self.stateless?std::array<uint8_t,4>{90,44,200,255}:std::array<uint8_t,4>{40,68,100,255};assert(std::equal(authored.begin(),authored.end(),t.pixels));
            const std::string_view json(reinterpret_cast<const char*>(r->draw_plan->command_bytes),r->draw_plan->command_byte_len);
            if(self.stateless){
                assert(json.find("native_rgbx_prefix_feedback")==std::string_view::npos&&json.find("\"feedback_owners\":[]")!=std::string_view::npos);
            }else assert(json.find("\"op\":\"native_rgbx_prefix_feedback\"")!=std::string_view::npos&&json.find("\"alpha\":128")!=std::string_view::npos);
            self.prior.resize(t.byte_len);self.redrawn.resize(t.byte_len);
            if(self.priority_case>=0){
                const std::array<std::string_view,4> ops{"native_rgbx_prefix_displacement","native_rgbx_prefix_gradient","native_rgbx_prefix_ripple","native_rgbx_prefix_affine"};
                const auto first=json.find(ops[static_cast<size_t>(self.priority_case)]),second=json.find("native_rgbx_prefix_feedback");
                assert(first!=std::string_view::npos);
                if(!self.stateless){
                    assert(second>first&&json.find("native_rgbx_prefix_feedback",second+1)==std::string_view::npos);
                    const auto command_end=json.find('}',second);
                    assert(command_end!=std::string_view::npos&&json.find("\"owner\":-1862270975",second)<command_end);
                    assert(json.find("\"owner\":-1862270976")!=std::string_view::npos); // roster retains excluded instance
                }
                const auto right=self.stateless?std::array<uint8_t,4>{18,20,125,255}:std::array<uint8_t,4>{220,15,106,255};
                assert(std::equal(right.begin(),right.end(),t.pixels+400*4));
                if(self.priority_case==0){
                    const auto map=std::find_if(begin,end,[](const auto& d){return d.width==804&&d.height==603;});
                    assert(map!=end&&map->byte_len==804*603*4&&json.find("\"level\":128")!=std::string_view::npos);
                    const std::array<uint8_t,4> expected{32,0,240,255};for(size_t j=0;j<map->byte_len;++j)assert(map->pixels[j]==expected[j%4]);
                }else if(self.priority_case==1){assert(json.find("\"radius\":3")!=std::string_view::npos);}
                else if(self.priority_case==2){
                    const auto map=std::find_if(begin,end,[](const auto& d){return d.width==8192&&d.height==118;});
                    const auto waves=std::find_if(begin,end,[](const auto& d){return d.width==256&&d.height==13;});
                    assert(map!=end&&waves!=end&&json.find("\"wave_count\":3200")!=std::string_view::npos);
                    for(size_t j=0;j<800u*600u;++j){
                        const auto p=map->pixels+j*8;const auto at=static_cast<uint16_t>((j/800)*4);
                        assert(p[0]==255&&p[1]==127&&p[2]==0&&p[3]==0&&p[4]==static_cast<uint8_t>(at)&&p[5]==static_cast<uint8_t>(at>>8)&&p[6]==0&&p[7]==0);
                    }
                    constexpr std::array<int16_t,16> cycle{0,6,11,14,16,14,11,6,0,-6,-11,-14,-16,-14,-11,-6};
                    for(size_t j=0;j<3200;++j){const auto v=waves->pixels+j*4;const auto word=cycle[j%16];
                        assert(v[0]==static_cast<uint8_t>(word)&&v[1]==static_cast<uint8_t>(static_cast<uint16_t>(word)>>8)&&v[2]==0&&v[3]==0);}
                }else{assert(json.find("\"start\":[-65536,0]")!=std::string_view::npos);}
            }
            // Independent native integer horizontal callback reference,
            // and two separate initial private histories. Only owner100
            // participates in the actual priority100 redraw.
            const int reciprocal=(131072+2*7)/7;
            for(size_t j=0;j<t.byte_len;++j){
                const auto calculate=[&](bool old)->int{
                    if(j%4==3)return 255;
                    int value=t.pixels[j];
                    if(self.priority_case<0)return value;
                    const int x=static_cast<int>((j/4)%800),y=static_cast<int>(j/3200);
                    const int channel=static_cast<int>(j%4);
                    const auto tap=[&](int px,int py,bool flat=false){
                        if(!flat&&(px<0||px>=800||py<0||py>=600))return 0;
                        const int at=py*800+px;
                        if(at<0||at>=800*600)return 0;
                        if(old){
                            constexpr std::array<int,3> left{40,68,100},right{220,15,106};
                            return (at%800<400?left:right)[static_cast<size_t>(channel)];
                        }
                        return static_cast<int>(t.pixels[static_cast<size_t>(at)*4+static_cast<size_t>(channel)]);
                    };
                    if(self.priority_case==0)value=tap(x+1,y-1);
                    else if(self.priority_case==1){
                        int sum=0;for(int q=x-3;q<=x+3;++q)sum+=tap(std::clamp(q,0,799),y)>>1;
                        value=std::min(255,(sum*reciprocal)>>16);
                    }else if(self.priority_case==2){
                        constexpr std::array<int16_t,16> cycle{0,6,11,14,16,14,11,6,0,-6,-11,-14,-16,-14,-11,-6};
                        const int v=32767*cycle[static_cast<size_t>(y*4)%16];
                        value=tap(x+(v>>16)+((v>>15)&1),y,true);
                    }else value=tap(x-1,y);
                    return value;
                };
                const int value=calculate(false),half=value>>1;
                if(self.stateless){
                    self.prior[j]=static_cast<uint8_t>(calculate(true));
                    self.redrawn[j]=static_cast<uint8_t>(value);
                }else{
                    self.prior[j]=j%4==3?255:static_cast<uint8_t>(self.priority_case>=0?half>>1:half);
                    self.redrawn[j]=j%4==3?255:static_cast<uint8_t>(half+((value-half)>>1));
                }
            }
            std::copy(self.redrawn.begin(),self.redrawn.end(),r->output_rgba8);
            if(self.nonopaque)r->output_rgba8[3]=254;
        }else{
            assert(self.calls==1&&r->kind==URGAL_HOST_BITMAP_WORK_RETAINED&&!r->draw_plan);
            std::copy(self.prior.begin(),self.prior.end(),r->output_rgba8);
        }
        ++self.calls;
        return URGAL_CORE_OK;
    }
};

static void check_bitmap_work_contract(const UrgalCoreApiV1& api,const UrgalHostBitmapWorkApiV1* work,const fs::path& root){
    assert(work&&work->enable&&work->abi_version==URGAL_HOST_BITMAP_WORK_VERSION_1);
    for(unsigned mode=0;mode<11;++mode){
        const auto game=root/("work-"+std::to_string(mode));
        const int effect=mode>=3?static_cast<int>((mode-3)%4):-1;
        const bool stateless=mode>=7;
        bitmap_work_fixture(game,mode==1,effect,stateless);
        Session session(api,game,root/("work-save-"+std::to_string(mode)),URGAL_RENDER_MODE_RENDER_IR);
        assert(session.create()==0);BitmapWorkProof proof;proof.nonopaque=mode==2;proof.priority_case=effect;proof.stateless=stateless;
        UrgalHostBitmapWorkCallbacksV1 cb{sizeof(cb),0,&proof,BitmapWorkProof::execute};
        auto bad=cb;bad.struct_size=4;
        assert(work->enable(session.host.core_instance,&bad)==URGAL_CORE_ERR_INVALID_ARG);
        assert(work->enable(session.host.core_instance,&cb)==0&&work->enable(session.host.core_instance,&cb)!=0);
        auto prior=session.step(16000);assert(prior.flags&URGAL_STEP_FLAG_IR_DIRTY);
        proof.frame=prior.frame_index+1;
        UrgalStepResultV1 next{sizeof(next),0,0,0,0};
        const auto status=api.step(session.host.core_instance,16000,&next);
        if(mode==1||mode==2){assert(status==URGAL_CORE_ERR_UNSUPPORTED&&proof.calls==mode-1);continue;}
        if(status!=0||proof.calls!=2||!(next.flags&URGAL_STEP_FLAG_IR_DIRTY))std::fprintf(stderr,"bitmap work status=%d calls=%u flags=%u reason=%s\n",status,proof.calls,next.flags,api.last_error(session.host.core_instance));
        assert(status==0&&proof.calls==2&&(next.flags&URGAL_STEP_FLAG_IR_DIRTY));
        const auto expect=[&](const Bytes& bytes){
            UrgalRenderIrViewV1 ir{};ir.struct_size=sizeof(ir);
            assert(api.acquire_render_ir(session.host.core_instance,&ir)==0&&ir.texture_count==1);
            const auto& t=ir.textures[0];assert(t.byte_len==bytes.size()&&std::equal(bytes.begin(),bytes.end(),t.pixels));
            api.release_render_ir(session.host.core_instance,&ir);
        };
        expect(proof.redrawn);
        assert(session.step(16000).flags&URGAL_STEP_FLAG_IR_DIRTY);
        expect(proof.prior);
    }
    std::puts("ETHORNELL_NATIVE_SCRIPT_BITMAP_ABI=PASS SYNCHRONOUS_DRAW_AND_RETAINED_DISTINCT EXACT_NEXT_OPCODE ALIAS_AND_NONOPAQUE_REFUSED");
    std::puts("ETHORNELL_NATIVE_SCRIPT_PRIORITY_ABI=PASS REAL_PACKED_ROOT_ORDER FOUR_EFFECT_CLASSES BEFORE_FEEDBACK EXCLUDED_PRIVATE_HISTORY");
    std::puts("ETHORNELL_NATIVE_STATELESS_BITMAP_ABI=PASS FOUR_PURE_PREFIX_CLASSES LIVE_REDRAW RELEASED_PRIOR_RETAINED NO_HISTORY");
}

struct PlainRetainedProof {
    unsigned calls=0;
    bool cold=false;
    static int32_t execute(void* opaque,const UrgalHostBitmapWorkRequestV1* r){
        auto& proof=*static_cast<PlainRetainedProof*>(opaque);
        assert(r&&r->request_id==1&&r->frame_index==(proof.cold?1u:2u)&&r->kind==URGAL_HOST_BITMAP_WORK_RETAINED
            &&!r->draw_plan&&r->width==800&&r->height==600&&r->output_len==800u*600u*4);
        ++proof.calls;
        if(proof.cold)return URGAL_CORE_ERR_UNSUPPORTED;
        constexpr std::array<uint8_t,4> expected{40,68,100,255};
        for(size_t j=0;j<r->output_len;++j)r->output_rgba8[j]=expected[j%4];
        return URGAL_CORE_OK;
    }
};
static void check_plain_retained_contract(const UrgalCoreApiV1& api,const UrgalHostBitmapWorkApiV1* work,const fs::path& root){
    assert(work&&work->enable);
    for(unsigned mode=0;mode<3;++mode){
        const bool cold=mode==2;
        const auto game=root/("retained-plain-"+std::to_string(mode));
        plain_retained_fixture(game,cold);
        Session session(api,game,root/("retained-save-"+std::to_string(mode)),URGAL_RENDER_MODE_RENDER_IR);
        assert(session.create()==0);
        PlainRetainedProof proof;proof.cold=cold;
        UrgalHostBitmapWorkCallbacksV1 cb{sizeof(cb),0,&proof,PlainRetainedProof::execute};
        if(mode!=1)assert(work->enable(session.host.core_instance,&cb)==0);
        if(!cold)assert(session.step(16000).flags&URGAL_STEP_FLAG_IR_DIRTY);
        UrgalStepResultV1 step{sizeof(step),0,0,0,0};
        const auto status=api.step(session.host.core_instance,16000,&step);
        if(mode==0){
            if(status!=0||proof.calls!=1){
                std::fprintf(stderr,"plain retained actual status=%d callbacks=%u flags=%u\n",status,proof.calls,step.flags);
                if(status==0){
                    UrgalRenderIrViewV1 wrong{};wrong.struct_size=sizeof(wrong);
                    if(api.acquire_render_ir(session.host.core_instance,&wrong)==0){
                        if(wrong.texture_count&&wrong.textures[0].byte_len>=4){
                            const auto* p=wrong.textures[0].pixels;
                            std::fprintf(stderr,"plain retained generated observed RGBA=%u,%u,%u,%u expected=40,68,100,255\n",p[0],p[1],p[2],p[3]);
                        }
                        api.release_render_ir(session.host.core_instance,&wrong);
                    }
                }
            }
            assert(status==0&&proof.calls==1&&(step.flags&URGAL_STEP_FLAG_IR_DIRTY));
            UrgalRenderIrViewV1 ir{};ir.struct_size=sizeof(ir);
            assert(api.acquire_render_ir(session.host.core_instance,&ir)==0&&ir.texture_count==1);
            const auto& t=ir.textures[0];assert(t.byte_len==800u*600u*4);
            constexpr std::array<uint8_t,4> expected{40,68,100,255};
            for(size_t j=0;j<t.byte_len;++j)assert(t.pixels[j]==expected[j%4]);
            api.release_render_ir(session.host.core_instance,&ir);
        }else{
            assert(status==URGAL_CORE_ERR_UNSUPPORTED&&proof.calls==(cold?1u:0u));
        }
    }
    std::puts("ETHORNELL_NATIVE_PLAIN_RETAINED_ABI=PASS SAME_SOURCE_MUTATION ACTUAL_OLD_BITMAP NO_CAPABILITY_AND_COLD_REFUSED");
}

struct BackgroundWorkProof {
    int family=0;
    unsigned calls=0;
    Bytes expected;
    static Bytes expected_pixels(int family){
        const std::array<uint8_t,4> left{90,44,200,255},right{18,20,125,255};
        Bytes expected(800u*600u*4);
        for(size_t j=0;j<expected.size();++j){
            if(j%4==3){expected[j]=255;continue;}
            const int x=static_cast<int>((j/4)%800),y=static_cast<int>(j/3200);const size_t c=j%4;
            const auto tap=[&](int px,int py){if(px<0||px>=800||py<0||py>=600)return 0;return static_cast<int>((px<400?left:right)[c]);};
            int value=tap(x,y);
            if(family==2){
                int sum=0;for(int q=x-3;q<=x+3;++q)sum+=tap(std::clamp(q,0,799),y)>>1;
                value=std::min(255,(sum*((131072+14)/7))>>16);
            }else if(family==3)value=tap(x+1,y-1);
            else if(family==4){
                constexpr std::array<int16_t,16> cycle{0,6,11,14,16,14,11,6,0,-6,-11,-14,-16,-14,-11,-6};
                const int d=32767*cycle[static_cast<size_t>(y*4)%16];
                const int at=y*800+x+(d>>16)+((d>>15)&1);
                value=at>=0&&at<800*600?static_cast<int>((at%800<400?left:right)[c]):0;
            }else if(family==5){
                // Independent exact native 0x10004 stretch reciprocal:
                // trunc((400-400*65536/65540)*65536)=1599, y=1199.
                const int qx=1599+65532*x,qy=1199+65532*y;
                const int xx=qx>>16,yy=qy>>16,fx=(qx>>12)&15,fy=(qy>>12)&15;
                const int a=tap(xx,yy),b=tap(xx+1,yy),d=tap(xx,yy+1),e=tap(xx+1,yy+1);
                const int top=a+(((b-a)*fx)>>4),bottom=d+(((e-d)*fx)>>4);
                value=top+(((bottom-top)*fy)>>4);
            }else if(family==6)value=tap((200*65536+32768*x+32768)>>16,(150*65536+32768*y+32768)>>16);
            else if(family==7)value=tap((x/27)*27,(y/27)*27);
            else if(family==8||family==9){
                constexpr std::array<uint8_t,3> secondary{64,129,240};
                value+=(static_cast<int>(secondary[c])-value)*64>>7;
            }else if(family==10){
                constexpr std::array<uint8_t,3> tr{64,129,240},bl{160,128,32},br{29,128,66};
                value=y<300?(x<400?right[c]:tr[c]):(x<400?bl[c]:br[c]);
            }else if(family==11||family==12)value>>=1;
            expected[j]=static_cast<uint8_t>(value);
        }
        return expected;
    }
    static int32_t execute(void* opaque,const UrgalHostBitmapWorkRequestV1* r){
        auto& proof=*static_cast<BackgroundWorkProof*>(opaque);assert(r&&r->request_id==1&&r->frame_index==2&&
            r->kind==URGAL_HOST_BITMAP_WORK_DRAW&&r->draw_plan&&r->width==800&&r->height==600&&r->output_len==800u*600u*4);
        const unsigned count=proof.family==10?4u:(proof.family==3||proof.family==8||proof.family==9||proof.family==11?2u:(proof.family==4?3u:1u));
        const unsigned commands=proof.family==10?5u:(proof.family==8||proof.family==9||proof.family==11?3u:2u);
        assert(r->draw_plan->command_count==commands&&r->draw_plan->texture_count==count);
        const std::array<uint8_t,4> left{90,44,200,255},right{18,20,125,255};
        const auto begin=r->draw_plan->textures,end=begin+r->draw_plan->texture_count;
        const auto base=std::find_if(begin,end,[&](const auto& t){return t.width==800&&t.height==600&&t.byte_len==r->output_len&&std::equal(left.begin(),left.end(),t.pixels);});
        assert(base!=end);
        for(size_t j=0;j<base->byte_len;++j)assert(base->pixels[j]==(((j/4)%800<400)?left:right)[j%4]);
        const std::string_view json(reinterpret_cast<const char*>(r->draw_plan->command_bytes),r->draw_plan->command_byte_len);
        assert(json.find("\"feedback_owners\":[]")!=std::string_view::npos&&json.find("native_rgbx_prefix_feedback")==std::string_view::npos);
        if(proof.family==2){
            assert(json.find("horizontal_q16")!=std::string_view::npos&&json.find("\"level\":3")!=std::string_view::npos&&json.find("\"clamp_edges\":true")!=std::string_view::npos);
        }else if(proof.family==3){
            assert(json.find("\"kind\":\"displacement\"")!=std::string_view::npos&&json.find("\"level\":128")!=std::string_view::npos);
            const auto map=std::find_if(begin,end,[&](const auto& t){return &t!=&*base;});
            assert(map!=end&&map->width==800&&map->height==600&&map->byte_len==r->output_len);
            const std::array<uint8_t,4> words{32,0,240,255};for(size_t j=0;j<map->byte_len;++j)assert(map->pixels[j]==words[j%4]);
        }else if(proof.family==4){
            assert(json.find("background_vector")!=std::string_view::npos&&json.find("\"source_translation\":[0,0]")!=std::string_view::npos
                &&json.find("\"wave_count\":3200")!=std::string_view::npos);
            const auto map=std::find_if(begin,end,[](const auto& d){return d.width==8192&&d.height==118;});
            const auto waves=std::find_if(begin,end,[](const auto& d){return d.width==256&&d.height==13;});
            assert(map!=end&&waves!=end);
            for(size_t j=0;j<800u*600u;++j){
                const auto q=map->pixels+j*8;const auto at=static_cast<uint16_t>((j/800)*4);
                assert(q[0]==255&&q[1]==127&&q[2]==0&&q[3]==0&&q[4]==static_cast<uint8_t>(at)&&q[5]==static_cast<uint8_t>(at>>8)&&q[6]==0&&q[7]==0);
            }
            constexpr std::array<int16_t,16> cycle{0,6,11,14,16,14,11,6,0,-6,-11,-14,-16,-14,-11,-6};
            for(size_t j=0;j<3200;++j){const auto q=waves->pixels+j*4;const auto word=cycle[j%16];
                assert(q[0]==static_cast<uint8_t>(word)&&q[1]==static_cast<uint8_t>(static_cast<uint16_t>(word)>>8)&&q[2]==0&&q[3]==0);}
        }else if(proof.family==5||proof.family==6){
            assert(json.find("background_fixed16")!=std::string_view::npos&&json.find("\"destination\":[0,0,800,600]")!=std::string_view::npos);
            if(proof.family==5)assert(json.find("\"start\":[1599,1199]")!=std::string_view::npos&&json.find("\"step_x\":[65532,0]")!=std::string_view::npos&&json.find("\"step_y\":[0,65532]")!=std::string_view::npos&&json.find("\"filter\":\"bilinear_q4\"")!=std::string_view::npos);
            else assert(json.find("\"start\":[13107200,9830400]")!=std::string_view::npos&&json.find("\"step_x\":[32768,0]")!=std::string_view::npos&&json.find("\"step_y\":[0,32768]")!=std::string_view::npos&&json.find("\"filter\":\"nearest\"")!=std::string_view::npos);
        }else if(proof.family==7){
            assert(json.find("\"kind\":\"mosaic\"")!=std::string_view::npos&&json.find("\"level\":26")!=std::string_view::npos
                &&json.find("\"average\":false")!=std::string_view::npos&&json.find("\"transparency\":0")!=std::string_view::npos);
        }else if(proof.family==12){
            assert(json.find("\"kind\":\"backml_fixed16\"")!=std::string_view::npos
                &&json.find("\"native_bitmap_format\":1,\"native_bitmap_parameter\":128,\"native_blend\":192")!=std::string_view::npos
                &&json.find("\"start\":[0,0]")!=std::string_view::npos
                &&json.find("\"step_x\":[65536,0]")!=std::string_view::npos
                &&json.find("\"step_y\":[0,65536]")!=std::string_view::npos);
        }else if(proof.family==11){
            const auto clear=std::find_if(begin,end,[](const auto& d){
                const std::array<uint8_t,4> black{0,0,0,255};
                return d.width==1&&d.height==1&&d.byte_len==4&&std::equal(black.begin(),black.end(),d.pixels);
            });
            assert(clear!=end);
            assert(json.find("\"blend\":\"replace\"")!=std::string_view::npos
                &&json.find("\"kind\":\"backml_direct_fixed16\"")!=std::string_view::npos
                &&json.find("\"native_bitmap_parameter\":128")!=std::string_view::npos
                &&json.find("\"start\":[0,0]")!=std::string_view::npos);
        }else if(proof.family>=8){
            const auto check_solid=[&](std::array<uint8_t,4> color){
                const auto source=std::find_if(begin,end,[&](const auto& d){return d.width==800&&d.height==600&&std::equal(color.begin(),color.end(),d.pixels);});
                assert(source!=end);
                for(size_t j=0;j<source->byte_len;++j)assert(source->pixels[j]==color[j%4]);
            };
            check_solid({64,129,240,255});
            if(proof.family==10){check_solid({160,128,32,255});check_solid({29,128,66,255});}
            else {
                const auto secondary=json.find("\"native_bitmap_format\":1,\"native_bitmap_parameter\":0,\"native_blend\":128");
                const auto primary=json.find(proof.family==8?"\"native_bitmap_format\":1,\"native_bitmap_parameter\":128,\"native_blend\":240,":"\"native_bitmap_format\":1,\"native_bitmap_parameter\":128,\"native_blend\":1,");
                if(secondary==std::string_view::npos||primary==std::string_view::npos||secondary>=primary)
                    std::fprintf(stderr,"unexpected authored pair plan=%.*s\n",static_cast<int>(json.size()),json.data());
                assert(secondary!=std::string_view::npos&&primary!=std::string_view::npos&&secondary<primary);
            }
        }else assert(json.find("\"blend\":\"replace\"")!=std::string_view::npos);
        proof.expected=expected_pixels(proof.family);
        std::copy(proof.expected.begin(),proof.expected.end(),r->output_rgba8);++proof.calls;return URGAL_CORE_OK;
    }
};
static void check_background_work_case(const UrgalCoreApiV1& api,const UrgalHostBitmapWorkApiV1* work,const fs::path& root,int family,bool excluded=false,bool alias=false,bool unqualified=false,int missing_base=0){
    const auto suffix=std::to_string(family)+(excluded?"-excluded":(alias?"-alias":(unqualified?"-unqualified":"")))+"-"+std::to_string(missing_base);
    const auto game=root/("background-work-"+suffix);background_work_fixture(game,family,excluded,alias,unqualified,missing_base);
    Session session(api,game,root/("background-save-"+suffix),URGAL_RENDER_MODE_RENDER_IR);
    const auto created=session.create();if(created!=0)std::fprintf(stderr,"background fixture create=%d reason=%s\n",created,api.last_error(session.host.core_instance));
    assert(created==0);
    BackgroundWorkProof proof;proof.family=family;
    UrgalHostBitmapWorkCallbacksV1 cb{sizeof(cb),0,&proof,BackgroundWorkProof::execute};
    assert(work&&work->enable&&work->enable(session.host.core_instance,&cb)==0);
    assert(session.step(16000).flags&URGAL_STEP_FLAG_IR_DIRTY);
    UrgalStepResultV1 next{sizeof(next),0,0,0,0};
    const auto status=api.step(session.host.core_instance,16000,&next);
    if(excluded||alias||unqualified||missing_base){assert(status==URGAL_CORE_ERR_UNSUPPORTED&&proof.calls==0);return;}
    if(status!=0||proof.calls!=1){
        std::fprintf(stderr,"background current family=%d status=%d calls=%u flags=%u reason=%s\n",family,status,proof.calls,next.flags,api.last_error(session.host.core_instance));
        if(status==0){
            UrgalRenderIrViewV1 wrong{};wrong.struct_size=sizeof(wrong);
            if(api.acquire_render_ir(session.host.core_instance,&wrong)==0){
                if(wrong.texture_count==1){
                    const auto expected=BackgroundWorkProof::expected_pixels(family);
                    const auto& t=wrong.textures[0];size_t unequal=0;
                    if(t.byte_len==expected.size())for(size_t j=0;j<expected.size();++j)unequal+=size_t(t.pixels[j]!=expected[j]);
                    std::fprintf(stderr,"background old generated bytes=%zu unequal=%zu expected_size=%zu\n",t.byte_len,unequal,expected.size());
                }
                api.release_render_ir(session.host.core_instance,&wrong);
            }
        }
    }
    assert(status==0&&proof.calls==1&&(next.flags&URGAL_STEP_FLAG_IR_DIRTY));
    UrgalRenderIrViewV1 ir{};ir.struct_size=sizeof(ir);assert(api.acquire_render_ir(session.host.core_instance,&ir)==0&&ir.texture_count==1);
    const auto& t=ir.textures[0];assert(t.byte_len==proof.expected.size()&&std::equal(proof.expected.begin(),proof.expected.end(),t.pixels));
    api.release_render_ir(session.host.core_instance,&ir);
}
static void check_background_work_contract(const UrgalCoreApiV1& api,const UrgalHostBitmapWorkApiV1* work,const fs::path& root){
    for(int family=0;family<13;++family)check_background_work_case(api,work,root,family);
    check_background_work_case(api,work,root,0,true);
    check_background_work_case(api,work,root,0,false,true);
    check_background_work_case(api,work,root,4,false,false,true);
    check_background_work_case(api,work,root,5,false,false,true);
    check_background_work_case(api,work,root,7,false,false,true);
    std::puts("ETHORNELL_NATIVE_BACKGROUND_WORK_ABI=PASS FOUR_FULL_SINGLETONS EXACT_SELECTED_SOURCE NO_INITIAL_OVERWRITE_AND_ALIAS_REFUSED");
    std::puts("ETHORNELL_NATIVE_BACKGROUND_WORK_GROUP2_ABI=PASS RPL_STR_RTT_UNLINKED_MSC EXACT_COEFFICIENTS TRANSLATED_NODRAW_LINKED_REFUSED");
    check_background_work_case(api,work,root,8,false,false,true);
    check_background_work_case(api,work,root,9,false,false,true);
    check_background_work_case(api,work,root,10,false,false,true);
    std::puts("ETHORNELL_NATIVE_BACKGROUND_WORK_GROUP3_ABI=PASS LIVE_RGB1_BACKB_BACKF_AND_BACKS EXACT_ROLE_COVERAGE");
    check_background_work_case(api,work,root,11,false,false,true);
    check_background_work_case(api,work,root,11,false,false,false,1);
    check_background_work_case(api,work,root,11,false,false,false,2);
    std::puts("ETHORNELL_NATIVE_BACKGROUND_WORK_GROUP4_ABI=PASS BACKML_EXPLICIT_CURRENT_CLEAR NO_INITIAL_WRITE_STALE_ABSENT_REFUSED");
    check_background_work_case(api,work,root,12,false,false,true);
    std::puts("ETHORNELL_NATIVE_BACKGROUND_WORK_GROUP5_ABI=PASS BACKML_RGB1_C0_FULL_IDENTITY PARTIAL_REFUSED");
}

int main(int argc, char** argv) {
    // Reuse the exact source-authored fixture for ordinary Godot launcher
    // acceptance, without copying an installed game or duplicating bytecode.
    if ((argc == 4 || argc == 5) && std::string_view(argv[1]) == "--fixture") {
        const fs::path root(argv[2]);
        assert(fs::create_directory(root));
        auto tone = read(fs::path(argv[3]));
        assert(tone.size() == 4630 && std::string(tone.begin(), tone.begin() + 4) == "OggS");
        const auto mode = argc == 5 ? std::string_view(argv[4]) : std::string_view{};
        assert(mode.empty() || mode == "blue" || mode == "touch");
        fixture(root, 0x81, &tone, true, mode == "blue", false, mode == "touch");
        return 0;
    }
    if (argc == 4 && std::string_view(argv[1]) == "--host-message-fixture") {
        fs::create_directories(argv[2]);
        const auto def=std::string_view(argv[3]);
        assert(def=="first" || def=="second");
        host_message_fixture(argv[2],0,def=="first");
        return 0;
    }
    if ((argc == 4 || argc == 5) && std::string_view(argv[1]) == "--timed-fixture") {
        const fs::path root(argv[2]);
        assert(fs::create_directory(root));
        const auto duration = std::string_view(argv[3]);
        assert(duration == "128" || duration == "160");
        assert(argc == 4 || std::string_view(argv[4]) == "native-f0");
        timed_fixture(root, duration == "128" ? 128 : 160, argc == 5);
        return 0;
    }
    if (argc == 3 && (std::string_view(argv[1]) == "--backb-fixture" || std::string_view(argv[1]) == "--backf-fixture"
            || std::string_view(argv[1]) == "--backf-sentinel-fixture" || std::string_view(argv[1]) == "--backf-masked-fixture")) {
        const fs::path root(argv[2]);
        assert(fs::create_directory(root));
        const auto mode=std::string_view(argv[1]);
        background_fixture(root,mode=="--backb-fixture"?BackgroundFixture::BackB:
            mode=="--backf-fixture"?BackgroundFixture::BackF:mode=="--backf-sentinel-fixture"?BackgroundFixture::BackFSentinel:BackgroundFixture::BackFMasked);
        return 0;
    }
    if(argc==3&&std::string_view(argv[1])=="--current-back-masked-pair-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));current_back_pair_fixture(root,true);return 0;
    }
    if(argc==3&&std::string_view(argv[1])=="--current-back-pair-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));current_back_pair_fixture(root);return 0;
    }
    if (argc==3&&(std::string_view(argv[1])=="--backn-fixture"||std::string_view(argv[1])=="--backn-current-fixture")) {
        const fs::path root(argv[2]);assert(fs::create_directory(root));backn_fixture(root,std::string_view(argv[1])=="--backn-current-fixture");return 0;
    }
    if (argc==3&&(std::string_view(argv[1])=="--window-selector-fixture"||std::string_view(argv[1])=="--window-current-selector-fixture")){
        const fs::path root(argv[2]);assert(fs::create_directory(root));window_selector_fixture(root,std::string_view(argv[1])=="--window-current-selector-fixture");return 0;
    }
    if (argc==3&&std::string_view(argv[1])=="--mode5-mip-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));mode5_mip_fixture(root);return 0;
    }
    if(argc==3&&std::string_view(argv[1])=="--particle-current-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));particle_current_fixture(root);return 0;
    }
    if(argc==3&&std::string_view(argv[1])=="--rain-owned-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));rain_owned_fixture(root);return 0;
    }
    if(argc==3&&std::string_view(argv[1])=="--mode5-fractional-identity-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));mode5_fractional_identity_fixture(root);return 0;
    }
    if (argc == 3 && (std::string_view(argv[1]) == "--sprite-mode1-fixture"||std::string_view(argv[1])=="--sprite-mode1-argb-cache-fixture"||std::string_view(argv[1])=="--sprite-mode1-filter-fixture"||std::string_view(argv[1])=="--mode5-identity-fixture")){
        const fs::path root(argv[2]);assert(fs::create_directory(root));sprite_mode1_fixture(root,std::string_view(argv[1])=="--sprite-mode1-argb-cache-fixture",false,std::string_view(argv[1])=="--sprite-mode1-filter-fixture"||std::string_view(argv[1])=="--mode5-identity-fixture",std::string_view(argv[1])=="--mode5-identity-fixture");return 0;
    }
    if (argc == 3 && std::string_view(argv[1]) == "--backs-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));backs_fixture(root);return 0;
    }
    if (argc==3&&std::string_view(argv[1])=="--transformed-current-selectors-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));plain_filter_fixture(root,0,true,true);return 0;
    }
    if(argc==3&&std::string_view(argv[1])=="--current-plain-aux-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));current_plain_aux_fixture(root);return 0;
    }
    if (argc==3&&std::string_view(argv[1])=="--plain-current-selectors-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));plain_filter_fixture(root,0,true);return 0;
    }
    if (argc == 3 && std::string_view(argv[1])=="--plain-argb-filter-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));plain_filter_fixture(root);return 0;
    }
    if (argc == 3 && (std::string_view(argv[1])=="--fixed16-filter-fixture"||std::string_view(argv[1])=="--fixed16-argb-filter-fixture")){
        const fs::path root(argv[2]);assert(fs::create_directory(root));fixed16_filter_fixture(root,std::string_view(argv[1])=="--fixed16-argb-filter-fixture"?1:0);return 0;
    }
    if (argc == 3 && std::string_view(argv[1])=="--mode6-current-selectors-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));mode6_native_fixture(root,2,72,false,false,1);return 0;
    }
    if (argc == 3 && std::string_view(argv[1])=="--mode6-filter-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));mode6_native_fixture(root,2,72,false,true);return 0;
    }
    if (argc == 3 && (std::string_view(argv[1]) == "--mode6-native-fixture" || std::string_view(argv[1])=="--mode6-deform-fixture")){
        const fs::path root(argv[2]);assert(fs::create_directory(root));mode6_native_fixture(root,2,72,std::string_view(argv[1])=="--mode6-deform-fixture");return 0;
    }
    if(argc==3&&(std::string_view(argv[1])=="--mode5-dual-filter-fixture"||std::string_view(argv[1])=="--mode6-dual-filter-fixture"||std::string_view(argv[1])=="--mode6-dual-mip-filter-fixture")){
        const fs::path root(argv[2]);assert(fs::create_directory(root));const auto flavor=std::string_view(argv[1]);
        if(flavor=="--mode5-dual-filter-fixture")mode5_dual_fixture(root,true,true);
        else if(flavor=="--mode6-dual-filter-fixture")mode6_dual_fixture(root,0,true,true);
        else mode6_dual_mip_fixture(root,true,true);
        return 0;
    }
    if (argc == 3 && (std::string_view(argv[1]) == "--mode6-dual-fixture"||std::string_view(argv[1])=="--mode6-dual-argb-fixture")){
        const fs::path root(argv[2]);assert(fs::create_directory(root));mode6_dual_fixture(root,0,std::string_view(argv[1])=="--mode6-dual-argb-fixture");return 0;
    }
    if (argc == 3 && (std::string_view(argv[1]) == "--mode6-dual-mip-fixture"||std::string_view(argv[1])=="--mode6-dual-mip-argb-fixture")){
        const fs::path root(argv[2]);assert(fs::create_directory(root));mode6_dual_mip_fixture(root,std::string_view(argv[1])=="--mode6-dual-mip-argb-fixture");return 0;
    }
    if (argc == 3 && std::string_view(argv[1]) == "--backml-version-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));backml_version_fixture(root);return 0;
    }
    if (argc == 3 && std::string_view(argv[1]) == "--backml-argb-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));backml_argb_fixture(root);return 0;
    }
    if (argc == 3 && std::string_view(argv[1]) == "--backml-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));backml_fixture(root);return 0;
    }
    if (argc == 3 && std::string_view(argv[1]) == "--backaffine-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));backaffine_fixture(root);return 0;
    }
    if (argc == 3 && std::string_view(argv[1]) == "--backdst-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));backdst_fixture(root);return 0;
    }
    if (argc == 3 && std::string_view(argv[1]) == "--backmsc-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));backmsc_fixture(root);return 0;
    }
    if (argc == 3 && std::string_view(argv[1]) == "--backgrd-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));backgrd_fixture(root);return 0;
    }
    if (argc == 3 && std::string_view(argv[1]) == "--backd-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));backd_fixture(root);return 0;
    }
    if (argc == 3 && std::string_view(argv[1]) == "--backrpl-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));backrpl_fixture(root);return 0;
    }
    if (argc==3&&std::string_view(argv[1])=="--sprite-vector-current-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));sprite_vector_current_fixture(root);return 0;
    }
    if (argc == 3 && std::string_view(argv[1]) == "--sprite-vector-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));sprite_vector_fixture(root);return 0;
    }
    if (argc==3 && std::string_view(argv[1])=="--sprite-mask-current-filter-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));sprite_mask_current_filter_fixture(root);return 0;
    }
    if (argc == 3 && std::string_view(argv[1]) == "--sprite-mask-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));sprite_mask_fixture(root);return 0;
    }
    if(argc==3&&std::string_view(argv[1])=="--mode5-deform-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));mode5_deform_fixture(root);return 0;
    }
    if(argc==3&&(std::string_view(argv[1])=="--mode5-dual-fixture"||std::string_view(argv[1])=="--mode5-dual-argb-fixture")){
        const fs::path root(argv[2]);assert(fs::create_directory(root));mode5_dual_fixture(root,std::string_view(argv[1])=="--mode5-dual-argb-fixture");return 0;
    }
    if (argc==3&&(std::string_view(argv[1])=="--mode2-nearest-fixture"||std::string_view(argv[1])=="--mode5-raw-fixture")){
        const fs::path root(argv[2]);assert(fs::create_directory(root));mode2_nearest_fixture(root,std::string_view(argv[1])=="--mode5-raw-fixture");return 0;
    }
    if (argc == 3 && std::string_view(argv[1]) == "--blend-selector-fixture") {
        const fs::path root(argv[2]);
        assert(fs::create_directory(root));
        blend_selector_fixture(root);
        return 0;
    }
    if (argc == 6 && std::string_view(argv[1]) == "--writer-scope") {
        auto loaded = urgal::UrgalCoreLoader::instance().load(argv[2]);
        assert(loaded.ok());
        Session session(*loaded.api, fs::canonical(argv[3]), fs::absolute(argv[4]));
        const auto mode = std::string_view(argv[5]);
        const auto status = session.create();
        if (mode == "busy") {
            assert(status == URGAL_CORE_ERR_IO && !session.host.core_instance);
            assert(session.host.save_writer_token == 0 && !session.host.save_writer.active());
            assert(!session.host.message_boxes.empty() &&
                session.host.message_boxes.back() == "The installation save root is already in use");
            std::puts("WRITER_BUSY=PASS");
            return 0;
        }
        assert(mode == "open" || mode == "hold");
        assert(status == 0 && session.host.save_writer_token != 0);
        assert(session.step(16000).flags & URGAL_STEP_FLAG_FRAME_DIRTY);
        auto view = session.acquire();
        assert(view.width == 800 && view.height == 600 && view.pixels[0] == 200);
        session.release(view);
        if (mode == "hold") {
            std::puts("WRITER_READY");
            std::fflush(stdout);
            std::string release;
            assert(std::getline(std::cin, release) && release == "release");
        }
        session.host.destroy_instance();
        assert(!session.host.save_writer.active() && session.host.save_writer_token == 0);
        std::puts("WRITER_OPEN=PASS");
        return 0;
    }
    if(argc==4&&std::string_view(argv[1])=="--prefix-effect-fixture"){
        const fs::path root(argv[2]);const int phase=std::stoi(argv[3]);
        assert((phase==1||phase==3||phase==5||phase==10||phase==15)&&fs::create_directory(root));
        prefix_gradient_fixture(root,phase);return 0;
    }
    if(argc==4&&std::string_view(argv[1])=="--bitmap-background-fixture"){
        const fs::path root(argv[2]);const auto family=std::stoi(argv[3]);assert(family>=0&&family<13&&fs::create_directory(root));background_work_fixture(root,family);return 0;
    }
    if(argc==4&&std::string_view(argv[1])=="--bitmap-background-contract"){
        auto loaded=urgal::UrgalCoreLoader::instance().load(argv[2]);assert(loaded.ok());
        Scratch scratch;check_background_work_case(*loaded.api,loaded.host_bitmap_work,scratch.path,std::stoi(argv[3]));return 0;
    }
    if(argc==3&&std::string_view(argv[1])=="--bitmap-retained-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));plain_retained_fixture(root,false);return 0;
    }
    if(argc==3&&std::string_view(argv[1])=="--bitmap-work-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));bitmap_work_fixture(root,false);return 0;
    }
    if(argc==4&&(std::string_view(argv[1])=="--bitmap-priority-fixture"||std::string_view(argv[1])=="--bitmap-stateless-fixture")){
        const fs::path root(argv[2]);const int mode=std::stoi(argv[3]);assert(mode>=0&&mode<=3&&fs::create_directory(root));bitmap_work_fixture(root,false,mode,std::string_view(argv[1])=="--bitmap-stateless-fixture");return 0;
    }
    if(argc==3&&std::string_view(argv[1])=="--prefix-gradient-contract"){
        auto loaded=urgal::UrgalCoreLoader::instance().load(argv[2]);assert(loaded.ok());
        Scratch scratch;check_prefix_gradient_contract(*loaded.api,scratch.path);check_bitmap_work_contract(*loaded.api,loaded.host_bitmap_work,scratch.path);check_plain_retained_contract(*loaded.api,loaded.host_bitmap_work,scratch.path);check_background_work_contract(*loaded.api,loaded.host_bitmap_work,scratch.path);return 0;
    }
    assert(argc == 3);
    auto loaded = urgal::UrgalCoreLoader::instance().load(argv[1]);
    if (!loaded.ok()) std::fprintf(stderr, "%s\n", loaded.error.c_str());
    assert(loaded.ok());
    const auto& api = *loaded.api;
    assert(api.engine_kind == URGAL_ENGINE_ETHORNELL);
    assert(api.struct_size == sizeof(UrgalCoreApiV1));
    assert(api.supported_render_modes == ((1u << URGAL_RENDER_MODE_CPU_FRAMEBUFFER) | (1u << URGAL_RENDER_MODE_RENDER_IR)));
    assert(!urgal::input_observation_api(&api));
    const auto tone = read(fs::path(argv[2]));
    assert(tone.size() == 4630 && std::string(tone.begin(), tone.begin() + 4) == "OggS");
    Scratch scratch;
    const auto root = scratch.path;
    fixture(root / "a", 0x81, &tone);
    fixture(root / "b", 0x80);
    check_prefix_gradient_contract(api,root);
    check_bitmap_work_contract(api,loaded.host_bitmap_work,root);
    check_plain_retained_contract(api,loaded.host_bitmap_work,root);
    check_background_work_contract(api,loaded.host_bitmap_work,root);
    {
        Session old(api, root / "a", root / "old_save");
        auto d = old.desc();
        UrgalVfsV1 prefix = old.host.vfs.owned_read.base;
        prefix.struct_size = sizeof(prefix);
        d.vfs = &prefix;
        assert(api.create(&d, &old.host.core_instance) == URGAL_CORE_ERR_UNSUPPORTED);
        assert(!old.host.core_instance);
        // The previous, complete descriptor ABI is still valid for
        // read-only sessions, but cannot certify exclusive writable storage.
        auto previous = old.host.vfs.owned_read;
        previous.base.struct_size = sizeof(previous);
        d = old.desc();
        d.vfs = &previous.base;
        assert(api.create(&d, &old.host.core_instance) == URGAL_CORE_ERR_UNSUPPORTED);
        assert(!old.host.core_instance && !old.host.save_writer.active());
        d = old.desc();
        d.render_mode = URGAL_RENDER_MODE_HYBRID;
        assert(api.create(&d, &old.host.core_instance) == URGAL_CORE_ERR_UNSUPPORTED);
        assert(!old.host.core_instance);
    }
    {
        Session first(api, root / "a", root / "save_a");
        Session other(api, root / "b", root / "save_b");
        assert(first.create() == 0 && other.create() == 0);
        {
            Session duplicate(api, root / "b", root / "save_a");
            assert(duplicate.create() == URGAL_CORE_ERR_IO && !duplicate.host.core_instance);
            assert(duplicate.host.save_writer_token == 0);
        }
        assert(first.host.save_writer.active() && other.host.save_writer.active());
        assert(first.pcm(1).empty() && other.pcm(1).empty());
        const auto r = first.step(16000);
        assert((r.flags & URGAL_STEP_FLAG_FRAME_DIRTY) && r.frame_index == 1);
        assert(r.flags & URGAL_STEP_FLAG_AUDIO_ACTIVE);
        assert(fs::is_regular_file(root / "save_a" / "BGI.gdb"));
        assert(!fs::exists(root / "a" / "BGI.gdb"));
        assert(!fs::exists(root / "save_b" / "BGI.gdb"));
        auto view = first.acquire();
        const Bytes snapshot(view.pixels, view.pixels + view.byte_len);
        assert(view.width == 800 && view.height == 600);
        assert(snapshot[0] == 200 && snapshot[1] == 0 && snapshot[2] == 0 && snapshot[3] == 255);
        auto again = view;
        assert(api.acquire_framebuffer(first.host.core_instance, &again) == URGAL_CORE_ERR_INVALID_ARG);
        // Raw VM owner calls fail off-thread, while the genuine mixer output
        // can be read independently on a foreign audio thread.
        std::vector<float> audible;
        std::thread audio([&] {
            UrgalStepResultV1 invalid{sizeof(invalid), 0, 0, 0, 0};
            assert(api.step(first.host.core_instance, 1000, &invalid) == URGAL_CORE_ERR_INVALID_ARG);
            audible = first.pcm(768);
        });
        audio.join();
        assert(audible.size() == 1536);
        assert(std::all_of(audible.begin(), audible.end(), [](float v) { return std::isfinite(v); }));
        assert(std::any_of(audible.begin(), audible.end(), [](float v) { return std::abs(v) > 0.001f; }));
        assert(first.pcm(1).empty());
        assert(other.pcm(1).empty());
        assert(api.on_key(first.host.core_instance, URGAL_KEY_DOWN, 13, 0, 0, 0) == 0);
        assert(api.on_pointer(first.host.core_instance, URGAL_POINTER_DOWN, 2, 3, URGAL_MOUSE_BUTTON_LEFT, 0, 0, 0) == 0);
        assert(api.on_pointer(first.host.core_instance, URGAL_POINTER_UP, 2, 3, URGAL_MOUSE_BUTTON_LEFT, 0, 0, 0) == 0);
        assert(api.on_resize(first.host.core_instance, 640, 480) == 0);
        const auto next = first.step(16000);
        assert(next.frame_index == 2);
        assert(snapshot == Bytes(view.pixels, view.pixels + view.byte_len));
        first.release(view);
        auto second = first.acquire();
        assert(second.generation > view.generation);
        first.release(view); // stale release must not free current view
        assert(api.acquire_framebuffer(first.host.core_instance, &again) == URGAL_CORE_ERR_INVALID_ARG);
        first.release(second);
        assert(api.on_key(first.host.core_instance, URGAL_KEY_UP, 13, 0, 0, 0) == 0);
        assert(first.pcm(1000).size() == 1536);
        assert(other.step(16000).flags & URGAL_STEP_FLAG_FRAME_DIRTY);
        auto silent = other.pcm(768);
        assert(silent.size() == 1536);
        assert(std::all_of(silent.begin(), silent.end(), [](float v) { return v == 0.0f; }));
        assert(first.host.open_files.empty() && other.host.open_files.empty());
        bool ended = false;
        for (int i=0; i<5 && !ended; ++i) {
            ended = first.step(16000).flags & URGAL_STEP_FLAG_QUIT_REQUESTED;
            first.pcm(1000);
        }
        assert(ended);
    }
    {
        // No explicit save capability must never fall back to the game
        // directory, even when the genuine BP asks to write BGI.gdb.
        Session no_save(api, root / "a", {});
        assert(no_save.create() == 0);
        UrgalStepResultV1 result{sizeof(result), 0, 0, 0, 0};
        assert(api.step(no_save.host.core_instance, 16000, &result) == URGAL_CORE_ERR_IO);
        assert(std::string(api.last_error(no_save.host.core_instance)).find("save path denied") != std::string::npos);
        assert(!fs::exists(root / "a" / "BGI.gdb"));
    }
    {
        fixture(root / "modal", 0x81, nullptr, false, false, true);
        Session modal(api, root / "modal", root / "modal_save");
        assert(modal.create() == 0);
        UrgalStepResultV1 result{sizeof(result), 0, 0, 0, 0};
        assert(api.step(modal.host.core_instance, 16000, &result) == URGAL_CORE_ERR_UNSUPPORTED);
        assert(std::string(api.last_error(modal.host.core_instance)).find("response capability") != std::string::npos);
        assert(api.step(modal.host.core_instance, 16000, &result) == URGAL_CORE_ERR_UNSUPPORTED);
        assert(!fs::exists(root / "modal_save" / "BGI.gdb"));
    }
    {
        // Exact originating BP78/BP79/UserB0 forms and genuine native
        // continuation branches. Pending idle steps retain frame/clock;
        // no prior input, duplicate response or foreign request advances.
        const auto* interaction=loaded.host_interaction;
        assert(interaction && interaction->enable && interaction->peek && interaction->respond);
        assert(urgal::UrgalCoreLoader::instance().load(argv[1]).host_interaction==interaction);
        unsigned tested=0;
        for (int form=0;form<=4;++form) for (int def=0;def<=1;++def) {
            const bool ack=form==1 || form==2;
            for (int answer=ack?1:0;answer<=1;++answer) {
                const auto tag=std::to_string(form)+"-"+std::to_string(def)+"-"+std::to_string(answer);
                const auto game=root / ("message-"+tag), save=root / ("message-save-"+tag);
                fs::create_directories(game);
                host_message_fixture(game,form,def!=0);
                Session message(api,game,save);
                assert(message.create()==0);
                auto* instance=message.host.core_instance;
                assert(interaction->enable(instance)==0);
                UrgalHostInteractionViewV1 before{};before.struct_size=sizeof(before);
                assert(interaction->peek(instance,&before)==0 && before.kind==0);
                assert(interaction->respond(instance,1,1,1)!=0);
                UrgalStepResultV1 step{};
                for(int i=0;i<30;++i) {step=message.step(16000);if(step.flags&URGAL_STEP_FLAG_HOST_INTERACTION_PENDING)break;}
                assert(step.flags&URGAL_STEP_FLAG_HOST_INTERACTION_PENDING);
                UrgalHostInteractionViewV1 view{};view.struct_size=sizeof(view);
                assert(interaction->peek(instance,&view)==0 && view.request_id>0 && view.generation>0 &&
                    view.kind==(ack?URGAL_HOST_INTERACTION_ACK:form==4?URGAL_HOST_INTERACTION_OK_CANCEL:URGAL_HOST_INTERACTION_YES_NO) &&
                    view.default_first==static_cast<uint32_t>(ack||def!=0));
                assert((view.caption_len>0)==(form>=2));
                assert(std::string_view(view.text_utf8,view.text_len)=="Generated \"message\"\nLiteral [b] plain text");
                const auto id=view.request_id,generation=view.generation,frame=step.frame_index;
                auto retained=message.acquire();
                const Bytes initial(retained.pixels,retained.pixels+retained.byte_len);
                assert(initial[0]==200 && initial[1]==0 && initial[2]==0);
                assert(interaction->respond(instance,id,generation,answer)!=0); // borrowed frame
                message.release(retained);
                for(int i=0;i<5;++i) {
                    const auto paused=message.step(1'000'000);
                    assert(paused.flags==URGAL_STEP_FLAG_HOST_INTERACTION_PENDING && paused.frame_index==frame);
                }
                auto stable=message.acquire();
                assert(std::equal(initial.begin(),initial.end(),stable.pixels));
                message.release(stable);
                assert(api.on_key(instance,URGAL_KEY_DOWN,13,0,0,0)!=0);
                assert(api.on_pointer(instance,URGAL_POINTER_DOWN,400,300,URGAL_MOUSE_BUTTON_LEFT,0,0,0)!=0);
                assert(interaction->respond(instance,id+1,generation,answer)!=0);
                assert(interaction->respond(instance,id,generation+1,answer)!=0);
                assert(interaction->respond(instance,id,generation,2)!=0);
                if(ack) assert(interaction->respond(instance,id,generation,0)!=0);
                std::thread foreign([&]{
                    UrgalHostInteractionViewV1 bad{};bad.struct_size=sizeof(bad);
                    assert(interaction->peek(instance,&bad)!=0);
                    assert(interaction->respond(instance,id,generation,answer)!=0);
                });
                foreign.join();
                assert(!fs::exists(save/"BGI.gdb"));
                assert(interaction->respond(instance,id,generation,answer)==0);
                assert(interaction->respond(instance,id,generation,answer)!=0);
                bool colored=false;
                for(int i=0;i<30;++i) {
                    const auto result=message.step(16000);
                    if(result.flags&URGAL_STEP_FLAG_FRAME_DIRTY) {
                        auto pixels=message.acquire();
                        if((answer==1 && pixels.pixels[0]==0 && pixels.pixels[1]==200 && pixels.pixels[2]==0) ||
                           (answer==0 && pixels.pixels[0]==0 && pixels.pixels[1]==0 && pixels.pixels[2]==200)) colored=true;
                        message.release(pixels);
                    }
                    if(result.flags&URGAL_STEP_FLAG_QUIT_REQUESTED) break;
                }
                assert(colored && fs::exists(save/"BGI.gdb")==bool(answer));
                ++tested;
            }
        }
        assert(tested==16);
        std::puts("ETHORNELL_HOST_MESSAGES=PASS FORMS=5 CASES=16 EXACT_BRANCH_AND_SAVE PAUSED_CLOCK_OWNER");
    }
    // A fresh session restores the existing save from the same explicit root.
    {
        const auto before = read(root / "save_a" / "BGI.gdb");
        assert(!before.empty());
        Session restored(api, root / "b", root / "save_a");
        assert(restored.create() == 0);
        assert(restored.step(16000).flags & URGAL_STEP_FLAG_FRAME_DIRTY);
        assert(read(root / "save_a" / "BGI.gdb") == before);
        assert(!fs::exists(root / "b" / "BGI.gdb"));
    }
    // Input acceptance is proven by native BP state, not merely return 0
    // from the event forwarding function. A no-input or wrong-input step
    // must leave the authored wait and save unchanged.
    {
        fixture(root / "interactive", 0x81, &tone, true);
        Session s(api, root / "interactive", root / "save_interactive");
        assert(s.create() == 0);
        assert(s.step(16000).flags & URGAL_STEP_FLAG_FRAME_DIRTY);
        auto red = s.acquire();
        assert(red.pixels[0] == 200 && red.pixels[1] == 0);
        s.pcm(1000);
        assert(!fs::exists(root / "save_interactive" / "BGI.gdb"));
        assert(api.on_pointer(s.host.core_instance, URGAL_POINTER_DOWN, 100, 100, URGAL_MOUSE_BUTTON_LEFT, 0, 0, 0) == 0);
        assert(api.on_key(s.host.core_instance, URGAL_KEY_DOWN, 27, 0, 0, 0) == 0);
        assert(!(s.step(16000).flags & URGAL_STEP_FLAG_QUIT_REQUESTED));
        s.pcm(1000);
        assert(!fs::exists(root / "save_interactive" / "BGI.gdb"));
        assert(api.on_pointer(s.host.core_instance, URGAL_POINTER_UP, 100, 100, URGAL_MOUSE_BUTTON_LEFT, 0, 0, 0) == 0);
        assert(api.on_key(s.host.core_instance, URGAL_KEY_UP, 27, 0, 0, 0) == 0);
        assert(api.on_resize(s.host.core_instance, 640, 480) == 0);
        assert(api.on_key(s.host.core_instance, URGAL_KEY_DOWN, 13, 0, 0, 0) == 0);
        assert(s.step(16000).flags & URGAL_STEP_FLAG_FRAME_DIRTY);
        assert(fs::is_regular_file(root / "save_interactive" / "BGI.gdb"));
        assert(red.pixels[0] == 200 && red.pixels[1] == 0); // old actual frame immutable
        s.release(red);
        auto green = s.acquire();
        assert(green.width == 800 && green.height == 600); // viewport is not game canvas
        assert(green.pixels[0] == 0 && green.pixels[1] == 200);
        s.release(green);
        assert(api.on_key(s.host.core_instance, URGAL_KEY_UP, 13, 0, 0, 0) == 0);
        assert(s.step(16000).flags & URGAL_STEP_FLAG_QUIT_REQUESTED);
    }
    {
        // Same ordinary native script, disjoint host/save ownership, two
        // real presentation capabilities. No CPU compositor executes in
        // the draw-plan instance.
        fixture(root / "plan_interactive", 0x81, &tone, true);
        Session cpu(api, root / "plan_interactive", root / "plan_cpu");
        Session plan(api, root / "plan_interactive", root / "plan_ir", URGAL_RENDER_MODE_RENDER_IR);
        assert(cpu.create() == 0 && plan.create() == 0);
        auto texture_key = [](const UrgalTextureViewV1& texture) {
            uint64_t hash = 0xcbf29ce484222325ull;
            auto add = [&](uint8_t byte) { hash ^= byte; hash *= 0x100000001b3ull; };
            for (uint32_t dimension : {texture.width,texture.height}) {
                for (unsigned i=0;i<4;++i) add(static_cast<uint8_t>(dimension >> (8*i)));
            }
            for (size_t i=0;i<texture.byte_len;++i) add(texture.pixels[i]);
            std::ostringstream key;
            key << "img_" << std::hex << std::setfill('0') << std::setw(16) << hash;
            return key.str();
        };
        auto acquire_ir = [&](Session& session, uint64_t frame_index, uint8_t r, uint8_t g) {
            UrgalRenderIrViewV1 view{};
            view.struct_size = sizeof(view);
            assert(api.acquire_render_ir(session.host.core_instance,&view) == URGAL_CORE_OK);
            assert(view.ir_version == 2 && view.command_count >= 2 && view.texture_count == 1 &&
                view.textures && view.command_bytes && view.command_byte_len);
            const auto& tex = view.textures[0];
            assert(tex.generation == view.generation && tex.width == 800 && tex.height == 600 &&
                tex.stride_bytes == 3200 && tex.byte_len == 800u*600u*4u && tex.pixels);
            assert(tex.pixels[0] == r && tex.pixels[1] == g && tex.pixels[2] == 0 && tex.pixels[3] == 255);
            const std::string json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
            assert(json.find(R"("schema":"urgal.render.affine.v1")") != std::string::npos);
            assert(json.find(R"("frame_index":)" + std::to_string(frame_index)) != std::string::npos);
            assert(json.find(R"("logical_width":800)") != std::string::npos &&
                json.find(R"("logical_height":600)") != std::string::npos);
            assert(json.find(texture_key(tex)) != std::string::npos);
            assert(json.find(R"("blend":"replace")") != std::string::npos);
            assert(json.find(R"("op":"texture")") != std::string::npos);
            UrgalTextureViewV1 query{};
            query.struct_size = sizeof(query);
            assert(api.acquire_texture(session.host.core_instance,tex.texture_id,&query) == URGAL_CORE_OK);
            assert(query.pixels == tex.pixels && query.generation == view.generation);
            assert(api.acquire_texture(session.host.core_instance,tex.texture_id+1,&query) == URGAL_CORE_ERR_NOT_FOUND);
            return view;
        };
        auto cpu_step = cpu.step(16000);
        auto plan_step = plan.step(16000);
        assert((cpu_step.flags & URGAL_STEP_FLAG_FRAME_DIRTY) != 0);
        assert((plan_step.flags & URGAL_STEP_FLAG_IR_DIRTY) != 0);
        assert((plan_step.flags & URGAL_STEP_FLAG_FRAME_DIRTY) == 0);
        auto red_cpu = cpu.acquire();
        namespace texture = urgal::gdext::core_host::render_textures;
        using Cache = std::vector<urgal::gdext::UrgalCoreHostInstance::CachedIrTexture>;
        Cache current;
        auto snapshots = [&](bool request_provenance, texture::CopyStats& stats) {
            UrgalRenderIrWithProvenanceV1 output{};
            output.base.struct_size = request_provenance
                ? sizeof(output) : sizeof(UrgalRenderIrViewV1);
            assert(api.acquire_render_ir(plan.host.core_instance,&output.base) == URGAL_CORE_OK);
            assert(output.base.struct_size == (request_provenance ? sizeof(output) : sizeof(UrgalRenderIrViewV1)));
            assert(output.base.texture_count == 1 && output.base.textures);
            Cache prior = std::exchange(current,{});
            assert(texture::snapshot(output,prior,current,&stats) == nullptr);
            const std::string json(reinterpret_cast<const char*>(output.base.command_bytes),output.base.command_byte_len);
            const uint64_t issued = output.base.generation;
            api.release_render_ir(plan.host.core_instance,&output.base);
            return std::pair(json,issued);
        };
        texture::CopyStats legacy_stats, first_stamped, repeated;
        const auto legacy = snapshots(false,legacy_stats);
        const auto legacy_pixels = current[0].rgba8;
        const auto issued = snapshots(true,first_stamped);
        const auto repeated_lease = snapshots(true,repeated);
        assert(legacy.first == issued.first && issued.first == repeated_lease.first);
        assert(legacy.second < issued.second && issued.second < repeated_lease.second);
        assert(legacy_pixels == current[0].rgba8 && repeated.copied_bytes == 0 &&
            repeated.legacy_compare_bytes == 0 && repeated.verified_reuse_bytes == red_cpu.byte_len &&
            first_stamped.copied_bytes == red_cpu.byte_len && current[0].immutable_token != 0);
        std::cout << "ETHORNELL_NATIVE_TEXTURE_PROVENANCE=PASS LEGACY_EXACT REUSED_BYTES="
                  << repeated.verified_reuse_bytes << " REUSE_SCAN_BYTES=0\n";
        auto red_plan = acquire_ir(plan,plan_step.frame_index,200,0);
        assert(std::equal(red_cpu.pixels,red_cpu.pixels+red_cpu.byte_len,red_plan.textures[0].pixels));
        const auto first_pcm = cpu.pcm(1000);
        assert(first_pcm == plan.pcm(1000));
        assert(std::any_of(first_pcm.begin(),first_pcm.end(),[](float v){return std::abs(v)>0.001f;}));
        UrgalFramebufferViewV1 no_frame{};
        no_frame.struct_size = sizeof(no_frame);
        assert(api.acquire_framebuffer(plan.host.core_instance,&no_frame) == URGAL_CORE_ERR_NOT_FOUND);
        UrgalRenderIrViewV1 no_ir{};
        no_ir.struct_size = sizeof(no_ir);
        assert(api.acquire_render_ir(cpu.host.core_instance,&no_ir) == URGAL_CORE_ERR_INVALID_ARG);
        assert(api.acquire_render_ir(plan.host.core_instance,&no_ir) == URGAL_CORE_ERR_INVALID_ARG);
        // Wrong release cannot retire the held immutable packet.
        auto forged = red_plan;
        ++forged.generation;
        api.release_render_ir(plan.host.core_instance,&forged);
        assert(api.acquire_render_ir(plan.host.core_instance,&no_ir) == URGAL_CORE_ERR_INVALID_ARG);
        for (auto* session : {&cpu,&plan}) {
            assert(api.on_key(session->host.core_instance, URGAL_KEY_DOWN,27,0,0,0) == 0);
            auto wait = session->step(16000);
            assert(!(wait.flags & URGAL_STEP_FLAG_QUIT_REQUESTED));
            if (session == &plan) assert(!(wait.flags & URGAL_STEP_FLAG_IR_DIRTY));
            assert(api.on_key(session->host.core_instance, URGAL_KEY_UP,27,0,0,0) == 0);
        }
        assert(cpu.pcm(1000) == plan.pcm(1000));
        assert(!fs::exists(root/"plan_cpu"/"BGI.gdb") && !fs::exists(root/"plan_ir"/"BGI.gdb"));
        for (auto* session : {&cpu,&plan}) {
            assert(api.on_resize(session->host.core_instance,640,480) == 0);
            assert(api.on_key(session->host.core_instance,URGAL_KEY_DOWN,13,0,0,0) == 0);
        }
        assert(cpu.step(16000).flags & URGAL_STEP_FLAG_FRAME_DIRTY);
        plan_step = plan.step(16000);
        assert((plan_step.flags & URGAL_STEP_FLAG_IR_DIRTY) && !(plan_step.flags & URGAL_STEP_FLAG_FRAME_DIRTY));
        assert(red_plan.textures[0].pixels[0] == 200 && red_cpu.pixels[0] == 200);
        const auto old_id = red_plan.textures[0].texture_id;
        const auto old_key = texture_key(red_plan.textures[0]);
        cpu.release(red_cpu);
        api.release_render_ir(plan.host.core_instance,&red_plan);
        UrgalTextureViewV1 no_texture{};
        no_texture.struct_size = sizeof(no_texture);
        assert(api.acquire_texture(plan.host.core_instance,old_id,&no_texture) == URGAL_CORE_ERR_INVALID_ARG);
        auto green_cpu = cpu.acquire();
        auto green_plan = acquire_ir(plan,plan_step.frame_index,0,200);
        assert(green_plan.textures[0].texture_id == old_id && texture_key(green_plan.textures[0]) != old_key);
        assert(std::equal(green_cpu.pixels,green_cpu.pixels+green_cpu.byte_len,green_plan.textures[0].pixels));
        assert(cpu.pcm(1000) == plan.pcm(1000));
        assert(fs::is_regular_file(root/"plan_cpu"/"BGI.gdb") &&
            fs::is_regular_file(root/"plan_ir"/"BGI.gdb"));
        cpu.release(green_cpu);
        api.release_render_ir(plan.host.core_instance,&green_plan);
        for (auto* session : {&cpu,&plan}) {
            assert(api.on_key(session->host.core_instance,URGAL_KEY_UP,13,0,0,0) == 0);
            assert(session->step(16000).flags & URGAL_STEP_FLAG_QUIT_REQUESTED);
        }
        std::puts("ETHORNELL_NATIVE_PLAN=PASS REAL_VM_RED_GREEN EXACT_CPU_BITMAP PCM_INPUT_SAVE_QUIT IMMUTABLE_IR_LEASE NO_CPU_FRAME");
    }
    {
        // Real authored timed CProcCtrlDspObj lifecycle. CPU comparison is
        // independent analytic pixels, not agreement with its own texture.
        const auto game = root / "timed";
        timed_fixture(game,128,true);
        Session cpu(api,game,root/"timed-cpu");
        Session ir(api,game,root/"timed-ir",URGAL_RENDER_MODE_RENDER_IR);
        assert(cpu.create()==0 && ir.create()==0);
        const auto expected_color = [](int tick) {
            const auto green = static_cast<uint8_t>(tick>=3 && tick<=10 ? 25*(tick-2) : 0);
            return std::array<uint8_t,4>{static_cast<uint8_t>(200-green),green,0,255};
        };
        size_t frames=0;
        for (int tick=1;tick<=13;++tick) {
            const bool dirty=tick==1 || (tick>=3 && tick<=10) || tick==12;
            const auto c=cpu.step(16000), g=ir.step(16000);
            assert(bool(c.flags&URGAL_STEP_FLAG_FRAME_DIRTY)==dirty);
            assert(bool(g.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty && !(g.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
            assert(bool(c.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==13));
            assert(bool(g.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==13));
            if (!dirty) continue;
            auto frame=cpu.acquire();
            assert(frame.width==800 && frame.height==600 && frame.byte_len==800u*600u*4u);
            const auto expected=expected_color(tick);
            for (size_t i=0;i<frame.byte_len;i+=4)
                assert(std::equal(expected.begin(),expected.end(),frame.pixels+i));
            cpu.release(frame);
            UrgalRenderIrViewV1 plan{};
            plan.struct_size=sizeof(plan);
            assert(api.acquire_render_ir(ir.host.core_instance,&plan)==0);
            const bool sprite=tick>=3 && tick<=10;
            assert(plan.ir_version==2 && plan.command_count==static_cast<uint32_t>(sprite?3:2) &&
                   plan.texture_count==static_cast<uint32_t>(sprite?2:1));
            const std::string_view json(reinterpret_cast<const char*>(plan.command_bytes),plan.command_byte_len);
            assert((json.find(R"("blend":"legacy_rgbx_copy_interpolation")")!=std::string_view::npos)==sprite);
            if(sprite) {
                assert(json.find(R"("native_blend":240,)")!=std::string_view::npos);
                assert(json.find(std::string(R"("native_bitmap_parameter":)")+std::to_string(256-32*(tick-2))+",")!=std::string_view::npos);
            }
            bool red=false,green=false;
            for (uint32_t i=0;i<plan.texture_count;++i) {
                const auto& texture=plan.textures[i];
                assert(texture.generation==plan.generation && texture.width==800 && texture.height==600 &&
                       texture.byte_len==800u*600u*4u);
                const std::array<uint8_t,4> color{texture.pixels[0],texture.pixels[1],texture.pixels[2],texture.pixels[3]};
                assert((color==std::array<uint8_t,4>{200,0,0,255} || color==std::array<uint8_t,4>{0,200,0,255}));
                red|=color[0]==200;
                green|=color[1]==200;
                for(size_t pos=0;pos<texture.byte_len;pos+=4)
                    assert(std::equal(color.begin(),color.end(),texture.pixels+pos));
            }
            assert(red && green==sprite);
            api.release_render_ir(ir.host.core_instance,&plan);
            ++frames;
        }
        assert(frames==10);
        // Actually change the native procedure duration. Independent
        // expected full-color comparison must first differ at tick 3.
        const auto slow_game=root/"timed-slow";
        timed_fixture(slow_game,160,true);
        Session slow(api,slow_game,root/"timed-slow-save");
        assert(slow.create()==0);
        int first_difference=0;
        for(int tick=1;tick<=3;++tick) {
            const auto step=slow.step(16000);
            if(!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY))continue;
            auto frame=slow.acquire();
            const auto expected=expected_color(tick);
            bool equal=true;
            for(size_t i=0;i<frame.byte_len;i+=4)
                equal&=std::equal(expected.begin(),expected.end(),frame.pixels+i);
            if(!equal&&!first_difference)first_difference=tick;
            slow.release(frame);
        }
        assert(first_difference==3);
        std::puts("ETHORNELL_NATIVE_TIMED=PASS ACTUAL_VM_STEPS=13 DIRTY_FRAMES=10 EXACT_RGBA_AND_IR_SOURCES DURATION_MUTATION_FIRST=3");
    }
    {
        using urgal::test::FixtureProvider;
        const auto base = root / "touch-resource";
        const auto overlay = root / "touch-patch";
        // Source-grounded actual descriptor 1 (mouse left), not a second
        // test-only VM route. Enter must leave the same script in its wait.
        fixture(base, 0x81, &tone, true, false, false, true);
        fixture(overlay, 0x81, &tone, true, true, false, true);
        write(base / "slot.txt", Bytes{'S'});
        for (bool selected : {false, true}) {
            const auto scope = root / (selected ? "touch-selected" : "touch-base");
            Session cpu(api, base, scope / "cpu");
            Session ir(api, base, scope / "ir", URGAL_RENDER_MODE_RENDER_IR);
            auto provider = std::make_unique<FixtureProvider>(base);
            auto* observed = provider.get();
            ir.host.game_dir = std::string(urgal::gdext::core_host::kProviderGameRoot);
            ir.host.read_provider = std::move(provider);
            if (selected) {
                cpu.host.overlay_dir = to_utf8(overlay);
                ir.host.overlay_dir = to_utf8(overlay);
            }
            assert(cpu.create() == 0 && ir.create() == 0);
            const auto exact_frame = [&](uint8_t r, uint8_t g, uint8_t b) {
                auto pixels = cpu.acquire();
                UrgalRenderIrViewV1 plan{};
                plan.struct_size = sizeof(plan);
                assert(api.acquire_render_ir(ir.host.core_instance, &plan) == 0);
                assert(plan.texture_count == 1 && plan.textures->width == 800 && plan.textures->height == 600 &&
                    plan.textures->byte_len == 800u*600u*4u && pixels.byte_len == plan.textures->byte_len);
                assert(std::equal(pixels.pixels, pixels.pixels + pixels.byte_len, plan.textures->pixels));
                for (size_t index = 0; index < pixels.byte_len; index += 4) {
                    assert(pixels.pixels[index] == r && pixels.pixels[index+1] == g &&
                           pixels.pixels[index+2] == b && pixels.pixels[index+3] == 255);
                }
                cpu.release(pixels);
                api.release_render_ir(ir.host.core_instance, &plan);
            };
            assert(cpu.step(16000).flags & URGAL_STEP_FLAG_FRAME_DIRTY);
            const auto first = ir.step(16000);
            assert((first.flags & URGAL_STEP_FLAG_IR_DIRTY) && !(first.flags & URGAL_STEP_FLAG_FRAME_DIRTY));
            exact_frame(selected ? 0 : 200, 0, selected ? 200 : 0);
            auto pcm = cpu.pcm(1000);
            assert(pcm == ir.pcm(1000) && std::any_of(pcm.begin(), pcm.end(),[](float v) { return std::abs(v)>0.001f; }));
            if (!selected) assert(observed->owned_opens > 0);
            for (auto* owner : {&cpu, &ir}) {
                assert(api.on_key(owner->host.core_instance, URGAL_KEY_DOWN, 13, 0, 0, 0) == 0);
                assert(!(owner->step(16000).flags & URGAL_STEP_FLAG_QUIT_REQUESTED));
                assert(api.on_key(owner->host.core_instance, URGAL_KEY_UP, 13, 0, 0, 0) == 0);
            }
            assert(cpu.pcm(1000) == ir.pcm(1000));
            assert(!fs::exists(scope / "cpu" / "BGI.gdb") && !fs::exists(scope / "ir" / "BGI.gdb"));
            for (auto* owner : {&cpu, &ir}) {
                assert(api.on_pointer(owner->host.core_instance, URGAL_POINTER_DOWN, 400, 300, URGAL_MOUSE_BUTTON_LEFT, 0, 0, 0) == 0);
            }
            assert(cpu.step(16000).flags & URGAL_STEP_FLAG_FRAME_DIRTY);
            const auto accepted = ir.step(16000);
            assert((accepted.flags & URGAL_STEP_FLAG_IR_DIRTY) && !(accepted.flags & URGAL_STEP_FLAG_FRAME_DIRTY));
            exact_frame(0, 200, 0);
            assert(cpu.pcm(1000) == ir.pcm(1000));
            assert(fs::is_regular_file(scope / "cpu" / "BGI.gdb") && fs::is_regular_file(scope / "ir" / "BGI.gdb") &&
                   !fs::exists(base / "BGI.gdb") && !fs::exists(overlay / "BGI.gdb") && read(base / "slot.txt") == Bytes{'S'});
            for (auto* owner : {&cpu, &ir}) {
                assert(api.on_pointer(owner->host.core_instance, URGAL_POINTER_UP, 400, 300, URGAL_MOUSE_BUTTON_LEFT, 0, 0, 0) == 0);
                assert(owner->step(16000).flags & URGAL_STEP_FLAG_QUIT_REQUESTED);
            }
        }
        Session legacy(api, base, root / "touch-refused");
        auto provider = std::make_unique<FixtureProvider>(base);
        provider->owns = false;
        legacy.host.game_dir = std::string(urgal::gdext::core_host::kProviderGameRoot);
        legacy.host.read_provider = std::move(provider);
        assert(legacy.create() != 0 && !legacy.host.core_instance);
        assert(!fs::exists(root / "touch-refused" / "BGI.gdb"));
        std::puts("ETHORNELL_DELEGATED_OWNER=PASS REAL_TOUCH_DESCRIPTOR INPUT_NEGATIVE EXACT_CPU_IR_PCM PRIVATE_SAVE PATCH_PROJECTION LEGACY_REFUSED");
    }
    {
        // All three native alpha selectors use the same exact main RGBX
        // pixel path for plain format-1 and format-2 sources. The actual
        // Window backing owns source format 2, independently of its source
        // bitmap's original format. No CPU approximation is exercised here.
        for (const auto selector : {0,1,0x20}) for (const auto format : {1,2}) {
            const auto suffix=std::to_string(selector)+"-"+std::to_string(format);
            const auto game=root/("recovered-blend-"+suffix);
            blend_selector_fixture(game,selector,format);
            Session strict(api,game,root/("blend-strict-"+suffix),URGAL_RENDER_MODE_RENDER_IR);
            assert(strict.create()==0);
            bool witnessed=false,witnessed_direct=false,witnessed_window_copy=false,quit=false;
            for (int tick=0;tick<32 && !quit;++tick) {
                const auto step=strict.step(16000);
                if(step.flags&URGAL_STEP_FLAG_IR_DIRTY) {
                    UrgalRenderIrViewV1 actual{};actual.struct_size=sizeof(actual);
                    assert(api.acquire_render_ir(strict.host.core_instance,&actual)==0);
                    const std::string_view json(reinterpret_cast<const char*>(actual.command_bytes),actual.command_byte_len);
                    const std::string_view marker="\"blend\":\"legacy_rgb_alpha7\"";
                    const auto first=json.find(marker);
                    if(first!=std::string_view::npos) {
                        const bool direct_mode=json.find("\"blend\":\"legacy_rgbx_transition\"")!=std::string_view::npos;
                        if(direct_mode) {
                            assert(selector==1 && format==2 && json.find("\"native_rgbx_secondary\":{")!=std::string_view::npos);
                            witnessed_direct=true;
                        } else {
                            assert(json.find(marker,first+marker.size())!=std::string_view::npos);
                            witnessed=true;
                        }
                        assert(actual.command_count==5 && json.find("\"native_bitmap_format\":2")!=std::string_view::npos);
                        if(format==1) assert(json.find("\"native_bitmap_format\":1")!=std::string_view::npos);
                        // The source authored 80x60 bitmap is copied into
                        // the smaller native Window backing. It must not
                        // be premultiplied by a generic canvas fitting
                        // helper before the recovered final RGBX blend.
                        for(uint32_t i=0;i<actual.texture_count;++i) {
                            const auto& tex=actual.textures[i];
                            if(tex.width!=40 || tex.height!=22) continue;
                            const std::array<uint8_t,4> rgba{0,0,200,static_cast<uint8_t>(format==1?255:200)};
                            assert(tex.byte_len==40u*22u*4u);
                            for(size_t at=0;at<tex.byte_len;at+=4) assert(std::equal(rgba.begin(),rgba.end(),tex.pixels+at));
                            witnessed_window_copy=true;
                        }
                    }
                    api.release_render_ir(strict.host.core_instance,&actual);
                }
                quit=bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED);
            }
            assert(witnessed&&witnessed_window_copy&&quit);
            if(selector==1 && format==2) assert(witnessed_direct);
        }
        // Exercise every selector through its real authored Sprite fixture.
        // One lease/command witness protects all native integer families;
        // the independent GPU matrix checks full pixels separately.
        const auto exercise_native_family=[&](const std::string& family,int selector,int format,int parameter,bool expected) {
            const auto tag=family+"-"+std::to_string(selector)+"-"+std::to_string(format)+"-"+std::to_string(parameter);
            const auto game=root/tag;
            blend_selector_fixture(game,selector,format,parameter);
            Session strict(api,game,root/("save-"+tag),URGAL_RENDER_MODE_RENDER_IR);
            assert(strict.create()==0);
            bool witnessed=false,quit=false;
            const auto marker=std::string(R"("blend":"legacy_rgbx_)")+family+"\"";
            for(int tick=0;tick<24&&!quit;++tick) {
                const auto step=strict.step(16000);
                if(step.flags&URGAL_STEP_FLAG_IR_DIRTY) {
                    UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);
                    assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                    const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                    size_t pos=0;
                    while((pos=json.find(marker,pos))!=std::string_view::npos) {
                        const auto start=json.rfind('{',pos),end=json.find('}',pos);
                        assert(start!=std::string_view::npos&&end!=std::string_view::npos);
                        const auto command=json.substr(start,end-start+1);
                        if(command.find(R"("rect":[760.0,550.0)")!=std::string_view::npos) {
                            assert(command.find(std::string(R"("native_blend":)")+std::to_string(selector)+",")!=std::string_view::npos);
                            assert(command.find(std::string(R"("native_bitmap_parameter":)")+std::to_string(parameter)+",")!=std::string_view::npos);
                            assert(command.find(std::string(R"("native_bitmap_format":)")+std::to_string(format)+",")!=std::string_view::npos);
                            witnessed=true;
                        }
                        pos=end+1;
                    }
                    api.release_render_ir(strict.host.core_instance,&view);
                }
                quit=bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED);
            }
            assert(quit&&witnessed==expected);
        };
        int native_arithmetic_cases=0;
        for(const int selector:{2,3,4,6,7,8,9,0x21,0x22,0x23,0x24,0x25,0x26,0x27}) for(const int format:{1,2})
            for(const int parameter:{27,selector>=0x21?0:256}) {
                exercise_native_family("arithmetic",selector,format,parameter,true);++native_arithmetic_cases;
            }
        assert(native_arithmetic_cases==56);
        std::puts("ETHORNELL_NATIVE_RGBX_ARITHMETIC=PASS 56_REAL_NATIVE_SPRITE_FORMATS_AND_ENDPOINTS");
        int native_copy_cases=0;
        for(const int selector:{0x80,0xf0}) for(const int format:{1,2}) for(const int parameter:{0,1,27,128,255,256}) {
            exercise_native_family("copy_interpolation",selector,format,parameter,!(selector==0xf0&&parameter==256));++native_copy_cases;
        }
        assert(native_copy_cases==24);
        std::puts("ETHORNELL_NATIVE_RGBX_COPY_INTERPOLATION=PASS 24_REAL_NATIVE_FORMATS_AND_ENDPOINTS");
        int native_fade_cases=0;
        for(const int selector:{5,0xc0,0xc1}) for(const int format:{1,2}) for(const int parameter:{0,1,27,128,255,256}) {
            exercise_native_family("fade",selector,format,parameter,true);++native_fade_cases;
        }
        assert(native_fade_cases==36);
        std::puts("ETHORNELL_NATIVE_RGBX_FADE=PASS 36_REAL_NATIVE_FORMATS_AND_ENDPOINTS");
        int native_mask_channel_cases=0;
        for(const int selector:{0x40,0x41,0xff}) for(const int format:{1,2}) for(const int parameter:{0,1,2,3,4,27,128,255,256}) {
            if(selector==0xff&&format==1&&parameter==3)continue;
            exercise_native_family("mask_channel",selector,format,parameter,true);++native_mask_channel_cases;
        }
        assert(native_mask_channel_cases==53);
        std::puts("ETHORNELL_NATIVE_RGBX_MASK_CHANNEL=PASS 53_REAL_NATIVE_FORMATS_AND_ENDPOINTS");
        {
            const auto game=root/"mask-channel-unqualified-fourth-byte";
            blend_selector_fixture(game,0xff,1,3);
            Session strict(api,game,root/"mask-channel-unqualified-save",URGAL_RENDER_MODE_RENDER_IR);
            assert(strict.create()==0);
            assert(strict.step(16000).flags&URGAL_STEP_FLAG_IR_DIRTY);
            assert(strict.step(16000).flags&URGAL_STEP_FLAG_IR_DIRTY);
            UrgalRenderIrViewV1 prior{};prior.struct_size=sizeof(prior);
            assert(api.acquire_render_ir(strict.host.core_instance,&prior)==0);
            const Bytes exact(prior.command_bytes,prior.command_bytes+prior.command_byte_len);
            UrgalStepResultV1 refused{sizeof(refused),0,0,0,0};
            int32_t status=0;
            for(int tick=0;tick<16&&status==0;++tick)status=api.step(strict.host.core_instance,16000,&refused);
            assert(status==URGAL_CORE_ERR_UNSUPPORTED);
            const std::string_view reason(api.last_error(strict.host.core_instance));
            assert(reason.find("unrecovered native blend selector 255 (draw ")!=std::string_view::npos);
            assert(std::equal(exact.begin(),exact.end(),prior.command_bytes));
            api.release_render_ir(strict.host.core_instance,&prior);
        }
        {
            const auto game=root/"current-direct-back-pairs";current_back_pair_fixture(game);
            Session strict(api,game,root/"current-direct-back-pairs-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            size_t phase=0;
            for(int tick=1;tick<=27;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==(tick<27&&tick%2==1));
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==27));
                if(!(step.flags&URGAL_STEP_FLAG_IR_DIRTY))continue;
                const auto& p=CURRENT_DIRECT_PAIR_PHASES.at(phase);const bool backf=phase>=6;
                std::vector<std::array<int,4>> expected; // actual raw, format, parameter, bound source role
                if(p.secondary_format)expected.push_back({0x80,p.secondary_format,0,p.secondary});
                else if(backf&&p.secondary>=0x7000)expected.push_back({0x80,0,0,p.secondary});
                if(!p.secondary_format||p.parameter!=256){
                    const auto raw=p.secondary_format?(backf?1:0xf0):(p.secondary==0x7001?0xc1:p.secondary==0x7000||p.parameter!=0?0xc0:0x80);
                    expected.push_back({raw,p.primary_format,p.parameter,p.primary});
                }
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                assert(json.find(R"("logical_width":800)")!=std::string_view::npos&&json.find(R"("logical_height":600)")!=std::string_view::npos);
                size_t pos=0,draw=0;while((pos=json.find(R"("native_blend":)",pos))!=std::string_view::npos){
                    const auto start=json.rfind('{',pos),end=json.find('}',pos);assert(start!=std::string_view::npos&&end!=std::string_view::npos&&draw<expected.size());
                    const auto command=json.substr(start,end-start+1);const auto exp=expected.at(draw++);
                    assert(command.find("\"native_blend\":"+std::to_string(exp[0])+",")!=std::string_view::npos);
                    assert((command.find("bgi_16562_argb_to_rgbx")!=std::string_view::npos)==(exp[1]==2));
                    if(exp[1]){
                        assert(command.find("\"native_bitmap_format\":"+std::to_string(exp[1])+",")!=std::string_view::npos);
                        assert(command.find("\"native_bitmap_parameter\":"+std::to_string(exp[2])+",")!=std::string_view::npos);
                        const auto tex_field=command.find(R"("texture_id":)");assert(tex_field!=std::string_view::npos);
                        const auto id=static_cast<uint32_t>(std::stoul(std::string(command.substr(tex_field+13))));
                        const auto* tex=std::find_if(view.textures,view.textures+view.texture_count,[&](const auto& t){return t.texture_id==id;});
                        assert(tex!=view.textures+view.texture_count&&tex->width==5&&tex->height==3&&tex->byte_len==60);
                        if(exp[1]==2){
                            constexpr std::array<int,5> alpha{254,127,255,1,0};
                            for(int j=0;j<15;++j){
                                const std::array<int,4> rgba=exp[3]==12?std::array<int,4>{17*j+1,200-7*j,3+11*j,alpha.at(static_cast<size_t>(j%5))}:
                                    std::array<int,4>{223-13*j,50+9*j,17+11*j,alpha.at(static_cast<size_t>((j+2)%5))};
                                for(int c=0;c<4;++c)assert(tex->pixels[j*4+c]==rgba[c]);
                            }
                        }
                    }else{assert(command.find(R"("blend":"replace")")!=std::string_view::npos);}
                    pos=end+1;
                }
                assert(draw==expected.size());api.release_render_ir(strict.host.core_instance,&view);++phase;
            }
            assert(phase==CURRENT_DIRECT_PAIR_PHASES.size());
            std::puts("ETHORNELL_NATIVE_CURRENT_DIRECT_BACK_PAIR=PASS 13_ACTUAL_PHASES CURRENT_VERSIONED_ROLES_MIXED_ALPHA_ALIAS_SENTINEL_CLIP");
        }
        {
            const auto game=root/"current-masked-back-pairs";current_back_pair_fixture(game,true);
            Session strict(api,game,root/"current-masked-back-pairs-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            size_t phase=0;
            for(int tick=1;tick<=25;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==(tick<25&&tick%2==1));
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==25));
                if(!(step.flags&URGAL_STEP_FLAG_IR_DIRTY))continue;
                const auto& p=CURRENT_MASKED_PAIR_PHASES.at(phase++);
                const bool solid=p.secondary==0x7000||p.secondary==0x7001;
                const bool visible=p.primary_format==1&&p.px>-4&&p.px<5&&p.py>-2&&p.py<3;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                assert(json.find(R"("logical_width":800)")!=std::string_view::npos&&json.find(R"("logical_height":600)")!=std::string_view::npos);
                const auto occurrences=[&](std::string_view n){size_t count=0,pos=0;while((pos=json.find(n,pos))!=std::string_view::npos){++count;pos+=n.size();}return count;};
                assert(occurrences(R"("blend":"legacy_rgbx_masked")")==static_cast<size_t>(visible));
                assert(occurrences(R"("blend":"legacy_rgbx_copy_interpolation")")==static_cast<size_t>(p.secondary_format!=0));
                assert(occurrences(R"("blend":"replace")")==static_cast<size_t>(solid));
                assert(occurrences("bgi_16562_argb_to_rgbx")==static_cast<size_t>(p.secondary_format==2));
                if(p.secondary_format){
                    const auto copy=json.find(R"("blend":"legacy_rgbx_copy_interpolation")");
                    assert(!visible||copy<json.find(R"("blend":"legacy_rgbx_masked")"));
                    const auto end=json.find('}',copy);assert(end!=std::string_view::npos);
                    const auto source=json.substr(copy,end-copy+1);
                    assert(source.find(R"("native_blend":128)")!=std::string_view::npos&&source.find(R"("native_bitmap_parameter":0)")!=std::string_view::npos);
                    assert(source.find("\"native_bitmap_format\":"+std::to_string(p.secondary_format)+",")!=std::string_view::npos);
                }
                // Actual retained native format3 mask is a separate texture,
                // not a mixed image and not the raw ARGB second source.
                const UrgalTextureViewV1 *mask=nullptr,*table=nullptr;
                for(uint32_t i=0;i<view.texture_count;++i){
                    const auto& tx=view.textures[i];if(tx.width==4&&tx.height==2)mask=&tx;
                    else if(tx.width==256&&tx.height==1)table=&tx;
                    else assert((tx.width==5&&tx.height==3)||(tx.width==1&&tx.height==1));
                }
                assert(bool(mask)==visible&&bool(table)==visible);
                if(visible){assert(mask->byte_len==32&&table->byte_len==1024);for(size_t i=0;i<32;i+=4){assert(mask->pixels[i]==p.mask_byte&&mask->pixels[i+3]==255);}}
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phase==CURRENT_MASKED_PAIR_PHASES.size());
            std::puts("ETHORNELL_NATIVE_CURRENT_MASKED_BACK_PAIR=PASS 12_ACTUAL_PHASES EXACT_RAW_SECONDARY_SPECIALIZED_PRIMARY_MISMATCH_CLIP_ALIAS");
        }
        for(const auto fixture:{BackgroundFixture::BackB,BackgroundFixture::BackF,BackgroundFixture::BackFSentinel}) {
            const bool backf=fixture!=BackgroundFixture::BackB;
            const bool sentinel=fixture==BackgroundFixture::BackFSentinel;
            const auto family=sentinel?"backf-sentinel":backf?"backf":"backb";
            const auto game=root/(std::string("native-")+family);
            background_fixture(game,fixture);
            const auto& phases=background_phases(fixture);
            Session strict(api,game,root/(std::string("native-save-")+family),URGAL_RENDER_MODE_RENDER_IR);
            assert(strict.create()==0);
            size_t phase_index=0;
            bool quit=false;
            for(int tick=1;tick<=17&&!quit;++tick) {
                const auto step=strict.step(16000);
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==(tick<17&&tick%2==1));
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==17));
                if(step.flags&URGAL_STEP_FLAG_IR_DIRTY) {
                    UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);
                    assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                    assert(phase_index<phases.size());
                    const auto phase=phases[phase_index++];
                    const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                    std::vector<std::array<int,4>> expected;
                    if(phase.secondary_format)expected.push_back({0x80,phase.secondary_format,0,phase.secondary});
                    if(sentinel&&(phase.secondary==0x7000||phase.secondary==0x7001)&&(phase.px||phase.py))
                        expected.push_back({0x80,0,0,phase.secondary});
                    if(!phase.secondary_format || phase.parameter!=256) {
                        const auto primary_mode=sentinel?(phase.secondary==0x7001?0xc1:(phase.secondary==0x7000||phase.parameter!=0?0xc0:0x80)):
                            backf?1:(phase.secondary_format?0xf0:(phase.secondary==0x7000?0xc0:0xc1));
                        expected.push_back({primary_mode,phase.primary_format,phase.parameter,phase.primary});
                    }
                    size_t pos=0,draw=0;
                    while((pos=json.find(R"("native_blend":)",pos))!=std::string_view::npos) {
                        assert(draw<expected.size());
                        const auto start=json.rfind('{',pos),end=json.find('}',pos);
                        assert(start!=std::string_view::npos&&end!=std::string_view::npos);
                        const auto command=json.substr(start,end-start+1);
                        const auto exp=expected[draw++];
                        assert(command.find(std::string(R"("native_blend":)")+std::to_string(exp[0])+",")!=std::string_view::npos);
                        if(exp[1]) {
                            assert(command.find(std::string(R"("native_bitmap_format":)")+std::to_string(exp[1])+",")!=std::string_view::npos);
                            assert(command.find(std::string(R"("native_bitmap_parameter":)")+std::to_string(exp[2])+",")!=std::string_view::npos);
                            assert(command.find(exp[0]==0x80||exp[0]==0xf0?"legacy_rgbx_copy_interpolation":
                                exp[0]==1?"legacy_rgb_alpha7":"legacy_rgbx_fade")!=std::string_view::npos);
                        } else {
                            assert(command.find(R"("native_bitmap_format":null)")!=std::string_view::npos);
                            assert(command.find(R"("blend":"replace")")!=std::string_view::npos);
                        }
                        if(backf&&exp[1]) {
                            const auto x=exp[0]==0x80&&!sentinel?phase.sx:phase.px;
                            const auto y=exp[0]==0x80&&!sentinel?phase.sy:phase.py;
                            // Both fields refer to actual clipped source geometry;
                            // negative zeros are also valid JSON float zeros.
                            if(x)assert(command.find(std::string(R"("rect":[)")+std::to_string(-x)+".0,")!=std::string_view::npos);
                            if(y) {
                                const auto rect=command.find(R"("rect":[)");
                                const auto comma=command.find(',',rect);
                                assert(comma!=std::string_view::npos&&command.substr(comma+1).starts_with(std::to_string(-y)+".0,"));
                            }
                        }
                        constexpr std::string_view texture_field=R"("texture_id":)";
                        const auto field=command.find(texture_field);
                        assert(field!=std::string_view::npos);
                        const auto texture_id=static_cast<uint32_t>(std::stoul(std::string(command.substr(field+texture_field.size()))));
                        const auto* texture=std::find_if(view.textures,view.textures+view.texture_count,
                            [&](const auto& candidate){return candidate.texture_id==texture_id;});
                        assert(texture!=view.textures+view.texture_count&&texture->byte_len==(exp[1]?800*600*4:4));
                        if(!exp[1]) {
                            const uint8_t channel=exp[3]==0x7001?255:0;
                            assert(texture->width==1&&texture->height==1&&texture->pixels[0]==channel&&texture->pixels[1]==channel&&texture->pixels[2]==channel&&texture->pixels[3]==255);
                            pos=end+1;continue;
                        }
                        const std::array<uint8_t,4> color=exp[3]==11?std::array<uint8_t,4>{190,11,80,0}:
                            exp[3]==12?std::array<uint8_t,4>{20,110,40,128}:
                            exp[3]==13?std::array<uint8_t,4>{200,0,0,200}:std::array<uint8_t,4>{0,200,10,0};
                        for(size_t at=0;at<texture->byte_len;at+=4) {
                            const auto* pixels=texture->pixels+at;
                            assert(std::equal(color.begin(),color.begin()+(exp[1]==1?3:4),pixels));
                        }
                        pos=end+1;
                    }
                    assert(draw==expected.size());
                    for(uint32_t i=0;i<view.texture_count;++i) {
                        const auto& tex=view.textures[i];
                        assert((tex.width==800&&tex.height==600&&tex.byte_len==800*600*4)||(sentinel&&tex.width==1&&tex.height==1&&tex.byte_len==4));
                    }

                    api.release_render_ir(strict.host.core_instance,&view);
                }
                quit=bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED);
            }
            assert(quit&&phase_index==phases.size());
            std::puts(sentinel?"ETHORNELL_NATIVE_BACKF_SENTINEL=PASS REAL_VM_EIGHT_PHASES CONDITIONAL_1PX_FILL_RAW_SOURCE":
                backf?"ETHORNELL_NATIVE_BACKF=PASS REAL_VM_EIGHT_PHASES UNMASKED_RAW1_CLIPPED_SOURCE_ROLES":
                "ETHORNELL_NATIVE_BACKB=PASS REAL_VM_EIGHT_PHASES MIXED_FORMAT_SOURCE_ROLES_ORDERED");
        }
        // Actual Graph90:43/38 authored VM mask operations. The mask
        // is format3 low-byte authored data (RGBA red), not synthesized
        // alpha. Both actual mask and exact 256x1 coefficients are retained.
        {
            const auto game=root/"backf-masked";
            background_fixture(game,BackgroundFixture::BackFMasked);
            Session strict(api,game,root/"backf-masked-save",URGAL_RENDER_MODE_RENDER_IR);
            assert(strict.create()==0);
            size_t phase_index=0;
            for(int tick=1;tick<=17;++tick) {
                const auto step=strict.step(16000);
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==(tick<17&&tick%2==1));
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==17));
                if(!(step.flags&URGAL_STEP_FLAG_IR_DIRTY))continue;
                const auto phase=BACKF_MASKED_PHASES[phase_index++];
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);
                assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                const bool visible=phase.primary_format==1;
                assert((json.find(R"("blend":"legacy_rgbx_masked")")!=std::string_view::npos)==visible);
                assert(json.find(phase.secondary_format?"legacy_rgbx_copy_interpolation":R"("blend":"replace")")!=std::string_view::npos);
                const UrgalTextureViewV1 *mask=nullptr,*table=nullptr; // typed immutable packet operands
                for(uint32_t i=0;i<view.texture_count;++i) {
                    const auto& tex=view.textures[i];
                    if(tex.width==5&&tex.height==3)mask=&tex;
                    else if(tex.width==256&&tex.height==1)table=&tex;
                    else assert((tex.width==800&&tex.height==600)||(tex.width==1&&tex.height==1));
                }
                assert(bool(mask)==visible&&bool(table)==visible);
                if(visible) {
                    assert(mask->byte_len==5*3*4&&table->byte_len==256*4);
                    for(size_t i=0;i<mask->byte_len;i+=4) assert(mask->pixels[i]==phase.mask_byte&&mask->pixels[i+3]==255);
                    const auto control=phase.control?(phase.control_mode==1?256-phase.parameter:phase.parameter):0;
                    const auto coeff=[&](int m)->int {
                        if(phase.mask_parameter<8) {
                            int k=256-phase.parameter*((1<<phase.mask_parameter)+1)+(m<<phase.mask_parameter);
                            if(k<=0)return 0;
                            k=std::min(k,256)/2;
                            return control?(k*(256-control))/8:k*32;
                        }
                        const int raw=256-2*phase.parameter+m;
                        if(raw<=0)return 0;
                        if(raw>=256&&!control)return 4096;
                        const double index=std::min(raw,256), lobes=2*(phase.mask_parameter&7)+1;
                        const double scale=lobes/256, span=256/lobes;
                        const int lobe=static_cast<int>(index*scale);
                        const double local=index-lobe*span;
                        const double triangle=lobe%2?span-local:local;
                        return control?(static_cast<int>(triangle*256*control*scale)>>4):static_cast<int>(triangle*256*scale)*16;
                    };
                    for(int m=0;m<256;++m) {
                        const int actual=table->pixels[4*m]+256*table->pixels[4*m+1];
                        assert(actual==coeff(m));
                    }
                    if(phase.mask_parameter==9&&!control)assert(table->pixels[4*86]+256*table->pixels[4*86+1]==253*16);
                }
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phase_index==BACKF_MASKED_PHASES.size());
            std::puts("ETHORNELL_NATIVE_BACKF_MASKED=PASS REAL_VM_EIGHT_PHASES RAW_FORMAT3 Q7_Q8_Q12 TABLE_EXACT NATIVE_NOOP");
        }
        for(bool current:{false,true}){
            const auto tag=current?"backn-current-literal":"backn-literal";
            const auto game=root/tag;backn_fixture(game,current);
            Session strict(api,game,root/(std::string(tag)+"-save"),URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            size_t phases=0;
            constexpr std::array<int,8> dirty_ticks{1,2,4,6,8,10,12,14};
            for(int tick=1;tick<=16;++tick){
                const auto step=strict.step(16000);
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                const bool dirty=std::find(dirty_ticks.begin(),dirty_ticks.end(),tick)!=dirty_ticks.end();
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==16));
                if(!(step.flags&URGAL_STEP_FLAG_IR_DIRTY))continue;
                const auto i=phases++;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                if(current)assert(json.find(R"("logical_width":800)")!=std::string_view::npos&&json.find(R"("logical_height":600)")!=std::string_view::npos);
                const bool copy_argb=i==1||i==4,fill=i==3||i==5,copy_rgbx=i==0||i==7;
                assert((json.find("bgi_16562_argb_to_rgbx")!=std::string_view::npos)==(current&&copy_argb));
                size_t copies=0,copy_pos=0;while((copy_pos=json.find("legacy_rgbx_copy_interpolation",copy_pos))!=std::string_view::npos){++copies;++copy_pos;}
                if(copies!=static_cast<size_t>(1+copy_argb))std::fprintf(stderr,"BackN phase=%zu exact-copy count=%zu expected=%d\n",i+1,copies,1+copy_argb);
                assert(copies==static_cast<size_t>(1+copy_argb));
                size_t draws=0,pos=0;while((pos=json.find(R"("native_blend":)",pos))!=std::string_view::npos){++draws;++pos;}
                assert(draws==static_cast<size_t>(copy_argb||fill||copy_rgbx?2:1));
                bool black=false,found_small_source=false;for(uint32_t n=0;n<view.texture_count;++n){const auto& texture=view.textures[n];
                    if(current&&texture.width==5&&texture.height==3){
                        constexpr std::array<uint8_t,5> alphas{254,127,255,1,0};
                        for(int j=0;j<15;++j){
                            if(i==1){assert(texture.pixels[j*4]==17*j+1&&texture.pixels[j*4+1]==200-7*j&&texture.pixels[j*4+2]==3+11*j&&texture.pixels[j*4+3]==alphas.at(static_cast<size_t>(j%5)));}
                            else{assert(texture.pixels[j*4]==200&&texture.pixels[j*4+1]==0&&texture.pixels[j*4+2]==0&&texture.pixels[j*4+3]==254);}
                        }
                        found_small_source=true;
                    }
                    if(texture.width==1&&texture.height==1){assert(texture.byte_len==4&&texture.pixels[0]==0&&texture.pixels[1]==0&&texture.pixels[2]==0&&texture.pixels[3]==255);black=true;}
                }
                assert(black==fill&&found_small_source==(copy_argb&&current));
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phases==8);
            std::puts(current?"ETHORNELL_NATIVE_BACKN_CURRENT=PASS REAL_VM_EIGHT_PHASES CURRENT_RAW80 MIXED_ALPHA SMALL_EXTENT STALE_INACTIVE_BLACK":"ETHORNELL_NATIVE_BACKN=PASS REAL_VM_EIGHT_PHASES LITERAL_COPY STALE_INACTIVE_BLACK RGBX_FAST ARGB_Q7 NOOP_DRAW_DISABLED");
        }
        for(bool current:{false,true}){
            const auto tag=current?"window-current-selectors":"window-selectors";
            const auto game=root/tag;window_selector_fixture(game,current);
            Session strict(api,game,root/(std::string(tag)+"-save"),URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);

            const auto phases=window_phases(current);size_t phase_index=0;
            for(size_t tick=1;tick<=phases.size()*2;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<phases.size()*2);
                assert(step.frame_index==tick&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==phases.size()*2));
                if(!dirty)continue;
                const auto& p=phases.at(phase_index++);
                const bool visible=p.enabled&&p.mask<256&&p.multiplier!=0;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                if(current)assert(json.find(R"("logical_width":800)")!=std::string_view::npos&&json.find(R"("logical_height":600)")!=std::string_view::npos);
                size_t draws=0,pos=0;while((pos=json.find(R"("native_blend":)",pos))!=std::string_view::npos){++draws;++pos;}
                if(draws!=static_cast<size_t>(visible?2:1))std::fprintf(stderr,"Window phase=%zu tick=%zu draws=%zu visible=%d\n",phase_index,tick,draws,visible);
                assert(draws==static_cast<size_t>(visible?2:1));
                size_t owned_sources=0;
                for(uint32_t n=0;n<view.texture_count;++n){
                    const auto& t=view.textures[n];
                    if(t.width==(current?33:40)&&t.height==(current?21:22)){
                        if(!current||p.opaque){assert(t.pixels[0]==190&&t.pixels[1]==80&&t.pixels[2]==24&&t.pixels[3]==(p.opaque?255:200));}
                        else{
                            constexpr std::array<uint8_t,5> alphas{254,127,255,1,0};
                            for(int y=0;y<21;++y)for(int x=0;x<33;++x){
                                const int at=(y*33+x)*4;
                                if(y<3&&x<5){const int i=y*5+x;
                                    assert(t.pixels[at]==17*i+1&&t.pixels[at+1]==200-7*i&&t.pixels[at+2]==3+11*i&&t.pixels[at+3]==alphas.at(static_cast<size_t>(i%5)));
                                }else{assert(t.pixels[at]==0&&t.pixels[at+1]==0&&t.pixels[at+2]==0&&t.pixels[at+3]==0);}
                            }
                        }
                        ++owned_sources;
                    }
                }
                assert(owned_sources==size_t(visible));
                assert((json.find("bgi_16562_argb_to_rgbx")!=std::string_view::npos)==(visible&&current));
                if(visible){
                    int32_t own=p.p;
                    if(p.raw==1||(p.raw>=0x20&&p.raw<=0x24))own=256-((p.multiplier*(256-p.p)*(256-p.mask))>>16);
                    if(p.raw==2||p.raw==3||p.raw==4||p.raw==0xc0||p.raw==0xc1)own=(p.p*p.multiplier*(256-p.mask))>>16;
                    const int32_t effective=256-(((256-p.global)*(256-own))>>8);
                    assert(json.find("\"native_bitmap_parameter\":"+std::to_string(effective)+",\"native_blend\":"+std::to_string(p.raw)+",")!=std::string_view::npos);
                }
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phase_index==85);
            std::puts(current?"ETHORNELL_NATIVE_WINDOW_CURRENT=PASS REAL_VM_85_PHASES SOURCE2 MIXED_ALPHA_EXACT_GLOBAL_MASK_MULTIPLIER":"ETHORNELL_NATIVE_WINDOW=PASS REAL_VM_85_PHASES SOURCE2 EXACT_GLOBAL_MASK_MULTIPLIER RAW5_DISTINCT_C0");

        }
        // Original CDspObjSprite mode2 identity falls into its plain raw
        // bitmap draw. Compare actual separate authored VMs, not projected
        // plans, at both source formats and three raw multiply endpoints.
        for(int format:{1,2})for(int parameter:{0,229,256}){
            const auto tag=std::to_string(format)+"-"+std::to_string(parameter);
            const auto plain_game=root/("sprite-plain-"+tag),identity_game=root/("sprite-identity-"+tag);
            blend_selector_fixture(plain_game,4,format,parameter);
            blend_selector_fixture(identity_game,4,format,parameter,false,true);
            Session plain(api,plain_game,root/("sprite-plain-save-"+tag),URGAL_RENDER_MODE_RENDER_IR);
            Session identity(api,identity_game,root/("sprite-identity-save-"+tag),URGAL_RENDER_MODE_RENDER_IR);
            assert(plain.create()==0&&identity.create()==0);
            int exact=0;bool quit=false,arithmetic=false;
            for(int tick=1;tick<=24;++tick){
                const auto p=plain.step(16000),q=identity.step(16000);
                plain.pcm(1000);identity.pcm(1000);
                assert(p.flags==q.flags&&p.frame_index==q.frame_index);
                if(p.flags&URGAL_STEP_FLAG_IR_DIRTY){
                    UrgalRenderIrViewV1 x{},y{};x.struct_size=sizeof(x);y.struct_size=sizeof(y);
                    assert(api.acquire_render_ir(plain.host.core_instance,&x)==0&&api.acquire_render_ir(identity.host.core_instance,&y)==0);
                    const std::string_view a(reinterpret_cast<const char*>(x.command_bytes),x.command_byte_len),b(reinterpret_cast<const char*>(y.command_bytes),y.command_byte_len);
                    const auto ax=a.find(",\"forced\":"),by=b.find(",\"forced\":");
                    assert(ax!=std::string_view::npos&&by!=std::string_view::npos&&a.substr(0,ax)==b.substr(0,by));
                    assert(x.texture_count==y.texture_count);
                    for(uint32_t n=0;n<x.texture_count;++n){
                        const auto& u=x.textures[n];const auto& v=y.textures[n];
                        assert(u.width==v.width&&u.height==v.height&&u.byte_len==v.byte_len&&std::equal(u.pixels,u.pixels+u.byte_len,v.pixels));
                    }
                    arithmetic|=a.find("legacy_rgbx_arithmetic")!=std::string_view::npos;
                    ++exact;
                    api.release_render_ir(plain.host.core_instance,&x);api.release_render_ir(identity.host.core_instance,&y);
                }
                if(p.flags&URGAL_STEP_FLAG_QUIT_REQUESTED){quit=true;break;}
            }
            assert(quit&&arithmetic&&exact>3);
        }
        std::puts("ETHORNELL_NATIVE_MODE2_IDENTITY=PASS SIX_ACTUAL_PLAIN_VS_IDENTITY_EXACT_IR_AND_TEXTURES");
        {
            const auto game=root/"sprite-mask";sprite_mask_fixture(game);
            Session strict(api,game,root/"sprite-mask-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            size_t phase=0;
            for(size_t tick=1;tick<=44;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<44);
                assert(step.frame_index==tick&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==44));
                if(!dirty)continue;
                const auto sf=phase<11?1:2;
                const auto& q=SPRITE_MASK_PHASES.at(phase%11);++phase;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                const bool direct=q[2]==0||q[2]==1||q[2]==0x20;
                const bool masked=q[1]<256;
                assert((json.find("\"kind\":\"sprite\"")!=std::string_view::npos)==masked);
                assert((json.find("\"blend\":\"legacy_rgbx_sprite_mask\"")!=std::string_view::npos)==(masked&&direct));
                if(masked){
                    assert(json.find("\"threshold\":"+std::to_string(q[1]))!=std::string_view::npos);
                    assert(json.find("\"source_format\":"+std::to_string(sf))!=std::string_view::npos);
                    assert(json.find("\"shift\":"+std::to_string(direct?(q[0]&31):std::min(q[0],6)))!=std::string_view::npos);
                }
                size_t raw=0,retained=0;
                for(uint32_t n=0;n<view.texture_count;++n){
                    const auto& tex=view.textures[n];
                    if(tex.width!=3||tex.height!=2)continue;
                    assert(tex.byte_len==24);
                    bool mask=true;
                    for(size_t i=0;i<6;++i)mask=mask&&tex.pixels[i*4]==SPRITE_MASK_VALUES[i]&&tex.pixels[i*4+1]==0&&tex.pixels[i*4+2]==0&&tex.pixels[i*4+3]==255;
                    if(mask){++retained;continue;}
                    for(size_t i=0;i<6;++i){
                        const auto color=SPRITE_MASK_SOURCE[i];
                        assert(tex.pixels[i*4]==static_cast<uint8_t>(color>>16));
                        assert(tex.pixels[i*4+1]==static_cast<uint8_t>(color>>8));
                        assert(tex.pixels[i*4+2]==static_cast<uint8_t>(color));
                        if(sf==2)assert(tex.pixels[i*4+3]==static_cast<uint8_t>(color>>24));
                    }
                    ++raw;
                }
                assert(raw==1&&retained==static_cast<size_t>(masked));
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phase==22);
            std::puts("ETHORNELL_NATIVE_SPRITE_MASK=PASS TWENTY_TWO_ACTUAL_PHASES CONFIGURE_OWNED_MASK_DIRECT_Q12_FORMAT2_INTERMEDIATE_PLAIN_ENDPOINT");
        }
        {
            const auto game=root/"sprite-mask-current-filter";sprite_mask_current_filter_fixture(game);
            Session strict(api,game,root/"sprite-mask-current-filter-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            size_t phases=0;
            for(size_t tick=1;tick<=108;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<108);
                assert(step.frame_index==tick&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==108));
                if(!dirty)continue;
                ++phases;
                const auto sf=phases<=25?1:2;
                const bool masked=tick<104,active=tick<106;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                assert((json.find("\"kind\":\"sprite\"")!=std::string_view::npos)==masked);
                assert((json.find("\"direct\":false")!=std::string_view::npos)==masked);
                assert((json.find("affine_color_filter_plain")!=std::string_view::npos)==(tick==104));
                assert((json.find("color_filters")!=std::string_view::npos)==active);
                assert(json.find("bgi_16562_argb_to_rgbx")!=std::string_view::npos);
                size_t raw=0,retained=0,coefficients=0;
                for(uint32_t i=0;i<view.texture_count;++i){
                    const auto& t=view.textures[i];
                    if(t.width==2&&t.height==3){assert(t.byte_len==24);++coefficients;continue;}
                    if(t.width!=3||t.height!=2)continue;
                    assert(t.byte_len==24);
                    bool mask=true;
                    for(size_t j=0;j<6;++j)mask=mask&&t.pixels[j*4]==SPRITE_MASK_VALUES[j]&&t.pixels[j*4+1]==0&&t.pixels[j*4+2]==0&&t.pixels[j*4+3]==255;
                    if(mask){++retained;continue;}
                    for(size_t j=0;j<6;++j){
                        const auto color=SPRITE_MASK_SOURCE[j];
                        assert(t.pixels[j*4]==static_cast<uint8_t>(color>>16));
                        assert(t.pixels[j*4+1]==static_cast<uint8_t>(color>>8));
                        assert(t.pixels[j*4+2]==static_cast<uint8_t>(color));
                        if(sf==2)assert(t.pixels[j*4+3]==static_cast<uint8_t>(color>>24));
                    }
                    ++raw;
                }
                assert(raw==1&&retained==size_t(masked)&&coefficients==size_t(active));
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phases==54);
            for(int variant:{1,2}){
                const auto other=root/("sprite-mask-current-filter-refuse-"+std::to_string(variant));sprite_mask_current_filter_fixture(other,variant);
                Session refused(api,other,root/("sprite-mask-current-filter-refuse-save-"+std::to_string(variant)),URGAL_RENDER_MODE_RENDER_IR);
                assert(refused.create()==0);
                UrgalStepResultV1 result{sizeof(result),0,0,0,0};
                assert(api.step(refused.host.core_instance,16000,&result)==URGAL_CORE_ERR_UNSUPPORTED);
                assert(!(result.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(std::string_view(api.last_error(refused.host.core_instance)).find("unqualified native Sprite mode3 selector")!=std::string_view::npos);
            }
            std::puts("ETHORNELL_NATIVE_SPRITE_MASK_CURRENT_FILTER=PASS 54_ACTUAL_PHASES BOTH_FORMATS_ALL25_FILTERED_TEMP_PLAIN_ENDPOINT_FOREIGN_RGB1_ENDPOINT_REFUSED_NO_CPU_FRAME");
        }
        {
            const auto game=root/"sprite-vector-current";sprite_vector_current_fixture(game);
            Session strict(api,game,root/"sprite-vector-current-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            size_t phase=0;
            constexpr std::array<int32_t,7> params{0,1,27,128,255,0,128};
            constexpr std::array<uint8_t,5> alpha{0,254,255,1,127};
            for(size_t tick=1;tick<=32;++tick){
                const bool dirty=tick==1||(tick%2==0&&tick>=4&&tick<=28);
                const auto step=strict.step(16000);strict.pcm(1000);
                assert(step.frame_index==tick&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==32));
                if(!dirty)continue;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                const auto sf=phase<7?1:2;
                assert(json.find("vector_q16_q4")!=std::string_view::npos&&json.find("color_filters")==std::string_view::npos);
                assert((json.find("bgi_16562_argb_to_rgbx")!=std::string_view::npos)==(sf==2));
                assert(json.find("\"native_bitmap_parameter\":"+std::to_string(params[phase%7]))!=std::string_view::npos);
                assert(view.texture_count==4);size_t raw=0,map=0,waves=0;
                for(uint32_t i=0;i<view.texture_count;++i){
                    const auto& t=view.textures[i];
                    if(t.width==5&&t.height==3){
                        ++raw;assert(t.byte_len==60);
                        for(size_t j=0;j<15;++j){
                            assert(t.pixels[j*4]==uint8_t(17*j+1)&&t.pixels[j*4+1]==uint8_t(200-7*j)&&t.pixels[j*4+2]==uint8_t(3+11*j));
                            if(sf==2)assert(t.pixels[j*4+3]==alpha[j%5]);
                        }
                    }else if(t.width==30&&t.height==1){++map;assert(t.byte_len==120);}
                    else if(t.width==20&&t.height==1){++waves;assert(t.byte_len==80);}
                }
                assert(raw==1&&map==1&&waves==1);++phase;
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phase==14);
            const auto other=root/"sprite-vector-current-foreign";sprite_vector_current_fixture(other,1);
            Session refused(api,other,root/"sprite-vector-current-foreign-save",URGAL_RENDER_MODE_RENDER_IR);
            assert(refused.create()==0);UrgalStepResultV1 result{sizeof(result),0,0,0,0};
            assert(api.step(refused.host.core_instance,16000,&result)==URGAL_CORE_ERR_UNSUPPORTED);
            assert(!(result.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
            assert(std::string_view(api.last_error(refused.host.core_instance)).find("unqualified native Sprite mode4 source")!=std::string_view::npos);
            std::puts("ETHORNELL_NATIVE_SPRITE_VECTOR_CURRENT=PASS 14_ACTUAL_PHASES EXACT_PROPERTY11_BYPASS_RAW1_PROFILE_QUIET_FILTER_ONLY_FOREIGN_REFUSED_NO_CPU_FRAME");
        }
        {
            const auto game=root/"sprite-vector";sprite_vector_fixture(game);
            Session strict(api,game,root/"sprite-vector-save",URGAL_RENDER_MODE_RENDER_IR);
            assert(strict.create()==0);size_t phase=0;
            const std::array<int32_t,4> sine{0,6,0,-6};
            for(size_t tick=1;tick<=24;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<24);
                assert(step.frame_index==tick&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==24));
                if(!dirty)continue;
                const auto sf=phase<6?1:2;const auto& q=SPRITE_VECTOR_PHASES.at(phase%6);++phase;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                assert(json.find("\"kind\":\"vector_q16_q4\"")!=std::string_view::npos);
                assert(json.find(q[1]?"\"clip_xy\":true":"\"clip_xy\":false")!=std::string_view::npos);
                assert(json.find("\"wave_count\":20")!=std::string_view::npos);
                assert(json.find("\"native_bitmap_parameter\":128")!=std::string_view::npos);
                size_t raw=0,maps=0,waves=0;
                for(uint32_t n=0;n<view.texture_count;++n){
                    const auto& tex=view.textures[n];
                    if(tex.width==5&&tex.height==3){
                        assert(tex.byte_len==60);
                        for(size_t i=0;i<15;++i){
                            assert(tex.pixels[i*4]==17*i+1&&tex.pixels[i*4+1]==200-7*i&&tex.pixels[i*4+2]==3+11*i);
                            if(sf==2)assert(tex.pixels[i*4+3]==20+13*i);
                        }
                        ++raw;
                    }else if(tex.width==30&&tex.height==1){
                        assert(tex.byte_len==120);
                        for(size_t i=0;i<15;++i){
                            const int x=(q[0]==0||q[0]==2)?32767:0;
                            const int y=(q[0]==1||q[0]==3)?32767:0;
                            const auto value=((q[0]==0||q[0]==3)?i/5:i%5)*4;
                            assert(tex.pixels[i*8]==static_cast<uint8_t>(x)&&tex.pixels[i*8+1]==static_cast<uint8_t>(x>>8));
                            assert(tex.pixels[i*8+2]==static_cast<uint8_t>(y)&&tex.pixels[i*8+3]==static_cast<uint8_t>(y>>8));
                            assert(tex.pixels[i*8+4]==value&&tex.pixels[i*8+5]==0&&tex.pixels[i*8+6]==0&&tex.pixels[i*8+7]==0);
                        }
                        ++maps;
                    }else if(tex.width==20&&tex.height==1){
                        assert(tex.byte_len==80);
                        for(size_t i=0;i<20;++i){
                            // The axis uses only exact multiples of four;
                            // all intervening native samples remain owned bytes.
                            if(i%4)continue;
                            const int value=(sine.at((i/4+4-static_cast<size_t>(q[3]))%4)*q[2])>>8;
                            assert(tex.pixels[i*4]==static_cast<uint8_t>(value)&&tex.pixels[i*4+1]==static_cast<uint8_t>(value>>8));
                            assert(tex.pixels[i*4+2]==0&&tex.pixels[i*4+3]==0);
                        }
                        ++waves;
                    }
                }
                assert(raw==1&&maps==1&&waves==1);
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phase==12);
            std::puts("ETHORNELL_NATIVE_SPRITE_VECTOR=PASS TWELVE_ACTUAL_PHASES RETAINED_MAP_AND_WAVE_Q16_Q4_EXACT_FORMAT_FLAG_CLIP");
        }
        {
            const auto game=root/"backs";backs_fixture(game);
            Session strict(api,game,root/"backs-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            constexpr std::array<size_t,10> textures{2,5,2,4,4,2,2,2,2,1};
            constexpr std::array<size_t,10> copies{1,4,1,4,4,1,1,1,1,0};
            size_t phases=0;
            for(int tick=1;tick<=20;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<20);
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==20));
                if(!dirty)continue;
                const auto phase=phases++;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                assert(view.texture_count==textures.at(phase));
                const auto occurrences=[&](std::string_view needle){size_t n=0,pos=0;while((pos=json.find(needle,pos))!=std::string_view::npos){++n;pos+=needle.size();}return n;};
                assert(occurrences("\"blend\":\"replace\"")==copies.at(phase));
                if(phase==1||phase==3||phase==4){
                    // Full rectangles rather than a screen-pre-cropped intermediate.
                    for(const auto* origin:{"[-321.0,-211.0,800.0,600.0]","[479.0,-211.0,800.0,600.0]","[-321.0,389.0,800.0,600.0]","[479.0,389.0,800.0,600.0]"})
                        assert(json.find(origin)!=std::string_view::npos);
                }
                size_t sentinels=0,lower=0;
                for(size_t j=0;j<view.texture_count;++j){
                    const auto& tex=view.textures[j];
                    if(tex.width==1&&tex.height==1){++sentinels;assert(tex.byte_len==4&&tex.pixels[0]==0&&tex.pixels[1]==0&&tex.pixels[2]==0&&tex.pixels[3]==255);continue;}
                    assert(tex.width==800&&tex.height==600&&tex.byte_len==800*600*4);
                    const std::array<uint8_t,3> initial{tex.pixels[0],tex.pixels[1],tex.pixels[2]};
                    if(initial==std::array<uint8_t,3>{80,180,50}){++lower;continue;}
                    int32_t role=-1;for(int32_t r=0;r<4;++r)if(initial==backs_color(r,0))role=r;
                    assert((role>=0||initial==std::array<uint8_t,3>{153,119,85}||initial==std::array<uint8_t,3>{94,23,190}));
                    for(size_t y=0;y<600;++y)for(size_t x=0;x<800;++x){
                        const auto tile=static_cast<int32_t>(y/300*2+x/400);const auto rgb=role<0?initial:backs_color(role,tile);const auto at=(y*800+x)*4;
                        assert(tex.pixels[at]==rgb[0]&&tex.pixels[at+1]==rgb[1]&&tex.pixels[at+2]==rgb[2]);
                    }
                }
                assert(lower==1&&sentinels==size_t(phase==6||phase==8));
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phases==10);
            std::puts("ETHORNELL_NATIVE_BACKS=PASS TEN_ACTUAL_PHASES FULL_QUAD_ROLES_OFFSCREEN_SKIP_ALIAS_MUTATION_ALL_GENERATIONS");
        }
        {
            const auto game=root/"mode6-current-selectors";mode6_native_fixture(game,2,72,false,false,1);
            Session strict(api,game,root/"mode6-current-selectors-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            constexpr std::array<int,25> modes{2,0,1,0x20,3,4,5,6,7,8,9,0x21,0x22,0x23,0x24,0x25,0x26,0x27,0x40,0x41,0x80,0xc0,0xc1,0xf0,0xff};
            size_t phases=0;
            for(int tick=1;tick<=100;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<100);
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==100));
                if(!dirty)continue;
                const int sf=1+int(phases/25),raw=modes.at(phases%25);
                const bool active=((phases%25)+size_t(sf))%2==0,direct=!active&&(raw==0||raw==1||raw==0x20);
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                assert(json.find("\"kind\":\"perspective_bgi16562_amd_q12\"")!=std::string_view::npos);
                assert(json.find("\"native_blend\":"+std::to_string(raw)+",")!=std::string_view::npos);
                assert(json.find("\"source_format\":"+std::to_string(sf))!=std::string_view::npos);
                assert(json.find(direct?"\"direct\":true":"\"direct\":false")!=std::string_view::npos);
                assert((json.find("\"color_filters\":")!=std::string_view::npos)==active);
                assert(view.texture_count==(active?5u:4u));
                size_t source=0,table=0,rows=0,profile=0;
                for(size_t n=0;n<view.texture_count;++n){const auto& t=view.textures[n];
                    if(t.width==6&&t.height==5){
                        ++source;assert(t.byte_len==120);
                        for(size_t q=0;q<30;++q){
                            assert(t.pixels[4*q]==uint8_t(17*q+5)&&t.pixels[4*q+1]==uint8_t(201-5*q)&&t.pixels[4*q+2]==uint8_t(11*q+3));
                            if(sf==2)assert(t.pixels[4*q+3]==uint8_t(31*q+13));
                        }
                    }else if(t.width==2&&t.height==3){++table;assert(t.byte_len==24);}
                    else if(t.width==8&&t.height==9){++rows;assert(t.byte_len==288);}
                    else if(t.width==4096&&t.height==1){++profile;assert(t.byte_len==16384);}
                }
                assert(source==1&&table==size_t(active)&&rows==1&&profile==1);
                ++phases;api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phases==50);
            const auto hidden=root/"mode6-current-rgb1-hidden-channel";mode6_native_fixture(hidden,2,72,false,false,2);
            Session refused(api,hidden,root/"mode6-current-rgb1-hidden-channel-save",URGAL_RENDER_MODE_RENDER_IR);assert(refused.create()==0);
            UrgalStepResultV1 denied{sizeof(denied),0,0,0,0};
            assert(api.step(refused.host.core_instance,16000,&denied)==URGAL_CORE_ERR_UNSUPPORTED);
            assert(!(denied.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
            assert(std::string_view(api.last_error(refused.host.core_instance)).find("unqualified native Sprite mode6 selector 255")!=std::string_view::npos);
            std::puts("ETHORNELL_NATIVE_MODE6_CURRENT_RAW_MATRIX=PASS 50_ACTUAL_PHASES ALL25_BOTH_FORMATS_DIRECT_TEMP_FILTER_HIDDEN_RGB1_REFUSED_NO_CPU_FRAME");
        }
        for(bool deformed:{false,true}){
            const std::string name=deformed?"mode6-deform":"mode6-native";
            const auto game=root/name;mode6_native_fixture(game,2,72,deformed);
            Session strict(api,game,root/(name+"-save"),URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            constexpr std::array<std::array<uint32_t,3>,13> raw_dimensions{{
                {6,5,1},{6,5,2},{6,7,2},{8,7,1},{8,8,2},{7,8,1},
                {3,3,2},{4,4,1},{11,9,2},{5,6,1},{5,6,1},{5,6,1},{5,6,1}
            }};
            constexpr std::array<std::array<uint32_t,3>,12> deformed_dimensions{{
                {10,5,1},{12,5,2},{10,7,2},{13,10,1},{10,10,2},{12,10,1},
                {5,3,2},{8,6,1},{15,10,2},{5,12,1},{5,12,1},{5,12,1}
            }};
            const auto dimensions=deformed?std::vector<std::array<uint32_t,3>>(deformed_dimensions.begin(),deformed_dimensions.end()):std::vector<std::array<uint32_t,3>>(raw_dimensions.begin(),raw_dimensions.end());
            size_t phases=0;
            Bytes previous_rows,previous_reference,previous_deformation;
            const int last_tick=deformed?26:28;
            for(int tick=1;tick<=last_tick;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<last_tick);
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==last_tick));
                if(!dirty)continue;
                const auto phase=phases++;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                const bool projected=phase<dimensions.size();
                assert((json.find("\"kind\":\"perspective_bgi16562_amd_q12\"")!=std::string_view::npos)==projected);
                assert(json.find("runtime:sprite-mode6:")==std::string_view::npos);
                assert(view.texture_count==(projected?(deformed?5u:4u):1u));
                size_t backgrounds=0,raw_sources=0,coefficients=0,references=0,deformations=0;
                for(size_t n=0;n<view.texture_count;++n){
                    const auto& tex=view.textures[n];
                    if(tex.width==800&&tex.height==600){
                        ++backgrounds;assert(tex.byte_len==800*600*4&&tex.pixels[0]==100&&tex.pixels[1]==80&&tex.pixels[2]==60&&tex.pixels[3]==255);
                    }else if(tex.width==4096&&tex.height==1){
                        ++references;assert(tex.byte_len==16384&&projected);
                        const Bytes current(tex.pixels,tex.pixels+tex.byte_len);
                        if(phase==0)previous_reference=current;else assert(previous_reference==current);
                    }else if(tex.width==8){
                        ++coefficients;assert(projected&&tex.height==dimensions.at(phase)[1]+1&&tex.byte_len==32*tex.height);
                        Bytes current(tex.pixels,tex.pixels+tex.byte_len);
                        if(phase==11||phase==12)assert(previous_rows==current); // alpha or raw pixels retain geometry
                        if(phase==10)assert(previous_rows!=current); // heading explicitly rebuilt
                        previous_rows=std::move(current);
                    }else if(tex.width==1){
                        ++deformations;assert(deformed&&projected);
                        const bool mip=phase==6||phase==7;
                        const int32_t sw=mip?3:6,sh=mip?3:5;
                        assert(tex.height==static_cast<uint32_t>(sh)&&tex.byte_len==static_cast<size_t>(sh)*4);
                        const int32_t origin_phase=static_cast<int32_t>(std::min<size_t>(phase,9));
                        const int32_t amplitude=origin_phase%2==0?32768:65536;
                        const int32_t vw=sw+((((sw*(amplitude+65536))>>16)-sw+1)&~1);
                        constexpr std::array<int32_t,4> sine{0,1,0,-1};
                        for(int32_t y=0;y<sh;++y){
                            const int32_t offset=(sw-vw)*32768+(sine[(y+origin_phase)%4]*amplitude*sw)/2;
                            for(unsigned k=0;k<4;++k)assert(tex.pixels[4*y+k]==static_cast<uint8_t>(static_cast<uint32_t>(offset)>>(8*k)));
                        }
                        Bytes current(tex.pixels,tex.pixels+tex.byte_len);
                        if(phase>=10)assert(previous_deformation==current);
                        previous_deformation=std::move(current);
                    }else{
                        ++raw_sources;assert(projected);
                        const bool mip=phase==6||phase==7;
                        assert(tex.width==(mip?3u:6u)&&tex.height==(mip?3u:5u)&&tex.byte_len==tex.width*tex.height*4);
                        if(!mip)for(size_t i=0;i<30;++i){
                            if(phase==12)assert(tex.pixels[4*i]==200&&tex.pixels[4*i+1]==20&&tex.pixels[4*i+2]==40);
                            else{
                                assert(tex.pixels[4*i]==((17*i+5)&255)&&tex.pixels[4*i+1]==((201-5*i)&255)&&tex.pixels[4*i+2]==((11*i+3)&255));
                                if(dimensions.at(phase)[2]==2)assert(tex.pixels[4*i+3]==((31*i+13)&255));
                            }
                        }
                    }
                }
                assert(backgrounds==1&&raw_sources==size_t(projected)&&coefficients==size_t(projected)&&references==size_t(projected)
                    &&deformations==size_t(projected&&deformed));
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phases==(deformed?13u:14u));
            if(deformed){
                std::puts("ETHORNELL_NATIVE_MODE6_DEFORM=PASS THIRTEEN_ACTUAL_PHASES SHARED_Q16_Q4_THEN_AMD_Q12_Q15 RAW_MIP_HEADING_ALPHA_RELEASE");
                continue;
            }
            for(int variant=0;variant<3;++variant){
                const auto other=root/("mode6-refuse-"+std::to_string(variant));
                mode6_native_fixture(other,variant==1?3:2,variant==2?71:72);
                if(variant==0)assert(fs::remove(other/"fixture.exe"));
                Session refused(api,other,root/("mode6-refuse-save-"+std::to_string(variant)),URGAL_RENDER_MODE_RENDER_IR);
                assert(refused.create()==0);
                UrgalStepResultV1 result{sizeof(result),0,0,0,0};
                assert(api.step(refused.host.core_instance,16000,&result)==URGAL_CORE_ERR_UNSUPPORTED);
                assert(std::string_view(api.last_error(refused.host.core_instance)).find("Unqualified native Sprite mode6")!=std::string_view::npos);
                assert(!(result.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
            }
            std::puts("ETHORNELL_NATIVE_MODE6=PASS FOURTEEN_ACTUAL_PHASES AMD_Q12_ROWS_RAW_RGB_ARGB_MIP_HEADING_ALPHA_SAME_STEP_MUTATION_RELEASE_VERSION_REFUSED");
        }
        for(bool argb:{false,true}){
            const auto game=root/(argb?"mode6-dual-argb":"mode6-dual");mode6_dual_fixture(game,0,argb);
            Session strict(api,game,root/(argb?"mode6-dual-argb-save":"mode6-dual-save"),URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            constexpr std::array<int,11> mixes{0,1,27,128,255,256,128,128,128,128,27};
            size_t phases=0;
            Bytes previous_rows,previous_reference,previous_deformation;
            for(int tick=1;tick<=24;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<24);
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==24));
                if(!dirty)continue;
                const size_t phase=phases++;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                const bool projected=phase<mixes.size(),deformed=phase>=6&&projected,alias=phase==9;
                assert(view.texture_count==(projected?(deformed&&!alias?6u:5u):1u));
                assert((json.find("\"kind\":\"perspective_bgi16562_amd_q12\"")!=std::string_view::npos)==projected);
                assert(json.find("runtime:sprite-mode6:")==std::string_view::npos);
                const auto find_texture=[&](uint32_t id)->const UrgalTextureViewV1&{
                    for(size_t n=0;n<view.texture_count;++n)if(view.textures[n].texture_id==id)return view.textures[n];
                    assert(false);return view.textures[0];
                };
                const auto& base=find_texture(1);assert(base.width==800&&base.height==600&&base.byte_len==800*600*4);
                for(size_t i=0;i<base.byte_len;i+=4)assert(base.pixels[i]==100&&base.pixels[i+1]==80&&base.pixels[i+2]==60&&base.pixels[i+3]==255);
                if(projected){
                    assert((json.find("argb_q7_bgi16562_amd_q12")!=std::string_view::npos)==argb);
                    const auto prefix="\"source_mix\":{\"mix\":"+std::to_string(mixes.at(phase))+",";
                    assert(json.find(prefix)!=std::string_view::npos);
                    auto end=json.find('}',json.find(prefix));
                    if(argb)end=json.find('}',end+1);
                    assert(end!=std::string_view::npos&&json.substr(json.find(prefix),end-json.find(prefix)).find(alias?"\"texture_id\":2":"\"texture_id\":3")!=std::string_view::npos);
                    const auto& primary=find_texture(2);const auto& secondary=find_texture(alias?2:3);
                    assert(primary.width==6&&primary.height==5&&primary.byte_len==120&&secondary.width==6&&secondary.height==5&&secondary.byte_len==120);
                    for(size_t i=0;i<30;++i){
                        const std::array<uint8_t,4> a{uint8_t(17*i+5),uint8_t(201-5*i),uint8_t(11*i+3),argb?std::array<uint8_t,5>{0,1,127,254,255}[i%5]:uint8_t(255)};
                        const std::array<uint8_t,4> b=alias?a:phase>=7?std::array<uint8_t,4>{200,20,40,argb?uint8_t(128):uint8_t(255)}:std::array<uint8_t,4>{uint8_t(193-7*i),uint8_t(17+11*i),uint8_t(220-5*i),argb?std::array<uint8_t,7>{0,255,1,254,127,0,27}[i%7]:uint8_t(255)};
                        for(size_t k=0;k<4;++k){assert(primary.pixels[4*i+k]==a[k]);assert(secondary.pixels[4*i+k]==b[k]);}
                    }
                    const auto& reference=find_texture(4);assert(reference.width==4096&&reference.height==1&&reference.byte_len==16384);
                    Bytes current_ref(reference.pixels,reference.pixels+reference.byte_len);
                    if(phase>0)assert(previous_reference==current_ref);
                    previous_reference=std::move(current_ref);
                    const auto& rows=find_texture(5);assert(rows.width==8&&rows.height==(phase>=9?7u:6u));
                    Bytes current_rows(rows.pixels,rows.pixels+rows.byte_len);
                    if((phase>=1&&phase<=5)||phase==7||phase==8||phase==10)assert(previous_rows==current_rows);
                    if(phase==6||phase==9)assert(previous_rows!=current_rows);
                    previous_rows=std::move(current_rows);
                    if(deformed){
                        const auto& coefficients=find_texture(6);assert(coefficients.width==1&&coefficients.height==5&&coefficients.byte_len==20);
                        Bytes current(coefficients.pixels,coefficients.pixels+coefficients.byte_len);
                        if(phase>6)assert(current==previous_deformation);
                        previous_deformation=std::move(current);
                    }
                }
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phases==12);
            if(argb){std::puts("ETHORNELL_NATIVE_MODE6_ARGB_DUAL=PASS TWELVE_ACTUAL_PHASES NAMED_RAW_RECIPROCAL_EXACT_ROLES_ALIAS_MUTATION_RELEASE");continue;}
            for(int variant=1;variant<=4;++variant){
                const auto other=root/("mode6-dual-refuse-"+std::to_string(variant));mode6_dual_fixture(other,variant);
                Session refused(api,other,root/("mode6-dual-refuse-save-"+std::to_string(variant)),URGAL_RENDER_MODE_RENDER_IR);assert(refused.create()==0);
                if(variant==4){
                    // Adjacent native version cannot borrow the named
                    // current-profile ARGB reciprocal, never RGB1 fallback.
                    UrgalStepResultV1 result{sizeof(result),0,0,0,0};
                    assert(api.step(refused.host.core_instance,16000,&result)==URGAL_CORE_ERR_UNSUPPORTED);
                    assert(std::string_view(api.last_error(refused.host.core_instance)).find("Unqualified native Sprite mode6")!=std::string_view::npos);
                    assert(!(result.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                }else if(variant==2){
                    // Previously unqualified selected dual mip now uses
                    // the exact retained pair, not a mixed CPU raster.
                    const auto result=refused.step(16000);assert((result.flags&URGAL_STEP_FLAG_IR_DIRTY)&&!(result.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                    UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(refused.host.core_instance,&view)==0);
                    size_t roles=0;for(size_t n=0;n<view.texture_count;++n)if(view.textures[n].width==3&&view.textures[n].height==3)++roles;
                    assert(roles==2&&view.texture_count==5);api.release_render_ir(refused.host.core_instance,&view);
                }else{
                    // Native 90:5D ignores the mismatch status9 after
                    // common state; no new sprite is configured.
                    bool quit=false;size_t dirty=0;
                    for(int tick=1;tick<=4&&!quit;++tick){
                        const auto result=refused.step(16000);refused.pcm(1000);
                        assert(!(result.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                        if(result.flags&URGAL_STEP_FLAG_IR_DIRTY){
                            ++dirty;UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(refused.host.core_instance,&view)==0);
                            assert(view.texture_count==1&&view.textures[0].width==800&&view.textures[0].height==600);
                            const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                            assert(json.find("perspective_bgi16562_amd_q12")==std::string_view::npos);
                            api.release_render_ir(refused.host.core_instance,&view);
                        }
                        quit=bool(result.flags&URGAL_STEP_FLAG_QUIT_REQUESTED);
                    }
                    assert(quit&&dirty==1);
                }
            }
            std::puts("ETHORNELL_NATIVE_MODE6_DUAL=PASS TWELVE_ACTUAL_PHASES RAW_RGB1_LIVE_ROLES_Q8_ALIAS_MUTATION_REBIND_STALE_MISMATCH_NOOP_UNQUALIFIED_REFUSED");
        }
        for(bool argb:{false,true}){
            const auto game=root/(argb?"mode6-dual-mip-argb":"mode6-dual-mip");mode6_dual_mip_fixture(game,argb);
            Session strict(api,game,root/(argb?"mode6-dual-mip-argb-save":"mode6-dual-mip-save"),URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            // Independent exact source pixels and native rounded vertical
            // then horizontal averages, including every odd edge byte.
            Bytes a,b,a1,b1,b2;
            for(size_t i=0;i<33*33;++i){
                a.insert(a.end(),{uint8_t(17*i+5),uint8_t(201-5*i),uint8_t(11*i+3),argb?std::array<uint8_t,5>{0,1,127,254,255}[i%5]:uint8_t(255)});
                b.insert(b.end(),{uint8_t(193-7*i),uint8_t(17+11*i),uint8_t(220-5*i),argb?std::array<uint8_t,7>{0,255,1,254,127,0,27}[i%7]:uint8_t(255)});
                a1.insert(a1.end(),{60,17,210,argb?uint8_t(127):uint8_t(255)});b1.insert(b1.end(),{200,20,40,argb?uint8_t(128):uint8_t(255)});b2.insert(b2.end(),{5,100,235,argb?uint8_t(254):uint8_t(255)});
            }
            constexpr std::array<int,5> dimensions{33,17,9,5,3};
            const auto half=[](const Bytes& source,int w){
                const int n=(w+1)/2;Bytes out;out.reserve(static_cast<size_t>(n*n*4));
                const auto read=[&](int x,int y,int lane){return int(source[(y*w+x)*4+lane]);};
                for(int y=0;y<n;++y)for(int x=0;x<n;++x)for(int lane=0;lane<4;++lane){
                    const int l=2*x,r=std::min(w-1,l+1),t=2*y,d=std::min(w-1,t+1);
                    const int left=(read(l,t,lane)+read(l,d,lane)+1)/2,right=(read(r,t,lane)+read(r,d,lane)+1)/2;
                    out.push_back(static_cast<uint8_t>((left+right+1)/2));
                }
                return out;
            };
            const auto pyramid=[&](const Bytes& source){
                std::array<Bytes,4> out;const Bytes* input=&source;
                for(size_t n=0;n<4;++n){out[n]=half(*input,dimensions[n]);input=&out[n];}return out;
            };
            const auto pa=pyramid(a),pb=pyramid(b),fa=pyramid(a1),fb=pyramid(b1);
            auto partial=fb;const Bytes* input=&b2;
            int left=1,top=1,right=7,bottom=9;
            for(size_t level=0;level<4;++level){
                if(right==left){if(left<1)++right;else --left;}
                if(bottom==top){if(top<1)++bottom;else --top;}
                left/=2;right/=2;top/=2;bottom/=2;
                const auto fresh=half(*input,dimensions[level]);const int n=dimensions[level+1];
                for(int y=top;y<=std::min(bottom,n-1);++y)for(int x=left;x<=std::min(right,n-1);++x){
                    const size_t i=static_cast<size_t>((y*n+x)*4);
                    std::copy_n(fresh.begin()+i,4,partial[level].begin()+i);
                }
                input=&partial[level];
            }
            const std::array<const Bytes*,14> expected_a{&a,&a,&pa[0],&pa[0],&pa[0],&fa[0],&fa[1],&fa[1],&fa[1],&fa[1],&fa[2],&fa[3],&a1,&fa[0]};
            const std::array<const Bytes*,14> expected_b{&b,&b1,&pb[0],&pb[0],&pb[0],&fb[0],&fb[1],&fb[1],&fb[1],&partial[1],&partial[2],&partial[3],&b2,&fa[0]};
            constexpr std::array<size_t,14> levels{0,0,1,1,1,1,2,2,2,2,3,4,0,1};
            size_t phases=0;Bytes previous_rows;
            for(int tick=1;tick<=30;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<30);
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==30));
                if(!dirty)continue;
                const size_t phase=phases++;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                const bool projected=phase<14,deformed=phase>=7&&phase<=11;
                assert(view.texture_count==(projected?(deformed?6u:5u):1u));
                assert((json.find("perspective_bgi16562_amd_q12")!=std::string_view::npos)==projected);
                const auto find=[&](uint32_t id)->const UrgalTextureViewV1&{
                    for(size_t n=0;n<view.texture_count;++n)if(view.textures[n].texture_id==id)return view.textures[n];
                    assert(false);return view.textures[0];
                };
                const auto& bg=find(1);assert(bg.width==800&&bg.height==600);
                if(projected){
                    assert((json.find("argb_q7_bgi16562_amd_q12")!=std::string_view::npos)==argb);
                    const auto level=levels.at(phase);const auto n=static_cast<uint32_t>(dimensions[level]);
                    const auto& first=find(level==0?2:6);const auto& second=find(level==0?3:7);
                    assert(first.width==n&&first.height==n&&second.width==n&&second.height==n);
                    assert(Bytes(first.pixels,first.pixels+first.byte_len)==*expected_a[phase]);
                    assert(Bytes(second.pixels,second.pixels+second.byte_len)==*expected_b[phase]);
                    assert(json.find(phase<3?"\"source_mix\":{\"mix\":27,":"\"source_mix\":{\"mix\":128,")!=std::string_view::npos);
                    const auto& rows=find(5);assert(rows.width==8&&rows.height==n+1);
                    Bytes row_bytes(rows.pixels,rows.pixels+rows.byte_len);
                    if(phase==1||phase==3||phase==4||phase==5||phase==8||phase==9)assert(previous_rows==row_bytes);
                    previous_rows=std::move(row_bytes);
                    if(deformed){
                        size_t found=0;for(size_t i=0;i<view.texture_count;++i){const auto& table=view.textures[i];if(table.width==1&&table.height==n)++found;}
                        assert(found==1);
                    }
                }
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phases==15);
            if(argb){std::puts("ETHORNELL_NATIVE_MODE6_ARGB_DUAL_MIP=PASS FIFTEEN_ACTUAL_PHASES NAMED_RAW_RECIPROCAL_FOUR_ODD_RETAINED_LEVELS_EXPLICIT_PARTIAL_ALIAS_AND_RELEASE");continue;}
            std::puts("ETHORNELL_NATIVE_MODE6_DUAL_MIP=PASS FIFTEEN_ACTUAL_PHASES FOUR_RETAINED_LEVELS_ODD_PAVGB_EXPLICIT_PARTIAL_LIVE_RAW_ALIAS_RELEASE");
        }
        {
            const auto game=root/"current-plain-aux";current_plain_aux_fixture(game);
            Session strict(api,game,root/"current-plain-aux-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            size_t phase=0;
            for(int tick=1;tick<=116;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);const bool dirty=tick==1||(tick<116&&tick%2==0);
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty&&bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==116));
                if(!dirty)continue;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                const bool no_draw=tick==106||tick==110,unmasked=tick==114;
                const bool masked=!no_draw&&!unmasked,filtered=phase<50&&(phase%25)%3==0;
                assert(json.find(R"("logical_width":800)")!=std::string_view::npos&&json.find(R"("logical_height":600)")!=std::string_view::npos);
                assert((json.find(R"("kind":"plain_aux")")!=std::string_view::npos)==masked);
                assert((json.find("bgi_16562_argb_to_rgbx")!=std::string_view::npos)==!no_draw);
                assert(view.texture_count==1u+static_cast<unsigned>(!no_draw)+static_cast<unsigned>(masked)+static_cast<unsigned>(filtered));
                if(masked){
                    const int sf=phase<25?1:2,mf=phase<50&&(phase%25)%2==1?2:3;
                    const auto raw=phase<50?CURRENT_AUX_SELECTORS.at(phase%25):1;
                    assert(json.find("\"native_blend\":"+std::to_string(raw)+",")!=std::string_view::npos);
                    assert(json.find("\"source_format\":"+std::to_string(sf))!=std::string_view::npos);
                    assert(json.find("\"format\":"+std::to_string(mf)+",")!=std::string_view::npos);
                    size_t source=0,aux=0,table=0;
                    for(uint32_t i=0;i<view.texture_count;++i){const auto& tx=view.textures[i];
                        if(tx.width==5&&tx.height==3){++source;assert(tx.byte_len==60);}
                        else if(tx.width==4&&tx.height==2){++aux;assert(tx.byte_len==32);}
                        else if(tx.width==2&&tx.height==3){++table;assert(tx.byte_len==24);}
                        else assert(tx.width==800&&tx.height==600);
                    }
                    assert(source==1&&aux==1&&table==static_cast<size_t>(filtered));
                }
                ++phase;api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phase==58);
            std::puts("ETHORNELL_NATIVE_CURRENT_PLAIN_AUX=PASS BOTH_SOURCE_MASK_FORMATS_ALL25_RAW_PARTIAL_CLIP_FILTERS_LIVE_GENERATION 58_ACTUAL_PHASES");
        }
        for(bool transformed:{false,true}){
            const auto game=root/(transformed?"transformed-current-selectors":"plain-current-selectors");plain_filter_fixture(game,0,true,transformed);
            Session strict(api,game,root/(transformed?"transformed-current-selectors-save":"plain-current-selectors-save"),URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            constexpr std::array<int,25> selectors{2,0,1,0x20,3,4,5,6,7,8,9,0x21,0x22,0x23,0x24,0x25,0x26,0x27,0x40,0x41,0x80,0xc0,0xc1,0xf0,0xff};
            size_t phases=0;
            for(int tick=1;tick<=56;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<=50);
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==56));
                if(!dirty)continue;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                if(phases<selectors.size()){
                    const int raw=selectors.at(phases);
                    assert(json.find("\"native_blend\":"+std::to_string(raw)+",")!=std::string_view::npos);
                    assert(json.find(transformed?"affine_fixed16":"affine_color_filter_plain")!=std::string_view::npos);
                    assert(json.find("bgi_16562_argb_to_rgbx")!=std::string_view::npos);
                    assert(view.texture_count==3);
                    size_t source=0,table=0;
                    for(size_t n=0;n<view.texture_count;++n){const auto& t=view.textures[n];
                        if(t.width==3&&t.height==2){
                            ++source;assert(t.byte_len==24);
                            constexpr std::array<uint8_t,6> alpha{0,0,1,127,254,255};
                            for(size_t i=0;i<6;++i){
                                assert(t.pixels[i*4]==uint8_t(17*i+5));
                                assert(t.pixels[i*4+1]==uint8_t(201-5*i));
                                assert(t.pixels[i*4+2]==uint8_t(11*i+3));
                                if(!transformed||(phases/2)%2==1)assert(t.pixels[i*4+3]==alpha.at(i));
                            }
                        }else if(t.width==2&&t.height==3){++table;assert(t.byte_len==24);}
                    }
                    assert(source==1&&table==1);
                }else{assert(view.texture_count==1&&json.find("affine_color_filter_plain")==std::string_view::npos&&json.find("affine_fixed16")==std::string_view::npos);}
                ++phases;api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phases==26);
            std::puts(transformed?"ETHORNELL_NATIVE_TRANSFORMED_CURRENT_RAW_MATRIX=PASS ALL25_TYPED_SELECTORS TRUE_MODE2_MODE5_RGB1_ARGB2_NEAREST_Q4_CLIP_ENDPOINT_QUIET NO_CPU_FRAME":
                "ETHORNELL_NATIVE_PLAIN_CURRENT_RAW_MATRIX=PASS ALL25_TYPED_SELECTORS THREE_IDENTITY_MODES CLIP_ENDPOINT_QUIET NO_CPU_FRAME");
        }
        {
            const auto game=root/"plain-argb-filter";plain_filter_fixture(game);
            Session strict(api,game,root/"plain-argb-filter-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            size_t phases=0;
            for(int tick=1;tick<=26;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<26&&tick!=10);
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==26));
                if(!dirty)continue;
                ++phases;const bool active=tick!=1&&tick!=20&&tick!=24;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                assert((json.find("affine_color_filter_plain")!=std::string_view::npos)==active);
                assert((json.find("color_filters")!=std::string_view::npos)==active);
                assert(view.texture_count==(tick==20?1u:(active?3u:2u)));
                size_t raw=0,table=0;
                for(size_t n=0;n<view.texture_count;++n){const auto& t=view.textures[n];
                    if(t.width==3&&t.height==2){
                        ++raw;assert(t.byte_len==24);
                        constexpr std::array<uint8_t,6> alpha{0,0,1,127,254,255};
                        for(size_t i=0;i<6;++i){
                            assert(t.pixels[i*4]==(tick<22?uint8_t(17*i+5):63));
                            assert(t.pixels[i*4+1]==(tick<22?uint8_t(201-5*i):127));
                            assert(t.pixels[i*4+2]==(tick<22?uint8_t(11*i+3):169));
                            assert(t.pixels[i*4+3]==(tick<22?alpha.at(i):254));
                        }
                    }else if(t.width==2){++table;assert(t.height==(tick==2?1u:tick==4?2u:3u));}
                }
                assert(raw==size_t(tick!=20)&&table==size_t(active));
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phases==12);
            for(int variant:{1,2,3,4}){
                const auto other=root/("plain-filter-refuse-"+std::to_string(variant));plain_filter_fixture(other,variant);
                Session refused(api,other,root/("plain-filter-refuse-save-"+std::to_string(variant)),URGAL_RENDER_MODE_RENDER_IR);assert(refused.create()==0);
                const auto first=refused.step(16000);assert(first.flags&URGAL_STEP_FLAG_IR_DIRTY);
                UrgalStepResultV1 result{sizeof(result),0,0,0,0};
                assert(api.step(refused.host.core_instance,16000,&result)==URGAL_CORE_ERR_UNSUPPORTED);
                assert(!(result.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(std::string_view(api.last_error(refused.host.core_instance)).find("unqualified native fixed16 Sprite color filter source")!=std::string_view::npos);
            }
            std::puts("ETHORNELL_NATIVE_PLAIN_ARGB_FILTER=PASS TWELVE_ACTUAL_PHASES CLIPPED_IDENTITY_INITIALIZER_STALE_REBIND FOUR_REFUSALS");
        }
        {
            for(bool argb:{false,true}){
            const auto game=root/(argb?"fixed16-argb-filter":"fixed16-filter");fixed16_filter_fixture(game,argb?1:0);
            Session strict(api,game,root/(argb?"fixed16-argb-filter-save":"fixed16-filter-save"),URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            constexpr std::array<size_t,12> counts{0,1,2,3,3,5,5,5,5,6,0,0};
            size_t phases=0;
            for(int tick=1;tick<=26;++tick){
                const auto result=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<26&&tick!=20);
                assert(result.frame_index==static_cast<uint64_t>(tick)&&!(result.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(result.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(result.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==26));
                if(!dirty)continue;
                const auto count=counts.at(phases++);UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);
                assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                assert((json.find("affine_fixed16")!=std::string_view::npos)==(tick<24));
                assert((json.find("color_filters")!=std::string_view::npos)==(count!=0));
                assert((json.find("row_deform")!=std::string_view::npos)==(tick>=16&&tick<24));
                assert((json.find("source_mix")!=std::string_view::npos)==(!argb&&tick>=16&&tick<24));
                assert((json.find("\"direct_alpha\":true")!=std::string_view::npos)==(argb&&tick<24&&count==0));
                assert(view.texture_count==(tick==24?1u:(tick<16?2u:(argb?3u:4u))+size_t(count!=0)));
                size_t raw=0,table=0,mip=0;
                for(size_t n=0;n<view.texture_count;++n){const auto& tex=view.textures[n];
                    if(tex.width==9&&tex.height==7){++raw;assert(tex.byte_len==252);
                        constexpr std::array<uint8_t,7> alpha{0,0,1,127,254,255,64};
                        for(size_t i=0;i<63;++i)assert(tex.pixels[i*4]==uint8_t(17*i+5)&&tex.pixels[i*4+1]==uint8_t(201-5*i)&&tex.pixels[i*4+2]==uint8_t(11*i+3)&&tex.pixels[i*4+3]==(argb?alpha.at(i%alpha.size()):255));
                    }else if(tex.width==2){++table;assert(tex.height==count&&tex.byte_len==count*8);}
                    else if(tex.width==5&&tex.height==4){++mip;}
                }
                assert(raw==size_t(tick<16)&&table==size_t(count!=0)&&mip==(argb?1u:2u)*size_t(tick>=16&&tick<24));
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phases==12);
            }
            for(int variant:{2,3}){
                const auto other=root/("fixed16-filter-refuse-"+std::to_string(variant));fixed16_filter_fixture(other,variant);
                Session refused(api,other,root/("fixed16-filter-refuse-save-"+std::to_string(variant)),URGAL_RENDER_MODE_RENDER_IR);assert(refused.create()==0);
                const auto first=refused.step(16000);assert(first.flags&URGAL_STEP_FLAG_IR_DIRTY);
                UrgalStepResultV1 second{sizeof(second),0,0,0,0};
                assert(api.step(refused.host.core_instance,16000,&second)==URGAL_CORE_ERR_UNSUPPORTED);
                assert(!(second.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(std::string_view(api.last_error(refused.host.core_instance)).find("unqualified native fixed16 Sprite color filter source")!=std::string_view::npos);
            }
            std::puts("ETHORNELL_NATIVE_FIXED16_ARGB_FILTER=PASS TWELVE_ACTUAL_PHASES DIRECT_LUT_TOGGLE_NEAREST_Q4_ARGB_MIP_ROW_STALE");
            std::puts("ETHORNELL_NATIVE_FIXED16_FILTER=PASS TWELVE_ACTUAL_PHASES MODE2_NEAREST_Q4_MODE5_DUAL_MIP_ROW_RAW_SOURCE_QUIET_REFUSED_IDENTITY_VERSION");
        }
        {
            const auto game=root/"mode6-filter";mode6_native_fixture(game,2,72,false,true);
            Session strict(api,game,root/"mode6-filter-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            std::array<Bytes,16> slots;Bytes prior_rows;size_t phases=0;
            const auto filter=[&](int slot,int kind,uint32_t strength,uint32_t color){
                auto& bytes=slots[static_cast<size_t>(slot)];bytes.clear();
                if(kind!=0){
                    const auto a=(strength<<16)|(uint32_t(kind)<<8)|uint32_t(slot);
                    for(auto word:{a,color})for(unsigned i=0;i<4;++i)bytes.push_back(static_cast<uint8_t>(word>>(8*i)));
                }
            };
            for(int tick=1;tick<=32;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<32&&tick!=24);
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==32));
                if(!dirty)continue;
                ++phases;
                if(tick==2)filter(0,1,256,0xef3801);
                if(tick==4)filter(1,2,128,0x13f1ce);
                if(tick==6)filter(2,3,127,0x3070d2);
                if(tick==8)filter(3,4,255,0x19c07f);
                if(tick==10)filter(4,5,129,0x80f00419);
                if(tick==12)filter(0,1,0,0x334488);
                if(tick==14)filter(1,2,65535,0xc9138f);
                if(tick==16)filter(5,1,32768,0xa153e7);
                if(tick==18)filter(2,0,0,0);
                if(tick==22)filter(15,3,256,0);
                if(tick==26)filter(4,0,0,0);
                if(tick==28)for(auto& slot:slots)slot.clear();
                Bytes expected;for(const auto& slot:slots)expected.insert(expected.end(),slot.begin(),slot.end());
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                const bool projected=tick<30;
                assert(view.texture_count==(projected?(expected.empty()?4u:5u):1u));
                assert((json.find("perspective_bgi16562_amd_q12")!=std::string_view::npos)==projected);
                assert((json.find("\"color_filters\"")!=std::string_view::npos)==!expected.empty());
                size_t raw_count=0,filter_count=0,row_count=0;
                for(size_t i=0;i<view.texture_count;++i){
                    const auto& tex=view.textures[i];
                    if(tex.width==6&&tex.height==5){
                        ++raw_count;assert(tex.byte_len==120);
                        for(size_t n=0;n<30;++n){
                            assert(tex.pixels[4*n]==uint8_t(17*n+5)&&tex.pixels[4*n+1]==uint8_t(201-5*n)&&tex.pixels[4*n+2]==uint8_t(11*n+3));
                            assert(tex.pixels[4*n+3]==(tick<20?255:uint8_t(31*n+13)));
                        }
                    }else if(tex.width==2){
                        ++filter_count;assert(tex.height==expected.size()/8&&Bytes(tex.pixels,tex.pixels+tex.byte_len)==expected);
                    }else if(tex.width==8&&tex.height==9){
                        ++row_count;const Bytes rows(tex.pixels,tex.pixels+tex.byte_len);
                        if(tick!=1&&tick!=20)assert(prior_rows==rows);
                        prior_rows=rows;
                    }
                }
                assert(raw_count==size_t(projected)&&row_count==size_t(projected)&&filter_count==size_t(!expected.empty()));
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phases==15);
            std::puts("ETHORNELL_NATIVE_MODE6_FILTER=PASS FIFTEEN_ACTUAL_PHASES FIVE_ORDERED_INTEGER_KINDS_RAW_SOURCE_UNCHANGED_ZERO_STRENGTH_WRAP_REBIND_QUIET_RELEASE");
        }
        {
            const auto game=root/"backml-version";backml_version_fixture(game);
            Session strict(api,game,root/"backml-version-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            size_t phases=0;
            for(int tick=1;tick<=70;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<70);
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==70));
                if(!dirty)continue;
                const auto phase=phases++;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                const bool temporary=phase<30&&phase!=1&&phase!=5&&phase!=22&&phase!=27;
                assert((json.find("\"kind\":\"backml_bgi16562_fixed16\"")!=std::string_view::npos)==temporary);
                const bool clear_base=phase==30||phase==32||phase==34;
                assert(view.texture_count==(phase<30?2+size_t(temporary):1+size_t(clear_base)));
                assert(json.find("runtime:backml:")==std::string_view::npos);
                size_t source_texture_count=0,black_count=0,base_count=0,lower_count=0;
                for(size_t n=0;n<view.texture_count;++n){
                    const auto& tex=view.textures[n];
                    if(tex.width==3&&tex.height==2){
                        ++source_texture_count;assert(tex.byte_len==24);
                        constexpr std::array<std::array<uint8_t,3>,6> rgb{{{200,100,40},{20,240,190},{255,0,127},{1,250,5},{0,0,0},{80,160,240}}};
                        constexpr std::array<uint8_t,6> alpha{254,255,128,27,0,1};
                        for(size_t i=0;i<6;++i){
                            for(size_t c=0;c<3;++c)assert(tex.pixels[i*4+c]==rgb[i][c]);
                            if(BACKML_VERSION_PHASES.at(phase).format==2)assert(tex.pixels[i*4+3]==alpha[i]);
                        }
                    }else if(tex.width==1&&tex.height==1){
                        ++black_count;assert(tex.byte_len==4&&tex.pixels[0]==0&&tex.pixels[1]==0&&tex.pixels[2]==0&&tex.pixels[3]==255);
                    }else{
                        assert(tex.width==800&&tex.height==600&&tex.byte_len==800*600*4);
                        if(tex.pixels[0]==100){++base_count;assert(tex.pixels[1]==80&&tex.pixels[2]==60);}
                        else{++lower_count;assert(tex.pixels[0]==80&&tex.pixels[1]==180&&tex.pixels[2]==50);}
                    }
                }
                assert(lower_count==1&&base_count==size_t(phase<30)&&source_texture_count==size_t(temporary)&&black_count==size_t(clear_base));
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phases==35);
            // Identical real BP with missing metadata, an adjacent engine
            // version, or a different compatibility line must NOT admit
            // the newly recovered layer domain.
            for(int variant=0;variant<3;++variant){
                const auto other=root/("backml-version-refuse-"+std::to_string(variant));
                backml_version_fixture(other,variant==1?3:2,variant==2?71:72);
                if(variant==0)assert(fs::remove(other/"fixture.exe"));
                Session refused(api,other,root/("backml-version-refuse-save-"+std::to_string(variant)),URGAL_RENDER_MODE_RENDER_IR);
                assert(refused.create()==0);
                UrgalStepResultV1 result{sizeof(result),0,0,0,0};int status=0;
                for(int tick=0;tick<8&&status==0;++tick){status=api.step(refused.host.core_instance,16000,&result);refused.pcm(1000);}
                assert(status==URGAL_CORE_ERR_UNSUPPORTED);
                assert(std::string_view(api.last_error(refused.host.core_instance)).find("unqualified native BackML")!=std::string_view::npos);
            }
            std::puts("ETHORNELL_NATIVE_BACKML_VERSION=PASS THIRTY_FIVE_ACTUAL_PHASES VERSION_RESOURCE_API_FALLBACK_TWO_FORMATS_BASE_CLEAR_NOOP_STALE_UNKNOWN_REFUSED");
        }
        {
            const auto game=root/"backml-argb";backml_argb_fixture(game);
            Session strict(api,game,root/"backml-argb-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            size_t phases=0;
            for(int tick=1;tick<=27;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick%2==1&&tick<27;
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==27));
                if(!dirty)continue;
                const auto phase=phases++;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                const bool absent=phase==5||phase==12,full=phase<5||phase==10,scaled=!absent&&!full;
                assert((json.find("\"kind\":\"backml_argb_full_fixed16\"")!=std::string_view::npos)==full);
                assert((json.find("\"kind\":\"backml_argb_scaled_fixed16\"")!=std::string_view::npos)==scaled);
                assert(view.texture_count==(absent?1u:2u));
                assert(json.find("runtime:backml:")==std::string_view::npos);
                size_t base_count=0,argb_count=0;
                for(size_t n=0;n<view.texture_count;++n){
                    const auto& tex=view.textures[n];assert(tex.width==800||tex.width==3);
                    if(tex.pixels[0]==100){assert(tex.width==800&&tex.height==600);++base_count;continue;}
                    ++argb_count;
                    constexpr std::array<uint8_t,6> small_alpha{254,255,128,27,0,1};
                    constexpr std::array<uint8_t,4> full_alpha{255,254,127,255};
                    for(size_t j=0;j<tex.byte_len;j+=4){
                        assert(tex.pixels[j]==200&&tex.pixels[j+1]==100&&tex.pixels[j+2]==40);
                        const auto x=(j/4)%800;
                        const auto a=tex.width==3?small_alpha.at(j/4):(x<4?full_alpha.at(x):128);
                        assert(tex.pixels[j+3]==a);
                    }
                }
                assert(base_count==1&&argb_count==(absent?0u:1u));
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phases==13);
            std::puts("ETHORNELL_NATIVE_BACKML_ARGB=PASS THIRTEEN_ACTUAL_PHASES FULL_CROP_PAIR_ONLY_P0_SCALED_LUT_RAW_ALPHA_STALE");
        }
        {
            const auto game=root/"backml";backml_fixture(game);
            Session strict(api,game,root/"backml-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            size_t phases=0;
            for(int tick=1;tick<=31;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick%2==1&&tick<31;
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==31));
                if(!dirty)continue;
                const auto phase=phases++;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                const auto occurrences=[&](std::string_view needle){size_t n=0,pos=0;while((pos=json.find(needle,pos))!=std::string_view::npos){++n;pos+=needle.size();}return n;};
                const auto no_front=phase==3||phase==9,aliased=phase==12,missing_base=phase>=13,missing_both=phase==13;
                assert(occurrences("\"kind\":\"backml_fixed16\"")==((missing_base?0u:1u)+(phase==4||phase==5||phase==6||phase==7||phase==8||phase==11||phase==14)));
                assert(occurrences("\"kind\":\"backml_direct_fixed16\"")==(!no_front&&(phase<3||phase==10||aliased)?1u:0u));
                assert(occurrences("\"blend\":\"replace\"")==static_cast<size_t>(missing_base));
                assert(view.texture_count==(no_front||aliased||missing_both?1u:2u));
                assert(json.find("runtime:backml:")==std::string_view::npos);
                for(size_t n=0;n<view.texture_count;++n){
                    const auto& tex=view.textures[n];
                    assert((tex.width==800&&tex.height==600)||(tex.width==3&&tex.height==2)||(tex.width==1&&tex.height==1));
                    for(size_t j=0;j<tex.byte_len;j+=4){
                        if(tex.width==800)assert(tex.pixels[j]==100&&tex.pixels[j+1]==80&&tex.pixels[j+2]==60);
                        else if(tex.width==3)assert(tex.pixels[j]==200&&tex.pixels[j+1]==100&&tex.pixels[j+2]==10);
                    }
                }
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phases==15);
            std::puts("ETHORNELL_NATIVE_BACKML=PASS FIFTEEN_ACTUAL_PHASES RAW_ROLES_DIRECT_Q7_VIRTUAL_TEMP_Q4_STALE_ALIAS");
        }
        {
            const auto game=root/"backaffine";backaffine_fixture(game);
            Session strict(api,game,root/"backaffine-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            constexpr std::array<std::array<int32_t,6>,10> original{{
                {-65518,65549,737,0,0,764},{-51694,51726,702,0,0,787},{13,15,573,0,0,873},
                {65545,-65518,409,0,0,982},{131087,-131062,655,0,0,546},{-32768,-16384,819,0,0,819},
                {177894,-44569,515,297,-297,515},{55962,50164,597,0,0,597},{-2190,193581,518,-299,299,518},
                {-12288,638976,0,-1024,1024,0}
            }};
            size_t phases=0;
            for(int tick=1;tick<=32;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<32);
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==32));
                if(!dirty)continue;
                const auto i=phases++;
                const bool transformed=i<10||i==11||i==13;
                const bool black=i==12||i==14;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                assert(view.texture_count==size_t(transformed||black?2:1));
                assert((json.find("\"kind\":\"background_fixed16\"")!=std::string_view::npos)==transformed);
                if(transformed){
                    const auto q=original.at(i<10?i:5);
                    const auto pair=[&](size_t n){return "["+std::to_string(q[n])+","+std::to_string(q[n+1])+"]";};
                    assert(json.find("\"start\":"+pair(0))!=std::string_view::npos);
                    assert(json.find("\"step_x\":"+pair(2))!=std::string_view::npos);
                    assert(json.find("\"step_y\":"+pair(4))!=std::string_view::npos);
                    assert(json.find(i<5?"\"filter\":\"bilinear_q4\"":"\"filter\":\"nearest\"")!=std::string_view::npos);
                }
                size_t source_texture_count=0,sentinel=0,lower=0;
                for(size_t j=0;j<view.texture_count;++j){
                    const auto& tex=view.textures[j];
                    if(tex.width==9&&tex.height==7){
                        ++source_texture_count;assert(tex.byte_len==9*7*4);
                        for(size_t k=0;k<63;++k){
                            const std::array<uint8_t,3> rgb=i==13?std::array<uint8_t,3>{188,63,128}:
                                std::array<uint8_t,3>{static_cast<uint8_t>(17*k+1),static_cast<uint8_t>(200-7*k),static_cast<uint8_t>(3+11*k)};
                            assert(tex.pixels[k*4]==rgb[0]&&tex.pixels[k*4+1]==rgb[1]&&tex.pixels[k*4+2]==rgb[2]);
                        }
                    }else if(tex.width==1&&tex.height==1){++sentinel;assert(tex.byte_len==4&&tex.pixels[0]==0&&tex.pixels[1]==0&&tex.pixels[2]==0&&tex.pixels[3]==255);}
                    else{++lower;assert(tex.width==800&&tex.height==600&&tex.byte_len==800*600*4&&tex.pixels[0]==80&&tex.pixels[1]==180&&tex.pixels[2]==50);}
                }
                assert(source_texture_count==size_t(transformed)&&sentinel==size_t(black)&&lower==1);
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phases==16);
            std::puts("ETHORNELL_NATIVE_BACKAFFINE=PASS SIXTEEN_ACTUAL_PHASES ORIGINAL_FIXED16_RECEIPTS_SOURCE_EXTENT_FORMAT_NOOP_STALE");
        }
        {
            const auto game=root/"backdst";backdst_fixture(game);
            Session strict(api,game,root/"backdst-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            constexpr std::array<int,17> dirty_ticks{1,3,5,7,9,11,13,15,17,21,23,25,27,29,31,33,35};
            constexpr std::array<size_t,17> textures{1,2,2,2,2,2,2,3,2,2,3,3,2,1,2,3,1};
            constexpr std::array<int,17> levels{0,1,27,256,256,128,256,27,256,256,128,128,256,0,256,255,0};
            constexpr std::array<bool,17> linear{false,false,false,false,true,true,true,true,true,true,true,false,false,false,false,true,false};
            constexpr std::array<std::array<int32_t,4>,4> maps{{{-2,1,801,599},{3,-2,799,603},{2,-3,805,597},{-5,4,797,605}}};
            size_t phase=0;
            for(int tick=1;tick<=37;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=std::find(dirty_ticks.begin(),dirty_ticks.end(),tick)!=dirty_ticks.end();
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==37));
                if(!dirty)continue;
                const auto i=phase++;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                assert(view.texture_count==textures.at(i));
                if(levels.at(i)==0)assert(json.find("\"kind\":\"displacement\"")==std::string_view::npos);
                else{
                    assert(json.find("\"kind\":\"displacement\"")!=std::string_view::npos);
                    assert(json.find("\"level\":"+std::to_string(levels.at(i)))!=std::string_view::npos);
                    assert(json.find(linear.at(i)?"\"bilinear\":true":"\"bilinear\":false")!=std::string_view::npos);
                }
                size_t map_count=0,primary_count=0;
                const auto word=[](const uint8_t* p){return static_cast<int16_t>(static_cast<uint16_t>(p[0])|(static_cast<uint16_t>(p[1])<<8));};
                for(size_t j=0;j<view.texture_count;++j){
                    const auto& tex=view.textures[j];
                    if(tex.width==1&&tex.height==1){assert(tex.byte_len==4&&tex.pixels[0]==0&&tex.pixels[1]==0&&tex.pixels[2]==0&&tex.pixels[3]==255);continue;}
                    assert(tex.width==800&&tex.height==600&&tex.byte_len==800*600*4);
                    const std::array<uint8_t,3> initial{tex.pixels[0],tex.pixels[1],tex.pixels[2]};
                    if(initial==BACKMSC_COLORS.front()){
                        ++primary_count;
                        for(size_t y=0;y<600;++y)for(size_t x=0;x<800;++x){
                            const auto rgb=BACKMSC_COLORS.at((y/200)*4+x/200);const auto at=(y*800+x)*4;
                            assert(tex.pixels[at]==rgb[0]&&tex.pixels[at+1]==rgb[1]&&tex.pixels[at+2]==rgb[2]);
                        }
                    }else{
                        ++map_count;
                        const auto ix=std::find_if(maps.begin(),maps.end(),[&](auto q){return word(tex.pixels)==q[0]*16&&word(tex.pixels+2)==q[1]*16;});
                        assert(ix!=maps.end());const auto q=*ix;
                        for(int32_t y=0;y<600;++y)for(int32_t x=0;x<800;++x){
                            const auto at=static_cast<size_t>(y*800+x)*4;
                            assert(word(tex.pixels+at)==16*(q[0]-x)+16*x*q[2]/800);
                            assert(word(tex.pixels+at+2)==16*(q[1]-y)+16*y*q[3]/600);
                        }
                    }
                }
                assert(map_count==textures.at(i)-1&&primary_count==size_t(i!=13&&i!=16));
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phase==17);
            std::puts("ETHORNELL_NATIVE_BACKDST=PASS SEVENTEEN_ACTUAL_PHASES EXACT_RAW_MAP_WORDS_SINGLE_DUAL_ENDPOINTS_GENERATION");
        }
        {
            const auto game=root/"backmsc";backmsc_fixture(game);
            Session strict(api,game,root/"backmsc-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            constexpr std::array<int,20> dirty_ticks{1,2,4,6,8,10,12,14,16,18,20,22,24,26,28,30,34,36,38,40};
            constexpr std::array<size_t,20> mosaics{0,1,1,1,1,1,2,2,2,1,1,0,2,1,2,1,0,0,0,0};
            constexpr std::array<size_t,20> textures{2,2,2,2,2,2,3,3,2,3,3,2,3,2,3,2,2,1,2,2};
            size_t phase=0;
            for(int tick=1;tick<=42;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=std::find(dirty_ticks.begin(),dirty_ticks.end(),tick)!=dirty_ticks.end();
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==42));
                if(!dirty)continue;
                const auto i=phase++;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                const auto occurrences=[&](std::string_view needle){
                    size_t n=0,pos=0;while((pos=json.find(needle,pos))!=std::string_view::npos){++n;pos+=needle.size();}return n;
                };
                assert(occurrences("\"kind\":\"mosaic\"")==mosaics.at(i));
                assert(view.texture_count==textures.at(i));
                // Only raw native source allocations or exact literal
                // sentinel, no materialized full mosaic intermediate.
                for(size_t j=0;j<view.texture_count;++j){
                    const auto& tex=view.textures[j];
                    if(tex.width==1&&tex.height==1){
                        assert(tex.byte_len==4&&tex.pixels[3]==255&&(tex.pixels[0]==0||tex.pixels[0]==255)
                            &&tex.pixels[1]==tex.pixels[0]&&tex.pixels[2]==tex.pixels[0]);
                        continue;
                    }
                    assert(tex.width==800&&tex.height==600&&tex.byte_len==800*600*4);
                    const std::array<uint8_t,3> initial{tex.pixels[0],tex.pixels[1],tex.pixels[2]};
                    const bool first=initial==BACKMSC_COLORS.front(),second=initial==BACKMSC_COLORS.back();
                    assert((first||second||initial==std::array<uint8_t,3>{80,180,50}
                        ||initial==std::array<uint8_t,3>{220,170,10}||initial==std::array<uint8_t,3>{20,160,80}));
                    for(size_t y=0;y<600;++y)for(size_t x=0;x<800;++x){
                        const auto tile=(y/200)*4+x/200;const size_t at=(y*800+x)*4;
                        const auto rgb=first?BACKMSC_COLORS.at(tile):second?BACKMSC_COLORS.at(11-tile):initial;
                        assert(tex.pixels[at]==rgb[0]&&tex.pixels[at+1]==rgb[1]&&tex.pixels[at+2]==rgb[2]);
                    }
                }
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phase==20);
            std::puts("ETHORNELL_NATIVE_BACKMSC=PASS TWENTY_ACTUAL_PHASES RAW_ROLE_GENERATION_MOSAIC_STYLES_LINKED_SENTINEL_STALE_QUIET");
        }
        {
            const auto game=root/"backgrd";backgrd_fixture(game);
            Session strict(api,game,root/"backgrd-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            size_t phases=0;
            for(int tick=1;tick<=29;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick%2==1&&tick<29;
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==29));
                if(!dirty)continue;
                const auto phase=phases++;
                const int32_t level=phase==12?171:phase==13?10:BACKGRD_LEVELS.at(phase%6);
                const bool edge=phase>=6;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                assert(json.find("\"native_blend\":128")!=std::string_view::npos);
                if(level==0){
                    assert(json.find("\"blend\":\"replace\"")!=std::string_view::npos&&json.find("\"native_rgbx_horizontal_filter\":null")!=std::string_view::npos);
                }else{
                    const auto value="\"level\":"+std::to_string(level);
                    assert(json.find("\"kind\":\"horizontal_q16\"")!=std::string_view::npos&&json.find(value)!=std::string_view::npos);
                    assert(json.find(edge?"\"clamp_edges\":true":"\"clamp_edges\":false")!=std::string_view::npos);
                    assert(json.find("\"native_bitmap_parameter\":0")!=std::string_view::npos);
                }
                assert(view.texture_count==1);const auto& tex=view.textures[0];
                assert(tex.width==800&&tex.height==600&&tex.byte_len==800*600*4);
                for(size_t y=0;y<600;++y)for(size_t x=0;x<800;++x){
                    const auto& rgb=BACKGRD_COLORS.at(x/100);const size_t at=(y*800+x)*4;
                    assert(tex.pixels[at]==rgb[0]&&tex.pixels[at+1]==rgb[1]&&tex.pixels[at+2]==rgb[2]);
                }
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phases==14);
            std::puts("ETHORNELL_NATIVE_BACKGRD=PASS FOURTEEN_ACTUAL_PHASES RAW_RGBX_UNSIGNED_Q16_EFFECTIVE_PARAMETER");
        }
        {
            const auto game=root/"backd";backd_fixture(game);
            Session strict(api,game,root/"backd-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            constexpr std::array<int,8> dirty_ticks{1,2,6,8,10,12,14,16};size_t phase=0;
            constexpr std::array<std::array<uint8_t,3>,8> actual{{
                {160,20,30},{30,160,20},{0,0,0},{20,30,160},{0,0,0},{0,0,0},{80,180,50},{220,170,10}
            }};
            for(int tick=1;tick<=18;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=std::find(dirty_ticks.begin(),dirty_ticks.end(),tick)!=dirty_ticks.end();
                assert(step.frame_index==static_cast<uint64_t>(tick)&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==18));
                if(!dirty)continue;
                const auto i=phase++;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                const bool fill=i==2||i==4||i==5,disabled=i==6;
                size_t draws=0,pos=0;while((pos=json.find(R"("native_blend":)",pos))!=std::string_view::npos){++draws;++pos;}
                assert(draws==static_cast<size_t>(disabled?1:2));size_t lower=0,selected=0,black=0;
                for(uint32_t n=0;n<view.texture_count;++n){
                    const auto& tex=view.textures[n];
                    if(tex.width==1&&tex.height==1){
                        assert(fill&&tex.byte_len==4&&tex.pixels[0]==0&&tex.pixels[1]==0&&tex.pixels[2]==0&&tex.pixels[3]==255);++black;continue;
                    }
                    assert(tex.width==800&&tex.height==600&&tex.byte_len==800*600*4);
                    const std::array<uint8_t,3> color{tex.pixels[0],tex.pixels[1],tex.pixels[2]};
                    for(size_t at=0;at<tex.byte_len;at+=4){assert(tex.pixels[at]==color[0]&&tex.pixels[at+1]==color[1]&&tex.pixels[at+2]==color[2]);}
                    if(color==std::array<uint8_t,3>{80,180,50})++lower;
                    else{assert(!fill&&!disabled&&color==actual.at(i));++selected;}
                }
                assert(lower==1&&selected==static_cast<size_t>(!fill&&!disabled)&&black==static_cast<size_t>(fill));
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phase==8);
            std::puts("ETHORNELL_NATIVE_BACKD=PASS EIGHT_ACTUAL_PHASES POINTER_TABLE_SELECTED_GENERATION_UNSELECTED_STALE_QUIET");
        }
        {
            const auto game=root/"backrpl";backrpl_fixture(game);
            Session strict(api,game,root/"backrpl-save",URGAL_RENDER_MODE_RENDER_IR);
            assert(strict.create()==0);size_t phase=0;
            for(size_t tick=1;tick<=17;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick%2==1&&tick<17;
                assert(step.frame_index==tick&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==17));
                if(!dirty)continue;
                const auto& q=BACKRPL_PHASES.at(phase++);
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                assert(json.find("\"kind\":\"background_vector\"")!=std::string_view::npos);
                assert(json.find(q[1]?"\"clip_xy\":true":"\"clip_xy\":false")!=std::string_view::npos);
                assert(json.find(q[2]?"\"filter\":\"bilinear_q4\"":"\"filter\":\"nearest\"")!=std::string_view::npos);
                const auto origin="\"source_translation\":["+std::to_string(q[3])+","+std::to_string(q[4])+"]";
                assert(json.find(origin)!=std::string_view::npos);
                assert(json.find("\"map_extent\":[802,602]")!=std::string_view::npos&&json.find("\"wave_count\":3208")!=std::string_view::npos);
                assert(json.find("\"native_blend\":128")!=std::string_view::npos&&json.find("\"native_bitmap_parameter\":0")!=std::string_view::npos);
                size_t raw=0,maps=0,waves=0;
                for(uint32_t n=0;n<view.texture_count;++n){
                    const auto& tex=view.textures[n];
                    if(tex.width==6&&tex.height==4){
                        assert(tex.byte_len==96);
                        for(size_t i=0;i<24;++i){
                            assert(tex.pixels[i*4]==static_cast<uint8_t>(17*i+1)&&tex.pixels[i*4+1]==static_cast<uint8_t>(200-7*i)&&tex.pixels[i*4+2]==static_cast<uint8_t>(3+11*i));
                        }
                        ++raw;
                    }else if(tex.width==8192&&tex.height==118){
                        for(size_t i:{size_t(0),size_t(802),size_t(5*802+7),size_t(802*602-1)}){
                            const int x=(q[0]==0||q[0]==2)?32767:0,y=(q[0]==1||q[0]==3)?32767:0;
                            const auto value=((q[0]==0||q[0]==3)?i/802:i%802)*4;
                            assert(tex.pixels[i*8]==static_cast<uint8_t>(x)&&tex.pixels[i*8+1]==static_cast<uint8_t>(x>>8));
                            assert(tex.pixels[i*8+2]==static_cast<uint8_t>(y)&&tex.pixels[i*8+3]==static_cast<uint8_t>(y>>8));
                            assert(tex.pixels[i*8+4]==static_cast<uint8_t>(value)&&tex.pixels[i*8+5]==static_cast<uint8_t>(value>>8));
                        }
                        ++maps;
                    }else if(tex.width==256&&tex.height==13){
                        for(size_t i=0;i<3208;i+=4){
                            const int sine[4]{0,6,0,-6};
                            const int value=(sine[(i/4+4-static_cast<size_t>(q[6]))%4]*q[5])>>8;
                            assert(tex.pixels[i*4]==static_cast<uint8_t>(value)&&tex.pixels[i*4+1]==static_cast<uint8_t>(value>>8));
                        }
                        ++waves;
                    }
                }
                assert(raw==1&&maps==1&&waves==1);
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phase==8);
            std::puts("ETHORNELL_NATIVE_BACKRPL=PASS EIGHT_ACTUAL_PHASES DIRECT_RGBX_NEAREST_Q4_SOURCE_TRANSLATION_RETAINED_OWNER");
        }
        {
            const auto game=root/"particle-current";particle_current_fixture(game);
            Session strict(api,game,root/"particle-current-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            constexpr std::array<int,13> modes{128,128,0,1,32,128,128,6,8,255,193,1,1};
            constexpr std::array<int,13> params{0,0,27,0,128,0,0,27,128,3,128,0,0};
            uint32_t retained_id=0;uint64_t retained_token=0;size_t phases=0;
            for(size_t tick=1;tick<=27;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick<27&&tick%2==1;
                assert(step.frame_index==tick&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty&&bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==27));
                if(!dirty)continue;
                UrgalRenderIrWithProvenanceV1 receipt{};auto& view=receipt.base;view.struct_size=sizeof(receipt);
                assert(api.acquire_render_ir(strict.host.core_instance,&view)==0&&view.texture_count==2&&receipt.provenance_version==1&&receipt.provenance_count==2);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                assert(json.find("bgi_16562_argb_to_rgbx")!=std::string_view::npos);
                assert(json.find("\"native_blend\":"+std::to_string(modes.at(phases)))!=std::string_view::npos);
                assert(json.find("\"native_bitmap_parameter\":"+std::to_string(params.at(phases)))!=std::string_view::npos);++phases;
                bool plane=false;
                for(uint32_t i=0;i<view.texture_count;++i){
                    const auto& tex=view.textures[i];if(tex.width==800&&tex.height==600)continue;
                    assert(!plane&&tex.width==64&&tex.height==48&&tex.byte_len==64*48*4);plane=true;
                    const auto& provenance=receipt.provenance[i];assert(provenance.texture_id==tex.texture_id&&provenance.immutable_token!=0);
                    if(retained_id)assert(tex.texture_id==retained_id);
                    retained_id=tex.texture_id;
                    if(tick==1||tick==3||tick==13||tick==25){assert(retained_token!=provenance.immutable_token);retained_token=provenance.immutable_token;}
                    else assert(retained_token==provenance.immutable_token);
                    const size_t origin_x=tick<13?31:47;
                    for(size_t y=0;y<48;++y)for(size_t x=0;x<64;++x){
                        const bool visible=tick!=1&&tick!=25&&x>=origin_x&&x<origin_x+7&&y>=22&&y<27;
                        const std::array<uint8_t,4> expected=!visible?std::array<uint8_t,4>{0,0,0,0}:
                            (x==origin_x+6?std::array<uint8_t,4>{176,96,32,254}:std::array<uint8_t,4>{175,95,31,254});
                        assert(std::equal(expected.begin(),expected.end(),tex.pixels+(y*64+x)*4));
                    }
                }
                assert(plane);api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phases==13);
            std::puts("ETHORNELL_NATIVE_PARTICLE_CURRENT=PASS THIRTEEN_ACTUAL_STAGES EXACT_SOURCE_PAIR_TAIL_DISPLAY_RETENTION_COMMIT_RETIRE");
        }
        {
            const auto game=root/"rain-owned";rain_owned_fixture(game);
            Session strict(api,game,root/"rain-owned-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            constexpr std::array<uint64_t,8> plane_hash{0x6e431751526de325ULL,0x8034abb30ffe2146ULL,0x65304116f5e5f4a7ULL,0xfb1c09fe92504da8ULL,0xc3f9c56086fba5caULL,0,0xa0c986aff587eaa5ULL,0};
            constexpr std::array<int,8> mask_gate{-1,-1,0,255,255,-1,1,-1};
            for(size_t tick=1;tick<=9;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                assert(step.frame_index==tick&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==(tick<9));assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==9));
                if(tick==9)continue;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                const auto hash=plane_hash[tick-1];const auto gate=mask_gate[tick-1];bool have_plane=false,have_mask=false;
                for(uint32_t i=0;i<view.texture_count;++i){
                    const auto& tex=view.textures[i];
                    if(tex.width==800&&tex.height==600)continue;
                    assert(tex.width==64&&tex.height==48&&tex.byte_len==64*48*4);
                    const bool mask=gate>=0&&[&](){for(size_t j=0;j<tex.byte_len;j+=4)if(tex.pixels[j]!=gate)return false;return true;}();
                    if(mask){assert(!have_mask);have_mask=true;continue;}
                    uint64_t actual=0xcbf29ce484222325ULL;for(size_t j=0;j<tex.byte_len;++j)actual=(actual^tex.pixels[j])*0x100000001b3ULL;
                    assert(!have_plane&&actual==hash);have_plane=true;
                }
                assert(have_plane==(hash!=0)&&have_mask==(gate>=0));
                assert((json.find("\"kind\":\"binary_argb_gate\"")!=std::string_view::npos)==(gate>=0));
                const bool raw=tick==1||tick==2||tick==5||tick==7;
                assert((json.find("bgi_16562_argb_to_rgbx")!=std::string_view::npos)==raw);
                api.release_render_ir(strict.host.core_instance,&view);
            }
            std::puts("ETHORNELL_NATIVE_RAIN_OWNED=PASS EIGHT_ACTUAL_STAGES EXACT_RETAINED_SOURCE_MASK_STALE_REBIND_HIDDEN");
        }
        {
            const auto game=root/"sprite-mode1";sprite_mode1_fixture(game);
            Session strict(api,game,root/"sprite-mode1-save",URGAL_RENDER_MODE_RENDER_IR);
            assert(strict.create()==0);size_t phase=0;
            for(size_t tick=1;tick<=32;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<32);
                assert(step.frame_index==tick&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==32));
                if(!dirty)continue;
                const auto& q=SPRITE_MODE1_PHASES.at(phase++);const bool direct=q[2]==0||q[2]==1||q[2]==0x20;
                const bool noop=direct&&(q[0]<2||q[1]<2);
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                const auto count_key=[&](std::string_view key){
                    size_t count=0,pos=0;while((pos=json.find(key,pos))!=std::string_view::npos){++count;pos+=key.size();}return count;
                };
                assert(count_key("\"kind\":\"direct_argb\"")==static_cast<size_t>(direct&&!noop));
                assert(count_key("\"kind\":\"rgb_cache\"")==size_t{1}+static_cast<size_t>(!direct));
                if(!noop)assert(json.find("\"mix\":"+std::to_string(q[3]))!=std::string_view::npos);
                assert(json.find("\"mix\":128")!=std::string_view::npos);
                size_t raw=0;
                for(uint32_t n=0;n<view.texture_count;++n){
                    const auto& tex=view.textures[n];if(tex.width!=3||tex.height!=2)continue;
                    ++raw;assert(tex.byte_len==24);
                    const auto color=uint32_t(tex.pixels[0])<<16|uint32_t(tex.pixels[1])<<8|tex.pixels[2];
                    assert(color==0xdc1950u||color==0x14c896u||color==0x782864u);
                }
                assert(raw==(noop?2u:direct?4u:3u));
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phase==16);
            std::puts("ETHORNELL_NATIVE_SPRITE_MODE1=PASS SIXTEEN_ACTUAL_PHASES DIRECT_ARGB_RGB1_CACHE_NOOP_SAME_PRIMARY_DISTINCT_OWNER");
        }
        {
            const auto game=root/"sprite-mode1-argb-cache";sprite_mode1_fixture(game,true);
            Session strict(api,game,root/"sprite-mode1-argb-cache-save",URGAL_RENDER_MODE_RENDER_IR);
            assert(strict.create()==0);
            size_t phase=0;Bytes profile;
            constexpr size_t total=SPRITE_MODE1_ARGB_CACHE_PHASES.size();
            for(size_t tick=1;tick<=2*total;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<2*total);
                assert(step.frame_index==tick&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==2*total));
                if(!dirty)continue;
                const auto &q=SPRITE_MODE1_ARGB_CACHE_PHASES.at(phase++);
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                assert(json.find("\"kind\":\"argb_cache\"")!=std::string_view::npos&&json.find("\"kind\":\"rgb_cache\"")!=std::string_view::npos);
                assert(json.find("argb_q7_bgi16562_amd_q12")!=std::string_view::npos&&json.find("bgi_16562_argb_to_rgbx")!=std::string_view::npos);
                assert(json.find("\"mix\":"+std::to_string(q[3]))!=std::string_view::npos);
                size_t raw=0,tables=0;
                for(uint32_t n=0;n<view.texture_count;++n){
                    const auto& tex=view.textures[n];
                    if(tex.width==4096&&tex.height==1){
                        assert(tex.byte_len==16384);
                        Bytes words(tex.pixels,tex.pixels+tex.byte_len);
                        if(!profile.empty())assert(words==profile);
                        profile=std::move(words);++tables;
                    }else if(tex.width==3&&tex.height==2){assert(tex.byte_len==24);++raw;}
                    else assert(tex.width==800&&tex.height==600);
                }
                assert(tables==1&&raw==(q[0]==q[1]?3u:4u));
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phase==total);
            for(bool mixed:{false,true}){
                const auto refused=root/(mixed?"mode1-argb-mixed":"mode1-argb-adjacent");sprite_mode1_fixture(refused,true,mixed);
                if(!mixed)write_bgi_version_resource(refused,3,72);
                Session bad(api,refused,root/(mixed?"mode1-argb-mixed-save":"mode1-argb-adjacent-save"),URGAL_RENDER_MODE_RENDER_IR);
                assert(bad.create()==0);
                UrgalStepResultV1 result{sizeof(result),0,0,0,0};
                assert(api.step(bad.host.core_instance,16000,&result)==0);
                assert(api.step(bad.host.core_instance,16000,&result)==-2);
            }
            std::puts("ETHORNELL_NATIVE_MODE1_ARGB_CACHE=PASS 27_ACTUAL_PHASES CURRENT_RAW_SELECTORS_CLIPPED_NAMED_PROFILE_ALIAS_REFUSALS");
        }
        for(int family:{0,1,2}){
            const auto game=root/(family==0?"mode5-dual-filter":family==1?"mode6-dual-filter":"mode6-dual-mip-filter");
            if(family==0)mode5_dual_fixture(game,true,true);else if(family==1)mode6_dual_fixture(game,0,true,true);else mode6_dual_mip_fixture(game,true,true);
            Session strict(api,game,game.string()+"-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            const std::vector<unsigned> slots=family==0?std::vector<unsigned>{0,1,2,0,4,5,5,0,1,1,0}:
                (family==1?std::vector<unsigned>{0,1,2,3,4,5,5,5,5,5,0,0}:std::vector<unsigned>{0,0,1,2,2,2,3,3,3,3,4,5,5,0,0});
            size_t phase=0;const auto total=slots.size()*2;
            for(size_t tick=1;tick<=total;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<total);
                assert(step.frame_index==tick&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==total));
                if(!dirty)continue;
                const auto count=slots.at(phase++);const bool visible=family==0?tick!=6:tick!=total-2;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                assert((json.find("argb_q7_bgi16562_amd_q12")!=std::string_view::npos)==visible);
                assert((json.find("\"color_filters\":{\"count\":"+std::to_string(count))!=std::string_view::npos)==(count!=0));
                assert((json.find("bgi_16562_argb_to_rgbx")!=std::string_view::npos)==(family==0&&count!=0));
                size_t tables=0,coefficients=0;
                for(uint32_t i=0;i<view.texture_count;++i){const auto& tex=view.textures[i];
                    if(tex.width==4096&&tex.height==1){assert(tex.byte_len==16384);++tables;}
                    if(count&&tex.width==2&&tex.height==count&&tex.byte_len==size_t(count)*8)++coefficients;
                }
                assert(tables==size_t(visible)&&coefficients==size_t(count!=0));
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phase==slots.size());
        }
        std::puts("ETHORNELL_NATIVE_ARGB_DUAL_FILTER=PASS 38_ACTUAL_PHASES FIXED16_CURRENT_RAW_P0_DIRECT_AND_PROJECTIVE_MIP_ROLES");
        {
            const auto game=root/"mode5-fractional-identity";mode5_fractional_identity_fixture(game);
            Session strict(api,game,root/"mode5-fractional-identity-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            constexpr std::array<std::string_view,6> rects{"[-1.0,0.0,3.0,2.0]","[1.0,-2.0,3.0,2.0]","[797.0,599.0,3.0,2.0]",
                "[-1.0,2.0,3.0,2.0]","[1.0,598.0,3.0,2.0]","[797.0,1.0,3.0,2.0]"};
            size_t phase=0;
            for(size_t tick=1;tick<=12;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);const bool dirty=tick==1||(tick<12&&tick%2==0);
                assert(step.frame_index==tick&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty&&bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==12));
                if(!dirty)continue;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                assert(json.find(rects.at(phase))!=std::string_view::npos);const bool dual=phase==2||phase==3||phase==5;
                assert(view.texture_count==(dual?3u:2u));
                assert((json.find("bgi_16562_argb_to_rgbx")!=std::string_view::npos)==!dual);
                assert((json.find("\"kind\":\"rgb_cache\"")!=std::string_view::npos)==dual);
                assert(json.find("\"native_rgbx_fixed16_sample\":null")!=std::string_view::npos);
                ++phase;api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phase==6);
            std::puts("ETHORNELL_NATIVE_MODE5_FRACTIONAL_IDENTITY=PASS SIX_ACTUAL_PHASES SIGNED_CEIL_ORIGIN_LIVE_CLIPPED_SOURCE");
        }
        for(const bool identity:{false,true}){
            const auto name=identity?"mode5-identity":"sprite-mode1-filter";
            const auto game=root/name;sprite_mode1_fixture(game,false,false,true,identity);
            Session strict(api,game,root/(std::string(name)+"-save"),URGAL_RENDER_MODE_RENDER_IR);
            assert(strict.create()==0);
            constexpr std::array<size_t,16> phases{1,2,4,6,8,10,12,14,16,18,20,22,24,26,30,32};
            constexpr std::array<unsigned,16> filter_counts{0,1,2,3,4,5,5,5,5,5,0,2,2,2,0,0};
            size_t phase=0;Bytes profile;uint32_t secondary_id=0;uint64_t secondary_token=0,updated_token=0;
            for(size_t tick=1;tick<=34;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=phase<phases.size()&&phases.at(phase)==tick;
                assert(step.frame_index==tick&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==34));
                if(!dirty)continue;
                const auto count=filter_counts.at(phase++);
                UrgalRenderIrWithProvenanceV1 receipt{};auto& view=receipt.base;view.struct_size=sizeof(receipt);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                assert(receipt.provenance_version==1&&receipt.provenance_count==view.texture_count);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                assert(json.find("\"kind\":\"rgb_cache\"")!=std::string_view::npos);
                const bool argb=(tick>=2&&tick<=12)||(tick>=22&&tick<=26);
                const bool direct=tick==1||tick==30;
                assert((json.find("\"kind\":\"argb_cache\"")!=std::string_view::npos)==argb);
                assert((json.find("\"kind\":\"direct_argb\"")!=std::string_view::npos)==direct);
                assert((json.find("\"color_filters\":{\"count\":"+std::to_string(count))!=std::string_view::npos)==(count!=0));
                if(tick>=22&&tick<=30)assert(json.find("\"mix\":"+std::to_string(tick==22?255:27))!=std::string_view::npos);
                size_t tables=0,coefficients=0,source_roles=0;bool found_secondary=false;
                for(uint32_t i=0;i<view.texture_count;++i){
                    const auto& tex=view.textures[i];
                    if(tex.width==4096&&tex.height==1){
                        Bytes words(tex.pixels,tex.pixels+tex.byte_len);
                        assert(words.size()==16384);if(!profile.empty())assert(words==profile);profile=std::move(words);++tables;
                    }else if(tex.width==2&&tex.height==count&&count){assert(tex.byte_len==size_t(count)*8);++coefficients;}
                    else if(tex.width==3&&tex.height==2){
                        assert(tex.byte_len==24);++source_roles;
                        if(tick>=22&&tick<=30&&tex.pixels[0]==(tick>=26?200:20)&&tex.pixels[1]==(tick>=26?20:200)&&tex.pixels[2]==(tick>=26?40:150)&&tex.pixels[3]==(tick>=26?128:0)){
                            found_secondary=true;const auto& prov=receipt.provenance[i];assert(prov.texture_id==tex.texture_id&&prov.immutable_token!=0);
                            if(tick==22){secondary_id=tex.texture_id;secondary_token=prov.immutable_token;}
                            else{assert(tex.texture_id==secondary_id);
                                if(tick==24)assert(prov.immutable_token==secondary_token);
                                else if(tick==26){assert(prov.immutable_token!=secondary_token);updated_token=prov.immutable_token;}
                                else assert(prov.immutable_token==updated_token);
                            }
                        }
                    }else assert(tex.width==800&&tex.height==600);
                }
                assert(coefficients==size_t(count!=0)&&tables==size_t(argb));
                assert(source_roles==(tick==20||tick==32?2u:tick>=14&&tick<=18?3u:4u));
                assert(tick<22||tick>30||found_secondary);
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phase==phases.size());
            if(identity)std::puts("ETHORNELL_NATIVE_MODE5_IDENTITY=PASS 16_ACTUAL_PHASES LIVE_MODE1_DISPATCH_NO_CPU_CACHE");
            else std::puts("ETHORNELL_NATIVE_SPRITE_MODE1_FILTER=PASS 16_ACTUAL_PHASES FIVE_ORDERED_SLOTS_LIVE_MIX_SECONDARY_QUIET_RELEASE");
        }
        for(const int family:{0,1,2}){
            const bool projected=family!=0,mip=family==2;
            const auto game=root/(mip?"mode5-mip":projected?"mode5-raw":"mode2-nearest");
            if(mip)mode5_mip_fixture(game);else mode2_nearest_fixture(game,projected);
            Session strict(api,game,root/(mip?"mode5-mip-save":projected?"mode5-raw-save":"mode2-nearest-save"),URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            const auto total=mip?MODE5_MIP_PHASES.size():projected?MODE5_TOTAL_PHASES:MODE2_TOTAL_PHASES;
            size_t count=0;
            for(size_t tick=1;tick<=total*2;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const auto phase_index=tick==1?size_t{0}:tick/2;
                const bool phase_tick=tick==1||(tick%2==0&&tick<total*2);
                const bool retained=!projected&&phase_index>=MODE2_NEAREST_PHASES.size()&&
                    (phase_index==77||phase_index==79||phase_index==80||phase_index==86);
                const bool dirty=phase_tick&&!retained;
                assert(step.frame_index==tick&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==total*2));
                if(!dirty)continue;
                const auto& phase=mip?MODE5_MIP_PHASES.at(phase_index):projected?(phase_index<MODE5_RAW_PHASES.size()?MODE2_NEAREST_PHASES.at(MODE5_RAW_PHASES.at(phase_index)):MODE5_FRACTION_PHASES.at(phase_index-MODE5_RAW_PHASES.size())):phase_index<MODE2_NEAREST_PHASES.size()?MODE2_NEAREST_PHASES.at(phase_index):MODE2_DYNAMIC_PHASES.at(phase_index-MODE2_NEAREST_PHASES.size());
                ++count;
                const bool direct=phase.source_format==2&&(phase.raw==0||phase.raw==1||phase.raw==0x20);
                const bool visible=!(phase.p==256&&(phase.raw==0xf0||(phase.raw==0&&direct)||phase.raw==1||phase.raw==0x20));
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                const auto tag=std::string("\"native_rgbx_fixed16_sample\":{\"destination\":[");
                const auto box=phase.fixed_x?phase.rect:std::array<int32_t,4>{phase.x,phase.y,2*phase.scale_x+1,phase.scale_y+1};
                const auto x0=std::max(0,box[0]),y0=std::max(0,box[1]);
                const auto x1=std::min(800,box[0]+box[2]),y1=std::min(600,box[1]+box[3]);
                const auto dest=std::array<int32_t,4>{x0,y0,x1-x0,y1-y0};
                if(phase.fixed_x)assert(dest==phase.destination);
                const auto start=phase.fixed_x?phase.start:std::array<int32_t,2>{(x0-phase.x)*(65536/phase.scale_x),(y0-phase.y)*(65536/phase.scale_y)};
                const auto step_x=phase.fixed_x?phase.step_x:std::array<int32_t,2>{65536/phase.scale_x,0};
                const auto step_y=phase.fixed_x?phase.step_y:std::array<int32_t,2>{0,65536/phase.scale_y};
                const auto receipt=tag+std::to_string(dest[0])+","+std::to_string(dest[1])+","+std::to_string(dest[2])+","+std::to_string(dest[3])+
                    "],\"direct_alpha\":"+(direct?"true":"false")+",\"filter\":\""+(phase.raster?"bilinear_q4":"nearest")+"\",\"kind\":\"affine_fixed16\",\"source_format\":"+std::to_string(phase.source_format)+",\"start\":["+
                    std::to_string(start[0])+","+std::to_string(start[1])+"],\"step_x\":["+std::to_string(step_x[0])+","+std::to_string(step_x[1])+"],\"step_y\":["+std::to_string(step_y[0])+","+std::to_string(step_y[1])+"]}";
                if((json.find(receipt)!=std::string_view::npos)!=visible)std::fprintf(stderr,"Mode2 transform phase=%zu receipt=%s actual=%.*s\n",count,receipt.c_str(),static_cast<int>(json.size()),json.data());
                assert((json.find(receipt)!=std::string_view::npos)==visible);
                const auto rect="\"rect\":["+std::to_string(box[0])+".0,"+std::to_string(box[1])+".0,"+std::to_string(box[2])+".0,"+std::to_string(box[3])+".0]";
                if(visible)assert(json.find(rect)!=std::string_view::npos);
                size_t source_count=0;
                constexpr std::array<uint8_t,24> source{200,0,0,128,0,200,0,255,0,0,200,64,121,43,181,254,121,43,181,254,121,43,181,254};
                Bytes mip_reference;
                uint32_t mip_width=33,mip_height=35;
                if(mip){
                    for(uint32_t y=0;y<35;++y)for(uint32_t x=0;x<33;++x)for(auto lane:{x*17+y*3+1,x*5+y*13+2,x*7+y*11+3,x*9+y*2+4})
                        mip_reference.push_back(static_cast<uint8_t>(lane));
                    for(int level=0;level<phase.scale_x;++level){
                        const uint32_t mw=(mip_width+1)/2,mh=(mip_height+1)/2;Bytes next;
                        const auto value=[&](uint32_t x,uint32_t y,uint32_t c){return unsigned(mip_reference[(y*mip_width+x)*4+c]);};
                        for(uint32_t y=0;y<mh;++y)for(uint32_t x=0;x<mw;++x)for(uint32_t c=0;c<4;++c){
                            const auto x0=x*2,x1=std::min(x0+1,mip_width-1),y0=y*2,y1=std::min(y0+1,mip_height-1);
                            // Original PAVGB vertical then horizontal, independent of producer.
                            next.push_back(static_cast<uint8_t>(((value(x0,y0,c)+value(x0,y1,c)+1)/2+(value(x1,y0,c)+value(x1,y1,c)+1)/2+1)/2));
                        }
                        mip_reference=std::move(next);mip_width=mw;mip_height=mh;
                    }
                }
                for(uint32_t n=0;n<view.texture_count;++n){
                    const auto& texture=view.textures[n];
                    if(texture.width==(mip?mip_width:3)&&texture.height==(mip?mip_height:2)){
                        const auto size=mip?mip_reference.size():source.size();
                        assert(texture.byte_len==size);
                        for(size_t byte=0;byte<size;++byte)if(phase.source_format==2||(byte%4)!=3)assert((mip?mip_reference[byte]:source[byte])==texture.pixels[byte]);
                        ++source_count;
                    }
                }
                assert(source_count==size_t(visible));
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(count==total-(projected?0:4));
            if(mip){std::puts("ETHORNELL_NATIVE_MODE5_MIP=PASS EIGHT_ACTUAL_ODD_SOURCE_PHASES FOUR_NATIVE_LEVELS EXACT_PAVGB_INVERSE_AND_OWNER");continue;}
            if(projected){std::puts("ETHORNELL_NATIVE_MODE5_RAW=PASS FIFTEEN_ACTUAL_PROJECTED_PHASES FRACTIONAL_DISPLAY_PERSPECTIVE_LEVEL0 RGB_PROMOTION_DIRECT_ALPHA RAW_SOURCE_NO_PREBAKE");continue;}
            std::puts("ETHORNELL_NATIVE_MODE2_AXIS=PASS NINETY_ONE_ACTUAL_PHASES EIGHTY_SEVEN_SUBMISSIONS FOUR_RETAINED PENDING_REBUILD_INVALID_RETAINED ROTATION_PIVOT_FRACTIONAL_Q16_NEAREST_Q4_BILINEAR RGB_PROMOTION_AND_DIRECT_ALPHA_LUT RAW_SOURCE_NO_PREBAKE");
        }
        for(const bool dual:{false,true}){
            const auto game=root/(dual?"mode5-dual":"mode5-deform");
            if(dual)mode5_dual_fixture(game);else mode5_deform_fixture(game);
            Session strict(api,game,root/(dual?"mode5-dual-save":"mode5-deform-save"),URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            const auto total=dual?MODE5_DUAL_PHASES.size():MODE5_DEFORM_PHASES.size();
            size_t count=0;
            for(size_t tick=1;tick<=2*total;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<2*total);
                assert(step.frame_index==tick&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==2*total));
                if(!dirty)continue;
                const auto& q=dual?MODE5_DUAL_PHASES.at(count):MODE5_DEFORM_PHASES.at(count);++count;
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                auto xy=[](const std::array<int32_t,2>& v){return "["+std::to_string(v[0])+","+std::to_string(v[1])+"]";};
                const auto dest="\"destination\":["+std::to_string(q.dest[0])+","+std::to_string(q.dest[1])+","+std::to_string(q.dest[2])+","+std::to_string(q.dest[3])+"]";
                if(json.find(dest)==std::string_view::npos||json.find("\"start\":"+xy(q.start))==std::string_view::npos)
                    std::fprintf(stderr,"deform phase %zu actual=%.*s\n",count,static_cast<int>(json.size()),json.data());
                assert(json.find(dest)!=std::string_view::npos&&json.find("\"start\":"+xy(q.start))!=std::string_view::npos);
                assert(json.find("\"step_x\":"+xy(q.dx))!=std::string_view::npos&&json.find("\"step_y\":"+xy(q.dy))!=std::string_view::npos);
                assert((json.find("\"virtual_extent\":["+std::to_string(q.virtual_width)+",4]")!=std::string_view::npos)==(q.amplitude!=0));
                assert(json.find("\"source_format\":"+std::to_string(q.sf))!=std::string_view::npos);
                uint32_t primary_id=0,secondary_id=0;
                if(dual){
                    const auto mix=json.find("\"source_mix\":{\"mix\":"+std::to_string(q.mix)+",");
                    assert(mix!=std::string_view::npos);
                    constexpr std::string_view field=R"("texture_id":)";
                    const auto second=json.find(field,mix),primary=json.rfind(field);
                    assert(second!=std::string_view::npos&&primary!=second);
                    secondary_id=static_cast<uint32_t>(std::stoul(std::string(json.substr(second+field.size()))));
                    primary_id=static_cast<uint32_t>(std::stoul(std::string(json.substr(primary+field.size()))));
                    assert(secondary_id!=primary_id);
                }
                size_t table_count=0,raw_count=0;bool primary_seen=false,secondary_seen=false;
                for(uint32_t n=0;n<view.texture_count;++n){
                    const auto& tex=view.textures[n];
                    if(tex.width==1&&tex.height==4){
                        assert(tex.byte_len==16);
                        const auto base=(5-static_cast<int32_t>(q.virtual_width))*32768;
                        const auto delta=q.amplitude*5/2;
                        const std::array<int32_t,4> expected{base,base+delta,base,base-delta};
                        for(size_t y=0;y<4;++y){
                            const auto value=static_cast<uint32_t>(expected[(y+q.phase)%4]);
                            for(unsigned c=0;c<4;++c)assert(tex.pixels[y*4+c]==static_cast<uint8_t>(value>>(8*c)));
                        }
                        ++table_count;
                    }else if(tex.width==5&&tex.height==4){
                        assert(tex.byte_len==80);
                        uint32_t w=(4u<<q.level)+1,h=(3u<<q.level)+1;Bytes source;
                        const bool secondary=dual&&tex.texture_id==secondary_id;
                        if(dual){
                            assert(secondary||tex.texture_id==primary_id);
                            if(secondary)secondary_seen=true;else primary_seen=true;
                        }
                        for(uint32_t y=0;y<h;++y)for(uint32_t x=0;x<w;++x){
                            const auto lanes=secondary?std::array<uint32_t,4>{190u-x*9+y*3,31u+x*7-y*4,220u-x*13-y*5,255u-x*7-y*3}:
                                std::array<uint32_t,4>{x*17+y*3+1,x*5+y*13+2,x*7+y*11+3,x*9+y*2+4};
                            for(auto lane:lanes)source.push_back(static_cast<uint8_t>(lane));
                        }
                        for(int level=0;level<q.level;++level){
                            const uint32_t mw=(w+1)/2,mh=(h+1)/2;Bytes next;
                            const auto value=[&](uint32_t x,uint32_t y,uint32_t c){return unsigned(source[(y*w+x)*4+c]);};
                            for(uint32_t y=0;y<mh;++y)for(uint32_t x=0;x<mw;++x)for(uint32_t c=0;c<4;++c){
                                const auto x0=x*2,x1=std::min(x0+1,w-1),y0=y*2,y1=std::min(y0+1,h-1);
                                next.push_back(static_cast<uint8_t>(((value(x0,y0,c)+value(x0,y1,c)+1)/2+(value(x1,y0,c)+value(x1,y1,c)+1)/2+1)/2));
                            }
                            source=std::move(next);w=mw;h=mh;
                        }
                        assert(w==5&&h==4&&source.size()==80);
                        for(size_t i=0;i<source.size();++i)if(q.sf==2||i%4!=3)assert(tex.pixels[i]==source[i]);
                        ++raw_count;
                    }
                }
                assert(table_count==size_t(q.amplitude!=0)&&raw_count==(dual?2u:1u));
                if(dual)assert(primary_seen&&secondary_seen);
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(count==total);
            if(dual){std::puts("ETHORNELL_NATIVE_MODE5_DUAL=PASS EIGHT_ACTUAL_RGB_PHASES BOTH_RETAINED_SOURCES EXACT_CACHE_MIX_PROJECTED_ROW");continue;}
            std::puts("ETHORNELL_NATIVE_MODE5_DEFORM=PASS TWELVE_ACTUAL_PHASES RAW_AND_SELECTED_MIP SIGNED_Q16_TABLE RAW_SOURCE_RGB_ARGB_NO_PREBAKE");
        }
        {
            const auto game=root/"mode5-dual-argb";mode5_dual_fixture(game,true);
            Session strict(api,game,root/"mode5-dual-argb-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
            size_t phase=0;Bytes reference;
            for(size_t tick=1;tick<=16;++tick){
                const auto step=strict.step(16000);strict.pcm(1000);
                const bool dirty=tick==1||(tick%2==0&&tick<16);
                assert(step.frame_index==tick&&!(step.flags&URGAL_STEP_FLAG_FRAME_DIRTY));
                assert(bool(step.flags&URGAL_STEP_FLAG_IR_DIRTY)==dirty);
                assert(bool(step.flags&URGAL_STEP_FLAG_QUIT_REQUESTED)==(tick==16));
                if(!dirty)continue;
                const auto& q=MODE5_DUAL_PHASES.at(phase++);
                UrgalRenderIrViewV1 view{};view.struct_size=sizeof(view);assert(api.acquire_render_ir(strict.host.core_instance,&view)==0);
                const std::string_view json(reinterpret_cast<const char*>(view.command_bytes),view.command_byte_len);
                if(q.mode==0&&q.p==256){assert(view.texture_count==1);api.release_render_ir(strict.host.core_instance,&view);continue;}
                assert(json.find("argb_q7_bgi16562_amd_q12")!=std::string_view::npos);
                assert(json.find("\"source_format\":2")!=std::string_view::npos);
                assert(json.find("\"source_mix\":{\"mix\":"+std::to_string(q.mix)+",")!=std::string_view::npos);
                size_t raw=0,profile=0,deform=0;
                for(size_t n=0;n<view.texture_count;++n){
                    const auto& tex=view.textures[n];
                    if(tex.width==4096&&tex.height==1){
                        const Bytes words(tex.pixels,tex.pixels+tex.byte_len);assert(words.size()==16384);
                        if(!reference.empty())assert(words==reference);
                        reference=words;++profile;
                    }else if(tex.width==5&&tex.height==4){assert(tex.byte_len==80);++raw;}
                    else if(tex.width==1&&tex.height==4){assert(tex.byte_len==16);++deform;}
                    else assert(tex.width==800&&tex.height==600);
                }
                assert(raw==2&&profile==1&&deform==size_t(q.amplitude!=0));
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phase==8);
            std::puts("ETHORNELL_NATIVE_MODE5_ARGB_DUAL=PASS EIGHT_ACTUAL_PHASES SEVEN_GPU_SAMPLES_ONE_NATIVE_NOOP_NAMED_RAW_PROFILE_MIP_ROW");
        }
        const auto game=root/"unrecovered-blend";
        blend_selector_fixture(game,4,2,-1,true);
        Session strict(api,game,root/"blend-unrecovered",URGAL_RENDER_MODE_RENDER_IR);
        assert(strict.create()==0);
        assert(strict.step(16000).flags&URGAL_STEP_FLAG_IR_DIRTY);
        assert(strict.step(16000).flags&URGAL_STEP_FLAG_IR_DIRTY);
        UrgalRenderIrViewV1 prior{};prior.struct_size=sizeof(prior);
        assert(api.acquire_render_ir(strict.host.core_instance,&prior)==0);
        const Bytes exact(prior.command_bytes,prior.command_bytes+prior.command_byte_len);
        UrgalStepResultV1 refused{sizeof(refused),0,0,0,0};
        int32_t code=0;
        for(int tick=0;tick<16 && code==0;++tick) code=api.step(strict.host.core_instance,16000,&refused);
        if(code!=URGAL_CORE_ERR_UNSUPPORTED)std::fprintf(stderr,"Unqualified transform status=%d reason=%s\n",code,api.last_error(strict.host.core_instance));
        assert(code==URGAL_CORE_ERR_UNSUPPORTED);
        const std::string_view reason(api.last_error(strict.host.core_instance));
        assert(reason.find("unrecovered native blend selector 4 (draw ")!=std::string_view::npos);
        assert(std::equal(exact.begin(),exact.end(),prior.command_bytes));
        api.release_render_ir(strict.host.core_instance,&prior);
        assert(api.step(strict.host.core_instance,16000,&refused)==URGAL_CORE_ERR_UNSUPPORTED);
        std::puts("ETHORNELL_NATIVE_RGBX_ALPHA=PASS SIX_NATIVE_SPRITE_WINDOW_FORMATS DIRECT_TWO_SOURCE_TRANSITION EXACT_IR_LEASE UNKNOWN_SELECTOR_REFUSED");
    }
    std::puts("[PASS] Ethornell native ordinary archive, VM, immutable framebuffer, isolated PCM, real key transition, resize, save restore, VFS and owner leases");
}
