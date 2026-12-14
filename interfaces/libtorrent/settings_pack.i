%{
#include <libtorrent/settings_pack.hpp>
%}

%extend libtorrent::settings_pack {
  void set_bool(std::string const& name, bool val) {
    $self->set_bool(libtorrent::setting_by_name(name), val);
  };

  void set_int(std::string const& name, int val) {
    $self->set_int(libtorrent::setting_by_name(name), val);
  };

  void set_str(std::string const& name, std::string const& val) {
    $self->set_str(libtorrent::setting_by_name(name), val);
  };

  bool get_bool(std::string const& name) const { 
    return $self->get_bool(libtorrent::setting_by_name(name));
  }

  int get_int(std::string const& name) const { 
    return $self->get_int(libtorrent::setting_by_name(name));
  }

  // Same return type as get_str(int), so Go gets a string from the overloaded GetStr()
  std::string const& get_str(std::string const& name) const {
    return $self->get_str(libtorrent::setting_by_name(name));
  }

  // Sets the values set in other on top of this pack, like 1.1 min_memory_usage(pack) did with its preset
  // (1.2 presets are packs: settings.Merge(lt.MinMemoryUsage()))
  void merge(libtorrent::settings_pack const& other) {
    for (int i = libtorrent::settings_pack::string_type_base; i < libtorrent::settings_pack::max_string_setting_internal; ++i)
      if (other.has_val(i)) $self->set_str(i, other.get_str(i));
    for (int i = libtorrent::settings_pack::int_type_base; i < libtorrent::settings_pack::max_int_setting_internal; ++i)
      if (other.has_val(i)) $self->set_int(i, other.get_int(i));
    for (int i = libtorrent::settings_pack::bool_type_base; i < libtorrent::settings_pack::max_bool_setting_internal; ++i)
      if (other.has_val(i)) $self->set_bool(i, other.get_bool(i));
  }
}

%include <libtorrent/settings_pack.hpp>
