shader_type spatial;
render_mode cull_front, blend_mix, depth_draw_opaque;

const float EPSILON = 1.0 / 32768.0;
const int MAX_STEPS = 2048;

// --- Uniforms pushed by VoxObject.gd ---
uniform sampler2DArray voxel_chunks : filter_nearest, repeat_disable;
uniform sampler3D chunk_index : filter_nearest, repeat_disable;
uniform ivec3 chunk_origin = ivec3(0);
uniform int chunk_size = 0;
uniform ivec3 volume_size = ivec3(0);
uniform vec3 volume_extent = vec3(1.0);
// ---------------------------------------

uniform sampler2D palette : source_color, filter_nearest, repeat_disable;
uniform sampler2D material_palette : filter_nearest, repeat_disable;

varying vec3 proxy_local_pos;
varying vec3 camera_local_pos;

struct DDA {
	vec3 ray;
	vec3 entry;
	ivec3 step_dir;
	ivec3 limit;
	vec3 increment;
	vec3 offset;
	ivec3 position;
	bvec3 mask;
};

// Returns the voxel-array layer for a chunk, or -1 if the chunk is empty/out-of-bounds.
int get_chunk_layer(ivec3 chunk, ivec3 index_dim) {
	ivec3 index_pos = chunk - chunk_origin;
	if (any(lessThan(index_pos, ivec3(0))) || any(greaterThanEqual(index_pos, index_dim))) {
		return -1;
	}

	return int(texelFetch(chunk_index, index_pos, 0).r + 0.5) - 1;
}

// Reads a voxel after its local coordinates and chunk layer have been resolved.
int sample_voxel(ivec3 local, int layer) {
	ivec3 texel = ivec3(local.x, local.y + local.z * chunk_size, layer);
	return int(texelFetch(voxel_chunks, texel, 0).r * 255.0 + 0.5);
}

void dda_init(
	out DDA dda,
	ivec3 res,
	vec3 res_f,
	vec3 res_rec,
	vec3 entry,
	vec3 ray,
	vec3 ray_rec
) {
	dda.ray = ray;
	dda.entry = entry;
	dda.step_dir = ivec3(sign(ray));

	ivec3 positive = ivec3(greaterThanEqual(ray, vec3(0.0)));
	dda.limit = positive * (res + ivec3(1)) - ivec3(1);

	vec3 entry_coord = entry * res_f;
	dda.position = clamp(ivec3(entry_coord), ivec3(0), res - ivec3(1));

	vec3 fractional = entry_coord - vec3(dda.position);
	dda.increment = abs(ray_rec) * res_rec;
	dda.offset = (vec3(positive) - fractional) * ray_rec * res_rec;

	vec3 v = abs(entry - vec3(0.5));
	dda.mask = greaterThanEqual(v, max(v.yzx, v.zxy));
}

// Reinitialize the voxel DDA just inside the next chunk boundary. This lets empty
// chunks cost one index lookup instead of one voxel-array lookup per voxel.
bool jump_empty_chunk(
	inout DDA dda,
	ivec3 chunk,
	vec3 ray_start,
	vec3 ray,
	vec3 ray_rec,
	vec3 res_f,
	vec3 res_rec
) {
	ivec3 positive = ivec3(greaterThan(dda.step_dir, ivec3(0)));
	ivec3 boundary_voxel = min((chunk + positive) * chunk_size, volume_size);
	vec3 boundary = vec3(boundary_voxel) / res_f;
	vec3 t_axis = vec3(1e20);
	for (int axis = 0; axis < 3; axis++) {
		if (dda.step_dir[axis] != 0) {
			t_axis[axis] = (boundary[axis] - ray_start[axis]) / ray[axis];
		}
	}
	float t_exit = min(t_axis.x, min(t_axis.y, t_axis.z));
	if (t_exit < 0.0 || t_exit > 1e19) {
		return false;
	}

	float epsilon_t = EPSILON / max(max(abs(ray.x), abs(ray.y)), max(abs(ray.z), EPSILON));
	vec3 next_entry = ray_start + ray * (t_exit + epsilon_t);
	if (any(lessThan(next_entry, vec3(0.0))) || any(greaterThanEqual(next_entry, vec3(1.0)))) {
		return false;
	}
	dda_init(dda, volume_size, res_f, res_rec, next_entry, ray, ray_rec);
	dda.mask = lessThanEqual(abs(t_axis - vec3(t_exit)), vec3(EPSILON));
	return true;
}

