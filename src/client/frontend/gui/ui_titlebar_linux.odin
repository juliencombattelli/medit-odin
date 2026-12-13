package gui

// Custom titlebar, Linux implementation (X11 and Wayland).
//
// The window is borderless and our titlebar is drawn in the client area. SDL_SetWindowHitTest tells SDL
// which areas move or resize the window, and SDL asks the window manager or compositor to do it. This is
// the only way to move a window on Wayland, where a client can't position its own window.
//
// Why SDL's own feature isn't enough: its hit test only covers moving and resizing. Double-clicking the
// titlebar to maximize/restore isn't supported, and implementing it on top of the hit test is awkward:
// - Once a press is reported as DRAGGABLE, the window manager takes over the pointer and the application
//   never receives the click, so the clicks of a double-click have to be detected from the hit test itself.
//   SDL sends WINDOW_HIT_TEST on X11 but not on Wayland, where the pointer leaving the window (taken by
//   the compositor for the move) is used instead.
// - The second click must not start a move: on X11 the window manager then keeps the pointer grabbed once
//   maximized, and on Wayland restoring during a move places the window under the pointer instead of where
//   it was before maximizing. So the hit test reports NORMAL while a double-click is possible, and the
//   second click arrives as a regular button press.
//
// The caption buttons are hit tested as NORMAL areas: their clicks are regular button presses, handled
// by titlebar_update.

import "core:c"

import sdl "vendor:sdl3"

import "medit:client/ui"

TitlebarPlatformState :: struct {
    last_hit_test:       sdl.HitTestResult,
    last_hit_pos:        ui.Point,
    last_drag_press_ns:  u64,
    last_drag_press_pos: ui.Point,
    is_wayland:          bool,
}

titlebar_platform_init :: proc(frontend: ^Frontend) {
    frontend.titlebar.is_wayland = string(sdl.GetCurrentVideoDriver()) == "wayland"
    sdl.SetWindowHitTest(frontend.window, handle_sdl_window_hit_test, frontend)
}

@(private="file")
DOUBLE_CLICK_NS    :: 500 * 1_000_000 // SDL's default double-click time
@(private="file")
DOUBLE_CLICK_RADIUS :: 4
// A pointer leaving the window further than this from its edges didn't cross an edge: the compositor took it
@(private="file")
POINTER_LEAVE_EDGE_MARGIN :: 4

titlebar_platform_handle_event :: proc(frontend: ^Frontend, event: ^sdl.Event) {
    #partial switch event.type {
    case .WINDOW_HIT_TEST:
        titlebar_on_hit_test_event(frontend, event.window.timestamp)
    case .WINDOW_MOUSE_LEAVE:
        if frontend.titlebar.is_wayland {
            titlebar_on_pointer_leave(frontend, event.window.timestamp)
        }
    case .MOUSE_BUTTON_DOWN:
        titlebar_on_mouse_button_down(frontend, &event.button)
    }
}

// Whether a press at `pos`/`timestamp_ns` would be the second click of a titlebar double-click
@(private="file")
titlebar_is_double_click :: proc "contextless" (t: ^TitlebarState, timestamp_ns: u64, pos: ui.Point) -> bool {
    return t.last_drag_press_ns != 0 &&
        timestamp_ns - t.last_drag_press_ns < DOUBLE_CLICK_NS &&
        abs(pos.x - t.last_drag_press_pos.x) <= DOUBLE_CLICK_RADIUS &&
        abs(pos.y - t.last_drag_press_pos.y) <= DOUBLE_CLICK_RADIUS
}

// Whether `pos` is in the titlebar but not on an interactive element
@(private="file")
titlebar_is_drag_area :: proc "contextless" (frontend: ^Frontend, pos: ui.Point) -> bool {
    if pos.y >= frontend.medit.config.theme.layout_settings.titlebar_height do return false
    _, is_region := titlebar_region_at(&frontend.titlebar, pos)
    return !is_region
}

@(private="file")
titlebar_on_hit_test_event :: proc(frontend: ^Frontend, timestamp_ns: u64) {
    t := &frontend.titlebar
    if t.last_hit_test != .DRAGGABLE {
        t.last_drag_press_ns = 0 // a resize press breaks the sequence
        return
    }
    // Only the first click of a double-click is recorded here: the second one arrives as a regular
    // button press (see titlebar_on_mouse_button_down). On X11 SDL sends this event twice per click,
    // which is harmless as it is only recorded.
    t.last_drag_press_ns = timestamp_ns
    t.last_drag_press_pos = t.last_hit_pos
}

