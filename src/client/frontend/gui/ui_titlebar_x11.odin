#+build linux
package gui

import "core:c"

import sdl "vendor:sdl3"

import "ext:x11"

import "medit:client/ui"

// X11: SDL moves the window on a press in the drag area by handing the pointer over to the window manager
// (_NET_WM_MOVERESIZE), and doesn't report the press. Maximizing the window while the window manager moves it
// leaves the window manager holding the pointer grab, and the window stops receiving input. So an X11 event hook
// looks at presses before SDL does, and takes the second press of a double-click away from SDL to maximize instead.

@(private="file") DOUBLE_CLICK_MS     :: 500 // SDL's default double-click time
@(private="file") DOUBLE_CLICK_RADIUS :: 4

@(private="file")
state: struct {
    display:   ^x11.Display,
    xi_opcode: c.int,

    // Last left press in the drag area
    has_last_press:       bool,
    last_press_time:      u32,
    last_press_pos:       ui.Point,
    last_press_swallowed: bool,
}

titlebar_x11_init :: proc(frontend: ^Frontend) -> bool {
    if !x11.load() do return false

    props := sdl.GetWindowProperties(frontend.window)
    display := cast(^x11.Display)sdl.GetPointerProperty(props, sdl.PROP_WINDOW_X11_DISPLAY_POINTER, nil)
    if display == nil do return false
    xi_opcode, first_event, first_error: c.int
    if !x11.QueryExtension(display, x11.INPUT_EXTENSION_NAME, &xi_opcode, &first_event, &first_error) do return false

    state = {display = display, xi_opcode = xi_opcode}
    sdl.SetX11EventHook(x11_event_hook, frontend)
    return true
}

titlebar_x11_deinit :: proc() {
    sdl.SetX11EventHook(nil, nil)
    state = {}
}

// Returns false to hide the event from SDL
@(private="file")
x11_event_hook :: proc "c" (userdata: rawptr, xevent: rawptr) -> bool {
    // SDL reads mouse buttons through XInput2
    cookie := cast(^x11.GenericEventCookie)xevent
    if cookie.type != x11.GENERIC_EVENT || cookie.extension != state.xi_opcode do return true
    if cookie.evtype != x11.XI_BUTTON_PRESS do return true
    event := cast(^x11.XIDeviceEvent)cookie.data
    if event == nil || event.flags & x11.XI_POINTER_EMULATED != 0 do return true

    // SDL receives each press twice, from the master and from the slave device: answer the same for both
    time := u32(event.time)
    if state.has_last_press && time == state.last_press_time do return !state.last_press_swallowed

    frontend := cast(^Frontend)userdata
    pos := ui.Point{int(event.event_x), int(event.event_y)}
    if titlebar_hit_test(frontend, pos) != .DRAGGABLE || x11_logical_button(event) != 1 do return true

    is_double := state.has_last_press && !state.last_press_swallowed &&
        time - state.last_press_time < DOUBLE_CLICK_MS &&
        abs(pos.x - state.last_press_pos.x) <= DOUBLE_CLICK_RADIUS &&
        abs(pos.y - state.last_press_pos.y) <= DOUBLE_CLICK_RADIUS
    state.has_last_press = true
    state.last_press_time = time
    state.last_press_pos = pos
    state.last_press_swallowed = is_double // also makes a triple-click start over

    if is_double do titlebar_toggle_maximize(frontend)
    return !is_double
}

@(private="file")
x11_logical_button :: proc "contextless" (event: ^x11.XIDeviceEvent) -> int {
    // Master devices report buttons with the user's mapping (e.g. left-handed) applied, slave devices don't
    is_master := event.deviceid != event.sourceid
    if is_master do return int(event.detail)
    mapping: [256]u8
    count := x11.GetPointerMapping(state.display, raw_data(mapping[:]), len(mapping))
    if event.detail < 1 || event.detail > count do return int(event.detail)
    return int(mapping[event.detail - 1])
}
