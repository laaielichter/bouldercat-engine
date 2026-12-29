/**************************************************************************/
/*  bc_rays.cpp                                                           */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_rays.h"

#include "core/config/bc_switch.h"
#include "core/config/project_settings.h"
#include "core/os/os.h"
#include "servers/rendering/bc_rays_script.h"
#include "servers/rendering/renderer_rd/renderer_scene_render_rd.h"
#include "servers/rendering/renderer_rd/storage_rd/light_storage.h"
#include "servers/rendering/renderer_rd/storage_rd/material_storage.h"
#include "servers/rendering/renderer_rd/storage_rd/texture_storage.h"
#include "servers/rendering/renderer_rd/uniform_set_cache_rd.h"
#include "servers/rendering/rendering_server_globals.h"

using namespace RendererRD;

#define RB_SCOPE_BC_RAYS SNAME("bc_rays")

static const uint32_t THING_INDEX_16 = 1;
static const uint32_t THING_INDEX_32 = 2;
static const uint32_t THING_PACKED = 4;
static const uint32_t THING_UV = 8;
static const uint32_t THING_NORMAL = 16;
static const uint32_t THING_BENDS = 32;
static const uint32_t THING_CUT_OUT = 64;

static bool _rays_possible() {
	const bool wanted = BcSwitch("rays", GLOBAL_GET("rendering/ray_tracing/enabled")).enabled();
	BouldercatRays::State &state = BouldercatRays::state;
	RD *rd = RD::get_singleton();
	if (!wanted) {
		state.message = "Off. Turn on the project setting rendering/ray_tracing/enabled and start again.";
	} else if (!rd || OS::get_singleton()->get_current_rendering_driver_name() != "vulkan" || OS::get_singleton()->get_current_rendering_method() != "forward_plus") {
		state.message = "Ray tracing needs the Forward+ renderer with Vulkan.";
	} else if (!rd->has_feature(RD::SUPPORTS_RAY_QUERY) || !rd->has_feature(RD::SUPPORTS_BUFFER_DEVICE_ADDRESS)) {
		state.message = "This graphics card or its driver has no ray queries. SSAO, SSIL and SSR work as usual.";
	} else {
		state.ready = true;
		state.message = "Ready.";
	}
	return state.ready;
}

bool BcRays::possible() {
	static const bool result = _rays_possible();
	return result;
}

bool BcRays::active() {
	return possible() && BouldercatRays::state.on;
}

float BcRays::reach() {
	return MAX(1.0f, float(GLOBAL_GET_CACHED(float, "rendering/ray_tracing/reach")));
}

BitField<RD::BufferCreationBits> BcRays::mesh_flags() {
	BitField<RD::BufferCreationBits> flags = 0;
	if (possible()) {
		flags.set_flag(RD::BUFFER_CREATION_DEVICE_ADDRESS_BIT);
		flags.set_flag(RD::BUFFER_CREATION_ACCELERATION_STRUCTURE_BUILD_INPUT_READ_ONLY_BIT);
	}
	return flags;
}

void BcRays::ViewData::free_data() {
	if (constants.is_valid()) {
		RD::get_singleton()->free_rid(constants);
		constants = RID();
	}
	frame = 0;
}

static void _store(const Color &p_from, float *r_to) {
	r_to[0] = p_from.r;
	r_to[1] = p_from.g;
	r_to[2] = p_from.b;
	r_to[3] = p_from.a;
}

static void _store(const Vector3 &p_from, float *r_to) {
	r_to[0] = p_from.x;
	r_to[1] = p_from.y;
	r_to[2] = p_from.z;
}

