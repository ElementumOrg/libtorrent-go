
#ifndef TORRENT_MEMORY_STORAGE_HPP_INCLUDED
#define TORRENT_MEMORY_STORAGE_HPP_INCLUDED

#include <math.h>
#include <memory>
#include <algorithm>
#include <iostream>

#include <boost/cstdint.hpp>
#include <boost/lexical_cast.hpp>
#include <boost/dynamic_bitset.hpp>
#include <boost/thread/mutex.hpp>

#include <libtorrent/error_code.hpp>
#include <libtorrent/bencode.hpp>
#include <libtorrent/storage.hpp>
#include <libtorrent/storage_defs.hpp>
#include <libtorrent/block_cache.hpp>
#include <libtorrent/fwd.hpp>
#include <libtorrent/file.hpp>
#include <libtorrent/entry.hpp>
#include <libtorrent/torrent_info.hpp>
#include <libtorrent/torrent_handle.hpp>
#include <libtorrent/torrent.hpp>
#include <libtorrent/aux_/session_interface.hpp>
#include <libtorrent/peer_connection.hpp>
#include <libtorrent/piece_picker.hpp>
#include <libtorrent/units.hpp>
#include <libtorrent/aux_/path.hpp>

typedef boost::dynamic_bitset<> Bitset;

using namespace libtorrent;

namespace libtorrent {
        boost::int64_t memory_size = 0;

        // std::chrono::milliseconds now() {
        //         return std::chrono::duration_cast< std::chrono::milliseconds >(
        //                 std::chrono::system_clock::now().time_since_epoch()
        //         );
        // }
        
        boost::posix_time::ptime now() {
                return boost::posix_time::microsec_clock::local_time();
        }

        struct memory_piece 
        {
        public:
                int index;
                int length;

                int size;
                int bi;
                bool is_completed;
                bool is_read;
                Bitset blocks; // blocks that the buffer holds

                memory_piece(int i, int length) : index(i), length(length), blocks((length + default_block_size - 1) / default_block_size) {
                        size = 0;
                        bi = -1;
                        is_completed = false;
                        is_read = false;
                };

                bool is_buffered() {
                        return bi != -1;
                };

                // A piece can get a new buffer after it lost the old one, so a buffer alone does not mean that the data is there
                bool holds(int offset, int size) {
                        if (!is_buffered()) return false;

                        int const end = std::min(offset + size, length);
                        for (int b = offset / default_block_size; b * default_block_size < end; b++) {
                                if (!blocks.test(b)) return false;
                        }
                        return true;
                }

                void reset() {
                        bi = -1;
                        is_completed = false;
                        is_read = false;
                        size = 0;
                        blocks.reset();

                        // if (is_logging) {
                        //         std::cerr << "INFO Freeing piece " << index << std::endl;
                        // };
                }
        };

#ifndef SWIG // Go needs no wrapper for it
        struct memory_buffer 
        {
        public:
                int index;
                int length;
                // Allocated when the first piece needs it, and never cleared: the blocks of the piece tell what is valid
                std::unique_ptr<char[]> buffer;

                int pi;
                bool is_used;
                boost::posix_time::ptime accessed;

                memory_buffer(int index, int length) : index(index), length(length) {
                        pi = -1;
                        is_used = false;
                };

                bool is_assigned() {
                        return pi != -1;
                };

                void reset() {
                        is_used = false;
                        pi = -1;
                        accessed = now();

                        // if (is_logging) {
                        //         std::cerr << "INFO Freeing buffer " << index << std::endl;
                        // };
                };
        };

#endif

        struct memory_storage : storage_interface
        {
        private:
                // Guards everything below. The network thread takes it too, so never call a torrent_handle while holding it:
                // most of its methods wait for the network thread.
                boost::mutex m_mutex;
                std::vector<memory_buffer> buffers;
        public:
                Bitset reader_pieces;
                Bitset reserved_pieces;

                std::string id;
                boost::int64_t capacity;

                int piece_count;
                boost::int64_t piece_length;
                std::vector<memory_piece> pieces;

                int buffer_size;
                int buffer_limit;
                int buffer_used;
                int buffer_reserved;

                libtorrent::torrent_handle m_handle;

                bool is_logging;
                bool is_initialized;
                bool is_reading;

