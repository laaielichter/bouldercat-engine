/**************************************************************************/
/*  bc_clusters.cpp                                                       */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_clusters.h"

#include "core/object/callable_mp.h"
#include "core/object/worker_thread_pool.h"
#include "core/templates/hash_map.h"
#include "core/templates/sort_array.h"
#include "servers/rendering/renderer_compositor.h"
#include "servers/rendering/rendering_device.h"
#include "servers/rendering/rendering_server.h"
#include "servers/rendering/rendering_server_globals.h"
#include "servers/rendering/rendering_server_types.h"

namespace {
struct ClusterAlongAxis {
	const Vector3 *hearts = nullptr;
	int axis = 0;
	bool operator()(uint32_t p_a, uint32_t p_b) const {
		const real_t a = hearts[p_a][axis];
		const real_t b = hearts[p_b][axis];
		return a != b ? a < b : p_a < p_b; // Never equal, so the outcome is the same every time.
	}
};

BcClusters::Box make_cluster_box(const Vector3 &p_low, const Vector3 &p_high, uint32_t p_first, uint32_t p_points) {
	const Vector3 middle = (p_low + p_high) * 0.5f;
	const Vector3 half = (p_high - p_low) * 0.5f;
	BcClusters::Box box;
	for (int i = 0; i < 3; i++) {
		box.middle[i] = middle[i];
		box.half[i] = half[i] * 1.0001f + 0.0005f; // Rounding.
	}
	box.first = p_first;
	box.points = p_points;
	return box;
}
} // namespace

void BcClusters::split(const Vector3 *p_points, const uint32_t *p_indices, uint32_t p_triangles, LocalVector<uint32_t> &r_order, LocalVector<Box> &r_boxes) {
	LocalVector<Vector3> hearts;
	hearts.resize(p_triangles);
	r_order.resize(p_triangles);
	for (uint32_t i = 0; i < p_triangles; i++) {
		hearts[i] = p_points[p_indices[i * 3]] + p_points[p_indices[i * 3 + 1]] + p_points[p_indices[i * 3 + 2]];
		r_order[i] = i;
	}

	// In half along the longest side, again and again until it's small enough. The left half is a multiple of a full cluster.
	struct Part {
		uint32_t from;
		uint32_t to;
	};
	LocalVector<Part> stack;
	stack.push_back({ 0, p_triangles });
	r_boxes.clear();
	while (!stack.is_empty()) {
		const Part part = stack[stack.size() - 1];
		stack.resize(stack.size() - 1);
		const uint32_t count = part.to - part.from;
		uint32_t *row = r_order.ptr() + part.from;
		if (count > MAX_TRIANGLES) {
			Vector3 low = hearts[row[0]];
			Vector3 high = low;
			for (uint32_t i = 1; i < count; i++) {
				low = low.min(hearts[row[i]]);
				high = high.max(hearts[row[i]]);
			}
			const uint32_t full = (count + MAX_TRIANGLES - 1) / MAX_TRIANGLES;
			const uint32_t left = full / 2 * MAX_TRIANGLES;
			SortArray<uint32_t, ClusterAlongAxis> sorter;
			sorter.compare.hearts = hearts.ptr();
			sorter.compare.axis = (high - low).max_axis_index();
			sorter.nth_element(0, count, left, row);
			stack.push_back({ part.from + left, part.to });
			stack.push_back({ part.from, part.from + left });
			continue;
		}
		// Within a cluster the old order: that one suits the GPU.
		SortArray<uint32_t> sorter;
		sorter.sort(row, count);
		Vector3 low = p_points[p_indices[row[0] * 3]];
		Vector3 high = low;
		for (uint32_t i = 0; i < count; i++) {
			for (uint32_t j = 0; j < 3; j++) {
				const Vector3 &point = p_points[p_indices[row[i] * 3 + j]];
				low = low.min(point);
				high = high.max(point);
			}
		}
		r_boxes.push_back(make_cluster_box(low, high, part.from * 3, count * 3));
	}
}

////////////////////////////////////////////////////////////////////////////