int BcRays::_tile(RID p_picture) {
	if (const int *known = tile_of.getptr(p_picture)) {
		return *known;
	}
	const RID source = TextureStorage::get_singleton()->texture_get_rd_texture(p_picture, true);
	if (source.is_null() || tiles_used >= TILES) {
		return -1; // Then the color of the material does it alone.
	}
	const RD::TextureFormat format = RD::get_singleton()->texture_get_format(source);
	if (format.texture_type != RD::TEXTURE_TYPE_2D) {
		return -1;
	}
	const int tile = tiles_used++;
	tile_of[p_picture] = tile;

	RD *rd = RD::get_singleton();
	const RID step_shader = shader.version_get_shader(version, STEP_TILE);
	const RID sampler = MaterialStorage::get_singleton()->sampler_rd_get_default(RSE::CANVAS_ITEM_TEXTURE_FILTER_LINEAR_WITH_MIPMAPS, RSE::CANVAS_ITEM_TEXTURE_REPEAT_ENABLED);
	const int32_t constants[4] = { tile, TILE, 0, 0 };
	RD::ComputeListID list = rd->compute_list_begin();
	rd->compute_list_bind_compute_pipeline(list, pipelines[STEP_TILE]);
	rd->compute_list_bind_uniform_set(list, UniformSetCacheRD::get_singleton()->get_cache(step_shader, 0, RD::Uniform(RD::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 0, Vector<RID>({ sampler, source })), RD::Uniform(RD::UNIFORM_TYPE_IMAGE, 1, tiles)), 0);
	rd->compute_list_set_push_constant(list, constants, sizeof(constants));
	rd->compute_list_dispatch_threads(list, TILE, TILE, 1);
	rd->compute_list_end();
	return tile;
}

// The usual names of StandardMaterial3D. A shader that uses the same names is understood too, anything else is gray.
const BcRays::Look &BcRays::_look(RID p_material) {
	const uint64_t now = RSG::rasterizer->get_frame_number();
	Look &look = looks[p_material];
	if (look.last_read != 0 && now - look.last_read < 30 + (p_material.get_id() & 15)) {
		return look; // Colors rarely change, so once in a while is enough.
	}
	look.last_read = MAX(now, uint64_t(1));
	const MaterialStorage *storage = MaterialStorage::get_singleton();
	const auto number = [&](const StringName &p_name, float p_otherwise) {
		const Variant v = storage->material_get_param(p_material, p_name);
		return v.is_num() ? float(v) : p_otherwise;
	};
	const Variant color = storage->material_get_param(p_material, SNAME("albedo"));
	look.color = color.get_type() == Variant::COLOR ? Color(color).srgb_to_linear() : Color(0.5, 0.5, 0.5);
	look.metallic = number(SNAME("metallic"), 0.0);
	look.hole = number(SNAME("alpha_scissor_threshold"), 0.5);
	look.roughness = number(SNAME("roughness"), 1.0);
	const Variant glow = storage->material_get_param(p_material, SNAME("emission"));
	look.glow = glow.get_type() == Variant::COLOR ? Color(glow).srgb_to_linear() * number(SNAME("emission_energy"), 1.0) : Color(0, 0, 0);
	const Variant scale = storage->material_get_param(p_material, SNAME("uv1_scale"));
	if (scale.get_type() == Variant::VECTOR3) {
		look.uv_scale = Vector2(Vector3(scale).x, Vector3(scale).y);
	}
	const Variant offset = storage->material_get_param(p_material, SNAME("uv1_offset"));
	if (offset.get_type() == Variant::VECTOR3) {
		look.uv_offset = Vector2(Vector3(offset).x, Vector3(offset).y);
	}
	const RID picture = storage->material_get_param(p_material, SNAME("texture_albedo"));
	if (picture != look.picture || look.tile < 0) {
		look.picture = picture;
		look.tile = picture.is_valid() ? _tile(picture) : -1;
	}
	return look;
}

RID BcRays::_structure(const MeshStorage::BcRaySurface &p_surface, int &r_budget) {
	RD *rd = RD::get_singleton();
	const uint64_t now = RSG::rasterizer->get_frame_number();
	Structure &structure = structures[p_surface.vertices];
	structure.last_used = now;
	const bool made = structure.blas.is_valid() && rd->bc_acceleration_structure_is_valid(structure.blas);
	if (made && structure.last_change == p_surface.last_change) {
		return structure.blas;
	}
	const int triangles = (p_surface.index_count ? p_surface.index_count : p_surface.vertex_count) / 3;
	if (r_budget <= 0) {
		return made ? structure.blas : RID(); // Next frame. What bends keeps its old pose until then.
	}
	r_budget -= triangles;

	if (!made) {
		const bool packed = p_surface.format & RSE::ARRAY_FLAG_COMPRESS_ATTRIBUTES;
		RD::AccelerationStructureGeometry geometry;
		geometry.flags = RD::ACCELERATION_STRUCTURE_GEOMETRY_OPAQUE_BIT;
		geometry.vertex_buffer = p_surface.vertices;
		geometry.vertex_stride = packed ? 8 : 12;
		geometry.vertex_count = p_surface.vertex_count;
		geometry.vertex_format = packed ? RD::DATA_FORMAT_R16G16B16A16_UNORM : RD::DATA_FORMAT_R32G32B32_SFLOAT;
		geometry.index_buffer = p_surface.indices;
		geometry.index_count = p_surface.index_count;
		structure.blas = rd->blas_create(Span<RD::AccelerationStructureGeometry>(&geometry, 1), p_surface.bends ? RD::ACCELERATION_STRUCTURE_PREFER_FAST_BUILD_BIT : RD::ACCELERATION_STRUCTURE_PREFER_FAST_TRACE_BIT);
		if (structure.blas.is_null()) {
			return RID();
		}
	}
	rd->blas_build(structure.blas);
	structure.last_change = p_surface.last_change;
	if (!p_surface.bends) {
		rd->bc_drop_scratch(structure.blas);
	}
	return structure.blas;
}

