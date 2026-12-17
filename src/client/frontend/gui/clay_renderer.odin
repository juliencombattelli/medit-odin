#+private
package gui

import "base:runtime"

import "core:c"
import "core:fmt"
import "core:math"

import sdl "vendor:sdl3"
import sdl_ttf "vendor:sdl3/ttf"

import "ext:clay"

import "medit:client/ui"

frontend_clay_init :: proc(frontend: ^Frontend) {
    width, height: c.int
    sdl.GetWindowSizeInPixels(frontend.window, &width, &height)
    mem_size := c.size_t(clay.MinMemorySize())
    clay_context := clay.Initialize(
        clay.CreateArenaWithCapacityAndMemory(mem_size, make([^]u8, mem_size)),
        {width = c.float(width), height = c.float(height)},
        {handler = handle_clay_errors},
    )
    ensure(clay_context != nil)
    clay.SetMeasureTextFunction(measure_text, &frontend.fonts);
}

frontend_clay_render_commands :: proc(frontend: ^Frontend) {
    rcommands := &frontend.render_commands

    sdl.SetRenderDrawBlendMode(frontend.renderer, sdl.BLENDMODE_BLEND)

    commands := rcommands.internalArray[:rcommands.length]
    for &rcmd, i in commands {
        bounding_box := rcmd.boundingBox
        rect := sdl.FRect {
            math.floor(bounding_box.x),
            math.floor(bounding_box.y),
            math.floor(bounding_box.width),
            math.floor(bounding_box.height),
        }

        #partial switch rcmd.commandType {
        case .Rectangle:
            config := &rcmd.renderData.rectangle
            radii := config.cornerRadius
            if radii.topLeft > 0 || radii.topRight > 0 || radii.bottomLeft > 0 || radii.bottomRight > 0 {
                render_fill_rounded_rect(frontend, rect, radii, config.backgroundColor,
                    covering_border_width(&rcmd, commands[i + 1:]))
            } else {
                set_draw_color(frontend.renderer, config.backgroundColor)
                sdl.RenderFillRect(frontend.renderer, &rect)
            }
        case .Text:
            config := &rcmd.renderData.text

            // A zero length would make SDL_ttf treat the string as null-terminated
            if config.stringContents.length == 0 do break

            font_id := FontId(config.fontId)
            font := frontend.fonts[font_id].main
            if config.fontSize != 0 {
                fmt.eprintfln(
                    "Warning: text element '%s' specifies a fontSize = %d. Declare a new FontId instead.",
                    string(config.stringContents.chars[:config.stringContents.length]),
                    config.fontSize,
                )
            }
            text := frontend.text_cache[font_id]
            sdl_ttf.SetTextString(text, config.stringContents.chars, c.size_t(config.stringContents.length))
            text_color := to_sdl_fcolor(config.textColor)
            sdl_ttf.SetTextColorFloat(text, text_color.r, text_color.g, text_color.b, text_color.a)

            // The box is one font line tall (see clay_sdl_measure_text). Place
            // the baseline so the capitals are centered in it: the empty space
            // above capitals and below the baseline is uneven, so centering the
            // line box itself makes the text look off-center.
            ascent := f32(sdl_ttf.GetFontAscent(font))
            line_height := f32(sdl_ttf.GetFontHeight(font))
            cap_height: c.int
            sdl_ttf.GetGlyphMetrics(font, 'H', nil, nil, nil, &cap_height, nil)
            baseline := bounding_box.y + (line_height + f32(cap_height)) / 2

            // SDL_ttf draws the baseline at y + ascent, pushed further down when
            // a glyph overflows the ascent: compensate so every string shares the
            // same baseline whatever characters it contains.
            text_str := string(config.stringContents.chars[:config.stringContents.length])
            top_overflow := text_top_overflow(font, text_str)

            text_engine_draw(frontend.text_engine, text, rect.x, math.round(baseline - ascent - top_overflow))
        case .Border:
            config := &rcmd.renderData.border

            clamped_radii := clamp_corner_radii(rect, config.cornerRadius)
            // Edges
            set_draw_color(frontend.renderer, config.color)
            if config.width.left > 0 {
                starting_y := rect.y + clamped_radii.topLeft
                length := rect.h - clamped_radii.topLeft - clamped_radii.bottomLeft
                line := sdl.FRect{rect.x, starting_y, f32(config.width.left), length}
                sdl.RenderFillRect(frontend.renderer, &line)
            }
            if config.width.right > 0 {
                starting_x := rect.x + rect.w - f32(config.width.right)
                starting_y := rect.y + clamped_radii.topRight
                length := rect.h - clamped_radii.topRight - clamped_radii.bottomRight
                line := sdl.FRect{starting_x, starting_y, f32(config.width.right), length}
                sdl.RenderFillRect(frontend.renderer, &line)
            }
            if config.width.top > 0 {
                starting_x := rect.x + clamped_radii.topLeft
                length := rect.w - clamped_radii.topLeft - clamped_radii.topRight
                line := sdl.FRect{starting_x, rect.y, length, f32(config.width.top)}
                sdl.RenderFillRect(frontend.renderer, &line)
            }
            if config.width.bottom > 0 {
                starting_x := rect.x + clamped_radii.bottomLeft
                starting_y := rect.y + rect.h - f32(config.width.bottom)
                length := rect.w - clamped_radii.bottomLeft - clamped_radii.bottomRight
                line := sdl.FRect{starting_x, starting_y, length, f32(config.width.bottom)}
                sdl.RenderFillRect(frontend.renderer, &line)
            }
            // Corners
            if config.cornerRadius.topLeft > 0 {
                center_x := rect.x + clamped_radii.topLeft
                center_y := rect.y + clamped_radii.topLeft
                render_arc(frontend, {center_x, center_y}, clamped_radii.topLeft,
                    180.0, 270.0, f32(config.width.top), config.color)
            }
            if config.cornerRadius.topRight > 0 {
                center_x := rect.x + rect.w - clamped_radii.topRight
                center_y := rect.y + clamped_radii.topRight
                render_arc(frontend, {center_x, center_y}, clamped_radii.topRight,
                    270.0, 360.0, f32(config.width.top), config.color)
            }
            if config.cornerRadius.bottomLeft > 0 {
                center_x := rect.x + clamped_radii.bottomLeft
                center_y := rect.y + rect.h - clamped_radii.bottomLeft
                render_arc(frontend, {center_x, center_y}, clamped_radii.bottomLeft,
                    90.0, 180.0, f32(config.width.bottom), config.color)
            }
            if config.cornerRadius.bottomRight > 0 {
                center_x := rect.x + rect.w - clamped_radii.bottomRight
                center_y := rect.y + rect.h - clamped_radii.bottomRight
                render_arc(frontend, {center_x, center_y}, clamped_radii.bottomRight,
                    0.0, 90.0, f32(config.width.bottom), config.color)
            }
        case .ScissorStart:
            clip_rect := sdl.Rect {
                x = c.int(bounding_box.x),
                y = c.int(bounding_box.y),
                w = c.int(bounding_box.width),
                h = c.int(bounding_box.height),
            }
            sdl.SetRenderClipRect(frontend.renderer, &clip_rect)
        case .ScissorEnd:
            sdl.SetRenderClipRect(frontend.renderer, nil)
        case .Image:
            texture := cast(^sdl.Texture)rcmd.renderData.image.imageData
            sdl.RenderTexture(frontend.renderer, texture, nil, &rect)
        case .Custom:
            config := &rcmd.renderData.custom
            if config.customData == nil do break
            custom := (^ui.CustomElementData)(config.customData)^
            #partial switch custom.kind {
            case .Unknown: sdl.Log("Unknown custom render command")
            case .TitlebarButtonMinimize, .TitlebarButtonMaximize,
                    .TitlebarButtonRestore, .TitlebarButtonClose:
                render_titlebar_icon(frontend.renderer, rect, custom.kind, config.backgroundColor)
            }
        case:
            sdl.Log("Unknown render command type: %d", c.int(rcmd.commandType))
        }
    }
}

