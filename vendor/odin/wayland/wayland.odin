// Odin bindings for the libwayland-client symbols used to handle the custom titlebar,
// with the few protocol requests, events and listeners (version 1) needed on top of them.
// Names drop the C prefix: wl_proxy_destroy -> wayland.proxy_destroy,
// wl_registry_listener -> wayland.RegistryListener, WL_SEAT_CAPABILITY_POINTER -> wayland.SEAT_CAPABILITY_POINTER.
// Requests are sent with `proxy_marshal_array_flags` and the opcodes below.
// The library is loaded at runtime: call `load` before using any function.
package wayland

import "core:dynlib"

// ---- Basic types ----------------------------------------------------------

Fixed :: i32 // wl_fixed_t: 24.8 signed fixed point

// Opaque handles. Every protocol object (wl_display, wl_registry, wl_seat, ...) is a Proxy
Proxy :: struct {}
EventQueue :: struct {}

Interface :: struct {
    name:         cstring,
    version:      i32,
    method_count: i32,
    methods:      rawptr,
    event_count:  i32,
    events:       rawptr,
}

// Argument of a request. A new_id is passed as `o = nil` and returned by the marshal function
Argument :: struct #raw_union {
    i: i32,
    u: u32,
    f: Fixed,
    s: cstring,
    o: ^Proxy,
    n: u32,
    a: rawptr,
    h: i32,
}

MARSHAL_FLAG_DESTROY :: 1 << 0

// ---- Protocol: wayland.xml ------------------------------------------------

// Request opcodes
DISPLAY_GET_REGISTRY :: 1
REGISTRY_BIND        :: 0
SEAT_GET_POINTER     :: 0

SEAT_CAPABILITY_POINTER :: 1

POINTER_BUTTON_STATE_PRESSED :: 1

RegistryListener :: struct {
    global:        proc "c" (data: rawptr, registry: ^Proxy, name: u32, interface: cstring, version: u32),
    global_remove: proc "c" (data: rawptr, registry: ^Proxy, name: u32),
}

// wl_seat version 1
SeatListener :: struct {
    capabilities: proc "c" (data: rawptr, seat: ^Proxy, capabilities: u32),
}

// wl_pointer version 1
PointerListener :: struct {
    enter:  proc "c" (data: rawptr, pointer: ^Proxy, serial: u32, surface: ^Proxy, x, y: Fixed),
    leave:  proc "c" (data: rawptr, pointer: ^Proxy, serial: u32, surface: ^Proxy),
    motion: proc "c" (data: rawptr, pointer: ^Proxy, time: u32, x, y: Fixed),
    button: proc "c" (data: rawptr, pointer: ^Proxy, serial, time, button, state: u32),
    axis:   proc "c" (data: rawptr, pointer: ^Proxy, time, axis: u32, value: Fixed),
}

// ---- Protocol: xdg-shell.xml ----------------------------------------------
// Its interfaces aren't part of libwayland-client: requests that don't create an object are sent with a nil interface

XDG_TOPLEVEL_MOVE :: 5

// ---- Functions ------------------------------------------------------------
// Resolved at runtime by `load`, so libwayland-client is an optional dependency.
// They are nil until `load` succeeds.

display_create_queue: proc "c" (display: ^Proxy) -> ^EventQueue
display_roundtrip_queue: proc "c" (display: ^Proxy, queue: ^EventQueue) -> i32
display_flush: proc "c" (display: ^Proxy) -> i32
event_queue_destroy: proc "c" (queue: ^EventQueue)

proxy_create_wrapper: proc "c" (proxy: ^Proxy) -> ^Proxy
proxy_wrapper_destroy: proc "c" (wrapper: ^Proxy)
// queue == nil means the default queue
proxy_set_queue: proc "c" (proxy: ^Proxy, queue: ^EventQueue)
// The listener must outlive the proxy
proxy_add_listener: proc "c" (proxy: ^Proxy, listener: rawptr, data: rawptr) -> i32
proxy_get_version: proc "c" (proxy: ^Proxy) -> u32
proxy_destroy: proc "c" (proxy: ^Proxy)
// Sends a request. Returns the created object when `interface` is not nil
proxy_marshal_array_flags: proc "c" (
    proxy: ^Proxy, opcode: u32, interface: ^Interface, version: u32, flags: u32, args: [^]Argument,
) -> ^Proxy

// Interfaces of the core protocol objects created through these bindings
registry_interface: ^Interface
seat_interface: ^Interface
pointer_interface: ^Interface

// ---- Loading --------------------------------------------------------------

@(private)
LoadState :: enum {
    NotTried,
    Loaded,
    Failed,
}

@(private)
load_state: LoadState

// Loads the libwayland-client shared library and resolves all functions.
// Returns false if the library or any symbol is missing; the result is cached,
// and the library stays loaded for the lifetime of the process. Not thread-safe.
load :: proc() -> bool {
    if load_state != .NotTried do return load_state == .Loaded
    load_state = .Failed

    // The unversioned name only exists when the development package is installed
    library, loaded := dynlib.load_library("libwayland-client.so.0")
    if !loaded {
        library, loaded = dynlib.load_library("libwayland-client.so")
    }
    if !loaded do return false

    symbols := [?]struct {
        ptr:  ^rawptr,
        name: string,
    } {
        {(^rawptr)(&display_create_queue), "wl_display_create_queue"},
        {(^rawptr)(&display_roundtrip_queue), "wl_display_roundtrip_queue"},
        {(^rawptr)(&display_flush), "wl_display_flush"},
        {(^rawptr)(&event_queue_destroy), "wl_event_queue_destroy"},
        {(^rawptr)(&proxy_create_wrapper), "wl_proxy_create_wrapper"},
        {(^rawptr)(&proxy_wrapper_destroy), "wl_proxy_wrapper_destroy"},
        {(^rawptr)(&proxy_set_queue), "wl_proxy_set_queue"},
        {(^rawptr)(&proxy_add_listener), "wl_proxy_add_listener"},
        {(^rawptr)(&proxy_get_version), "wl_proxy_get_version"},
        {(^rawptr)(&proxy_destroy), "wl_proxy_destroy"},
        {(^rawptr)(&proxy_marshal_array_flags), "wl_proxy_marshal_array_flags"},
        {(^rawptr)(&registry_interface), "wl_registry_interface"},
        {(^rawptr)(&seat_interface), "wl_seat_interface"},
        {(^rawptr)(&pointer_interface), "wl_pointer_interface"},
    }
    for symbol in symbols {
        address, found := dynlib.symbol_address(library, symbol.name)
        if !found {
            for s in symbols do s.ptr^ = nil
            dynlib.unload_library(library)
            return false
        }
        symbol.ptr^ = address
    }

    load_state = .Loaded
    return true
}
