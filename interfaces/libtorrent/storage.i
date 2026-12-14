%{
#include <libtorrent/storage.hpp>
%}

%ignore libtorrent::storage_interface::m_settings; // std::atomic, cannot be assigned

%include <libtorrent/storage.hpp>
