/**************************************************************************/
/*  bc_switch.cpp                                                         */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_switch.h"

#include "core/os/os.h"
#include "core/templates/local_vector.h"

#include <cstdio>

// One of the lines in bouldercat.cfg.
struct BcSetting {
	String name;
	bool state = false;
};

static bool _parse_state(const String &p_value, bool &r_state) {
	const String value = p_value.strip_edges().to_lower();
	if (value == "off" || value == "0" || value == "false") {
		r_state = false;
	} else if (value == "on" || value == "1" || value == "true") {
		r_state = true;
	} else {
		return false;
	}
	return true;
}

// Not with FileAccess: the first switch is read before StringName is ready, and creating a FileAccess at that point
// would register the whole class without names.
static LocalVector<BcSetting> _read_file() {
	LocalVector<BcSetting> settings;
	const String path = OS::get_singleton()->get_executable_path().get_base_dir().path_join("bouldercat.cfg");
#ifdef WINDOWS_ENABLED
	FILE *file = _wfopen((const wchar_t *)path.utf16().get_data(), L"rb");
#else
	FILE *file = fopen(path.utf8().get_data(), "rb");
#endif
	if (file == nullptr) {
		return settings;
	}
	LocalVector<char> text;
	text.resize(65536);
	const size_t length = fread(text.ptr(), 1, text.size(), file);
	fclose(file);

	const Vector<String> lines = String::utf8(text.ptr(), int(length)).split("\n");
	for (const String &full_line : lines) {
		const String line = full_line.get_slice("#", 0).strip_edges();
		if (line.is_empty()) {
			continue;
		}
		BcSetting setting;
		setting.name = line.get_slice("=", 0).strip_edges().to_lower();
		if (line.get_slice_count("=") != 2 || !_parse_state(line.get_slice("=", 1), setting.state)) {
			fprintf(stderr, "bouldercat.cfg: expected \"name=on\" or \"name=off\", found \"%s\"\n", line.utf8().get_data());
			continue;
		}
		settings.push_back(setting);
	}
	return settings;
}

static bool _read_environment(const char *p_name, bool &r_state) {
	const String value = OS::get_singleton()->get_environment("BOULDERCAT_" + String(p_name).to_upper());
	return !value.is_empty() && _parse_state(value, r_state);
}

void BcSwitch::_read() {
	loaded_once = true;
	state = default_value;

	if (_read_environment(name, state)) {
		return;
	}

	static const LocalVector<BcSetting> settings = _read_file();
	for (const BcSetting &setting : settings) {
		if (setting.name == name) {
			state = setting.state; // The last line wins.
		}
	}
}

void BcSwitch::refresh() {
	static const bool live = OS::get_singleton()->get_environment("BOULDERCAT_LIVE") == "1";
	if (!loaded_once) {
		_read();
	} else if (live) {
		_read_environment(name, state);
	}
}
