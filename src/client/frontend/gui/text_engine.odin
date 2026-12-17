package gui

import "core:c"
import "core:fmt"
import "core:math"
import "core:unicode/utf8"

import sdl "vendor:sdl3"
import sdl_ttf "vendor:sdl3/ttf"

// SDL_ttf text engine drawing with an SDL renderer, like the one from
// TTF_CreateRendererTextEngine, but rendering glyphs like DirectWrite.
//
// Glyph coverage blended as-is in sRGB space makes light text on a dark
// background look thin and washed out, and dark text on a light background look
// bold. DirectWrite (and so VS Code and Windows Terminal) corrects coverage with
// a contrast enhancement and a gamma correction that both depend on the text
// color. The correction is applied to the coverage stored in the atlas, which
// is therefore keyed by text color: an editor only uses a handful of them.
//
// Where the platform provides it (DirectWrite with ClearType enabled), glyphs
// are rasterized with subpixel antialiasing: one coverage per color channel.
// Such glyphs are blended channel by channel in two passes with custom blend
// modes: dst = dst * (1 - coverage), then dst += color * coverage.
//
// SDL_ttf still does the shaping and layout: drawing reads the draw operations
// of the TTF_Text, rasterizing missing glyphs with TTF_GetGlyphImageForIndex,
// or with the subpixel rasterizer.

TextContrastParams :: struct {
    gamma:             f32,
    enhanced_contrast: f32, // Grayscale contrast enhancement
}

// DirectWrite defaults, used without a system setting
DEFAULT_TEXT_CONTRAST :: TextContrastParams{gamma = 1.8, enhanced_contrast = 1.0}

SubpixelParams :: struct {
    enhanced_contrast: f32,  // ClearType contrast enhancement
    bgr:               bool, // Subpixels are ordered blue, green, red
}

TextEngine :: struct {
    interface:         sdl_ttf.TextEngine, // Handed to SDL_ttf, its userdata points back to this struct
    renderer:          ^sdl.Renderer,
    gamma_ratios:      [4]f32,
    enhanced_contrast: f32,
    subpixel_enabled:  bool,
    subpixel:          SubpixelParams,
    subpixel_faces:    map[^sdl_ttf.Font]rawptr,
    cmap:              map[CodepointKey]CodepointGlyph,
    glyphs:            map[GlyphKey]AtlasGlyph,
    pages:             [dynamic]AtlasPage,
    lanes:             [BATCH_LANES]BatchLane,
}

// Each subpixel glyph blends in two passes, which is only exact for glyphs that
// don't overlap within a draw call. Subpixel glyphs often overlap their
// neighbors (antialiasing spreads them), so they are spread across lanes whose
// glyphs don't overlap, each drawn on its own. Since blending a glyph is
// dst * (1 - coverage) + color * coverage, the drawing order doesn't matter.
@(private="file")
BATCH_LANES :: 4

@(private="file")
BatchLane :: struct {
    vertices: [dynamic]sdl.Vertex,
    indices:  [dynamic]c.int,
    right:    f32, // Right edge of the rightmost glyph
}

@(private="file")
ATLAS_PAGE_SIZE :: 1024

// Keeps glyphs apart, should the renderer ever sample across glyph boundaries
@(private="file")
ATLAS_GLYPH_PADDING :: 1

@(private="file")
GlyphKind :: enum u8 {
    None,     // No image (e.g. spaces) or doesn't fit in a page
    Coverage, // White, with the coverage as alpha, tinted with the text color
    Color,    // Colored glyphs (emoji), drawn as is
    Subpixel, // Coverage of each subpixel in R, G and B, tinted with the text color
}

@(private="file")
GlyphKey :: struct {
    font:        ^sdl_ttf.Font,
    generation:  u32, // Changes with the font size or style
    glyph_index: u32,
    color:       [3]u8, // Coverage correction depends on the text color
    subpixel:    bool,
}

@(private="file")
AtlasGlyph :: struct {
    kind:   GlyphKind,
    page:   int,
    rect:   sdl.Rect,
    offset: [2]c.int, // Subpixel glyphs: top-left corner from the glyph origin on the baseline
}

// Glyphs are packed in rows (shelves) as tall as their tallest glyph
@(private="file")
AtlasPage :: struct {
    texture: ^sdl.Texture,
    shelf_x: c.int,
    shelf_y: c.int,
    shelf_h: c.int,
}

