#version 330 core

in vec2 frag_uv;
layout (location = 0) out vec4 frag_color;
layout (location = 1) out float frag_depth;

uniform sampler2D screen_texture;
uniform sampler2D depth_texture;
uniform sampler2D shadowmap_texture;
uniform sampler2D macroshadowmap_texture;
uniform sampler2D esm_shadowmap_texture;
uniform sampler2D blue_noise_texture;
uniform sampler2D atmo_transmittance_lut_texture;
uniform sampler2D atmo_irradiance_lut_texture;

uniform sampler2D volumetric_history_texture;

uniform sampler3D base_cloud_noise;
uniform sampler3D detail_cloud_noise;
uniform sampler3D perlin_cloud_noise;
uniform sampler3D atmo_scatter_lut_texture;

uniform mat4 prev_projection_matrix;
uniform mat4 prev_view_matrix;
uniform mat4 projection_matrix;
uniform mat4 view_matrix;

uniform mat4 inv_projection_matrix;
uniform mat4 inv_view_matrix;

uniform mat4 shadowmap_matrix;
uniform mat4 macroshadowmap_matrix;

uniform vec3 light_pos;

uniform int frame_number;

uniform float cloud_dome_radius;

const float cloud_layer_thickness = 800;//3600;//(186-10);
// const float cloud_layer_thickness = 10000;//3600;//(186-10);
const float cloud_height_base = 2400;
float cloud_height_apex = cloud_height_base+cloud_layer_thickness;
// const float cloud_dome_radius = 1000000;
vec3 cloud_dome_position = vec3(0, -(cloud_dome_radius-cloud_height_base), 0);
float actual_cloud_height_base = cloud_dome_radius;
float actual_cloud_height_apex = cloud_dome_radius + cloud_layer_thickness;
// vec3 atmosphere_position = vec3(cloud_dome_position.x, -1000000-2000, cloud_dome_position.z);
// float atmosphere_thickness = 170000;
// float atmosphere_thickness = 55000;//300000;//70000;
const float planet_radius = #import("./assets/game_variables.txt:planet_radius");
const vec3 atmosphere_position = #import("./assets/game_variables.txt:atmosphere_position");

const float atmosphere_thickness = planet_radius*#import("./assets/bruneton_variables.txt:atmo_earthr_ratio");
// const float cloud_minimum_height = -3500;

const float esm_k = #import("./assets/game_variables.txt:esm_k");
const float mu_s_min = #import("./assets/bruneton_variables.txt:mu_s_min");//-0.5; // Minimum sun angle baked