                memory_storage(storage_params const& params) : storage_interface(params.files) {
                        piece_count = 0;
                        piece_length = 0;

                        buffer_size = 0;
                        buffer_limit = 0;
                        buffer_used = 0;
                        buffer_reserved = 0;

                        is_logging = false;
                        is_initialized = false;
                        is_reading = false;

                        capacity = memory_size;
                        piece_count = params.files.num_pieces();
                        piece_length = params.files.piece_length();

                        std::cerr << "INFO Init with mem size " << memory_size << ", Pieces: " << piece_count <<
                                ", Piece length: " << piece_length << std::endl;

                        for (int i = 0; i < piece_count; i++) {
                                pieces.push_back(memory_piece(i, params.files.piece_size(piece_index_t(i))));
                        }

                        // Using max possible buffers + 2
                        buffer_size = rint(ceil(capacity/piece_length) + 2);
                        if (buffer_size > piece_count) {
                                buffer_size = piece_count;
                        };
                        // One buffer stays free for the next piece, unless all pieces fit: nothing must be thrown out then
                        buffer_limit = buffer_size < piece_count ? buffer_size : piece_count + 1;
                        std::cerr << "INFO Using " << buffer_size << " buffers" << std::endl;

                        for (int i = 0; i < buffer_size; i++) {
                                buffers.push_back(memory_buffer(i, piece_length));
                        }

                        reader_pieces.resize(piece_count+10);
                        reserved_pieces.resize(piece_count+10);

                        is_initialized = true;
                };

                ~memory_storage() {};

                void initialize(storage_error& ec) override {}

                boost::int64_t get_memory_size() {
                        return capacity;
                }

                void set_memory_size(boost::int64_t s) {
                        boost::unique_lock<boost::mutex> scoped_lock(m_mutex);

                        if (s <= capacity) return;

                        capacity = s;

                        int prev_buffer_size = buffer_size;

                        // Using max possible buffers + 2
                        buffer_size = rint(ceil(capacity/piece_length) + 2);
                        if (buffer_size > piece_count) {
                                buffer_size = piece_count;
                        };
                        // One buffer stays free for the next piece, unless all pieces fit: nothing must be thrown out then
                        buffer_limit = buffer_size < piece_count ? buffer_size : piece_count + 1;
                        if (prev_buffer_size == buffer_size) {
                                std::cerr << "INFO Not increasing buffer due to same size (" << buffer_size << ")" << std::endl;
                                return;
                        };

                        std::cerr << "INFO Increasing buffer to " << buffer_size << " buffers" << std::endl;

                        for (int i = prev_buffer_size; i < buffer_size; i++) {
                                buffers.push_back(memory_buffer(i, piece_length));
                        }
                }

                // bool has_any_file() { 
                //         if (logging) {
                //                 std::cerr << "INFO has_any_file" << std::endl;
                //         };
                //         return false; 
                // }

                int read(char* read_buf, int size, int piece, int offset) {
                        if (!is_initialized) return 0;

                        boost::unique_lock<boost::mutex> scoped_lock(m_mutex);
                        is_reading = true;

                        if (is_logging) {
                                printf("Read start: %d, off: %d, size: %d \n", piece, offset, size);
                        };

                        if (!pieces[piece].is_buffered()) {
                                if (is_logging) {
                                        std::cerr << "INFO nobuffer: " << piece << ", off: " << offset << std::endl;
                                };
                                scoped_lock.unlock();
                                sync_piece(piece);
                                return -1;
                        };
                        if (pieces[piece].size < pieces[piece].length) {
                                if (is_logging) {
                                        std::cerr << "INFO less: " << piece << ", off: " << offset << ", size: " << pieces[piece].size << ", length: " << pieces[piece].length << std::endl;
                                };
                                scoped_lock.unlock();
                                sync_piece(piece);
                                return -1;
                        };

                        int available = pieces[piece].length - offset;
                        if (available <= 0) return 0;
                        if (available > size) available = size;

                        if (is_logging) {
                                printf("       pre: %d, off: %d, size: %d, available: %d, sizeof: %d \n", piece, offset, size, available, int(sizeof(read_buf)));
                        };
                        memcpy(read_buf, &buffers[pieces[piece].bi].buffer[offset], available);

                        if (pieces[piece].is_completed && offset+available >= pieces[piece].size) {
                                pieces[piece].is_read = true;
                        };

                        buffers[pieces[piece].bi].accessed = now();

                        return size;
                };

