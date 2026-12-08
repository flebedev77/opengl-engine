// Mesh Texture locations
// 0 -> Albedo
// 1 -> Shadowmap
// 2 -> Roughness
// 3 -> Secondary Albedo
// 7 -> Macro Shadowmap

package main
import "core:os"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strings"
import "core:strconv"
import stbi "vendor:stb/image"
import gl "vendor:OpenGL"

GpuID :: u32
UniformLocation :: i32

ShaderType :: enum {
  THREE_DIMENSIONAL, // Signifies that the shader should receive 3D related uniforms
  TWO_DIMENSIONAL,   // TODO
  SHADOWMAP
}

ShaderFlags :: enum {
  has_vertex_normals
}

ShaderParameters :: struct {
  quad_position_location,
  quad_size_location,
  quad_color_location,
  quad_is_char_location,
  quad_msdf_texture_location,
  quad_char_weight_location,
  metallic_strength_location,
  roughness_strength_location,
  screen_texture_location,
  ssao_texture_location,
  input_texture_location,
  blur_amount_location,
  volumetrics_texture_location,
  volumetric_depth_texture_location,
  volumetric_history_texture_location,
  volumetric_motion_vectors_texture_location,
  base_cloud_noise_texture_location,
  detail_cloud_noise_texture_location,
  perlin_cloud_noise_texture_location,
  depth_texture_location,
  normal_texture_location,
  albedo_texture_location,
  cubemap_texture_location,
  secondary_albedo_texture_location,
  third_albedo_texture_location,
  roughness_texture_location,
  secondary_roughness_texture_location,
  third_roughness_texture_location,
  geonormal_texture_location,
  secondary_geonormal_texture_location,
  third_geonormal_texture_location,
  shadowmap_texture_location,
  shadowmap_matrix_location,
  macroshadowmap_texture_location,
  macroshadowmap_matrix_location,
  inv_macroshadowmap_matrix_location,
  esm_shadowmap_texture_location,
  blue_noise_texture_location,
  atmo_transmittance_lut_texture_location,
  atmo_scatter_lut_texture_location,
  atmo_irradiance_lut_texture_location,
  frame_number_location,
  volumetrics_taa_frames_location,
  cloud_dome_radius_location,
  uv_location,
  tint_location,
  light_position_location,
  camera_position_location,
  resolution_location,
  inv_view_matrix_location,
  inv_projection_matrix_location,
  prev_view_matrix_location,
  prev_projection_matrix_location,
  view_matrix_location,
  projection_matrix_location,
  normal_matrix_location,
  model_matrix_location: UniformLocation,

  resolution: Vec2,
  shadowmap_matrix,
  macroshadowmap_matrix,
  inv_macroshadowmap_matrix,
  inv_view_matrix,
  inv_projection_matrix,
  prev_view_matrix,
  prev_projection_matrix,
  view_matrix,
  projection_matrix: Mat4,
  sun_position,
  camera_position: Vec3,
  cloud_dome_radius: f32,
  volumetrics_taa_frames,
  frame_number: i32,
  blur_amount: int,
  irradiance_lut_texture: GpuID
}

Shader :: struct {
  program: GpuID,
  parameters: ShaderParameters,
  type: ShaderType,
  flags: bit_set[ShaderFlags],
  vertex_source_path,
  fragment_source_path: string
}

Material :: struct {
  is_valid: bool,
  normal_textures: [3]GpuID,
  roughness_textures: [3]GpuID,
  albedo_textures: [3]GpuID, //Multiple albedo textures used for terrain
  albedo_tint: Vec3,
  cubemap: GpuID,
  uv: Vec4,
  shader: Shader,
  roughness_strength,
  normal_strength,
  metallic_strength: f32,
  is_transparent: bool
}

Mesh :: struct {
  vao,
  position_bufferobject,
  color_bufferobject,
  normal_bufferobject,
  uv_bufferobject,
  indice_bufferobject: GpuID,
  triangle_count,
  indice_count: i32,
  material: Material,
  model_matrix: Mat4,
}

MeshRenderMode :: enum {
  NORMAL, // Texture slots filled by render_mesh procedure
  MANUAL, // Manually specify texture slots
}

Quad :: struct {
  position: Vec2,
  color: Vec4,
  width,
  height: f32
}

QuadChar :: struct {
  width,
  height,
  char_weight: f32,
  position: Vec2,
  color: Vec4,
  uv: Vec4
}

CpuTexture :: struct {
  width,
  height,
  channels: i32,
  data: [^]byte
}

Renderer :: struct {
  debug_renderer: DebugRenderer,
  scene: ^Scene,

  bound_framebuffer: Framebuffer,
  default_framebuffer: Framebuffer,

  prepass_framebuffer: Framebuffer,
  downscaled_depth_framebuffer: Framebuffer,
  msaa_back_framebuffer: Framebuffer,
  back_framebuffer: Framebuffer,

  ssao_framebuffer: Framebuffer,
  volumetrics_taa_frames: i32,
  volumetric_framebuffer: Framebuffer,
  volumetric_history_framebuffer: Framebuffer,
  accumulated_volumetric_framebuffer: Framebuffer,
  volumetric_exponential_shadowmap: Framebuffer,
  blur_framebuffer: Framebuffer,
  esm_blur_framebuffer: Framebuffer,
  shadowmap_framebuffer: Framebuffer,
  macroshadowmap_framebuffer: Framebuffer,

  final_pass_material: Material,
  ui_quad_material: Material,
  post_process_quad: Mesh,
  shadowmap_matrix: Mat4,
  macroshadowmap_matrix: Mat4,
  inv_macroshadowmap_matrix: Mat4,
  default_shader: Shader,
  sun_position: Vec3,
  sun_angle: f32,

  transparent_mesh_queue: [dynamic]^Mesh,

  cloud_settings: CloudSettings,

  reload_shaders: bool,
}

CloudSettings :: struct {
  cloud_noise: CloudNoise,
  cloud_dome_radius: f32
}