// FreeType metrics of the glyph SDL_ttf uses for a code point, to recover glyph
// origins from the draw operations
@(private="file")
CodepointKey :: struct {
    font:       ^sdl_ttf.Font,
    generation: u32,
    codepoint:  rune,
}

@(private="file")
CodepointGlyph :: struct {
    glyph_index: u32,
    left:        c.int, // Bitmap left bearing
    top:         c.int, // Bitmap top bearing
}

// dst = dst * (1 - src): src is the coverage times the text alpha
@(private="file")
subpixel_darken_blend_mode :: proc() -> sdl.BlendMode {
    return sdl.ComposeCustomBlendMode(.ZERO, .ONE_MINUS_SRC_COLOR, .ADD, .ZERO, .ONE, .ADD)
}

// dst = dst + src: src is the coverage times the premultiplied text color
@(private="file")
subpixel_add_blend_mode :: proc() -> sdl.BlendMode {
    return sdl.ComposeCustomBlendMode(.ONE, .ONE, .ADD, .ZERO, .ONE, .ADD)
}

text_engine_create :: proc(renderer: ^sdl.Renderer) -> ^TextEngine {
    engine := new(TextEngine)
    engine.interface = {
        version     = size_of(sdl_ttf.TextEngine), // SDL_INIT_INTERFACE
        userdata    = engine,
        CreateText  = engine_create_text,
        DestroyText = engine_destroy_text,
    }
    engine.renderer = renderer

    params, ok := _system_text_contrast()
    if !ok do params = DEFAULT_TEXT_CONTRAST
    engine.gamma_ratios = gamma_ratios(params.gamma)
    engine.enhanced_contrast = params.enhanced_contrast

    engine.subpixel, engine.subpixel_enabled = _system_subpixel_params()
    if engine.subpixel_enabled && !renderer_supports_subpixel_blending(renderer) {
        fmt.eprintfln("Warning: the %s renderer can't blend subpixel text, using grayscale",
            sdl.GetRendererName(renderer),
        )
        engine.subpixel_enabled = false
    }
    return engine
}

text_engine_destroy :: proc(engine: ^TextEngine) {
    if engine == nil do return
    text_engine_clear(engine)
    for page in engine.pages do sdl.DestroyTexture(page.texture)
    delete(engine.pages)
    delete(engine.subpixel_faces)
    delete(engine.cmap)
    delete(engine.glyphs)
    for lane in engine.lanes {
        delete(lane.vertices)
        delete(lane.indices)
    }
    free(engine)
}

// Enables subpixel rendering for `font`, rasterizing its glyphs from the font file
text_engine_register_font :: proc(
    engine:     ^TextEngine,
    font:       ^sdl_ttf.Font,
    path:       string,
    face_index: int,
    size_px:    f32,
) {
    if !engine.subpixel_enabled do return
    face, ok := _subpixel_face_create(path, face_index, size_px)
    if !ok {
        fmt.eprintfln("Warning: no subpixel rendering for font '%s', using grayscale", path)
        return
    }
    engine.subpixel_faces[font] = face
}

// Forgets all fonts and glyphs, to be called when fonts are closed: a new font
// can be allocated at the address of a closed one. Atlas textures are kept.
text_engine_clear :: proc(engine: ^TextEngine) {
    for _, face in engine.subpixel_faces do _subpixel_face_destroy(face)
    clear(&engine.subpixel_faces)
    clear(&engine.cmap)
    clear(&engine.glyphs)
    for &page in engine.pages {
        page.shelf_x, page.shelf_y, page.shelf_h = 0, 0, 0
    }
}

