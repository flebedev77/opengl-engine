package atmo_bake
import "core:fmt"
import "base:intrinsics"
import "core:os"
import "core:time"
import "core:strconv"
import "core:strings"
import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"
import gl "vendor:OpenGL"

LoadRenderTextureF16 :: proc(w, h: i32) -> rl.RenderTexture2D {
  rt: rl.RenderTexture2D
  rt.id = rlgl.LoadFramebuffer();
  if (rt.id > 0) {
    pixel_format := rl.PixelFormat.UNCOMPRESSED_R16G16B16A16
    rlgl.EnableFramebuffer(rt.id);
    rt.texture.id = rlgl.LoadTexture(nil, w, h,
      i32(pixel_format), 1);
    
    rt.texture.width = w;
    rt.texture.height = h;
    rt.texture.format = pixel_format;
    rt.texture.mipmaps = 1;
    rlgl.FramebufferAttach(rt.id, rt.texture.id,
      i32(rlgl.FramebufferAttachType.COLOR_CHANNEL0),
      i32(rlgl.FramebufferAttachTextureType.TEXTURE2D), 0)
    
    if (!rlgl.FramebufferComplete(rt.id)){
      panic("FBO incomplete")
    }
    rlgl.DisableFramebuffer();
  }
  return rt;
}

bake_params: struct {
  // Inscatter
  view_sun_cos,
  sun_zenith_cos,
  view_zenith_cos,
  altitude,
  // Transmittance
  trans_view_zenith_cos,
  trans_altitude,
  // Irradiance
  irrad_sun_zenith_cos,
  irrad_altitude: i32
} = {32, 32, 64, 32, // Inscatter
     64, 32, // Transmittance
     128, 16} // Irradiance

// Dimension	             Size	 Texture axis
// ν (view-sun cosine)	    8	     x (packed)
// μ_s (sun zenith cosine)	32	   x (packed)
// μ (view zenith cosine)	  128	   y
// r (altitude)	            32	   z

table_x_res,
table_y_res,
table_z_res := bake_params.view_sun_cos * bake_params.sun_zenith_cos,
            bake_params.view_zenith_cos,
            bake_params.altitude

fbuff_slices: [dynamic]rl.RenderTexture2D
transmittance_lut_fb: rl.RenderTexture2D
irradiance_lut_fb: rl.RenderTexture2D

display_slice_sliderdata: SliderData = {value = 0, min_value = 0, max_value = f32(table_z_res-1)}
debug_exposure_sliderdata: SliderData = {value = 1, min_value = 0, max_value = f32(100)}
mie_karman_altitude: SliderData = {value = 5, min_value = 0, max_value = 200}
mie_density_sliderdata: SliderData = {value = 0.1, min_value = 0, max_value = 0.2}
view_ray_stepcount_sliderdata: SliderData = {value = 64, min_value = 5, max_value = 512*2*2}
light_ray_stepcount_sliderdata: SliderData = {value = 10, min_value = 2, max_value = 512*2}

n_theta_sliderdata: SliderData = {value = 32, min_value = 1, max_value = 256}
n_phi_sliderdata: SliderData = {value = 32, min_value = 1, max_value = 256}
mu_s_min_sliderdata: SliderData = {value = f32(-0.5), min_value = -1, max_value = 1}
atmosphere_earth_radius_ratio_sliderdata: SliderData = {value = f32(55.0/1000.0), min_value = 0, max_value = 0.8}

light_densityr_sliderdata: SliderData = {value = 0.005802, min_value = 0, max_value = 0.04}
light_densityg_sliderdata: SliderData = {value = 0.013558, min_value = 0, max_value = 0.04}
light_densityb_sliderdata: SliderData = {value = 0.0331, min_value = 0, max_value = 0.04}

//vec3(0.005802, 0.013558, 0.0331)

inscatter_shader: rl.Shader
transmittance_shader: rl.Shader
irradiance_shader: rl.Shader

export_finish_time: time.Time
INSCATTER_EXPORT_PATH :: "./inscatter.bin"
TRANSMITTANCE_EXPORT_PATH :: "./transmittance.bin"
IRRADIANCE_EXPORT_PATH :: "./irradiance.bin"