renderer_init :: proc(renderer: ^Renderer, scene: ^Scene) {
  renderer.sun_position = {1, 1, 1}//10, 1}
  renderer.sun_angle = math.PI/2 - math.PI/6

  gl.LineWidth(5.0)
  gl.Enable(gl.DEPTH_TEST)
  gl.Enable(gl.FRAMEBUFFER_SRGB)
  gl.Enable(gl.MULTISAMPLE)
  gl.Enable(gl.CULL_FACE)
  gl.CullFace(gl.BACK)
  gl.FrontFace(gl.CCW)
  gl.ClipControl(gl.LOWER_LEFT, gl.ZERO_TO_ONE)
  gl.BlendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA)


  debugrenderer_init(&renderer.debug_renderer)

  renderer.scene = scene
  scene.renderer = renderer

  // TODO: Make the resize on window change
  window_resolution := IVec2{WINDOW_WIDTH, WINDOW_HEIGHT}
  shadowmap_resolution := IVec2{4096, 4096}
  esm_resolution := IVec2{1024, 1024}
  framebuffer_init(&renderer.prepass_framebuffer, window_resolution, {.REVERSED_Z, .NORMAL, .DEPTH}, "prepass", .THREE_DIMENSIONAL)
  framebuffer_init(&renderer.msaa_back_framebuffer, window_resolution, {.REVERSED_Z, .COLOR, .DEPTH}, "", .THREE_DIMENSIONAL, true, 8)
  framebuffer_init(&renderer.back_framebuffer, window_resolution, {.REVERSED_Z, .COLOR})
  framebuffer_init(&renderer.shadowmap_framebuffer, shadowmap_resolution, {.DEPTH}, "shadowmap", .SHADOWMAP)
  framebuffer_init(&renderer.macroshadowmap_framebuffer, shadowmap_resolution, {.DEPTH}, "shadowmap", .SHADOWMAP)

  effects_resolution_factor: f32 = 1.0/4
  effects_resolution := Vec2{WINDOW_WIDTH, WINDOW_HEIGHT} * effects_resolution_factor
  effects_resolution_int := IVec2{i32(effects_resolution.x), i32(effects_resolution.y)}
  fmt.printfln("Effects resolution %d (1/%d)", effects_resolution_int, i32(1 / effects_resolution_factor))
  framebuffer_init(&renderer.ssao_framebuffer, effects_resolution_int, {.RED}, "ssao", .TWO_DIMENSIONAL)
  framebuffer_init(&renderer.blur_framebuffer, effects_resolution_int, {.COLOR}, "blur", .TWO_DIMENSIONAL)
  framebuffer_init(&renderer.downscaled_depth_framebuffer, effects_resolution_int, {.RED}, "depth_downscale", .TWO_DIMENSIONAL)

  renderer.cloud_settings.cloud_dome_radius = 1000000;//1e5

  renderer.cloud_settings.cloud_noise = bake_cloud_noise()
  renderer.volumetrics_taa_frames = 128
  framebuffer_init(&renderer.volumetric_framebuffer, effects_resolution_int, {.COLOR, .RED}, "volumetric", .TWO_DIMENSIONAL, false, 0, 0, .NEAREST)
  framebuffer_init(&renderer.volumetric_history_framebuffer, effects_resolution_int, {.COLOR}, "", .TWO_DIMENSIONAL)
  framebuffer_init(&renderer.accumulated_volumetric_framebuffer, effects_resolution_int, {.COLOR}, "clouds_taa", .TWO_DIMENSIONAL)

  framebuffer_init(&renderer.volumetric_exponential_shadowmap, esm_resolution, {.RED}, "cloud_esm", .TWO_DIMENSIONAL)
  framebuffer_init(&renderer.esm_blur_framebuffer, esm_resolution, {.RED}, "", .TWO_DIMENSIONAL)

  renderer.final_pass_material = asset_loader_material(0, 0, "post_process", .TWO_DIMENSIONAL)
  renderer.ui_quad_material = asset_loader_material(0, 0, "ui_quad", .TWO_DIMENSIONAL, "ui_quad")

  renderer.post_process_quad = mesh_make_quad(renderer.final_pass_material)

  renderer.default_shader = shader_compileprogram(
    cstring(#load("../assets/shaders/frag.glsl")),
    cstring(#load("../assets/shaders/vert.glsl")),
    .THREE_DIMENSIONAL,
    "./assets/shaders/frag.glsl",
    "./assets/shaders/vert.glsl"
  )
}

renderer_delete :: proc(renderer: ^Renderer) {
  fmt.printfln("CLEANING")
  delete(renderer.transparent_mesh_queue)
  gl.DeleteProgram(renderer.default_shader.program)
  fbs := []u32{
    renderer.prepass_framebuffer.framebuffer,
    renderer.downscaled_depth_framebuffer.framebuffer,
    renderer.msaa_back_framebuffer.framebuffer,
    renderer.back_framebuffer.framebuffer,
    renderer.ssao_framebuffer.framebuffer,
    renderer.volumetric_framebuffer.framebuffer,
    renderer.volumetric_history_framebuffer.framebuffer,
    renderer.accumulated_volumetric_framebuffer.framebuffer,
    renderer.volumetric_exponential_shadowmap.framebuffer
  }
  gl.DeleteFramebuffers(i32(len(fbs)), &fbs[0])
}

renderer_draw_meshes :: proc(renderer: ^Renderer, material_override: ^Material = {}) {
  player_render(renderer.scene, &renderer.scene.player, material_override)
  for &mesh in renderer.scene.meshes {
    render_mesh(renderer, &mesh, material_override)
  }
}

renderer_render :: proc(renderer: ^Renderer) {
  // gl.PolygonMode(gl.FRONT_AND_BACK, gl.LINE)// : GL_FILL); 

  // Shadowmap pass

  gl.Disable(gl.BLEND)

  shadowmap_far := f32(708000)
  light_viewmatrix := linalg.matrix4_look_at_f32(
    renderer.scene.camera.position + linalg.normalize(renderer.sun_position) * shadowmap_far*0.5, 
    renderer.scene.camera.position,
    {0, 1, 0}
  )
  macrolight_viewmatrix := linalg.matrix4_look_at_f32(
    linalg.normalize(renderer.sun_position) * shadowmap_far*0.5, 
    {0, 0, 0},
    {0, 1, 0}
  )
  lightmap_proj_size := f32(86)
  light_projmatrix := orthographic_projection_matrix(
    -lightmap_proj_size,
    lightmap_proj_size,
    lightmap_proj_size,
    -lightmap_proj_size,
    3, shadowmap_far)
  macromap_proj_size := f32(13050)
  light_macromap_projmatrix := orthographic_projection_matrix(
    -macromap_proj_size,
    macromap_proj_size,
    macromap_proj_size,
    -macromap_proj_size,
    3, shadowmap_far
  )
  renderer.macroshadowmap_matrix = light_macromap_projmatrix * macrolight_viewmatrix
  renderer.shadowmap_matrix = light_projmatrix * light_viewmatrix
  renderer.inv_macroshadowmap_matrix = linalg.inverse(renderer.macroshadowmap_matrix)

  gl.Enable(gl.DEPTH_TEST)
  renderer_bind_and_clear_framebuffer(renderer, renderer.shadowmap_framebuffer)
  renderer_draw_meshes(renderer, &renderer.shadowmap_framebuffer.material)
  gl.ActiveTexture(gl.TEXTURE1)
  gl.BindTexture(gl.TEXTURE_2D, renderer.shadowmap_framebuffer.depth_texture)

  renderer.shadowmap_matrix = renderer.macroshadowmap_matrix
  renderer_bind_and_clear_framebuffer(renderer, renderer.macroshadowmap_framebuffer)
  renderer_draw_meshes(renderer, &renderer.shadowmap_framebuffer.material)
  gl.ActiveTexture(gl.TEXTURE7)
  gl.BindTexture(gl.TEXTURE_2D, renderer.macroshadowmap_framebuffer.depth_texture)

  renderer.shadowmap_matrix = light_projmatrix * light_viewmatrix


  // Prepass
  renderer_bind_and_clear_framebuffer(renderer, renderer.prepass_framebuffer)
  renderer_draw_meshes(renderer, &renderer.prepass_framebuffer.material)

  // Depth downscale
  gl.ActiveTexture(gl.TEXTURE5)
  gl.BindTexture(gl.TEXTURE_2D, renderer.prepass_framebuffer.depth_texture)
  renderer_bind_and_clear_framebuffer(renderer, renderer.downscaled_depth_framebuffer)
  render_mesh(renderer, &renderer.post_process_quad, &renderer.downscaled_depth_framebuffer.material)

  // Exponential shadowmap
  // esm_profile := profile_begin(false)
  gl.ActiveTexture(gl.TEXTURE5)
  gl.BindTexture(gl.TEXTURE_3D, renderer.cloud_settings.cloud_noise.base_shape)
  gl.ActiveTexture(gl.TEXTURE6)
  gl.BindTexture(gl.TEXTURE_3D, renderer.cloud_settings.cloud_noise.detail_worley)
  gl.ActiveTexture(gl.TEXTURE8)
  gl.BindTexture(gl.TEXTURE_2D, renderer.scene.resources.blue_noise_texture)
  gl.ActiveTexture(gl.TEXTURE9)
  gl.BindTexture(gl.TEXTURE_3D, renderer.cloud_settings.cloud_noise.detail_perlin)
  renderer_bind_and_clear_framebuffer(renderer, renderer.volumetric_exponential_shadowmap)
  render_mesh(renderer, &renderer.post_process_quad, &renderer.volumetric_exponential_shadowmap.material)

  // TODO: Optimise the blur.. This blur pass currently takes longer than the shadowmap generation itself
  gl.ActiveTexture(gl.TEXTURE5)
  gl.BindTexture(gl.TEXTURE_2D, renderer.volumetric_exponential_shadowmap.red_texture)
  renderer.blur_framebuffer.material.shader.parameters.blur_amount = 2
  renderer_bind_and_clear_framebuffer(renderer, renderer.esm_blur_framebuffer)
  render_mesh(renderer, &renderer.post_process_quad, &renderer.blur_framebuffer.material)
  framebuffer_blit(renderer.esm_blur_framebuffer, renderer.volumetric_exponential_shadowmap)

  renderer.blur_framebuffer.material.shader.parameters.blur_amount = 1
  renderer_bind_and_clear_framebuffer(renderer, renderer.esm_blur_framebuffer)
  render_mesh(renderer, &renderer.post_process_quad, &renderer.blur_framebuffer.material)
  framebuffer_blit(renderer.esm_blur_framebuffer, renderer.volumetric_exponential_shadowmap)

  // MSAA forward pass
  // scene.renderer.back_framebuffer.size = {FrameBuffer.w, FrameBuffer.h}
  gl.ActiveTexture(gl.TEXTURE8)
  gl.BindTexture(gl.TEXTURE_2D, renderer.volumetric_exponential_shadowmap.red_texture)
  renderer_bind_and_clear_framebuffer(renderer, renderer.msaa_back_framebuffer)
  renderer_draw_meshes(renderer)
  gl.DepthFunc(gl.GEQUAL)
  renderer.scene.sky_mesh.model_matrix = rotation_matrix_x(-renderer.sun_angle)*renderer.scene.sky_identity_matrix;
  gl.UseProgram(renderer.scene.sky_mesh.material.shader.program)
  gl.Uniform1i(renderer.scene.sky_mesh.material.shader.parameters.cubemap_texture_location, 1)
  gl.ActiveTexture(gl.TEXTURE1); gl.BindTexture(gl.TEXTURE_CUBE_MAP, renderer.scene.sky_mesh.material.cubemap)
  render_mesh(renderer, &renderer.scene.sky_mesh, {}, .MANUAL)
  gl.Enable(gl.GREATER)


  renderer.debug_renderer.shader.parameters.view_matrix = renderer.scene.camera.view_matrix
  renderer.debug_renderer.shader.parameters.projection_matrix = renderer.scene.camera.projection_matrix
  // debugrenderer_draw(&renderer.debug_renderer)

  framebuffer_blit(renderer.msaa_back_framebuffer, renderer.back_framebuffer)


  gl.Disable(gl.DEPTH_TEST)
  // Post processing passes
  gl.PolygonMode(gl.FRONT_AND_BACK, gl.FILL); 
  gl.ActiveTexture(gl.TEXTURE2)
  gl.BindTexture(gl.TEXTURE_2D, renderer.back_framebuffer.color_texture)
  gl.ActiveTexture(gl.TEXTURE3)
  gl.BindTexture(gl.TEXTURE_2D, renderer.downscaled_depth_framebuffer.red_texture)
  gl.ActiveTexture(gl.TEXTURE4)
  gl.BindTexture(gl.TEXTURE_2D, renderer.prepass_framebuffer.normal_texture)

  // Volumetrics pass
  gl.ActiveTexture(gl.TEXTURE1)
  gl.BindTexture(gl.TEXTURE_2D, renderer.volumetric_exponential_shadowmap.red_texture)
  gl.ActiveTexture(gl.TEXTURE5)
  gl.BindTexture(gl.TEXTURE_3D, renderer.cloud_settings.cloud_noise.base_shape)
  gl.ActiveTexture(gl.TEXTURE6)
  gl.BindTexture(gl.TEXTURE_3D, renderer.cloud_settings.cloud_noise.detail_worley)
  gl.ActiveTexture(gl.TEXTURE8)
  gl.BindTexture(gl.TEXTURE_2D, renderer.scene.resources.blue_noise_texture)
  gl.ActiveTexture(gl.TEXTURE9)
  gl.BindTexture(gl.TEXTURE_3D, renderer.cloud_settings.cloud_noise.detail_perlin)
  gl.ActiveTexture(gl.TEXTURE10)
  gl.BindTexture(gl.TEXTURE_2D, renderer.scene.resources.atmo_transmittance_lut_texture)
  gl.ActiveTexture(gl.TEXTURE11)
  gl.BindTexture(gl.TEXTURE_3D, renderer.scene.resources.atmo_inscatter_lut_texture)
  gl.ActiveTexture(gl.TEXTURE12)
  gl.BindTexture(gl.TEXTURE_3D, renderer.scene.resources.atmo_irradiance_lut_texture)

  renderer_bind_and_clear_framebuffer(renderer, renderer.volumetric_framebuffer)
  render_mesh(renderer, &renderer.post_process_quad, &renderer.volumetric_framebuffer.material)


  // Volumetrics blur pass
  // gl.ActiveTexture(gl.TEXTURE5)
  // gl.BindTexture(gl.TEXTURE_2D, renderer.volumetric_framebuffer.color_texture)
  //
  // renderer.blur_framebuffer.material.shader.parameters.blur_amount = 1
  // renderer_bind_and_clear_framebuffer(renderer, renderer.blur_framebuffer)
  // render_mesh(renderer, &renderer.post_process_quad, &renderer.blur_framebuffer.material)
  // framebuffer_blit(renderer.blur_framebuffer, renderer.volumetric_framebuffer)

  // Volumetrics taa pass
  gl.ActiveTexture(gl.TEXTURE6)
  gl.BindTexture(gl.TEXTURE_2D, renderer.volumetric_framebuffer.color_texture)
  gl.ActiveTexture(gl.TEXTURE7)
  gl.BindTexture(gl.TEXTURE_2D, renderer.volumetric_history_framebuffer.color_texture)
  gl.ActiveTexture(gl.TEXTURE8)
  gl.BindTexture(gl.TEXTURE_2D, renderer.volumetric_framebuffer.vector_texture)

  renderer_bind_and_clear_framebuffer(renderer, renderer.accumulated_volumetric_framebuffer)
  render_mesh(renderer, &renderer.post_process_quad, &renderer.accumulated_volumetric_framebuffer.material)

  framebuffer_blit(renderer.accumulated_volumetric_framebuffer, renderer.volumetric_history_framebuffer, {.COLOR})


  // SSAO
  gl.ActiveTexture(gl.TEXTURE5)
  gl.BindTexture(gl.TEXTURE_2D, renderer.ssao_framebuffer.red_texture)

  renderer_bind_and_clear_framebuffer(renderer, renderer.ssao_framebuffer)
  render_mesh(renderer, &renderer.post_process_quad, &renderer.ssao_framebuffer.material)

  // SSAO blur pass
  renderer.blur_framebuffer.material.shader.parameters.blur_amount = 4
  renderer_bind_and_clear_framebuffer(renderer, renderer.blur_framebuffer)
  render_mesh(renderer, &renderer.post_process_quad, &renderer.blur_framebuffer.material)
  framebuffer_blit(renderer.blur_framebuffer, renderer.ssao_framebuffer)

  

  // Final combination pass
  gl.UseProgram(renderer.final_pass_material.shader.program)
  sp := renderer.final_pass_material.shader.parameters
  gl.ActiveTexture(gl.TEXTURE0); gl.Uniform1i(sp.screen_texture_location, 0)
  gl.BindTexture(gl.TEXTURE_2D, renderer.back_framebuffer.color_texture)
  gl.ActiveTexture(gl.TEXTURE1); gl.Uniform1i(sp.depth_texture_location, 1)
  gl.BindTexture(gl.TEXTURE_2D, renderer.prepass_framebuffer.depth_texture)
  gl.ActiveTexture(gl.TEXTURE2); gl.Uniform1i(sp.shadowmap_texture_location, 1)
  gl.BindTexture(gl.TEXTURE_2D, renderer.shadowmap_framebuffer.depth_texture)
  gl.ActiveTexture(gl.TEXTURE3); gl.Uniform1i(sp.macroshadowmap_texture_location, 3)
  gl.BindTexture(gl.TEXTURE_2D, renderer.macroshadowmap_framebuffer.depth_texture)
  gl.ActiveTexture(gl.TEXTURE4); gl.Uniform1i(sp.esm_shadowmap_texture_location, 4)
  gl.BindTexture(gl.TEXTURE_2D, renderer.volumetric_exponential_shadowmap.red_texture)
  gl.ActiveTexture(gl.TEXTURE5); gl.Uniform1i(sp.blue_noise_texture_location, 5)
  gl.BindTexture(gl.TEXTURE_2D, renderer.scene.resources.blue_noise_texture)

  gl.ActiveTexture(gl.TEXTURE6); gl.Uniform1i(sp.base_cloud_noise_texture_location, 6)
  gl.BindTexture(gl.TEXTURE_3D, renderer.cloud_settings.cloud_noise.base_shape)
  gl.ActiveTexture(gl.TEXTURE7); gl.Uniform1i(sp.detail_cloud_noise_texture_location, 7)
  gl.BindTexture(gl.TEXTURE_3D, renderer.cloud_settings.cloud_noise.detail_worley)
  gl.ActiveTexture(gl.TEXTURE8); gl.Uniform1i(sp.perlin_cloud_noise_texture_location, 8)
  gl.BindTexture(gl.TEXTURE_3D, renderer.cloud_settings.cloud_noise.detail_perlin)

  gl.ActiveTexture(gl.TEXTURE9); gl.Uniform1i(sp.volumetrics_texture_location, 9)
  gl.BindTexture(gl.TEXTURE_2D, renderer.accumulated_volumetric_framebuffer.color_texture)
  gl.ActiveTexture(gl.TEXTURE10); gl.Uniform1i(sp.volumetric_depth_texture_location, 10)
  gl.BindTexture(gl.TEXTURE_2D, renderer.volumetric_framebuffer.red_texture)
  gl.ActiveTexture(gl.TEXTURE11); gl.Uniform1i(sp.ssao_texture_location, 11)
  gl.BindTexture(gl.TEXTURE_2D, renderer.ssao_framebuffer.red_texture)
  // esm_duration := profile_end(esm_profile, false)
  // draw_text(renderer, {0, 0}, fmt.tprintf("ESM_pass: %f ms", esm_duration), 0.1)

  renderer.default_framebuffer.size = {FrameBuffer.w, FrameBuffer.h}
  renderer_bind_and_clear_framebuffer(renderer, renderer.default_framebuffer)
  render_mesh(renderer, &renderer.post_process_quad, {}, MeshRenderMode.MANUAL) 

  gl.ActiveTexture(gl.TEXTURE2)
  gl.BindTexture(gl.TEXTURE_2D, renderer.back_framebuffer.color_texture)
  gl.ActiveTexture(gl.TEXTURE3)
  gl.BindTexture(gl.TEXTURE_2D, renderer.prepass_framebuffer.depth_texture)
  for &mesh in renderer.transparent_mesh_queue {
    render_mesh(renderer, mesh)
  }
  clear(&renderer.transparent_mesh_queue)
  // renderer.debug_renderer.shader.parameters.view_matrix = renderer.scene.camera.view_matrix
  // renderer.debug_renderer.shader.parameters.projection_matrix = renderer.scene.camera.projection_matrix
  debugrenderer_draw(&renderer.debug_renderer)
  renderer.reload_shaders = false

  // UI pass
  gl.ActiveTexture(gl.TEXTURE0)
  gl.BindTexture(gl.TEXTURE_2D, renderer.scene.resources.font_msdf)
  gl.Enable(gl.BLEND)
  generate_ui(renderer)
  for &quad in renderer.scene.quads {
    render_uiquad(renderer, &quad)
  }
  for &char in renderer.scene.charquads {
    render_uichar(renderer, &char)
  }
  clear(&renderer.scene.quads)
  clear(&renderer.scene.charquads)

  free_all(context.temp_allocator)

  // θ := f32(renderer.scene.frame_number) * 0.0001 + math.PI * 0.5
  renderer.sun_position = {0, math.sin(renderer.sun_angle), math.cos(renderer.sun_angle)}
}

renderer_bind_and_clear_framebuffer :: proc(renderer: ^Renderer, framebuffer: Framebuffer) {
  renderer.bound_framebuffer = framebuffer
  gl.BindFramebuffer(gl.FRAMEBUFFER, framebuffer.framebuffer)
  gl.Viewport(0, 0,
    framebuffer.size.x,
    framebuffer.size.y
  )

  reversed_z := (.REVERSED_Z in framebuffer.type)
  if reversed_z {
    gl.DepthFunc(gl.GREATER)
    gl.ClearDepth(0)
  } else {
    gl.DepthFunc(gl.LESS)
    gl.ClearDepth(1)
  }
  // gl.DepthFunc(reversed_z ? gl.GREATER : gl.LESS)
  // gl.ClearDepth(reversed_z ? 0 : 1);
  gl.Clear(gl.DEPTH_BUFFER_BIT | gl.COLOR_BUFFER_BIT)
}

renderer_add_to_transparent_queue :: proc(renderer: ^Renderer, mesh: ^Mesh) {
  append(&renderer.transparent_mesh_queue, mesh)
}

render_mesh :: proc(renderer: ^Renderer, mesh: ^Mesh, material_override: ^Material = {}, rendermode := MeshRenderMode.NORMAL) {
  material_override := material_override

  mesh_material := &mesh.material
  if material_override != nil && material_override.is_valid {
    mesh_material = material_override
  }

  // Has the benefit of loading only the shaders required,
  // but may reload the same shader MULTIPLE times (once for every mesh using it) fix later
  if renderer.reload_shaders {
    fragment_filename := mesh_material.shader.fragment_source_path
    vertex_filename := mesh_material.shader.vertex_source_path
    new_fragment_source, fragment_load_success := 
    os.read_entire_file_from_path(fragment_filename, context.temp_allocator)
    if fragment_load_success == nil {
      new_vertex_source, vertex_load_success := 
      os.read_entire_file_from_path(vertex_filename, context.temp_allocator)
      if vertex_load_success == nil {
        frag_contents_cstring := strings.clone_to_cstring(string(new_fragment_source), context.temp_allocator)
        vert_contents_cstring := strings.clone_to_cstring(string(new_vertex_source), context.temp_allocator)
        mesh_material.shader.program = shader_compileprogram(
          frag_contents_cstring, 
          vert_contents_cstring,
          mesh_material.shader.type,
          vertex_filename,
          fragment_filename
        ).program
      }
    }
  }

  shader_parameters := &mesh_material.shader.parameters
  shader_parameters.macroshadowmap_matrix = renderer.macroshadowmap_matrix
  shader_parameters.shadowmap_matrix = renderer.shadowmap_matrix
  shader_parameters.prev_view_matrix = renderer.scene.camera.prev_view_matrix
  shader_parameters.prev_projection_matrix = renderer.scene.camera.prev_projection_matrix
  shader_parameters.view_matrix = renderer.scene.camera.view_matrix
  shader_parameters.projection_matrix = renderer.scene.camera.projection_matrix
  shader_parameters.inv_projection_matrix = renderer.scene.camera.inv_projection_matrix
  shader_parameters.inv_view_matrix = renderer.scene.camera.inv_view_matrix
  shader_parameters.camera_position = renderer.scene.camera.position
  shader_parameters.sun_position = renderer.sun_position
  shader_parameters.frame_number = renderer.scene.frame_number
  shader_parameters.volumetrics_taa_frames = renderer.volumetrics_taa_frames
  shader_parameters.resolution = {WINDOW_WIDTH, WINDOW_HEIGHT}
  shader_parameters.inv_macroshadowmap_matrix = renderer.inv_macroshadowmap_matrix
  shader_parameters.irradiance_lut_texture = renderer.scene.resources.atmo_irradiance_lut_texture

  shader_parameters.cloud_dome_radius = renderer.cloud_settings.cloud_dome_radius


  mesh_draw(mesh^, material_override, rendermode)
}

render_uichar :: proc(renderer: ^Renderer, quad: ^QuadChar) {
  // TODO: Batch / instanced rendering
  gl.BindVertexArray(renderer.post_process_quad.vao)
  gl.UseProgram(renderer.ui_quad_material.shader.program)
  gl.Uniform1i(renderer.ui_quad_material.shader.parameters.quad_msdf_texture_location, 0)
  gl.Uniform1i(renderer.ui_quad_material.shader.parameters.quad_is_char_location, 1)
  gl.Uniform1f(renderer.ui_quad_material.shader.parameters.quad_char_weight_location, quad.char_weight)
  gl.Uniform2f(renderer.ui_quad_material.shader.parameters.quad_size_location, quad.width, quad.height)
  gl.Uniform2fv(renderer.ui_quad_material.shader.parameters.quad_position_location, 1, &quad.position[0])
  gl.Uniform4fv(renderer.ui_quad_material.shader.parameters.quad_color_location, 1, &quad.color[0])
  gl.Uniform4fv(renderer.ui_quad_material.shader.parameters.uv_location, 1, &quad.uv[0])

  gl.DrawElements(gl.TRIANGLE_STRIP, 4, gl.UNSIGNED_INT, cast(rawptr)nil)
}
render_uiquad :: proc(renderer: ^Renderer, quad: ^Quad) {
  // TODO: Batch / instanced rendering
  gl.BindVertexArray(renderer.post_process_quad.vao)
  gl.UseProgram(renderer.ui_quad_material.shader.program)
  gl.Uniform1i(renderer.ui_quad_material.shader.parameters.quad_msdf_texture_location, 0)
  gl.Uniform1i(renderer.ui_quad_material.shader.parameters.quad_is_char_location, 0)
  gl.Uniform2f(renderer.ui_quad_material.shader.parameters.quad_size_location, quad.width, quad.height)
  gl.Uniform2fv(renderer.ui_quad_material.shader.parameters.quad_position_location, 1, &quad.position[0])
  gl.Uniform4fv(renderer.ui_quad_material.shader.parameters.quad_color_location, 1, &quad.color[0])
  gl.DrawElements(gl.TRIANGLE_STRIP, 4, gl.UNSIGNED_INT, cast(rawptr)nil)
}

mesh_init :: proc(
  mesh: ^Mesh,
  vertex_positions: []f32,
  vertex_colors: []f32,
  vertex_uvs: []f32,
  vertex_normals: []f32,
  indices: []u32,
  material: Material
) {
  gl.GenVertexArrays(1, &mesh.vao)
  gl.BindVertexArray(mesh.vao)

  if len(vertex_positions) > 0 {
    gl.GenBuffers(1, &mesh.position_bufferobject)
    gl.BindBuffer(gl.ARRAY_BUFFER, mesh.position_bufferobject)
    gl.BufferData(gl.ARRAY_BUFFER, len(vertex_positions) * size_of(f32), &vertex_positions[0], gl.STATIC_DRAW)

    gl.EnableVertexAttribArray(0)
    gl.VertexAttribPointer(0, 3, gl.FLOAT, gl.FALSE, 3 * size_of(f32), cast(uintptr)0)
  }

  if len(vertex_normals) == len(vertex_positions) &&
     len(vertex_normals) > 0 {
    gl.GenBuffers(1, &mesh.normal_bufferobject)
    gl.BindBuffer(gl.ARRAY_BUFFER, mesh.normal_bufferobject)
    gl.BufferData(gl.ARRAY_BUFFER, len(vertex_normals) * size_of(f32), &vertex_normals[0], gl.STATIC_DRAW)

    gl.EnableVertexAttribArray(1)
    gl.VertexAttribPointer(1, 3, gl.FLOAT, gl.FALSE, 3 * size_of(f32), cast(uintptr)0)
  }

  if len(vertex_uvs) == (len(vertex_positions) / 3) * 2 &&
     len(vertex_uvs) > 0 {
    gl.GenBuffers(1, &mesh.uv_bufferobject)
    gl.BindBuffer(gl.ARRAY_BUFFER, mesh.uv_bufferobject)
    gl.BufferData(gl.ARRAY_BUFFER, len(vertex_uvs) * size_of(f32), &vertex_uvs[0], gl.STATIC_DRAW)

    gl.EnableVertexAttribArray(2)
    gl.VertexAttribPointer(2, 2, gl.FLOAT, gl.FALSE, 2 * size_of(f32), cast(uintptr)0)
  }

  if len(vertex_colors) == len(vertex_positions) &&
     len(vertex_colors) > 0 {
    gl.GenBuffers(1, &mesh.color_bufferobject)
    gl.BindBuffer(gl.ARRAY_BUFFER, mesh.color_bufferobject)
    gl.BufferData(gl.ARRAY_BUFFER, len(vertex_colors) * size_of(f32), &vertex_colors[0], gl.STATIC_DRAW)

    gl.EnableVertexAttribArray(3)
    gl.VertexAttribPointer(3, 3, gl.FLOAT, gl.FALSE, 3 * size_of(f32), cast(uintptr)0)
  }

  if len(indices) > 0 {
    gl.GenBuffers(1, &mesh.indice_bufferobject)
    gl.BindBuffer(gl.ELEMENT_ARRAY_BUFFER, mesh.indice_bufferobject)
    gl.BufferData(gl.ELEMENT_ARRAY_BUFFER, len(indices) * size_of(f32), &indices[0], gl.STATIC_DRAW)
  }

  gl.BindVertexArray(0)

  mesh.model_matrix = identity_matrix()
  mesh.material = material
  mesh.indice_count = i32(len(indices))
  mesh.triangle_count = mesh.indice_count / 3;
  // fmt.printfln("VAO  %d\nVBO  %d\nEBO  %d\nTRIS %d", mesh.vao, mesh.position_bufferobject, mesh.indice_bufferobject, len(indices))
}

mesh_draw :: proc(mesh: Mesh, material_override: ^Material = {}, rendermode := MeshRenderMode.NORMAL) {
  mesh := mesh
  material := mesh.material

  if material.is_valid && (material_override == nil || !material_override.is_valid) {
    if rendermode == .NORMAL do gl.UseProgram(material.shader.program)
  } else if material_override.is_valid {
    if rendermode == .NORMAL do gl.UseProgram(material_override.shader.program)
    material = material_override^
  }
  shader := material.shader

  gl.UniformMatrix4fv(shader.parameters.inv_projection_matrix_location, 1, gl.FALSE, &shader.parameters.inv_projection_matrix[0, 0])
  gl.UniformMatrix4fv(shader.parameters.projection_matrix_location, 1, gl.FALSE, &shader.parameters.projection_matrix[0,0])
  gl.UniformMatrix4fv(shader.parameters.view_matrix_location, 1, gl.FALSE, &shader.parameters.view_matrix[0,0])
  gl.UniformMatrix4fv(shader.parameters.inv_view_matrix_location, 1, gl.FALSE, &shader.parameters.inv_view_matrix[0,0])
  gl.UniformMatrix4fv(shader.parameters.shadowmap_matrix_location, 1, gl.FALSE, &shader.parameters.shadowmap_matrix[0,0])
  gl.UniformMatrix4fv(shader.parameters.macroshadowmap_matrix_location, 1, gl.FALSE, &shader.parameters.macroshadowmap_matrix[0,0])
  gl.UniformMatrix4fv(shader.parameters.inv_macroshadowmap_matrix_location, 1, gl.FALSE, &shader.parameters.inv_macroshadowmap_matrix[0,0])

  gl.Uniform3fv(shader.parameters.light_position_location, 1, &shader.parameters.sun_position[0])


  gl.Uniform1i(shader.parameters.frame_number_location, shader.parameters.frame_number)

  gl.BindVertexArray(mesh.vao)
  if rendermode == .NORMAL {
    gl.Uniform1i(shader.parameters.shadowmap_texture_location, 1)
    gl.Uniform1i(shader.parameters.macroshadowmap_texture_location, 7)
    if material.shader.type == .TWO_DIMENSIONAL ||
      material.is_transparent {
        gl.Uniform1i(shader.parameters.screen_texture_location, 2)
        gl.Uniform1i(shader.parameters.depth_texture_location, 3)
        gl.Uniform1i(shader.parameters.volumetrics_texture_location, 6)
      }
  }
  if material.shader.type == .TWO_DIMENSIONAL {
    if rendermode == .NORMAL {
      gl.Uniform1i(shader.parameters.volumetric_depth_texture_location, 0)
      gl.Uniform1i(shader.parameters.normal_texture_location, 4)
      gl.Uniform1i(shader.parameters.input_texture_location, 5)
      gl.Uniform1i(shader.parameters.ssao_texture_location, 5)
      gl.Uniform1i(shader.parameters.base_cloud_noise_texture_location, 5)
      gl.Uniform1i(shader.parameters.detail_cloud_noise_texture_location, 6)
      gl.Uniform1i(shader.parameters.perlin_cloud_noise_texture_location, 9)
      gl.Uniform1i(shader.parameters.volumetric_history_texture_location, 7)
      gl.Uniform1i(shader.parameters.esm_shadowmap_texture_location, 1)
      gl.Uniform1i(shader.parameters.volumetric_motion_vectors_texture_location, 8)
      gl.Uniform1i(shader.parameters.blue_noise_texture_location, 8)
      gl.Uniform1i(shader.parameters.atmo_transmittance_lut_texture_location, 10)
      gl.Uniform1i(shader.parameters.atmo_scatter_lut_texture_location, 11)
      gl.Uniform1i(shader.parameters.atmo_irradiance_lut_texture_location, 12)
    }
    gl.Uniform1i(shader.parameters.blur_amount_location, i32(shader.parameters.blur_amount))
    gl.Uniform1i(shader.parameters.volumetrics_taa_frames_location, shader.parameters.volumetrics_taa_frames)

    gl.Uniform1f(shader.parameters.cloud_dome_radius_location, shader.parameters.cloud_dome_radius)

    gl.Uniform2fv(shader.parameters.resolution_location, 1, &shader.parameters.resolution[0])

    gl.UniformMatrix4fv(shader.parameters.prev_view_matrix_location, 1, gl.FALSE, &shader.parameters.prev_view_matrix[0,0])
    gl.UniformMatrix4fv(shader.parameters.prev_projection_matrix_location, 1, gl.FALSE, &shader.parameters.prev_projection_matrix[0,0])

    gl.DrawElements(gl.TRIANGLE_STRIP, 4, gl.UNSIGNED_INT, cast(rawptr)(cast(uintptr)0))
  } else {
    gl.Uniform3fv(shader.parameters.camera_position_location, 1, &shader.parameters.camera_position[0])

    if material.albedo_tint == {0, 0, 0} {
      material.albedo_tint = {1, 1, 1}
    }
    gl.Uniform3fv(shader.parameters.tint_location, 1, &material.albedo_tint[0])

    if material.uv == {0, 0, 0, 0} {
      material.uv = {0, 0, 1, 1}
    }
    gl.Uniform4fv(shader.parameters.uv_location, 1, &material.uv[0]);

    if material.albedo_textures[0] != 0 {
      gl.ActiveTexture(gl.TEXTURE0)
      gl.BindTexture(gl.TEXTURE_2D, material.albedo_textures[0])
    }
    if material.albedo_textures[1] != 0 {
      gl.ActiveTexture(gl.TEXTURE3)
      gl.BindTexture(gl.TEXTURE_2D, material.albedo_textures[1])
    }
    if material.albedo_textures[2] != 0 {
      gl.ActiveTexture(gl.TEXTURE4)
      gl.BindTexture(gl.TEXTURE_2D, material.albedo_textures[2])
    }

    if material.roughness_textures[0] != 0 {
      gl.ActiveTexture(gl.TEXTURE2)
      gl.BindTexture(gl.TEXTURE_2D, material.roughness_textures[0])
    }
    if material.roughness_textures[1] != 0 {
      gl.ActiveTexture(gl.TEXTURE5)
      gl.BindTexture(gl.TEXTURE_2D, material.roughness_textures[1])
    }
    if material.roughness_textures[2] != 0 {
      gl.ActiveTexture(gl.TEXTURE6)
      gl.BindTexture(gl.TEXTURE_2D, material.roughness_textures[2])
    }

    if material.normal_textures[0] != 0 {
      gl.ActiveTexture(gl.TEXTURE9)
      gl.BindTexture(gl.TEXTURE_2D, material.normal_textures[0])
    }
    if material.normal_textures[1] != 0 {
      gl.ActiveTexture(gl.TEXTURE10)
      gl.BindTexture(gl.TEXTURE_2D, material.normal_textures[1])
    }
    if material.normal_textures[2] != 0 {
      gl.ActiveTexture(gl.TEXTURE11)
      gl.BindTexture(gl.TEXTURE_2D, material.normal_textures[2])
    }

    gl.ActiveTexture(gl.TEXTURE12)
    gl.BindTexture(gl.TEXTURE_2D, shader.parameters.irradiance_lut_texture)

    nm := cast(matrix[3,3]f32)linalg.transpose(linalg.inverse(mesh.model_matrix))
    gl.UniformMatrix3fv(shader.parameters.normal_matrix_location, 1, gl.FALSE, &nm[0,0])

    if rendermode == .NORMAL {
      gl.Uniform1i(shader.parameters.atmo_irradiance_lut_texture_location, 12)

      gl.Uniform1i(shader.parameters.albedo_texture_location, 0)
      gl.Uniform1i(shader.parameters.secondary_albedo_texture_location, 3)
      gl.Uniform1i(shader.parameters.third_albedo_texture_location, 4)

      gl.Uniform1i(shader.parameters.roughness_texture_location, 2)
      gl.Uniform1i(shader.parameters.secondary_roughness_texture_location, 5)
      gl.Uniform1i(shader.parameters.third_roughness_texture_location, 6)

      gl.Uniform1i(shader.parameters.geonormal_texture_location, 9)
      gl.Uniform1i(shader.parameters.secondary_geonormal_texture_location, 10)
      gl.Uniform1i(shader.parameters.third_geonormal_texture_location, 11)

      gl.Uniform1i(shader.parameters.esm_shadowmap_texture_location, 8)
    }

    gl.Uniform1f(shader.parameters.roughness_strength_location, material.roughness_strength)
    gl.Uniform1f(shader.parameters.metallic_strength_location, material.metallic_strength)

    gl.UniformMatrix4fv(shader.parameters.model_matrix_location, 1, gl.FALSE, &mesh.model_matrix[0,0])
    // gl.UniformMatrix4fv(shader.parameters.projection_matrix_location, 1, gl.FALSE, &shader.parameters.projection_matrix[0,0])
    // gl.UniformMatrix4fv(shader.parameters.view_matrix_location, 1, gl.FALSE, &shader.parameters.view_matrix[0,0])
    // gl.UniformMatrix4fv(shader.parameters.shadowmap_matrix_location, 1, gl.FALSE, &shader.parameters.shadowmap_matrix[0,0])

    gl.DrawElements(gl.TRIANGLES, mesh.triangle_count * 3, gl.UNSIGNED_INT, cast(rawptr)(cast(uintptr)0))
  }
}

mesh_delete :: proc(mesh: Mesh) {
  mesh := mesh
  gl.DeleteBuffers(1, &mesh.position_bufferobject)
  gl.DeleteBuffers(1, &mesh.indice_bufferobject)
  gl.DeleteVertexArrays(1, &mesh.vao)
}


shader_compilemodule :: proc(source: cstring, type: u32, filename := "unknown") -> GpuID {
  source := source
  shader := gl.CreateShader(type)
  gl.ShaderSource(shader, 1, &source, nil)
  gl.CompileShader(shader)

  success: i32
  gl.GetShaderiv(shader, gl.COMPILE_STATUS, &success)
  if success != i32(gl.TRUE) {
    shader_error_log: [512]u8
    len: i32
    gl.GetShaderInfoLog(shader, 512, &len, &shader_error_log[0])
    fmt.eprintfln("Shader %s compilation error in %s: %s",
        (type == gl.FRAGMENT_SHADER) ? "fragment" : "vertex",
        filename,
        shader_error_log[:len]
    )
  } else {
    fmt.printfln("Shader %s %s successfully loaded", 
        (type == gl.FRAGMENT_SHADER) ? "fragment" : "vertex  ",
        filename
    )
  }

  return shader
}

shader_resolve_imports :: proc(source: cstring) -> cstring {
  src := string(source)
  sb := strings.builder_make(context.temp_allocator)

  query := "#import("
  line, col := 1, 0
  chunk_begin := 0

  i := 0
  for i + len(query) <= len(src) {
    if src[i] == '\n' {
      line += 1
      col = 0
    } else {
      col += 1
    }

    if src[i:i+len(query)] != query {
      i += 1
      continue
    }

    path_base := src[i+len(query):]
    assert(len(path_base) > 0 && (path_base[0] == '\'' || path_base[0] == '"'),
      fmt.tprintf("Path for shader import does not contain a string path (%d:%d)", line, col))

    quote := path_base[0]
    end := strings.index_byte(path_base[1:], quote)
    assert(end >= 0, fmt.tprintf("Unterminated import path (%d:%d)", line, col))
    path := path_base[1:1+end]

    assert(strings.contains_rune(path, ':'), fmt.tprintf("Path for shader import does not have a subsection %s", path))

    // find the closing ')' after the closing quote
    after_quote := i + len(query) + 1 + end + 1
    close_rel := strings.index_byte(src[after_quote:], ')')
    assert(close_rel >= 0, fmt.tprintf("Missing ')' on import (%d:%d)", line, col))
    chunk_end := after_quote + close_rel + 1

    colon_index := strings.index_rune(path, ':')
    subsection := path[colon_index+1:]
    path_subsection := path[0:colon_index]
    assert(len(subsection) > 0, fmt.tprintf("Non existent subsection %s", path))

    fmt.printfln("[Preprocessing] loading %s", path_subsection)
    file_contents, read_err := os.read_entire_file_from_path(path_subsection, context.temp_allocator)
    assert(read_err == nil, fmt.tprintf("Shader import on (%d:%d) could not load file %s", line, col, path))

    section_begin, section_end := -1, -1
    for j in 0..<len(file_contents) {
      if string(file_contents[j:j+len(subsection)]) != subsection || 
          file_contents[j+len(subsection)] != '\\' {
        continue
      }
      section_begin = j+len(subsection)+1
      str := string(file_contents[section_begin:])

      for k in section_begin..<len(file_contents) {
        if file_contents[k] == '\n' {
          section_end = k
          break
        }
      }
      assert(section_end > section_begin, "Could not find section end for shader import")
      break
    }
    assert(section_begin != -1 && section_end != -1, fmt.tprintf("Could not find section %s in %s", subsection, path))

    strings.write_string(&sb, src[chunk_begin:i])
    strings.write_bytes(&sb, file_contents[section_begin:section_end])
    // strings.write_byte(&sb, '\n')

    chunk_begin = chunk_end
    i = chunk_end
  }

  strings.write_string(&sb, src[chunk_begin:])

  out, err := strings.to_cstring(&sb)
  assert(err == nil, "Could not resolve shader imports from copy error...")
  return out
}

shader_compileprogram :: proc(
  fragmentSource: cstring,
  vertexSource: cstring,
  type: ShaderType,
  fragment_filename := "unknown",
  vertex_filename := "unknown"
) -> Shader {
  shader_program := gl.CreateProgram()
  fragment_shader := shader_compilemodule(shader_resolve_imports(fragmentSource), gl.FRAGMENT_SHADER, fragment_filename)
  vertex_shader := shader_compilemodule(shader_resolve_imports(vertexSource), gl.VERTEX_SHADER, vertex_filename)

  gl.AttachShader(shader_program, fragment_shader)
  gl.AttachShader(shader_program, vertex_shader)
  gl.LinkProgram(shader_program)
  gl.DeleteShader(fragment_shader)
  gl.DeleteShader(vertex_shader)

  shader: Shader
  shader.program = shader_program
  shader.type = type
  shader.vertex_source_path = vertex_filename
  shader.fragment_source_path = fragment_filename
  shader_init(&shader)
  
  return shader
}

shader_init :: proc(shader: ^Shader) {
  shader.parameters.shadowmap_matrix_location = gl.GetUniformLocation(shader.program, "shadowmap_matrix")
  shader.parameters.macroshadowmap_texture_location = gl.GetUniformLocation(shader.program, "macroshadowmap_texture")
  shader.parameters.macroshadowmap_matrix_location = gl.GetUniformLocation(shader.program, "macroshadowmap_matrix")
  shader.parameters.inv_macroshadowmap_matrix_location = gl.GetUniformLocation(shader.program, "inv_macroshadowmap_matrix")

  shader.parameters.inv_view_matrix_location = gl.GetUniformLocation(shader.program, "inv_view_matrix")
  shader.parameters.inv_projection_matrix_location = gl.GetUniformLocation(shader.program, "inv_projection_matrix")

  shader.parameters.prev_projection_matrix_location = gl.GetUniformLocation(shader.program, "prev_projection_matrix")
  shader.parameters.prev_view_matrix_location = gl.GetUniformLocation(shader.program, "prev_view_matrix")

  shader.parameters.projection_matrix_location = gl.GetUniformLocation(shader.program, "projection_matrix")
  shader.parameters.view_matrix_location = gl.GetUniformLocation(shader.program, "view_matrix")

  shader.parameters.model_matrix_location = gl.GetUniformLocation(shader.program, "model_matrix")

  shader.parameters.frame_number_location = gl.GetUniformLocation(shader.program, "frame_number")
  // switch shader.type {
  //   case .THREE_DIMENSIONAL:
      shader.parameters.normal_matrix_location = gl.GetUniformLocation(shader.program, "normal_matrix")
      shader.parameters.uv_location = gl.GetUniformLocation(shader.program, "uv");
      shader.parameters.tint_location = gl.GetUniformLocation(shader.program, "tint")
      shader.parameters.albedo_texture_location = gl.GetUniformLocation(shader.program, "albedo_texture")
      shader.parameters.secondary_albedo_texture_location = gl.GetUniformLocation(shader.program, "secondary_albedo_texture")
      shader.parameters.third_albedo_texture_location = gl.GetUniformLocation(shader.program, "third_albedo_texture")
      shader.parameters.secondary_roughness_texture_location = gl.GetUniformLocation(shader.program, "secondary_roughness_texture")
      shader.parameters.third_roughness_texture_location = gl.GetUniformLocation(shader.program, "third_roughness_texture")
      shader.parameters.geonormal_texture_location = gl.GetUniformLocation(shader.program, "geometry_normal_texture")
      shader.parameters.secondary_geonormal_texture_location = gl.GetUniformLocation(shader.program, "secondary_geometry_normal_texture")
      shader.parameters.third_geonormal_texture_location = gl.GetUniformLocation(shader.program, "third_geometry_normal_texture")
      shader.parameters.shadowmap_texture_location = gl.GetUniformLocation(shader.program, "shadowmap_texture")
      shader.parameters.light_position_location = gl.GetUniformLocation(shader.program, "light_pos")
      shader.parameters.camera_position_location = gl.GetUniformLocation(shader.program, "camera_pos")
      shader.parameters.model_matrix_location = gl.GetUniformLocation(shader.program, "model_matrix")
      shader.parameters.view_matrix_location = gl.GetUniformLocation(shader.program, "view_matrix")
      shader.parameters.roughness_texture_location = gl.GetUniformLocation(shader.program, "roughness_texture")
      shader.parameters.roughness_strength_location = gl.GetUniformLocation(shader.program, "roughness_strength")
      shader.parameters.metallic_strength_location = gl.GetUniformLocation(shader.program, "metallic_strength")
      shader.parameters.esm_shadowmap_texture_location = gl.GetUniformLocation(shader.program, "esm_shadowmap_texture")
      shader.parameters.cubemap_texture_location = gl.GetUniformLocation(shader.program, "cubemap")
    // case .TWO_DIMENSIONAL:
      shader.parameters.atmo_scatter_lut_texture_location = gl.GetUniformLocation(shader.program, "atmo_scatter_lut_texture")
      shader.parameters.atmo_transmittance_lut_texture_location = gl.GetUniformLocation(shader.program, "atmo_transmittance_lut_texture")
      shader.parameters.atmo_irradiance_lut_texture_location = gl.GetUniformLocation(shader.program, "atmo_irradiance_lut_texture")
      shader.parameters.resolution_location = gl.GetUniformLocation(shader.program, "resolution")
      shader.parameters.blue_noise_texture_location = gl.GetUniformLocation(shader.program, "blue_noise_texture")
      shader.parameters.volumetrics_texture_location = gl.GetUniformLocation(shader.program, "volumetrics_texture")
      shader.parameters.volumetric_depth_texture_location = gl.GetUniformLocation(shader.program, "volumetric_depth_texture")
      shader.parameters.screen_texture_location = gl.GetUniformLocation(shader.program, "screen_texture")
      shader.parameters.ssao_texture_location = gl.GetUniformLocation(shader.program, "ssao_texture")
      shader.parameters.depth_texture_location = gl.GetUniformLocation(shader.program, "depth_texture")
      shader.parameters.normal_texture_location = gl.GetUniformLocation(shader.program, "normal_texture")
      shader.parameters.input_texture_location = gl.GetUniformLocation(shader.program, "input_texture");
      shader.parameters.blur_amount_location = gl.GetUniformLocation(shader.program, "blur_size")
      shader.parameters.volumetrics_taa_frames_location = gl.GetUniformLocation(shader.program, "volumetrics_taa_frames")
      shader.parameters.cloud_dome_radius_location = gl.GetUniformLocation(shader.program, "cloud_dome_radius")
      shader.parameters.base_cloud_noise_texture_location = gl.GetUniformLocation(shader.program, "base_cloud_noise")
      shader.parameters.detail_cloud_noise_texture_location = gl.GetUniformLocation(shader.program, "detail_cloud_noise")
      shader.parameters.perlin_cloud_noise_texture_location = gl.GetUniformLocation(shader.program, "perlin_cloud_noise")
      shader.parameters.volumetric_history_texture_location = gl.GetUniformLocation(shader.program, "volumetric_history_texture")
      shader.parameters.volumetric_motion_vectors_texture_location = gl.GetUniformLocation(shader.program, "volumetric_motion_vectors_texture")
      shader.parameters.quad_position_location = gl.GetUniformLocation(shader.program, "quad_position")
      shader.parameters.quad_size_location = gl.GetUniformLocation(shader.program, "quad_size")
      shader.parameters.quad_color_location = gl.GetUniformLocation(shader.program, "quad_color")
      shader.parameters.quad_is_char_location = gl.GetUniformLocation(shader.program, "is_char")
      shader.parameters.quad_msdf_texture_location = gl.GetUniformLocation(shader.program, "msdf_font_texture")
      shader.parameters.quad_char_weight_location = gl.GetUniformLocation(shader.program, "quad_char_weight")
    // case .SHADOWMAP:
  // }
}

shader_delete :: proc(shader: Shader) {
  gl.DeleteProgram(shader.program)
}

renderer_info :: proc() {
  max_vertex_attributes: i32
  gl.GetIntegerv(gl.MAX_VERTEX_ATTRIBS, &max_vertex_attributes)
  fmt.printfln("MAX VERTEX ATTRIBUTES %d", max_vertex_attributes)

  max_fragment_attributes: i32
  gl.GetIntegerv(gl.MAX_FRAGMENT_INPUT_COMPONENTS, &max_fragment_attributes)
  fmt.printfln("MAX FRAGMENT ATTRIBUTES %d", max_fragment_attributes)

  max_texture_units: i32
  gl.GetIntegerv(gl.MAX_TEXTURE_UNITS, &max_texture_units)
  fmt.printfln("MAX TEXTURE UNITS %d", max_texture_units)

  max_tex_size: i32
  gl.GetIntegerv(gl.MAX_TEXTURE_SIZE, &max_tex_size)
  fmt.printfln("MAX TEXTURE SIZE %dx%d", max_tex_size, max_tex_size)

  max_layers: i32
  gl.GetIntegerv(gl.MAX_3D_TEXTURE_SIZE, &max_tex_size)
  gl.GetIntegerv(gl.MAX_ARRAY_TEXTURE_LAYERS, &max_layers)
  fmt.printfln("MAX 3D TEXTURE SIZE %dx%dx%d", max_tex_size, max_layers, max_tex_size)

  fmt.printfln("OpenGL version  : %s", gl.GetString(gl.VERSION))
  fmt.printfln("OpenGL renderer : %s", gl.GetString(gl.RENDERER))
  fmt.printfln("OpenGL vendor   : %s", gl.GetString(gl.VENDOR))
}

texture_load :: proc(filepath: string, srgb := false) -> (out: u32) {
  out, _ = texture_load_with_dimensions(filepath, srgb)
  return
}
texture_init :: proc(img_channels: i32 = 3, img_w: i32, img_h: i32, img_data: [^]byte, mipmaps := false, srgb := false) -> u32 {
  texture: u32

  gl.GenTextures(1, &texture)
  gl.BindTexture(gl.TEXTURE_2D, texture)
  gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.REPEAT)
  gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.REPEAT)
  gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR)
  if img_channels == 1 {
    gl.TexImage2D(gl.TEXTURE_2D, 0, gl.RED, img_w, img_h,
      0, gl.RED, gl.UNSIGNED_BYTE, &img_data[0])
  } else {
    // gl.TexImage2D(gl.TEXTURE_2D, 0, (srgb) ? gl.SRGB8_ALPHA8 : gl.RGBA,
    //   img_w, img_h,
    //   0, (img_channels == 3) ? gl.RGB : gl.RGBA, gl.UNSIGNED_BYTE, &img_data[0])
    gl.TexImage2D(gl.TEXTURE_2D, 0, (srgb) ? gl.SRGB8_ALPHA8 : ((img_channels == 3) ? gl.RGB32F : gl.RGBA32F),
      img_w, img_h,
      0, (img_channels == 3) ? gl.RGB : gl.RGBA, gl.UNSIGNED_BYTE, &img_data[0])
  }
  if mipmaps {
    gl.GenerateMipmap(gl.TEXTURE_2D)
    gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR)
  } else {
    gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR)
  }
  return texture
}
texture_load_cubemap :: proc(paths_to_faces: []string, srgb := true) -> GpuID {
  assert(len(paths_to_faces) == 6, "Have to pass 6 faces for a cubemap")
  cubemap: GpuID
  gl.GenTextures(1, &cubemap)
  gl.BindTexture(gl.TEXTURE_CUBE_MAP, cubemap)

  for i in 0..<6 {
    filepath := paths_to_faces[i]
    file_stat, _ := os.stat(filepath, context.temp_allocator)
    cached_filename := fmt.tprintf("%s.img.cache", filepath)

    if os.exists(cached_filename) {
      cached_contents, err := os.read_entire_file_from_path(cached_filename, context.temp_allocator)
      assert(err == os.General_Error.None)
      base := cast([^]i64)raw_data(cached_contents)
      if file_stat.creation_time._nsec == base[0] {
        cscope := profile_begin(false)
        fmt.printf("Loading cubemap face image from cache %s ", cached_filename)
        half_base := cast([^]i32)&base[1]
        img_w, img_h, img_channels := half_base[0], half_base[1], half_base[2]
        fmt.printf("%dx%d %d ", img_w, img_h, img_channels)
        img_data := (cast([^]byte)(&half_base[3]))[:(img_w*img_h*img_channels)]

        gl.TexImage2D(gl.TEXTURE_CUBE_MAP_POSITIVE_X + u32(i),
          0, (srgb) ? gl.SRGB8_ALPHA8 : ((img_channels == 3) ? gl.RGB32F : gl.RGBA32F), img_w, img_h, 0, (img_channels == 3) ? gl.RGB : gl.RGBA, gl.UNSIGNED_BYTE, &img_data[0])

        profile_end(cscope)
        continue
      } else {
        os.remove(cached_filename)
      }
    }

    contents := os.read_entire_file_from_path(filepath, context.allocator) or_else nil

    if contents == nil {
      fmt.eprintfln("Failed to read %s image", filepath)
    }

    img_w, img_h, img_channels: i32
    img_data := stbi.load_from_memory(&contents[0], i32(len(contents)), 
      &img_w, &img_h, &img_channels, 0)
    defer stbi.image_free(img_data)

    if img_data == nil {
      fmt.eprintfln("Failed to parse %s image", filepath)
    }

    gl.TexImage2D(gl.TEXTURE_CUBE_MAP_POSITIVE_X + u32(i),
      0, (srgb) ? gl.SRGB8_ALPHA8 : ((img_channels == 3) ? gl.RGB32F : gl.RGBA32F), img_w, img_h, 0, (img_channels == 3) ? gl.RGB : gl.RGBA, gl.UNSIGNED_BYTE, &img_data[0])

    {
      fmt.printfln("Caching image %s", filepath)
      cached_file, e := os.open(cached_filename, {.Read, .Write, .Create})
      assert(e == os.General_Error.None)
      os.write_ptr(cached_file, &file_stat.creation_time._nsec, 8)
      os.write_ptr(cached_file, &img_w, 4)
      os.write_ptr(cached_file, &img_h, 4)
      os.write_ptr(cached_file, &img_channels, 4)
      os.write_ptr(cached_file, img_data, int(img_h*img_w*img_channels))
      os.close(cached_file)
    }
  }
  gl.GenerateMipmap(gl.TEXTURE_CUBE_MAP)
  gl.TexParameteri(gl.TEXTURE_CUBE_MAP, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR)
  gl.TexParameteri(gl.TEXTURE_CUBE_MAP, gl.TEXTURE_MAG_FILTER, gl.LINEAR)
  gl.TexParameteri(gl.TEXTURE_CUBE_MAP, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
  gl.TexParameteri(gl.TEXTURE_CUBE_MAP, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)
  gl.TexParameteri(gl.TEXTURE_CUBE_MAP, gl.TEXTURE_WRAP_R, gl.CLAMP_TO_EDGE)

  return cubemap
}
texture_load_with_dimensions :: proc(filepath: string, srgb := false, mipmaps := true) -> (u32, IVec2) {
  file_stat, _ := os.stat(filepath, context.temp_allocator)
  cached_filename := fmt.tprintf("%s.img.cache", filepath)

  if os.exists(cached_filename) {
    cached_contents, err := os.read_entire_file_from_path(cached_filename, context.temp_allocator)
    assert(err == os.General_Error.None)
    base := cast([^]i64)raw_data(cached_contents)
    if file_stat.creation_time._nsec == base[0] {
      cscope := profile_begin(false)
      fmt.printf("Loading image from cache %s ", cached_filename)
      half_base := cast([^]i32)&base[1]
      img_w, img_h, img_channels := half_base[0], half_base[1], half_base[2]
      fmt.printf("%dx%d %d ", img_w, img_h, img_channels)
      img_data := (cast([^]byte)(&half_base[3]))[:(img_w*img_h*img_channels)]
      texture := texture_init(img_channels, img_w, img_h, &img_data[0], mipmaps, srgb)
      profile_end(cscope)
      return texture, {img_w, img_h}
    } else {
      os.remove(cached_filename)
    }
  }

  contents := os.read_entire_file_from_path(filepath, context.allocator) or_else nil

  if contents == nil {
    fmt.eprintfln("Failed to read %s image", filepath)
  }

  img_w, img_h, img_channels: i32
  img_data := stbi.load_from_memory(&contents[0], i32(len(contents)), 
    &img_w, &img_h, &img_channels, 0)
  defer stbi.image_free(img_data)

  // img_w, img_h, img_channels, img_data := ppm_parse(filepath)
  // defer free(img_data)

  if img_data == nil {
    fmt.eprintfln("Failed to parse %s image", filepath)
  }

  texture := texture_init(img_channels, img_w, img_h, img_data, mipmaps, srgb)

  {
    fmt.printfln("Caching image %s", filepath)
    cached_file, e := os.open(cached_filename, {.Read, .Write, .Create})
    assert(e == os.General_Error.None)
    os.write_ptr(cached_file, &file_stat.creation_time._nsec, 8)
    os.write_ptr(cached_file, &img_w, 4)
    os.write_ptr(cached_file, &img_h, 4)
    os.write_ptr(cached_file, &img_channels, 4)
    os.write_ptr(cached_file, img_data, int(img_h*img_w*img_channels))
    os.close(cached_file)
  }

  return texture, {img_w, img_h}
}

textures_delete :: proc(t: ..GpuID) {
  t := t
  gl.DeleteTextures(i32(len(t)), &t[0])
}

Framebuffer :: struct {
  color_texture,
  color_texturearray,
  depth_texture,
  normal_texture,
  red_texture,
  vector_texture,
  framebuffer: GpuID,
  material: Material,
  size: IVec2,
  layers: i32,
  type: bit_set[FramebufferType]
}

FramebufferType :: enum {
  COLOR,
  COLOR_ARRAY,
  NORMAL,
  DEPTH,
  RED,
  REVERSED_Z,
  TEMPORAL_COLOR,
  MOTION_VECTOR
}

FramebufferFiltering :: enum i32 {
  LINEAR = gl.LINEAR, 
  NEAREST = gl.NEAREST
}

// NOTE: Here I assume that some specific framebuffer type combinations don't appear
framebuffer_init :: proc(
  framebuffer: ^Framebuffer,
  size: IVec2,
  type: bit_set[FramebufferType],
  shader_name: string = "",
  shader_type: ShaderType = .THREE_DIMENSIONAL,
  msaa: bool = false,
  msaa_samples: i32 = 8,
  layers: i32 = 0,
  filtering: FramebufferFiltering = .LINEAR
) {
  filter := i32(filtering)
  if len(shader_name) != 0 {
    framebuffer.material = asset_loader_material(0, 0, shader_name, shader_type)
  }

  texture_attachment: u32 = (msaa) ? gl.TEXTURE_2D_MULTISAMPLE : gl.TEXTURE_2D
  framebuffer.size = size
  framebuffer.type = type
  framebuffer.layers = layers

  gl.GenFramebuffers(1, &framebuffer.framebuffer)
  gl.BindFramebuffer(gl.FRAMEBUFFER, framebuffer.framebuffer)

  if .RED in type {
    gl.GenTextures(1, &framebuffer.red_texture)
    gl.BindTexture(gl.TEXTURE_2D, framebuffer.red_texture)

    gl.TexImage2D(gl.TEXTURE_2D, 0, gl.R32F, size.x, size.y, 0, gl.RED, gl.FLOAT, nil)

    gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, filter)
    gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, filter)

    gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
    gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)

    just_red := (type == {.RED})
    if just_red {
      gl.FramebufferTexture2D(
        gl.FRAMEBUFFER,
        gl.COLOR_ATTACHMENT0,
        gl.TEXTURE_2D,
        framebuffer.red_texture,
        0
      )
    } else {
      // Hopefully a fb that contains normals/motion vecs doesn't appear here...
      gl.FramebufferTexture2D(
        gl.FRAMEBUFFER,
        gl.COLOR_ATTACHMENT1,
        gl.TEXTURE_2D,
        framebuffer.red_texture,
        0
      )

      draw_attachments := []u32 {
        gl.COLOR_ATTACHMENT0,
        gl.COLOR_ATTACHMENT1
      }
      gl.DrawBuffers(2, &draw_attachments[0])
    }

  } 
  if .DEPTH in type {
    gl.GenTextures(1, &framebuffer.depth_texture)
    gl.BindTexture(texture_attachment, framebuffer.depth_texture)

    if msaa {
      gl.TexImage2DMultisample(gl.TEXTURE_2D_MULTISAMPLE, msaa_samples, gl.DEPTH_COMPONENT32F, size.x, size.y, gl.TRUE)
    } else {
      gl.TexImage2D(gl.TEXTURE_2D, 0, gl.DEPTH_COMPONENT32F, size.x, size.y, 0, gl.DEPTH_COMPONENT, gl.FLOAT, nil)

      gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, filter)
      gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, filter)

      gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
      gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)
    }

    gl.FramebufferTexture2D(
      gl.FRAMEBUFFER,
      gl.DEPTH_ATTACHMENT,
      texture_attachment,
      framebuffer.depth_texture,
      0
    )
  }

  if .COLOR in type {
    gl.GenTextures(1, &framebuffer.color_texture)
    gl.BindTexture(texture_attachment, framebuffer.color_texture)

    if msaa {
      gl.TexImage2DMultisample(
        gl.TEXTURE_2D_MULTISAMPLE,
        msaa_samples,
        gl.RGBA16F,
        size.x,
        size.y,
        gl.TRUE
      )

    } else {
      gl.TexImage2D(gl.TEXTURE_2D, 0, gl.RGBA16F, size.x, size.y, 0, gl.RGBA, gl.FLOAT, nil)

      gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR)
      gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR)
      gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
      gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)
    }

    gl.FramebufferTexture2D(
      gl.FRAMEBUFFER,
      gl.COLOR_ATTACHMENT0,
      texture_attachment,
      framebuffer.color_texture,
      0
    )

  }

  if .NORMAL in type {
    gl.GenTextures(1, &framebuffer.normal_texture)
    gl.BindTexture(texture_attachment, framebuffer.normal_texture)

    if msaa {
      gl.TexImage2DMultisample(gl.TEXTURE_2D_MULTISAMPLE, msaa_samples, gl.RGBA16F, size.x, size.y, gl.TRUE)
    } else {
      gl.TexImage2D(gl.TEXTURE_2D, 0, gl.RGBA16F, size.x, size.y, 0, gl.RGBA, gl.FLOAT, nil)

      gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST)
      gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST)
      gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
      gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)
    }

    gl.FramebufferTexture2D(
      gl.FRAMEBUFFER,
      gl.COLOR_ATTACHMENT1,
      texture_attachment,
      framebuffer.normal_texture,
      0
    )

    draw_attachments := []u32 {
      gl.COLOR_ATTACHMENT0,
      gl.COLOR_ATTACHMENT1,
    }
    gl.DrawBuffers(2, &draw_attachments[0])
  }

  if .COLOR_ARRAY in type {
    gl.GenTextures(1, &framebuffer.color_texturearray)
    gl.BindTexture(gl.TEXTURE_2D_ARRAY, framebuffer.color_texturearray)

    gl.TexImage3D(gl.TEXTURE_2D_ARRAY, 0,
      gl.RGBA16F, size.x, size.y, layers, 0, gl.RGBA, gl.FLOAT, nil)

    gl.TexParameteri(gl.TEXTURE_2D_ARRAY, gl.TEXTURE_MIN_FILTER, filter)
    gl.TexParameteri(gl.TEXTURE_2D_ARRAY, gl.TEXTURE_MAG_FILTER, filter)
    gl.TexParameteri(gl.TEXTURE_2D_ARRAY, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
    gl.TexParameteri(gl.TEXTURE_2D_ARRAY, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)

    gl.FramebufferTextureLayer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, framebuffer.color_texturearray, 0, 0)
  }

  if .MOTION_VECTOR in type && !(.NORMAL in type) {
    gl.GenTextures(1, &framebuffer.vector_texture)
    gl.BindTexture(gl.TEXTURE_2D, framebuffer.vector_texture)

    gl.TexImage2D(gl.TEXTURE_2D, 0, gl.RGB16F, size.x, size.y, 0, gl.RGB, gl.HALF_FLOAT, nil)

    gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST)
    gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST)

    gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
    gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)

    gl.FramebufferTexture2D(
      gl.FRAMEBUFFER,
      gl.COLOR_ATTACHMENT1,
      gl.TEXTURE_2D,
      framebuffer.vector_texture,
      0
    )

    draw_attachments := []u32 {
      gl.COLOR_ATTACHMENT0,
      gl.COLOR_ATTACHMENT1
    }
    gl.DrawBuffers(2, &draw_attachments[0])
  }

  if gl.CheckFramebufferStatus(gl.FRAMEBUFFER) != gl.FRAMEBUFFER_COMPLETE {
    fmt.eprintfln("Failed to init framebuffer 0x%X",
      gl.CheckFramebufferStatus(gl.FRAMEBUFFER))
  }
}

