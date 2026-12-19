#+private
package gui

import "core:c"
import "core:fmt"
import "core:math"
import "core:reflect"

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
    display_scale:      f32,
    client_area:        ui.ClientAreaState,
    titlebar:           TitlebarState,
    render_commands:    clay.ClayArray(clay.RenderCommand),
    layout_metrics:     client.LayoutMetrics, // Scaled to the current display, in pixels
}

frontend_create :: proc(frontend: ^Frontend) -> (ok: bool) {
    defer if !ok do frontend_destroy(frontend)

    sdl.SetHint(sdl.HINT_MOUSE_FOCUS_CLICKTHROUGH, "1")

    sdl_ensure(sdl.Init({.VIDEO}), "SDL_Init") or_return

    window_flags := sdl.WindowFlags{
        .HIDDEN, .RESIZABLE, .BORDERLESS, .TRANSPARENT, .HIGH_PIXEL_DENSITY,
    }

    disable_borderless_window_on_wsl_with_x11(&window_flags)

    w, h := initial_window_size(&frontend.medit.config)
    frontend.window = sdl.CreateWindow("medit", w, h, window_flags)
    sdl_ensure(frontend.window != nil, "SDL_CreateWIndow") or_return

    frontend_update_scale(frontend)

    frontend.renderer = sdl.CreateRenderer(frontend.window, nil)
    sdl_ensure(frontend.renderer != nil, "SDL_CreateRenderer") or_return

    titlebar_init(frontend)

    frontend_clay_init(frontend)

    return true
}

