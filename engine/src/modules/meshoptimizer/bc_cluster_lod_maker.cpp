/**************************************************************************/
/*  bc_cluster_lod_maker.cpp                                              */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_cluster_lod_maker.h"

#include <thirdparty/meshoptimizer/meshoptimizer.h>

#include <cfloat>
#include <cmath>
#include <cstring>

namespace {
constexpr uint32_t PER_STEP = 16; // About this many clusters go together. It may be a third more.
constexpr float NOT_ENOUGH = 0.85f; // If more than this part is left, a step is not worth it.
constexpr float SLOPPY_FACTOR = 2.0f; // Simplified without looking at connections: that looks worse than the deviation says.
constexpr float GONE_FACTOR = 19.0f; // Leaving out a wire of a centimeter is a deviation of a centimeter, but the whole wire is seen to vanish.
constexpr float THINNER = 0.08f; // If a step covers this much less of the image, it has to be almost a pixel small itself.

struct Piece {
	uint32_t first;
	uint32_t points;
	BcClusterLod::Sphere sphere;
	float area; // Square meters of the mesh itself that this stands for.
};

struct Maker {
	const BcClusterLod::Input &in;
	LocalVector<float> positions; // Three per vertex.
	LocalVector<uint32_t> place; // Vertices at the same place get the same number.
	LocalVector<uint8_t> locked; // In this step.
	LocalVector<uint8_t> permanent; // Per place: a cluster that isn't simplified further ends here, or another mesh joins here.

	// Only of the vertices that matter now, see simplify().
	LocalVector<uint32_t> local_number;
	LocalVector<uint32_t> local_points;
	LocalVector<uint32_t> local_indices;
	LocalVector<float> local_positions;
	LocalVector<float> local_attributes;
	LocalVector<uint8_t> local_locked;

	LocalVector<meshopt_Meshlet> meshlets;
	LocalVector<unsigned int> meshlet_points;
	LocalVector<unsigned char> meshlet_triangles;

	explicit Maker(const BcClusterLod::Input &p_in) :
			in(p_in) {}

	const float *p() const { return positions.ptr(); }
	static constexpr size_t STEP = 3 * sizeof(float);

	void split(const uint32_t *p_indices, uint32_t p_points, LocalVector<uint32_t> &r_indices, LocalVector<Piece> &r_pieces) {
		constexpr size_t MOST = BcClusterLod::MAX_TRIANGLES;
		constexpr size_t LEAST = MOST / 3;
		constexpr size_t VERTICES = 192;
		meshlets.resize(meshopt_buildMeshletsBound(p_points, VERTICES, LEAST));
		meshlet_points.resize(p_points);
		meshlet_triangles.resize(p_points);
		const size_t count = meshopt_buildMeshletsFlex(meshlets.ptr(), meshlet_points.ptr(), meshlet_triangles.ptr(), p_indices, p_points, p(), in.vertices, STEP, VERTICES, LEAST, MOST, 0.0f, 2.0f);
		for (size_t i = 0; i < count; i++) {
			const meshopt_Meshlet &meshlet = meshlets[i];
			meshopt_optimizeMeshlet(&meshlet_points[meshlet.vertex_offset], &meshlet_triangles[meshlet.triangle_offset], meshlet.triangle_count, meshlet.vertex_count);
			Piece piece;
			piece.first = r_indices.size();
			piece.points = meshlet.triangle_count * 3;
			for (uint32_t j = 0; j < piece.points; j++) {
				r_indices.push_back(meshlet_points[meshlet.vertex_offset + meshlet_triangles[meshlet.triangle_offset + j]]);
			}
			r_pieces.push_back(piece);
		}
	}

	float surface(const uint32_t *p_indices, uint32_t p_points) const {
		double sum = 0.0;
		for (uint32_t i = 0; i < p_points; i += 3) {
			const Vector3 &a = in.points[p_indices[i]];
			sum += (in.points[p_indices[i + 1]] - a).cross(in.points[p_indices[i + 2]] - a).length() * 0.5f;
		}
		return sum;
	}

	// About how much of its box looks covered, if everything is spread through it at random. So a wire that gets thinner
	// counts in full, the inside of a car hardly.
	float coverage(const LocalVector<uint32_t> &p_indices, float p_surface) const {
		Vector3 low = in.points[p_indices[0]];
		Vector3 high = low;
		for (uint32_t point : p_indices) {
			low = low.min(in.points[point]);
			high = high.max(in.points[point]);
		}
		const Vector3 size = high - low;
		const float box = 2.0f * (size.x * size.y + size.y * size.z + size.z * size.x);
		return box > 0.0f ? 1.0f - std::exp(-p_surface / box) : 1.0f;
	}