// The world as rays see it, with the camera at the origin so that numbers stay exact far from the middle of the world.
bool BcRays::_build(const Vector3 &p_camera) {
	RD *rd = RD::get_singleton();
	const MeshStorage *mesh_storage = MeshStorage::get_singleton();
	const uint64_t now = RSG::rasterizer->get_frame_number();
	instances.clear();
	things.clear();
	uint32_t left_out = 0;
	int budget = 400000; // Triangles per frame for new structures. A large scene fills in over some frames.

	for (const Surface &surface : surfaces) {
		MeshStorage::BcRaySurface shape;
		if (!mesh_storage->bc_get_ray_surface(surface.mesh, surface.mesh_instance, surface.surface, shape)) {
			continue;
		}
		MeshStorage::BcRayGroup group;
		if (surface.group.is_valid() && !mesh_storage->bc_get_ray_group(surface.group, group)) {
			left_out++; // Its places are only known to the graphics card.
			continue;
		}
		const bool packed = shape.format & RSE::ARRAY_FLAG_COMPRESS_ATTRIBUTES;
		if (instances.size() >= MAX_INSTANCES || (packed && !can_trace_packed)) {
			left_out++;
			continue;
		}
		const RID blas = _structure(shape, budget);
		if (blas.is_null()) {
			left_out++;
			continue;
		}

		Thing thing = {};
		const Look &look = _look(surface.material);
		_store(look.color, thing.color);
		thing.color[3] = look.roughness;
		_store(look.glow, thing.glow);
		thing.glow[3] = look.metallic;
		thing.tile = look.tile;
		Vector2 uv_scale = look.uv_scale;
		Vector2 uv_offset = look.uv_offset;
		if (packed && shape.uv_scale != Vector4()) {
			const Vector2 range(shape.uv_scale.x, shape.uv_scale.y);
			uv_offset -= range * 0.5 * uv_scale;
			uv_scale *= range;
		}
		thing.uv[0] = uv_scale.x;
		thing.uv[1] = uv_scale.y;
		thing.uv[2] = uv_offset.x;
		thing.uv[3] = uv_offset.y;
		thing.vertices = rd->buffer_get_device_address(shape.vertices);
		thing.vertex_stride = packed ? 8 : 12;
		thing.normals = shape.vertex_count * thing.vertex_stride;
		thing.normal_stride = shape.normal_stride;
		if (shape.index_count) {
			thing.indices = rd->buffer_get_device_address(shape.indices);
			thing.flags |= shape.vertex_count <= 65536 ? THING_INDEX_16 : THING_INDEX_32;
		}
		if ((shape.format & RSE::ARRAY_FORMAT_TEX_UV) && shape.attributes.is_valid()) {
			thing.attributes = rd->buffer_get_device_address(shape.attributes);
			thing.attribute_stride = shape.attribute_stride;
			thing.uv_offset = shape.uv_offset;
			thing.flags |= THING_UV;
		}
		thing.flags |= packed ? THING_PACKED : 0;
		thing.flags |= (!packed && (shape.format & RSE::ARRAY_FORMAT_NORMAL)) ? THING_NORMAL : 0;
		thing.flags |= shape.bends ? THING_BENDS : 0;
		thing.hole = look.hole;
		if (surface.cut_out) {
			if (look.tile < 0 || !(thing.flags & THING_UV)) {
				left_out++; // Where are its holes?
				continue;
			}
			thing.flags |= THING_CUT_OUT;
		}

		RD::AccelerationStructureInstance instance;
		instance.id = things.size();
		instance.hit_sbt_range = RD::HitShaderBindingTableRange(1) << 32; // Only for pipelines with hit shaders, but it can't be empty.
		instance.flags = RD::ACCELERATION_STRUCTURE_INSTANCE_TRIANGLE_FACING_CULL_DISABLE_BIT;
		if (surface.cut_out) {
			instance.flags.set_flag(RD::ACCELERATION_STRUCTURE_INSTANCE_FORCE_NO_OPAQUE_BIT);
		}
		instance.blas = blas;
		const float radius = shape.aabb.size.length() * 0.5f;
		const Vector3 middle = shape.aabb.get_center();
		const float limit = reach();
		const auto add = [&](const Transform3D &p_transform) {
			// Not what is too far away, or too small at its distance to matter.
			const Basis &b = p_transform.basis;
			const float size = radius * float(Math::sqrt(MAX(b.get_column(0).length_squared(), MAX(b.get_column(1).length_squared(), b.get_column(2).length_squared()))));
			const float distance = float((p_transform.xform(middle) - p_camera).length()) - size;
			if (distance > limit || size < distance * 0.004f || instances.size() >= MAX_INSTANCES || b.determinant() == 0.0) {
				return;
			}
			instance.transform = p_transform;
			instance.transform.origin -= p_camera;
			if (packed) {
				instance.transform = instance.transform * Transform3D(Basis::from_scale(shape.aabb.size.max(Vector3(1e-5, 1e-5, 1e-5))), shape.aabb.position);
			}
			instances.push_back(instance);
		};
		const uint32_t before = instances.size();
		if (surface.group.is_valid()) {
			for (uint32_t i = 0; i < group.count; i++) {
				const float *r = group.rows + size_t(i) * group.stride;
				add(surface.transform * Transform3D(Basis(r[0], r[1], r[2], r[4], r[5], r[6], r[8], r[9], r[10]), Vector3(r[3], r[7], r[11])));
			}
		} else {
			add(surface.transform);
		}
		if (instances.size() == before) {
			continue;
		}
		things.push_back(thing);
	}

	if ((now & 63) == 0) {
		LocalVector<RID> gone;
		for (const KeyValue<RID, Structure> &E : structures) {
			if (now - E.value.last_used > 600 || !rd->bc_acceleration_structure_is_valid(E.value.blas)) {
				gone.push_back(E.key);
			}
		}
		for (const RID &key : gone) {
			const RID blas = structures[key].blas;
			if (rd->bc_acceleration_structure_is_valid(blas)) {
				rd->free_rid(blas);
			}
			structures.erase(key);
		}
		gone.clear();
		for (const KeyValue<RID, Look> &E : looks) {
			if (now - E.value.last_read > 600) {
				gone.push_back(E.key);
			}
		}
		for (const RID &key : gone) {
			looks.erase(key);
		}
	}

	BouldercatRays::state.things = instances.size();
	BouldercatRays::state.left_out = left_out;
	if (things.is_empty()) {
		return false;
	}
	if (things.size() > things_room) {
		things_room = Math::next_power_of_2(MAX(things.size(), 256u));
		if (things_buffer.is_valid()) {
			rd->free_rid(things_buffer);
		}
		things_buffer = rd->storage_buffer_create(things_room * sizeof(Thing));
	}
	if (instances.size() > tlas_room) {
		tlas_room = Math::next_power_of_2(MAX(instances.size(), 1024u));
		if (tlas.is_valid()) {
			rd->free_rid(tlas);
		}
		tlas = rd->tlas_create(tlas_room, RD::ACCELERATION_STRUCTURE_PREFER_FAST_TRACE_BIT);
	}
	ERR_FAIL_COND_V(tlas.is_null() || things_buffer.is_null(), false);
	rd->buffer_update(things_buffer, 0, things.size() * sizeof(Thing), things.ptr());
	return rd->tlas_build(tlas, Span<RD::AccelerationStructureInstance>(instances.ptr(), instances.size())) == OK;
}