struct BcClusters::Model {
	enum State {
		READING, // On its way from the GPU.
		SPLITTING, // On a worker thread.
		READY,
		UNUSABLE,
	};
	enum Part {
		POINTS,
		INDICES,
		DEPTH_POINTS,
		DEPTH_INDICES,
		ATTRIBUTES,
		PARTS,
	};

	State state = READING;
	uint32_t number = 0;
	uint32_t on_its_way = 0;
	bool orphan = false; // Nobody wants it anymore, but the worker thread is still busy with it.
	bool own_depth = false;
	bool detail = false;
	Source color;
	Source depth;
	Vector<uint8_t> received[PARTS];
	WorkerThreadPool::TaskID task = WorkerThreadPool::INVALID_TASK_ID;

	bool worked = false;
	LocalVector<Box> boxes;
	LocalVector<Spheres> spheres; // Only with detail.
	uint32_t fine_boxes = 0;
	Vector<uint8_t> indices;
	Vector<uint8_t> indices_depth;

	RID buffer;
	RID buffer_depth;
	uint64_t bytes = 0;
	uint64_t bytes_estimated = 0;
	Shape shape;
};

namespace {
struct ClusterRoom {
	uint32_t first;
	uint32_t count;
};

struct ClusterStore {
	HashMap<uint32_t, BcClusters::Model *> models;
	uint32_t next_number = 1;
	LocalVector<BcClusters::Box> boxes;
	LocalVector<BcClusters::Spheres> spheres;
	LocalVector<ClusterRoom> unused;
	RID box_buffer;
	RID sphere_buffer;
	uint32_t capacity = 0;
	uint64_t last_frame = 0;
	uint32_t bytes_this_frame = 0;
	uint32_t busy = 0;

