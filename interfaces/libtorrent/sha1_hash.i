%{
#include <libtorrent/sha1_hash.hpp>
%}

// SWIG cannot parse sha1_hash.hpp (it has "static digest32 (max)()"), so only the used part is declared here
namespace libtorrent {
    class sha1_hash {
    public:
        sha1_hash();
        explicit sha1_hash(std::string const& s);
        void clear();
        bool is_all_zeros() const;
        std::string to_string() const;
        bool operator==(sha1_hash const& n) const;
        bool operator!=(sha1_hash const& n) const;
        bool operator<(sha1_hash const& n) const;
    };
}
