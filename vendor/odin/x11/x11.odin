// Odin bindings for the Xlib and XInput2 symbols used to handle the custom titlebar.
// Names drop the C prefix: XQueryExtension -> x11.QueryExtension.
// The library is loaded at runtime: call `load` before using any function.
package x11

import "core:c"
import "core:dynlib"

// ---- Basic types ----------------------------------------------------------

Bool :: b32 // typedef int Bool
Time :: c.ulong
Window :: c.ulong

// Opaque handles
Display :: struct {}

// ---- Events ---------------------------------------------------------------

GENERIC_EVENT :: 35 // GenericEvent

// The XEvent of a GenericEvent. `data` is filled by the one who reads the event
GenericEventCookie :: struct {
    type:       c.int,
    serial:     c.ulong,
    send_event: Bool,
    display:    ^Display,
    extension:  c.int,
    evtype:     c.int,
    cookie:     c.uint,
    data:       rawptr,
}

// ---- XInput2 --------------------------------------------------------------

INPUT_EXTENSION_NAME :: "XInputExtension"

// Event types (evtype of a GenericEventCookie)
XI_BUTTON_PRESS :: 4

// XIDeviceEvent flags
XI_POINTER_EMULATED :: 1 << 16

// Leading fields of XIDeviceEvent, the ones that are bound. Only ever access it through a pointer:
// the actual event is larger.
XIDeviceEvent :: struct {
    type:       c.int,
    serial:     c.ulong,
    send_event: Bool,
    display:    ^Display,
    extension:  c.int,
    evtype:     c.int,
    time:       Time,
    deviceid:   c.int,
    sourceid:   c.int,
    detail:     c.int,
    root:       Window,
    event:      Window,
    child:      Window,
    root_x:     f64,
    root_y:     f64,
    event_x:    f64,
    event_y:    f64,
    flags:      c.int,
}

// ---- Functions ------------------------------------------------------------
// Resolved at runtime by `load`, so Xlib is an optional dependency.
// They are nil until `load` succeeds.

QueryExtension: proc "c" (
    display: ^Display, name: cstring, major_opcode, first_event, first_error: ^c.int,
) -> Bool
// Fills `mapping` with the logical button of each physical button, returns the number of buttons
GetPointerMapping: proc "c" (display: ^Display, mapping: [^]u8, count: c.int) -> c.int

// ---- Loading --------------------------------------------------------------

@(private)
LoadState :: enum {
    NotTried,
    Loaded,
    Failed,
}

@(private)
load_state: LoadState

// Loads the Xlib shared library and resolves all functions.
// Returns false if the library or any symbol is missing; the result is cached,
// and the library stays loaded for the lifetime of the process. Not thread-safe.
load :: proc() -> bool {
    if load_state != .NotTried do return load_state == .Loaded
    load_state = .Failed

    // The unversioned name only exists when the development package is installed
    library, loaded := dynlib.load_library("libX11.so.6")
    if !loaded {
        library, loaded = dynlib.load_library("libX11.so")
    }
    if !loaded do return false

    symbols := [?]struct {
        ptr:  ^rawptr,
        name: string,
    } {
        {(^rawptr)(&QueryExtension), "XQueryExtension"},
        {(^rawptr)(&GetPointerMapping), "XGetPointerMapping"},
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
