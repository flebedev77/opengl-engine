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

uniform sampler3D inscatter_lut;

const vec3 planet_position = vec3(0);
const float planet_radius = 10;
const float earth_radius = 6000; // in km (technically irrelevant, same as planet_radius)

uniform float atmosphere_earth_radius_ratio;
float atmosphere_karman_altitude = earth_radius * atmosphere_earth_radius_ratio;//(55.0/1000.0);//100; // in km
// float atmosphere_thickness = planet_radius * atmosphere_karman_altitude/earth_radius; // 100km karman line
float atmosphere_thickness = planet_radius * atmosphere_earth_radius_ratio; // 100km karman line
                                                             // 6000km earth radius
uniform vec3 light_absorbance;
vec3 light_densities = light_absorbance*100/atmosphere_thickness;
float mie_density_remapped = mie_density*100/atmosphere_thickness;

const float value_at_karman_line = 0.002;

uniform int n_theta;// 32
uniform int n_phi;// 32

uniform int view_sun_cos_res;
uniform int sun_zenith_cos_res;

uniform float mu_s_min;// = -0.5; // Minimum sun angle baked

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

float max_distance_to_horizon = sqrt(atmosphere_thickness * (atmosphere_thickness + 2 * planet_radius));
#define PI 3.141592653589793

vec3 scatter_lut_size = textureSize(inscatter_lut, 0);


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

vec4 lookup_inscatter(float r, float mu, float mu_s, float nu) {
  float Nv = float(view_sun_cos_res);
  float Ns = float(sun_zenith_cos_res);
  vec3 size = vec3(scatter_lut_size);

  float xv = clamp(nu,  0.0, 1.0) * (Nv - 1.0);   // texel index in block
  float xs = clamp(mu_s, 0.0, 1.0) * (Ns - 1.0);

  float s0 = min(floor(xs), Ns - 2.0);               // keep s0+1 valid
  float s1 = s0 + 1.0;
  float fs = xs - s0;

  vec3 a = vec3((xv + s0 * Nv + 0.5) / size.x, mu, r);
  vec3 b = vec3((xv + s1 * Nv + 0.5) / size.x, mu, r);
  return mix(texture(inscatter_lut, a),
             texture(inscatter_lut, b), fs);
}

vec4 bruneton_inscatter_from_to_edge(vec3 cam_pos, float view_zenith_cos, float sun_zenith_cos, float view_sun_cos, bool intersects_ground) {
  vec3 planet_normal = normalize(cam_pos-planet_position);
  // float view_sun_cos = (dot(ray_dir, light_dir)+1)*0.5;
  // float sun_zenith_cos = dot(light_dir, planet_normal);
  // float view_zenith_cos = dot(ray_dir, planet_normal);
  float r = clamp(length(cam_pos-planet_position), planet_radius, planet_radius+atmosphere_thickness);
  float distance_to_horizon = sqrt(max(r * r - planet_radius * planet_radius, 0));
  float altitude = get_texture_coord_from_unit_range(
      distance_to_horizon/max_distance_to_horizon,
      int(scatter_lut_size.z)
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
        int(scatter_lut_size.y)/2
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
        int(scatter_lut_size.y)/2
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

  return lookup_inscatter(
      altitude,
      view_zenith_cos,
      sun_zenith_cos,
      clamp((view_sun_cos + 1) * 0.5, -1, 1)
  );
}


float HG(float g, float cos_theta) {
  return 1 / (4.0 * 3.14159) * 
    (1.0 - g * g) / (pow(1.0 + g * g - 2.0 * g * cos_theta, 1.5));
}

void main() {
  ivec2 p = ivec2(gl_FragCoord.xy); 
  float distance_to_horizon = (float(p.y)) / (lut_resolution.y-1);
  distance_to_horizon *= max_distance_to_horizon;
  float altitude = sqrt(distance_to_horizon*distance_to_horizon + planet_radius*planet_radius) - planet_radius;

  float atmo_distance_max = distance_to_horizon + max_distance_to_horizon;
  float atmo_distance_min = atmosphere_thickness-altitude;
  float x_norm = (float(p.x)) / (lut_resolution.x-1);
  float dist = atmo_distance_min + x_norm * (atmo_distance_max - atmo_distance_min);
  float view_zenith_cos = (max_distance_to_horizon*max_distance_to_horizon-distance_to_horizon*distance_to_horizon-dist*dist)/max(2*(altitude+planet_radius)*dist, 1e-6);
  view_zenith_cos = clamp(x_norm * 2 - 1, -1, 1);
  // view_zenith_cos = mix(mu_s_min, 1, x_norm);

  vec3 sun_dir = vec3(sqrt(1-view_zenith_cos*view_zenith_cos), view_zenith_cos, 0);

  bool intersects_ground = false;//(x_norm < 0.5);

  vec3 E = vec3(0);
  float dtheta = (PI * 0.5) / float(n_theta);
  float dphi   = (2.0 * PI) / float(n_phi);
  for (int i = 0; i < n_theta; i++) {
    float theta = (float(i) + 0.5) * dtheta;
    for (int j = 0; j < n_phi; j++) {
      float phi = (float(j) + 0.5) * dphi;
      vec3 w = vec3(sin(theta)*cos(phi), cos(theta), sin(theta)*sin(phi)); // up = +y
      float nu = dot(w, sun_dir);
      // vec3 L = //lookup_inscatter(r, w.y /*mu*/, mu_s, nu); // with phase applied
      vec4 L = bruneton_inscatter_from_to_edge(vec3(0, altitude+planet_radius, 0), w.y, view_zenith_cos, nu, intersects_ground);
      vec3 mie = vec3(0);
      // if (L.r > 1e-5 && L.a > 1e-5) {
      //   mie = L.rgb * (L.a / L.r) * (light_densities.r / mie_density_remapped) * (vec3(mie_density_remapped) / light_densities);
      // }
      float r_phase = 3.0/(16.0*PI) * (1.0 + nu * nu);
      E += (L.rgb * r_phase + mie * HG(0.85, nu)) * cos(theta) * sin(theta) * dtheta * dphi;
    }
  }
  if (isnan(E.r) || isnan(E.g) || isnan(E.b)) {
    out_frag_color = vec4(1, 0, 0, 1);
  }
  // out_frag_color = vec4(1, 0, 0, 1);
  if (is_debug) {
    out_frag_color = vec4(vec3(1) - exp(-E.rgb * debug_exposure), 1);
    out_frag_color = vec4(E*debug_exposure, 1);
  } else {
    out_frag_color = vec4(E, 1);
  }
}
