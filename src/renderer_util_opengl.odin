package main
import "core:fmt"
import "core:os"
import "core:mem"
import "core:math"
import gl "vendor:OpenGL"
import stbi "vendor:stb/image"

CloudNoise :: struct {
  base_shape:    GpuID,
  detail_worley: GpuID,
  detail_perlin: GpuID
}

Vec3i :: struct { x, y, z: i32 }

SdfCell :: struct {
  density:         f32,
  closest_surface: Vec3i,
  distance_sq:     f32,
}

COVERAGE_FILE_PATH :: "assets/textures/cloud_coveragemapgray.png"
// COVERAGE_FILE_PATH :: "assets/textures/KerbinLowAltCoverageGray.png"

bake_cloud_noise :: proc() -> CloudNoise {
  fmt.printf("Allocating 3d noise ")
  profile_begin()
  cloud_noise := CloudNoise{}
  base_shape_w, base_shape_h, base_shape_d := i32(128)*6, i32(3), i32(128)*6
  // base_shape_w, base_shape_h, base_shape_d := i32(8192), i32(1), i32(4096)
  // base_shape_w, base_shape_h, base_shape_d := i32(128)*24, i32(4), i32(128)*24
  // base_shape_w, base_shape_h, base_shape_d := i32(4096), i32(2), i32(4096)
  // base_shape_w, base_shape_h, base_shape_d := i32(64), i32(64), i32(64)
  // base_shape_h = 64/4

  base_loaded := false
  base_noise: []f32

  when #exists("../cloud_noise") {
    base_loaded = true
    base_noise = #load("../cloud_noise")
  } else {
    base_noise = make(
      []f32,
      base_shape_w * base_shape_h * base_shape_d * 2,
      context.temp_allocator
    )
  }
  profile_end()

  coverage_bias := f32(0.2)
  perlin_weight := f32(0.3)

  if !base_loaded {
    fmt.printfln("Generating 3d noise %dx%dx%d ", base_shape_w, base_shape_h, base_shape_d)
    profile_begin()
    w, h, channels: i32
    coverage_data := stbi.load(COVERAGE_FILE_PATH, &w, &h, &channels, 1)
    defer stbi.image_free(coverage_data)

    assert(channels == 1, "Coverage map has to be grayscale")
    // assert(w == base_shape_w && h == base_shape_d, fmt.tprintf("Coverage map has to be %dx%d", base_shape_w, base_shape_d))
    if coverage_data == nil {
      fmt.eprintfln("Could not load %s", COVERAGE_FILE_PATH)
    }

    fmt.printfln("Loaded coverage map assets/textures/%s %dx%d %d", COVERAGE_FILE_PATH, w, h, channels)
    for z : i32 = 0; z < base_shape_d; z += 1 {
      for y : i32 = 0; y < base_shape_h; y += 1 {
        for x : i32 = 0; x < base_shape_w; x += 1 {
          index := z * (base_shape_w * base_shape_h) + y * base_shape_w + x
          fmt.printf("%0.2f%%           \r", (f32(index)/f32(base_shape_w * base_shape_h * base_shape_d)) * 100)
          index *= 2 // leave space for green channel

          p := Vec3{f32(x), f32(y), f32(z)} * 0.04
          percentage_to_apex := f32(y) / f32(base_shape_h)

          height_feather := clamp(1.0 - percentage_to_apex, 0, 1)
          coverage_v := f32(coverage_data[x+z*w])/255
          // worley : f32 = (height_feather > 0) ? (1 - cpu_voronoi3d(p * 1.5).r) * height_feather * coverage_v : 0

          // perlin := (height_feather > 0) ? cpu_snoise(p) * height_feather : 0
          // worley : f32 = (height_feather > 0) ? (1 - cpu_voronoi3d(p * 1.5).r) * height_feather : 0
          // worley_perlin_weight : f32 = clamp(1 - worley + perlin_weight, 0, 1)
          // perlin_worley := worley_perlin_weight * perlin + (1 - worley_perlin_weight) * worley
          //
          // high_freq_worley := 1 - cpu_voronoi3d(p * 6).r * 0.2
          // perlin_worley = remap_range_f32(perlin_worley, 1 - high_freq_worley, 1, 0, 1)
          // perlin_worley *= 2.1

          base_noise[index] = max(0,//clamp(perlin_worley - coverage_bias, 0, 1),
            coverage_v*height_feather)
        }
      }
    }
    fmt.printfln("")
    profile_end()

    fmt.printfln("Computing Signed Distance Field ")
    profile_begin()
    generate_exact_edt_sdf(base_noise, base_shape_w, base_shape_h, base_shape_d)
    profile_end()

    fmt.printf("Saving 3d noise ")
    profile_begin()
    assert(os.write_entire_file("cloud_noise", mem.slice_data_cast([]u8, base_noise)) == nil)
    profile_end()
  }

  fmt.printf("Uploading 3d noise ")
  profile_begin()
  cloud_noise.base_shape = upload_noise(
    base_shape_w,
    base_shape_h,
    base_shape_d,
    &base_noise[0],
    .SDF_DENSITY
  )
  profile_end()

  {
    fmt.printf("Allocating 3d detail worley noise ")
    profile_begin()
    detail_w, detail_h, detail_d := i32(32), i32(32), i32(32)
    detail_noise: []f32
    detail_loaded := false
    when #exists("../cloud_noise_worley_detail") {
      detail_loaded = true
      detail_noise = #load("../cloud_noise_worley_detail")
    } else {
      detail_noise = make([]f32, detail_w * detail_h * detail_d, context.temp_allocator)
    }
    // defer delete(detail_noise)
    profile_end()


    if !detail_loaded {
      fmt.printf("Generating 3d detail worley noise ")
      profile_begin()
      for z : i32 = 0; z < detail_d; z += 1 {
        for y : i32 = 0; y < detail_h; y += 1 {
          for x : i32 = 0; x < detail_w; x += 1 {
            p := Vec3{f32(x), f32(y), f32(z)} * 0.1
            worley : f32 = cpu_voronoi3d(p * 1.5).r
            detail_noise[z * (detail_h * detail_d) + y * detail_w + x] =
            clamp(worley, 0, 1)
          }
        }
      }

      profile_end()

      fmt.printf("Saving 3d detail worley noise ")
      profile_begin()
      assert(os.write_entire_file("cloud_noise_worley_detail", mem.slice_data_cast([]u8, detail_noise)) == nil)
      profile_end()
    }

    fmt.printf("Uploading 3d detail worley noise ")
    profile_begin()
    cloud_noise.detail_worley = upload_noise(detail_w,
      detail_h,
      detail_d,
      &detail_noise[0],
      .DENSITY
    )
    profile_end()
  }

  {
    fmt.printf("Allocating 3d detail perlin noise ")
    profile_begin()
    detail_w, detail_h, detail_d := i32(32), i32(32), i32(32)
    detail_noise: []f32
    detail_loaded := false
    when #exists("../cloud_noise_perlin_detail") {
      detail_loaded = true
      detail_noise = #load("../cloud_noise_perlin_detail")
    } else {
      detail_noise = make([]f32, detail_w * detail_h * detail_d, context.temp_allocator)
    }
    // defer delete(detail_noise)
    profile_end()


    if !detail_loaded {
      fmt.printf("Generating 3d detail perlin noise ")
      profile_begin()
      for z : i32 = 0; z < detail_d; z += 1 {
        for y : i32 = 0; y < detail_h; y += 1 {
          for x : i32 = 0; x < detail_w; x += 1 {
            p := Vec3{f32(x), f32(y), f32(z)} * 0.1
            perlin : f32 = cpu_snoise(p * 1.5)
            detail_noise[z * (detail_h * detail_d) + y * detail_w + x] =
            clamp(perlin * 0.5 + 0.5, 0, 1)
          }
        }
      }

      profile_end()

      fmt.printf("Saving 3d detail perlin noise ")
      profile_begin()
      assert(os.write_entire_file("cloud_noise_perlin_detail", mem.slice_data_cast([]u8, detail_noise)) == nil)
      profile_end()
    }
    fmt.printf("Uploading 3d detail perlin noise ")
    profile_begin()
    cloud_noise.detail_perlin = upload_noise(detail_w,
      detail_h,
      detail_d,
      &detail_noise[0],
      .DENSITY
    )
    profile_end()
  }



  return cloud_noise
}

