#version 330

// in vec3 vert_pos;
// in vec2 vert_uv;
// in vec3 vert_normal;
// in vec3 vert_color;
in vec2 frag_uv;

out vec4 out_frag_color;

uniform vec2 lut_resolution;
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

float max_distance_to_horizon = sqrt(atmosphere_thickness * (atmosphere_thickness + 2 * planet_radius));

void main() {
  float mie_density_remapped = mie_density*100/atmosphere_thickness;
  mie_layer_thickness = planet_radius * mie_karman_altitude/earth_radius; // 5km aerosol karman line
  ivec2 p = ivec2(gl_FragCoord.xy); 
  float distance_to_horizon = (float(p.y)) / (lut_resolution.y-1);
  distance_to_horizon *= max_distance_to_horizon;
  float r = sqrt(distance_to_horizon*distance_to_horizon + planet_radius*planet_radius);
  float altitude = r - planet_radius;

  float atmo_distance_max = distance_to_horizon + max_distance_to_horizon;
  float atmo_distance_min = atmosphere_thickness-altitude;
  float x_norm = (float(p.x)) / (lut_resolution.x-1);
  float dist = atmo_distance_min + x_norm * (atmo_distance_max - atmo_distance_min);
  float view_zenith_cos = (max_distance_to_horizon*max_distance_to_horizon-distance_to_horizon*distance_to_horizon-dist*dist)/max(2*(r)*dist, 1e-6);
  view_zenith_cos = clamp(view_zenith_cos, -1, 1);

  out_frag_color = vec4(view_zenith_cos, altitude, 0, 1);

  vec3 startpos = vec3(
      0, 
      planet_position.y+r,
      0
  );
  vec3 pos = startpos;
  vec3 view_dir = vec3(sqrt(max(1-view_zenith_cos*view_zenith_cos, 0)), view_zenith_cos, 0);

  vec2 planet_ray = ray_sphere(startpos, view_dir, planet_radius, planet_position);
  float pt_in = 1e100;
  if (planet_ray.y > 1e-4 && planet_ray.x > -1e-4) pt_in = max(planet_ray.x, 0.0);

  vec2 atmo_ray = ray_sphere(startpos, view_dir, planet_radius+atmosphere_thickness, planet_position);
  // if (pt_in < atmo_ray.y) { // Hitting ground before exiting atmo
  //   out_frag_color = vec4(vec3(0), 1);
  //   return;
  // }
  atmo_ray = vec2(max(atmo_ray.x, 0), min(atmo_ray.y, 1e100));
  // view_step_size = abs(atmo_ray.y - atmo_ray.x)/view_ray_samples;
  view_step_size = dist/view_ray_samples;

  float jitter = rand(vec2(x_norm, distance_to_horizon)) * view_step_size;

  vec3 transmittance = vec3(1);

  float rdens = 0;
  float distance_travelled = 0;

  for (int i = 0; i < view_ray_samples; i++) {
    pos = startpos + (float(i) + 0.5 + jitter) * view_dir * view_step_size;
    distance_travelled += view_step_size;
    // if (distance_travelled >= pt_in) break;
    rdens = sample_rayleigh_density(pos);
    float mdens = sample_mie_density(pos);

    // transmittance.rgb *= exp(-rdens * light_densities * view_step_size);
    // transmittance.a *= exp(-mdens * mie_density * view_step_size);
    transmittance *= exp(-(rdens * light_densities + mdens * mie_density_remapped) * view_step_size);
  }

  if (is_debug) {
    out_frag_color = vec4(
        vec3(1.0) - exp(-transmittance.rgb * debug_exposure),
        1//(transmittance.r+transmittance.g+transmittance.b)/3
    );
    // out_frag_color = vec4(vec3(1.0) - exp(-vec3(sin(view_zenith_cos) * cos(altitude)) * debug_exposure), 1.0);
    // out_frag_color = vec4(light_step_size * 100.0, atmo_ray.y, 0, 1);
  } else {
    out_frag_color = vec4(
        transmittance.rgb,
        1//(transmittance.r+transmittance.g+transmittance.b)/3
    );
  }
}
