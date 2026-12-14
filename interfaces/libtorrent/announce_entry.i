%{
#include <libtorrent/announce_entry.hpp>
%}

%include <libtorrent/announce_entry.hpp>

%template(stdVectorAnnounceEntry) std::vector<libtorrent::announce_entry>;
%ignore std::vector<libtorrent::announce_endpoint>::vector(size_type); // announce_endpoint has no default constructor
%template(stdVectorAnnounceEndpoint) std::vector<libtorrent::announce_endpoint>;