// Same as TTF_DrawRendererText
text_engine_draw :: proc(engine: ^TextEngine, text: ^sdl_ttf.Text, x, y: f32) -> bool {
    // Lays the text out if needed
    if !sdl_ttf.UpdateText(text) do return false

    data := text.internal
    color := data.color
    rgb := [3]u8{to_u8(color.r), to_u8(color.g), to_u8(color.b)}

    // Operations refer to the text by offsets within their line
    str := string(cstring(text.text)) if text.num_lines == 1 else ""

    batch_page := -1
    batch_kind := GlyphKind.None
    for &op in data.ops[:data.num_ops] {
        #partial switch op.cmd {
        case .COPY:
            copy := &op.copy
            origin, subpixel := engine_glyph_origin(engine, str, copy)
            glyph := engine_get_glyph(engine, copy.glyph_font, copy.glyph_index, rgb, subpixel)
            if glyph.kind == .None do continue
            if glyph.page != batch_page || glyph.kind != batch_kind {
                engine_flush(engine, batch_page, batch_kind, color)
                batch_page, batch_kind = glyph.page, glyph.kind
            }
            if glyph.kind == .Subpixel {
                // The whole glyph: its antialiasing may overflow the FreeType glyph
                src := sdl.Rect{0, 0, glyph.rect.w, glyph.rect.h}
                dst := sdl.Rect{
                    origin.x + glyph.offset.x, origin.y + glyph.offset.y, glyph.rect.w, glyph.rect.h,
                }
                // Subpixel glyphs are only drawn for single-line texts: only
                // horizontal overlaps are possible
                left, right := x + f32(dst.x), x + f32(dst.x + dst.w)
                lane := -1
                for &l, i in engine.lanes {
                    if len(l.indices) == 0 || left >= l.right {
                        lane = i
                        break
                    }
                }
                if lane < 0 {
                    engine_flush(engine, batch_page, batch_kind, color)
                    lane = 0
                }
                l := &engine.lanes[lane]
                l.right = right if len(l.indices) == 0 else max(l.right, right)
                engine_add_quad(l, glyph, src, dst, x, y)
            } else {
                engine_add_quad(&engine.lanes[0], glyph, copy.src, copy.dst, x, y)
            }
        case .FILL:
            // Underline and strikethrough, drawn over glyphs drawn so far
            engine_flush(engine, batch_page, batch_kind, color)
            rect := sdl.FRect{
                x + f32(op.fill.rect.x), y + f32(op.fill.rect.y),
                f32(op.fill.rect.w), f32(op.fill.rect.h),
            }
            sdl.SetRenderDrawColorFloat(engine.renderer, color.r, color.g, color.b, color.a)
            sdl.RenderFillRect(engine.renderer, &rect)
        }
    }
    engine_flush(engine, batch_page, batch_kind, color)
    return true
}

@(private="file")
engine_create_text :: proc "c" (userdata: rawptr, text: ^sdl_ttf.Text) -> bool {
    // Drawing reads the draw operations directly: there is nothing to prepare,
    // but SDL_ttf requires a non-nil representation
    text.internal.engine_text = userdata
    return true
}

@(private="file")
engine_destroy_text :: proc "c" (userdata: rawptr, text: ^sdl_ttf.Text) {}

@(private="file")
renderer_supports_subpixel_blending :: proc(renderer: ^sdl.Renderer) -> bool {
    texture := sdl.CreateTexture(renderer, .ARGB8888, .STATIC, 1, 1)
    if texture == nil do return false
    defer sdl.DestroyTexture(texture)
    return sdl.SetTextureBlendMode(texture, subpixel_darken_blend_mode()) &&
           sdl.SetTextureBlendMode(texture, subpixel_add_blend_mode())
}

// Origin of a glyph on the baseline, relative to the text area, for glyphs that
// can be rendered with subpixel antialiasing.
// SDL_ttf places glyphs with their FreeType bitmap bearings, which aren't part
// of draw operations: they are queried by code point, so only for glyphs that
// are the cmap glyph of the code point they render (not ligatures for instance).
@(private="file")
engine_glyph_origin :: proc(
    engine: ^TextEngine,
    str:    string,
    copy:   ^sdl_ttf.CopyOperation,
) -> (origin: [2]c.int, ok: bool) {
    face, has_face := engine.subpixel_faces[copy.glyph_font]
    if !has_face || int(copy.text_offset) >= len(str) do return

    codepoint, _ := utf8.decode_rune(str[copy.text_offset:])
    key := CodepointKey{copy.glyph_font, sdl_ttf.GetFontGeneration(copy.glyph_font), codepoint}
    cmap_glyph, found := engine.cmap[key]
    if !found {
        cmap_glyph.glyph_index = _subpixel_glyph_index(face, codepoint)
        sdl_ttf.GetGlyphMetrics(copy.glyph_font, u32(codepoint),
            &cmap_glyph.left, nil, nil, &cmap_glyph.top, nil,
        )
        engine.cmap[key] = cmap_glyph
    }
    if cmap_glyph.glyph_index != copy.glyph_index do return

    // dst - src is the unclipped glyph position
    origin.x = copy.dst.x - copy.src.x - cmap_glyph.left
    origin.y = copy.dst.y - copy.src.y + cmap_glyph.top
    return origin, true
}