framebuffer_attach_depth_texture :: proc(framebuffer: ^Framebuffer, texture: GpuID) {
  framebuffer.depth_texture = texture
  gl.BindTexture(gl.TEXTURE_2D, texture)
  gl.BindFramebuffer(gl.FRAMEBUFFER, framebuffer.framebuffer)
  gl.FramebufferTexture2D(gl.FRAMEBUFFER,
    gl.DEPTH_ATTACHMENT, gl.TEXTURE_2D, texture, 0)
}

// TODO: add framebuffer_resize

framebuffer_delete :: proc(framebuffer: Framebuffer) {
  framebuffer := framebuffer
  gl.DeleteTextures(1, &framebuffer.color_texture)
  gl.DeleteTextures(1, &framebuffer.depth_texture)
  gl.DeleteFramebuffers(1, &framebuffer.framebuffer)
}

FramebufferBlitType :: enum {
  COLOR,
  DEPTH
}

framebuffer_blit :: proc(framebuffer_from: Framebuffer, framebuffer_to: Framebuffer, blit_type: bit_set[FramebufferBlitType] = {.COLOR}) {
  gl.BindFramebuffer(gl.READ_FRAMEBUFFER, framebuffer_from.framebuffer)
  gl.BindFramebuffer(gl.DRAW_FRAMEBUFFER, framebuffer_to.framebuffer)
  blit_buffer: u32 = (.DEPTH in blit_type) ? gl.DEPTH_BUFFER_BIT : 0
  if (.COLOR in blit_type) do blit_buffer |= gl.COLOR_BUFFER_BIT

  gl.BlitFramebuffer(0, 0, framebuffer_from.size.x, framebuffer_from.size.y,
    0, 0, framebuffer_to.size.x, framebuffer_to.size.y, blit_buffer, (.DEPTH in blit_type) ? gl.NEAREST : gl.LINEAR)
}