                int readv(span<iovec_t const> bufs, piece_index_t const pi, int offset
                        , open_mode_t flags, storage_error& ec) override
                {
                        int const piece = static_cast<int>(pi);
                        if (!is_initialized) return 0;

                        if (is_logging) {
                                std::cerr << "INFO readv in  p: " << piece << ", off: " << offset << std::endl;
                        };

                        boost::unique_lock<boost::mutex> scoped_lock(m_mutex);

                        if (!pieces[piece].holds(offset, bufs_size(bufs))) {
                                if (is_logging) {
                                        std::cerr << "INFO noreadbuffer: " << piece << std::endl;
                                };

                                scoped_lock.unlock();
                                sync_piece(piece);

                                // libtorrent ignores this error, while missing data fails the hash check and bans the peers that sent the piece
                                ec.ec = boost::asio::error::operation_aborted;
                                ec.operation = operation_t::file_read;
                                return -1;
                        };

                        int file_offset = offset;
                        int n = 0; 
                        for (auto const& b : bufs)
                        {
                                int const to_copy = std::min(std::size_t(pieces[piece].length) - file_offset, std::size_t(b.size()));
				memcpy(b.data(), &buffers[pieces[piece].bi].buffer[file_offset], to_copy);
                                file_offset += to_copy;
				n += to_copy;

				// memcpy(bufs[i].iov_base, &b.buffer[file_offset], bufs[i].iov_len);
                                // file_offset += bufs[i].iov_len;
				// n += bufs[i].iov_len;
                        };

                        if (is_logging) {
                                int size = bufs_size(bufs);
                                std::cerr << "INFO readv out p: " << piece << ", pl: " << pieces[piece].length 
                                        << ", bufs: " << bufs.size() << "/" << bufs[0].size()
                                        << ", off: " << offset 
                                        << ", bs: " << buffers[pieces[piece].bi].length << ", res: " << size << "=" << n << std::endl;
                        };

                        if (pieces[piece].is_completed && offset+n >= pieces[piece].size) {
                                pieces[piece].is_read = true;
                        };

                        buffers[pieces[piece].bi].accessed = now();

                        return n;
                };

                int writev(span<iovec_t const> bufs, piece_index_t const pi, int offset
                        , open_mode_t flags, storage_error& ec) override
                {
                        int const piece = static_cast<int>(pi);
                        if (is_logging) {
                                std::cerr << "INFO writev in  p: " << piece << ", off: " << offset << ", bufs: " << bufs_size(bufs) << std::endl;
                        };

                        if (!is_initialized) return 0;

                        boost::unique_lock<boost::mutex> scoped_lock(m_mutex);

                        // Asking for the priority waits for the network thread, so do it only when the piece needs a buffer
                        bool is_wanted = true;
                        if (is_reading && !pieces[piece].is_buffered()) {
                                scoped_lock.unlock();
                                is_wanted = is_readered(piece);
                                scoped_lock.lock();
                        }

                        if (!get_write_buffer(&pieces[piece], is_wanted)) {
                                if (is_logging) {
                                        std::cerr << "INFO nowritebuffer: " << piece << std::endl;
                                };
                                scoped_lock.unlock();

                                // Not an error for libtorrent: it could have checked the hash already, and would count the piece as passed forever
                                sync_piece(piece);
                                return bufs_size(bufs);
                        };

                        int size = bufs_size(bufs);

                        int file_offset = offset;
                        int n = 0;
                        for (auto const& b : bufs)
                        {
                                int const to_copy = std::min(std::size_t(pieces[piece].length) - file_offset, std::size_t(b.size()));
                                std::memcpy(&buffers[pieces[piece].bi].buffer[file_offset], b.data(), to_copy);

                                file_offset += to_copy;
                                n += to_copy;
                        };

                        if (is_logging) {
                                std::cerr << "INFO writev out p: " << piece << ", pl: " << pieces[piece].length 
                                        << ", bufs: " << bufs.size() << " / " << bufs[0].size()
                                        << ", req: " << size << ", off: " << offset 
                                        << ", bs: " << buffers[pieces[piece].bi].length << ", res: " << size << "=" << n << std::endl;
                        }; 

                        // Blocks come one by one, and a piece that failed its hash check is written again
                        for (int b = offset / default_block_size; b * default_block_size < offset + n; b++) {
                                if (pieces[piece].blocks.test(b)) continue;

                                pieces[piece].blocks.set(b);
                                pieces[piece].size += std::min(int(default_block_size), pieces[piece].length - b * default_block_size);
                        }
                        buffers[pieces[piece].bi].accessed = now();

                        bool const is_full = buffer_used >= buffer_limit;
                        scoped_lock.unlock();

                        if (is_full) {
                                trim(piece);
                        }

                        return n;
                };