// Not public or in util because floating-point colors should not be widedly used
// across all the frontend code. It is required only for direct vertices manip.
@(private="file")
to_sdl_fcolor :: #force_inline proc "contextless" (color: clay.Color) -> sdl.FColor {
    // SDL_COLORSPACE_SRGB is the default colorspace used by SDL3, and float values are normalized
    return sdl.FColor(color / 255)
}

@(private="file")
set_draw_color :: proc(renderer: ^sdl.Renderer, color: clay.Color) {
    sdl.SetRenderDrawColor(renderer, u8(color.r), u8(color.g), u8(color.b), u8(color.a))
}

@(private="file")
handle_clay_errors :: proc "c" (error_data: clay.ErrorData) {
    context = runtime.default_context()
    text := string(error_data.errorText.chars[:error_data.errorText.length])
    fmt.eprintfln("[clay] %v: %s", error_data.errorType, text)
}

@(private="file")
measure_text :: proc "c" (
    text:       clay.StringSlice,
    config:     ^clay.TextElementConfig,
    userdata:   rawptr
) -> clay.Dimensions {
    fonts := cast(^[FontId]Font)userdata;
    font := &fonts[FontId(config.fontId)];

    width: c.int;
    if text.length > 0 && !sdl_ttf.GetStringSize(font.main, text.chars, c.size_t(text.length), &width, nil) {
        sdl.LogError(c.int(sdl.LogPriority.ERROR), "Failed to measure text: %s", sdl.GetError());
    }

    // Use the font's line height rather than the string's: SDL_ttf grows the
    // string height when a glyph overflows the font's ascent/descent (e.g. '█'),
    // which would make the layout depend on the characters being displayed.
    return {c.float(width), c.float(sdl_ttf.GetFontHeight(font.main))};
}