// The configured window size, in pixels at 100% scale like the layout metrics, scaled to the display and in
// window coordinates. Computed before creating the window: window managers place a new window from its creation
// geometry, and may ignore a later move (e.g. WSLg).
// Window coordinates are pixels / pixel density, and the display scale is pixel density * content scale, so:
// config * display scale / pixel density = config * content scale, known before any window exists.
// Only done at startup: on later scale changes, Windows resizes the window itself (WM_DPICHANGED) and on
// Wayland/macOS its size in window coordinates already follows the scale.
@(private="file")
initial_window_size :: proc(config: ^client.Config) -> (w, h: c.int) {
    // A window created without a position is centered on the primary display
    display := sdl.GetPrimaryDisplay()
    scale := sdl.GetDisplayContentScale(display)
    if scale <= 0 do scale = 1
    w = c.int(math.round(f32(config.window_width) * scale))
    h = c.int(math.round(f32(config.window_height) * scale))

    // Keep the window within the screen, minus taskbars and docks, on small or highly scaled displays
    bounds: sdl.Rect
    if sdl.GetDisplayUsableBounds(display, &bounds) {
        w = min(w, bounds.w)
        h = min(h, bounds.h)
    }
    return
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

scale_layout_metrics :: proc(
    layout: client.LayoutMetrics,
    scale: f32,
) -> client.LayoutMetrics {
    scaled := layout
    for field in reflect.struct_fields_zipped(client.LayoutMetrics) {
        field_ptr := rawptr(uintptr(&scaled) + field.offset)
        switch field.type.id {
        case int: (^int)(field_ptr)^ = int(math.round(f32((^int)(field_ptr)^) * scale))
        case:     panic(fmt.tprintf("LayoutMetrics.%s: unsupported type %v", field.name, field.type.id))
        }
    }
    return scaled
}

frontend_update_scale :: proc(frontend: ^Frontend) -> (changed: bool) {
    scale := sdl.GetWindowDisplayScale(frontend.window)
    if scale <= 0 do scale = 1
    changed = scale != frontend.display_scale
    frontend.display_scale = scale
    frontend.layout_metrics = scale_layout_metrics(frontend.medit.config.theme.layout_metrics, scale)
    return
}

// Scales a length given in pixels at 100% scale, like the layout metrics
frontend_scale_length :: proc "contextless" (frontend: ^Frontend, length: int) -> int {
    return int(math.round(f32(length) * frontend.display_scale))
}

// Everything in the frontend is in pixels (ui.Point), like the layout and rendering. The OS reports positions in
// window coordinates, which differ from pixels when the pixel density isn't 1 (HiDPI on Wayland and macOS).
// Positions coming from the OS are wrapped in WindowPoint and converted right away: being a distinct type, a
// WindowPoint can't be compared with the layout by mistake. Mouse events are converted by frontend_dispatch_event.
WindowPoint :: distinct [2]f32

frontend_to_pixels :: proc "contextless" (frontend: ^Frontend, p: WindowPoint) -> ui.Point {
    x, y: f32
    sdl.RenderCoordinatesFromWindow(frontend.renderer, p.x, p.y, &x, &y)
    return {int(x), int(y)}
}

frontend_to_window :: proc "contextless" (frontend: ^Frontend, p: ui.Point) -> WindowPoint {
    w: WindowPoint
    sdl.RenderCoordinatesToWindow(frontend.renderer, f32(p.x), f32(p.y), &w.x, &w.y)
    return w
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
    sdl.ConvertEventToRenderCoordinates(frontend.renderer, event)

    #partial switch event.type {
    case .QUIT: frontend.medit.running = false
    case .WINDOW_RESIZED:
    case .WINDOW_DISPLAY_SCALE_CHANGED:
        if frontend_update_scale(frontend) do frontend_reload_fonts(frontend)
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
    frontend_update_layout_size(frontend)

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

// Gets the cursor position in pixels, relative to the window, and whether the pointer is over the window,
// titlebar included
frontend_get_mouse_state :: proc(frontend: ^Frontend) -> ui.MouseButtons {
    mouse_state := &frontend.client_area.mouse
    mouse_buttons: sdl.MouseButtonFlags

    when ODIN_OS == .Windows {
        // The hit test makes the titlebar a non-client area: SDL's mouse state and focus aren't updated
        // over it, so the global state is used and compared against the window rect.
        // Window and screen coordinates are pixels on Windows.
        gx, gy: c.float
        mouse_buttons = sdl.GetGlobalMouseState(&gx, &gy)
        wx, wy, ww, wh: c.int
        sdl.GetWindowPosition(frontend.window, &wx, &wy)
        sdl.GetWindowSize(frontend.window, &ww, &wh)
        global_pos := ui.Point{int(gx), int(gy)}
        mouse_state.cursor_pos = global_pos - ui.Point{int(wx), int(wy)}
        mouse_state.is_inside_window = ui.contains(ui.rect(int(wx), int(wy), int(ww), int(wh)), global_pos)
    } else {
        // The hit test leaves the titlebar in the client area: SDL's mouse state and focus are up to date.
        // The global state isn't used: on X11 SDL caches it and it can still be inside the window when the
        // leave event arrives, and on Wayland there is no global position.
        x, y: c.float
        mouse_buttons = sdl.GetMouseState(&x, &y)
        mouse_state.cursor_pos = frontend_to_pixels(frontend, WindowPoint{x, y})
        mouse_state.is_inside_window = sdl.GetMouseFocus() == frontend.window
    }

    return sdl_to_ui_mouse_buttons(mouse_buttons)
}

frontend_update_layout_size :: proc(frontend: ^Frontend) {
    w, h: c.int
    sdl.GetWindowSizeInPixels(frontend.window, &w, &h)
    clay.SetLayoutDimensions({c.float(w), c.float(h)})
}

frontend_update_mouse_state :: proc(frontend: ^Frontend) {
    buttons := frontend_get_mouse_state(frontend)
    ui.mouse_state_update(&frontend.client_area.mouse, buttons)
    // Use the pixel center instead of the corner to avoid having the cursor hovering multiple pixels
    pointer_pos := ui.to_clay_vector2(frontend.client_area.mouse.cursor_pos) + {0.5, 0.5}
    // Once the pointer left the window, SDL keeps reporting its last position inside it: move Clay's pointer
    // away so that nothing stays hovered
    if !frontend.client_area.mouse.is_inside_window do pointer_pos = {-1, -1}
    clay.SetPointerState(
        position = pointer_pos,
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
    lm := &frontend.layout_metrics
    cs := &frontend.medit.config.theme.color_scheme

    borders := clay.BorderElementConfig{}
    corners := clay.CornerRadius{}
    if frontend_must_decorate_frame(frontend) {
        borders = {
            color = to_clay_color(cs.window_outline),
            // 1px for scale <200%, 2px for scale >=200%
            width = clay.BorderOutside(u16(max(1, math.floor(frontend.display_scale)))),
        }
        corners = clay.CornerRadiusAll(c.float(lm.window_corner_radius))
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
            padding = clay.PaddingAll(u16(math.round(16 * frontend.display_scale))),
        },
    }) {
        clay.Text(LOREM_IPSUM, clay.TextConfig({
            fontId = u16(FontId.Ui),
            textColor = to_clay_color(cs.titlebar_text_fg),
        }))
    }
}
