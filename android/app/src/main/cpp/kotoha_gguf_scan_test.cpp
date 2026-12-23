// Host test for kotoha_gguf_scan.h; not part of the Android build.
//
// Build and run on Linux:
//   g++ -std=c++17 -Wall -Wextra -Werror -o gguf_scan_test kotoha_gguf_scan_test.cpp
//   ./gguf_scan_test

#include "kotoha_gguf_scan.h"

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <unistd.h>

namespace {

int failures = 0;

void expect(kotoha::GgufScanOutcome actual,
            kotoha::GgufScanOutcome expected,
            const char *name) {
    if (actual != expected) {
        ++failures;
        std::fprintf(stderr, "FAIL %s\n", name);
    } else {
        std::printf("PASS %s\n", name);
    }
}

class TempFile {
public:
    TempFile() {
        char path[] = "/tmp/kotoha-gguf-scan-XXXXXX";
        descriptor_ = mkstemp(path);
        if (descriptor_ >= 0) unlink(path);
    }
    ~TempFile() {
        if (descriptor_ >= 0) close(descriptor_);
    }
    TempFile(const TempFile &) = delete;
    TempFile &operator=(const TempFile &) = delete;

    bool write(const std::string &bytes) const {
        size_t done = 0;
        while (done < bytes.size()) {
            const ssize_t wrote = pwrite(descriptor_, bytes.data() + done,
                                        bytes.size() - done,
                                        static_cast<off_t>(done));
            if (wrote <= 0) return false;
            done += static_cast<size_t>(wrote);
        }
        return true;
    }

    kotoha::GgufScanOutcome scan(uint64_t size) const {
        return kotoha::scan_gguf_header(descriptor_, size);
    }

    int descriptor() const { return descriptor_; }

private:
    int descriptor_ = -1;
};

// Little-endian GGUF header builder.
struct Builder {
    std::string bytes;

    void raw(const char *data, size_t size) { bytes.append(data, size); }

    void u32(uint32_t value) {
        for (int index = 0; index < 4; ++index) {
            bytes.push_back(static_cast<char>((value >> (8 * index)) & 0xff));
        }
    }

    void u64(uint64_t value) {
        for (int index = 0; index < 8; ++index) {
            bytes.push_back(static_cast<char>((value >> (8 * index)) & 0xff));
        }
    }

    void string(const std::string &value) {
        u64(value.size());
        raw(value.data(), value.size());
    }
};

void begin(Builder &builder, uint64_t metadata_count, uint64_t tensor_count,
           uint32_t version = 3) {
    builder.raw("GGUF", 4);
    builder.u32(version);
    builder.u64(tensor_count);
    builder.u64(metadata_count);
}

void tensor(Builder &builder, const std::string &name, uint64_t dimension) {
    builder.string(name);
    builder.u32(1);
    builder.u64(dimension);
    builder.u32(0);  // F32
    builder.u64(0);  // data offset
}

void check(const char *name, const std::string &bytes,
           kotoha::GgufScanOutcome expected) {
    TempFile file;
    if (!file.write(bytes)) {
        ++failures;
        std::fprintf(stderr, "FAIL %s (write)\n", name);
        return;
    }
    expect(file.scan(bytes.size()), expected, name);
}

}  // namespace

