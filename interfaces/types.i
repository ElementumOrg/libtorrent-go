// libtorrent 1.2 types, as Go sees them.

%{
#include <libtorrent/units.hpp>
#include <libtorrent/time.hpp>
#include <libtorrent/string_view.hpp>
#include <libtorrent/flags.hpp>
#include <libtorrent/download_priority.hpp>
#include <libtorrent/torrent_flags.hpp>
#include <libtorrent/aux_/vector.hpp>
#include <libtorrent/aux_/noexcept_movable.hpp>
%}

// Flags (flags::bitfield_flag<>) are uint64 in Go, combine them with | and pass them where a flag type is expected.
// SWIG sees a flag type by its name, or (class constants) by its template: both get the typemaps.
%define LT_FLAGS(NAME, UNDERLYING, TAG)
%apply unsigned long long { libtorrent::NAME, flags::bitfield_flag<UNDERLYING, TAG> };
%apply const unsigned long long & { libtorrent::NAME const &, flags::bitfield_flag<UNDERLYING, TAG> const & };
%typemap(in) libtorrent::NAME, flags::bitfield_flag<UNDERLYING, TAG>
%{ $1 = $1_ltype(static_cast<UNDERLYING>($input)); %}
%typemap(out) libtorrent::NAME, flags::bitfield_flag<UNDERLYING, TAG>
%{ $result = static_cast<unsigned long long>(static_cast<UNDERLYING>($1)); %}
%typemap(in) libtorrent::NAME const & ($*1_ltype temp), flags::bitfield_flag<UNDERLYING, TAG> const & ($*1_ltype temp)
%{ temp = $*1_ltype(static_cast<UNDERLYING>($input)); $1 = &temp; %}
%typemap(out) libtorrent::NAME const &, flags::bitfield_flag<UNDERLYING, TAG> const &
%{ $result = static_cast<unsigned long long>(static_cast<UNDERLYING>(*$1)); %}
%enddef

// Strong integer types (aux::strong_typedef<>, piece and file indexes, priorities) are int in Go.
%define LT_INT(TYPE)
%naturalvar TYPE;
%apply int { TYPE };
%typemap(in) TYPE %{ $1 = TYPE(static_cast<TYPE::underlying_type>($input)); %}
%typemap(out) TYPE %{ $result = static_cast<intgo>(static_cast<TYPE::underlying_type>($1)); %}
%apply const int & { TYPE const & };
%typemap(in) TYPE const & ($*1_ltype temp) %{ temp = TYPE(static_cast<TYPE::underlying_type>($input)); $1 = &temp; %}
%typemap(out) TYPE const & %{ $result = static_cast<intgo>(static_cast<TYPE::underlying_type>(*$1)); %}
%enddef

// Typedefs in headers SWIG does not read, the typemaps below need them in libtorrent
namespace libtorrent {
    class open_mode_t; class pex_flags_t; class remove_flags_t; class reopen_network_flags_t;
    class save_state_flags_t; class session_flags_t;
    namespace dht { class announce_flags_t; }
}
LT_FLAGS(add_piece_flags_t, std::uint8_t, add_piece_flags_tag)
LT_FLAGS(alert_category_t, std::uint32_t, alert_category_tag)
LT_FLAGS(dht::announce_flags_t, std::uint8_t, dht_announce_flag_tag)
LT_FLAGS(bandwidth_state_flags_t, std::uint8_t, bandwidth_state_flags_tag)
LT_FLAGS(create_flags_t, std::uint32_t, create_flags_tag)
LT_FLAGS(deadline_flags_t, std::uint8_t, deadline_flags_tag)
LT_FLAGS(file_flags_t, std::uint8_t, file_flags_tag)
LT_FLAGS(open_mode_t, std::uint32_t, open_mode_tag)
LT_FLAGS(pause_flags_t, std::uint8_t, pause_flags_tag)
LT_FLAGS(peer_flags_t, std::uint32_t, peer_flags_tag)
LT_FLAGS(peer_source_flags_t, std::uint8_t, peer_source_flags_tag)
LT_FLAGS(pex_flags_t, std::uint8_t, pex_flags_tag)
LT_FLAGS(reannounce_flags_t, std::uint8_t, reannounce_flags_tag)
LT_FLAGS(remove_flags_t, std::uint8_t, remove_flags_tag)
LT_FLAGS(reopen_network_flags_t, std::uint8_t, reopen_network_flags_tag)
LT_FLAGS(resume_data_flags_t, std::uint8_t, resume_data_flags_tag)
LT_FLAGS(save_state_flags_t, std::uint32_t, save_state_flags_tag)
LT_FLAGS(session_flags_t, std::uint8_t, session_flags_tag)
LT_FLAGS(status_flags_t, std::uint32_t, status_flags_tag)
LT_FLAGS(torrent_flags_t, std::uint64_t, torrent_flags_tag)

