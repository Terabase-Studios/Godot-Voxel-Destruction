shader_type spatial;
render_mode cull_front, depth_draw_opaque;

const float EPSILON = 1.0 / 32768.0;
const int MAX_STEPS = 2048;

uniform sampler2DArray voxel_chunks : filter_nearest, repeat_disable;
uniform sampler3D chunk_index : filter_nearest, repeat_disable;
uniform ivec3 chunk_origin = ivec3(0);
uniform int chunk_size = 0;
uniform ivec3 volume_size = ivec3(0);
uniform vec3 volume_extent = vec3(1.0);

varying vec3 proxy_local_pos;
varying vec3 camera_local_pos;
varying vec3 camera_local_direction;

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

float safe_component(float v) {
	if (abs(v) < EPSILON) {
		return v < 0.0 ? -EPSILON : EPSILON;
	}
	return v;
}

int sample_voxel(ivec3 voxel, ivec3 index_dim) {
	if (any(lessThan(voxel, ivec3(0))) || any(greaterThanEqual(voxel, volume_size))) {
		return 0;
	}

	ivec3 chunk = voxel / chunk_size;
	ivec3 local = voxel - chunk * chunk_size;
	ivec3 index_pos = chunk - chunk_origin;
	if (any(lessThan(index_pos, ivec3(0))) || any(greaterThanEqual(index_pos, index_dim))) {
		return 0;
	}

	int layer = int(texelFetch(chunk_index, index_pos, 0).r + 0.5) - 1;
	if (layer < 0) {
		return 0;
	}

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

bool dda_step(inout DDA dda) {
	dda.mask = lessThanEqual(dda.offset, min(dda.offset.yzx, dda.offset.zxy));
	vec3 m = vec3(dda.mask);
	dda.offset += dda.increment * m;
	dda.position += dda.step_dir * ivec3(dda.mask);
	return any(equal(dda.position, dda.limit));
}

vec3 dda_voxel_face_hit(DDA dda, vec3 res_rec, bool is_initial_hit) {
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

	float t = dot(face_axis, (vec3(dda.position) + negative) * res_rec - dda.entry) / denom;
	return dda.entry + dda.ray * max(t, 0.0);
}

void vertex() {
	proxy_local_pos = VERTEX;
	mat4 inverse_model = inverse(MODEL_MATRIX);
	camera_local_pos = (inverse_model * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
	camera_local_direction = (inverse_model * vec4(CAMERA_DIRECTION_WORLD, 0.0)).xyz / volume_extent;
}

void fragment() {
	if (chunk_size <= 0 || any(lessThanEqual(volume_size, ivec3(0)))) {
		discard;
	}

	vec3 exit_pos = proxy_local_pos / volume_extent + vec3(0.5);
	vec3 origin = camera_local_pos / volume_extent + vec3(0.5);
	bool orthographic = abs(PROJECTION_MATRIX[3][3]) > 0.5;

	vec3 ray;
	vec3 ray_start;
	if (orthographic) {
		ray = normalize(camera_local_direction);
		vec3 ray_rec_ortho = 1.0 / vec3(
			safe_component(ray.x), safe_component(ray.y), safe_component(ray.z)
		);
		vec3 negative = 0.5 * (vec3(1.0) - sign(ray));
		vec3 t_to_front = (exit_pos - negative) * ray_rec_ortho;
		float t_front = min(t_to_front.x, min(t_to_front.y, t_to_front.z));
		ray_start = exit_pos - ray * t_front + ray * EPSILON;
	} else {
		ray = normalize(exit_pos - origin);
		vec3 inv_dir = vec3(
			1.0 / safe_component(ray.x),
			1.0 / safe_component(ray.y),
			1.0 / safe_component(ray.z)
		);
		vec3 t0 = -origin * inv_dir;
		vec3 t1 = (vec3(1.0) - origin) * inv_dir;
		vec3 tmin = min(t0, t1);
		float t_enter = max(max(tmin.x, tmin.y), tmin.z);
		ray_start = (t_enter <= 0.0) ? origin : (origin + ray * (t_enter + EPSILON));
	}

	vec3 safe_ray = vec3(
		safe_component(ray.x),
		safe_component(ray.y),
		safe_component(ray.z)
	);
	vec3 ray_rec = 1.0 / safe_ray;
	vec3 res_f = vec3(volume_size);
	vec3 res_rec = 1.0 / res_f;
	ivec3 index_dim = textureSize(chunk_index, 0);

	DDA dda;
	dda_init(dda, volume_size, res_f, res_rec, ray_start, ray, ray_rec);

	int voxel_id = 0;
	vec3 hit_point = ray_start;
	for (int i = 0; i < MAX_STEPS; i++) {
		voxel_id = sample_voxel(dda.position, index_dim);
		if (voxel_id > 0) {
			hit_point = dda_voxel_face_hit(dda, res_rec, i == 0);
			break;
		}
		if (dda_step(dda)) {
			break;
		}
	}

	if (voxel_id == 0) {
		discard;
	}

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
