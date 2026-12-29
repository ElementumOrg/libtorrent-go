#!/bin/sh
# Compile the production eviction methods in isolation with a recording picker.
# Pass memory_storage.hpp from another revision to compare the two APIs.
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
struct storage_error {};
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
struct Probe {
    int priority[3] = {7, 7, 7};
    int dropped = -1, reset = -1;
    std::thread::id caller;
    std::function<void()> queued;
    Probe* native_handle() { return this; }
    Probe& session() { return *this; }
    Probe& get_io_service() { return *this; }
    void post(std::function<void()> f) { queued = std::move(f); }
    void drain() { if (queued) queued(); }
    bool is_aborted() const { return false; }
    bool has_picker() const { return true; }
    Probe* operator->() { return this; }
    explicit operator bool() const { return true; }
    bool is_valid() const { return true; }
    int piece_priority(int pi) const { return priority[pi]; }
    Probe& picker() { return *this; }
    void reset_piece_deadline(int pi) { reset = pi; }
    void set_piece_priority(int pi, int p) { priority[pi] = p; }
    void we_dont_have(int pi) { dropped = pi; caller = std::this_thread::get_id(); }
};
CPP
sed -n '/boost::posix_time::ptime now()/,/struct memory_storage :/p' "$header" | sed '$d'
cat <<'CPP'
struct Storage {
    Probe m_handle;
    Probe* t = &m_handle;
    boost::mutex m_mutex, r_mutex;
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
sed -n '/bool get_read_buffer(memory_piece/,/void enable_logging()/p' "$header" | sed '$d'
sed -n '/bool is_reserved(int index)/,/^        };/p' "$header"
cat <<'CPP'
bool copy_safe(int mode, bool resize = false) {
    Storage s;
    s.resize_on_copy = resize;
    if (mode == 3) s.trim(2); // writev must allocate and trim under one lock
    s.pieces[1].size = 1;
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
    s.pieces[1].length = s.piece_length = size;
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
        s.m_handle.drain();
        if (s.m_handle.dropped != -1) return false;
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
    control.m_handle.drain();
    if (control.m_handle.dropped != 1) return 2;
    std::cout << "PASS reserved piece retained\n";
    Storage s;
    std::thread disk([&]{ s.trim(2); });
    auto worker = disk.get_id();
    disk.join();
    auto& p = s.m_handle;
    p.drain();
    std::cout << "reader=0, other=1, evicted=" << p.dropped << ", reset=" << p.reset
              << ", reader priority=" << p.priority[0] << "\n";
    if (p.dropped < 0 || p.reset != p.dropped || p.priority[p.dropped] != 0) {
        std::cerr << "invalid probe: no complete eviction observed\n";
        return 2;
    }
    bool lost = p.dropped == 0;
    bool direct = p.caller == worker || p.caller != std::this_thread::get_id();
    std::cout << (lost ? "FAIL" : "PASS") << " prefer non-reader with equal priority\n";
    std::cout << (direct ? "FAIL" : "PASS") << " no picker mutation on trim worker\n";
    Storage refill;
    refill.trim(2);
    int victim = refill.pieces[0].bi == -1 ? 0 : 1;
    if (!refill.get_write_buffer(&refill.pieces[victim])) return 2;
    refill.m_handle.drain();
    bool stale = refill.m_handle.dropped != -1;
    std::cout << (stale ? "FAIL" : "PASS") << " refill cancels queued eviction\n";
    bool failed = lost || direct || stale;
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