	BcClusterLod::Sphere own_sphere(const uint32_t *p_indices, uint32_t p_points) const {
		const meshopt_Bounds b = meshopt_computeClusterBounds(p_indices, p_points, p(), in.vertices, STEP);
		return { { b.center[0], b.center[1], b.center[2] }, b.radius, 0.0f };
	}

	// Around all of their spheres, so that a coarser version never comes before the fine one.
	static BcClusterLod::Sphere together(const Piece *p_pieces, uint32_t p_count) {
		const meshopt_Bounds b = meshopt_computeSphereBounds(p_pieces[0].sphere.middle, p_count, sizeof(Piece), &p_pieces[0].sphere.radius, sizeof(Piece));
		BcClusterLod::Sphere out = { { b.center[0], b.center[1], b.center[2] }, b.radius, 0.0f };
		for (uint32_t i = 0; i < p_count; i++) {
			const BcClusterLod::Sphere &sphere = p_pieces[i].sphere;
			const float dx = sphere.middle[0] - out.middle[0];
			const float dy = sphere.middle[1] - out.middle[1];
			const float dz = sphere.middle[2] - out.middle[2];
			out.radius = MAX(out.radius, std::sqrt(dx * dx + dy * dy + dz * dz) + sphere.radius);
			out.error = MAX(out.error, sphere.error);
		}
		out.radius *= 1.00001f; // Rounding.
		return out;
	}

	// Meshoptimizer counts a difference times the size of the piece it is on. This turns it into the meters that the texture shifts.
	float texture_weight(const LocalVector<uint32_t> &p_indices) const {
		double meters = 0.0;
		double on_texture = 0.0;
		double area = 0.0;
		for (uint32_t i = 0; i < p_indices.size(); i += 3) {
			for (uint32_t j = 0; j < 3; j++) {
				const uint32_t a = p_indices[i + j];
				const uint32_t b = p_indices[i + (j + 1) % 3];
				float sum = 0.0f;
				for (uint32_t k = 0; k < in.per_vertex; k++) {
					if (in.texture & (1u << k)) {
						const float difference = in.attributes[a * in.per_vertex + k] - in.attributes[b * in.per_vertex + k];
						sum += difference * difference;
					}
				}
				on_texture += std::sqrt(sum);
				meters += (in.points[a] - in.points[b]).length();
			}
			area += surface(&p_indices[i], 3);
		}
		const double triangle = std::sqrt(area / (p_indices.size() / 3) * 2.0);
		return on_texture > 0.0 && triangle > 0.0 ? float(meters / on_texture / triangle) : 0.0f;
	}

	// Puts neighbors together. Returns where each step begins, plus the end.
	void group(LocalVector<Piece> &r_pieces, const LocalVector<uint32_t> &p_indices, LocalVector<uint32_t> &r_limits) const {
		r_limits.clear();
		if (r_pieces.size() <= PER_STEP) {
			r_limits.push_back(0);
			r_limits.push_back(r_pieces.size());
			return;
		}
		LocalVector<unsigned int> counts;
		LocalVector<unsigned int> by_place;
		by_place.reserve(p_indices.size());
		for (const Piece &piece : r_pieces) {
			counts.push_back(piece.points);
			for (uint32_t i = 0; i < piece.points; i++) {
				by_place.push_back(place[p_indices[piece.first + i]]);
			}
		}
		LocalVector<unsigned int> step_of;
		step_of.resize(r_pieces.size());
		const size_t steps = meshopt_partitionClusters(step_of.ptr(), by_place.ptr(), by_place.size(), counts.ptr(), counts.size(), p(), in.vertices, STEP, PER_STEP);

		// Steps that are next to each other also follow each other in the list.
		LocalVector<float> heart;
		heart.resize(steps * 3);
		for (uint32_t i = 0; i < r_pieces.size(); i++) {
			memcpy(&heart[step_of[i] * 3], r_pieces[i].sphere.middle, STEP);
		}
		LocalVector<unsigned int> moved;
		moved.resize(steps);
		meshopt_spatialSortRemap(moved.ptr(), heart.ptr(), steps, STEP);

		r_limits.resize(steps + 1);
		for (uint32_t &limit : r_limits) {
			limit = 0;
		}
		for (unsigned int step : step_of) {
			r_limits[moved[step] + 1]++;
		}
		for (uint32_t i = 1; i < r_limits.size(); i++) {
			r_limits[i] += r_limits[i - 1];
		}
		LocalVector<uint32_t> where;
		where.resize(r_limits.size());
		memcpy(where.ptr(), r_limits.ptr(), where.size() * sizeof(uint32_t));
		LocalVector<Piece> out;
		out.resize(r_pieces.size());
		for (uint32_t i = 0; i < r_pieces.size(); i++) {
			out[where[moved[step_of[i]]]++] = r_pieces[i];
		}
		SWAP(r_pieces, out);
	}

