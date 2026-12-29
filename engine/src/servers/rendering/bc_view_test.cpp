/**************************************************************************/
/*  bc_view_test.cpp                                                      */
/**************************************************************************/
/*  Part of Bouldercat Engine, not of Godot Engine. MIT license.          */
/**************************************************************************/

#include "bc_view_test.h"

#ifdef BC_VIEW_TEST_AVX2

#include <immintrin.h>

bool BcViewTest::pays() {
	static const bool can = []() {
		__builtin_cpu_init();
		return bool(__builtin_cpu_supports("avx2"));
	}();
	return can;
}

__attribute__((target("avx2"))) void BcViewTest::look(const real_t *p_bounds, uint32_t p_count, uint8_t *r_inside) const {
	const __m256i six = _mm256_setr_epi32(-1, -1, -1, -1, -1, -1, 0, 0);
	for (uint32_t n = 0; n < p_count; n++) {
		const __m256 box = _mm256_maskload_ps(p_bounds + n * 6, six);
		uint64_t outside = 0;
		for (uint32_t i = 0; i < plane_count; i += 8) {
			const __m256 x = _mm256_mul_ps(_mm256_loadu_ps(normal_x + i), _mm256_permutevar8x32_ps(box, _mm256_loadu_si256((const __m256i *)(side_x + i))));
			const __m256 y = _mm256_mul_ps(_mm256_loadu_ps(normal_y + i), _mm256_permutevar8x32_ps(box, _mm256_loadu_si256((const __m256i *)(side_y + i))));
			const __m256 z = _mm256_mul_ps(_mm256_loadu_ps(normal_z + i), _mm256_permutevar8x32_ps(box, _mm256_loadu_si256((const __m256i *)(side_z + i))));
			const __m256 away = _mm256_sub_ps(_mm256_add_ps(_mm256_add_ps(x, y), z), _mm256_loadu_ps(distance + i));
			outside |= uint64_t(uint32_t(_mm256_movemask_ps(_mm256_cmp_ps(away, _mm256_setzero_ps(), _CMP_GE_OQ)))) << i;
		}
		uint32_t inside = 0;
		for (uint32_t i = 0; i < group_count; i++) {
			inside |= uint32_t((outside & groups[i]) == 0) << i;
		}
		r_inside[n] = inside;
	}
}

#else

bool BcViewTest::pays() {
	return false;
}

void BcViewTest::look(const real_t *p_bounds, uint32_t p_count, uint8_t *r_inside) const {
	for (uint32_t n = 0; n < p_count; n++) {
		const real_t *box = p_bounds + n * 6;
		r_inside[n] = 0;
		for (uint32_t i = 0; i < group_count; i++) {
			bool in = true;
			for (uint32_t j = 0; j < plane_count && in; j++) {
				in = !(groups[i] >> j & 1) || (normal_x[j] * box[side_x[j]] + normal_y[j] * box[side_y[j]] + normal_z[j] * box[side_z[j]]) - distance[j] < 0.0f;
			}
			r_inside[n] |= uint8_t(in) << i;
		}
	}
}

#endif