LT_INT(libtorrent::disconnect_severity_t)
LT_INT(libtorrent::download_priority_t)
LT_INT(libtorrent::file_index_t)
LT_INT(libtorrent::peer_class_t)
LT_INT(libtorrent::piece_index_t)
LT_INT(libtorrent::port_mapping_t)
LT_INT(libtorrent::queue_position_t)
LT_INT(libtorrent::storage_index_t)
// Their typedefs are in headers SWIG does not read: declare the names in libtorrent, so the typemaps above match
// (after the typemaps: %naturalvar only applies to types declared after it)
namespace libtorrent {
    class disconnect_severity_t; class download_priority_t; class file_index_t; class peer_class_t;
    class piece_index_t; class port_mapping_t; class queue_position_t; class storage_index_t;
}

// The container libtorrent wraps std::vector members in: SWIG only needs to know it is a vector
namespace libtorrent { namespace aux {
    template <typename T> struct noexcept_movable : T {};
}}

// alert_category:: constants are the same as the alert:: ones (AlertErrorNotification, ...), which Go already has
%rename("$ignore", regextarget=1, fullname=1) "^libtorrent::alert_category::";

%rename(TorrentFlagsSeedMode) libtorrent::torrent_flags::seed_mode;
%rename(TorrentFlagsUploadMode) libtorrent::torrent_flags::upload_mode;
%rename(TorrentFlagsShareMode) libtorrent::torrent_flags::share_mode;
%rename(TorrentFlagsApplyIpFilter) libtorrent::torrent_flags::apply_ip_filter;
%rename(TorrentFlagsPaused) libtorrent::torrent_flags::paused;
%rename(TorrentFlagsAutoManaged) libtorrent::torrent_flags::auto_managed;
%rename(TorrentFlagsDuplicateIsError) libtorrent::torrent_flags::duplicate_is_error;
%rename(TorrentFlagsUpdateSubscribe) libtorrent::torrent_flags::update_subscribe;
%rename(TorrentFlagsSuperSeeding) libtorrent::torrent_flags::super_seeding;
%rename(TorrentFlagsSequentialDownload) libtorrent::torrent_flags::sequential_download;
%rename(TorrentFlagsStopWhenReady) libtorrent::torrent_flags::stop_when_ready;
%rename(TorrentFlagsOverrideTrackers) libtorrent::torrent_flags::override_trackers;
%rename(TorrentFlagsOverrideWebSeeds) libtorrent::torrent_flags::override_web_seeds;
%rename(TorrentFlagsNeedSaveResume) libtorrent::torrent_flags::need_save_resume;
%rename(TorrentFlagsDisableDht) libtorrent::torrent_flags::disable_dht;
%rename(TorrentFlagsDisableLsd) libtorrent::torrent_flags::disable_lsd;
%rename(TorrentFlagsDisablePex) libtorrent::torrent_flags::disable_pex;
%rename(TorrentFlagsNoVerifyFiles) libtorrent::torrent_flags::no_verify_files;
%rename(TorrentFlagsAll) libtorrent::torrent_flags::all;
%rename(TorrentFlagsDefaultFlags) libtorrent::torrent_flags::default_flags;

// string_view is a Go string
%naturalvar libtorrent::string_view;
namespace libtorrent { class string_view; }
%typemap(gotype) libtorrent::string_view, libtorrent::string_view const & "string"
%typemap(in) libtorrent::string_view %{ $1 = libtorrent::string_view($input.p, $input.n); %}
%typemap(in) libtorrent::string_view const & ($*1_ltype temp) %{ temp = libtorrent::string_view($input.p, $input.n); $1 = &temp; %}
%typemap(out, fragment="AllocateString") libtorrent::string_view %{ $result = Swig_AllocateString($1.data(), $1.size()); %}
%typemap(out, fragment="AllocateString") libtorrent::string_view const & %{ $result = Swig_AllocateString($1->data(), $1->size()); %}
%typemap(goout, fragment="CopyString") libtorrent::string_view, libtorrent::string_view const & %{ $result = swigCopyString($1) %}

// Durations in seconds (torrent_status::active_duration, ...) are int64 in Go
%naturalvar libtorrent::seconds;
namespace libtorrent { class seconds; }
%apply long long { libtorrent::seconds };
%apply const long long & { libtorrent::seconds const & };
%typemap(in) libtorrent::seconds %{ $1 = libtorrent::seconds($input); %}
%typemap(out) libtorrent::seconds %{ $result = $1.count(); %}
%typemap(in) libtorrent::seconds const & ($*1_ltype temp) %{ temp = libtorrent::seconds($input); $1 = &temp; %}
%typemap(out) libtorrent::seconds const & %{ $result = $1->count(); %}

%include <libtorrent/torrent_flags.hpp>

%template(StdVectorDownloadPriority) std::vector<libtorrent::download_priority_t>;
%template(NoexceptMovableStdVectorString) libtorrent::aux::noexcept_movable<std::vector<std::string>>;