void BcRays::_fill_lamps(const RenderDataRD *p_data, Frame &r_frame) const {
	LightStorage *lights = LightStorage::get_singleton();
	const bool physical = RendererSceneRenderRD::get_singleton()->is_using_physical_light_units();
	const Vector3 camera = p_data->scene_data->cam_transform.origin;
	float exposure = 1.0;
	if (p_data->camera_attributes.is_valid()) {
		exposure = RSG::camera_attributes->camera_attributes_get_exposure_normalization_factor(p_data->camera_attributes);
	}
	float sun = 0.0;
	float weights[MAX_LAMPS] = {};
	for (uint32_t i = 0; i < p_data->lights->size(); i++) {
		const RID instance = (*p_data->lights)[i];
		const RID base = lights->light_instance_get_base_light(instance);
		if (base.is_null()) {
			continue;
		}
		const RSE::LightType type = lights->light_get_type(base);
		const Transform3D transform = lights->light_instance_get_base_transform(instance);
		// The division by pi of a surface and the multiplication by pi of a lamp cancel out.
		float energy = lights->light_get_param(base, RSE::LIGHT_PARAM_ENERGY) * exposure;
		if (physical) {
			energy *= lights->light_get_param(base, RSE::LIGHT_PARAM_INTENSITY) / float(Math::PI) * (type == RSE::LIGHT_OMNI ? 1.0f / float(4.0 * Math::PI) : (type == RSE::LIGHT_SPOT ? 1.0f / float(Math::PI) : 1.0f));
		}
		const Color color = lights->light_get_color(base).srgb_to_linear() * energy;
		const float power = color.r + color.g + color.b;

		if (type == RSE::LIGHT_DIRECTIONAL) {
			if (power > sun && lights->light_directional_get_sky_mode(base) != RSE::LIGHT_DIRECTIONAL_SKY_MODE_SKY_ONLY) {
				sun = power;
				_store(transform.basis.xform(Vector3(0, 0, 1)).normalized(), r_frame.sun_direction);
				_store(color, r_frame.sun_color);
				r_frame.sun_color[3] = lights->light_has_shadow(base) ? 1.0 : 0.0;
			}
			continue;
		}
		if (type != RSE::LIGHT_OMNI && type != RSE::LIGHT_SPOT) {
			continue;
		}

		// The lamps that matter most around the camera.
		const float range = lights->light_get_param(base, RSE::LIGHT_PARAM_RANGE);
		const Vector3 place = transform.origin - camera;
		const float weight = power * range * range / (1.0f + float(place.length_squared()));
		int at = r_frame.lamps;
		if (at == MAX_LAMPS) {
			at = 0;
			for (int j = 1; j < MAX_LAMPS; j++) {
				at = weights[j] < weights[at] ? j : at;
			}
			if (weights[at] >= weight) {
				continue;
			}
		} else {
			r_frame.lamps++;
		}
		weights[at] = weight;
		Lamp &lamp = r_frame.lamp[at];
		_store(place, lamp.place);
		lamp.place[3] = range;
		_store(color, lamp.color);
		lamp.color[3] = lights->light_get_param(base, RSE::LIGHT_PARAM_ATTENUATION);
		_store(transform.basis.xform(Vector3(0, 0, -1)).normalized(), lamp.direction);
		lamp.direction[3] = -2.0;
		if (type == RSE::LIGHT_SPOT) {
			lamp.direction[3] = Math::cos(Math::deg_to_rad(lights->light_get_param(base, RSE::LIGHT_PARAM_SPOT_ANGLE)));
			lamp.more[0] = 1.0f / MAX(0.001f, lights->light_get_param(base, RSE::LIGHT_PARAM_SPOT_ATTENUATION));
		}
	}
}