@(private="file")
engine_add_quad :: proc(
    lane:  ^BatchLane,
    glyph: AtlasGlyph,
    src:   sdl.Rect,
    dst:   sdl.Rect,
    x, y:  f32,
) {
    INV_SIZE :: 1.0 / f32(ATLAS_PAGE_SIZE)
    u0 := f32(glyph.rect.x + src.x) * INV_SIZE
    v0 := f32(glyph.rect.y + src.y) * INV_SIZE
    u1 := f32(glyph.rect.x + src.x + src.w) * INV_SIZE
    v1 := f32(glyph.rect.y + src.y + src.h) * INV_SIZE
    x0 := x + f32(dst.x)
    y0 := y + f32(dst.y)
    x1 := x0 + f32(dst.w)
    y1 := y0 + f32(dst.h)

    // Colors are set when flushing, they depend on the glyph kind
    first := c.int(len(lane.vertices))
    append(&lane.vertices,
        sdl.Vertex{position = {x0, y0}, tex_coord = {u0, v0}},
        sdl.Vertex{position = {x1, y0}, tex_coord = {u1, v0}},
        sdl.Vertex{position = {x1, y1}, tex_coord = {u1, v1}},
        sdl.Vertex{position = {x0, y1}, tex_coord = {u0, v1}},
    )
    append(&lane.indices, first, first + 1, first + 2, first, first + 2, first + 3)
}

@(private="file")
engine_flush :: proc(engine: ^TextEngine, page: int, kind: GlyphKind, color: sdl.FColor) {
    for &lane in engine.lanes {
        if len(lane.indices) == 0 do continue
        texture := engine.pages[page].texture
        switch kind {
        case .None:
        case .Coverage:
            draw_lane(engine, &lane, texture, sdl.BLENDMODE_BLEND, color)
        case .Color:
            draw_lane(engine, &lane, texture, sdl.BLENDMODE_BLEND, {1, 1, 1, color.a})
        case .Subpixel:
            a := color.a
            draw_lane(engine, &lane, texture, subpixel_darken_blend_mode(), {a, a, a, 1})
            draw_lane(engine, &lane, texture, subpixel_add_blend_mode(), {color.r * a, color.g * a, color.b * a, 1})
        }
        clear(&lane.vertices)
        clear(&lane.indices)
    }

    draw_lane :: proc(
        engine:  ^TextEngine,
        lane:    ^BatchLane,
        texture: ^sdl.Texture,
        mode:    sdl.BlendMode,
        color:   sdl.FColor,
    ) {
        for &vertex in lane.vertices do vertex.color = color
        // The blend mode is recorded with the draw command
        sdl.SetTextureBlendMode(texture, mode)
        sdl.RenderGeometry(
            engine.renderer, texture,
            raw_data(lane.vertices), c.int(len(lane.vertices)),
            raw_data(lane.indices), c.int(len(lane.indices)),
        )
    }
}

@(private="file")
engine_get_glyph :: proc(
    engine:      ^TextEngine,
    font:        ^sdl_ttf.Font,
    glyph_index: u32,
    color:       [3]u8,
    subpixel:    bool,
) -> AtlasGlyph {
    key := GlyphKey{font, sdl_ttf.GetFontGeneration(font), glyph_index, color, subpixel}
    if glyph, found := engine.glyphs[key]; found do return glyph

    glyph: AtlasGlyph
    if subpixel {
        glyph = engine_rasterize_subpixel_glyph(engine, engine.subpixel_faces[font], glyph_index, color)
    } else {
        glyph = engine_rasterize_glyph(engine, font, glyph_index, color)
    }
    engine.glyphs[key] = glyph
    return glyph
}