// How far the tallest glyph of `s` rises above the font's ascent, i.e. how much
// SDL_ttf pushes the baseline down when drawing `s`. Zero for ordinary text.
@(private="file")
text_top_overflow :: proc(font: ^sdl_ttf.Font, s: string) -> f32 {
    ascent := sdl_ttf.GetFontAscent(font)
    top := ascent
    for r in s {
        glyph_top: c.int
        if sdl_ttf.GetGlyphMetrics(font, u32(r), nil, nil, nil, &glyph_top, nil) {
            top = max(top, glyph_top)
        }
    }
    return f32(top - ascent)
}

@(private="file")
render_titlebar_icon :: proc(
    r:      ^sdl.Renderer,
    rect:   sdl.FRect,
    icon:   ui.CustomElementKind,
    color:  clay.Color
) {
    // Snap to whole pixels, so the strokes are not split across two pixel rows/columns
    rect := sdl.FRect{
        math.round(rect.x), math.round(rect.y),
        math.round(rect.w), math.round(rect.h),
    }
    t := max(1, math.floor(rect.w / 10)) // stroke width: 1px at 100% scale
    set_draw_color(r, color)

    outline :: proc(r: ^sdl.Renderer, b: sdl.FRect, t: f32) {
        edges := [4]sdl.FRect{
            {b.x, b.y, b.w, t},                       // top
            {b.x, b.y + b.h - t, b.w, t},             // bottom
            {b.x, b.y + t, t, b.h - 2 * t},           // left
            {b.x + b.w - t, b.y + t, t, b.h - 2 * t}, // right
        }
        sdl.RenderFillRects(r, &edges[0], 4)
    }

    #partial switch icon {
    case .TitlebarButtonMinimize:
        line := sdl.FRect{rect.x, math.floor(rect.y + rect.h / 2), rect.w, t}
        sdl.RenderFillRect(r, &line)
    case .TitlebarButtonMaximize:
        outline(r, rect, t)
    case .TitlebarButtonRestore:
        off := 2 * t
        front := sdl.FRect{rect.x, rect.y + off, rect.w - off, rect.h - off}
        outline(r, front, t)
        // the back square shows only its top and right edges
        back := [2]sdl.FRect{
            {rect.x + off, rect.y, rect.w - off, t},
            {rect.x + rect.w - t, rect.y, t, rect.h - off - off},
        }
        sdl.RenderFillRects(r, &back[0], 2)
    case .TitlebarButtonClose:
        fc := to_sdl_fcolor(color)
        render_thick_line(r, {rect.x, rect.y}, {rect.x + rect.w, rect.y + rect.h}, t, fc)
        render_thick_line(r, {rect.x + rect.w, rect.y}, {rect.x, rect.y + rect.h}, t, fc)
    }
}

// sdl.RenderLine is always 1px, so draw the line as a quad to control its thickness
@(private="file")
render_thick_line :: proc(
    r:      ^sdl.Renderer, 
    a, b:   sdl.FPoint, 
    t:      f32, 
    color:  sdl.FColor
) {
    d := b - a
    n := sdl.FPoint{-d.y, d.x} / math.sqrt(d.x * d.x + d.y * d.y) * (t / 2)
    verts := [4]sdl.Vertex{{a + n, color, {}}, {b + n, color, {}}, {b - n, color, {}}, {a - n, color, {}}}
    idx := [6]c.int{0, 1, 2, 0, 2, 3}
    sdl.RenderGeometry(r, nil, &verts[0], 4, &idx[0], 6)
}

