#+private
package gui

import "core:c"
import "core:fmt"
import "core:math"

import sdl "vendor:sdl3"
import sdl_ttf "vendor:sdl3/ttf"

import "ext:clay"

import kb "medit:client/keybind"
import "medit:util/perf"
import "medit:client/ui"
import "medit:client"

Frontend :: struct {
    medit:              ^client.Medit,
    window:             ^sdl.Window,
    renderer:           ^sdl.Renderer,
    perf_counter:       perf.Counter,
    perf_counter_timer: sdl.TimerID,
    text_engine:        ^sdl_ttf.TextEngine,
    text_cache:         [FontId]^sdl_ttf.Text,
    fonts:              [FontId]Font,
    // In window coordinates, used to locate the window on screen
    window_dimensions:  ui.Rect,
    // The layout and rendering are done in pixels: layout settings and fonts are scaled by the display scale
    window_pixel_size:  ui.Point,
    // Pixels per unit of window coordinates (above 1 on macOS/Wayland HiDPI displays, 1 on Windows/X11)
    pixel_density:      f32,
    // Pixels per unit of layout settings and font sizes (DPI scale on Windows/X11, includes the pixel density)
    display_scale:      f32,
    layout:             client.LayoutSettings,
    client_area:        ui.ClientAreaState,
    titlebar:           TitlebarState,
    render_commands:    clay.ClayArray(clay.RenderCommand),
}

frontend_create :: proc(frontend: ^Frontend) -> (ok: bool) {
    defer if !ok do frontend_destroy(frontend)

    sdl_ensure(sdl.Init({.VIDEO}), "SDL_Init") or_return

    window_flags := sdl.WindowFlags{.HIDDEN, .RESIZABLE, .BORDERLESS, .TRANSPARENT, .HIGH_PIXEL_DENSITY}

    disable_borderless_window_on_wsl_with_x11(&window_flags)

    frontend.window = sdl.CreateWindow(
        "medit",
        c.int(frontend.medit.config.window_width),
        c.int(frontend.medit.config.window_height),
        window_flags,
    )
    sdl_ensure(frontend.window != nil, "SDL_CreateWIndow") or_return

    frontend_update_scale(frontend)
    // The configured size is in pixels at 100% scale, while window coordinates are already scaled by the pixel density
    window_coords_scale := frontend.display_scale / frontend.pixel_density
    if window_coords_scale != 1 {
        sdl.SetWindowSize(
            frontend.window,
            c.int(math.round(f32(frontend.medit.config.window_width) * window_coords_scale)),
            c.int(math.round(f32(frontend.medit.config.window_height) * window_coords_scale)),
        )
    }

    frontend.renderer = sdl.CreateRenderer(frontend.window, nil)
    sdl_ensure(frontend.renderer != nil, "SDL_CreateRenderer") or_return

    titlebar_init(frontend)

    frontend_clay_init(frontend)

    return true
}

frontend_destroy :: proc(frontend: ^Frontend) {
    sdl.DestroyRenderer(frontend.renderer)
    sdl.DestroyWindow(frontend.window)
    sdl.Quit()
}

frontend_show :: proc(frontend: ^Frontend) -> (ok: bool) {
    sdl_ensure(sdl.ShowWindow(frontend.window), "") or_return
    return true
}

EventReaction :: enum {
    RequestRender,
}

EventReactionSet :: bit_set[EventReaction]

frontend_handle_event :: proc(frontend: ^Frontend) -> EventReactionSet {
    WAIT_FOR_EVENT_TIMEOUT_MS :: 100
    if sdl.WaitEventTimeout(nil, WAIT_FOR_EVENT_TIMEOUT_MS) {
        perf.counter_frame_begin(&frontend.perf_counter)
        event: sdl.Event
        for sdl.PollEvent(&event) {
            frontend_dispatch_event(frontend, &event)
        }
        return {.RequestRender}
    }
    return {}
}

frontend_dispatch_event :: proc(frontend: ^Frontend, event: ^sdl.Event) {
    #partial switch event.type {
    case .QUIT: frontend.medit.running = false
    case .WINDOW_RESIZED:
    case .WINDOW_DISPLAY_SCALE_CHANGED, .WINDOW_PIXEL_SIZE_CHANGED:
        if frontend_update_scale(frontend) {
            frontend_reload_fonts(frontend)
        }
    case .KEY_DOWN:
        keybind_event := key_translate_event(event)
        if handled := kb.handle_event(&frontend.medit.keybinds, &keybind_event); handled == true do break
        // TODO handle key press not handled by keybinds (unbindable keys)
    case .TEXT_INPUT:
    case .KEYMAP_CHANGED:
    case .MOUSE_WHEEL:
    case .WINDOW_FOCUS_GAINED:
        frontend.titlebar.dimmed = false
    case .WINDOW_FOCUS_LOST:
        frontend.titlebar.dimmed = true
    }
    titlebar_handle_event(frontend, event)
}

