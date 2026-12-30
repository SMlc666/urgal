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
void blend_selector_fixture(const fs::path& root, int32_t selector=1, int32_t format=2, int32_t arithmetic_parameter=-1, bool transformed_negative=false) {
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
        // Window. The actual scaled Sprite mode2 remains unrecovered.
        call(0x90,0x59,{second,760,550,12,0,0,0,131072,65536,0,selector,229,200});
        call(0x90,0x54,{second,1});yield();yield();bp.push_back(0x17);write_bp_archive(root,bp,nullptr);return;
    }
    call(0x90,0x56,{second,760,550,12,selector,arithmetic_parameter<0?229:arithmetic_parameter,200});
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
void backn_fixture(const fs::path& root) {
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
    call(0x90,0x11,{10,800,600,1});call(0x90,0x13,{10,0x0000c800});
    call(0x90,0x11,{11,800,600,1});call(0x90,0x13,{11,0x00c80000});
    call(0x90,0x11,{12,800,600,2});call(0x90,0x13,{12,static_cast<int32_t>(0x800000c8u)});
    call(0x90,0x11,{13,3,2,3});call(0x90,0x13,{13,86});
    call(0x90,0x50);call(0x90,0x56,{0,0,10,128,0,10});call(0x90,0x54,{std::numeric_limits<int32_t>::min(),1});
    call(0x90,0x09,{100});
    call(0x90,0x40,{11});call(0x90,0x4c,{1,1});
    call(0x90,0x38,{0,1,4,0});call(0x90,0x38,{0,2,256,0});wait(); // actual Draw ignores stored 4/p256
    call(0x90,0x40,{12});wait();
    call(0x90,0x40,{13});wait(); // source format3 raw128 is a native no-op
    call(0x90,0x40,{12});call(0x90,0x11,{12,800,600,2});call(0x90,0x13,{12,0x40c80000});wait(); // stale generation
    call(0x90,0x40,{12});wait();
    call(0x90,0x4c,{1,0});wait(); // inactive native subclass clears black
    call(0x90,0x4c,{0,1});wait(); // draw-disabled does not clear lower sprite
    call(0x90,0x40,{11});call(0x90,0x4c,{1,1});wait();
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);
}

struct WindowPhase {int32_t raw,p,global,x,y;bool enabled;bool opaque;int32_t mask=0,multiplier=256;};
std::vector<WindowPhase> window_phases(){
    std::vector<WindowPhase> result;
    for(int32_t mode:{0,1,2,3,4,5,6,7,8,9,0x20,0x21,0x22,0x23,0x24,0x25,0x26,0x27,0x40,0x41,0x80,0xc0,0xc1,0xf0,0xff}){
        result.push_back({mode,0,0,8,12,true,false});
        result.push_back({mode,27,64,-3,20,true,false});
        result.push_back({mode,256,0,781,590,true,false});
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
void window_selector_fixture(const fs::path& root){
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
    call(0x90,0x11,{12,40,22,2});call(0x90,0x13,{12,static_cast<int32_t>(0xc8be5018u)});
    call(0x90,0x11,{13,40,22,1});call(0x90,0x13,{13,0x00be5018});
    constexpr int32_t window=static_cast<int32_t>(0xb0000000u);
    call(0x90,0x80,{40,22});call(0x90,0x86,{0,0,12});
    for(const auto& phase:window_phases()){
        if(phase.opaque)call(0x90,0x86,{window,0,0,13});
        call(0x90,0x85,{window,phase.x,phase.y,phase.raw,phase.p,0,300});
        call(0x90,0x34,{window,phase.mask});call(0x90,0x39,{window,phase.multiplier});
        call(0x90,0x0c,{phase.enabled?1:0,phase.global});wait();
    }
    bp.push_back(0x17);write_bp_archive(root,bp,nullptr);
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
    if (argc==3&&std::string_view(argv[1])=="--backn-fixture") {
        const fs::path root(argv[2]);assert(fs::create_directory(root));backn_fixture(root);return 0;
    }
    if (argc==3&&std::string_view(argv[1])=="--window-selector-fixture"){
        const fs::path root(argv[2]);assert(fs::create_directory(root));window_selector_fixture(root);return 0;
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
        {
            const auto game=root/"backn-literal";backn_fixture(game);
            Session strict(api,game,root/"backn-literal-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);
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
                const bool copy_argb=i==1||i==4,fill=i==3||i==5,copy_rgbx=i==0||i==7;
                size_t copies=0,copy_pos=0;while((copy_pos=json.find("legacy_rgbx_copy_interpolation",copy_pos))!=std::string_view::npos){++copies;++copy_pos;}
                if(copies!=static_cast<size_t>(1+copy_argb))std::fprintf(stderr,"BackN phase=%zu exact-copy count=%zu expected=%d\n",i+1,copies,1+copy_argb);
                assert(copies==static_cast<size_t>(1+copy_argb));
                size_t draws=0,pos=0;while((pos=json.find(R"("native_blend":)",pos))!=std::string_view::npos){++draws;++pos;}
                assert(draws==static_cast<size_t>(copy_argb||fill||copy_rgbx?2:1));
                bool black=false;for(uint32_t n=0;n<view.texture_count;++n){const auto& texture=view.textures[n];
                    if(texture.width==1&&texture.height==1){assert(texture.byte_len==4&&texture.pixels[0]==0&&texture.pixels[1]==0&&texture.pixels[2]==0&&texture.pixels[3]==255);black=true;}
                }
                assert(black==fill);
                api.release_render_ir(strict.host.core_instance,&view);
            }
            assert(phases==8);
            std::puts("ETHORNELL_NATIVE_BACKN=PASS REAL_VM_EIGHT_PHASES LITERAL_COPY STALE_INACTIVE_BLACK RGBX_FAST ARGB_Q7 NOOP_DRAW_DISABLED");
        }
        {
            const auto game=root/"window-selectors";window_selector_fixture(game);
            Session strict(api,game,root/"window-selectors-save",URGAL_RENDER_MODE_RENDER_IR);assert(strict.create()==0);

            const auto phases=window_phases();size_t phase_index=0;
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
                size_t draws=0,pos=0;while((pos=json.find(R"("native_blend":)",pos))!=std::string_view::npos){++draws;++pos;}
                if(draws!=static_cast<size_t>(visible?2:1))std::fprintf(stderr,"Window phase=%zu tick=%zu draws=%zu visible=%d\n",phase_index,tick,draws,visible);
                assert(draws==static_cast<size_t>(visible?2:1));
                size_t owned_sources=0;
                for(uint32_t n=0;n<view.texture_count;++n){
                    const auto& t=view.textures[n];
                    if(t.width==40&&t.height==22){
                        assert(t.pixels[0]==190&&t.pixels[1]==80&&t.pixels[2]==24&&t.pixels[3]==(p.opaque?255:200));
                        ++owned_sources;
                    }
                }
                assert(owned_sources==size_t(visible));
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
            std::puts("ETHORNELL_NATIVE_WINDOW=PASS REAL_VM_85_PHASES SOURCE2 EXACT_GLOBAL_MASK_MULTIPLIER RAW5_DISTINCT_C0");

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