bool dda_step(inout DDA dda) {
	dda.mask = lessThanEqual(dda.offset, min(dda.offset.yzx, dda.offset.zxy));
	vec3 m = vec3(dda.mask);
	dda.offset += dda.increment * m;
	dda.position += dda.step_dir * ivec3(dda.mask);
	return any(equal(dda.position, dda.limit));
}

vec3 dda_voxel_face_hit(
	DDA dda,
	vec3 res_rec,
	bool is_initial_hit
) {
	vec3 face_axis = is_initial_hit ? vec3(0.0) : vec3(dda.mask);
	float axis_sum = face_axis.x + face_axis.y + face_axis.z;

	if (axis_sum > 1.0) {
		if (face_axis.x > 0.5) {
			face_axis = vec3(1.0, 0.0, 0.0);
		} else if (face_axis.y > 0.5) {
			face_axis = vec3(0.0, 1.0, 0.0);
		} else {
			face_axis = vec3(0.0, 0.0, 1.0);
		}
	}

	if (axis_sum < 0.5) {
		return dda.entry;
	}

	vec3 negative = 0.5 * (vec3(1.0) - vec3(dda.step_dir));
	float denom = dot(face_axis, dda.ray);
	if (abs(denom) < EPSILON) {
		return dda.entry;
	}

	float t = dot(
		face_axis,
		(vec3(dda.position) + negative) * res_rec - dda.entry
	) / denom;

	return dda.entry + dda.ray * max(t, 0.0);
}

void vertex() {
	proxy_local_pos = VERTEX / volume_extent + vec3(0.5);
	vec3 camera_world = INV_VIEW_MATRIX[3].xyz;
	vec3 camera_local = (inverse(MODEL_MATRIX) * vec4(camera_world, 1.0)).xyz;
	camera_local_pos = camera_local / volume_extent + vec3(0.5);
}