	// Pieces of ground, road and city often are separate meshes side by side. If the edge of one gets coarser, its neighbor no
	// longer fits and a crack shows. So an open edge that is in a side of the box around the mesh stays as it is.
	void keep_borders() {
		Vector3 low = in.points[0];
		Vector3 high = in.points[0];
		for (uint32_t i = 1; i < in.vertices; i++) {
			low = low.min(in.points[i]);
			high = high.max(in.points[i]);
		}
		const float largest = MAX(high.x - low.x, high.z - low.z);
		LocalVector<uint8_t> side; // A bit per side.
		side.resize(in.vertices);
		memset(side.ptr(), 0, side.size());
		for (int axis = 0; axis < 3; axis += 2) {
			const float size = high[axis] - low[axis];
			if (size < largest * 0.01f) {
				continue; // A flat board is in its own side completely.
			}
			for (uint32_t i = 0; i < in.vertices; i++) {
				side[i] |= (in.points[i][axis] <= low[axis] + size * 1e-4f ? 1 : 0) << axis;
				side[i] |= (in.points[i][axis] >= high[axis] - size * 1e-4f ? 2 : 0) << axis;
			}
		}

		// A line with a triangle on one side only is an open edge.
		struct Line {
			uint64_t points;
			int32_t direction;
			bool operator<(const Line &p_other) const { return points < p_other.points; }
		};
		LocalVector<Line> lines;
		for (uint32_t i = 0; i < in.triangles * 3; i++) {
			const uint32_t from = in.indices[i];
			const uint32_t to = in.indices[i % 3 == 2 ? i - 2 : i + 1];
			if ((side[from] & side[to]) != 0 && place[from] != place[to]) {
				const bool forward = place[from] < place[to];
				lines.push_back({ forward ? uint64_t(place[from]) << 32 | place[to] : uint64_t(place[to]) << 32 | place[from], forward ? 1 : -1 });
			}
		}
		lines.sort();
		for (uint32_t i = 0; i < lines.size();) {
			const uint64_t points = lines[i].points;
			int32_t together = 0;
			for (; i < lines.size() && lines[i].points == points; i++) {
				together += lines[i].direction;
			}
			if (together != 0) {
				permanent[points >> 32] = 1;
				permanent[uint32_t(points)] = 1;
			}
		}
	}

	// What belongs to two steps may not move, or the coarse version of one no longer fits the fine version of the other.
	void lock_edges(const LocalVector<Piece> &p_pieces, const LocalVector<uint32_t> &p_limits, const LocalVector<uint32_t> &p_indices) {
		LocalVector<uint32_t> from;
		from.resize(in.vertices);
		memset(from.ptr(), 0, from.size() * sizeof(uint32_t));
		LocalVector<uint8_t> edge;
		edge.resize(in.vertices);
		memcpy(edge.ptr(), permanent.ptr(), edge.size());
		for (uint32_t step = 0; step + 1 < p_limits.size(); step++) {
			for (uint32_t i = p_limits[step]; i < p_limits[step + 1]; i++) {
				for (uint32_t j = 0; j < p_pieces[i].points; j++) {
					const uint32_t here = place[p_indices[p_pieces[i].first + j]];
					edge[here] |= from[here] != 0 && from[here] != step + 1;
					from[here] = step + 1;
				}
			}
		}
		for (uint32_t i = 0; i < in.vertices; i++) {
			locked[i] = (locked[i] & meshopt_SimplifyVertex_Protect) | (edge[place[i]] ? meshopt_SimplifyVertex_Lock : 0);
		}
	}