@(private="file")
engine_rasterize_glyph :: proc(
    engine:      ^TextEngine,
    font:        ^sdl_ttf.Font,
    glyph_index: u32,
    color:       [3]u8,
) -> (glyph: AtlasGlyph) {
    image_type: sdl_ttf.ImageType
    image := sdl_ttf.GetGlyphImageForIndex(font, glyph_index, &image_type)
    if image == nil do return
    defer sdl.DestroySurface(image)
    if image.w == 0 || image.h == 0 do return

    if image.format != .ARGB8888 {
        converted := sdl.ConvertSurface(image, .ARGB8888)
        if converted == nil do return
        sdl.DestroySurface(image)
        image = converted
    }

    pixels := ([^]u8)(image.pixels)
    pitch := image.pitch
    kind := GlyphKind.Color
    if image_type == .ALPHA {
        kind = .Coverage
        lut := coverage_lut(engine.gamma_ratios,
            light_on_dark_contrast(engine.enhanced_contrast, color), grayscale_intensity(color),
        )
        corrected := make([]u32, image.w * image.h, context.temp_allocator)
        for row in 0 ..< image.h {
            src := ([^]u32)(&pixels[row * image.pitch])
            for col in 0 ..< image.w {
                corrected[row * image.w + col] = u32(lut[src[col] >> 24]) << 24 | 0x00FFFFFF
            }
        }
        pixels = ([^]u8)(raw_data(corrected))
        pitch = image.w * size_of(u32)
    }

    return engine_upload(engine, kind, image.w, image.h, pixels, pitch, glyph_index)
}

@(private="file")
engine_rasterize_subpixel_glyph :: proc(
    engine:      ^TextEngine,
    face:        rawptr,
    glyph_index: u32,
    color:       [3]u8,
) -> (glyph: AtlasGlyph) {
    coverage, w, h, left, top, ok := _subpixel_rasterize(face, glyph_index, context.temp_allocator)
    if !ok || w == 0 || h == 0 do return

    contrast := light_on_dark_contrast(engine.subpixel.enhanced_contrast, color)
    luts := [3][256]u8{
        coverage_lut(engine.gamma_ratios, contrast, f32(color.r) / 255),
        coverage_lut(engine.gamma_ratios, contrast, f32(color.g) / 255),
        coverage_lut(engine.gamma_ratios, contrast, f32(color.b) / 255),
    }
    // Coverage comes in the order of subpixels from left to right
    red, blue := 0, 2
    if engine.subpixel.bgr do red, blue = 2, 0

    pixels := make([]u32, w * h, context.temp_allocator)
    for &pixel, i in pixels {
        r := u32(luts[0][coverage[i * 3 + red]])
        g := u32(luts[1][coverage[i * 3 + 1]])
        b := u32(luts[2][coverage[i * 3 + blue]])
        pixel = 0xFF000000 | r << 16 | g << 8 | b
    }

    glyph = engine_upload(engine, .Subpixel, w, h, ([^]u8)(raw_data(pixels)), w * size_of(u32), glyph_index)
    glyph.offset = {left, top}
    return
}

@(private="file")
engine_upload :: proc(
    engine:      ^TextEngine,
    kind:        GlyphKind,
    w, h:        c.int,
    pixels:      [^]u8,
    pitch:       c.int,
    glyph_index: u32,
) -> (glyph: AtlasGlyph) {
    page, rect, ok := engine_allocate(engine, w, h)
    if !ok {
        fmt.eprintfln("Warning: glyph %d (%dx%d) doesn't fit in the text atlas", glyph_index, w, h)
        return
    }
    sdl.UpdateTexture(engine.pages[page].texture, &rect, pixels, pitch)
    return {kind = kind, page = page, rect = rect}
}

@(private="file")
engine_allocate :: proc(engine: ^TextEngine, w, h: c.int) -> (page: int, rect: sdl.Rect, ok: bool) {
    padded_w := w + ATLAS_GLYPH_PADDING
    padded_h := h + ATLAS_GLYPH_PADDING
    if padded_w > ATLAS_PAGE_SIZE || padded_h > ATLAS_PAGE_SIZE do return

    for &p, i in engine.pages {
        if p.shelf_x + padded_w > ATLAS_PAGE_SIZE {
            // Start a new shelf
            p.shelf_y += p.shelf_h
            p.shelf_x, p.shelf_h = 0, 0
        }
        if p.shelf_y + padded_h > ATLAS_PAGE_SIZE do continue
        rect = {p.shelf_x, p.shelf_y, w, h}
        p.shelf_x += padded_w
        p.shelf_h = max(p.shelf_h, padded_h)
        return i, rect, true
    }

    texture := sdl.CreateTexture(
        engine.renderer, .ARGB8888, .STATIC, ATLAS_PAGE_SIZE, ATLAS_PAGE_SIZE,
    )
    if texture == nil do return
    sdl.SetTextureScaleMode(texture, .NEAREST)
    append(&engine.pages, AtlasPage{texture = texture})
    return engine_allocate(engine, w, h)
}