// Titlebar presses that reach the application:
// - Left, in the drag area: second click of a titlebar double-click, delivered as a regular button press
//   because the hit test reported NORMAL for it.
// - Right, anywhere in the titlebar (buttons and menus included, like native titlebars): shows the window
//   manager's window menu. The hit test only applies to the left button, so the compositor doesn't take
//   this press. It is shown on press, like native titlebars, and while the press is the latest input
//   event, as Wayland requires.
@(private="file")
titlebar_on_mouse_button_down :: proc(frontend: ^Frontend, event: ^sdl.MouseButtonEvent) {
    pos := ui.Point{int(event.x), int(event.y)}
    t := &frontend.titlebar
    switch event.button {
    case sdl.BUTTON_LEFT:
        if !titlebar_is_drag_area(frontend, pos) do return
        if titlebar_is_double_click(t, event.timestamp, pos) {
            titlebar_toggle_maximize(frontend)
        }
    case sdl.BUTTON_RIGHT:
        if pos.y >= frontend.medit.config.theme.layout_settings.titlebar_height do return
        sdl.ShowWindowSystemMenu(frontend.window, c.int(pos.x), c.int(pos.y))
    case:
        return
    }
    t.last_drag_press_ns = 0
}

// Wayland: no hit test event is sent, but the compositor taking the pointer for a move makes it leave the window
@(private="file")
titlebar_on_pointer_leave :: proc(frontend: ^Frontend, timestamp_ns: u64) {
    t := &frontend.titlebar
    size := frontend.window_dimensions.size
    p := t.last_hit_pos
    m := POINTER_LEAVE_EDGE_MARGIN
    if p.x > m && p.y > m && p.x < size.x - m && p.y < size.y - m {
        titlebar_on_hit_test_event(frontend, timestamp_ns) // already checks for DRAGGABLE
    }
}

@(private="file")
handle_sdl_window_hit_test :: proc "c" (
    window: ^sdl.Window,
    _area: ^sdl.Point,
    _data: rawptr
) -> sdl.HitTestResult {
    frontend := cast(^Frontend)_data
    theme := &frontend.medit.config.theme
    area := ui.Point{int(_area.x), int(_area.y)}
    window_flags := sdl.GetWindowFlags(window)

    if .FULLSCREEN in window_flags do return .NORMAL

    w, h: c.int
    sdl.GetWindowSize(window, &w, &h)

    width := int(w)
    height := int(h)

    at_left      := area.x < theme.layout_settings.window_resize_border
    at_right     := area.x > width - theme.layout_settings.window_resize_border
    at_top       := area.y < theme.layout_settings.titlebar_height / 4
    at_bottom    := area.y > height - theme.layout_settings.window_resize_border

    hit_test := sdl.HitTestResult.NORMAL

    if .MAXIMIZED not_in window_flags {
        if (at_top) {
            if (at_left) {
                hit_test = .RESIZE_TOPLEFT
            } else if (at_right) {
                hit_test = .RESIZE_TOPRIGHT
            } else {
                hit_test = .RESIZE_TOP
            }
        } else if (at_bottom) {
            if (at_left) {
                hit_test = .RESIZE_BOTTOMLEFT
            } else if (at_right) {
                hit_test = .RESIZE_BOTTOMRIGHT
            } else {
                hit_test = .RESIZE_BOTTOM
            }
        } else if (at_left) {
            hit_test = .RESIZE_LEFT
        } else if (at_right) {
            hit_test = .RESIZE_RIGHT
        }
    }

    if titlebar_is_drag_area(frontend, area) {
        hit_test = .DRAGGABLE
        // Report NORMAL while a double-click is possible, so the second click doesn't start a move:
        // - X11: a WM move started by it keeps the pointer grabbed once maximized.
        // - Wayland: a restore during a move makes the compositor place the window under the pointer
        //   instead of where it was before maximizing.
        // SDL reuses this result on press, and the click then arrives as a regular button press.
        if titlebar_is_double_click(&frontend.titlebar, sdl.GetTicksNS(), area) {
            hit_test = .NORMAL
        }
    }

    frontend.titlebar.last_hit_test = hit_test
    frontend.titlebar.last_hit_pos = area

    return hit_test
}