	void simplify(const LocalVector<uint32_t> &p_indices, LocalVector<uint32_t> &r_indices, float &r_error) {
		const size_t goal = p_indices.size() / 3 / 2 * 3;

		local_points.clear();
		local_indices.resize(p_indices.size());
		for (uint32_t i = 0; i < p_indices.size(); i++) {
			const uint32_t point = p_indices[i];
			if (local_number[point] == UINT32_MAX) {
				local_number[point] = local_points.size();
				local_points.push_back(point);
			}
			local_indices[i] = local_number[point];
		}
		const uint32_t count = local_points.size();
		local_positions.resize(count * 3);
		local_locked.resize(count);
		for (uint32_t i = 0; i < count; i++) {
			memcpy(&local_positions[i * 3], &positions[local_points[i] * 3], STEP);
			local_locked[i] = locked[local_points[i]];
			local_number[local_points[i]] = UINT32_MAX;
		}

		// Everything from the mean: with a texture that counts on for kilometers too little precision would be left.
		const uint32_t per_vertex = in.per_vertex;
		local_attributes.resize(count * per_vertex);
		double mean[BcClusterLod::MAX_ATTRIBUTES] = {};
		for (uint32_t point : local_points) {
			for (uint32_t j = 0; j < per_vertex; j++) {
				mean[j] += in.attributes[point * per_vertex + j];
			}
		}
		const float texture = in.texture != 0 ? texture_weight(p_indices) : 1.0f;
		float weight[BcClusterLod::MAX_ATTRIBUTES];
		for (uint32_t j = 0; j < per_vertex; j++) {
			mean[j] /= count;
			const float times = in.texture & (1u << j) ? texture : 1.0f;
			weight[j] = 1.0f;
			for (uint32_t i = 0; i < count; i++) {
				local_attributes[i * per_vertex + j] = (in.attributes[local_points[i] * per_vertex + j] - float(mean[j])) * times;
			}
		}

		constexpr unsigned int OPTIONS = meshopt_SimplifyErrorAbsolute | meshopt_SimplifyErrorClamped | meshopt_SimplifyPermissive;
		r_indices.resize(p_indices.size());
		r_error = 0.0f;
		r_indices.resize(meshopt_simplifyWithAttributes(r_indices.ptr(), local_indices.ptr(), local_indices.size(), local_positions.ptr(), count, STEP, local_attributes.ptr(), per_vertex * sizeof(float), weight, per_vertex, local_locked.ptr(), goal, FLT_MAX, OPTIONS, &r_error));
		for (uint32_t &point : r_indices) {
			point = local_points[point];
		}
		if (r_indices.size() > goal) {
			// Loose parts and difficult seams. Then without looking at connections, on a list of its own, because this goes over all vertices.
			LocalVector<float> loose;
			LocalVector<uint8_t> loose_locked;
			LocalVector<uint32_t> loose_indices;
			loose.resize(p_indices.size() * 3);
			loose_locked.resize(p_indices.size());
			loose_indices.resize(p_indices.size());
			for (uint32_t i = 0; i < p_indices.size(); i++) {
				memcpy(&loose[i * 3], &positions[p_indices[i] * 3], STEP);
				loose_locked[i] = locked[p_indices[i]] & meshopt_SimplifyVertex_Lock;
				loose_indices[i] = i;
			}
			float error = 0.0f;
			LocalVector<uint32_t> out;
			out.resize(p_indices.size());
			out.resize(meshopt_simplifySloppy(out.ptr(), loose_indices.ptr(), loose_indices.size(), loose.ptr(), loose_indices.size(), STEP, loose_locked.ptr(), goal, FLT_MAX, &error));
			error *= meshopt_simplifyScale(loose.ptr(), loose_indices.size(), STEP) * SLOPPY_FACTOR;
			if (out.size() < r_indices.size() * NOT_ENOUGH) {
				r_indices.resize(out.size());
				for (uint32_t i = 0; i < out.size(); i++) {
					r_indices[i] = p_indices[out[i]];
				}
				r_error = error;
			}
		}
		if (r_indices.is_empty()) {
			r_indices.push_back(p_indices[0]); // A step without clusters can't exist.
			r_indices.push_back(p_indices[1]);
			r_indices.push_back(p_indices[2]);
		}
	}
};
} // namespace