@(private="file")
to_u8 :: proc(f: f32) -> u8 {
    return u8(math.round(clamp(f, 0, 1) * 255))
}

// The coverage correction below is DirectWrite's, from Windows Terminal's
// dwrite_helpers.hlsl and dwrite_helpers.cpp (MIT license,
// https://github.com/microsoft/terminal/tree/main/src/renderer/atlas).
// It maps the glyph coverage to the alpha blending the text color, in sRGB space.

// Contrast is only enhanced for dark and mid-tone text, and fades out for light text
@(private="file")
light_on_dark_contrast :: proc(enhanced_contrast: f32, color: [3]u8) -> f32 {
    r, g, b := f32(color.r) / 255, f32(color.g) / 255, f32(color.b) / 255
    lightness := 0.30 * r + 0.59 * g + 0.11 * b
    return enhanced_contrast * clamp(4 * (0.75 - lightness), 0, 1)
}

@(private="file")
grayscale_intensity :: proc(color: [3]u8) -> f32 {
    return (0.25 * f32(color.r) + 0.5 * f32(color.g) + 0.25 * f32(color.b)) / 255
}

// `intensity` is the text color intensity for grayscale antialiasing, the
// channel value for subpixel antialiasing
@(private="file")
coverage_lut :: proc(ratios: [4]f32, contrast: f32, intensity: f32) -> (lut: [256]u8) {
    for &out, i in lut {
        a := f32(i) / 255
        a = a * (contrast + 1) / (a * contrast + 1)
        a = a + a * (1 - a) * ((ratios[0] * intensity + ratios[1]) * a + (ratios[2] * intensity + ratios[3]))
        out = to_u8(a)
    }
    return
}

@(private="file")
gamma_ratios :: proc(gamma: f32) -> [4]f32 {
    // For gamma = 1.0, 1.1, ... 2.2
    GAMMA_INCORRECT_TARGET_RATIOS :: [13][4]f32{
        {0.0000 / 4, 0.0000 / 4, 0.0000 / 4, 0.0000 / 4},
        {0.0166 / 4, -0.0807 / 4, 0.2227 / 4, -0.0751 / 4},
        {0.0350 / 4, -0.1760 / 4, 0.4325 / 4, -0.1370 / 4},
        {0.0543 / 4, -0.2821 / 4, 0.6302 / 4, -0.1876 / 4},
        {0.0739 / 4, -0.3963 / 4, 0.8167 / 4, -0.2287 / 4},
        {0.0933 / 4, -0.5161 / 4, 0.9926 / 4, -0.2616 / 4},
        {0.1121 / 4, -0.6395 / 4, 1.1588 / 4, -0.2877 / 4},
        {0.1300 / 4, -0.7649 / 4, 1.3159 / 4, -0.3080 / 4},
        {0.1469 / 4, -0.8911 / 4, 1.4644 / 4, -0.3234 / 4},
        {0.1627 / 4, -1.0170 / 4, 1.6051 / 4, -0.3347 / 4},
        {0.1773 / 4, -1.1420 / 4, 1.7385 / 4, -0.3426 / 4},
        {0.1908 / 4, -1.2652 / 4, 1.8650 / 4, -0.3476 / 4},
        {0.2031 / 4, -1.3864 / 4, 1.9851 / 4, -0.3501 / 4},
    }
    NORM13 :: f32(f64(0x10000) / (255 * 255) * 4)
    NORM24 :: f32(f64(0x100) / 255 * 4)

    table := GAMMA_INCORRECT_TARGET_RATIOS
    index := clamp(int(gamma * 10 + 0.5), 10, 22) - 10
    ratios := table[index]
    return {NORM13 * ratios[0], NORM24 * ratios[1], NORM13 * ratios[2], NORM24 * ratios[3]}
}
