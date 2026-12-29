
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

#include <libtorrent/aux_/session_interface.hpp>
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
                // A new allocation invalidates an outstanding eviction for this slot.
#ifndef SWIG
                std::shared_ptr<int> eviction;
#endif
                bool is_completed;
                bool is_read;

                memory_piece(int i, int length) : index(i), length(length) {
                        size = 0;
                        bi = -1;
                        is_completed = false;
                        is_read = false;
                };

                bool is_buffered() {
                        return bi != -1;
                };

                void reset() {
                        bi = -1;
                        is_completed = false;
                        is_read = false;
                        size = 0;

                        // if (is_logging) {
                        //         std::cerr << "INFO Freeing piece " << index << std::endl;
                        // };
                }
        };

        struct memory_buffer 
        {
        public:
                int index;
                int length;
                std::vector<char> buffer;

                int pi;
                bool is_used;
                boost::posix_time::ptime accessed;

                memory_buffer(int index, int length) : index(index), length(length) {
                        pi = -1;
                        is_used = false;

                        buffer.resize(length);
                };

                bool is_assigned() {
                        return pi != -1;
                };

                void reset() {
                        is_used = false;
                        pi = -1;
                        accessed = now();
                        std::fill(buffer.begin(), buffer.end(), '\0');

                        // if (is_logging) {
                        //         std::cerr << "INFO Freeing buffer " << index << std::endl;
                        // };
                };
        };

        struct memory_storage : storage_interface
        {
        private:
                boost::mutex m_mutex;
                boost::mutex r_mutex;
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
                std::vector<memory_buffer> buffers;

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
                        buffer_limit = buffer_size;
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
                        boost::unique_lock<boost::mutex> lock(m_mutex);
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
                        buffer_limit = buffer_size;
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
                        boost::unique_lock<boost::mutex> copy_lock(m_mutex);
                        is_reading = true;

                        if (is_logging) {
                                printf("Read start: %d, off: %d, size: %d \n", piece, offset, size);
                        };

                        if (!get_buffer_locked(&pieces[piece], false)) {
                                if (is_logging) {
                                        std::cerr << "INFO nobuffer: " << piece << ", off: " << offset << std::endl;
                                };
                                restore_piece(piece);
                                return -1;
                        };
                        if (pieces[piece].size < pieces[piece].length) {
                                if (is_logging) {
                                        std::cerr << "INFO less: " << piece << ", off: " << offset << ", size: " << pieces[piece].size << ", length: " << pieces[piece].length << std::endl;
                                };
                                restore_piece(piece);
                                return -1;
                        };

                        int available = buffers[pieces[piece].bi].buffer.size() - offset;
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
                        boost::unique_lock<boost::mutex> copy_lock(m_mutex);

                        if (is_logging) {
                                std::cerr << "INFO readv in  p: " << piece << ", off: " << offset << std::endl;
                        };

                        if (!get_buffer_locked(&pieces[piece], false)) {
                                if (is_logging) {
                                        std::cerr << "INFO noreadbuffer: " << piece << std::endl;
                                };
                                return 0;
                        };

                        int file_offset = offset;
                        int n = 0; 
                        for (auto const& b : bufs)
                        {
                                int const to_copy = std::min(buffers[pieces[piece].bi].buffer.size() - file_offset, std::size_t(b.size()));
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
                                        << ", bs: " << buffers[pieces[piece].bi].buffer.size() << ", res: " << size << "=" << n << std::endl;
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
                        boost::unique_lock<boost::mutex> copy_lock(m_mutex);

                        if (!get_buffer_locked(&pieces[piece], true)) {
                                if (is_logging) {
                                        std::cerr << "INFO nowritebuffer: " << piece << std::endl;
                                };
                                return 0;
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
                                        << ", bs: " << buffers[pieces[piece].bi].buffer.size() << ", res: " << size << "=" << n << std::endl;
                        }; 

                        pieces[piece].size += n;
                        buffers[pieces[piece].bi].accessed = now();

                        if (buffer_used >= buffer_limit) {
                                trim_locked(piece);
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
                        m_handle = *h;
                }

                bool get_read_buffer(memory_piece* p) {
                        return get_buffer(p, false);
                };

                bool get_write_buffer(memory_piece* p) {
                        return get_buffer(p, true);
                };

                bool get_buffer(memory_piece *p, bool is_write) {
                        boost::unique_lock<boost::mutex> lock(m_mutex);
                        return get_buffer_locked(p, is_write);
                }

                void trim(int pi) {
                        boost::unique_lock<boost::mutex> lock(m_mutex);
                        trim_locked(pi);
                }

                std::string get_buffer_info() {
                        boost::unique_lock<boost::mutex> lock(m_mutex);
                        return get_buffer_info_locked();
                }

                int find_last_buffer(int pi, bool check_read) {
                        boost::unique_lock<boost::mutex> lock(m_mutex);
                        return find_last_buffer_locked(pi, check_read);
                }

                void remove_piece(int bi) {
                        boost::unique_lock<boost::mutex> lock(m_mutex);
                        remove_piece_locked(bi);
                }

        private:
                // Caller holds m_mutex from lookup through copy and bookkeeping.
                bool get_buffer_locked(memory_piece* p, bool is_write) {
                        if (p->is_buffered()) return true;
                        if (!is_write) return false;

                        // Check if piece is not in reader ranges and avoid allocation
                        if (is_reading && !is_readered(p->index)) {
                                restore_piece(p->index);
                                return false;
                        }

                        for (int i = 0; i < buffer_size; i++) {
                                if (buffers[i].is_used) {
                                        continue;
                                };

                                if (is_logging) {
                                        std::cerr << "INFO Setting buffer " << buffers[i].index << " to piece " << p->index << std::endl;
                                };

                                std::atomic_store(&p->eviction, std::shared_ptr<int>{});
                                buffers[i].is_used = true;
                                buffers[i].pi = p->index;
                                buffers[i].accessed = now();

                                // buffers[i].buffer.clear();
                                // buffers[i].buffer.resize(p->length);

                                p->bi = buffers[i].index;

                                // If we are placing permanent buffer entry - we should reduce the limit,
                                // to propely check for the usage.
                                boost::unique_lock<boost::mutex> ranges(r_mutex);
                                if (reserved_pieces.test(p->index)) {
                                        buffer_limit--;
                                } else {
                                        buffer_used++;
                                };

                                break;
                        }

                        return p->is_buffered();
                };

                void trim_locked(int pi) {
                        if (capacity < 0 || buffer_used < buffer_limit) {
                                return;
                        };

                        while (buffer_used >= buffer_limit) {
                                if (is_logging) {
                                        std::cerr << "INFO Trimming " << buffer_used << " to " << buffer_limit << " with reserved " << buffer_reserved << ", " << get_buffer_info_locked() << std::endl;
                                };

                                {
                                        int bi = find_last_buffer_locked(pi, true);
                                        if (bi != -1) {
                                                if (is_logging) {
                                                        std::cerr << "INFO Removing non-read piece: " << buffers[bi].pi << ", buffer:" << bi << std::endl;
                                                };
                                                remove_piece_locked(bi);
                                                continue;
                                        }
                                }

                                int bi = find_last_buffer_locked(pi, false);
                                if (bi != -1) {
                                        if (is_logging) {
                                                std::cerr << "INFO Removing LRU piece: " << buffers[bi].pi << ", buffer:" << bi << std::endl;
                                        };
                                        remove_piece_locked(bi);
                                        continue;
                                }
                                // No eligible victim (all remaining buffers are reserved).
                                break;
                        }
                };

                std::string get_buffer_info_locked() {
                        std::string result = "";
                        
                        for (int i = 0; i < buffers.size(); i++) 
                        {
                                if (!result.empty()) result += " ";

                                // result += std::to_string(it->index) + ":" + std::to_string(it->pi);
                                result += boost::lexical_cast<std::string>(buffers[i].index) + ":" + boost::lexical_cast<std::string>(buffers[i].pi);
                        };

                        return result;
                };

                int find_last_buffer_locked(int pi, bool check_read) {
                        int bi = -1;
                        boost::posix_time::ptime minTime = now();
                        boost::unique_lock<boost::mutex> scoped_lock(r_mutex);

                        for (int i = 0; i < buffers.size(); i++) 
                        {
                                if (buffers[i].is_used && buffers[i].is_assigned() 
                                        && !is_reserved(buffers[i].pi) 
                                        && buffers[i].pi != pi
                                        && (!check_read || !reader_pieces.test(buffers[i].pi))
                                        && buffers[i].accessed < minTime) {
                                        bi = buffers[i].index;
                                        minTime = buffers[i].accessed;
                                };
                        };

                        return bi;
                }

                void remove_piece_locked(int bi) {
                        int pi = buffers[bi].pi;

                        buffers[bi].reset();
                        buffer_used--;
                        
                        if (pi != -1 && pi < piece_count) {
                                pieces[pi].reset();
                                restore_piece(pi);
                        }
                }
                
        public:
                void restore_piece(int pi) {
                        if (pi < 0 || pi >= piece_count) return;
                        auto tor = m_handle.native_handle();
                        if (!tor) return;

                        // Never mutate the picker on a disk or HTTP thread. Do not
                        // capture storage: a refill or teardown cancels this drop.
                        auto token = std::make_shared<int>(pi);
                        std::atomic_store(&pieces[pi].eviction, token);
                        std::weak_ptr<int> pending(token);
                        token.reset();
                        tor->session().get_io_service().post([tor, pending]() {
                                auto index = pending.lock();
                                if (!index || tor->is_aborted() || !tor->has_picker()) return;
                                piece_index_t const piece(*index);
                                tor->reset_piece_deadline(piece);
                                tor->picker().set_piece_priority(piece, dont_download);
                                tor->picker().we_dont_have(piece);
                        });
                }

                void enable_logging() {
                        is_logging = true;
                }

                void disable_logging() {
                        is_logging = false;
                }

                void update_reader_pieces(std::vector<int> pieces) {
                        if (!is_initialized) return;

                        boost::unique_lock<boost::mutex> scoped_lock(r_mutex);
                        reader_pieces.reset();
                        for (int i = 0; i < pieces.size(); i++) {
                                reader_pieces.set(pieces[i]);
                        };
                };

                void update_reserved_pieces(std::vector<int> pieces) {
                        if (!is_initialized) return;

                        boost::unique_lock<boost::mutex> scoped_lock(r_mutex);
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

                bool is_readered(int index) {
                        if (!is_initialized) return false;
                        
                        if (!m_handle.is_valid()) {
                                std::cerr << "INFO no handle" << std::endl;
                                return true;
                        }

                        return m_handle.piece_priority(piece_index_t(index)) != dont_download;
                        // return reader_pieces.test(index);
                };
        };

        storage_interface* memory_storage_constructor(storage_params const& params, file_pool&)
        {
                return new memory_storage(params);
        };
}

#endif // TORRENT_MEMORY_STORAGE_HPP_INCLUDED