int main() {
    {
        Builder b;
        begin(b, 2, 1);
        b.string("general.alignment");
        b.u32(4);  // UINT32
        b.u32(32);
        b.string("tokenizer.ggml.tokens");
        b.u32(9);  // ARRAY
        b.u32(8);  // of STRING
        b.u64(2);
        b.string("first");
        b.string("second");
        tensor(b, "probe.weight", 4);
        check("valid header is clean", b.bytes, kotoha::GgufScanOutcome::clean);
    }
    {
        Builder b;
        begin(b, 1, 1);
        b.string(std::string("general.alignment\0invalid", 25));
        b.u32(4);
        b.u32(32);
        tensor(b, "probe.weight", 1);
        check("NUL in metadata key", b.bytes, kotoha::GgufScanOutcome::nul_found);
    }
    {
        Builder b;
        begin(b, 1, 1);
        b.string("general.alignment");
        b.u32(8);  // STRING
        b.string(std::string("bad\0value", 9));
        tensor(b, "probe.weight", 1);
        check("NUL in metadata string value", b.bytes,
              kotoha::GgufScanOutcome::nul_found);
    }
    {
        Builder b;
        begin(b, 1, 1);
        b.string("tokenizer.ggml.tokens");
        b.u32(9);  // ARRAY
        b.u32(8);  // of STRING
        b.u64(2);
        b.string("ok");
        b.string(std::string("bad\0value", 9));
        tensor(b, "probe.weight", 1);
        check("NUL in string-array element", b.bytes,
              kotoha::GgufScanOutcome::nul_found);
    }
    {
        Builder b;
        begin(b, 1, 1);
        b.string("general.alignment");
        b.u32(4);
        b.u32(32);
        tensor(b, std::string("probe\0weight", 12), 1);
        check("NUL in tensor name", b.bytes, kotoha::GgufScanOutcome::nul_found);
    }
    {
        // A metadata string larger than 64 MiB followed by a NUL must still be
        // reached: padding cannot hide it from the complete-header scan.
        Builder b;
        begin(b, 2, 0);
        b.string("general.alignment");
        b.u32(8);  // STRING
        const uint64_t padding = 64ull * 1024 * 1024 + 4096;
        b.u64(padding);
        b.bytes.append(static_cast<size_t>(padding), 'A');
        b.string("x");
        b.u32(8);
        b.string(std::string("bad\0value", 9));
        check("NUL after a 64 MiB string", b.bytes,
              kotoha::GgufScanOutcome::nul_found);
    }
    {
        Builder b;
        begin(b, 1, 0);
        b.string("general.alignment");
        b.u32(8);
        b.u64(1ull << 40);  // length far beyond the file
        check("oversized string length is inconclusive", b.bytes,
              kotoha::GgufScanOutcome::inconclusive);
    }
    {
        Builder b;
        begin(b, 1, 0);
        b.string("tokenizer.ggml.tokens");
        b.u32(9);  // ARRAY
        b.u32(0);  // of UINT8
        b.u64(1ull << 62);
        check("huge array count is inconclusive", b.bytes,
              kotoha::GgufScanOutcome::inconclusive);
    }
    {
        Builder b;
        begin(b, 2, 1);
        b.string("general.alignment");
        b.u32(4);
        b.u32(32);
        b.string("tokenizer.ggml.tokens");
        b.u32(8);
        b.u64(1ull << 40);
        check("truncated header is inconclusive", b.bytes,
              kotoha::GgufScanOutcome::inconclusive);
    }
    {
        check("non-GGUF input is inconclusive", std::string("NOPE\0\0\0\0", 8),
              kotoha::GgufScanOutcome::inconclusive);
    }
    {
        Builder b;
        begin(b, 0, 0, 1);
        check("GGUF v1 is inconclusive", b.bytes,
              kotoha::GgufScanOutcome::inconclusive);
    }
    {
        check("empty input is inconclusive", std::string(),
              kotoha::GgufScanOutcome::inconclusive);
    }
    {
        Builder b;
        begin(b, 1, 1);
        b.string("general.alignment");
        b.u32(4);
        b.u32(32);
        tensor(b, "probe.weight", 4);
        TempFile file;
        if (!file.write(b.bytes)) {
            ++failures;
            std::fprintf(stderr, "FAIL offset preservation (write)\n");
        } else if (lseek(file.descriptor(), 7, SEEK_SET) != 7 ||
                   file.scan(b.bytes.size()) != kotoha::GgufScanOutcome::clean ||
                   lseek(file.descriptor(), 0, SEEK_CUR) != 7) {
            ++failures;
            std::fprintf(stderr, "FAIL scan preserves the descriptor offset\n");
        } else {
            std::printf("PASS scan preserves the descriptor offset\n");
        }
    }
    if (failures != 0) {
        std::fprintf(stderr, "%d case(s) failed\n", failures);
        return 1;
    }
    std::printf("all GGUF scan cases passed\n");
    return 0;
}