                void rename_file(file_index_t index, std::string const& new_filename
                        , storage_error& ec) override {}

                status_t move_storage(std::string const& save_path
                        , move_flags_t flags, storage_error& ec) override
                {
                        return status_t::no_error;
                }

                bool verify_resume_data(add_torrent_params const& rd
                        , aux::vector<std::string, file_index_t> const& links
                        , storage_error& ec) override
                {
                        return false;
                }

                void release_files(storage_error& ec) override {}

                void delete_files(remove_flags_t options, storage_error& ec) override {}

                bool has_any_file(storage_error& ec) override
                {
                        return false;
                }

                void set_file_priority(aux::vector<download_priority_t, file_index_t>& prio
                        , storage_error& ec) override {}

                void set_torrent_handle(libtorrent::torrent_handle* h) {
                        boost::unique_lock<boost::mutex> scoped_lock(m_mutex);
                        m_handle = *h;
                }

        private:
                // Assigns a buffer to a piece that has none. m_mutex must be locked
                bool get_write_buffer(memory_piece *p, bool is_wanted) {
                        if (p->is_buffered()) return true;

                        // Check if piece is not in reader ranges and avoid allocation
                        if (is_reading && !is_wanted) return false;

                        for (int i = 0; i < buffer_size; i++) {
                                if (buffers[i].is_used) {
                                        continue;
                                };

                                if (!buffers[i].buffer) buffers[i].buffer.reset(new (std::nothrow) char[buffers[i].length]);
                                if (!buffers[i].buffer) {
                                        // Go on with the buffers that are there: trim frees one for the next piece
                                        buffer_limit = buffer_used;
                                        return false;
                                };

                                if (is_logging) {
                                        std::cerr << "INFO Setting buffer " << buffers[i].index << " to piece " << p->index << std::endl;
                                };

                                buffers[i].is_used = true;
                                buffers[i].pi = p->index;
                                buffers[i].accessed = now();

                                // buffers[i].buffer.clear();
                                // buffers[i].buffer.resize(p->length);

                                p->bi = buffers[i].index;

                                // If we are placing permanent buffer entry - we should reduce the limit,
                                // to propely check for the usage.
                                if (reserved_pieces.test(p->index)) {
                                        buffer_limit--;
                                } else {
                                        buffer_used++;
                                };

                                break;
                        }

                        return p->is_buffered();
                };

                void trim(int pi) {
                        libtorrent::torrent_handle const h = handle();
                        std::vector<download_priority_t> priorities;
                        if (h.is_valid()) priorities = h.get_piece_priorities();

                        std::vector<std::pair<int, bool>> removed;
                        boost::unique_lock<boost::mutex> scoped_lock(m_mutex);

                        while (capacity >= 0 && buffer_used >= buffer_limit) {
                                if (is_logging) {
                                        std::cerr << "INFO Trimming " << buffer_used << " to " << buffer_limit << " with reserved " << buffer_reserved << ", " << get_buffer_info() << std::endl;
                                };

                                // Pieces that no reader wants go first, then the least recently used ones
                                int bi = find_last_buffer(pi, &priorities);
                                bool const is_wanted = bi == -1;
                                if (is_wanted) bi = find_last_buffer(pi, nullptr);
                                if (bi == -1) break;

                                if (is_logging) {
                                        std::cerr << "INFO Removing piece: " << buffers[bi].pi << ", buffer:" << bi << std::endl;
                                };
                                removed.push_back(std::make_pair(buffers[bi].pi, is_wanted));
                                remove_piece(bi);
                        }

                        scoped_lock.unlock();
                        for (auto const& r : removed) sync_piece(r.first, r.second);
                };

