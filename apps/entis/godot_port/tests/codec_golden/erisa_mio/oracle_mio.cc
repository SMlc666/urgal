// Separate reference executable; include and link a checksum-pinned unpacked
// vendor SDK. No codec math is implemented here.
#include <windows.h>
#include <xerisa.h>
#include <algorithm>
#include <bit>
#include <cstdio>
#include <memory>
#include <new>
#include <vector>

static_assert(sizeof(MIO_INFO_HEADER) == 40 && sizeof(MIO_DATA_HEADER) == 8);
static_assert(std::endian::native == std::endian::little && sizeof(SDWORD)==4);

void eslFillMemory(void *p, BYTE value, DWORD size) { std::memset(p, value, size); }
void *eslHeapAllocate(HESLHEAP heap, DWORD size, DWORD flags) {
    if (heap || (flags & ~ESL_HEAP_ZERO_INIT)) std::abort();
    auto p = flags & ESL_HEAP_ZERO_INIT ? std::calloc(1, size) : std::malloc(size);
    if (!p && size) throw std::bad_alloc{};
    return p;
}
void eslHeapFree(HESLHEAP heap, void *p, DWORD flags) {
    if (heap || flags) std::abort();
    std::free(p);
}
void *eslHeapReallocate(HESLHEAP heap, void *p, DWORD size, DWORD flags) {
    if (heap || flags) std::abort();
    auto next = std::realloc(p, size);
    if (!next && size) throw std::bad_alloc{};
    return next;
}
const char *const ESLObject::m_pszClassName = "ESLObject";
const char *ESLObject::GetClassName() const { return m_pszClassName; }
int ESLObject::IsKindOf(const char *name) const { return !std::strcmp(name, m_pszClassName); }
ESLObject *ESLObject::DynamicCast(const char *name) const {
    return IsKindOf(name) ? const_cast<ESLObject*>(this) : nullptr;
}
void *ESLObject::operator new(size_t size) { return ::operator new(size); }
void ESLObject::operator delete(void *pointer) { ::operator delete(pointer); }
int EString::Compare(const char *left, const char *right) { return std::strcmp(left,right); }

class Input final : public ERISADecodeContext {
    const std::vector<BYTE> &data;
    size_t offset = 0;
public:
    explicit Input(const std::vector<BYTE> &bytes) : ERISADecodeContext(32768), data(bytes) {}
    void reset() { offset = 0; }
    ULONG ReadNextData(PBYTE result, ULONG limit) override {
        const auto count = std::min<size_t>(limit, data.size()-offset);
        if (count) std::memcpy(result, data.data()+offset, count);
        offset += count;
        return static_cast<ULONG>(count);
    }
};

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    const auto input = std::unique_ptr<FILE, decltype(&fclose)>(fopen(argv[1], "rb"), fclose);
    const auto output = std::unique_ptr<FILE, decltype(&fclose)>(fopen(argv[2], "wbx"), fclose);
    if (!input || !output) return 2;

    MIO_INFO_HEADER info{};
    uint32_t chunks = 0;
    if (fread(&info, sizeof(info), 1, input.get()) != 1 ||
        fread(&chunks, sizeof(chunks), 1, input.get()) != 1 ||
        chunks == 0 || chunks > 10000 || info.dwChannelCount < 1 || info.dwChannelCount > 2 ||
        (info.dwBitsPerSample != 8 && info.dwBitsPerSample != 16)) return 2;

    eriInitializeCodec();
    MIODecoder decoder;
    if (const auto err = decoder.Initialize(info); err != eslErrSuccess) {
        fprintf(stderr, "decoder rejected SoundInf with %d\n", int(err));
        return 3;
    }
    uint64_t total = 0;
    std::vector<BYTE> compressed;
    Input context{compressed};
    for (size_t i=0; i<chunks; ++i) {
        MIO_DATA_HEADER chunk{};
        uint32_t packed = 0;
        if (fread(&chunk, sizeof(chunk), 1, input.get()) != 1 ||
            fread(&packed, sizeof(packed), 1, input.get()) != 1 ||
            packed == 0 || packed > (8u<<20)) return 2;
        compressed.resize(packed);
        if (fread(compressed.data(), packed, 1, input.get()) != 1) return 2;
        const uint64_t out = uint64_t(chunk.dwSampleCount) * info.dwChannelCount * info.dwBitsPerSample/8;
        if (out == 0 || out > (8u<<20) || total + out > (128u<<20)) return 2;
        total += out;
        context.reset();
        std::vector<BYTE> pcm(out);
        if (const auto err = decoder.DecodeSound(context, chunk, pcm.data()); err != eslErrSuccess) {
            fprintf(stderr, "decode rejected chunk %zu with %d\n", i, int(err));
            return 4;
        }
        if (fwrite(pcm.data(), pcm.size(), 1, output.get()) != 1) return 5;
    }
    return fgetc(input.get()) != EOF || fflush(output.get()) != 0 ? 5 : 0;
}