bool bc_make_cluster_lod(const BcClusterLod::Input &p_input, LocalVector<uint32_t> &r_indices, LocalVector<BcClusterLod::Cluster> &r_clusters) {
	r_indices.clear();
	r_clusters.clear();
	Maker m(p_input);
	m.positions.resize(p_input.vertices * 3);
	for (uint32_t i = 0; i < p_input.vertices; i++) {
		for (int j = 0; j < 3; j++) {
			m.positions[i * 3 + j] = p_input.points[i][j];
		}
	}
	m.place.resize(p_input.vertices);
	meshopt_generatePositionRemap(m.place.ptr(), m.p(), p_input.vertices, Maker::STEP);
	m.locked.resize(p_input.vertices);
	m.permanent.resize(p_input.vertices);
	memset(m.locked.ptr(), 0, m.locked.size());
	memset(m.permanent.ptr(), 0, m.permanent.size());
	m.keep_borders();
	m.local_number.resize(p_input.vertices);
	memset(m.local_number.ptr(), 0xff, m.local_number.size() * sizeof(uint32_t));
	for (uint32_t i = 0; i < p_input.vertices && p_input.seams != 0; i++) {
		const uint32_t first = m.place[i];
		for (uint32_t j = 0; first != i && j < p_input.per_vertex; j++) {
			if ((p_input.seams & (1u << j)) && p_input.attributes[i * p_input.per_vertex + j] != p_input.attributes[first * p_input.per_vertex + j]) {
				m.locked[i] |= meshopt_SimplifyVertex_Protect;
			}
		}
	}

	LocalVector<Piece> pieces;
	LocalVector<uint32_t> indices;
	m.split(p_input.indices, p_input.triangles * 3, indices, pieces);
	for (Piece &piece : pieces) {
		piece.sphere = m.own_sphere(&indices[piece.first], piece.points);
		piece.area = m.surface(&indices[piece.first], piece.points);
	}

	LocalVector<Piece> next;
	LocalVector<uint32_t> next_indices;
	LocalVector<uint32_t> limits;
	LocalVector<uint32_t> joined;
	LocalVector<uint32_t> fewer;
	uint32_t layer = 0;
	bool ever = false;
	while (!pieces.is_empty()) {
		m.group(pieces, indices, limits);
		m.lock_edges(pieces, limits, indices);
		next.clear();
		next_indices.clear();
		for (uint32_t step = 0; step + 1 < limits.size(); step++) {
			const uint32_t from = limits[step];
			const uint32_t count = limits[step + 1] - from;
			if (count == 0) {
				continue;
			}
			joined.clear();
			for (uint32_t i = from; i < from + count; i++) {
				for (uint32_t j = 0; j < pieces[i].points; j++) {
					joined.push_back(indices[pieces[i].first + j]);
				}
			}
			BcClusterLod::Sphere sphere = Maker::together(&pieces[from], count);
			float area = 0.0f;
			for (uint32_t i = from; i < from + count; i++) {
				area += pieces[i].area;
			}
			float area_now = 0.0f;
			bool done = pieces.size() == 1;
			if (!done) {
				float error = 0.0f;
				m.simplify(joined, fewer, error);
				done = fewer.size() > joined.size() * NOT_ENOUGH || !std::isfinite(error);
				area_now = m.surface(fewer.ptr(), fewer.size());
				const float gone = area > 0.0f ? CLAMP(1.0f - area_now / area, 0.0f, 1.0f) : 0.0f;
				sphere.error = MAX(sphere.error, error * (1.0f + GONE_FACTOR * gone * gone));
				const float before = m.coverage(joined, area);
				const float thinner = before > 0.0f ? 1.0f - m.coverage(joined, area_now) / before : 0.0f;
				sphere.error = MAX(sphere.error, (thinner - THINNER) * sphere.radius);
			}
			if (done) {
				sphere.error = INFINITY;
				for (uint32_t point : joined) {
					m.permanent[m.place[point]] = 1; // The fine version always stays here, so the neighbors have to keep fitting.
				}
			}
			for (uint32_t i = from; i < from + count; i++) {
				BcClusterLod::Cluster cluster;
				cluster.first = r_indices.size();
				cluster.points = pieces[i].points;
				cluster.layer = layer;
				cluster.own = pieces[i].sphere;
				cluster.parent = sphere;
				r_clusters.push_back(cluster);
				for (uint32_t j = 0; j < pieces[i].points; j++) {
					r_indices.push_back(indices[pieces[i].first + j]);
				}
			}
			if (!done) {
				const uint32_t first = next.size();
				m.split(fewer.ptr(), fewer.size(), next_indices, next);
				for (uint32_t i = first; i < next.size(); i++) {
					next[i].sphere = sphere;
					next[i].area = area_now > 0.0f ? area * m.surface(&next_indices[next[i].first], next[i].points) / area_now : 0.0f;
				}
				ever = true;
			}
		}
		SWAP(pieces, next);
		SWAP(indices, next_indices);
		layer++;
	}
	return ever;
}
