%{
#include <libtorrent/session_handle.hpp>
%}

%ignore libtorrent::session_handle::add_extension;
%ignore libtorrent::session_handle::dht_put_item;
%ignore libtorrent::session_handle::pop_alerts;
// Overloads taking an rvalue reference move the Go owned argument (which Go keeps using): only wrap the const& ones
%ignore libtorrent::session_handle::add_torrent(add_torrent_params&&);
%ignore libtorrent::session_handle::add_torrent(add_torrent_params&&, error_code&);
%ignore libtorrent::session_handle::async_add_torrent(add_torrent_params&&);
%ignore libtorrent::session_handle::apply_settings(settings_pack&&);

%extend libtorrent::session_handle {
  std::vector<libtorrent::alert*> PopAlerts() {
    std::vector<libtorrent::alert*> alerts;
    self->pop_alerts(&alerts);
    return alerts;
  }
}

%include <libtorrent/session_handle.hpp>