	uint32_t ready = 0;
	uint32_t ready_detail = 0;
	uint32_t refused = 0;
	uint64_t refused_frame = 0;
	uint64_t index_bytes = 0;
	uint64_t detail_bytes = 0; // What is ready and what is on its way.
};
ClusterStore store;

constexpr uint32_t MAX_CLUSTER_READ = 1536 * 1024; // Per frame. A larger mesh goes alone.
constexpr uint32_t MAX_CLUSTER_BUSY = 8;
constexpr uint64_t MAX_CLUSTER_DETAIL = 128 * 1024 * 1024; // Video memory for all coarser versions together.
constexpr uint64_t MIN_CLUSTER_AGE = 20; // Frames.

bool short_indices(const BcClusters::Source &p_source) {
	return p_source.vertices <= 65536;
}

uint32_t bytes_of_points(const BcClusters::Source &p_source) {
	return p_source.vertices * (p_source.compressed ? 4 * sizeof(uint16_t) : 3 * sizeof(float));
}

uint32_t bytes_of_indices(const BcClusters::Source &p_source) {
	return p_source.triangles * 3 * (short_indices(p_source) ? sizeof(uint16_t) : sizeof(uint32_t));
}

bool unpack_cluster_mesh(const BcClusters::Source &p_source, const Vector<uint8_t> &p_points, const Vector<uint8_t> &p_indices, LocalVector<Vector3> &r_points, LocalVector<uint32_t> &r_indices) {
	if (uint32_t(p_points.size()) < bytes_of_points(p_source) || uint32_t(p_indices.size()) != bytes_of_indices(p_source)) {
		return false;
	}
	r_points.resize(p_source.vertices);
	if (p_source.compressed) {
		const uint16_t *r = reinterpret_cast<const uint16_t *>(p_points.ptr());
		for (uint32_t i = 0; i < p_source.vertices; i++, r += 4) {
			r_points[i] = p_source.box.position + p_source.box.size * (Vector3(r[0], r[1], r[2]) / 65535.0f);
		}
	} else {
		const float *r = reinterpret_cast<const float *>(p_points.ptr());
		for (uint32_t i = 0; i < p_source.vertices; i++, r += 3) {
			r_points[i] = Vector3(r[0], r[1], r[2]);
		}
	}
	for (const Vector3 &point : r_points) {
		if (!point.is_finite()) {
			return false;
		}
	}
	const uint32_t count = p_source.triangles * 3;
	r_indices.resize(count);
	uint32_t highest = 0;
	for (uint32_t i = 0; i < count; i++) {
		r_indices[i] = short_indices(p_source) ? reinterpret_cast<const uint16_t *>(p_indices.ptr())[i] : reinterpret_cast<const uint32_t *>(p_indices.ptr())[i];
		highest = MAX(highest, r_indices[i]);
	}
	return highest < p_source.vertices;
}

Vector<uint8_t> pack_cluster_indices(const BcClusters::Source &p_source, const LocalVector<uint32_t> &p_indices) {
	Vector<uint8_t> out;
	out.resize(p_indices.size() * (short_indices(p_source) ? sizeof(uint16_t) : sizeof(uint32_t)));
	uint8_t *w = out.ptrw();
	for (uint32_t i = 0; i < p_indices.size(); i++) {
		if (short_indices(p_source)) {
			reinterpret_cast<uint16_t *>(w)[i] = p_indices[i];
		} else {
			reinterpret_cast<uint32_t *>(w)[i] = p_indices[i];
		}
	}
	return out;
}

LocalVector<uint32_t> in_cluster_order(const LocalVector<uint32_t> &p_indices, const LocalVector<uint32_t> &p_order) {
	LocalVector<uint32_t> out;
	out.resize(p_order.size() * 3);
	for (uint32_t i = 0; i < out.size(); i++) {
		out[i] = p_indices[p_order[i / 3] * 3 + i % 3];
	}
	return out;
}

// Everything that a material can use of a vertex, with how much a difference counts (see meshopt_simplifyWithAttributes: times
// the size of the piece of mesh it is on). What such a number means isn't known, it can also be the number of a color or a
// material. So nothing is ever joined across a jump in those numbers.
void read_cluster_attributes(const BcClusters::Source &p_source, const Vector<uint8_t> &p_points, const Vector<uint8_t> &p_attributes, LocalVector<float> &r_out, BcClusterLod::Input &r_input) {
	RenderingServerTypes::SurfaceData part;
	part.format = p_source.format & ~uint64_t(RSE::ARRAY_FORMAT_INDEX);
	part.vertex_data = p_points;
	part.attribute_data = p_attributes;
	part.vertex_count = p_source.vertices;
	part.aabb = p_source.box;
	part.uv_scale = p_source.uv_scale;
	const Array rows = RenderingServer::get_singleton()->mesh_create_arrays_from_surface_data(part);
	if (rows.size() != RSE::ARRAY_MAX) {
		return;
	}
	const uint32_t count = p_source.vertices;
	LocalVector<LocalVector<float>> columns;
	const auto add = [&](const auto &p_read, uint32_t p_width, float p_weight, uint32_t p_seam) {
		for (uint32_t j = 0; j < p_width && columns.size() < BcClusterLod::MAX_ATTRIBUTES; j++) {
			LocalVector<float> column;
			column.resize(count);
			bool differs = false;
			for (uint32_t i = 0; i < count; i++) {
				column[i] = p_read(i, j) * p_weight;
				if (unlikely(!Math::is_finite(column[i]))) {
					column[i] = 0.0f;
				}
				differs = differs || column[i] != column[0];
			}
			if (differs) {
				r_input.seams |= ((p_seam >> j) & 1u) << columns.size();
				columns.push_back(column);
			}
		}
	};

	if (rows[RSE::ARRAY_NORMAL].get_type() == Variant::PACKED_VECTOR3_ARRAY) {
		const Vector<Vector3> v = rows[RSE::ARRAY_NORMAL];
		add([r = v.ptr()](uint32_t p_i, uint32_t p_j) { return float(r[p_i][p_j]); }, 3, 1.0f, 0);
	}
	if (rows[RSE::ARRAY_TEX_UV].get_type() == Variant::PACKED_VECTOR2_ARRAY) {
		const Vector<Vector2> v = rows[RSE::ARRAY_TEX_UV];
		const uint32_t first = columns.size();
		add([r = v.ptr()](uint32_t p_i, uint32_t p_j) { return float(r[p_i][p_j]); }, 2, 1.0f, 0);
		for (uint32_t j = first; j < columns.size(); j++) {
			r_input.texture |= 1u << j;
		}
	}
	if (rows[RSE::ARRAY_TEX_UV2].get_type() == Variant::PACKED_VECTOR2_ARRAY) {
		const Vector<Vector2> v = rows[RSE::ARRAY_TEX_UV2];
		add([r = v.ptr()](uint32_t p_i, uint32_t p_j) { return float(r[p_i][p_j]); }, 2, 4.0f, 3);
	}
	if (rows[RSE::ARRAY_COLOR].get_type() == Variant::PACKED_COLOR_ARRAY) {
		const Vector<Color> v = rows[RSE::ARRAY_COLOR];
		add([r = v.ptr()](uint32_t p_i, uint32_t p_j) { return r[p_i][p_j]; }, 4, 2.0f, 8);
	}
	for (int c = RSE::ARRAY_CUSTOM0; c <= RSE::ARRAY_CUSTOM3; c++) {
		const uint32_t kind = (p_source.format >> (RSE::ARRAY_FORMAT_CUSTOM_BASE + RSE::ARRAY_FORMAT_CUSTOM_BITS * (c - RSE::ARRAY_CUSTOM0))) & RSE::ARRAY_FORMAT_CUSTOM_MASK;
		if (rows[c].get_type() == Variant::PACKED_FLOAT32_ARRAY) {
			const Vector<float> v = rows[c];
			const uint32_t width = v.size() / count;
			add([r = v.ptr(), width](uint32_t p_i, uint32_t p_j) { return r[p_i * width + p_j]; }, width, 2.0f, 15);
		} else if (rows[c].get_type() == Variant::PACKED_BYTE_ARRAY) {
			const Vector<uint8_t> v = rows[c];
			if (kind == RSE::ARRAY_CUSTOM_RGBA8_UNORM || kind == RSE::ARRAY_CUSTOM_RGBA8_SNORM) {
				const bool is_signed = kind == RSE::ARRAY_CUSTOM_RGBA8_SNORM;
				add([r = v.ptr(), is_signed](uint32_t p_i, uint32_t p_j) { return is_signed ? int8_t(r[p_i * 4 + p_j]) / 127.0f : r[p_i * 4 + p_j] / 255.0f; }, 4, 2.0f, 15);
			} else {
				const uint32_t width = v.size() / count / 2;
				add([r = reinterpret_cast<const uint16_t *>(v.ptr()), width](uint32_t p_i, uint32_t p_j) { return Math::half_to_float(r[p_i * width + p_j]); }, width, 2.0f, 15);
			}
		}
	}
	if (rows[RSE::ARRAY_TANGENT].get_type() == Variant::PACKED_FLOAT32_ARRAY) {
		const Vector<float> v = rows[RSE::ARRAY_TANGENT];
		add([r = v.ptr()](uint32_t p_i, uint32_t p_j) { return r[p_i * 4 + p_j]; }, 4, 0.5f, 0);
	}

	r_input.per_vertex = columns.size();
	r_out.resize(count * r_input.per_vertex);
	for (uint32_t j = 0; j < r_input.per_vertex; j++) {
		for (uint32_t i = 0; i < count; i++) {
			r_out[i * r_input.per_vertex + j] = columns[j][i];
		}
	}
}

// With coarser versions. Returns the whole list: first the mesh itself, then all others.
LocalVector<uint32_t> split_with_detail(BcClusters::Model *m, const LocalVector<Vector3> &p_points, const LocalVector<uint32_t> &p_indices) {
	LocalVector<float> attributes;
	BcClusterLod::Input input;
	input.points = p_points.ptr();
	input.vertices = p_points.size();
	input.indices = p_indices.ptr();
	input.triangles = p_indices.size() / 3;
	read_cluster_attributes(m->color, m->received[BcClusters::Model::POINTS], m->received[BcClusters::Model::ATTRIBUTES], attributes, input);
	input.attributes = attributes.ptr();
	LocalVector<uint32_t> out;
	LocalVector<BcClusterLod::Cluster> clusters;
	BcClusterLod::make(input, out, clusters);

	const Vector3 heart = m->color.box.get_center();
	m->shape.middle = heart;
	const auto reach = [&heart](const BcClusterLod::Sphere &p_sphere) {
		return float(heart.distance_to(Vector3(p_sphere.middle[0], p_sphere.middle[1], p_sphere.middle[2]))) + p_sphere.radius;
	};
	m->boxes.resize(clusters.size());
	m->spheres.resize(clusters.size());
	for (uint32_t i = 0; i < clusters.size(); i++) {
		const BcClusterLod::Cluster &cluster = clusters[i];
		Vector3 low = p_points[out[cluster.first]];
		Vector3 high = low;
		for (uint32_t j = 1; j < cluster.points; j++) {
			low = low.min(p_points[out[cluster.first + j]]);
			high = high.max(p_points[out[cluster.first + j]]);
		}
		m->boxes[i] = make_cluster_box(low, high, cluster.first, cluster.points);
		m->spheres[i] = { cluster.own, cluster.parent };
		m->fine_boxes += cluster.layer == 0;
		if (i % BcClusters::PER_BLOCK == 0) {
			m->shape.blocks.push_back({ cluster.own.error, 0.0f, 0.0f, 0.0f });
		}
		BcClusters::Block &block = m->shape.blocks[i / BcClusters::PER_BLOCK];
		block.own_error = MIN(block.own_error, cluster.own.error);
		block.own_reach = MAX(block.own_reach, reach(cluster.own));
		block.parent_error = MAX(block.parent_error, cluster.parent.error);
		block.parent_reach = MAX(block.parent_reach, reach(cluster.parent));
	}
	return out;
}

void split_cluster_mesh(void *p_model) {
	using Model = BcClusters::Model;
	Model *m = static_cast<Model *>(p_model);
	LocalVector<Vector3> points;
	LocalVector<uint32_t> indices;
	if (!unpack_cluster_mesh(m->color, m->received[Model::POINTS], m->received[Model::INDICES], points, indices)) {
		return;
	}
	LocalVector<uint32_t> indices_depth;
	if (m->own_depth) {
		// The shape for the depth has fewer vertices, but must consist of the same triangles in the same order.
		LocalVector<Vector3> points_depth;
		if (!unpack_cluster_mesh(m->depth, m->received[Model::DEPTH_POINTS], m->received[Model::DEPTH_INDICES], points_depth, indices_depth) || indices.size() != indices_depth.size()) {
			return;
		}
		const float slack = 0.0001f + m->color.box.get_longest_axis_size() * 0.00002f;
		for (uint32_t i = 0; i < indices.size(); i++) {
			if (points[indices[i]].distance_squared_to(points_depth[indices_depth[i]]) > slack * slack) {
				return;
			}
		}
	}
	if (m->detail) {
		const LocalVector<uint32_t> all = split_with_detail(m, points, indices);
		if (m->own_depth) {
			LocalVector<uint32_t> of_depth; // Which vertex of the depth shape belongs to this vertex?
			of_depth.resize(points.size());
			memset(of_depth.ptr(), 0, of_depth.size() * sizeof(uint32_t));
			for (uint32_t i = 0; i < indices.size(); i++) {
				of_depth[indices[i]] = indices_depth[i];
			}
			LocalVector<uint32_t> all_depth;
			all_depth.resize(all.size());
			for (uint32_t i = 0; i < all.size(); i++) {
				all_depth[i] = of_depth[all[i]];
			}
			m->indices_depth = pack_cluster_indices(m->depth, all_depth);
		}
		m->indices = pack_cluster_indices(m->color, all);
	} else {
		LocalVector<uint32_t> order;
		BcClusters::split(points.ptr(), indices.ptr(), m->color.triangles, order, m->boxes);
		m->fine_boxes = m->boxes.size();
		if (m->own_depth) {
			m->indices_depth = pack_cluster_indices(m->depth, in_cluster_order(indices_depth, order));
		}
		m->indices = pack_cluster_indices(m->color, in_cluster_order(indices, order));
	}
	m->worked = true;
}

void cluster_part_received(const Vector<uint8_t> &p_data, uint32_t p_number, int p_part) {
	using Model = BcClusters::Model;
	Model **found = store.models.getptr(p_number);
	if (found == nullptr) {
		return; // Gone in the meantime.
	}
	Model *m = *found;
	m->received[p_part] = p_data;
	m->on_its_way--;
	if (m->on_its_way == 0) {
		m->state = Model::SPLITTING;
		m->task = WorkerThreadPool::get_singleton()->add_native_task(&split_cluster_mesh, m, false, "BcClusters");
	}
}

uint32_t find_cluster_room(uint32_t p_count) {
	for (uint32_t i = 0; i < store.unused.size(); i++) {
		ClusterRoom &room = store.unused[i];
		if (room.count >= p_count) {
			const uint32_t first = room.first;
			room.first += p_count;
			room.count -= p_count;
			if (room.count == 0) {
				store.unused.remove_at_unordered(i);
			}
			return first;
		}
	}
	const uint32_t first = store.boxes.size();
	store.boxes.resize(first + p_count);
	store.spheres.resize(first + p_count);
	return first;
}

void send_clusters_to_gpu(BcClusters::Model *m) {
	RD *rd = RD::get_singleton();
	const auto make_list = [rd](const BcClusters::Source &p_source, const Vector<uint8_t> &p_indices, RID &r_buffer) {
		const uint32_t points = p_indices.size() / (short_indices(p_source) ? sizeof(uint16_t) : sizeof(uint32_t));
		r_buffer = rd->index_buffer_create(points, short_indices(p_source) ? RD::INDEX_BUFFER_FORMAT_UINT16 : RD::INDEX_BUFFER_FORMAT_UINT32, p_indices);
		return rd->index_array_create(r_buffer, 0, points);
	};
	m->shape.indices = make_list(m->color, m->indices, m->buffer);
	m->shape.indices_depth = m->own_depth ? make_list(m->depth, m->indices_depth, m->buffer_depth) : m->shape.indices;

	const uint32_t boxes = m->boxes.size();
	m->shape.count = m->fine_boxes;
	m->shape.count_detail = m->detail ? boxes : 0;
	m->shape.first = find_cluster_room(boxes);
	memcpy(store.boxes.ptr() + m->shape.first, m->boxes.ptr(), boxes * sizeof(BcClusters::Box));
	if (m->detail) {
		memcpy(store.spheres.ptr() + m->shape.first, m->spheres.ptr(), boxes * sizeof(BcClusters::Spheres));
	}
	if (store.boxes.size() > store.capacity) {
		store.capacity = Math::nearest_power_of_2_templated(MAX(store.boxes.size(), 8192u));
		for (RID *buffer : { &store.box_buffer, &store.sphere_buffer }) {
			if (buffer->is_valid()) {
				rd->free_rid(*buffer);
			}
		}
		store.box_buffer = rd->storage_buffer_create(store.capacity * sizeof(BcClusters::Box));
		rd->set_resource_name(store.box_buffer, "Boxes Of Triangle Clusters");
		rd->buffer_update(store.box_buffer, 0, store.boxes.size() * sizeof(BcClusters::Box), store.boxes.ptr());
		store.sphere_buffer = rd->storage_buffer_create(store.capacity * sizeof(BcClusters::Spheres));
		rd->set_resource_name(store.sphere_buffer, "Detail Of Triangle Clusters");
		rd->buffer_update(store.sphere_buffer, 0, store.spheres.size() * sizeof(BcClusters::Spheres), store.spheres.ptr());
	} else {
		rd->buffer_update(store.box_buffer, m->shape.first * sizeof(BcClusters::Box), boxes * sizeof(BcClusters::Box), m->boxes.ptr());
		if (m->detail) {
			rd->buffer_update(store.sphere_buffer, m->shape.first * sizeof(BcClusters::Spheres), boxes * sizeof(BcClusters::Spheres), m->spheres.ptr());
		}
	}
	m->bytes = m->indices.size() + m->indices_depth.size();
	if (m->detail) {
		store.ready_detail++;
		store.detail_bytes += m->bytes;
		store.detail_bytes -= m->bytes_estimated;
		m->bytes_estimated = 0;
	}
	store.ready++;
	store.index_bytes += m->bytes;
	m->boxes.reset();
	m->spheres.reset();
	m->indices = Vector<uint8_t>();
	m->indices_depth = Vector<uint8_t>();
}

void give_up_clusters(BcClusters::Model *m) {
	store.detail_bytes -= m->bytes_estimated;
	m->bytes_estimated = 0;
	m->state = BcClusters::Model::UNUSABLE;
}

// Looks whether the worker thread is ready. Returns false as long as it's still busy.
bool clusters_finished(BcClusters::Model *m) {
	using Model = BcClusters::Model;
	if (m->state != Model::SPLITTING) {
		return m->state != Model::READING;
	}
	if (!WorkerThreadPool::get_singleton()->is_task_completed(m->task)) {
		return false;
	}
	WorkerThreadPool::get_singleton()->wait_for_task_completion(m->task);
	m->task = WorkerThreadPool::INVALID_TASK_ID;
	for (Vector<uint8_t> &part : m->received) {
		part = Vector<uint8_t>();
	}
	if (m->worked) {
		m->state = Model::READY;
	} else {
		give_up_clusters(m);
	}
	store.busy--;
	return true;
}

void remove_cluster_orphans() {
	LocalVector<uint32_t> done;
	for (const KeyValue<uint32_t, BcClusters::Model *> &pair : store.models) {
		if (pair.value->orphan && clusters_finished(pair.value)) {
			done.push_back(pair.key);
		}
	}
	for (uint32_t number : done) {
		store.detail_bytes -= store.models[number]->bytes_estimated;
		memdelete(store.models[number]);
		store.models.erase(number);
	}
}
} // namespace

