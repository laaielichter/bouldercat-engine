/**************************************************************************/
/*  bc_rays.h                                                             */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#pragma once

#include "core/templates/hash_map.h"
#include "core/templates/local_vector.h"
#include "servers/rendering/renderer_rd/shaders/effects/bc_rays.glsl.gen.h"
#include "servers/rendering/renderer_rd/storage_rd/mesh_storage.h"
#include "servers/rendering/renderer_rd/storage_rd/render_buffer_custom_data_rd.h"
#include "servers/rendering/renderer_rd/storage_rd/render_data_rd.h"
#include "servers/rendering/renderer_rd/storage_rd/render_scene_buffers_rd.h"

class RenderGeometryInstance;

namespace RendererRD {

// Ray tracing by the hardware of the card. Takes the place of SSAO, SSIL and SSR: an environment that has those turned on
// gets the same thing from rays, which also find what isn't in the picture. The results go into the same textures, so the
// scene shader doesn't know the difference.
//
// Every surface has a structure of its own to trace in, made once, or again after each change if it bends. Every frame
// a list of all that stands within reach is made of those. A ray that hits something which was in the last picture takes its
// color from there. Everything else is lit by the ray itself: sun, one lamp, sky, and a small copy of the material's picture.
class BcRays {
public:
	enum Kind { KIND_AO, KIND_LIGHT, KIND_REFLECTION, KINDS };

	// Something that rays can hit. The renderer fills this in, because only it knows its own instances.
	struct Surface {
		RID mesh;
		RID group; // A MultiMesh, or empty.
		RID mesh_instance;
		uint32_t surface = 0;
		RID material;
		Transform3D transform;
		bool cut_out = false; // Leaves, fences: its picture has holes.
	};

private:
	enum { MAX_LAMPS = 16, MAX_INSTANCES = 131072, TILE = 128, TILES = 256 };
	enum { STEP_TILE, STEP_TRACE, STEP_BLEND, STEP_SMOOTH, STEP_FINISH, STEP_FINISH_AO, STEP_REMEMBER, STEP_GUIDE, STEPS };

	BcRaysShaderRD shader;
	RID version;
	RID pipelines[STEPS];

	struct Structure {
		RID blas;
		uint64_t last_used = 0;
		uint64_t last_change = 0;
	};
	HashMap<RID, Structure> structures; // By the buffer with its corners.

	struct Look { // Of a material.
		Color color = Color(0.5, 0.5, 0.5);
		Color glow = Color(0, 0, 0);
		float roughness = 1.0;
		float metallic = 0.0;
		float hole = 0.5;
		Vector2 uv_scale = Vector2(1, 1);
		Vector2 uv_offset;
		RID picture;
		int tile = -1;
		uint64_t last_read = 0;
	};
	HashMap<RID, Look> looks;
	HashMap<RID, int> tile_of; // By texture.
	RID tiles;
	int tiles_used = 0;

	// Same layouts as in bc_rays.glsl.
	struct Thing {
		float color[4];
		float glow[4];
		float uv[4];
		uint64_t vertices;
		uint64_t indices;
		uint64_t attributes;
		uint32_t flags;
		int32_t tile;
		uint32_t vertex_stride;
		uint32_t attribute_stride;
		uint32_t uv_offset;
		uint32_t normals;
		uint32_t normal_stride;
		float hole; // Alpha below this is a hole.
		uint32_t pad[2];
	};
	static_assert(sizeof(Thing) == 112);
	struct Lamp {
		float place[4];
		float color[4];
		float direction[4];
		float more[4];
	};
	struct Frame {
		float to_view[16];
		float to_world[16];
		float to_screen[16];
		float to_last_screen[16];
		float to_last_view[16];
		float to_sky[16];
		float sun_direction[4];
		float sun_color[4];
		float ambient[4];
		int32_t size[2];
		uint32_t number;
		uint32_t lamps;
		float reach;
		float ao_radius;
		float sky_border;
		float sky_lod;
		uint32_t has_last_frame;
		uint32_t has_motion;
		float pixel;
		uint32_t pad;
		Lamp lamp[MAX_LAMPS];
	};
	struct Constants {
		int32_t kind;
		int32_t stride;
		float strength;
		float power;
	};

	// What a view remembers of its last frame. The textures are in its render buffers.
	class ViewData : public RenderBufferCustomDataRD {
		GDCLASS(ViewData, RenderBufferCustomDataRD);

	public:
		Projection projection;
		Transform3D camera;
		uint64_t frame = 0;
		uint64_t done[KINDS] = {};
		uint32_t turn = 0;
		RID constants;

		virtual void configure(RenderSceneBuffersRD *p_buffers) override { frame = 0; }
		virtual void free_data() override;
		~ViewData() { free_data(); }
	};

	LocalVector<Surface> surfaces;
	LocalVector<RD::AccelerationStructureInstance> instances;
	LocalVector<Thing> things;
	RID things_buffer;
	uint32_t things_room = 0;
	RID tlas;
	uint32_t tlas_room = 0;
	bool can_trace_packed = false;
	bool sky_is_array = false;

	const Look &_look(RID p_material);
	int _tile(RID p_picture);
	RID _structure(const MeshStorage::BcRaySurface &p_surface, int &r_budget);
	bool _build(const Vector3 &p_camera);
	void _fill_lamps(const RenderDataRD *p_data, Frame &r_frame) const;
	void _step(int p_step, const Constants &p_constants, RID p_frame_set, RID p_set, const Size2i &p_size);

public:
	struct Request {
		RID environment;
		const RenderDataRD *data = nullptr;
		RID normals;
		RID radiance; // Picture of the sky, or empty.
		RID last_frame; // Empty if there is none.
		Color ambient;
		float sky_share = 0.0;
		Basis sky_orientation;
		float radius = 1.0;
		float strength[KINDS] = { 1.0, 1.0, 1.0 };
		float power = 1.0;
		RID result[KINDS]; // Empty: not wanted.
		bool for_dlss = false; // DLSS Ray Reconstruction takes out the noise, so leave it in and make the pictures it needs.
	};

	static bool possible(); // With this card and these settings. Can't change while the game runs.
	static bool active();
	static float reach();
	static bool guides_test(); // BOULDERCAT_GUIDES_TEST=1: as for DLSS, but on any card. Shows the noise.
	static BitField<RD::BufferCreationBits> mesh_flags(); // For the buffers of a mesh.

	LocalVector<Surface> &edit_surfaces() { return surfaces; }
	bool draw(const Request &p_request);
	RID get_guide_normals(const Ref<RenderSceneBuffersRD> &p_buffers) const; // Normal in the world and roughness.
	RID get_guide_distance(const Ref<RenderSceneBuffersRD> &p_buffers) const; // From the surface to what it mirrors, in meters.

	BcRays(bool p_sky_is_array);
	~BcRays();
};

} // namespace RendererRD
