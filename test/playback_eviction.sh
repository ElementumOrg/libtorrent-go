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
#include <vector>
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
    int buffer_size = 2;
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
CPP
sed -n '/bool get_write_buffer(memory_piece/,/void enable_logging()/p' "$header" | sed '$d'
sed -n '/bool is_reserved(int index)/,/^        };/p' "$header"
cat <<'CPP'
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
    return lost || direct || stale;
}
CPP
} > "$dir/probe.cpp"
${CXX:-g++} -std=c++14 -pthread -DBOOST_THREAD_DONT_PROVIDE_INTERRUPTIONS "$dir/probe.cpp" -o "$dir/probe"
"$dir/probe"
