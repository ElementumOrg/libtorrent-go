%{
#include <libtorrent/bitfield.hpp>
%}

%extend libtorrent::bitfield {
    void const* bytes() const {
        return (void*)self->data();
    }
}

%ignore libtorrent::bitfield::bytes;
%ignore libtorrent::typed_bitfield::operator=;

%include <libtorrent/bitfield.hpp>

%template(PieceBitfield) libtorrent::typed_bitfield<libtorrent::piece_index_t>;