void fragment() {
	vec3 exit_pos = proxy_local_pos;
	vec3 origin = camera_local_pos;

	vec3 ray = normalize(exit_pos - origin);
	vec3 inv_dir = 1.0 / ray;
	vec3 ray_rec = clamp(inv_dir, vec3(-1.0 / EPSILON), vec3(1.0 / EPSILON));

	// Slab intersection with [0, 1]^3.
	vec3 t0 = -origin * inv_dir;
	vec3 t1 = (vec3(1.0) - origin) * inv_dir;
	vec3 tmin = min(t0, t1);
	float t_enter = max(max(tmin.x, tmin.y), tmin.z);

	vec3 ray_start = (t_enter <= 0.0) ? origin : (origin + ray * (t_enter + EPSILON));

	vec3 res_f = vec3(volume_size);
	vec3 res_rec = 1.0 / res_f;
	ivec3 index_dim = textureSize(chunk_index, 0);

	DDA dda;
	dda_init(dda, volume_size, res_f, res_rec, ray_start, ray, ray_rec);

	float transmittance = 1.0;
	float accumulated_alpha = 0.0;
	vec3 accumulated_color = vec3(0.0);
	vec3 accumulated_material = vec3(0.0);
	vec3 hit_point = ray_start;
	ivec3 hit_step_dir = ivec3(0);
	bvec3 hit_mask = bvec3(false);
	bool found_hit = false;
	int previous_voxel_id = 0;
	ivec3 cached_chunk = ivec3(-1);
	int cached_layer = -1;
	bool at_segment_start = true;
	ivec3 voxel_chunk = dda.position / chunk_size;
	ivec3 local_voxel = dda.position - voxel_chunk * chunk_size;

	for (int i = 0; i < MAX_STEPS; i++) {
		if (any(notEqual(voxel_chunk, cached_chunk))) {
			cached_chunk = voxel_chunk;
			cached_layer = get_chunk_layer(voxel_chunk, index_dim);
		}
		if (cached_layer < 0) {
			if (!jump_empty_chunk(dda, voxel_chunk, ray_start, ray, ray_rec, res_f, res_rec)) {
				break;
			}
			voxel_chunk = dda.position / chunk_size;
			local_voxel = dda.position - voxel_chunk * chunk_size;
			cached_chunk = ivec3(-1);
			previous_voxel_id = 0;
			at_segment_start = true;
			continue;
		}

		int voxel_id = sample_voxel(local_voxel, cached_layer);
		bool new_material_run = voxel_id != previous_voxel_id;
		previous_voxel_id = voxel_id;
		if (new_material_run) {
			vec4 voxel_color = texelFetch(palette, ivec2(voxel_id, 0), 0);
			float voxel_alpha = clamp(voxel_color.a, 0.0, 1.0);
			if (voxel_alpha > 0.0) {
				if (!found_hit) {
					hit_point = dda_voxel_face_hit(dda, res_rec, at_segment_start);
					hit_step_dir = dda.step_dir;
					hit_mask = dda.mask;
					found_hit = true;
				}
				float contribution = transmittance * voxel_alpha;
				vec3 voxel_material = texelFetch(material_palette, ivec2(voxel_id, 0), 0).rgb;
				accumulated_color += voxel_color.rgb * contribution;
				accumulated_material += voxel_material * contribution;
				accumulated_alpha += contribution;
				transmittance *= 1.0 - voxel_alpha;
				if (transmittance < 0.01) {
					break;
				}
			}
		}

		if (dda_step(dda)) {
			break;
		}
		ivec3 voxel_delta = dda.step_dir * ivec3(dda.mask);
		local_voxel += voxel_delta;
		ivec3 crossed_low = ivec3(lessThan(local_voxel, ivec3(0)));
		ivec3 crossed_high = ivec3(greaterThanEqual(local_voxel, ivec3(chunk_size)));
		voxel_chunk += crossed_high - crossed_low;
		local_voxel += crossed_low * chunk_size - crossed_high * chunk_size;
		at_segment_start = false;
	}

	if (!found_hit || accumulated_alpha <= 0.0) {
		ALBEDO = vec3(0.0);
		ALPHA = 0.0;
		discard;
	}

	vec3 resolved_material = accumulated_material / accumulated_alpha;
	ALBEDO = accumulated_color / accumulated_alpha;
	ALPHA = accumulated_alpha;
	METALLIC = resolved_material.r;
	ROUGHNESS = resolved_material.g;
	EMISSION = ALBEDO * resolved_material.b;

	vec3 local_normal = -vec3(hit_step_dir) * vec3(hit_mask);
	NORMAL = normalize(mat3(VIEW_MATRIX) * MODEL_NORMAL_MATRIX * local_normal);

	vec3 hit_local = (hit_point - vec3(0.5)) * volume_extent;
	vec3 hit_view = (VIEW_MATRIX * MODEL_MATRIX * vec4(hit_local, 1.0)).xyz;
	LIGHT_VERTEX = hit_view;

	vec4 hit_clip = PROJECTION_MATRIX * vec4(hit_view, 1.0);

	float ndc_z = hit_clip.z / hit_clip.w;
#if defined(CURRENT_RENDERER) && (CURRENT_RENDERER == RENDERER_COMPATIBILITY)
	DEPTH = ndc_z * 0.5 + 0.5;
#else
	DEPTH = clamp(ndc_z, 0.0, 1.0);
#endif
}
