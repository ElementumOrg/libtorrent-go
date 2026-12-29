#!/bin/sh
# Compile the production eviction methods in isolation with a recording sync hook.
set -eu
header=${1:-memory_storage.hpp}
dir=$(mktemp -d)
trap 'rm -f "$dir/probe.cpp" "$dir/probe"; rmdir "$dir"' EXIT
{
cat <<'CPP'
#include <boost/date_time/posix_time/posix_time.hpp>
#include <boost/dynamic_bitset.hpp>
#include <boost/lexical_cast.hpp>
#include <boost/thread/mutex.hpp>
#include <iostream>
#include <thread>
#include <functional>
#include <memory>
#include <cstring>
#include <vector>
using open_mode_t = int;
#include <boost/asio/error.hpp>
using Bitset = boost::dynamic_bitset<>;
constexpr int default_block_size = 16384;
enum class operation_t { file_read };
struct storage_error { boost::system::error_code ec; operation_t operation; };
struct iovec_t {
    char* ptr;
    int length = 1;
    char* data() const { return ptr; }
    int size() const { return length; }
};
template<class T> using span = std::vector<iovec_t>;
int bufs_size(span<iovec_t const> const& v) {
    int n = 0;
    for (auto const& b : v) n += b.size();
    return n;
}
using piece_index_t = int;
constexpr int dont_download = 0;
using download_priority_t = int;
namespace libtorrent {
struct torrent_handle {
    bool is_valid() const { return true; }
    int piece_priority(int) const { return 7; }
    std::vector<int> get_piece_priorities() const { return {7, 7, 7}; }
};
}
CPP
sed -n '/boost::posix_time::ptime now()/,/struct memory_storage :/p' "$header" | sed '$d'
cat <<'CPP'
struct Storage {
    int dropped = -1;
    libtorrent::torrent_handle handle() { return {}; }
    void sync_piece(int pi, bool = false) { dropped = pi; }
    boost::mutex m_mutex;
    bool is_initialized = true, is_logging = false, is_reading = false;
    int buffer_size = 2, piece_length = 1;
    bool resize_on_copy = false;
    int capacity = 2, buffer_used = 2, buffer_limit = 2, buffer_reserved = 0, piece_count = 3;
    boost::dynamic_bitset<> reader_pieces{3}, reserved_pieces{3};
    std::vector<memory_buffer> buffers;
    std::vector<memory_piece> pieces;
    Storage() {
        for (int i=0; i<3; ++i) pieces.emplace_back(i, 1);
        for (int i=0; i<2; ++i) {
            buffers.emplace_back(i, 1);
            buffers[i].is_used = true;
            buffers[i].pi = pieces[i].bi = i;
            buffers[i].accessed = now() - boost::posix_time::seconds(3-i);
        }
        reader_pieces.set(0);
    }
    // Pause at the actual copy boundary. If the competing thread can take
    // the mutex, let it evict the source and stop before using a stale index.
    struct Evicted {};
    void checked_copy(void* dst, void const* src, std::size_t n) {
        std::thread competitor([&] {
            if (!m_mutex.try_lock()) return;
            m_mutex.unlock();
            if (resize_on_copy) set_memory_size(3);
            else trim(2);
        });
        competitor.join();
        if (!pieces[1].is_buffered() || buffer_size != 2) throw Evicted{};
        std::memcpy(dst, src, n);
    }
CPP
sed -n '/void set_memory_size(/,/^                }/p' "$header"
sed -n '/int read(char\* read_buf/,/void rename_file(/p' "$header" |
    sed '$d; s/) override/) /; s/std::memcpy(/checked_copy(/g; s/memcpy(/checked_copy(/g'
sed -n '/bool get_write_buffer(memory_piece/,/.*Makes libtorrent forget/p' "$header" | sed '$d'
sed -n '/bool is_reserved(int index)/,/^        };/p' "$header"
cat <<'CPP'
bool copy_safe(int mode, bool resize = false) {
    Storage s;
    s.resize_on_copy = resize;
    if (mode == 3) s.trim(2); // writev must allocate and trim under one lock
    s.pieces[1].size = 1;
    s.pieces[1].blocks.set();
    s.buffers[1].buffer[0] = 'a';
    char byte = 'b';
    storage_error ec;
    span<iovec_t const> vec{{&byte}};
    try {
        if (mode == 0) return s.read(&byte, 1, 1, 0) == 1 && byte == 'a';
        if (mode == 1) return s.readv(vec, 1, 0, 0, ec) == 1 && byte == 'a';
        return s.writev(vec, 1, 0, 0, ec) == 1 && s.buffers[1].buffer[0] == 'b'
            && s.buffer_used == 1;
    } catch (Storage::Evicted const&) {
        return false;
    }
}
// Reuse a slot with different contents each time. The competing trim
// at checked_copy exercises the same critical section as the small tests.
bool roundtrip_after_eviction() {
    constexpr int size = 8 * 1024 * 1024;
    Storage s;
    storage_error ec;
    s.pieces[1] = memory_piece(1, size);
    s.pieces[1].bi = 1;
    s.piece_length = size;
    for (auto& b : s.buffers) b.buffer.resize(size);
    std::vector<char> src(size), dst(size);
    for (int pass = 0; pass < 4; ++pass) {
        s.trim(2);
        if (s.pieces[1].is_buffered()) return false;
        for (int i = 0; i < size; ++i) src[i] = char((i * 17 + pass + i / 16384) % 251);
        // Keep the other slot occupied until both halves are written.
        s.buffer_limit = 3;
        for (int off : {size / 2, 0}) {
            span<iovec_t const> block{{src.data() + off, size / 2}};
            if (s.writev(block, 1, off, 0, ec) != size / 2) return false;
        }
        s.buffer_limit = 2;
        span<iovec_t const> out{{dst.data(), size}};
        if (s.readv(out, 1, 0, 0, ec) != size || dst != src) return false;
        std::fill(dst.begin(), dst.end(), 0);
        if (s.read(dst.data(), size, 1, 0) != size || dst != src) return false;
    }
    return true;
}
int main() {
    Storage control;
    control.reserved_pieces.set(0);
    control.trim(2);
    if (control.dropped != 1) return 2;
    std::cout << "PASS reserved piece retained\n";
    Storage s;
    s.trim(2);
    bool failed = s.dropped != 1;
    std::cout << (failed ? "FAIL " : "PASS ") << "prefer non-reader with equal priority\n";
    Storage full;
    full.reader_pieces.set();
    full.trim(2);
    if (full.dropped != 0) return 2;
    Storage pinned;
    pinned.reserved_pieces.set();
    pinned.trim(2);
    if (pinned.dropped != -1) return 2;
    char const* methods[] = {"read", "readv", "writev"};
    for (int i = 0; i < 3; ++i) {
        bool ok = copy_safe(i);
        std::cout << (ok ? "PASS " : "FAIL ") << methods[i] << " excludes trim during copy\n";
        failed |= !ok;
    }
    bool resize = copy_safe(0, true);
    bool allocate = copy_safe(3);
    std::cout << (resize ? "PASS " : "FAIL ") << "read excludes resize during copy\n";
    std::cout << (allocate ? "PASS " : "FAIL ") << "writev allocates and trims without deadlock\n";
    bool intact = roundtrip_after_eviction();
    std::cout << (intact ? "PASS " : "FAIL ") << "8 MiB read/readv integrity after eviction and refill\n";
    return failed || !resize || !allocate || !intact;
}
CPP
} > "$dir/probe.cpp"
${CXX:-g++} -std=c++14 -pthread -DBOOST_THREAD_DONT_PROVIDE_INTERRUPTIONS "$dir/probe.cpp" -o "$dir/probe"
timeout 10 "$dir/probe"