const vec3 light_densities = #import("./assets/bruneton_variables.txt:light_densities")*100/atmosphere_thickness;
const vec3 mie_density = vec3(#import("./assets/bruneton_variables.txt:mie_density")*100/atmosphere_thickness);//0.636*100/atmosphere_thickness);//1000.5);

ivec3 base_cloud_noise_size = ivec3(128*6, 3, 128*6);
// ivec3 base_cloud_noise_size = ivec3(8192, 1, 4096);
// ivec3 base_cloud_noise_size = ivec3(128*24, 4, 128*24);
// ivec3 base_cloud_noise_size = ivec3(4096, 2, 4096);
float bb_side = 18000;
// vec3 sky_bounding_box = vec3(bb_side, cloud_height_apex+100, bb_side);
// vec3 sky_bounding_box = vec3(1000000, 1000000, 1000000);
vec3 sky_bounding_box = vec3(planet_radius*2, planet_radius*2, planet_radius*2)*2;
// ivec3 base_cloud_noise_size = ivec3(64);

#define STEPS_CLOUDS 128//64
#define STEPS_CLOUDS_LIGHTING 5
#define CLOUD_DENSITY 0.2168
#define CLOUD_LIGHT_DENSITY 0.31//2.018
#define CLOUD_STEP_LENGTH 10.5
#define CLOUD_LARGE_STEP_LENGTH 800//265.5
#define CLOUD_LIGHT_STEP_LENGTH 100//1570.6
#define MIN_DENSITY 0//0.012//0.01
#define SUN_INTENSITY 5.6//0

#define BACKSCATTER_MIN 0.15
#define BACKSCATTER_MAX 0.65

#define EXTINCTION_FACTOR 0.5
#define SCATTERING_FACTOR (EXTINCTION_FACTOR-0.0001)

#define POWDER_FACTOR 14//30.0//7.01
#define POWDER_STRENGTH 1.6//0.6

#define TEMPORAL_ACCUMULATION_ENABLED true

const float PI = 3.141592653589793;

vec3 project_position(vec3 p, mat4 proj_view) {
  vec4 v = proj_view * vec4(p, 1);
  return v.xyz / v.w;
}

//	Simplex 3D Noise 
//	by Ian McEwan, Stefan Gustavson (https://github.com/stegu/webgl-noise)
//
vec4 permute(vec4 x){return mod(((x*34.0)+1.0)*x, 289.0);}
vec4 taylorInvSqrt(vec4 r){return 1.79284291400159 - 0.85373472095314 * r;}

float rand_hash(vec2 p) {
  return fract(sin(dot(p.xy ,vec2(12.9898,78.233))) * 43758.5453);
}

float remap(float v, float fmin, float fmax, float tmin, float tmax) {
  return tmin + (tmax - tmin) * (v - fmin) / (fmax - fmin);
}

float lerp(float a, float b, float t) {
  return a + (b-a) * t;
}

vec2 rand_vec(vec2 p) {
	return (vec2(
		rand_hash(p) * 2.0 - 1.0, 
		rand_hash(p + vec2(1, 2343)) * 2.0 - 1.0
	));
}

float noisetwod(vec2 p) {
	vec2 f = fract(p);
	vec2 br = ceil(p);
	vec2 bl = br - vec2(1, 0);
	vec2 tl = bl + vec2(0, 1);
	vec2 tr = tl + vec2(1, 0);
	
	vec2 brn = rand_vec(br);
	vec2 bln = rand_vec(bl);
	vec2 tln = rand_vec(tl);
	vec2 trn = rand_vec(tr);
	
	float brv = dot(brn, (p - br));
	float blv = dot(bln, (p - bl));
	float trv = dot(trn, (p - tr));
	float tlv = dot(tln, (p - tl));
	
	float bn = lerp(blv, brv, f.x);
	float tn = lerp(tlv, trv, f.x);
	
	float v = lerp(bn, tn, f.y);
	return v * 0.5 + 0.5;
}

vec2 snoise(vec3 v){ return texture(base_cloud_noise, v).rg; }
float dnoise(vec3 p) { return texture(detail_cloud_noise, p).r; }
float pnoise(vec3 p) { return texture(perlin_cloud_noise, p).r; }

const float golden_ratio = 1.61803398875;

float rand(vec2 co){
  vec2 res = textureSize(screen_texture, 0);
  float aspect = res.x / res.y;
  float frame_offset = 0;
// #if (TEMPORAL_ACCUMULATION_ENABLED == true)
  frame_offset = fract(float(frame_number) * golden_ratio); 
// #endif
  co.x *= aspect;
  return fract(texture(blue_noise_texture, co * 7.3327486 + frame_offset * 10).r * 100 + frame_offset);
}

vec3 rand_vec_three(vec2 p) {
	return (vec3(
		rand_hash(p) * 2.0 - 1.0, 
		rand_hash(p + vec2(1, 2343)) * 2.0 - 1.0,
		rand_hash(p + vec2(-23425, 675)) * 2.0 - 1.0
	));
}

float Ei( float z )
{
  return 0.5772156649015328606065 + log( 1e-4 + abs(z) ) + z * (1.0 + z * (0.25 + z * ( (1.0/18.0) + z * ( (1.0/96.0) + z *
            (1.0/600.0) ) ) ) ); // For x!=0
}

// #define AMPLITUDE_FACTOR 0.3
// #define FREQUENCY_FACTOR 4.5
// #define DENSITY_FACTOR 0.6
// #define DENSITY_BIAS -0.2
#define CLOUD_SCALE 100
#define BASE_FREQUENCY_FACTOR 0.06
#define AMPLITUDE_FACTOR 0.2
#define FREQUENCY_FACTOR 1.2
#define DENSITY_FACTOR 0.9
#define DENSITY_BIAS -0.5
#define COVERAGE_BIAS -1//0.54
#define CLOUD_DRIFT_SPEED 0.6

float get_height_mask(float y, float layerMin, float layerMax, float feather) {
    float bottomFade = smoothstep(layerMin, layerMin + feather, y);
    float topFade = 1.0 - smoothstep(layerMax - feather, layerMax, y);
    return bottomFade * topFade;
}

vec2 dirToEquirect(vec3 v)
{
    v = normalize(v);
    float lon = atan(v.z, v.x);                 // [-PI, PI]
    float lat = asin(clamp(v.y, -1.0, 1.0));    // [-PI/2, PI/2]
    return vec2(lon / (2.0 * PI) + 0.5,
                lat / PI + 0.5);
}

vec3 get_ambient_color_from_sky(vec3 light_dir, vec3 p) {
  float mu_s = (dot(light_dir, normalize(p-atmosphere_position))+1)*0.5;
  float r = (length(p-atmosphere_position) - planet_radius) / atmosphere_thickness;
  return texture(atmo_irradiance_lut_texture, vec2(clamp(mu_s, 0, 1), clamp(r, 0, 1))).rgb;
}

vec2 sample_cloud_density(vec3 p) {
  float y = length(cloud_dome_position-p) - cloud_dome_radius;
  // float y = p.y - cloud_height_base;// - 100;

  float cloud_drift = float(frame_number) * 0.2 + 1e5;
  p.x += cloud_drift;
  p.x += cloud_drift * 10;
  p.z += cloud_drift * 7.32;
  // vec2 equi = dirToEquirect(p);
  // p.x = equi.x;
  // p.z = equi.y;
  float width_to_height = base_cloud_noise_size.x / base_cloud_noise_size.y;
  float depth_to_height = base_cloud_noise_size.z / base_cloud_noise_size.y;
  vec3 base_p = vec3(
      p.x / (cloud_layer_thickness * width_to_height),
      y / cloud_layer_thickness,
      p.z / (cloud_layer_thickness * depth_to_height)
    );

  vec2 n = snoise(base_p);

  float sdf_step_length = 0;

  if (n.g > 0) {
    float max_dist = abs(n.g) * length(vec3(base_cloud_noise_size));
    float cell_size = cloud_layer_thickness / float(base_cloud_noise_size.y); 

    sdf_step_length = max(max_dist * cell_size, 0);
  }
  if (n.r > 0) {
    vec3 detail_p = vec3(p.x, y, p.z) / cloud_layer_thickness;
    detail_p += vec3(cloud_drift, -cloud_drift * 0.3, cloud_drift) * (1/cloud_layer_thickness);

    float d = pow(dnoise(detail_p * 0.5), 1) * 1.4;
    // d += dnoise(detail_p * 1.5) * 1.6;
    // // // d += (dnoise(detail_p * 1.8)) * 2.4;
    // // d += dnoise(detail_p * 3.5) * 0.9;
    // // d += dnoise(detail_p * 3.9) * 0.9 * pnoise(detail_p * 0.3);
    detail_p += vec3(cloud_drift*0.4, -cloud_drift * 0.3, cloud_drift*0.4) * (0.005);
    d += (1-dnoise(detail_p * 1.3)) * 0.8;
    // d += pnoise(detail_p * 2) * 1;
    // d += pnoise(detail_p * 5) * 1;
    // d += (1-dnoise(detail_p * 5)) * 1 * get_height_mask(y, 0, (cloud_height_apex - cloud_height_base) * 0.3, 100);

    n.r = clamp(n.r-d*0.08, 0, 1);
    // n.r *= get_height_mask(y, 0, cloud_layer_thickness, 100);
    // n.r *= 0.18;
    // n.r *= 0.08;
    // n.r += 1.001;
  }

  return vec2(n.r * CLOUD_DENSITY, sdf_step_length);
}

#define AMBIENT_COEFFICIENT 1//5//12.0
#define AMBIENT_TOP_COEFFICIENT 0//0.87
#define AMBIENT_TOP_COLOR vec3(0.9)
#define AMBIENT_BOTTOM_COEFFICIENT 5000.2
#define AMBIENT_BOTTOM_COLOR vec3(0.35, 0.35, 0.35)
#define AMBIENT_CONSTANT_COEFFICIENT 0.0
#define AMBIENT_CONSTANT_COLOR vec3(1., 1., 1.2)//vec3(0.260, 0.325, 0.489)
#define AMBIENT_OCCLUSION_DISTANCE 2
#define AMBIENT_OCCLUSION_STRENGTH 2.5

vec3 calculate_ambient_color(vec3 incident_light, vec3 light_dir, vec3 p, float extinction_coefficient) {
  // return AMBIENT_CONSTANT_COLOR * AMBIENT_CONSTANT_COEFFICIENT;

  vec3 ambient_color = get_ambient_color_from_sky(light_dir, p);//calculate_ambient_color(current_pos, extinction_coefficient);
  // ambient_color = incident_light;
  // ambient_color += vec3(1);
  // ambient_color = mix(ambient_color, vec3(1), 0.9);
  // ambient_color = vec3(1);
            // ambient_color = mix(ambient_color,
            //     calculate_ambient_color(current_pos, extinction_coefficient), 0);
            // ambient_color = mix(ambient_color, incident_light, 0.0);
            // ambient_color *= exp(-20 * extinction_coefficient);
  ambient_color *= 30;
  return ambient_color;

  float dc = length(p-cloud_dome_position);
  float distance_top = (cloud_height_apex - dc);
  float a = -extinction_coefficient * distance_top;
  // vec3 isotropic_scattering_top = AMBIENT_TOP_COLOR *
  //   max(0, exp(a) - a * Ei(a)) * AMBIENT_TOP_COEFFICIENT;
  vec3 isotropic_scattering_top = ambient_color *
    max(0, exp(a) - a * Ei(a)) * AMBIENT_TOP_COEFFICIENT;


  float distance_bottom = (dc - cloud_height_base)*0.1;
  a = -extinction_coefficient * distance_bottom;
  // vec3 isotropic_scattering_bottom = AMBIENT_BOTTOM_COLOR *
  //   max(0, exp(a) - a * Ei(a)) * AMBIENT_BOTTOM_COEFFICIENT;
  vec3 isotropic_scattering_bottom = ambient_color *
    max(0, exp(a) - a * Ei(a)) * AMBIENT_BOTTOM_COEFFICIENT;
  return AMBIENT_COEFFICIENT * (isotropic_scattering_top +
    isotropic_scattering_bottom + 
    AMBIENT_CONSTANT_COLOR * AMBIENT_CONSTANT_COEFFICIENT);
}

float HG(float g, float cos_theta) {
  return 1 / (4.0 * 3.14159) * 
    (1.0 - g * g) / (pow(1.0 + g * g - 2.0 * g * cos_theta, 1.5));
}

// https://youtu.be/9-HTvoBi0Iw?t=7923
float calculate_phase(float g, float cos_theta, float extinction) {
  float wzero = 0.86;
  float wone = 1-wzero;
  int M = 1; // Used to be 2, genuinely cannot see the difference
  float octave_sum = 0;
  for (int j = 1; j <= M; j++) {
    octave_sum += HG(pow(2/3, j) * g, cos_theta);
  }
  float phase = HG(g, cos_theta) * wzero + (wone + extinction) / M * octave_sum;
  float backscatter = 1/PI * remap(extinction, 0, 1, BACKSCATTER_MIN, BACKSCATTER_MAX);
  return max(phase, backscatter);
}

vec2 ray_sphere(vec3 ro, vec3 rd, float sr, vec3 sp) {
    vec3 L = ro - sp;
    float a = dot(rd, rd); 
    float b = 2.0 * dot(rd, L);
    float c = dot(L, L) - (sr * sr);
    float discriminant = b * b - 4.0 * a * c;
    if (discriminant < 0.0) return vec2(-1);
    float sqrtD = sqrt(discriminant);
    float t0 = (-b - sqrtD) / (2.0 * a);
    float t1 = (-b + sqrtD) / (2.0 * a);

    return vec2(t0, t1);
}

float sample_atmo_density(vec3 p, bool far) {
  // p.y += 10500000;
  // float radius = 1180000;//1000000;//10000;
  // p.y -= 14000;
  // p.y += radius - 2000;
  // p.y -= cloud_dome_position.y;
  // float k = 0.00001;
  // k *= 1/1.7;
  // return 0.1;
  float atmo_intens = 1.0;
  float value_at_edge_of_atmosphere = 0.002;
  // float h = log(exp(-atmosphere_thickness)) / log(value_at_edge_of_atmosphere);
  float h = 1 / -log(value_at_edge_of_atmosphere / atmo_intens); // -1 / ln(value_at_edge_of_atmosphere)
  // float k = 1.0/h;//(atmosphere_thickness);
  // k = 1/radius;
  // k *= 0.0000000000001;
  float height = (length(atmosphere_position-p) - planet_radius)/atmosphere_thickness;
  // p.x += float(frame_number) * 5.1 + p.y * 0.01;
  float v = atmo_intens * exp(-(height) / h);// * (radius - height);//exp(-(height - 10612100) * 0.000009) * 0.0002 * 0.05 * 0.0005;
  // v /= radius;
  // if (!far) v -= texture(detail_cloud_noise, p * 0.0012).r * 0.0001;
  // v *= 1008.1;
  // v = 5.0;
  return max(v, 0);
}

float max_distance_to_horizon = sqrt(atmosphere_thickness * (atmosphere_thickness + 2 * planet_radius));
vec4 sample_transmittance_lut(vec3 ray_dir, vec3 p) {
  vec3 local_zenith = normalize(p-atmosphere_position);

  float r = length(p-atmosphere_position);
  float distance_to_horizon = sqrt(max(r * r - planet_radius * planet_radius, 0));

  float view_zenith_cos = clamp(dot(ray_dir, local_zenith), -1, 1);
  float d_min = (atmosphere_thickness+planet_radius)-r;
  float d_max = distance_to_horizon+max_distance_to_horizon;
  float sample_x = -r*view_zenith_cos+sqrt(max(r*r*view_zenith_cos*view_zenith_cos-r*r+pow(atmosphere_thickness+planet_radius, 2), 0));
  sample_x = (sample_x - d_min) / (d_max - d_min);

  vec2 uv = vec2(
          clamp(sample_x, 0, 1),
          clamp(distance_to_horizon/max_distance_to_horizon, 0, 1)
  );
  vec2 s = textureSize(atmo_transmittance_lut_texture, 0).xy;
  uv *= s - 1.0;
  uv += 0.5;
  uv /= s;
  return texture(atmo_transmittance_lut_texture, uv);
}

float first_hit_distance = 1.0 / 0.0;//1e19; // Apparently infinity?
vec3 scatter_lut_size = textureSize(atmo_scatter_lut_texture, 0);

#define NU_RES #import("./assets/bruneton_variables.txt:inscatter_nu_res")
#define MU_S_RES #import("./assets/bruneton_variables.txt:inscatter_mu_s_res") 
#define MU_RES #import("./assets/bruneton_variables.txt:inscatter_mu_res")
#define R_RES #import("./assets/bruneton_variables.txt:inscatter_r_res")

vec4 sample_inscatter_lut(float nu_x, float mus_x, float u_mu, float u_r) {
  float Nv = NU_RES;
  float Ns = MU_S_RES;
  vec3 size = vec3(scatter_lut_size);

  float xv = clamp(nu_x,  0.0, 1.0) * (Nv - 1.0);   // texel index in block
  float xs = clamp(mus_x, 0.0, 1.0) * (Ns - 1.0);

  float s0 = min(floor(xs), Ns - 2.0);               // keep s0+1 valid
  float s1 = s0 + 1.0;
  float fs = xs - s0;

  vec3 a = vec3((xv + s0 * Nv + 0.5) / size.x, u_mu, u_r);
  vec3 b = vec3((xv + s1 * Nv + 0.5) / size.x, u_mu, u_r);
  return mix(texture(atmo_scatter_lut_texture, a),
             texture(atmo_scatter_lut_texture, b), fs);
}


float get_texture_coord_from_unit_range(float x, int texture_size) {
  return 0.5 / float(texture_size) + x * (1.0 - 1.0 / float(texture_size));
}
float distance_to_top_atmosphere_boundary(float r, float mu) {
  float top_radius = planet_radius+atmosphere_thickness;
  // assert(r <= top_radius);
  // assert(mu >= -1.0 && mu <= 1.0);
  float discriminant = r * r * (mu * mu - 1.0) +
      top_radius * top_radius;
  return max(-r * mu + sqrt(max(discriminant, 0)), 0);
}
vec3 mie_from_sample(vec4 s) {
    if (s.r < 1e-8) return vec3(0.0);
    return s.rgb * (s.a / s.r) * (light_densities.r / mie_density.r) * (mie_density.r / light_densities);
}

vec4 bruneton_inscatter_from_to_edge(vec3 cam_pos, vec3 ray_dir, vec3 light_dir, bool intersects_ground) {
  vec3 planet_normal = normalize(cam_pos-atmosphere_position);
  float view_sun_cos = (dot(ray_dir, light_dir)+1)*0.5;
  float sun_zenith_cos = dot(light_dir, planet_normal);
  float view_zenith_cos = dot(ray_dir, planet_normal);
  float r = clamp(length(cam_pos-atmosphere_position), planet_radius, planet_radius+atmosphere_thickness);
  float distance_to_horizon = sqrt(max(r * r - planet_radius * planet_radius, 0));
  float altitude = get_texture_coord_from_unit_range(
      distance_to_horizon/max_distance_to_horizon,
      R_RES
  );

  float r_mu = r * view_zenith_cos;
  float intersection_discriminant = r_mu * r_mu - r * r + planet_radius * planet_radius;
  if (intersects_ground) { //view_zenith_cos < 0.0 && intersection_discriminant > 0.0) {
    // Distance to the ground for the ray (r,mu), and its minimum and maximum
    // values over all mu - obtained for (r,-1) and (r,mu_horizon).
    float d = -r_mu - sqrt(max(intersection_discriminant, 0.0));
    float d_min = r - planet_radius;
    float d_max = distance_to_horizon;
    view_zenith_cos = 0.5 - 0.5 * get_texture_coord_from_unit_range(
        d_max == d_min ? 0.0 : clamp((d - d_min) / (d_max - d_min), 0, 1),
        MU_RES/2
    );
  } else {
    // Distance to the top atmosphere boundary for the ray (r,mu), and its
    // minimum and maximum values over all mu - obtained for (r,1) and
    // (r,mu_horizon).
    float d = -r_mu + sqrt(max(0.0, intersection_discriminant + max_distance_to_horizon * max_distance_to_horizon));
    float d_min = (planet_radius+atmosphere_thickness) - r;
    float d_max = distance_to_horizon + max_distance_to_horizon;
    view_zenith_cos = 0.5 + 0.5 * get_texture_coord_from_unit_range(
        (d - d_min) / (d_max - d_min),
        MU_RES/2
    );
  }

  float d = distance_to_top_atmosphere_boundary(planet_radius, sun_zenith_cos);
  float d_min = atmosphere_thickness;
  float d_max = max_distance_to_horizon;
  float a = (d - d_min) / (d_max - d_min);
  float D = distance_to_top_atmosphere_boundary(planet_radius, mu_s_min);
  float A = (D - d_min) / (d_max - d_min);
  // An ad-hoc function equal to 0 for mu_s = mu_s_min (because then d = D and
  // thus a = A), equal to 1 for mu_s = 1 (because then d = d_min and thus
  // a = 0), and with a large slope around mu_s = 0, to get more texture 
  // samples near the horizon.
  sun_zenith_cos = max(1.0 - a / A, 0.0) / (1.0 + a);

  return sample_inscatter_lut(
      clamp(view_sun_cos, -1, 1),
      sun_zenith_cos,
      view_zenith_cos,
      altitude
  );
}

vec4 calculate_atmosphere(vec3 camera_world_pos, vec3 ray_dir, float ray_length, float start_transmittance) {
  vec3 transmittance = vec3(start_transmittance); // Absobtion and out scattering
  vec3 scattering = vec3(0); // Really just in scattering

  vec2 atmo_ray = ray_sphere(camera_world_pos, ray_dir, planet_radius+atmosphere_thickness, atmosphere_position);
  if (atmo_ray.x < 0 && atmo_ray.y < 0) return vec4(0, 0, 0, 1);
  float t_in = 0.0;
  if (atmo_ray.x <= 0.0) t_in = 0.0;
  else if (atmo_ray.x < atmo_ray.y) t_in = atmo_ray.x;
  else return vec4(1, 0, 0, 0);


  vec2 planet_ray = ray_sphere(camera_world_pos, ray_dir, planet_radius, atmosphere_position);

  vec3 light_dir = normalize(light_pos);

  vec3 camera_atmo_pos = camera_world_pos + ray_dir * t_in;

  float cos_theta = dot(ray_dir, light_dir);
  float phase = 0.75 * (1.0 + cos_theta * cos_theta);
  // float phase = (3/(16*PI)) * (1.0 + cos_theta * cos_theta);

  float mu = dot(ray_dir, normalize(camera_atmo_pos-atmosphere_position));
  float r = length(camera_atmo_pos-atmosphere_position);
  float r_mu = r * mu;
  // float intersection_discriminant = r_mu * r_mu - r * r + planet_radius * planet_radius;
  float intersection_discriminant = r*r * (mu * mu - 1.0) + planet_radius * planet_radius;
  bool intersects_ground = (mu < 0.0 && intersection_discriminant >= 0.0);
  vec4 camera_sample = bruneton_inscatter_from_to_edge(camera_atmo_pos, ray_dir, light_dir,
      intersects_ground);

    vec3 p = camera_world_pos + ray_dir * ray_length;
    if (ray_length < t_in) p = camera_atmo_pos;

    vec3 local_zenith = normalize(p-atmosphere_position);
    vec3 transmittance_dir = ray_dir;

    mu = dot(ray_dir, local_zenith);

    vec4 transmittance_diff = vec4(0);
    if (intersects_ground){//mu <= 0.0) {
      vec4 transmittance_cam = sample_transmittance_lut(-transmittance_dir, camera_atmo_pos);
      vec4 transmittance_p = sample_transmittance_lut(-transmittance_dir, p);
      transmittance_diff = transmittance_p / max(transmittance_cam, vec4(1e-10));
    } else {
      vec4 transmittance_cam = sample_transmittance_lut(transmittance_dir, camera_atmo_pos);
      vec4 transmittance_p = sample_transmittance_lut(transmittance_dir, p);
      transmittance_diff = transmittance_cam / max(transmittance_p, vec4(1e-10));
    }
    // transmittance_diff = min(transmittance_diff, vec4(1.0));
    vec4 samp = bruneton_inscatter_from_to_edge(p, ray_dir, light_dir, intersects_ground);
    vec3 mie_cam = mie_from_sample(camera_sample);
    vec3 mie_p = mie_from_sample(samp);
    vec3 mie = mie_cam - transmittance_diff.rgb * mie_p;

    camera_sample.rgb -= transmittance_diff.rgb * samp.rgb;
    // camera_sample.a -= transmittance_diff.r * samp.a;
  vec4 col = vec4(transmittance, 0) * camera_sample;
  col.rgb *= phase;

  // vec3 mie = vec3(0.0);
  // if (camera_sample.r > 1e-6 && camera_sample.a > 1e-6) {
  //   mie = camera_sample.rgb * (camera_sample.a / camera_sample.r)
  //     * (light_densities.r / mie_density.r) * (mie_density / light_densities);
  // }
  // col.rgb += mie * HG(0.85, cos_theta);


  col.rgb = vec3(start_transmittance) * (
      camera_sample.rgb * phase +
      mie * HG(0.80, cos_theta)
      );
  // if (col.r < 0 || col.g < 0 || col.b < 0) 
  //   col = vec4(1, 0, 0, 1);
  // return vec4(vec3(camera_sample.a), 1);
  return vec4(col.rgb, 1);


  float stes = 2065;
  float base_step = stes;
  float distance_along = t_in;//stes * fract(rand(frag_uv) * float(frame_number) * 0.8) + t_in;
  float start_offset = distance_along;
  vec3 pos = camera_world_pos + ray_dir * distance_along;
  vec3 start_pos = pos;
  float dens = 0.002;
  vec3 light_dens = vec3(
      635.0,
      540.0,
      470.0
    );
  light_dens = vec3(1/pow(light_dens.r, 4), 1/pow(light_dens.g, 4), 1/pow(light_dens.b, 4));
  // light_dens *= 894472683520.0/atmosphere_thickness;
  light_dens *= 1000000.0 * 0.9;
  // light_dens *= (33.1e-6 / light_dens.b) * 70;// * 50;
  // light_dens *= 0.007;
  // light_dens *= 4.007;
  vec3 step_vec = ray_dir * stes;
  vec3 obstructed_scatter = vec3(0.2);
  obstructed_scatter.b = 0.5;
  obstructed_scatter *= 0.3;

  // if (ray_length < base_step) {
  //   float out_trans = start_transmittance * 
  //     exp(-sample_atmo_density(camera_world_pos, true) * ray_length);
  //   return vec4(vec3(0), 1);
  // }

  float prev_dens = 0.0;

  // float cos_theta = dot(ray_dir, light_dir);
  // float phase = 0.75 * (1.0 + cos_theta * cos_theta);

  float sclar = 1.0;//18.0;
  for (int i = 0; i < 64; i++) {
    if (distance_along > ray_length || //distance_along >= ray_length - 0.1 || 
        transmittance.r+transmittance.g+transmittance.b <= 0.01) break;

    if (false) {
      vec3 dir = -ray_dir;
      // if (planet_ray.x > 0 && planet_ray.y > 0) dir *= -1;
    float angle_to_sun = (dot(dir, normalize(pos-atmosphere_position))+1)*0.5;
    float altitude = (length(pos-atmosphere_position)-planet_radius) / (atmosphere_thickness);//(2730000 - 1000000);
    // vec3 trans = sample_transmittance_lut(angle_to_sun, altitude*0.000001);
    // if (t_in <= 0) {
    //   trans = max(sample_transmittance_lut(
    //       (dot(dir, normalize(start_pos-atmosphere_position))+1)*0.5,
    //       (length(start_pos-atmosphere_position) - planet_radius) / atmosphere_thickness
    //   ), 0.0001) / trans;
    // }
    // transmittance = trans*sclar;
    } else {
      prev_dens = dens;
      dens = sample_atmo_density(pos, (distance_along > 3000));
      float trapezoid_dens = (prev_dens + dens) / 2.0;
      transmittance.r *= exp(-trapezoid_dens * stes * light_dens.r);
      transmittance.g *= exp(-trapezoid_dens * stes * light_dens.g);
      transmittance.b *= exp(-trapezoid_dens * stes * light_dens.b);
    }

    // vec3 light_transmittance = vec3(1);
    // vec3 prev_light_transmittance = light_transmittance;
    // float light_step_l = 10000;//7000;//1500;
    // vec3 light_step_vec = light_dir * light_step_l;
    // vec3 light_pos = pos;

    // float atmo_height = 2730000 + atmosphere_position.y;
    // float angle_to_sun = acos(
    //     dot(light_dir, normalize(pos-atmosphere_position))
    //   ) / PI;

    // vec2 planet_occ = ray_sphere(pos, light_dir, planet_radius, atmosphere_position);
    float angle_to_sun = (dot(light_dir, normalize(pos-atmosphere_position))+1)*0.5;
    float altitude = (length(pos-atmosphere_position) - planet_radius) / atmosphere_thickness;//(2730000 - 1000000);
    vec3 light_transmittance = vec3(1);
      // sample_transmittance_lut(angle_to_sun, altitude) * sclar;
    // if (planet_occ.x > 0.0 || planet_occ.y > 0.0) light_transmittance = vec3(0);
    // light_transmittance = vec3(angle_to_sun*2-1);


      vec3 shadowspace = project_position(pos, macroshadowmap_matrix);
      if (
          shadowspace.x > -1 && shadowspace.x < 1 &&
          shadowspace.y > -1 && shadowspace.y < 1
         ) {
      float current_depth = shadowspace.z;
      vec2 uvspace = shadowspace.xy * 0.5 + vec2(0.5);
      float closest_depth = min(
          log(texture(esm_shadowmap_texture, uvspace).r) / esm_k, // Clouds & objs
          texture(macroshadowmap_texture, uvspace).r // Sharper obj edges
        );
      if (closest_depth < current_depth) {
        // light_transmittance = vec3(0, 0, 0);
        // light_transmittance /= (current_depth-closest_depth)*1000000;
        light_transmittance *= 0.6;
      }
    }

    vec3 current_scatter = light_transmittance * dens * transmittance;

    float mie_term = 0;//(light_transmittance.r+light_transmittance.g+light_transmittance.b)/3 * HG(0.99, cos_theta) * 0.1;
    scattering += current_scatter * stes * phase * light_dens + vec3(mie_term);
    // stes = base_step * pow(1+0.06, float(i));
    stes = base_step * pow(1+0.08, float(i));
    if (distance_along + stes >= ray_length) {
      // stes = max(ray_length - distance_along, base_step);
      stes = ray_length - distance_along;

      // transmittance.r *= exp(-trapezoid_dens * stes * light_dens.r);
      // transmittance.g *= exp(-trapezoid_dens * stes * light_dens.g);
      // transmittance.b *= exp(-trapezoid_dens * stes * light_dens.b);
      //
      // vec3 current_scatter = light_transmittance * dens * transmittance;
      //
      // scattering += current_scatter * stes * phase * light_dens;
      // break;
      // continue;
    }
    if (ray_length - distance_along < 10) break;
    step_vec = ray_dir * (stes);// + stes * float(frame_number)*0.01);

    pos += step_vec;
    distance_along += stes;
  }
  // if (ray_length < base_step) return vec4(scattering, exp(-dens * ray_length));

  // scattering *= 0.3;
  // scattering *= 2;
  return vec4(scattering, (transmittance.r+transmittance.g+transmittance.b)/3);//exp(-ray_length * dens));
  // return vec4(scattering, 1-transmittance);
}

vec4 calculate_clouds(
    float t_in, float t_out,
    float extinction, float ray_length,
    vec3 ray_dir,
    vec3 camera_world_pos,
    float cos_theta
    ) {

  vec3 scattering = vec3(0);
  bool hit_cloud_surface = false;
  if (t_in >= 0 && t_out > 0.0) {
    t_in = max(t_in, 0.0);

    // if (ray_length > 1000) ray_length = 1e6;
    t_out = min(t_out, ray_length);

    if (t_in < t_out) {

      float cloud_march_length = t_out - t_in;

      vec3 start_pos = camera_world_pos + ray_dir * t_in;

      if (false) {
      // if (!(start_pos.x < sky_bounding_box.x &&
      //       start_pos.x > -sky_bounding_box.x &&
      //       start_pos.y < sky_bounding_box.y &&
      //       start_pos.y > 0 &&
      //       start_pos.z < sky_bounding_box.z &&
      //       start_pos.z > -sky_bounding_box.z)) {
        extinction = 1;
        scattering = vec3(0);
      } else {

        // if (start_pos.y < cloud_minimum_height || cloud_march_length > 2000) return vec4(0, 0, 0, 0);
        // return vec4(0, 0, 0, 0);

        vec3 current_pos = start_pos;

        float random = rand(frag_uv + vec2(float(frame_number)));
        float jitter = random * CLOUD_STEP_LENGTH;
        float distance_travelled = 0;//jitter * 7;
        float step_length = CLOUD_STEP_LENGTH;
        float current_step_length = step_length;
        float sdf_skip_outside = -1;

        for (int i = 0; i < STEPS_CLOUDS; i++) {
          if (extinction < 0.02) { extinction = 0; break; }
          if (distance_travelled >= cloud_march_length) break;

          current_pos = start_pos + ray_dir * distance_travelled;
          vec2 current_cloud_data = sample_cloud_density(current_pos);
          float current_density = current_cloud_data.x;
          float current_sdf = current_cloud_data.y;

          float cell_size = cloud_layer_thickness / float(base_cloud_noise_size.y);

          float k = cell_size;
          if (current_density <= 0.0 && current_sdf > k) {
            sdf_skip_outside = distance_travelled;
            distance_travelled += current_sdf;
            continue;
          }          

          current_step_length = min(step_length, ray_length-distance_travelled-t_in);
          step_length = CLOUD_STEP_LENGTH * pow(1.05, float(i));
          if (current_density > MIN_DENSITY) {
            if (current_density > 0.02 && 
                !hit_cloud_surface &&
                distance_travelled + t_in < first_hit_distance) {
              first_hit_distance = distance_travelled + t_in;
              hit_cloud_surface = true;
            }

            float scattering_coefficient = SCATTERING_FACTOR * current_density;
            float extinction_coefficient = EXTINCTION_FACTOR * current_density;

            vec3 light_dir = normalize(light_pos);
            vec3 light_step_vector = light_dir * CLOUD_LIGHT_STEP_LENGTH;
            vec3 light_current_pos = current_pos + light_step_vector;

            float light_distance_travelled = 0.0;
            // vec3 light_transmittance = vec3(1.0);
            // vec3 light_transmittance = bruneton_inscatter_from_to_edge(light_current_pos, light_dir, light_dir, false).rgb;
            // light_transmittance = mix(light_transmittance, vec3(1), 0.0);
            // light_transmittance += vec3(1) * 0.3;
            // light_transmittance.b *= 1.1;
            // light_transmittance = get_ambient_color_from_sky(light_dir, current_pos);
            // light_transmittance *= 5;
            vec3 light_transmittance = sample_transmittance_lut(light_dir, light_current_pos).rgb;
            vec3 incident_light = light_transmittance;
            // light_transmittance *= 15;

            vec3 light_start_macroshadowmap_pos = project_position(light_current_pos, macroshadowmap_matrix);
            float current_depth = light_start_macroshadowmap_pos.z;
            vec2 light_macroshadowmap_uv = light_start_macroshadowmap_pos.xy * 0.5 + vec2(0.5);

            vec2 light_planet_ray = ray_sphere(light_current_pos, light_dir, planet_radius, atmosphere_position);

            if (light_macroshadowmap_uv.x > 0 && light_macroshadowmap_uv.x < 1 &&
                light_macroshadowmap_uv.y > 0 && light_macroshadowmap_uv.y < 1 &&
                current_depth > 0 && current_depth < 1) {
              float closest_depth = texture(macroshadowmap_texture, light_macroshadowmap_uv).r;
              if (closest_depth < current_depth - 0.00000001) {

            // ;//calculate_ambient_color(current_pos, extinction_coefficient);
                light_transmittance = get_ambient_color_from_sky(light_dir, current_pos);//vec3(0);
              }
            }

            vec3 ambient_color = vec3(0);
            float secant = light_planet_ray.y - light_planet_ray.x;
            if (light_planet_ray.x > 0 && light_planet_ray.y > 0) {
              float t = min(5*secant/(planet_radius*2), 1);
              ambient_color = calculate_ambient_color(light_transmittance, light_dir, current_pos, extinction_coefficient);
              light_transmittance = mix(light_transmittance, vec3(0), t);
              ambient_color = mix(ambient_color, vec3(0), t);
            } else {
              ambient_color = calculate_ambient_color(light_transmittance, light_dir, current_pos, extinction_coefficient);
            }


            if (length(light_transmittance) > 0) {
              for (int j = 0; j < STEPS_CLOUDS_LIGHTING; j++) {
                // if (length(light_transmittance) < 0.01) break;

                vec2 light_current_data = sample_cloud_density(light_current_pos);
                float light_step_length = light_current_data.y;
                if (light_step_length < CLOUD_LIGHT_STEP_LENGTH) light_step_length = CLOUD_LIGHT_STEP_LENGTH;

                float light_current_density = light_current_data.x;
                if (light_current_density > MIN_DENSITY)
                  light_transmittance *= exp(-EXTINCTION_FACTOR * light_current_density * CLOUD_LIGHT_DENSITY * light_step_length);



                light_current_pos += light_dir * light_step_length;
              }
            }

            float transmittance = exp(-extinction_coefficient * current_step_length);
            float powder = 1.0 - exp(-extinction_coefficient * POWDER_FACTOR * current_step_length);
            // float occ = exp(-sample_cloud_density(current_pos + vec3(0, AMBIENT_OCCLUSION_DISTANCE, 0)).r * AMBIENT_OCCLUSION_STRENGTH);

            vec3 sun_light = vec3(SUN_INTENSITY);
            // sun_light *= vec3(1, 1, 1.1);
            vec3 sun_color = mix(1, powder, POWDER_STRENGTH) * light_transmittance * sun_light;
            sun_color = max(sun_color, vec3(0));
            float ambient_phase = 1 / (4 * PI);
            float sun_phase = calculate_phase(0.86, cos_theta, extinction_coefficient);
            vec3 scattered = scattering_coefficient * (sun_color * sun_phase + ambient_color * ambient_phase);
            vec3 integrated_light = (scattered - scattered * transmittance) / max(extinction_coefficient, 0.0001);
            scattering += extinction * integrated_light;//extinction * scattered * extinction_coefficient * light_transmittance * current_step_length;

            extinction *= transmittance;
          }


          distance_travelled += current_step_length;
        }

        }



      }
    }

    return vec4(scattering, extinction);
  }

vec4 calculate_volumetrics() {
  base_cloud_noise_size = textureSize(base_cloud_noise, 0);
  // if (fract(rand(gl_FragCoord.xy * 0.0010 + vec2(float(frame_number) * 0.345)) * 1000) < 0.8)
    // motion_vector = vec2(0);
    // ivec2 pixel = ivec2(gl_FragCoord.x - 0.5, gl_FragCoord.y - 0.5);
    // int pi = pixel.x + pixel.y * int(textureSize(depth_texture, 0).x + frame_number % 3);
    // if (pi % 4 == int(frame_number * 2.0) % 4)
    //   return vec4(-1);//texture(volumetric_history_texture, frag_uv);
    // if (pixel.x 
  // return vec4(vec3(1), rand(frag_uv));
    float depth = texture(depth_texture, frag_uv).r;

    vec4 clip_space = vec4(frag_uv * 2.0 - 1.0, depth, 1.0);
    vec4 view_space = inv_projection_matrix * clip_space;
    view_space /= view_space.w;

    vec3 world_space_pixel = (inv_view_matrix * view_space).xyz;
    vec3 camera_world_pos = inv_view_matrix[3].xyz;

    // return vec4(world_space_pixel, 0.5);

    vec3 ray_dir = world_space_pixel - camera_world_pos;
    float ray_length = length(ray_dir);
    ray_dir = normalize(ray_dir);
    // ray_length = min(ray_length, 100);
    frag_depth = -view_space.z;

    float jitter = rand(frag_uv);// * 0.8;
    float density = 0.0;
    bool far_away = false;

    float g = 0.85; // Forward scattering (0.0 to 0.99)
    float cos_theta = dot(ray_dir, normalize(light_pos));
    // float hg_phase = HG(g, cos_theta);//calculate_phase();

    //SUN RAYS
    
    // vec4 light_space_pos = shadowmap_matrix * vec4(world_space_pixel, 1);
    //
    // vec3 proj_coords = light_space_pos.xyz / light_space_pos.w;
    // proj_coords = proj_coords * 0.5 + 0.5;
    //
    // float shadow_depth = 0;
    // if (proj_coords.x > 1 || proj_coords.x < 0 || proj_coords.y > 1 || proj_coords.y < 0) {
    //       light_space_pos = macroshadowmap_matrix * vec4(world_space_pixel, 1);
    //
    //       proj_coords = light_space_pos.xyz / light_space_pos.w;
    //       proj_coords = proj_coords * 0.5 + 0.5;
    //
    //       shadow_depth = texture(macroshadowmap_texture, proj_coords.xy).r;
    // } else {
    //   shadow_depth = texture(shadowmap_texture, proj_coords.xy).r;
    // }
    // float volumetric_light = 0;
    // if (proj_coords.z < shadow_depth) {
    //   volumetric_light += proj_coords.z;// * hg_phase;
    // }
    //
    // return vec4(vec3(volumetric_light), 0.2);//clamp(volumetric_light, 0, 1));


    // for (int i = 0; i < STEPS_LIGHT; i++) {
    //     vec4 light_space_pos;
    //     vec3 proj_coords;
    //     float shadow_depth;
    //
    //     if (far_away) {
    //       light_space_pos = macroshadowmap_matrix * vec4(current_pos, 1);
    //
    //       proj_coords = light_space_pos.xyz / light_space_pos.w;
    //       proj_coords = proj_coords * 0.5 + 0.5;
    //
    //       shadow_depth = texture(macroshadowmap_texture, proj_coords.xy).r;
    //     } else {
    //       light_space_pos = shadowmap_matrix * vec4(current_pos, 1);
    //
    //       proj_coords = light_space_pos.xyz / light_space_pos.w;
    //       proj_coords = proj_coords * 0.5 + 0.5;
    //
    //       if (proj_coords.x > 1 || proj_coords.x < 0 || proj_coords.y > 1 || proj_coords.y < 0) {
    //         far_away = true;
    //       }
    //
    //       shadow_depth = texture(shadowmap_texture, proj_coords.xy).r;
    //     }
    //
    //     if (proj_coords.z < shadow_depth) {
    //       volumetric_light += scattering_intensity * phase;
    //     }
    //
    //     current_pos += step_vector;
    // }
    // volumetric_light /= STEPS_LIGHT;
    bool hit_cloud_surface = false;
    // vec3 world_space_surface = vec3(0);//world_space_pixel;

    float extinction = 1.0;
    vec3 scattering = vec3(0);

    if (true) { //Clouds
    vec2 A = ray_sphere(camera_world_pos, ray_dir, cloud_dome_radius + cloud_layer_thickness, cloud_dome_position);
    vec2 B = ray_sphere(camera_world_pos, ray_dir, cloud_dome_radius, cloud_dome_position);

    float t_in = -1.0;
    float t_out = -1.0;

    if (A.y >= 0.0) { 

      if (B.x < 0.0 && B.y < 0.0) { // Not intersecting inner sphere
        t_in = max(0.0, A.x);
        t_out = min(A.y, ray_length);
          // t_out = A.y;
      } else {
        if (B.x > 0.0) { // Aerial perspective
          t_in = max(0.0, A.x);
          // t_out = B.x;
          t_out = min(B.x, ray_length);
          if (B.y < ray_length && A.y < ray_length// Not colliding with planet
              && B.y > 0.0 && A.y > 0.0) { // When inside or above layer, ray passes out of the layers and then enters back in thus requiring a second ray
            vec4 clouds = calculate_clouds(t_in, t_out, extinction, ray_length, ray_dir, camera_world_pos, cos_theta);
            extinction = clouds.a;
            scattering = clouds.rgb;
            t_in = B.y;
            // t_out = A.y;
            t_out = min(A.y, ray_length);
            // return vec4(vec3(1, 0, 0), 0);
          }
        } else if (A.y > 0.0) { // Ground perspective
          t_in = max(0.0, B.y);
          t_out = min(A.y, ray_length);
          // t_out = A.y;
        }
      }
    }

    vec4 clouds = calculate_clouds(t_in, t_out, extinction, ray_length, ray_dir, camera_world_pos, cos_theta);
    extinction *= clouds.a;
    // scattering *= extinction;
    scattering += clouds.rgb;
    }

    vec3 p_view = project_position(camera_world_pos + ray_dir * min(ray_length, first_hit_distance), view_matrix);
    vec3 p_proj = project_position(p_view, projection_matrix);


    // if (isinf(first_hit_distance)) {
    //   vec3 d_view = project_position(world_space_pixel.xyz - ray_dir * 0.1, view_matrix);
    //   vec3 d_proj = project_position(d_view, projection_matrix);
    //   frag_depth = d_view.z;
    // } else {
    //   frag_depth = p_proj.z;
    // }

    // vec4 projected = prev_projection_matrix * prev_view_matrix * vec4(world_space_surface, 1);
    // projected.xyz /= projected.w;
    // vec2 prev_uv = projected.xy * 0.5 + 0.5;
    // motion_vector = (frag_uv - prev_uv) * 100;

    // vec4 prev_clip = prev_projection_matrix * prev_view_matrix * vec4(world_space_surface, 1.0);
    // if (prev_clip.w < 0) {
    //   motion_vector = vec2(999);
    // } else {
    //   vec2 prev_ndc = prev_clip.xy / prev_clip.w;
    //   vec2 prev_uv = prev_ndc * 0.5 + 0.5;
    //
    //   vec4 current_clip = projection_matrix * view_matrix * vec4(world_space_surface, 1.0);
    //   vec2 current_ndc = current_clip.xy / current_clip.w;
    //   vec2 current_uv = current_ndc * 0.5 + 0.5;
    //
    //   motion_vector = current_uv - prev_uv;
    // }


      // first_hit_distance = 99999999;
    vec4 secondary_atmo_ray = vec4(0, 0, 0, 1);

    float d = ray_length;
    // if (first_hit_distance < d && extinction < 0.02) d = first_hit_distance;
    if (first_hit_distance < d && scattering.r > 0.1) d = first_hit_distance;
    vec4 atmo = calculate_atmosphere(
       camera_world_pos,
       ray_dir,
       d,//min(first_hit_distance, ray_length),
       extinction
    );
    // vec4 atmo = vec4(0, 0, 0, 1);

    float total_ext = atmo.a * extinction;
    if (total_ext > 0.1 && total_ext < 1) {
      // secondary_atmo_ray = calculate_atmosphere(
      //     camera_world_pos + ray_dir * first_hit_distance,
      //     ray_dir,
      //     ray_length - first_hit_distance,
      //     total_ext
      // );
      // atmo.a *= secondary_atmo_ray.a;
      // atmo.rgb += secondary_atmo_ray.rgb;
    }
      
    // vec4 atmo = vec4(0, 0, 0, 1);

    scattering = clamp(scattering*2.6, vec3(0), vec3(1));
    extinction = clamp(extinction, 0, 1);

    float transmittance = extinction;
    transmittance *= atmo.a;
    // transmittance *= secondary_atmo_ray.a;
    scattering *= atmo.a;
    scattering += atmo.rgb;// * (1-atmo.a);// + atmo_void.rgb * (extinction - atmo.a);
    // scattering += secondary_atmo_ray.rgb;

    scattering = clamp(scattering, vec3(0), vec3(1));
    transmittance = clamp(transmittance, 0, 1);

    return vec4(
        scattering, transmittance
    );
}

void main() {
    frag_color = calculate_volumetrics();
    // frag_color = vec4(motion_vector.xy, 1, 0.5);
}
