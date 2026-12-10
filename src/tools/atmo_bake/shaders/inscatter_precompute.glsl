#version 330

in vec3 vert_pos;
in vec2 vert_uv;
in vec3 vert_normal;
in vec3 vert_color;

out vec4 out_frag_color;

uniform vec3 lut_resolution;
uniform int view_sun_cos_res;
uniform int sun_zenith_cos_res;
uniform int z;
uniform bool is_debug;
uniform float debug_exposure;
uniform float mie_density;

const vec3 planet_position = vec3(0);
const float planet_radius = 10;
const float earth_radius = 6000; // in km
// const float atmosphere_karman_altitude = earth_radius * (55.0/1000.0);//100; // in km
uniform float mie_karman_altitude;// = 5; // in km

uniform float atmosphere_earth_radius_ratio;
float atmosphere_karman_altitude = earth_radius * atmosphere_earth_radius_ratio;//(55.0/1000.0);//100; // in km
float atmosphere_thickness = planet_radius * atmosphere_earth_radius_ratio; // 100km karman line

float mie_layer_thickness = planet_radius * mie_karman_altitude/earth_radius; // 5km aerosol karman line
const float value_at_karman_line = 0.002;
uniform float mu_s_min;// = -0.5; // Minimum sun angle baked

uniform int view_ray_samples;// = 64;
uniform int light_ray_samples;// = 10;
float view_step_size;// = 0.1;
float light_step_size;// = 0.7;

uniform vec3 light_absorbance;
vec3 light_densities = light_absorbance*100/atmosphere_thickness;
// vec3 light_densities = vec3(0.005802, 0.013558, 0.0331)*100/atmosphere_thickness;
// const float mie_density = 0.02*100/atmosphere_thickness;

