package gui

// No subpixel rasterizer: glyphs are rendered with grayscale antialiasing by FreeType

_system_subpixel_params :: proc() -> (params: SubpixelParams, ok: bool) {
    return
}

_subpixel_face_create :: proc(path: string, face_index: int, size_px: f32) -> (handle: rawptr, ok: bool) {
    return
}

_subpixel_face_destroy :: proc(handle: rawptr) {}

_subpixel_glyph_index :: proc(handle: rawptr, codepoint: rune) -> u32 {
    return 0
}

_subpixel_rasterize :: proc(
    handle:      rawptr,
    glyph_index: u32,
    allocator := context.allocator,
) -> (
    rgb:       []u8,
    w, h:      i32,
    left, top: i32,
    ok:        bool,
) {
    return
}
