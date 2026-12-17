package gui

import "core:c"
import "core:fmt"
import "core:math"

import sdl "vendor:sdl3"
import sdl_ttf "vendor:sdl3/ttf"

// SDL_ttf text engine drawing with an SDL renderer, like the one from
// TTF_CreateRendererTextEngine, but blending glyphs like DirectWrite.
//
// Glyph coverage blended as-is in sRGB space makes light text on a dark
// background look thin and washed out, and dark text on a light background look
// bold. DirectWrite (and so VS Code and Windows Terminal) corrects coverage with
// a contrast enhancement and a gamma correction that both depend on the text
// color. The correction is applied to the coverage stored in the atlas, which
// is therefore keyed by text color: an editor only uses a handful of them.
//
// SDL_ttf still does the shaping and layout: drawing reads the draw operations
// of the TTF_Text, rasterizing missing glyphs with TTF_GetGlyphImageForIndex.

TextContrastParams :: struct {
    gamma:             f32,
    enhanced_contrast: f32, // Grayscale contrast enhancement
}

// DirectWrite defaults, used without a system setting
DEFAULT_TEXT_CONTRAST :: TextContrastParams{gamma = 1.8, enhanced_contrast = 1.0}

TextEngine :: struct {
    interface:         sdl_ttf.TextEngine, // Handed to SDL_ttf, its userdata points back to this struct
    renderer:          ^sdl.Renderer,
    gamma_ratios:      [4]f32,
    enhanced_contrast: f32,
    glyphs:            map[GlyphKey]AtlasGlyph,
    pages:             [dynamic]AtlasPage,
    vertices:          [dynamic]sdl.Vertex,
    indices:           [dynamic]c.int,
}

@(private="file")
ATLAS_PAGE_SIZE :: 1024

// Keeps glyphs apart, should the renderer ever sample across glyph boundaries
@(private="file")
ATLAS_GLYPH_PADDING :: 1

@(private="file")
GlyphKey :: struct {
    font:        ^sdl_ttf.Font,
    generation:  u32, // Changes with the font size or style
    glyph_index: u32,
    color:       [3]u8, // Only matters for coverage (alpha) glyphs
}

@(private="file")
AtlasGlyph :: struct {
    page:       int, // -1 for glyphs without image (e.g. spaces) or that don't fit in a page
    rect:       sdl.Rect,
    image_type: sdl_ttf.ImageType,
}

// Glyphs are packed in rows (shelves) as tall as their tallest glyph
@(private="file")
AtlasPage :: struct {
    texture: ^sdl.Texture,
    shelf_x: c.int,
    shelf_y: c.int,
    shelf_h: c.int,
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
    return engine
}

text_engine_destroy :: proc(engine: ^TextEngine) {
    if engine == nil do return
    for page in engine.pages do sdl.DestroyTexture(page.texture)
    delete(engine.pages)
    delete(engine.glyphs)
    delete(engine.vertices)
    delete(engine.indices)
    free(engine)
}

// Forgets all glyphs, to be called when fonts are closed: a new font can be
// allocated at the address of a closed one. Atlas textures are kept for reuse.
text_engine_clear :: proc(engine: ^TextEngine) {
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

    current_page := -1
    for &op in data.ops[:data.num_ops] {
        #partial switch op.cmd {
        case .COPY:
            glyph := engine_get_glyph(engine, op.copy.glyph_font, op.copy.glyph_index, rgb)
            if glyph.page < 0 do continue
            if glyph.page != current_page {
                engine_flush(engine, current_page)
                current_page = glyph.page
            }
            vertex_color := color
            if glyph.image_type != .ALPHA {
                // Colored glyphs (emoji) keep their own colors
                vertex_color = {1, 1, 1, color.a}
            }
            engine_add_quad(engine, glyph, op.copy.src, op.copy.dst, x, y, vertex_color)
        case .FILL:
            // Underline and strikethrough, drawn over glyphs drawn so far
            engine_flush(engine, current_page)
            rect := sdl.FRect{
                x + f32(op.fill.rect.x), y + f32(op.fill.rect.y),
                f32(op.fill.rect.w), f32(op.fill.rect.h),
            }
            sdl.SetRenderDrawColorFloat(engine.renderer, color.r, color.g, color.b, color.a)
            sdl.RenderFillRect(engine.renderer, &rect)
        }
    }
    engine_flush(engine, current_page)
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
engine_add_quad :: proc(
    engine: ^TextEngine,
    glyph:  AtlasGlyph,
    src:    sdl.Rect,
    dst:    sdl.Rect,
    x, y:   f32,
    color:  sdl.FColor,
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

    first := c.int(len(engine.vertices))
    append(&engine.vertices,
        sdl.Vertex{{x0, y0}, color, {u0, v0}},
        sdl.Vertex{{x1, y0}, color, {u1, v0}},
        sdl.Vertex{{x1, y1}, color, {u1, v1}},
        sdl.Vertex{{x0, y1}, color, {u0, v1}},
    )
    append(&engine.indices, first, first + 1, first + 2, first, first + 2, first + 3)
}