const BcClusters::Shape *BcClusters::request(Slot &r_slot, const Source &p_color, const Source *p_depth, bool p_detail) {
	if (likely(r_slot.model != nullptr)) {
		Model *model = r_slot.model;
		if (likely(model->state == Model::READY)) {
			return &model->shape;
		}
		if (model->state == Model::SPLITTING && clusters_finished(model) && model->state == Model::READY) {
			send_clusters_to_gpu(model);
			return &model->shape;
		}
		return nullptr;
	}

	const uint64_t frame = RSG::rasterizer->get_frame_number();
	if (frame != store.last_frame) {
		store.last_frame = frame;
		store.bytes_this_frame = 0;
		remove_cluster_orphans();
	}
	if (r_slot.first_asked == 0) {
		r_slot.first_asked = MAX(frame, uint64_t(1));
	}
	if (frame < r_slot.first_asked + MIN_CLUSTER_AGE) {
		return nullptr;
	}
	const uint32_t bytes = (p_detail ? p_color.bytes_points + p_color.bytes_attributes : bytes_of_points(p_color)) + bytes_of_indices(p_color) + (p_depth ? bytes_of_points(*p_depth) + bytes_of_indices(*p_depth) : 0);
	if (store.busy >= MAX_CLUSTER_BUSY || (store.bytes_this_frame > 0 && store.bytes_this_frame + bytes > MAX_CLUSTER_READ)) {
		return nullptr; // Again in a next frame.
	}

	const uint64_t bytes_estimated = p_detail ? 2 * uint64_t(bytes_of_indices(p_color) + (p_depth ? bytes_of_indices(*p_depth) : 0)) : 0;
	if (bytes_estimated > 0 && store.detail_bytes + bytes_estimated > MAX_CLUSTER_DETAIL) {
		if (frame != store.refused_frame) {
			store.refused_frame = frame;
			store.refused = 0;
		}
		store.refused++;
		return nullptr;
	}
	store.detail_bytes += bytes_estimated;

	Model *m = memnew(Model);
	m->number = store.next_number++;
	m->detail = p_detail && BcClusterLod::make != nullptr;
	m->bytes_estimated = bytes_estimated;
	m->color = p_color;
	if (p_depth != nullptr) {
		m->depth = *p_depth;
		m->own_depth = true;
	}
	r_slot.model = m;
	store.models[m->number] = m;
	if (p_color.triangles == 0 || p_color.vertices == 0 || (p_depth != nullptr && p_depth->triangles != p_color.triangles)) {
		give_up_clusters(m);
		return nullptr;
	}
	store.bytes_this_frame += bytes;
	store.busy++;
	const bool with_attributes = p_detail && p_color.attributes.is_valid() && p_color.bytes_attributes > 0;
	const int parts = p_depth != nullptr ? 4 : 2;
	m->on_its_way = parts + (with_attributes ? 1 : 0);
	RD *rd = RD::get_singleton();
	bool good = true;
	for (int part = 0; part < parts; part++) {
		const Source &source = part < 2 ? m->color : m->depth;
		const bool points = (part & 1) == 0;
		const uint32_t length = points ? (part == Model::POINTS && p_detail ? source.bytes_points : bytes_of_points(source)) : bytes_of_indices(source);
		good = good && rd->buffer_get_data_async(points ? source.points : source.indices, callable_mp_static(&cluster_part_received).bind(m->number, part), 0, length) == OK;
	}
	if (with_attributes) {
		good = good && rd->buffer_get_data_async(p_color.attributes, callable_mp_static(&cluster_part_received).bind(m->number, int(Model::ATTRIBUTES)), 0, p_color.bytes_attributes) == OK;
	}
	if (!good) {
		// An answer that still comes won't find this number anymore.
		store.models.erase(m->number);
		m->number = store.next_number++;
		store.models[m->number] = m;
		give_up_clusters(m);
		store.busy--;
	}
	return nullptr;
}