void BcRays::_step(int p_step, const Constants &p_constants, RID p_frame_set, RID p_set, const Size2i &p_size) {
	RD *rd = RD::get_singleton();
	RD::ComputeListID list = rd->compute_list_begin();
	rd->compute_list_bind_compute_pipeline(list, pipelines[p_step]);
	rd->compute_list_bind_uniform_set(list, p_frame_set, 0);
	rd->compute_list_bind_uniform_set(list, p_set, 1);
	rd->compute_list_set_push_constant(list, &p_constants, sizeof(Constants));
	rd->compute_list_dispatch_threads(list, p_size.x, p_size.y, 1);
	rd->compute_list_end();
}

bool BcRays::draw(const Request &p_request) {
	const RenderDataRD *data = p_request.data;
	const RenderSceneDataRD *scene = data->scene_data;
	Ref<RenderSceneBuffersRD> buffers = data->render_buffers;
	RD *rd = RD::get_singleton();
	if (!_build(scene->cam_transform.origin)) {
		return false;
	}

	Ref<ViewData> view;
	if (buffers->has_custom_data(RB_SCOPE_BC_RAYS)) {
		view = buffers->get_custom_data(RB_SCOPE_BC_RAYS);
	} else {
		view.instantiate();
		buffers->set_custom_data(RB_SCOPE_BC_RAYS, view);
	}
	const uint64_t now = MAX(RSG::rasterizer->get_frame_number(), uint64_t(2));
	const Size2i size = buffers->get_internal_size();

	Projection correction;
	correction.set_depth_correction(true);
	correction.add_jitter_offset(scene->taa_jitter);
	const Projection projection = correction * scene->view_projection[0];
	const Transform3D rotation(scene->cam_transform.basis.orthonormalized(), Vector3());
	const bool follows = view->frame != 0 && now - view->frame <= 2;
	Transform3D last_view = rotation.affine_inverse();
	if (follows) {
		last_view = Transform3D(view->camera.basis, view->camera.origin - scene->cam_transform.origin).affine_inverse();
	}
	const Projection last_projection = follows ? view->projection : projection;

	Frame frame = {};
	MaterialStorage::store_camera(projection.inverse(), frame.to_view);
	MaterialStorage::store_transform(rotation, frame.to_world);
	MaterialStorage::store_camera(projection * Projection(rotation.affine_inverse()), frame.to_screen);
	MaterialStorage::store_camera(last_projection * Projection(last_view), frame.to_last_screen);
	MaterialStorage::store_transform(last_view, frame.to_last_view);
	MaterialStorage::store_transform(Transform3D(p_request.sky_orientation.inverse(), Vector3()), frame.to_sky);
	_store(p_request.ambient, frame.ambient);
	frame.ambient[3] = p_request.radiance.is_valid() ? p_request.sky_share : 0.0f;
	frame.size[0] = size.x;
	frame.size[1] = size.y;
	frame.number = uint32_t(now);
	frame.reach = reach();
	frame.ao_radius = p_request.radius;
	frame.sky_border = scene->radiance_border_size;
	if (p_request.radiance.is_valid()) {
		const RD::TextureFormat format = rd->texture_get_format(p_request.radiance); // The last one is the roughest.
		frame.sky_lod = MAX(int(sky_is_array ? format.array_layers : format.mipmaps) - 1, 0);
	}
	frame.has_last_frame = follows && p_request.last_frame.is_valid() ? 1 : 0;
	const bool has_motion = buffers->has_velocity_buffer(false);
	frame.has_motion = has_motion && follows ? 1 : 0;
	frame.pixel = 2.0f / (Math::abs(float(projection.columns[1][1])) * MAX(size.y, 1)) * MAX(1.0f, scene->screen_mesh_lod_threshold * size.x);
	_fill_lamps(data, frame);
	if (view->constants.is_null()) {
		view->constants = rd->uniform_buffer_create(sizeof(Frame));
	}
	rd->buffer_update(view->constants, 0, sizeof(Frame), &frame);

	MaterialStorage *materials = MaterialStorage::get_singleton();
	const RID nearest = materials->sampler_rd_get_default(RSE::CANVAS_ITEM_TEXTURE_FILTER_NEAREST, RSE::CANVAS_ITEM_TEXTURE_REPEAT_DISABLED);
	const RID linear = materials->sampler_rd_get_default(RSE::CANVAS_ITEM_TEXTURE_FILTER_LINEAR_WITH_MIPMAPS, RSE::CANVAS_ITEM_TEXTURE_REPEAT_DISABLED);
	const RID linear_repeat = materials->sampler_rd_get_default(RSE::CANVAS_ITEM_TEXTURE_FILTER_LINEAR, RSE::CANVAS_ITEM_TEXTURE_REPEAT_ENABLED);
	const RID black = TextureStorage::get_singleton()->texture_rd_get_default(TextureStorage::DEFAULT_RD_TEXTURE_BLACK);
	const RID no_sky = sky_is_array ? TextureStorage::get_singleton()->texture_rd_get_default(TextureStorage::DEFAULT_RD_TEXTURE_2D_ARRAY_BLACK) : black;
	UniformSetCacheRD *cache = UniformSetCacheRD::get_singleton();
	const auto sampled = [](int p_binding, RID p_sampler, RID p_texture) {
		return RD::Uniform(RD::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, p_binding, Vector<RID>({ p_sampler, p_texture }));
	};
	const auto image = [](int p_binding, RID p_texture) {
		return RD::Uniform(RD::UNIFORM_TYPE_IMAGE, p_binding, p_texture);
	};
	const auto texture = [&](const StringName &p_name, RD::DataFormat p_format) {
		return buffers->create_texture(RB_SCOPE_BC_RAYS, p_name, p_format, RD::TEXTURE_USAGE_SAMPLING_BIT | RD::TEXTURE_USAGE_STORAGE_BIT | RD::TEXTURE_USAGE_CAN_COPY_TO_BIT | RD::TEXTURE_USAGE_CAN_COPY_FROM_BIT, RD::TEXTURE_SAMPLES_1, size, 1);
	};
	const auto frame_set = [&](int p_step) {
		return cache->get_cache(shader.version_get_shader(version, p_step), 0, RD::Uniform(RD::UNIFORM_TYPE_UNIFORM_BUFFER, 0, view->constants), sampled(1, nearest, buffers->get_depth_texture()), sampled(2, nearest, p_request.normals));
	};

	const RD::DataFormat COLOR = RD::DATA_FORMAT_R16G16B16A16_SFLOAT;
	const uint32_t turn = view->turn;
	const RID traced = texture(SNAME("traced"), COLOR);
	const RID distance = texture(SNAME("distance"), RD::DATA_FORMAT_R16_SFLOAT);
	const RID work[2] = { texture(SNAME("work_0"), COLOR), texture(SNAME("work_1"), COLOR) };
	const RID shape[2] = { texture(SNAME("shape_0"), COLOR), texture(SNAME("shape_1"), COLOR) };
	static const char *sum_names[KINDS][2] = { { "ao_0", "ao_1" }, { "light_0", "light_1" }, { "reflection_0", "reflection_1" } };
	static const char *count_names[KINDS][2] = { { "ao_count_0", "ao_count_1" }, { "light_count_0", "light_count_1" }, { "reflection_count_0", "reflection_count_1" } };

	for (int kind = 0; kind < KINDS; kind++) {
		if (p_request.result[kind].is_null()) {
			continue;
		}
		const RID sum[2] = { texture(sum_names[kind][0], COLOR), texture(sum_names[kind][1], COLOR) };
		const RID count[2] = { texture(count_names[kind][0], RD::DATA_FORMAT_R8_UNORM), texture(count_names[kind][1], RD::DATA_FORMAT_R8_UNORM) };
		if (!follows || view->done[kind] != view->frame) {
			rd->texture_clear(count[turn ^ 1], Color(0, 0, 0, 0), 0, 1, 0, 1); // Nothing to go on with.
			rd->texture_clear(sum[turn ^ 1], Color(0, 0, 0, 0), 0, 1, 0, 1);
		}
		if (!follows) {
			rd->texture_clear(shape[turn ^ 1], Color(0, 0, 0, 0), 0, 1, 0, 1);
		}
		view->done[kind] = now;

		Constants constants;
		constants.kind = kind;
		constants.stride = 1;
		constants.strength = p_request.strength[kind];
		constants.power = p_request.power;

		RID step_shader = shader.version_get_shader(version, STEP_TRACE);
		_step(STEP_TRACE, constants, frame_set(STEP_TRACE), cache->get_cache(step_shader, 1, RD::Uniform(RD::UNIFORM_TYPE_ACCELERATION_STRUCTURE, 0, tlas), RD::Uniform(RD::UNIFORM_TYPE_STORAGE_BUFFER, 1, things_buffer), sampled(2, linear_repeat, tiles), sampled(3, linear, p_request.last_frame.is_valid() ? p_request.last_frame : black), sampled(4, linear, p_request.radiance.is_valid() ? p_request.radiance : no_sky), image(5, traced), image(6, distance)), size);

		if (p_request.for_dlss) {
			const int end = kind == KIND_AO ? STEP_FINISH_AO : STEP_FINISH;
			_step(end, constants, frame_set(end), cache->get_cache(shader.version_get_shader(version, end), 1, sampled(0, nearest, traced), image(1, p_request.result[kind])), size);
			view->done[kind] = 0; // Nothing was remembered.
			continue;
		}

		step_shader = shader.version_get_shader(version, STEP_BLEND);
		_step(STEP_BLEND, constants, frame_set(STEP_BLEND), cache->get_cache(step_shader, 1, sampled(0, nearest, traced), sampled(1, nearest, sum[turn ^ 1]), sampled(2, nearest, count[turn ^ 1]), sampled(3, nearest, shape[turn ^ 1]), sampled(4, nearest, has_motion ? buffers->get_velocity_buffer(false) : black), image(5, sum[turn]), image(6, count[turn])), size);

		step_shader = shader.version_get_shader(version, STEP_SMOOTH);
		RID source = sum[turn];
		const int rounds = kind == KIND_LIGHT ? 5 : 4;
		for (int i = 0; i < rounds; i++) {
			constants.stride = 1 << i;
			_step(STEP_SMOOTH, constants, frame_set(STEP_SMOOTH), cache->get_cache(step_shader, 1, sampled(0, nearest, source), sampled(1, nearest, count[turn]), image(2, work[i & 1])), size);
			source = work[i & 1];
		}

		const int last = kind == KIND_AO ? STEP_FINISH_AO : STEP_FINISH;
		step_shader = shader.version_get_shader(version, last);
		_step(last, constants, frame_set(last), cache->get_cache(step_shader, 1, sampled(0, nearest, source), image(1, p_request.result[kind])), size);
	}

	if (p_request.for_dlss) {
		const RID guide = texture(SNAME("guide_normals"), COLOR);
		_step(STEP_GUIDE, Constants(), frame_set(STEP_GUIDE), cache->get_cache(shader.version_get_shader(version, STEP_GUIDE), 1, image(0, guide)), size);
	}
	_step(STEP_REMEMBER, Constants(), frame_set(STEP_REMEMBER), cache->get_cache(shader.version_get_shader(version, STEP_REMEMBER), 1, image(0, shape[turn])), size);
	view->turn = turn ^ 1;
	view->projection = projection;
	view->camera = Transform3D(rotation.basis, scene->cam_transform.origin);
	view->frame = now;
	return true;
}

