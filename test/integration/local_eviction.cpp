#include <chrono>
#include <fstream>
#include <thread>
#include <libtorrent/session.hpp>
#include <libtorrent/create_torrent.hpp>
#include <memory_storage.hpp>

namespace lt = libtorrent;
using namespace std::chrono_literals;

template<class Predicate>
void wait_for(char const* failure, Predicate ready) {
    auto deadline = std::chrono::steady_clock::now() + 10s;
    while (!ready()) {
        if (std::chrono::steady_clock::now() >= deadline)
            throw std::runtime_error(failure);
        std::this_thread::sleep_for(20ms);
    }
}

int main() try {
    constexpr int size = 256 * 1024;
    constexpr int count = 16;
    std::vector<char> data(size * count);
    for (int i = 0; i < int(data.size()); ++i)
        data[i] = char((i * 17 + i / size) % 251);
    std::ofstream("seed/data", std::ios::binary).write(data.data(), data.size());

    lt::file_storage files;
    files.add_file("data", data.size());
    lt::create_torrent torrent(files, size);
    lt::set_piece_hashes(torrent, "seed");
    std::vector<char> metadata;
    lt::bencode(std::back_inserter(metadata), torrent.generate());

    lt::settings_pack settings;
    settings.set_str(lt::settings_pack::listen_interfaces, "127.0.0.1:0");
    for (auto key : {lt::settings_pack::enable_dht, lt::settings_pack::enable_lsd,
                     lt::settings_pack::enable_natpmp, lt::settings_pack::enable_upnp})
        settings.set_bool(key, false);
    settings.set_int(lt::settings_pack::cache_size, 0);
    // Keep the loopback peer available between changes to the wanted set.
    settings.set_bool(lt::settings_pack::close_redundant_connections, false);
    settings.set_int(lt::settings_pack::min_reconnect_time, 1);
    lt::session seed(settings), client(settings);
    lt::add_torrent_params params;
    params.ti = std::make_shared<lt::torrent_info>(metadata.data(), int(metadata.size()));
    params.flags &= ~(lt::torrent_flags::paused | lt::torrent_flags::auto_managed);
    params.save_path = "seed";
    auto source = seed.add_torrent(params);
    wait_for("seed not ready", [&]{ return source.status().is_seeding && seed.listen_port(); });

    lt::memory_size = 3 * size;
    params.storage = lt::memory_storage_constructor;
    params.save_path = "client";
    params.piece_priorities.assign(count, lt::dont_download);
    params.piece_priorities[0] = lt::default_priority;
    auto h = client.add_torrent(params);
    auto storage = static_cast<lt::memory_storage*>(h.get_storage_impl());
    if (!storage) throw std::runtime_error("missing memory storage");
    storage->set_torrent_handle(&h);
    auto connect = [&] {
        h.connect_peer(lt::tcp::endpoint(lt::address_v4::loopback(), seed.listen_port()));
    };
    lt::piece_index_t first{0};
    auto verify = [&] {
        std::vector<char> out(size);
        if (storage->read(out.data(), size, 0, 0) != size ||
            !std::equal(out.begin(), out.end(), data.begin()))
            throw std::runtime_error("piece 0 contents differ");
    };
    connect();
    wait_for("initial download failed", [&]{ return h.have_piece(first); });
    verify();

    // Keep piece 0 in the reader range until the other slots have filled.
    storage->update_reader_pieces({0});
    for (int i = 1; i < storage->buffer_size; ++i)
        h.piece_priority(lt::piece_index_t{i}, lt::default_priority);
    connect();
    wait_for("non-reader not evicted", [&]{
        for (int i = 1; i < storage->buffer_size; ++i)
            if (h.piece_priority(lt::piece_index_t{i}) == lt::dont_download) return true;
        return false;
    });
    if (!h.have_piece(first)) throw std::runtime_error("active reader evicted");
    storage->update_reader_pieces({});
    // With no active reader, piece 0 is now the oldest candidate.
    h.piece_priority(lt::piece_index_t{storage->buffer_size}, lt::default_priority);
    connect();
    wait_for("piece 0 not evicted", [&]{ return h.piece_priority(first) == lt::dont_download; });
    // A missing-buffer read would itself call sync_piece and mask a bug.
    wait_for("picker still has evicted piece 0", [&]{ return !h.have_piece(first); });
    h.piece_priority(first, lt::top_priority);
    connect();
    wait_for("piece 0 not downloaded again", [&]{ return h.have_piece(first); });
    verify();
    std::cout << "PASS local download, eviction and refill\n";
} catch (std::exception const& e) {
    std::cerr << "FAIL " << e.what() << '\n';
    return 1;
}