// Minimum number of segments per quarter circle, grown with the radius to keep
// the chords within a small fraction of a pixel of the true arc
@(private="file")
NUM_CIRCLE_SEGMENTS :: 16

@(private="file")
corner_segments :: proc "contextless" (radius: f32) -> int {
    return max(NUM_CIRCLE_SEGMENTS, int(radius * 0.5))
}

// SDL_RenderGeometry has no anti-aliasing: curved edges are smoothed by a fringe
// of this width centered on them, along which the alpha fades out. This linear
// ramp approximates the area of each pixel covered by the shape, and keeps the
// edges lying on pixel boundaries (e.g. the straight edges of pixel-aligned
// rects) crisp.
@(private="file")
AA_FRINGE_WIDTH :: 1.0

@(private="file")
clamp_corner_radii :: proc "contextless" (rect: sdl.FRect, radii: clay.CornerRadius) -> clay.CornerRadius {
    max_radius := min(rect.w, rect.h) / 2
    return {
        topLeft     = clamp(radii.topLeft, 0, max_radius),
        topRight    = clamp(radii.topRight, 0, max_radius),
        bottomLeft  = clamp(radii.bottomLeft, 0, max_radius),
        bottomRight = clamp(radii.bottomRight, 0, max_radius),
    }
}

// Appends the outline of `rect` grown by `offset` (shrunk if negative), clockwise
// from the top-left corner. Rounded corners stay concentric to the original ones
// and always get `segments + 1` points, square corners a single one: outlines of
// the same rect pair up point by point whatever their offset.
@(private="file")
append_rounded_rect_outline :: proc(
    points:     ^[dynamic]sdl.FPoint,
    rect:       sdl.FRect,
    radii:      clay.CornerRadius,
    segments:   int,
    offset:     f32,
) {
    Corner :: struct {
        position:       sdl.FPoint,
        outward:        sdl.FPoint, // diagonal pointing out of the rect
        radius:         f32,
        start_angle:    f32,
    }
    right, bottom := rect.x + rect.w, rect.y + rect.h
    corners := [4]Corner {
        {{rect.x, rect.y}, {-1, -1}, radii.topLeft    , math.PI      },
        {{right , rect.y}, { 1, -1}, radii.topRight   , math.PI * 1.5},
        {{right , bottom}, { 1,  1}, radii.bottomRight, 0            },
        {{rect.x, bottom}, {-1,  1}, radii.bottomLeft , math.PI * 0.5},
    }
    for corner in corners {
        radius := corner.radius + offset
        if radius <= 0 || corner.radius <= 0 {
            // Square corner, or a rounded one shrunk to nothing
            count := corner.radius > 0 ? segments + 1 : 1
            for _ in 0 ..< count do append(points, corner.position + corner.outward * offset)
            continue
        }
        center := corner.position - corner.outward * corner.radius
        for i in 0 ..= segments {
            angle := corner.start_angle + f32(i) * (math.PI / 2) / f32(segments)
            append(points, center + sdl.FPoint{math.cos(angle), math.sin(angle)} * radius)
        }
    }
}

// Thickness of an opaque border drawn later over the whole edge of the rounded
// rect `rect_cmd` (an element's border comes after its children, with an id of
// its own, so it is matched by its bounds), or 0 if there is none.
@(private="file")
covering_border_width :: proc(rect_cmd: ^clay.RenderCommand, next_cmds: []clay.RenderCommand) -> f32 {
    for &cmd in next_cmds {
        if cmd.commandType != .Border || cmd.boundingBox != rect_cmd.boundingBox do continue
        border := &cmd.renderData.border
        if border.color.a < 255 || border.cornerRadius != rect_cmd.renderData.rectangle.cornerRadius {
            return 0
        }
        return f32(min(border.width.left, border.width.right, border.width.top, border.width.bottom))
    }
    return 0
}

