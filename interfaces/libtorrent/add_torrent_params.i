%{
#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/read_resume_data.hpp>
%}

%ignore libtorrent::add_torrent_params::ti;
%ignore libtorrent::add_torrent_params::file_priorities; // set with set_file_priorities()

%extend libtorrent::add_torrent_params {
	const libtorrent::torrent_info* get_torrent_info() {
		return self->ti.get();
	}

	void set_torrent_info(libtorrent::torrent_info torrent_info) {
		self->ti = std::make_shared<libtorrent::torrent_info>(torrent_info);
	}

	// 1.1 compatible resume data loading: what the caller already set (save path, storage, torrent info) is kept,
	// invalid resume data is ignored like 1.1 did.
	void set_resume_data(std::vector<char> const& data) {
		libtorrent::error_code ec;
		libtorrent::add_torrent_params rd = libtorrent::read_resume_data(
			libtorrent::span<char const>(data.data(), static_cast<std::ptrdiff_t>(data.size())), ec);
		if (ec) return;
		if (!rd.ti) rd.ti = self->ti;
		rd.save_path = self->save_path;
		rd.storage = self->storage;
		*self = std::move(rd);
	}

	void set_file_priorities(std::vector<libtorrent::download_priority_t> const& priorities) {
		self->file_priorities = priorities;
	}

	void set_memory_storage(std::int64_t size) {
		libtorrent::memory_size = size;
		self->storage = libtorrent::memory_storage_constructor;
	}
}

%include <libtorrent/add_torrent_params.hpp>
