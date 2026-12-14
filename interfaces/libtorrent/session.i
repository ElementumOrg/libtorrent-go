%{
#include <libtorrent/session.hpp>
%}

%extend libtorrent::session {
  libtorrent::session_handle* get_handle() {
    return self;
  }
}

// Overloads taking an rvalue reference move the Go owned argument (which Go keeps using): only wrap the const& ones
%ignore libtorrent::session::session(session_params&&);
%ignore libtorrent::session::session(session_params&&, session_flags_t const);
%ignore libtorrent::session::session(session_params&&, io_service&);
%ignore libtorrent::session::session(settings_pack&&);
%ignore libtorrent::session::session(settings_pack&&, session_flags_t const);
%ignore libtorrent::session::session(settings_pack&&, io_service&);
%ignore libtorrent::session::session(settings_pack&&, io_service&, session_flags_t const);
%ignore libtorrent::session::session(session&&);

%include <libtorrent/session.hpp>
