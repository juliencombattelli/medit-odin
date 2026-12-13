package gui

import "core:c"

import sdl "vendor:sdl3"

import "medit:client/ui"

// On Linux the titlebar relies on SDL's hit test. Each windowing system needs its own help to handle
// double-click on the drag area, see ui_titlebar_x11.odin and ui_titlebar_wayland.odin.
@(private="file")
LinuxTitlebarBackend :: enum {
    None, // the drag area is left to SDL: moving the window works, double-click doesn't
    X11,
    Wayland,
}

@(private="file")
backend: LinuxTitlebarBackend

titlebar_linux_init :: proc(frontend: ^Frontend) {
    switch string(sdl.GetCurrentVideoDriver()) {
    case "x11":     if titlebar_x11_init(frontend) do backend = .X11
    case "wayland": if titlebar_wayland_init(frontend) do backend = .Wayland
    }
    sdl.SetWindowHitTest(frontend.window, handle_sdl_window_hit_test, frontend)
}

titlebar_linux_deinit :: proc() {
    switch backend {
    case .None:
    case .X11:     titlebar_x11_deinit()
    case .Wayland: titlebar_wayland_deinit()
    }
    backend = .None
}

titlebar_linux_begin_move :: proc(frontend: ^Frontend) {
    // Only Wayland delivers presses in the drag area to the application, see titlebar_hit_test
    if backend == .Wayland do titlebar_wayland_begin_move(frontend)
}

titlebar_hit_test :: proc "contextless" (frontend: ^Frontend, pos: ui.Point) -> sdl.HitTestResult {
    window_flags := sdl.GetWindowFlags(frontend.window)
    if .FULLSCREEN in window_flags do return .NORMAL

    if .MAXIMIZED not_in window_flags {
        layout := &frontend.medit.config.theme.layout_settings
        w, h: c.int
        sdl.GetWindowSize(frontend.window, &w, &h)

        at_left   := pos.x < layout.window_resize_border
        at_right  := pos.x > int(w) - layout.window_resize_border
        at_top    := pos.y < layout.titlebar_height / 4
        at_bottom := pos.y > int(h) - layout.window_resize_border

        switch {
        case at_top && at_left:     return .RESIZE_TOPLEFT
        case at_top && at_right:    return .RESIZE_TOPRIGHT
        case at_top:                return .RESIZE_TOP
        case at_bottom && at_left:  return .RESIZE_BOTTOMLEFT
        case at_bottom && at_right: return .RESIZE_BOTTOMRIGHT
        case at_bottom:             return .RESIZE_BOTTOM
        case at_left:               return .RESIZE_LEFT
        case at_right:              return .RESIZE_RIGHT
        }
    }

    if titlebar_is_drag_area(frontend, pos) {
        // SDL starts the window move on press and keeps the press to itself. On X11 an event hook sees the
        // press first. Wayland has no such hook, so the press is delivered to the application instead, which
        // starts the move itself once the pointer is dragged (see titlebar_handle_event).
        return backend == .Wayland ? .NORMAL : .DRAGGABLE
    }

    return .NORMAL
}

@(private="file")
handle_sdl_window_hit_test :: proc "c" (
    window: ^sdl.Window,
    area:   ^sdl.Point,
    data:   rawptr,
) -> sdl.HitTestResult {
    return titlebar_hit_test(cast(^Frontend)data, {int(area.x), int(area.y)})
}