NoiseType :: enum {
  SDF_DENSITY,
  DENSITY
}

upload_noise :: proc(w, h, d: i32, data: rawptr, type: NoiseType) -> GpuID {
  shape: GpuID
  gl.GenTextures(1, &shape)
  gl.BindTexture(gl.TEXTURE_3D, shape)
  if (type == .SDF_DENSITY) {
    gl.TexImage3D(gl.TEXTURE_3D, 0, gl.RG32F, w, h, d, 0, gl.RG, gl.FLOAT, data)
  } else if (type == .DENSITY) {
    gl.TexImage3D(gl.TEXTURE_3D, 0, gl.R32F, w, h, d, 0, gl.RED, gl.FLOAT, data)
  }

  gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_MIN_FILTER, gl.LINEAR)
  gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_MAG_FILTER, gl.LINEAR)

  // gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_MIN_FILTER, gl.NEAREST)
  // gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_MAG_FILTER, gl.NEAREST)

  gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_BORDER)
  gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_BORDER)
  gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_WRAP_R, gl.CLAMP_TO_BORDER)

  gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_WRAP_S, gl.REPEAT)
  gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_WRAP_R, gl.REPEAT)
  if (type == .DENSITY) {
    gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_WRAP_T, gl.REPEAT)
  }
  return shape
}

