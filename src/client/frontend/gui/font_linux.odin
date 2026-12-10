package gui

import "core:path/filepath"
import "core:strings"

_system_font_path :: proc(
    name:  string,
    allocator := context.allocator,
) -> (
    path:  string,
    found: bool
) {
    return "", false
}