// Rendered in a single SDL call: the rect shrunk by half the AA fringe is filled
// as a convex polygon, surrounded by the fringe fading out to the grown rect.
//
// When an opaque border at least as thick as the fringe will cover the edge, the
// fringe would only show through the border's own fringe and darken it, so the
// rect is instead filled up to the middle of the border, where its edge is hidden.
@(private="file")
render_fill_rounded_rect :: proc(
    frontend:       ^Frontend,
    rect:           sdl.FRect,
    corner_radius:  clay.CornerRadius,
    clay_color:     clay.Color,
    covering_border_thickness: f32 = 0,
) {
    if rect.w <= 0 || rect.h <= 0 do return

    runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()

    radii := clamp_corner_radii(rect, corner_radius)
    segments := corner_segments(max(radii.topLeft, radii.topRight, radii.bottomLeft, radii.bottomRight))

    inner_offset, outer_offset := f32(-AA_FRINGE_WIDTH / 2), f32(AA_FRINGE_WIDTH / 2)
    if covering_border_thickness >= AA_FRINGE_WIDTH {
        inner_offset = -covering_border_thickness / 2
        outer_offset = inner_offset
    }
    has_fringe := outer_offset > inner_offset

    inner := make([dynamic]sdl.FPoint, context.temp_allocator)
    outer := make([dynamic]sdl.FPoint, context.temp_allocator)
    append_rounded_rect_outline(&inner, rect, radii, segments, inner_offset)
    if has_fringe do append_rounded_rect_outline(&outer, rect, radii, segments, outer_offset)
    n := c.int(len(inner))

    color := to_sdl_fcolor(clay_color)
    faded := sdl.FColor{color.r, color.g, color.b, 0}
    vertices := make([dynamic]sdl.Vertex, 0, 2 * n, context.temp_allocator)
    for point in inner do append(&vertices, sdl.Vertex{point, color, {}})
    for point in outer do append(&vertices, sdl.Vertex{point, faded, {}})

    indices := make([dynamic]c.int, 0, 3 * (n - 2) + 6 * n, context.temp_allocator)
    // Inner polygon as a triangle fan
    for i in 1 ..< n - 1 {
        append(&indices, 0, i, i + 1)
    }
    // Fringe as a closed strip between the inner and outer outlines
    if has_fringe {
        for i in 0 ..< n {
            j := (i + 1) % n
            append(&indices, i, j, n + j, i, n + j, n + i)
        }
    }

    sdl.RenderGeometry(
        frontend.renderer,
        nil,
        raw_data(vertices),
        c.int(len(vertices)),
        raw_data(indices),
        c.int(len(indices)),
    )
}

// The arc is rendered in a single SDL call as a ring section: a band at full
// alpha between two AA fringes, as triangle strips between rings of vertices.
@(private="file")
render_arc :: proc(
    frontend:   ^Frontend,
    center:     sdl.FPoint,
    radius, start_angle, end_angle, thickness: f32,
    clay_color: clay.Color,
) {
    if thickness <= 0 do return

    runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()

    color := to_sdl_fcolor(clay_color)

    // The band is narrowed by half the fringe on both sides so that the overall
    // coverage matches the thickness. A thinner arc has no room for a band, so
    // it is faded instead.
    band_outer, band_inner: f32
    if thickness >= AA_FRINGE_WIDTH {
        band_outer = radius - AA_FRINGE_WIDTH / 2
        band_inner = radius - thickness + AA_FRINGE_WIDTH / 2
    } else {
        band_outer = radius - thickness / 2
        band_inner = band_outer
        color.a *= thickness / AA_FRINGE_WIDTH
    }
    Ring :: struct {
        radius: f32,
        alpha:  f32,
    }
    rings := [?]Ring {
        {band_outer + AA_FRINGE_WIDTH, 0},
        {band_outer, color.a},
        {band_inner, color.a},
        {band_inner - AA_FRINGE_WIDTH, 0},
    }

    segments := corner_segments(radius)
    points := segments + 1
    rad_start := start_angle * math.RAD_PER_DEG
    angle_step := (end_angle - start_angle) * math.RAD_PER_DEG / f32(segments)

    vertices := make([]sdl.Vertex, len(rings) * points, context.temp_allocator)
    for i in 0 ..< points {
        angle := rad_start + f32(i) * angle_step
        direction := sdl.FPoint{math.cos(angle), math.sin(angle)}
        for ring, r in rings {
            vertex_color := sdl.FColor{color.r, color.g, color.b, ring.alpha}
            vertices[r * points + i] = {center + direction * max(ring.radius, 0), vertex_color, {}}
        }
    }

    indices := make([dynamic]c.int, 0, 6 * (len(rings) - 1) * segments, context.temp_allocator)
    for r in 0 ..< len(rings) - 1 {
        for i in 0 ..< segments {
            a := c.int(r * points + i) // on ring r
            b := a + c.int(points)     // on ring r + 1
            append(&indices, a, a + 1, b + 1, a, b + 1, b)
        }
    }

    sdl.RenderGeometry(
        frontend.renderer,
        nil,
        raw_data(vertices),
        c.int(len(vertices)),
        raw_data(indices),
        c.int(len(indices)),
    )
}