generate_exact_edt_sdf :: proc(base_noise: []f32, base_shape_w, base_shape_h, base_shape_d: i32) {
    num_texels := base_shape_w * base_shape_h * base_shape_d
    
    // Allocate intermediate 3D grids for the dimensional passes
    grid_a := make([]f32, num_texels, context.temp_allocator)
    grid_b := make([]f32, num_texels, context.temp_allocator)

    // 1. Initialization: Inside features are 0, outside is infinity (1e9)
    for i in 0..<num_texels {
        grid_a[i] = base_noise[i * 2] > 0.0 ? 0.0 : 1e9
    }

    // Allocate 1D scratchpads (X and Z require 3x space to calculate wrapping seamlessly)
    max_len := max(3 * base_shape_w, max(base_shape_h, 3 * base_shape_d))
    scratch_f := make([]f32, max_len, context.temp_allocator)
    scratch_d := make([]f32, max_len, context.temp_allocator)
    scratch_v := make([]i32, max_len, context.temp_allocator)
    scratch_z := make([]f32, max_len + 1, context.temp_allocator)

    // Core 1D Felzenszwalb-Huttenlocher Distance Transform
    edt_1d := proc(f: []f32, d: []f32, v: []i32, z: []f32) {
        n := i32(len(f))
        k := 0
        v[0] = 0
        z[0] = -1e30
        z[1] = 1e30

        for q in 1..<n {
            var_s := f32(0.0)
            for k >= 0 {
                q_f := f32(q)
                vk_f := f32(v[k])
                var_s = ((f[q] + q_f*q_f) - (f[v[k]] + vk_f*vk_f)) / (2.0 * (q_f - vk_f))
                if var_s <= z[k] {
                    k -= 1
                } else {
                    break
                }
            }
            k += 1
            v[k] = i32(q)
            z[k] = var_s
            z[k+1] = 1e30
        }

        k = 0
        for q in 0..<n {
            q_f := f32(q)
            for z[k+1] < q_f {
                k += 1
            }
            vk_f := f32(v[k])
            d[q] = (q_f - vk_f)*(q_f - vk_f) + f[v[k]]
        }
    }

    // PASS 1: X-Axis (Periodic / Wrapping)
    for z in 0..<base_shape_d {
        for y in 0..<base_shape_h {
            for x in 0..<3*base_shape_w {
                orig_x := x % base_shape_w
                idx := z * (base_shape_w * base_shape_h) + y * base_shape_w + orig_x
                scratch_f[x] = grid_a[idx]
            }
            
            edt_1d(scratch_f[:3*base_shape_w], scratch_d[:3*base_shape_w], scratch_v[:3*base_shape_w], scratch_z[:3*base_shape_w + 1])
            
            for x in 0..<base_shape_w {
                idx := z * (base_shape_w * base_shape_h) + y * base_shape_w + x
                grid_b[idx] = scratch_d[base_shape_w + x] // Extract the middle wrapped section
            }
        }
    }

    // PASS 2: Y-Axis (Non-periodic / Clamped)
    for z in 0..<base_shape_d {
        for x in 0..<base_shape_w {
            for y in 0..<base_shape_h {
                idx := z * (base_shape_w * base_shape_h) + y * base_shape_w + x
                scratch_f[y] = grid_b[idx]
            }
            
            edt_1d(scratch_f[:base_shape_h], scratch_d[:base_shape_h], scratch_v[:base_shape_h], scratch_z[:base_shape_h + 1])
            
            for y in 0..<base_shape_h {
                idx := z * (base_shape_w * base_shape_h) + y * base_shape_w + x
                grid_a[idx] = scratch_d[y]
            }
        }
    }

    // PASS 3: Z-Axis (Periodic / Wrapping)
    for y in 0..<base_shape_h {
        for x in 0..<base_shape_w {
            for z in 0..<3*base_shape_d {
                orig_z := z % base_shape_d
                idx := orig_z * (base_shape_w * base_shape_h) + y * base_shape_w + x
                scratch_f[z] = grid_a[idx]
            }
            
            edt_1d(scratch_f[:3*base_shape_d], scratch_d[:3*base_shape_d], scratch_v[:3*base_shape_d], scratch_z[:3*base_shape_d + 1])
            
            for z in 0..<base_shape_d {
                idx := z * (base_shape_w * base_shape_h) + y * base_shape_w + x
                grid_b[idx] = scratch_d[base_shape_d + z] // Extract the middle wrapped section
            }
        }
    }

    max_possible_dist := math.sqrt(f32(base_shape_w*base_shape_w + base_shape_h*base_shape_h + base_shape_d*base_shape_d))
    for i in 0..<num_texels {
        if base_noise[i * 2] <= 0.0 {
            true_dist := math.sqrt(grid_b[i]) // add padding to make sure sdf overshoots
            normalized_dist := true_dist / max_possible_dist
            base_noise[i * 2 + 1] = normalized_dist
        } else {
          base_noise[i * 2 + 1] = 0
        }
    }

}


