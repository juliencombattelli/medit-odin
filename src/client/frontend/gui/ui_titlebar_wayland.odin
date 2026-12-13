#+build linux
package gui

import sdl "vendor:sdl3"

import wl "ext:wayland"

// Wayland: SDL moves the window on a press in the drag area and doesn't report the press, so a double-click can't
// be seen. Instead the drag area is reported as a regular area (see titlebar_hit_test), and the application asks
// the compositor to move the window once the pointer is dragged (xdg_toplevel.move). That request needs the serial
// of the button press, which SDL doesn't expose: a wl_pointer of our own, on SDL's connection, records it.

// Version 1 of wl_seat and wl_pointer is enough, and keeps the listeners short
@(private="file") SEAT_VERSION :: 1

@(private="file")
wayland: struct {
    display:      ^wl.Proxy,
    seat:         ^wl.Proxy,
    pointer:      ^wl.Proxy,
    press_serial: u32,
}

titlebar_wayland_init :: proc(frontend: ^Frontend) -> bool {
    if !wl.load() do return false

    props := sdl.GetWindowProperties(frontend.window)
    wayland.display = cast(^wl.Proxy)sdl.GetPointerProperty(props, sdl.PROP_WINDOW_WAYLAND_DISPLAY_POINTER, nil)
    if wayland.display == nil do return false

    // Find the seat on a queue of our own, so the roundtrip doesn't dispatch SDL's events
    queue := wl.display_create_queue(wayland.display)
    defer wl.event_queue_destroy(queue)
    display := wl.proxy_create_wrapper(wayland.display)
    defer wl.proxy_wrapper_destroy(display)
    wl.proxy_set_queue(display, queue)

    args := [?]wl.Argument{{o = nil}}
    registry := wl.proxy_marshal_array_flags(display, wl.DISPLAY_GET_REGISTRY, wl.registry_interface,
        wl.proxy_get_version(display), 0, raw_data(args[:]))
    defer wl.proxy_destroy(registry)
    wl.proxy_add_listener(registry, &registry_listener, nil)
    wl.display_roundtrip_queue(wayland.display, queue)

    if wayland.seat == nil {
        titlebar_wayland_deinit()
        return false
    }
    return true
}

titlebar_wayland_deinit :: proc() {
    if wayland.pointer != nil do wl.proxy_destroy(wayland.pointer)
    if wayland.seat != nil do wl.proxy_destroy(wayland.seat)
    wayland = {}
}

titlebar_wayland_begin_move :: proc(frontend: ^Frontend) {
    props := sdl.GetWindowProperties(frontend.window)
    toplevel := cast(^wl.Proxy)sdl.GetPointerProperty(props, sdl.PROP_WINDOW_WAYLAND_XDG_TOPLEVEL_POINTER, nil)
    if toplevel == nil || wayland.pointer == nil do return

    args := [?]wl.Argument{{o = wayland.seat}, {u = wayland.press_serial}}
    wl.proxy_marshal_array_flags(toplevel, wl.XDG_TOPLEVEL_MOVE, nil, wl.proxy_get_version(toplevel), 0,
        raw_data(args[:]))
    wl.display_flush(wayland.display)
}

@(private="file")
registry_listener := wl.RegistryListener{
    global = proc "c" (data: rawptr, registry: ^wl.Proxy, name: u32, interface: cstring, version: u32) {
        if wayland.seat != nil || interface != wl.seat_interface.name do return
        args := [?]wl.Argument{{u = name}, {s = wl.seat_interface.name}, {u = SEAT_VERSION}, {o = nil}}
        wayland.seat = wl.proxy_marshal_array_flags(registry, wl.REGISTRY_BIND, wl.seat_interface, SEAT_VERSION, 0,
            raw_data(args[:]))
        // From now on, the events of the seat and its pointer are dispatched by SDL along with its own
        wl.proxy_set_queue(wayland.seat, nil)
        wl.proxy_add_listener(wayland.seat, &seat_listener, nil)
    },
    global_remove = proc "c" (data: rawptr, registry: ^wl.Proxy, name: u32) {},
}

@(private="file")
seat_listener := wl.SeatListener{
    capabilities = proc "c" (data: rawptr, seat: ^wl.Proxy, capabilities: u32) {
        if wayland.pointer != nil || capabilities & wl.SEAT_CAPABILITY_POINTER == 0 do return
        args := [?]wl.Argument{{o = nil}}
        wayland.pointer = wl.proxy_marshal_array_flags(seat, wl.SEAT_GET_POINTER, wl.pointer_interface, SEAT_VERSION,
            0, raw_data(args[:]))
        wl.proxy_add_listener(wayland.pointer, &pointer_listener, nil)
    },
}

@(private="file")
pointer_listener := wl.PointerListener{
    enter  = proc "c" (data: rawptr, pointer: ^wl.Proxy, serial: u32, surface: ^wl.Proxy, x, y: wl.Fixed) {},
    leave  = proc "c" (data: rawptr, pointer: ^wl.Proxy, serial: u32, surface: ^wl.Proxy) {},
    motion = proc "c" (data: rawptr, pointer: ^wl.Proxy, time: u32, x, y: wl.Fixed) {},
    button = proc "c" (data: rawptr, pointer: ^wl.Proxy, serial, time, button, state: u32) {
        if state == wl.POINTER_BUTTON_STATE_PRESSED do wayland.press_serial = serial
    },
    axis   = proc "c" (data: rawptr, pointer: ^wl.Proxy, time, axis: u32, value: wl.Fixed) {},
}