                std::string get_buffer_info() {
                        std::string result = "";
                        
                        for (int i = 0; i < buffers.size(); i++) 
                        {
                                if (!result.empty()) result += " ";

                                // result += std::to_string(it->index) + ":" + std::to_string(it->pi);
                                result += boost::lexical_cast<std::string>(buffers[i].index) + ":" + boost::lexical_cast<std::string>(buffers[i].pi);
                        };

                        return result;
                };

                // With priorities, looks only for pieces that are not wanted. m_mutex must be locked
                int find_last_buffer(int pi, std::vector<download_priority_t> const* priorities) {
                        int bi = -1;
                        boost::posix_time::ptime minTime = now();

                        for (int i = 0; i < buffers.size(); i++) 
                        {
                                if (buffers[i].is_used && buffers[i].is_assigned() 
                                        && !is_reserved(buffers[i].pi) 
                                        && buffers[i].pi != pi
                                        && (!priorities || (buffers[i].pi < int(priorities->size()) && (*priorities)[buffers[i].pi] == dont_download))
                                        && buffers[i].accessed < minTime) {
                                        bi = buffers[i].index;
                                        minTime = buffers[i].accessed;
                                };
                        };

                        return bi;
                }

                // m_mutex must be locked. Call sync_piece after unlocking it
                void remove_piece(int bi) {
                        int pi = buffers[bi].pi;

                        buffers[bi].reset();
                        buffer_used--;

                        if (pi != -1 && pi < piece_count) {
                                pieces[pi].reset();
                        }
                }

                // Makes libtorrent forget a piece that it has, or has blocks of, but the storage does not hold anymore.
                // With -1 it only checks that the torrent goes on downloading.
                // With is_disabled the piece is not downloaded again until its priority is set: there is no memory for it.
                // The piece picker belongs to the network thread, while this is called by disk threads and by the reader.
                void sync_piece(int pi, bool is_disabled = false) {
                        std::shared_ptr<libtorrent::torrent> t = handle().native_handle();
                        if (!t) return;

                        std::weak_ptr<libtorrent::torrent> wt = t;
                        std::weak_ptr<storage_interface> ws = shared_from_this();
                        t->session().get_io_service().post([wt, ws, pi, is_disabled] {
                                std::shared_ptr<libtorrent::torrent> t = wt.lock();
                                std::shared_ptr<storage_interface> s = ws.lock();
                                if (t && s) static_cast<memory_storage*>(s.get())->on_sync_piece(*t, pi, is_disabled);
                        });
                }

                // Runs on the network thread
                void on_sync_piece(libtorrent::torrent& t, int pi, bool is_disabled) {
                        if (t.is_aborted() || !t.has_picker() || !t.has_storage()) return;

                        // libtorrent counts a piece twice when it passed the hash check and gets priority 0 before it is written, as after
                        // a seek. The torrent can become finished by that with wanted pieces missing: it would not look for peers that have
                        // them, and has told the connected ones that it is not interested
                        if (t.state() == torrent_status::finished && !t.is_finished()) {
                                t.resume_download();
                                for (auto* p : t) static_cast<peer_connection*>(p)->update_interest();
                        }
                        if (pi < 0) return;

                        piece_index_t const index(pi);
                        piece_picker& picker = t.picker();
                        piece_picker::downloading_piece dp;
                        picker.piece_info(index, dp);

                        {
                                boost::unique_lock<boost::mutex> scoped_lock(m_mutex);
                                memory_piece& p = pieces[pi];
                                if (is_lost(picker, dp, p)) {
                                        // What is left of the piece is of no use
                                        if (p.is_buffered() && !is_reserved(pi)) {
                                                remove_piece(p.bi);
                                        } else {
                                                p.size = 0;
                                                p.blocks.reset();
                                        }
                                        picker.lock_piece(index);
                                } else if (dp.writing == 0 || p.blocks.all()) {
                                        return;
                                }
                        }

                        // Like torrent::piece_failed: disk threads can still hash the cached blocks of the piece, so it has to leave the cache
                        // before it is downloaded again. This also waits for the writes that are not reported yet: they would mark their
                        // blocks as finished after the piece is reset
                        std::weak_ptr<libtorrent::torrent> wt = t.shared_from_this();
                        std::weak_ptr<storage_interface> ws = shared_from_this();
                        t.session().disk_thread().async_clear_piece(t.storage(), index, [wt, ws, is_disabled](piece_index_t i) {
                                std::shared_ptr<libtorrent::torrent> t = wt.lock();
                                std::shared_ptr<storage_interface> s = ws.lock();
                                if (t && s) static_cast<memory_storage*>(s.get())->on_piece_cleared(*t, static_cast<int>(i), is_disabled);
                        });
                        t.session().deferred_submit_jobs();
                }