RENDER_TILES_X :: 8
RENDER_TILES_Y :: 8

bake_lut_display_dropdown: DropdownData = {selected_index = int(BakeLutDisplayIndex.Irradiance)}

BakeLutDisplayIndex :: enum u8 {
  Inscatter,
  Transmittance,
  Irradiance
}

launch_bake := true

gl_set_proc_address :: proc(p: rawptr, name: cstring) {
    (^rawptr)(p)^ = rlgl.GetProcAddress(name)
}

bruneton_init :: proc() {
  gl.load_up_to(3, 3, gl_set_proc_address)

  for i in 0..<table_z_res {
    fmt.printfln("Creating %dx%d slice(%d) inscattering lut", table_x_res, table_y_res, i)
    append(&fbuff_slices, LoadRenderTextureF16(table_x_res, table_y_res))
  }
  transmittance_lut_fb = LoadRenderTextureF16(bake_params.trans_view_zenith_cos, bake_params.trans_altitude)
  irradiance_lut_fb = LoadRenderTextureF16(bake_params.irrad_sun_zenith_cos, bake_params.irrad_altitude)

  inscatter_shader = rl.LoadShaderFromMemory(
    #load("./shaders/vert.glsl"),
    #load("./shaders/inscatter_precompute.glsl")
  )
  transmittance_shader = rl.LoadShaderFromMemory(
    #load("./shaders/vert.glsl"),
    #load("./shaders/transmittance_precompute.glsl")
  )
  irradiance_shader = rl.LoadShaderFromMemory(
    #load("./shaders/vert.glsl"),
    #load("./shaders/irradiance_precompute.glsl")
  )
  assert(rl.IsShaderValid(inscatter_shader), "Inscatter shader is not valid")
  assert(rl.IsShaderValid(transmittance_shader), "Transmittance shader is not valid")
  assert(rl.IsShaderValid(irradiance_shader), "Irradiance shader is not valid")

  fmt.printfln("TABLE %d %d %d", table_x_res, table_y_res, table_z_res)

  rlgl.SetBlendFactorsSeparate(0x0001, 0x0000, 0x0001, 0x0000, 0x8006, 0x8006)
}

bruneton_clean :: proc() {
  for slice in fbuff_slices {
    rl.UnloadRenderTexture(slice)
  }
  delete(fbuff_slices)
  rl.UnloadRenderTexture(transmittance_lut_fb)
  rl.UnloadShader(inscatter_shader)
  rl.UnloadShader(transmittance_shader)
}