frontend_update :: proc(frontend: ^Frontend) {
    frontend_update_window_dimensions(frontend)

    frontend_update_mouse_state(frontend)

    titlebar_update(frontend)

    clear(&frontend.titlebar.regions)

    clay.BeginLayout()
    frontend_layout_window(frontend)
    frontend.render_commands = clay.EndLayout()

    titlebar_resolve_regions_rect(frontend)
}

frontend_clear :: proc(frontend: ^Frontend) {
    sdl.SetRenderDrawColor(frontend.renderer, 0, 0, 0, 0)
    sdl.RenderClear(frontend.renderer)
}

frontend_draw_frame :: proc(frontend: ^Frontend) {
    frontend_clay_render_commands(frontend)
}

frontend_render_frame :: proc(frontend: ^Frontend) {
    sdl.RenderPresent(frontend.renderer)
    perf.counter_frame_end(&frontend.perf_counter)
}

// TODO consider removing it and use only clay.Text
_frontend_draw_text :: proc(
    frontend:   ^Frontend,
    text:       string,
    font_id:    FontId,
    position:   ui.Point,
    color:      ui.Color,
) {
    if len(text) == 0 do return
    text_cache := frontend.text_cache[font_id]
    font := frontend.fonts[font_id]
    sdl_ttf.SetTextFont(text_cache, font.main)
    sdl_ttf.SetTextString(text_cache, raw_data(text), len(text))
    sdl_ttf.SetTextColor(text_cache, color.r, color.g, color.b, color.a)
    sdl_ttf.DrawRendererText(
        text_cache,
        f32(position.x),
        f32(position.y + font.line_centering_offset),
    )
}

frontend_get_mouse_state :: proc(frontend: ^Frontend) -> ui.MouseButtons {
    mouse_state := &frontend.client_area.mouse
    w := frontend.window_dimensions
    // Use SDL_GetGlobalMouseState as SDL_GetMouseState may not get an up-to-date state when mouse is over custom window
    // decorations on Windows
    gx, gy: c.float
    mouse_buttons := sdl.GetGlobalMouseState(&gx, &gy)

    mouse_state.cursor_pos.x = int((gx - c.float(w.pos.x)) * frontend.pixel_density)
    mouse_state.cursor_pos.y = int((gy - c.float(w.pos.y)) * frontend.pixel_density)

    // Whether the pointer is over the window, titlebar included:
    // - Windows: SDL loses mouse focus over the titlebar, since the hit test makes it a non-client area,
    //   so compare the global position against the window rect instead.
    // - Linux: the hit test leaves the titlebar in the client area, so SDL's mouse focus follows the
    //   enter/leave events. The global position can't be used: on X11 SDL caches it and it can still be
    //   inside the window when the leave event arrives, and on Wayland there is no global position.
    when ODIN_OS == .Windows {
        mouse_state.is_inside_window = ui.contains(
            ui.rectf(f32(w.pos.x), f32(w.pos.y), f32(w.size.x), f32(w.size.y)),
            ui.pointf(gx, gy),
        )
    } else {
        mouse_state.is_inside_window = sdl.GetMouseFocus() == frontend.window
    }

    return sdl_to_ui_mouse_buttons(mouse_buttons)
}

frontend_update_window_dimensions :: proc(frontend: ^Frontend) {
    wx, wy: c.int
    sdl.GetWindowPosition(frontend.window, &wx, &wy)
    ww, wh: c.int
    sdl.GetWindowSize(frontend.window, &ww, &wh)
    frontend.window_dimensions = {
        pos = {int(wx), int(wy)},
        size = {int(ww), int(wh)},
    }
    pw, ph: c.int
    sdl.GetWindowSizeInPixels(frontend.window, &pw, &ph)
    frontend.window_pixel_size = {int(pw), int(ph)}
    clay.SetLayoutDimensions(ui.to_clay_dimensions(frontend.window_pixel_size))
}

// Returns whether the display scale changed
frontend_update_scale :: proc(frontend: ^Frontend) -> (changed: bool) {
    pixel_density := sdl.GetWindowPixelDensity(frontend.window)
    if pixel_density <= 0 do pixel_density = 1
    display_scale := sdl.GetWindowDisplayScale(frontend.window)
    if display_scale <= 0 do display_scale = 1

    changed = display_scale != frontend.display_scale
    frontend.pixel_density = pixel_density
    frontend.display_scale = display_scale
    frontend.layout = scale_layout_settings(frontend.medit.config.theme.layout_settings, display_scale)
    return
}

