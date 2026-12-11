package gui

import "core:fmt"
import "core:math/linalg"
import "core:os"

import sdl "vendor:sdl3"

import "ext:clay"

import "medit:client/ui"
import "medit:util"

to_clay_color :: #force_inline proc "contextless" (
    color: ui.Color,
) -> clay.Color {
    return linalg.array_cast(color, f32)
}

sdl_ensure :: proc(
    result:     bool,
    call:       string,
    location := #caller_location,
) -> bool {
    if !result {
        file := util.relative_location(location)
        error := sdl.GetError() if len(sdl.GetError()) > 0 else "<no details>"
        fmt.eprintfln(
            "%s:%d: Error: %s failed: %s",
            file,
            location.line,
            call,
            error,
        )
    }
    return result
}

@(rodata, private="file")
SDL_TO_UI_MOUSE_BUTTON := [sdl.MouseButtonFlag]ui.MouseButtonKind{
    .LEFT   = .Left,
    .MIDDLE = .Middle,
    .RIGHT  = .Right,
    .X1     = .Side1,
    .X2     = .Side2,
}

sdl_to_ui_mouse_buttons :: proc(flags: sdl.MouseButtonFlags) -> (buttons: ui.MouseButtons) {
    for flag in flags do buttons += {SDL_TO_UI_MOUSE_BUTTON[flag]}
    return
}