bruneton :: proc() {
  window_size := Vec2{f32(rl.GetRenderWidth()), f32(rl.GetRenderHeight())}
  is_debug := rl.IsKeyDown(.D)


  smallest_dim := min(rt_width, rt_height)
  smallest_dim_window := min(f32(rl.GetRenderHeight()), f32(rl.GetRenderWidth()))
  rt_pos := rl.Rectangle{
    f32(rl.GetRenderWidth())*0.5-smallest_dim_window*0.5,
    0,
    smallest_dim_window,// * (rt_height/rt_width),
   -smallest_dim_window
  }

  // if is_debug {
  //   fmt.printfln("TABLE %d %d %d", table_x_res, table_y_res, table_z_res)
  // }
  if button({window_size.x - 200, window_size.y - 100, 180, 40}, "Bake", 15) || launch_bake || rl.IsKeyDown(.B) {
    launch_bake = false
    lut_res := Vec3{f32(table_x_res), f32(table_y_res), f32(table_z_res)}
    trans_lut_res := Vec2{f32(bake_params.trans_view_zenith_cos), f32(bake_params.trans_altitude)}
    debug_int := i32(rl.IsKeyDown(.SPACE))
    view_stepcount := i32(view_ray_stepcount_sliderdata.value)
    light_stepcount := i32(light_ray_stepcount_sliderdata.value)
    light_density_vec := Vec3{
      light_densityr_sliderdata.value,
      light_densityg_sliderdata.value,
      light_densityb_sliderdata.value
    }

    // Transmittance
    rl.SetShaderValue(transmittance_shader, rl.GetShaderLocation(transmittance_shader, "view_ray_samples"), &view_stepcount, .INT)
    rl.SetShaderValue(transmittance_shader, rl.GetShaderLocation(transmittance_shader, "light_ray_samples"), &light_stepcount, .INT)
    rl.SetShaderValue(transmittance_shader, rl.GetShaderLocation(transmittance_shader, "lut_resolution"), &trans_lut_res, .VEC2)
    rl.SetShaderValue(transmittance_shader, rl.GetShaderLocation(transmittance_shader, "mie_density"), &mie_density_sliderdata.value, .FLOAT)
    rl.SetShaderValue(transmittance_shader, rl.GetShaderLocation(transmittance_shader, "mie_karman_altitude"), &mie_karman_altitude.value, .FLOAT)
    rl.SetShaderValue(transmittance_shader, rl.GetShaderLocation(transmittance_shader, "atmosphere_earth_radius_ratio"), &atmosphere_earth_radius_ratio_sliderdata.value, .FLOAT)
    rl.SetShaderValue(transmittance_shader, rl.GetShaderLocation(transmittance_shader, "light_absorbance"), &light_density_vec, .VEC3)

    rl.BeginTextureMode(transmittance_lut_fb)
    rl.BeginShaderMode(transmittance_shader)
    rl.ClearBackground(rl.BLANK)
    rl.BeginBlendMode(.ADD_COLORS)
    // rl.DrawRectangle(0, 0, transmittance_lut_fb.texture.width, transmittance_lut_fb.texture.height, rl.WHITE)
    // rlgl.DrawRenderBatchActive()
    {
      fbo_width, fbo_height := transmittance_lut_fb.texture.width, transmittance_lut_fb.texture.height
      for i in 0..<RENDER_TILES_X {
        for j in 0..<RENDER_TILES_Y {
          w, h := fbo_width/RENDER_TILES_X, fbo_height/RENDER_TILES_Y
          rl.DrawRectangle(i32(i)*w, i32(j)*h, w, h, rl.WHITE)
          rlgl.DrawRenderBatchActive()
          fmt.printfln("[Transmittance] Tile %dx%d completed (%0.2f%%)", i+1, j+1, 100*f32((i)*RENDER_TILES_X + (j))/(RENDER_TILES_X*RENDER_TILES_Y))
        }
      }
    }
    rl.EndBlendMode()
    rl.EndShaderMode()
    rl.EndTextureMode()

    // Inscatter
    rl.SetShaderValue(inscatter_shader, rl.GetShaderLocation(inscatter_shader, "view_sun_cos_res"), &bake_params.view_sun_cos, .INT)
    rl.SetShaderValue(inscatter_shader, rl.GetShaderLocation(inscatter_shader, "sun_zenith_cos_res"), &bake_params.sun_zenith_cos, .INT)
    rl.SetShaderValue(inscatter_shader, rl.GetShaderLocation(inscatter_shader, "lut_resolution"), &lut_res, .VEC3)
    rl.SetShaderValue(inscatter_shader, rl.GetShaderLocation(inscatter_shader, "is_debug"), &debug_int, .INT)
    rl.SetShaderValue(inscatter_shader, rl.GetShaderLocation(inscatter_shader, "debug_exposure"), &debug_exposure_sliderdata.value, .FLOAT)

    rl.SetShaderValue(inscatter_shader, rl.GetShaderLocation(inscatter_shader, "mie_density"), &mie_density_sliderdata.value, .FLOAT)
    rl.SetShaderValue(inscatter_shader, rl.GetShaderLocation(inscatter_shader, "mie_karman_altitude"), &mie_karman_altitude.value, .FLOAT)

    rl.SetShaderValue(inscatter_shader, rl.GetShaderLocation(inscatter_shader, "atmosphere_earth_radius_ratio"), &atmosphere_earth_radius_ratio_sliderdata.value, .FLOAT)

    rl.SetShaderValue(inscatter_shader, rl.GetShaderLocation(inscatter_shader, "view_ray_samples"), &view_stepcount, .INT)
    rl.SetShaderValue(inscatter_shader, rl.GetShaderLocation(inscatter_shader, "light_ray_samples"), &light_stepcount, .INT)

    rl.SetShaderValue(inscatter_shader, rl.GetShaderLocation(inscatter_shader, "mu_s_min"), &mu_s_min_sliderdata.value, .FLOAT)

    rl.SetShaderValue(inscatter_shader, rl.GetShaderLocation(inscatter_shader, "light_absorbance"), &light_density_vec, .VEC3)

    z_loc := rl.GetShaderLocation(inscatter_shader, "z")
    for fbo, i in fbuff_slices {
      index := i
      rl.BeginTextureMode(fbo)
      rl.ClearBackground(rl.BLANK)
      rl.BeginShaderMode(inscatter_shader)
      rl.SetShaderValue(inscatter_shader, z_loc, &index, .INT)
      rl.BeginBlendMode(.ADD_COLORS)
      {
        fbo_width, fbo_height := fbo.texture.width, fbo.texture.height
        for i in 0..<RENDER_TILES_X {
          for j in 0..<RENDER_TILES_Y {
            w, h := fbo_width/RENDER_TILES_X, fbo_height/RENDER_TILES_Y
            rl.DrawRectangle(i32(i)*w, i32(j)*h, w, h, rl.WHITE)
            rlgl.DrawRenderBatchActive()
            fmt.printfln("[Scatter] Tile %dx%d layer %d completed (%0.2f%%)", i+1, j+1, index+1, 100*f32((index)*RENDER_TILES_X*RENDER_TILES_Y+(i)*RENDER_TILES_X+(j))/f32(RENDER_TILES_X*RENDER_TILES_Y*len(fbuff_slices)))
          }
        }
      }
      rl.EndBlendMode()
      rl.EndShaderMode()
      rl.EndTextureMode()
    }

    // Fetch the inscatter lut from the gpu to cpu just to instantly reupload ts back to the gpu
    channels := i32(4)
    cpu_inscatter_buf := make([]f16, table_x_res*table_y_res*table_z_res*channels)
    for i in 0..<table_z_res {
      fmt.printfln("Retrieving slice(%d) of LUT(%dx%dx%dx%d -> %dx%dx%d)", i,
        bake_params.view_sun_cos, bake_params.sun_zenith_cos, bake_params.view_zenith_cos, bake_params.altitude,
        table_x_res, table_y_res, table_z_res)
      img_data := rl.LoadImageFromTexture(fbuff_slices[i].texture)
      defer rl.UnloadImage(img_data)
      assert(img_data.format == .UNCOMPRESSED_R16G16B16A16)
      assert(img_data.width == table_x_res, "FBO width is not what it should be")
      assert(img_data.height == table_y_res, "FBO height is not what it should be")
      l := int(img_data.width*img_data.height*channels*size_of(f16))
      intrinsics.mem_copy(&cpu_inscatter_buf[i*table_x_res*table_y_res*channels], img_data.data, l)
    }

    inscatter_tex: u32
    gl.GenTextures(1, &inscatter_tex)
    gl.BindTexture(gl.TEXTURE_3D, inscatter_tex)
    gl.TexImage3D(gl.TEXTURE_3D, 0, gl.RGBA16F, table_x_res, table_y_res, table_z_res, 0, gl.RGBA, gl.HALF_FLOAT, &cpu_inscatter_buf[0])

    gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_MIN_FILTER, gl.LINEAR)
    gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_MAG_FILTER, gl.LINEAR)


    gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
    gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)
    gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_WRAP_R, gl.CLAMP_TO_EDGE)
    
    // rl.SetShaderValueTexture(irradiance_shader, rl.GetShaderLocation(irradiance_shader, "inscatter_lut"), inscatter_texture)
    rlgl.DrawRenderBatchActive()
    tex_unit := i32(8)
    irr_res := Vec2{f32(bake_params.irrad_sun_zenith_cos), f32(bake_params.irrad_altitude)}
    rl.SetShaderValue(irradiance_shader, rl.GetShaderLocation(irradiance_shader, "debug_exposure"), &debug_exposure_sliderdata.value, .FLOAT)
    rl.SetShaderValue(irradiance_shader, rl.GetShaderLocation(irradiance_shader, "is_debug"), &debug_int, .INT)
    rl.SetShaderValue(irradiance_shader, rl.GetShaderLocation(irradiance_shader, "lut_resolution"), &irr_res, .VEC2)
    rl.SetShaderValue(irradiance_shader, rl.GetShaderLocation(irradiance_shader, "mu_s_min"), &mu_s_min_sliderdata.value, .FLOAT)
    rl.SetShaderValue(irradiance_shader, rl.GetShaderLocation(irradiance_shader, "atmosphere_earth_radius_ratio"), &atmosphere_earth_radius_ratio_sliderdata.value, .FLOAT)
    rl.SetShaderValue(irradiance_shader, rl.GetShaderLocation(irradiance_shader, "light_absorbance"), &light_density_vec, .VEC3)
    rl.SetShaderValue(irradiance_shader, rl.GetShaderLocation(irradiance_shader, "mie_density"), &mie_density_sliderdata.value, .FLOAT)

    rl.SetShaderValue(irradiance_shader, rl.GetShaderLocation(irradiance_shader, "view_sun_cos_res"), &bake_params.view_sun_cos, .INT)
    rl.SetShaderValue(irradiance_shader, rl.GetShaderLocation(irradiance_shader, "sun_zenith_cos_res"), &bake_params.sun_zenith_cos, .INT)

    ntheta := i32(n_theta_sliderdata.value)
    nphi := i32(n_phi_sliderdata.value)
    rl.SetShaderValue(irradiance_shader, rl.GetShaderLocation(irradiance_shader, "n_theta"), &ntheta, .INT)
    rl.SetShaderValue(irradiance_shader, rl.GetShaderLocation(irradiance_shader, "n_phi"), &nphi, .INT)
    loc := rl.GetShaderLocation(irradiance_shader, "inscatter_lut")
    fmt.printfln("LOCATION %d", loc)
    rl.SetShaderValue(irradiance_shader, loc, &tex_unit, .INT)
    rl.BeginTextureMode(irradiance_lut_fb)
    rl.BeginShaderMode(irradiance_shader)
    rl.ClearBackground(rl.BLANK)
    rl.BeginBlendMode(.ADD_COLORS)
    {
      fbo_width, fbo_height := irradiance_lut_fb.texture.width, irradiance_lut_fb.texture.height
      for i in 0..<RENDER_TILES_X {
        for j in 0..<RENDER_TILES_Y {
          w, h := fbo_width/RENDER_TILES_X, fbo_height/RENDER_TILES_Y
          gl.ActiveTexture(gl.TEXTURE0 + u32(tex_unit))
          gl.BindTexture(gl.TEXTURE_3D, inscatter_tex)
          gl.ActiveTexture(gl.TEXTURE0)
          rl.DrawRectangle(i32(i)*w, i32(j)*h, w, h, rl.WHITE)
          rlgl.DrawRenderBatchActive()
          fmt.printfln("[Irradiance] Tile %dx%d completed (%0.2f%%)", i+1, j+1, 100*f32((i)*RENDER_TILES_X + (j))/(RENDER_TILES_X*RENDER_TILES_Y))
        }
      }
    }
    rl.EndBlendMode()
    rl.EndShaderMode()
    rl.EndTextureMode()
    gl.DeleteTextures(1, &inscatter_tex)
}

  if button({window_size.x-200, 20, 180, 70}, "Export", 20) {
    {
      fmt.printfln("Exporting inscatter 3D LUT to " + INSCATTER_EXPORT_PATH)

      if os.exists(INSCATTER_EXPORT_PATH) do os.remove(INSCATTER_EXPORT_PATH)

        fd, err := os.open(INSCATTER_EXPORT_PATH, {.Read, .Write, .Create, .Trunc})
        file_stat, stat_err := os.stat(INSCATTER_EXPORT_PATH, context.temp_allocator)
        defer os.close(fd)
        assert(stat_err == nil, "Failed to stat inscatter output file")
        if err != nil {
          fmt.eprintfln("Failed to open %s to export", INSCATTER_EXPORT_PATH)
        }



        channels := i32(4)
        curr_time := time.now()._nsec
        os.write_ptr(fd, &file_stat.modification_time._nsec, 8)
        os.write_ptr(fd, &table_x_res, 4)
        os.write_ptr(fd, &table_y_res, 4)
        os.write_ptr(fd, &table_z_res, 4)
        os.write_ptr(fd, &channels, 4)
        for i in 0..<table_z_res {
          fmt.printfln("Exporting slice(%d) of LUT(%dx%dx%dx%d -> %dx%dx%d)", i,
            bake_params.view_sun_cos, bake_params.sun_zenith_cos, bake_params.view_zenith_cos, bake_params.altitude,
            table_x_res, table_y_res, table_z_res)
          img_data := rl.LoadImageFromTexture(fbuff_slices[i].texture)
          defer rl.UnloadImage(img_data)
          assert(img_data.width == table_x_res, "FBO width is not what it should be")
          assert(img_data.height == table_y_res, "FBO height is not what it should be")
          os.write_ptr(fd, img_data.data, int(img_data.width*img_data.height*channels*size_of(f16)))
        }
    }
    // scrap: [16]byte
    // mie_dens_str := strconv.write_float(scrap[:], f64(mie_density_sliderdata.value), 'f', 2, 64)
    werr := os.write_entire_file_from_string(
            "bruneton_variables.txt",
            fmt.tprintf(
              "mie_density\\%0.10f\n" +
              "mu_s_min\\%0.10f\n" + 
              "atmo_earthr_ratio\\%0.10f\n" + 
              "light_densities\\vec3(%0.10f, %0.10f, %0.10f)\n" +
              "inscatter_nu_res\\%d\n" +
              "inscatter_mu_s_res\\%d\n" +
              "inscatter_mu_res\\%d\n" +
              "inscatter_r_res\\%d\n", 
              mie_density_sliderdata.value,
              mu_s_min_sliderdata.value,
              atmosphere_earth_radius_ratio_sliderdata.value,
              light_densityr_sliderdata.value,
              light_densityg_sliderdata.value,
              light_densityb_sliderdata.value,
              bake_params.view_sun_cos,
              bake_params.sun_zenith_cos,
              bake_params.view_zenith_cos,
              bake_params.altitude
            )
    )
    if werr != nil do fmt.eprintfln("Warning! Unable to save mie density parameter")
    {
      fmt.printfln("Exporting transmittance 2D LUT to " + TRANSMITTANCE_EXPORT_PATH)

      if os.exists(TRANSMITTANCE_EXPORT_PATH) do os.remove(TRANSMITTANCE_EXPORT_PATH)

        fd, err := os.open(TRANSMITTANCE_EXPORT_PATH, {.Read, .Write, .Create, .Trunc})
        file_stat, stat_err := os.stat(TRANSMITTANCE_EXPORT_PATH, context.temp_allocator)
        defer os.close(fd)
        assert(stat_err == nil, "Failed to stat transmittance output file")
        if err != nil {
          fmt.eprintfln("Failed to open %s to export", TRANSMITTANCE_EXPORT_PATH)
        }

        channels := i32(4)
        os.write_ptr(fd, &file_stat.modification_time._nsec, 8)
        os.write_ptr(fd, &bake_params.trans_view_zenith_cos, 4)
        os.write_ptr(fd, &bake_params.trans_altitude, 4)
        os.write_ptr(fd, &channels, 4)

        img_data := rl.LoadImageFromTexture(transmittance_lut_fb.texture)

        assert(bake_params.trans_view_zenith_cos == i32(img_data.width), "Incorrect width of transmittance lut")
        assert(bake_params.trans_altitude == i32(img_data.height), "Incorrect height of transmittance lut")

        defer rl.UnloadImage(img_data)
        os.write_ptr(fd, img_data.data, int(img_data.width*img_data.height*channels*size_of(f16)))
    }

    {
      fmt.printfln("Exporting irradiance 2D LUT to " + IRRADIANCE_EXPORT_PATH)

      if os.exists(IRRADIANCE_EXPORT_PATH) do os.remove(IRRADIANCE_EXPORT_PATH)

        fd, err := os.open(IRRADIANCE_EXPORT_PATH, {.Read, .Write, .Create, .Trunc})
        file_stat, stat_err := os.stat(IRRADIANCE_EXPORT_PATH, context.temp_allocator)
        defer os.close(fd)
        assert(stat_err == nil, "Failed to stat irradiance output file")
        if err != nil {
          fmt.eprintfln("Failed to open %s to export", IRRADIANCE_EXPORT_PATH)
        }

        channels := i32(4)
        os.write_ptr(fd, &file_stat.modification_time._nsec, 8)
        os.write_ptr(fd, &bake_params.irrad_sun_zenith_cos, 4)
        os.write_ptr(fd, &bake_params.irrad_altitude, 4)
        os.write_ptr(fd, &channels, 4)

        img_data := rl.LoadImageFromTexture(irradiance_lut_fb.texture)

        assert(bake_params.irrad_sun_zenith_cos == i32(img_data.width), "Incorrect width of irradiance lut")
        assert(bake_params.irrad_altitude == i32(img_data.height), "Incorrect height of irradiance lut")

        defer rl.UnloadImage(img_data)
        os.write_ptr(fd, img_data.data, int(img_data.width*img_data.height*channels*size_of(f16)))
    }

    export_finish_time = time.now()
  }


  rl.BeginBlendMode((is_debug) ? rl.BlendMode.CUSTOM_SEPARATE : rl.BlendMode.ALPHA)
  rt := &fbuff_slices[clamp(i32(display_slice_sliderdata.value), 0, i32(len(fbuff_slices)-1))]
  if BakeLutDisplayIndex(bake_lut_display_dropdown.selected_index) == BakeLutDisplayIndex.Transmittance {
    rt = &transmittance_lut_fb
  }
  if BakeLutDisplayIndex(bake_lut_display_dropdown.selected_index) == BakeLutDisplayIndex.Irradiance {
    rt = &irradiance_lut_fb
  }
  rl.DrawTexturePro(rt.texture, {0, 0, f32(rt.texture.width), f32(rt.texture.height)},
    rt_pos, {0,0}, 0, rl.WHITE)
  rl.EndBlendMode()

  if time.now()._nsec - export_finish_time._nsec < i64(time.Second * 1) {
    popup_s := Vec2{800, 300}
    rl.DrawRectangleV({
      window_size.x/2 - popup_s.x/2,
      window_size.y/2 - popup_s.y/2
    }, {popup_s.x, popup_s.y}, pal.window_background)
    {
    text := cstring("Export finished (" + INSCATTER_EXPORT_PATH + ")")
    textw := rl.MeasureText(text, 40)
    rl.DrawText(text,
      i32(window_size.x/2 - f32(textw)/2), i32(window_size.y/2) - 30, 40, rl.WHITE)
    }
    {
    text := cstring("Export finished (" + TRANSMITTANCE_EXPORT_PATH + ")")
    textw := rl.MeasureText(text, 40)
    rl.DrawText(text,
      i32(window_size.x/2 - f32(textw)/2), i32(window_size.y/2) + 10, 40, rl.WHITE)
    }
    {
    text := cstring("Export finished (" + IRRADIANCE_EXPORT_PATH + ")")
    textw := rl.MeasureText(text, 40)
    rl.DrawText(text,
      i32(window_size.x/2 - f32(textw)/2), i32(window_size.y/2) + 40, 40, rl.WHITE)
    }
  }

  base_bottom_off := window_size.y - 40
  text_slider_off := f32(-20)
  slider_y_stride := f32(-70)

  rl.DrawText(rl.TextFormat("Slice %d", i32(display_slice_sliderdata.value)),
    20, i32(base_bottom_off + text_slider_off), 12, rl.BLACK)
  slider({20, base_bottom_off, 100, 10}, &display_slice_sliderdata)

  i := f32(1)
  rl.DrawText(rl.TextFormat("Exposure %d", i32(debug_exposure_sliderdata.value)),
    20, i32(base_bottom_off + slider_y_stride*i + text_slider_off), 12, rl.BLACK)
  slider({20, base_bottom_off + slider_y_stride*i, 200, 10}, &debug_exposure_sliderdata)
  
  i += 1
  rl.DrawText(rl.TextFormat("Mie karman altitude %0.3f", f32(mie_karman_altitude.value) ),
    20, i32(base_bottom_off + slider_y_stride*i + text_slider_off), 12, rl.BLACK)
  slider({20, base_bottom_off + slider_y_stride*i, 330, 10}, &mie_karman_altitude)

  i += 1
  rl.DrawText(rl.TextFormat("Mie density %0.3f", f32(mie_density_sliderdata.value)),
    20, i32(base_bottom_off + slider_y_stride*i + text_slider_off), 12, rl.BLACK)
  slider({20, base_bottom_off + slider_y_stride*i, 330, 10}, &mie_density_sliderdata)

  i += 1
  rl.DrawText(rl.TextFormat("View ray step-count %d", i32(view_ray_stepcount_sliderdata.value) ),
    20, i32(base_bottom_off + slider_y_stride*i + text_slider_off), 12, rl.BLACK)
  slider({20, base_bottom_off + slider_y_stride*i, 230, 10}, &view_ray_stepcount_sliderdata)

  i += 1
  rl.DrawText(rl.TextFormat("Light ray step-count %d", i32(light_ray_stepcount_sliderdata.value)),
    20, i32(base_bottom_off + slider_y_stride*i + text_slider_off), 12, rl.BLACK)
  slider({20, base_bottom_off + slider_y_stride*i, 230, 10}, &light_ray_stepcount_sliderdata)


  i = f32(1.5)
  rl.DrawText(rl.TextFormat("Irradiance n-theta %d", i32(n_theta_sliderdata.value)),
    i32(window_size.x - 400), i32(base_bottom_off + slider_y_stride*i + text_slider_off), 12, rl.BLACK)
  slider({window_size.x - 400, base_bottom_off + slider_y_stride*i, 350, 10}, &n_theta_sliderdata)

  i += 1
  rl.DrawText(rl.TextFormat("Irradiance n-phi %d", i32(n_phi_sliderdata.value)),
    i32(window_size.x - 400), i32(base_bottom_off + slider_y_stride*i + text_slider_off), 12, rl.BLACK)
  slider({window_size.x - 400, base_bottom_off + slider_y_stride*i, 350, 10}, &n_phi_sliderdata)

  i += 1
  rl.DrawText(rl.TextFormat("Mu_s min (lower bound for sun parameterisation) %0.2f", (mu_s_min_sliderdata.value)),
    i32(window_size.x - 400), i32(base_bottom_off + slider_y_stride*i + text_slider_off), 12, rl.BLACK)
  slider({window_size.x - 400, base_bottom_off + slider_y_stride*i, 350, 10}, &mu_s_min_sliderdata)

  i += 1
  rl.DrawText(rl.TextFormat("Atmosphere/earth radius ratio %0.3f", (atmosphere_earth_radius_ratio_sliderdata.value)),
    i32(window_size.x - 400), i32(base_bottom_off + slider_y_stride*i + text_slider_off), 12, rl.BLACK)
  slider({window_size.x - 400, base_bottom_off + slider_y_stride*i, 350, 10}, &atmosphere_earth_radius_ratio_sliderdata)


  i += 1
  rl.DrawText(rl.TextFormat("Light blue absorbance %0.6f", (light_densityb_sliderdata.value)),
    i32(window_size.x - 400), i32(base_bottom_off + slider_y_stride*i + text_slider_off), 12, rl.BLACK)
  slider({window_size.x - 400, base_bottom_off + slider_y_stride*i, 350, 10}, &light_densityb_sliderdata)

  i += 1
  rl.DrawText(rl.TextFormat("Light green absorbance %0.6f", (light_densityg_sliderdata.value)),
    i32(window_size.x - 400), i32(base_bottom_off + slider_y_stride*i + text_slider_off), 12, rl.BLACK)
  slider({window_size.x - 400, base_bottom_off + slider_y_stride*i, 350, 10}, &light_densityg_sliderdata)

  i += 1
  rl.DrawText(rl.TextFormat("Light red absorbance %0.6f", (light_densityr_sliderdata.value)),
    i32(window_size.x - 400), i32(base_bottom_off + slider_y_stride*i + text_slider_off), 12, rl.BLACK)
  slider({window_size.x - 400, base_bottom_off + slider_y_stride*i, 350, 10}, &light_densityr_sliderdata)

  dropdown({30, 160, 100, 30}, {{text="Inscatter"}, {text="Transmittance"}, {"Irradiance"}}, &bake_lut_display_dropdown)

  rl.DrawRectanglePro({250, 50, 20, 5}, {10, 2.5}, f32(rl.GetTime()*1000), rl.ORANGE)
}