frontend_window_to_pixels :: proc "contextless" (frontend: ^Frontend, p: ui.Point) -> ui.Point {
    return {int(f32(p.x) * frontend.pixel_density), int(f32(p.y) * frontend.pixel_density)}
}

// Scales a length given in pixels at 100% scale
frontend_scaled :: proc "contextless" (frontend: ^Frontend, v: int) -> int {
    return scaled(v, frontend.display_scale)
}

@(private="file")
scaled :: proc "contextless" (v: int, scale: f32) -> int {
    return int(math.round(f32(v) * scale))
}

@(private="file")
scale_layout_settings :: proc(ls: client.LayoutSettings, scale: f32) -> client.LayoutSettings {
    s := ls
    s.titlebar_height                   = scaled(ls.titlebar_height, scale)
    s.titlebar_button_width             = scaled(ls.titlebar_button_width, scale)
    s.titlebar_menu_item_rounded_corner = scaled(ls.titlebar_menu_item_rounded_corner, scale)
    s.titlebar_menu_item_horiz_padding  = scaled(ls.titlebar_menu_item_horiz_padding, scale)
    s.window_resize_border              = scaled(ls.window_resize_border, scale)
    s.window_rounded_corner             = scaled(ls.window_rounded_corner, scale)
    s.scrollbar_size                    = scaled(ls.scrollbar_size, scale)
    s.scrollbar_corner_radius           = scaled(ls.scrollbar_corner_radius, scale)
    s.panels_gap                        = scaled(ls.panels_gap, scale)
    s.panels_corner_radius = {
        top_feft     = ls.panels_corner_radius.top_feft * scale,
        top_right    = ls.panels_corner_radius.top_right * scale,
        bottom_left  = ls.panels_corner_radius.bottom_left * scale,
        bottom_right = ls.panels_corner_radius.bottom_right * scale,
    }
    return s
}

frontend_update_mouse_state :: proc(frontend: ^Frontend) {
    buttons := frontend_get_mouse_state(frontend)
    ui.mouse_state_update(&frontend.client_area.mouse, buttons)
    clay.SetPointerState(
        // Use the pixel center instead of the corner to avoid having the cursor hovering multiple pixels
        position = ui.to_clay_vector2(frontend.client_area.mouse.cursor_pos) + {0.5, 0.5},
        pointerDown = frontend.client_area.mouse.buttons[.Left].state >= .Pressed
    )
}

disable_borderless_window_on_wsl_with_x11 :: proc(window_flags: ^sdl.WindowFlags) {
    when ODIN_OS == .Linux {
        is_running_on_wslg := sdl.getenv("WSL2_GUI_APPS_ENABLED");
        fmt.printfln("is_running_on_wslg=%s", is_running_on_wslg)
        if (is_running_on_wslg != nil && sdl.strcmp(sdl.GetCurrentVideoDriver(), "x11") == 0) {
            // When running in WSLg using X11, borderless apps show a weird offset from top-left screen corner when
            // maximized if fractional scaling is used. So we force classic windowed mode with borders.
            window_flags^ -= {.BORDERLESS};
        }
    }
}

ZIndices :: enum i16 {
    DimOverlay = 1,
    WindowOutline = 2,
}

frontend_layout_window :: proc(frontend: ^Frontend) {
    ls := &frontend.layout
    cs := &frontend.medit.config.theme.color_scheme

    borders := clay.BorderElementConfig{}
    corners := clay.CornerRadius{}
    if frontend_must_decorate_frame(frontend) {
        borders = {
            color = to_clay_color(cs.window_outline),
            width = clay.BorderOutside(u16(max(1, frontend_scaled(frontend, 1)))),
        }
        corners = clay.CornerRadiusAll(c.float(ls.window_rounded_corner))
    }

    if clay.UI()({id = clay.ID("window_frame"),
        cornerRadius = corners,
        backgroundColor = to_clay_color(cs.editor_bg),
        layout = {
            sizing = {
                height = clay.SizingGrow({}),
                width = clay.SizingGrow({}),
            },
            layoutDirection = .TopToBottom,
        }
    }) {
        layout_titlebar(frontend)
        layout_lorem_ipsum(frontend)
    }

    if clay.UI()({id = clay.ID("window_frame_outline"),
        border = borders,
        cornerRadius = corners,
        layout = {
            sizing = {
                height = clay.SizingGrow({}),
                width = clay.SizingGrow({}),
            }
        },
        floating = {
            attachTo = .Parent,
            zIndex = cast(i16)ZIndices.WindowOutline,
            pointerCaptureMode = .Passthrough,
        },
    }) {}
}