void BcClusters::remove(Slot &r_slot) {
	Model *m = r_slot.model;
	r_slot = Slot();
	if (m == nullptr) {
		return;
	}
	RD *rd = RD::get_singleton();
	for (RID buffer : { m->buffer, m->buffer_depth }) {
		if (buffer.is_valid()) {
			rd->free_rid(buffer); // Takes the index array along.
		}
	}
	if (m->shape.count > 0) {
		store.ready--;
		store.index_bytes -= m->bytes;
		if (m->detail) {
			store.ready_detail--;
			store.detail_bytes -= m->bytes;
		}
		store.unused.push_back({ m->shape.first, MAX(m->shape.count, m->shape.count_detail) });
	}
	if (m->state == Model::SPLITTING) {
		m->orphan = true;
		return;
	}
	if (m->state == Model::READING) {
		store.busy--;
	}
	store.detail_bytes -= m->bytes_estimated;
	store.models.erase(m->number);
	memdelete(m);
}

RID BcClusters::all_boxes() {
	return store.box_buffer;
}

RID BcClusters::all_spheres() {
	return store.sphere_buffer;
}

uint32_t BcClusters::count_models() {
	return store.ready;
}

uint32_t BcClusters::count_detail() {
	return store.ready_detail;
}

uint32_t BcClusters::count_refused() {
	return store.refused;
}

uint64_t BcClusters::video_memory() {
	return store.index_bytes + uint64_t(store.capacity) * (sizeof(Box) + sizeof(Spheres));
}

void BcClusters::finish() {
	for (KeyValue<uint32_t, Model *> &pair : store.models) {
		if (pair.value->task != WorkerThreadPool::INVALID_TASK_ID) {
			WorkerThreadPool::get_singleton()->wait_for_task_completion(pair.value->task);
		}
		memdelete(pair.value);
	}
	for (RID buffer : { store.box_buffer, store.sphere_buffer }) {
		if (buffer.is_valid()) {
			RD::get_singleton()->free_rid(buffer);
		}
	}
	store = ClusterStore();
}