bool BcRays::guides_test() {
	static const bool test = OS::get_singleton()->get_environment("BOULDERCAT_GUIDES_TEST") == "1";
	return test;
}

RID BcRays::get_guide_normals(const Ref<RenderSceneBuffersRD> &p_buffers) const {
	return p_buffers->get_texture(RB_SCOPE_BC_RAYS, SNAME("guide_normals"));
}

RID BcRays::get_guide_distance(const Ref<RenderSceneBuffersRD> &p_buffers) const {
	return p_buffers->get_texture(RB_SCOPE_BC_RAYS, SNAME("distance"));
}

BcRays::BcRays(bool p_sky_is_array) {
	sky_is_array = p_sky_is_array;
	if (!possible()) {
		return;
	}
	Vector<String> steps;
	for (const char *step : { "STEP_TILE", "STEP_TRACE", "STEP_BLEND", "STEP_SMOOTH", "STEP_FINISH", "STEP_FINISH\n#define FINISH_AO", "STEP_REMEMBER", "STEP_GUIDE" }) {
		steps.push_back(String("\n#define ") + step + (sky_is_array ? "\n#define SKY_ARRAY\n" : "\n"));
	}
	shader.initialize(steps);
	version = shader.version_create();
	RD *rd = RD::get_singleton();
	for (int i = 0; i < STEPS; i++) {
		pipelines[i] = rd->compute_pipeline_create(shader.version_get_shader(version, i));
	}
	can_trace_packed = rd->bc_can_trace_format(RD::DATA_FORMAT_R16G16B16A16_UNORM);

	RD::TextureFormat format;
	format.format = RD::DATA_FORMAT_R8G8B8A8_UNORM;
	format.texture_type = RD::TEXTURE_TYPE_2D_ARRAY;
	format.width = TILE;
	format.height = TILE;
	format.array_layers = TILES;
	format.usage_bits = RD::TEXTURE_USAGE_SAMPLING_BIT | RD::TEXTURE_USAGE_STORAGE_BIT;
	tiles = rd->texture_create(format, RD::TextureView());
	rd->set_resource_name(tiles, "BC Ray Tiles");
}

BcRays::~BcRays() {
	RD *rd = RD::get_singleton();
	for (const KeyValue<RID, Structure> &E : structures) {
		if (rd->bc_acceleration_structure_is_valid(E.value.blas)) {
			rd->free_rid(E.value.blas);
		}
	}
	for (const RID &rid : { tlas, things_buffer, tiles }) {
		if (rid.is_valid()) {
			rd->free_rid(rid);
		}
	}
	if (version.is_valid()) {
		shader.version_free(version);
	}
}
