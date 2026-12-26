/**************************************************************************/
/*  bc_pipeline_file.h                                                    */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "core/string/ustring.h"
#include "core/templates/vector.h"

// The file with ready-made shaders of the GPU (user://vulkan/pipelines.*.cache) can be over 1 GB for a large game.
//
// Godot reads and checks it at startup on the main thread, keeps a second copy in memory after that, and locks
// everything while saving during play until the whole file has been copied. Here reading and checking happens on its own
// thread while the GPU is being started, the second copy goes away at once, and saving happens without a lock.
//
// Switch "pipeline_file_async".
class BcPipelineFile {
public:
	static bool enabled();
	// Is the file of any use to this GPU? p_gpu may also be the file name, which contains the GPU.
	static bool needed(const String &p_gpu);

	// Start reading. p_header is the number of bytes before the data itself, which isn't part of the checksum.
	static void begin(uint64_t p_header);
	// Waits for the reading. Returns false if there is nothing, or another file.
	static bool take(const String &p_path, Vector<uint8_t> &r_data);
	// The checksum of what take() returned, if it's about exactly that data.
	static bool checksum(const uint8_t *p_begin, uint64_t p_length, uint32_t &r_checksum);
	static void generous_on();
};