texture_load_binary :: proc(path: string, channel_type: typeid, internal_format: i32, format: u32) -> GpuID {
  profile_begin()
  file_stat, stat_err := os.stat(path, context.temp_allocator)
  if stat_err != nil {
    fmt.eprintfln("File stat failed while loading binary texture %s", path)
    return 0
  }

  contents, read_err := os.read_entire_file_from_path(path, context.allocator)
  if read_err != nil {
    fmt.eprintfln("Reading file failed while loading binary texture %s", path)
    return 0
  }

  base_ptr := cast([^]i64)raw_data(contents)
  if file_stat.modification_time._nsec != base_ptr[0] {
    fmt.eprintfln("Warning! File %s may be corrupted. Reason: Creation time does not match header creation time", path)
    fmt.eprintln("Continuing...")
  }

  half_base := cast([^]i32)&base_ptr[1]
  xres, yres, channels := half_base[0], half_base[1], half_base[2]

  fmt.printf("Loading 2d image from %s %dx%d %d", path, xres, yres, channels)

  channel_typeinfo := type_info_of(channel_type)
  data_ptr := (cast([^]byte)&half_base[3])[:i32(channel_typeinfo.size)*xres*yres*channels]
  channel_type_gl: u32 = (typeid(typeid_of(f32)) == channel_type) ? gl.FLOAT : 0
  if typeid(typeid_of(f16)) == channel_type do channel_type_gl = gl.HALF_FLOAT
  if typeid(typeid_of(u8)) == channel_type do channel_type_gl = gl.UNSIGNED_BYTE
  assert(channel_type_gl != 0, "Unsupported channel type")

  tex: GpuID
  gl.GenTextures(1, &tex)
  gl.BindTexture(gl.TEXTURE_2D, tex)
  gl.TexImage2D(gl.TEXTURE_2D, 0, internal_format, xres, yres, 0, format, channel_type_gl, raw_data(data_ptr))

  gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR)
  gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR)

  // gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST)
  // gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST)

  gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
  gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)
  gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_R, gl.CLAMP_TO_EDGE)

  profile_end()
  return tex
}
texture_load3d_binary :: proc(path: string, channel_type: typeid, internal_format: i32, format: u32) -> GpuID {
  profile_begin()
  file_stat, stat_err := os.stat(path, context.temp_allocator)
  if stat_err != nil {
    fmt.eprintfln("File stat failed while loading 3d binary volume %s", path)
    return 0
  }

  contents, read_err := os.read_entire_file_from_path(path, context.allocator)
  if read_err != nil {
    fmt.eprintfln("Reading file failed while loading 3d binary %s", path)
    return 0
  }

  base_ptr := cast([^]i64)raw_data(contents)
  if file_stat.modification_time._nsec != base_ptr[0] {
    fmt.eprintfln("Warning! File %s may be corrupted. Reason: Creation time does not match header creation time", path)
    fmt.eprintln("Continuing...")
  }

  half_base := cast([^]i32)&base_ptr[1]
  xres, yres, zres, channels := half_base[0], half_base[1], half_base[2], half_base[3]

  fmt.printf("Loading 3d image from %s %dx%dx%d %d", path, xres, yres, zres, channels)

  channel_typeinfo := type_info_of(channel_type)
  data_ptr := (cast([^]byte)&half_base[4])[:i32(channel_typeinfo.size)*xres*yres*zres*channels]
  channel_type_gl: u32 = (typeid(typeid_of(f32)) == channel_type) ? gl.FLOAT : 0
  if typeid(typeid_of(f16)) == channel_type do channel_type_gl = gl.HALF_FLOAT
  if typeid(typeid_of(u8)) == channel_type do channel_type_gl = gl.UNSIGNED_BYTE
  assert(channel_type_gl != 0, "Unsupported channel type")

  tex: GpuID
  gl.GenTextures(1, &tex)
  gl.BindTexture(gl.TEXTURE_3D, tex)
  gl.TexImage3D(gl.TEXTURE_3D, 0, internal_format, xres, yres, zres, 0, format, channel_type_gl, raw_data(data_ptr))

  gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_MIN_FILTER, gl.LINEAR)
  gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_MAG_FILTER, gl.LINEAR)

  // gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_MIN_FILTER, gl.NEAREST)
  // gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_MAG_FILTER, gl.NEAREST)

  gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
  gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)
  gl.TexParameteri(gl.TEXTURE_3D, gl.TEXTURE_WRAP_R, gl.CLAMP_TO_EDGE)

  profile_end()
  return tex
}
