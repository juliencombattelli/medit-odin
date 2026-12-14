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
    sdl.GetWindowSize(frontend.window, &width, &height)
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

    for &rcmd in rcommands.internalArray[:rcommands.length] {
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
            if config.cornerRadius.topLeft > 0 {
                render_fill_rounded_rect(frontend, rect, config.cornerRadius.topLeft, config.backgroundColor)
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
            if sdl_ttf.GetFontSize(font) != f32(config.fontSize) {
                sdl_ttf.SetFontSize(font, f32(config.fontSize))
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

            sdl_ttf.DrawRendererText(text, rect.x, math.round(baseline - ascent - top_overflow))
        case .Border:
            config := &rcmd.renderData.border

            min_radius := min(rect.w, rect.h) / 2.0
            clamped_radii := clay.CornerRadius {
                topLeft     = min(config.cornerRadius.topLeft, min_radius),
                topRight    = min(config.cornerRadius.topRight, min_radius),
                bottomLeft  = min(config.cornerRadius.bottomLeft, min_radius),
                bottomRight = min(config.cornerRadius.bottomRight, min_radius),
            }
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

    sdl_ttf.SetFontSize(font.main, c.float(config.fontSize));

    width: c.int;
    if (!sdl_ttf.GetStringSize(font.main, text.chars, c.size_t(text.length), &width, nil)) {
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

// Even in 4K this is enough for smooth curves (low radius or rect size coupled
// with no AA or low resolution might make it appear as jagged curves)
NUM_CIRCLE_SEGMENTS :: 16

// All rendering is performed by a single SDL call, avoiding multiple
// RenderRect + plumbing choice for circles.
@(private="file")
render_fill_rounded_rect :: proc(
    frontend:       ^Frontend,
    rect:           sdl.FRect,
    corner_radius:  f32,
    clay_color:     clay.Color,
) {
    runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()

    color := to_sdl_fcolor(clay_color)

    min_radius := min(rect.w, rect.h) / 2.0
    radius := min(corner_radius, min_radius)

    num_circle_segments := max(NUM_CIRCLE_SEGMENTS, int(radius * 0.5))

    // Center rect + one arc of (segments + 1) shared points per corner + edge rects
    total_vertices := 4 + 4 * (num_circle_segments + 1) + 2 * 4
    total_indices  := 6 + 4 * (num_circle_segments * 3) + 6 * 4

    vertices := make([dynamic]sdl.Vertex, 0, total_vertices, context.temp_allocator)
    indices := make([dynamic]c.int, 0, total_indices, context.temp_allocator)
    last :: proc(v: [dynamic]sdl.Vertex) -> c.int { return c.int(len(v)) - 1 }

    left, right := rect.x + radius, rect.x + rect.w - radius
    top, bottom := rect.y + radius, rect.y + rect.h - radius

    // Define center rectangle
    append(&vertices,
        sdl.Vertex{{left , top   }, color, {0, 0}}, // 0 center TL
        sdl.Vertex{{right, top   }, color, {1, 0}}, // 1 center TR
        sdl.Vertex{{right, bottom}, color, {1, 1}}, // 2 center BR
        sdl.Vertex{{left , bottom}, color, {0, 1}}, // 3 center BL
    )
    append(&indices, 0, 1, 3, 1, 2, 3)

    // Unit quarter circle, shared by the four corners
    unit_arc := make([]sdl.FPoint, num_circle_segments + 1, context.temp_allocator)
    step := (math.PI / 2) / f32(num_circle_segments)
    for &point, i in unit_arc {
        angle := f32(i) * step
        point = {math.cos(angle), math.sin(angle)}
    }

    // Define rounded corners as triangle fans around the central rectangle
    // vertex of the same index
    Corner :: struct {
        center: sdl.FPoint,
        sign:   sdl.FPoint,
    }
    corners := [4]Corner {
        {{left , top   }, {-1, -1}}, // Top-left
        {{right, top   }, { 1, -1}}, // Top-right
        {{right, bottom}, { 1,  1}}, // Bottom-right
        {{left , bottom}, {-1,  1}}, // Bottom-left
    }
    for corner, j in corners {
        first := c.int(len(vertices))
        for point in unit_arc {
            append(&vertices, sdl.Vertex{corner.center + point * radius * corner.sign, color, {0, 0}})
        }
        for i in 0 ..< c.int(num_circle_segments) {
            append(&indices, c.int(j), first + i, first + i + 1)
        }
    }

    // Define edge rectangles
    // Top edge
    append(&vertices,
        sdl.Vertex{{left, rect.y}, color, {0, 0}}, // TL
        sdl.Vertex{{right, rect.y}, color, {1, 0}}, // TR
    )
    append(&indices, 0, last(vertices) - 1, last(vertices), 1, 0, last(vertices))
    // Right edge
    append(&vertices,
        sdl.Vertex{{rect.x + rect.w, top}, color, {1, 0}}, // RT
        sdl.Vertex{{rect.x + rect.w, bottom}, color, {1, 1}}, // RB
    )
    append(&indices, 1, last(vertices) - 1, last(vertices), 2, 1, last(vertices))
    // Bottom edge
    append(&vertices,
        sdl.Vertex{{right, rect.y + rect.h}, color, {1, 1}}, // BR
        sdl.Vertex{{left, rect.y + rect.h}, color, {0, 1}}, // BL
    )
    append(&indices, 2, last(vertices) - 1, last(vertices), 3, 2, last(vertices))
    // Left edge
    append(&vertices,
        sdl.Vertex{{rect.x, bottom}, color, {0, 1}}, // LB
        sdl.Vertex{{rect.x, top}, color, {0, 0}}, // LT
    )
    append(&indices, 3, last(vertices) - 1, last(vertices), 0, 3, last(vertices))

    // Render everything
    sdl.RenderGeometry(
        frontend.renderer,
        nil,
        raw_data(vertices),
        c.int(len(vertices)),
        raw_data(indices),
        c.int(len(indices)),
    )
}

// The arc is rendered in a single SDL call as a ring section, i.e. a triangle
// strip alternating between outer and inner radius vertices.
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

    rad_start := start_angle * math.RAD_PER_DEG
    rad_end := end_angle * math.RAD_PER_DEG

    // Increase circle segments for larger circles, 1.5 is arbitrary.
    num_circle_segments := max(NUM_CIRCLE_SEGMENTS, int(radius * 1.5))

    angle_step := (rad_end - rad_start) / f32(num_circle_segments)
    outer_radius := radius + 0.5
    inner_radius := max(radius - thickness, 0)

    vertices := make([]sdl.Vertex, 4 * (num_circle_segments + 1), context.temp_allocator)
    indices := make([]c.int, 18 * num_circle_segments, context.temp_allocator)

    // Alpha ramps straddle the stroke edges to approximate pixel coverage.
    transparent_color := color
    transparent_color.a = 0
    radii := [4]f32{
        outer_radius,
        radius - 0.5,
        inner_radius + 0.5,
        max(inner_radius - 0.5, 0),
    }
    colors := [4]sdl.FColor{transparent_color, color, color, transparent_color}

    for i in 0 ..= num_circle_segments {
        angle := rad_start + f32(i) * angle_step
        direction := sdl.FPoint{math.cos(angle), math.sin(angle)}
        for ring in 0 ..< 4 {
            vertices[4 * i + ring] = {center + direction * radii[ring], colors[ring], {0, 0}}
        }
    }
    for i in 0 ..< num_circle_segments {
        for ring in 0 ..< 3 {
            v := c.int(4 * i + ring)
            index := c.int(18 * i + 6 * ring)
            copy(indices[index:], []c.int{v, v + 1, v + 4, v + 1, v + 5, v + 4})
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