DebugVertex :: struct {
  position, color: Vec3
}

DebugRenderer :: struct {
  shader: Shader,
  line_vertices: [dynamic]DebugVertex,
  vao,
  vbo: GpuID
}

debugrenderer_init :: proc(debug_renderer: ^DebugRenderer) {
  #assert(size_of(Vec3) == 12)
  gl.GenVertexArrays(1, &debug_renderer.vao)
  gl.BindVertexArray(debug_renderer.vao)

  gl.GenBuffers(1, &debug_renderer.vbo)
  gl.BindBuffer(gl.ARRAY_BUFFER, debug_renderer.vbo)
  gl.BufferData(gl.ARRAY_BUFFER, 0, nil, gl.DYNAMIC_DRAW)

  gl.EnableVertexAttribArray(0)
  gl.VertexAttribPointer(0, 3, gl.FLOAT, gl.FALSE, size_of(DebugVertex), offset_of(DebugVertex, position))
  gl.EnableVertexAttribArray(1)
  gl.VertexAttribPointer(1, 3, gl.FLOAT, gl.FALSE, size_of(DebugVertex), offset_of(DebugVertex, color))

  debug_renderer.shader = asset_loader_material(0, 0, "debug", .THREE_DIMENSIONAL).shader
}

debugrenderer_draw :: proc(debug_renderer: ^DebugRenderer) {
  if len(debug_renderer.line_vertices) == 0 do return

  gl.BindVertexArray(debug_renderer.vao)
  gl.BindBuffer(gl.ARRAY_BUFFER, debug_renderer.vbo)
  gl.BufferData(gl.ARRAY_BUFFER, len(debug_renderer.line_vertices) * size_of(DebugVertex), &debug_renderer.line_vertices[0], gl.DYNAMIC_DRAW)

  gl.UseProgram(debug_renderer.shader.program)
  gl.UniformMatrix4fv(debug_renderer.shader.parameters.view_matrix_location, 1, gl.FALSE, &debug_renderer.shader.parameters.view_matrix[0,0])
  gl.UniformMatrix4fv(debug_renderer.shader.parameters.projection_matrix_location, 1, gl.FALSE, &debug_renderer.shader.parameters.projection_matrix[0,0])
  gl.DrawArrays(gl.LINES, 0, i32(len(debug_renderer.line_vertices)))

  clear(&debug_renderer.line_vertices)
}

debugrenderer_linebatch :: proc(debug_renderer: ^DebugRenderer, start, end, color: Vec3) {
  append(&debug_renderer.line_vertices, DebugVertex{start, color})
  append(&debug_renderer.line_vertices, DebugVertex{end, color})
}
