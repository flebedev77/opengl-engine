package atmo_bake
import "core:fmt"
import "core:os"
import "core:time"
import "core:strconv"
import "core:strings"
import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"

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
  trans_altitude: i32
} = {8, 32, 128, 32, // Inscatter
     128, 64} // Transmittance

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

display_slice_sliderdata: SliderData = {value = 0, min_value = 0, max_value = f32(table_z_res-1)}
debug_exposure_sliderdata: SliderData = {value = 1, min_value = 0, max_value = f32(10)}
mie_karman_altitude: SliderData = {value = 5, min_value = 0, max_value = 200}
mie_density_sliderdata: SliderData = {value = 0.1, min_value = 0, max_value = 1}
view_ray_stepcount_sliderdata: SliderData = {value = 64, min_value = 5, max_value = 512*2*2}
light_ray_stepcount_sliderdata: SliderData = {value = 10, min_value = 2, max_value = 512*2}

inscatter_shader: rl.Shader
transmittance_shader: rl.Shader

export_finish_time: time.Time
INSCATTER_EXPORT_PATH :: "./inscatter.bin"
TRANSMITTANCE_EXPORT_PATH :: "./transmittance.bin"


RENDER_TILES_X :: 8
RENDER_TILES_Y :: 8

bake_lut_display_dropdown: DropdownData = {selected_index = int(BakeLutDisplayIndex.Inscatter)}

BakeLutDisplayIndex :: enum u8 {
  Inscatter,
  Transmittance
}

bruneton_init :: proc() {
  for i in 0..<table_z_res {
    fmt.printfln("Creating %dx%d slice(%d) inscattering lut", table_x_res, table_y_res, i)
    append(&fbuff_slices, LoadRenderTextureF16(table_x_res, table_y_res))
  }
  transmittance_lut_fb = LoadRenderTextureF16(bake_params.trans_view_zenith_cos, bake_params.trans_altitude)

  inscatter_shader = rl.LoadShaderFromMemory(
    #load("./vert.glsl"),
    #load("./inscatter_precompute.glsl")
  )
  transmittance_shader = rl.LoadShaderFromMemory(
    #load("./vert.glsl"),
    #load("./transmittance_precompute.glsl")
  )
  assert(rl.IsShaderValid(inscatter_shader), "Inscatter shader is not valid")
  assert(rl.IsShaderValid(transmittance_shader), "Transmittance shader is not valid")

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
  if button({window_size.x - 200, window_size.y - 100, 180, 40}, "Bake", 15) {
    lut_res := Vec3{f32(table_x_res), f32(table_y_res), f32(table_z_res)}
    trans_lut_res := Vec2{f32(bake_params.trans_view_zenith_cos), f32(bake_params.trans_altitude)}
    debug_int := i32(rl.IsKeyDown(.SPACE))
    view_stepcount := i32(view_ray_stepcount_sliderdata.value)
    light_stepcount := i32(light_ray_stepcount_sliderdata.value)

    // Transmittance
    rl.SetShaderValue(transmittance_shader, rl.GetShaderLocation(transmittance_shader, "view_ray_samples"), &view_stepcount, .INT)
    rl.SetShaderValue(transmittance_shader, rl.GetShaderLocation(transmittance_shader, "light_ray_samples"), &light_stepcount, .INT)
    rl.SetShaderValue(transmittance_shader, rl.GetShaderLocation(transmittance_shader, "lut_resolution"), &trans_lut_res, .VEC2)
    rl.SetShaderValue(transmittance_shader, rl.GetShaderLocation(transmittance_shader, "mie_density"), &mie_density_sliderdata.value, .FLOAT)
    rl.SetShaderValue(transmittance_shader, rl.GetShaderLocation(transmittance_shader, "mie_karman_altitude"), &mie_karman_altitude.value, .FLOAT)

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
    // rl.SetShaderValue(inscatter_shader, rl.GetShaderLocation(inscatter_shader, "view_step_size"), &view_ray_stepsize_sliderdata.value, .FLOAT)
    // rl.SetShaderValue(inscatter_shader, rl.GetShaderLocation(inscatter_shader, "light_step_size"), &light_ray_stepsize_sliderdata.value, .FLOAT)

    rl.SetShaderValue(inscatter_shader, rl.GetShaderLocation(inscatter_shader, "view_ray_samples"), &view_stepcount, .INT)
    rl.SetShaderValue(inscatter_shader, rl.GetShaderLocation(inscatter_shader, "light_ray_samples"), &light_stepcount, .INT)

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
    werr := os.write_entire_file_from_string("exported_mie_density.txt", fmt.tprintf("%f", mie_density_sliderdata.value))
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

    export_finish_time = time.now()
  }


  rl.BeginBlendMode((is_debug) ? rl.BlendMode.CUSTOM_SEPARATE : rl.BlendMode.ALPHA)
  rt := &fbuff_slices[clamp(i32(display_slice_sliderdata.value), 0, i32(len(fbuff_slices)-1))]
  if BakeLutDisplayIndex(bake_lut_display_dropdown.selected_index) == BakeLutDisplayIndex.Transmittance {
    rt = &transmittance_lut_fb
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
      i32(window_size.x/2 - f32(textw)/2), i32(window_size.y/2) - 20, 40, rl.WHITE)
    }
    {
    text := cstring("Export finished (" + TRANSMITTANCE_EXPORT_PATH + ")")
    textw := rl.MeasureText(text, 40)
    rl.DrawText(text,
      i32(window_size.x/2 - f32(textw)/2), i32(window_size.y/2) + 20, 40, rl.WHITE)
    }
  }

  rl.DrawText(rl.TextFormat("Slice %d", i32(display_slice_sliderdata.value)),
    20, i32(window_size.y - 130), 12, rl.BLACK)
  slider({20, window_size.y - 100, 100, 10}, &display_slice_sliderdata)

  rl.DrawText(rl.TextFormat("Exposure %d", i32(debug_exposure_sliderdata.value)),
    20, i32(window_size.y - 280), 12, rl.BLACK)
  slider({20, window_size.y - 250, 200, 10}, &debug_exposure_sliderdata)
  
  rl.DrawText(rl.TextFormat("Mie karman altitude %0.3f", f32(mie_karman_altitude.value) ),
    20, i32(window_size.y - 380), 12, rl.BLACK)
  slider({20, window_size.y - 350, 330, 10}, &mie_karman_altitude)

  rl.DrawText(rl.TextFormat("Mie density %0.3f", f32(mie_density_sliderdata.value)),
    20, i32(window_size.y - 480), 12, rl.BLACK)
  slider({20, window_size.y - 450, 330, 10}, &mie_density_sliderdata)

  rl.DrawText(rl.TextFormat("View ray step-count %d", i32(view_ray_stepcount_sliderdata.value) ),
    20, i32(window_size.y - 580), 12, rl.BLACK)
  slider({20, window_size.y - 550, 230, 10}, &view_ray_stepcount_sliderdata)

  rl.DrawText(rl.TextFormat("Light ray step-count %d", i32(light_ray_stepcount_sliderdata.value)),
    20, i32(window_size.y - 680), 12, rl.BLACK)
  slider({20, window_size.y - 650, 230, 10}, &light_ray_stepcount_sliderdata)

  dropdown({30, 160, 100, 30}, {{text="Inscatter"}, {text="Transmittance"}}, &bake_lut_display_dropdown)
}