frontend_must_decorate_frame :: proc(frontend: ^Frontend) -> bool {
    // DWM renders the outline and rounded corners natively
    when ODIN_OS != .Windows {
        window_flags := sdl.GetWindowFlags(frontend.window)
        if .MAXIMIZED not_in window_flags && .FULLSCREEN not_in window_flags {
            return true
        }
    }
    return false
}


LOREM_IPSUM :: """
    Lorem ipsum dolor sit amet, consectetur adipiscing elit. Donec dapibus laoreet odio. Pellentesque facilisis sagittis ex mollis congue. Mauris posuere condimentum laoreet. Nunc non placerat mauris. Vestibulum eu nibh ac felis commodo auctor tempus et ante. Cras laoreet laoreet metus, ac tincidunt odio fermentum blandit. Curabitur nec blandit velit. Aenean sodales elit eget lacus aliquam, feugiat lacinia risus scelerisque. Duis posuere rutrum ex eget varius. Integer interdum et dolor sed viverra. Morbi pulvinar metus eu neque bibendum porta a rhoncus lectus. Sed lectus nisl, convallis tristique vulputate id, porta quis orci. Donec sit amet velit mauris. Praesent iaculis, libero ut convallis vulputate, metus nisl cursus nisi, quis euismod diam tortor at augue. Aliquam ac ante nisl. Morbi quam orci, porta commodo feugiat at, posuere eget purus.

    Proin varius eros eget mi bibendum pulvinar. Maecenas ut porta erat. Donec nec sodales mi. Cras rhoncus nisi sit amet eros pellentesque, vel scelerisque quam venenatis. Pellentesque aliquet sapien nec mi porttitor semper. Nullam accumsan, felis sed vestibulum gravida, est magna efficitur orci, non vulputate mi mauris at erat. Mauris tincidunt bibendum lectus. Suspendisse potenti. In hac habitasse platea dictumst. Nunc egestas eros eget sapien lobortis, at aliquam sapien luctus. Vestibulum id diam quis urna posuere mattis ut non mauris. Donec bibendum sem non lorem interdum, sed pellentesque odio vestibulum. Phasellus volutpat convallis risus eget gravida.

    Nam vel nulla sed arcu feugiat porta. Praesent nec odio eget nunc cursus convallis cursus nec nunc. Vivamus sem mauris, malesuada at semper a, bibendum facilisis elit. Nunc aliquet et orci feugiat vestibulum. Etiam a pellentesque arcu. Integer enim odio, luctus eu mauris a, porta varius felis. Etiam nec sem mattis, ullamcorper purus nec, tincidunt nisi.

    Sed augue mi, dictum eget enim a, auctor ultrices ligula. Duis mattis ipsum vitae risus finibus, ut eleifend massa rhoncus. Proin at ullamcorper odio, eget porttitor neque. Fusce maximus vestibulum elit sit amet lobortis. Praesent vel leo ultrices, tristique nulla eget, auctor massa. Nulla pretium leo sapien, id porttitor nisi pretium in. Aenean ornare est odio, ac interdum orci varius pulvinar. Etiam rhoncus scelerisque nibh eget ultrices. Integer finibus quis nunc ut euismod. Sed tristique vestibulum metus at fermentum. Aliquam tempus neque eget erat tincidunt, vitae pharetra nisl scelerisque.

    Cras gravida erat vitae lorem venenatis gravida. Aliquam lacinia consectetur neque, a facilisis enim consectetur in. Quisque a odio molestie, ultricies augue tempor, aliquet erat. Nunc imperdiet nisi vitae nunc vehicula accumsan. Sed pharetra consequat risus id fringilla. Phasellus convallis at nunc a lobortis. Nam gravida, ante eu fringilla placerat, eros lorem ullamcorper ante, vel vulputate velit sem vel enim. Quisque odio orci, vehicula ut justo congue, mollis consequat dui. Etiam eu nisi lorem.
    """


layout_lorem_ipsum :: proc(frontend: ^Frontend) {
    cs := &frontend.medit.config.theme.color_scheme
    if clay.UI()({id = clay.ID("lorem_ipsum"),
        layout = {
            sizing = {
                width = clay.SizingGrow({}),
                height = clay.SizingGrow({}),
            },
            padding = clay.PaddingAll(u16(frontend_scaled(frontend, 16))),
        },
    }) {
        clay.Text(LOREM_IPSUM, clay.TextConfig({
            fontId = u16(FontId.Ui),
            textColor = to_clay_color(cs.titlebar_text_fg),
        }))
    }
}