@(private="file")
engine_flush :: proc(engine: ^TextEngine, page: int) {
    if len(engine.indices) > 0 {
        sdl.RenderGeometry(
            engine.renderer,
            engine.pages[page].texture,
            raw_data(engine.vertices), c.int(len(engine.vertices)),
            raw_data(engine.indices), c.int(len(engine.indices)),
        )
    }
    clear(&engine.vertices)
    clear(&engine.indices)
}

@(private="file")
engine_get_glyph :: proc(
    engine:      ^TextEngine,
    font:        ^sdl_ttf.Font,
    glyph_index: u32,
    color:       [3]u8,
) -> AtlasGlyph {
    key := GlyphKey{font, sdl_ttf.GetFontGeneration(font), glyph_index, color}
    if glyph, found := engine.glyphs[key]; found do return glyph

    glyph := engine_rasterize_glyph(engine, font, glyph_index, color)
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
    glyph.page = -1

    image := sdl_ttf.GetGlyphImageForIndex(font, glyph_index, &glyph.image_type)
    if image == nil do return
    defer sdl.DestroySurface(image)
    if image.w == 0 || image.h == 0 do return

    if image.format != .ARGB8888 {
        converted := sdl.ConvertSurface(image, .ARGB8888)
        if converted == nil do return
        sdl.DestroySurface(image)
        image = converted
    }

    page, rect, ok := engine_allocate(engine, image.w, image.h)
    if !ok {
        fmt.eprintfln("Warning: glyph %d (%dx%d) doesn't fit in the text atlas",
            glyph_index, image.w, image.h,
        )
        return
    }

    pixels := ([^]u8)(image.pixels)
    pitch := image.pitch
    if glyph.image_type == .ALPHA {
        // White glyphs with the corrected coverage as alpha, tinted with the
        // text color when drawn
        coverage_lut := alpha_correction_lut(engine, color)
        corrected := make([]u32, image.w * image.h, context.temp_allocator)
        for row in 0 ..< image.h {
            src := ([^]u32)(&pixels[row * image.pitch])
            for col in 0 ..< image.w {
                alpha := coverage_lut[src[col] >> 24]
                corrected[row * image.w + col] = u32(alpha) << 24 | 0x00FFFFFF
            }
        }
        pixels = ([^]u8)(raw_data(corrected))
        pitch = image.w * size_of(u32)
    }

    sdl.UpdateTexture(engine.pages[page].texture, &rect, pixels, pitch)
    glyph.page = page
    glyph.rect = rect
    return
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
    sdl.SetTextureBlendMode(texture, sdl.BLENDMODE_BLEND)
    sdl.SetTextureScaleMode(texture, .NEAREST)
    append(&engine.pages, AtlasPage{texture = texture})
    return engine_allocate(engine, w, h)
}

@(private="file")
to_u8 :: proc(f: f32) -> u8 {
    return u8(math.round(clamp(f, 0, 1) * 255))
}

// DirectWrite grayscale blending, from Windows Terminal's dwrite_helpers.hlsl
// (MIT license, https://github.com/microsoft/terminal/blob/main/src/renderer/atlas/dwrite_helpers.hlsl):
// maps the glyph coverage to the alpha to blend the text color with, in sRGB space.
@(private="file")
alpha_correction_lut :: proc(engine: ^TextEngine, color: [3]u8) -> (lut: [256]u8) {
    r, g, b := f32(color.r) / 255, f32(color.g) / 255, f32(color.b) / 255

    // Contrast is only enhanced for dark and mid-tone text, and fades out for light text
    lightness := 0.30 * r + 0.59 * g + 0.11 * b
    contrast := engine.enhanced_contrast * clamp(4 * (0.75 - lightness), 0, 1)
    intensity := 0.25 * r + 0.5 * g + 0.25 * b

    ratios := engine.gamma_ratios
    for &out, i in lut {
        a := f32(i) / 255
        a = a * (contrast + 1) / (a * contrast + 1)
        a = a + a * (1 - a) * ((ratios[0] * intensity + ratios[1]) * a + (ratios[2] * intensity + ratios[3]))
        out = to_u8(a)
    }
    return
}

// From Windows Terminal's dwrite_helpers.cpp (MIT license,
// https://github.com/microsoft/terminal/blob/main/src/renderer/atlas/dwrite_helpers.cpp)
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