float rand(vec2 co) {
    return fract(sin(dot(co, vec2(12.9898, 78.233))) * 43758.5453123);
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

float sample_rayleigh_density(vec3 p) {
  float h = 1 / -log(value_at_karman_line);
  float height = (length(planet_position-p) - planet_radius)/atmosphere_thickness;
  float v = exp(-(height) / h);
  return max(v, 0);
}

float sample_mie_density(vec3 p) {
  float h = 1 / -log(value_at_karman_line);
  float height = (length(planet_position-p) - planet_radius)/mie_layer_thickness;
  float v = exp(-(height) / h);
  return max(v, 0);
}

float get_unit_range_from_texture_coord(float u, int n) {
  return (u - 0.5 / n) / (1.0 - 1.0 / n);
}

float max_distance_to_horizon = sqrt(atmosphere_thickness * (atmosphere_thickness + 2 * planet_radius));

void main() {
  float mie_density_remapped = mie_density*100/atmosphere_thickness;
  mie_layer_thickness = planet_radius * mie_karman_altitude/earth_radius; // 5km aerosol karman line
  ivec2 p = ivec2(gl_FragCoord.xy); 
  int view_sun_cos = p.x % view_sun_cos_res;
  int sun_zenith_cos = p.x / view_sun_cos_res;
  int view_zenith_cos = p.y;
  int altitude = z;

  float x_vs = float(view_sun_cos)/float(view_sun_cos_res-1);
  float x_sz = float(sun_zenith_cos)/float(sun_zenith_cos_res-1);
  float y_vz = (float(view_zenith_cos) + 0.5)/float(lut_resolution.y);
  float z_a = float(altitude)/float(lut_resolution.z-1);
  
  float distance_to_horizon = z_a * max_distance_to_horizon;

  float r = sqrt(distance_to_horizon*distance_to_horizon + planet_radius*planet_radius);
  float faltitude = r - planet_radius;


  bool intersects_ground = (y_vz < 0.5);
  float d = 0.0;
  if (intersects_ground) {            // ray intersects ground
    float d_min = faltitude;
    float d_max = distance_to_horizon;
    d = d_min + (d_max - d_min) *
      get_unit_range_from_texture_coord(1.0 - 2.0 * y_vz, int(lut_resolution.y/2));
    y_vz = (d == 0.0) ? -1.0 : clamp(-(distance_to_horizon*distance_to_horizon + d*d) / (2.0*(r)*d), -1.0, 1.0);
  } else {                       // ray misses ground
    float d_min = atmosphere_thickness - faltitude;
    float d_max = distance_to_horizon+max_distance_to_horizon;
    d = d_min + (d_max - d_min) *
      get_unit_range_from_texture_coord(2.0 * y_vz - 1.0, int(lut_resolution.y/2));
    y_vz = (d == 0.0) ? 1.0 : clamp((max_distance_to_horizon*max_distance_to_horizon - distance_to_horizon*distance_to_horizon - d*d) / (2.0*(r)*d), -1.0, 1.0);
  }
  view_step_size = d/view_ray_samples;
  float jitter = rand(vec2(float(p.x), float(p.y))) * view_step_size;

  if (view_step_size == 0.0) {
    out_frag_color = vec4(0);
    return;
  }


  // float r = faltitude+planet_radius;
  float x_mu_s = x_sz;
  float d_min = atmosphere_thickness;
  float d_max = max_distance_to_horizon;
  float discriminant = planet_radius * planet_radius * (mu_s_min * mu_s_min - 1.0) +
      pow(planet_radius+atmosphere_thickness, 2);
  float D = max(-planet_radius * mu_s_min + sqrt(max(discriminant, 0.0)), 0.0);
  // float D = DistanceToTopAtmosphereBoundary(
  //     atmosphere, atmosphere.bottom_radius, atmosphere.mu_s_min);
  float A = (D - d_min) / (d_max - d_min);
  float a = (A - x_mu_s * A) / (1.0 + x_mu_s * A);
  d = d_min + min(a, A) * (d_max - d_min);
  float mu_s = d == 0.0 ? float(1.0) :
    clamp((max_distance_to_horizon * max_distance_to_horizon - d * d) / (2.0 * planet_radius * d), -1, 1);

  float fview_sun_cos = clamp(x_vs*2-1, -1, 1);
  float fsun_zenith_cos = mu_s;//x_sz*2-1;
  float fview_zenith_cos = y_vz;

  out_frag_color = vec4(fview_sun_cos, fsun_zenith_cos, fview_zenith_cos, faltitude);


  vec3 startpos = vec3(
      0, 
      planet_position.y+planet_radius+faltitude,
      0
  );
  vec3 pos = startpos;
  vec3 view_dir = vec3(sqrt(1-fview_zenith_cos*fview_zenith_cos), fview_zenith_cos, 0);

  float s = sqrt((1.0 - fview_zenith_cos*fview_zenith_cos) * (1.0 - fsun_zenith_cos*fsun_zenith_cos));
  fview_sun_cos = clamp(fview_sun_cos, fview_zenith_cos*fsun_zenith_cos - s, fview_zenith_cos*fsun_zenith_cos + s);
  float sx = (fview_sun_cos - fview_zenith_cos*fsun_zenith_cos) / sqrt(max(1.0 - fview_zenith_cos*fview_zenith_cos, 1e-6));
  vec3 sun_dir = vec3(sx, fsun_zenith_cos, sqrt(max(0.0, 1.0 - sx*sx - fsun_zenith_cos*fsun_zenith_cos)));
  sun_dir = normalize(sun_dir);
  
  vec2 planet_ray = ray_sphere(startpos, view_dir, planet_radius, planet_position);
  float pt_in = 1e30;
  // if (planet_ray.y > 1e-4 && planet_ray.x > -1e-4) pt_in = max(planet_ray.x, 0.0);
  if (planet_ray.x >= -1e-1) pt_in = max(planet_ray.x, 0.0);

  vec2 atmo_ray = ray_sphere(startpos, view_dir, planet_radius+atmosphere_thickness, planet_position);
  atmo_ray = vec2(max(atmo_ray.x, 0), min(atmo_ray.y, pt_in));
  // view_step_size = abs(atmo_ray.y - atmo_ray.x)/view_ray_samples;
  // float jitter = rand(vec2(float(p.x), float(p.y))) * view_step_size;

  vec3 transmittance = vec3(1);
  vec3 inscatter = vec3(0);

  vec3 inscatter_mie = vec3(0);

  float rdens = 0;
  float distance_travelled = 0;

  for (int i = 0; i < view_ray_samples; i++) {
    pos = startpos + (float(i) + 0.5 + jitter) * view_dir * view_step_size;
    distance_travelled += view_step_size;
    rdens = sample_rayleigh_density(pos);
    float mdens = sample_mie_density(pos);

    // transmittance.rgb *= exp(-rdens * light_densities * view_step_size);
    transmittance.rgb *= exp(-(mdens * mie_density_remapped + rdens * light_densities) * view_step_size);

    vec4 light_transmittance = vec4(1);
    vec2 sun_ray = ray_sphere(pos, sun_dir, planet_radius, planet_position);
    vec2 sun_atmo_ray = ray_sphere(pos, sun_dir, planet_radius+atmosphere_thickness, planet_position);
    sun_atmo_ray = vec2(max(sun_atmo_ray.x, 0), min(sun_atmo_ray.y, (sun_ray.x > 0) ? sun_ray.x : 1e30));
    light_step_size = abs(sun_atmo_ray.y - sun_atmo_ray.x)/light_ray_samples;

    if (sun_ray.x > 0 || light_step_size < 0) {
      light_transmittance = vec4(0);
    } else {
      vec3 light_pos = pos;
      for (int j = 0; j < light_ray_samples; j++) {
        light_pos = pos + (float(j) + 0.5) * sun_dir * light_step_size; 
        float lrdens = sample_rayleigh_density(light_pos);
        float lmdens = sample_mie_density(light_pos);
        // light_transmittance.rgb *= exp(-lrdens * light_densities * light_step_size);
        light_transmittance.rgb *= exp(-(lmdens * mie_density_remapped + lrdens * light_densities) * light_step_size);
      }
    }
    inscatter.rgb += light_transmittance.rgb * transmittance.rgb * rdens * view_step_size * light_densities; // phase not included, lut sampler has to apply
    inscatter_mie.rgb += light_transmittance.rgb * transmittance.rgb * mdens * view_step_size * mie_density_remapped; // phase not included, lut sampler has to apply
  }

  if (is_debug) {
    out_frag_color = vec4(
        vec3(1.0) - exp(-inscatter.rgb * debug_exposure),
        1//(transmittance.r+transmittance.g+transmittance.b)/3
    );
    // out_frag_color = vec4(vec3(1.0) - exp(-vec3(sin(view_zenith_cos) * cos(altitude)) * debug_exposure), 1.0);
    out_frag_color = vec4(light_step_size * 100.0, atmo_ray.y, 0, 1);
    out_frag_color = vec4(inscatter_mie.rgb, 1);
  } else {
    out_frag_color = vec4(
        inscatter.rgb,
        inscatter_mie.r//inscatter.a//(transmittance.r+transmittance.g+transmittance.b)/3
    );
  }
}
