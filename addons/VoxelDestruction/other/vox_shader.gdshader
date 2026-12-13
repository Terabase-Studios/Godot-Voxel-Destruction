shader_type spatial;
render_mode cull_back, depth_draw_opaque;

const float EPSILON = 1.0 / 65536.0;
const int MAX_STEPS = 2048;

// --- Uniforms pushed by VoxObject.gd ---
// One 2D layer per chunk: width = chunk_size, height = chunk_size * chunk_size.
uniform sampler2DArray voxel_chunks : filter_nearest, repeat_disable;
// One texel per chunk: stores (layer + 1), 0 = no chunk.
uniform sampler3D chunk_index : filter_nearest, repeat_disable;
// Min chunk coordinate covered by the index texture.
uniform ivec3 chunk_origin = ivec3(0);
uniform int chunk_size = 0;
// Exact model size in voxels (not padded to whole chunks).
uniform ivec3 volume_size = ivec3(0);
// Size of the proxy box in local units. Set by the script to,
// which keeps it proportional to the volume so voxels render as cubes.
uniform vec3 volume_extent = vec3(1.0);
// ---------------------------------------

// 256x1 palette. Texel N holds the color of voxel id N.
uniform sampler2D palette : source_color, filter_nearest, repeat_disable;

// Proxy cube local position.
varying vec3 proxy_local_pos;


struct DDA {
    vec3 ray;
    vec3 entry;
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

// Returns the voxel id (palette index, 1-255) at `voxel` (grid-relative, in voxels), 0 if empty.
int sample_voxel(ivec3 voxel) {
    // Which chunk (absolute chunk coordinate), and where inside it.
    ivec3 chunk = voxel / chunk_size;
    ivec3 local = voxel - chunk * chunk_size;

    // Absolute chunk coordinate -> index texture coordinate.
    ivec3 index_pos = chunk - chunk_origin;
    if (any(lessThan(index_pos, ivec3(0))) ||
        any(greaterThanEqual(index_pos, textureSize(chunk_index, 0)))) {
        return 0;
    }

    // Chunk -> texture array layer (stored as layer + 1, 0 = empty).
    int layer = int(texelFetch(chunk_index, index_pos, 0).r + 0.5) - 1;
    if (layer < 0) {
        return 0;
    }

    // Chunk data layout: index = x + y * size + z * size * size,
    // stored as an image of width `size`, so row = y + z * size.
    ivec3 texel = ivec3(local.x, local.y + local.z * chunk_size, layer);
    // R8 texel: voxel id / 255.
    return int(texelFetch(voxel_chunks, texel, 0).r * 255.0 + 0.5);
}



void dda_init(
    out DDA dda,
    ivec3 res,
    vec3 entry,
    vec3 ray,
    vec3 ray_rec
) {
    dda.ray = ray;
    dda.entry = entry;

    ivec3 positive = ivec3(
        greaterThanEqual(ray, vec3(0.0))
    );

    dda.limit = positive * (res + ivec3(1)) - ivec3(1);

    vec3 entry_coord = entry * vec3(res);

    dda.position = clamp(
        ivec3(entry_coord),
        ivec3(0),
        res - ivec3(1)
    );

    vec3 fractional = entry_coord - vec3(dda.position);
    vec3 res_rec = 1.0 / vec3(res);

    dda.increment = abs(ray_rec) * res_rec;

    dda.offset = (
        vec3(positive) - fractional
    ) * ray_rec * res_rec;

    vec3 v = abs(entry - vec3(0.5));

    dda.mask = greaterThanEqual(
        v,
        max(v.yzx, v.zxy)
    );
}


bool dda_step(inout DDA dda) {

    dda.mask = lessThanEqual(
        dda.offset.xyz,
        min(dda.offset.yzx, dda.offset.zxy)
    );

    dda.offset += dda.increment * vec3(dda.mask);

    dda.position +=
        ivec3(sign(dda.ray)) *
        ivec3(dda.mask);

    return any(equal(dda.position, dda.limit));
}


vec3 dda_voxel_face_hit(
    DDA dda,
    vec3 res_rec
) {
    vec3 face_normal = vec3(dda.mask);

    vec3 negative = 0.5 * (
        vec3(1.0) - sign(dda.ray)
    );

    float t = dot(
        face_normal,
        (vec3(dda.position) + negative) * res_rec - dda.entry
    ) / dot(face_normal, dda.ray);

    return dda.entry + dda.ray * t;
}

void vertex() {
    proxy_local_pos = VERTEX;
}

void fragment() {
    // Camera position in local coordinates.
    vec3 camera_world = INV_VIEW_MATRIX[3].xyz;

    vec3 camera_local = (
        inverse(MODEL_MATRIX) *
        vec4(camera_world, 1.0)
    ).xyz;

    // Convert proxy position and camera position
    // into unit-cube coordinates [0, 1].
    vec3 entry = proxy_local_pos / volume_extent + vec3(0.5);
    vec3 origin = camera_local / volume_extent + vec3(0.5);

    // Construct ray.
    vec3 ray = normalize(entry - origin);

    vec3 safe_ray = vec3(
        safe_component(ray.x),
        safe_component(ray.y),
        safe_component(ray.z)
    );

    vec3 ray_rec = 1.0 / safe_ray;

    // Initialize DDA.
    DDA dda;

    dda_init(
        dda,
        volume_size,
        entry,
        ray,
        ray_rec
    );

    vec3 res_rec = 1.0 / vec3(volume_size);

    int voxel_id = 0;
    vec3 hit_point = entry;

    // Traverse voxels.
    for (int i = 0; i < MAX_STEPS; i++) {

        voxel_id = sample_voxel(dda.position);
        if (voxel_id > 0) {

            hit_point = dda_voxel_face_hit(
                dda,
                res_rec
            );

            break;
        }

        if (dda_step(dda)) {
            break;
        }
    }

    if (voxel_id == 0) {
        discard;
    }

    // Color from the palette.
    ALBEDO = texelFetch(palette, ivec2(voxel_id, 0), 0).rgb;

    // Face normal of the hit voxel .
    vec3 local_normal = -sign(ray) * vec3(dda.mask);
    NORMAL = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(local_normal, 0.0)).xyz);

    // Calculate actual voxel intersection depth.
    vec3 hit_local = (hit_point - vec3(0.5)) * volume_extent;

    vec3 hit_view = (VIEW_MATRIX * MODEL_MATRIX * vec4(hit_local, 1.0)).xyz;

    vec4 hit_clip = PROJECTION_MATRIX * vec4(hit_view, 1.0);
    DEPTH = hit_clip.z / hit_clip.w;
}