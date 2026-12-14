%{
#include <libtorrent/alert_types.hpp>
#include <libtorrent/read_resume_data.hpp>
#include <libtorrent/write_resume_data.hpp>
%}

%ignore libtorrent::save_resume_data_alert::resume_data;

%extend libtorrent::save_resume_data_alert {
    entry ResumeData() const {
        return libtorrent::write_resume_data(self->params);
    }
}

%include <libtorrent/alert_types.hpp>