                // Runs on the network thread
                void on_piece_cleared(libtorrent::torrent& t, int pi, bool is_disabled) {
                        if (t.is_aborted() || !t.has_picker()) return;

                        piece_index_t const index(pi);
                        piece_picker& picker = t.picker();
                        piece_picker::downloading_piece dp;
                        picker.piece_info(index, dp);

                        {
                                boost::unique_lock<boost::mutex> scoped_lock(m_mutex);
                                if (!is_lost(picker, dp, pieces[pi])) return;

                                // Blocks that were requested before came in meanwhile
                                if (dp.writing > 0 || pieces[pi].blocks.any()) {
                                        scoped_lock.unlock();
                                        sync_piece(pi, is_disabled);
                                        return;
                                }
                        }

                        if (is_logging) {
                                std::cerr << "INFO Restoring piece: " << pi << std::endl;
                        };
                        download_priority_t const priority = picker.piece_priority(index);
                        t.reset_piece_deadline(index);
                        picker.set_piece_priority(index, dont_download);
                        picker.we_dont_have(index);

                        // Through the torrent, which starts to download again if it was finished
                        if (!is_disabled) t.set_piece_priority(index, priority);
                }

                // Whether libtorrent counts on blocks that the storage does not hold. m_mutex must be locked
                static bool is_lost(piece_picker const& picker, piece_picker::downloading_piece const& dp, memory_piece const& p) {
                        if (picker.have_piece(dp.index)) return !p.blocks.all();
                        if (dp.finished == 0) return false;

                        auto const info = picker.blocks_for_piece(dp);
                        for (int b = 0; b < int(p.blocks.size()); b++) {
                                if (info[b].state == piece_picker::block_info::state_finished && !p.blocks.test(b)) return true;
                        }
                        return false;
                }

                libtorrent::torrent_handle handle() {
                        boost::unique_lock<boost::mutex> scoped_lock(m_mutex);
                        return m_handle;
                }

        public:
                void enable_logging() {
                        is_logging = true;
                }

                void disable_logging() {
                        is_logging = false;
                }

                void update_reader_pieces(std::vector<int> pieces) {
                        if (!is_initialized) return;

                        boost::unique_lock<boost::mutex> scoped_lock(m_mutex);
                        reader_pieces.reset();
                        for (int i = 0; i < pieces.size(); i++) {
                                reader_pieces.set(pieces[i]);
                        };
                        scoped_lock.unlock();

                        // Called every second during playback
                        sync_piece(-1);
                };

                void update_reserved_pieces(std::vector<int> pieces) {
                        if (!is_initialized) return;

                        boost::unique_lock<boost::mutex> scoped_lock(m_mutex);
                        buffer_reserved = 0;
                        reserved_pieces.reset();
                        for (int i = 0; i < pieces.size(); i++) {
                                reserved_pieces.set(pieces[i]);
                                buffer_reserved++;
                        };
                };

                bool is_reserved(int index) {
                        if (!is_initialized) return false;

                        return reserved_pieces.test(index);
                };

                // Waits for the network thread
                bool is_readered(int index) {
                        if (!is_initialized) return false;

                        libtorrent::torrent_handle const h = handle();
                        if (!h.is_valid()) {
                                std::cerr << "INFO no handle" << std::endl;
                                return true;
                        }

                        return h.piece_priority(piece_index_t(index)) != dont_download;
                        // return reader_pieces.test(index);
                };
        };

        storage_interface* memory_storage_constructor(storage_params const& params, file_pool&)
        {
                return new memory_storage(params);
        };
}

#endif // TORRENT_MEMORY_STORAGE_HPP_INCLUDED
