#+private
package gui

import "core:c"
import "core:fmt"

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
    window_dimensions:  ui.Rect,
    client_area:        ui.ClientAreaState,
    titlebar:           TitlebarState,
    render_commands:    clay.ClayArray(clay.RenderCommand),
}

frontend_create :: proc(frontend: ^Frontend) -> (ok: bool) {
    defer if !ok do frontend_destroy(frontend)

    sdl_ensure(sdl.Init({.VIDEO}), "SDL_Init") or_return

    window_flags := sdl.WindowFlags{.HIDDEN, .RESIZABLE, .BORDERLESS, .TRANSPARENT}

    disable_borderless_window_on_wsl_with_x11(&window_flags)

    frontend.window = sdl.CreateWindow(
        "medit",
        c.int(frontend.medit.config.window_width),
        c.int(frontend.medit.config.window_height),
        window_flags,
    )
    sdl_ensure(frontend.window != nil, "SDL_CreateWIndow") or_return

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

    mouse_state.cursor_pos.x = int(gx - c.float(w.pos.x))
    mouse_state.cursor_pos.y = int(gy - c.float(w.pos.y))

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
    clay.SetLayoutDimensions(ui.to_clay_dimensions(frontend.window_dimensions.size))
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
    ls := &frontend.medit.config.theme.layout_settings
    cs := &frontend.medit.config.theme.color_scheme

    borders := clay.BorderElementConfig{}
    corners := clay.CornerRadius{}
    if frontend_must_decorate_frame(frontend) {
        borders = {
            color = to_clay_color(cs.window_outline),
            width = clay.BorderOutside(1),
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
            }
        }
    }) {
        layout_titlebar(frontend)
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
