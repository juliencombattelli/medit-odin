package gui

import "core:c"
import "core:fmt"
import "core:os"
import "core:strings"

import sdl "vendor:sdl3"
import sdl_ttf "vendor:sdl3/ttf"

import "ext:clay"

FontId :: enum {
    Ui,
    Editor,
}

font_id_to_string :: proc(font_id: FontId) -> string {
    s: string
    switch font_id {
    case .Ui:
        s = "UI"
    case .Editor:
        s = "editor"
    }
    return s
}

Font :: struct {
    props:                 sdl.PropertiesID,
    main:                  ^sdl_ttf.Font,
    emoji:                 ^sdl_ttf.Font,
    size:                  int,
    line_spacing:          int,
    default_cursor_width:  int,
    line_centering_offset: int,
}

frontend_ttf_setup :: proc(frontend: ^Frontend) -> (ok: bool) {
    defer if !ok do frontend_ttf_teardown(frontend)

    sdl_ensure(sdl_ttf.Init(), "TTF_Init") or_return

    frontend.text_engine = text_engine_create(frontend.renderer)

    for font_id, index in FontId {
        frontend_load_font(frontend, font_id)
    }
    return true
}

frontend_ttf_teardown :: proc(frontend: ^Frontend) {
    for font_id, index in FontId {
        frontend_unload_font(frontend, font_id)
    }

    text_engine_destroy(frontend.text_engine)
    frontend.text_engine = nil

    sdl_ttf.Quit()
}

PROP_NAME :: sdl_ttf.PROP_FONT_CREATE_FILENAME_STRING
PROP_SIZE :: sdl_ttf.PROP_FONT_CREATE_SIZE_FLOAT
PROP_HDPI :: sdl_ttf.PROP_FONT_CREATE_HORIZONTAL_DPI_NUMBER
PROP_VDPI :: sdl_ttf.PROP_FONT_CREATE_VERTICAL_DPI_NUMBER
PROP_FACE :: sdl_ttf.PROP_FONT_CREATE_FACE_NUMBER

// At 72 DPI using SDL3, font sizes in points equal pixels: config font sizes are in pixels.
DEFAULT_FONT_HDPI :: 72
DEFAULT_FONT_VDPI :: DEFAULT_FONT_HDPI

FALLBACK_UI_FONT_PATH :: "asset/font/OpenSans-Regular.ttf"
FALLBACK_EDITOR_FONT_PATH :: "asset/font/Consola.ttf"

font_settings :: proc(
    frontend:  ^Frontend,
    font_id:   FontId,
) -> (
    font_size:          f32,
    font_name:          string,
    font_path:          string,
    fallback_font_path: string,
    hinting:            sdl_ttf.Hinting,
) {
    switch font_id {
    case .Ui:
        font_size = frontend.medit.config.ui_font_size
        font_name = frontend.medit.config.ui_font_name
        font_path = frontend.medit.config.ui_font_path
        fallback_font_path = FALLBACK_UI_FONT_PATH
        // Vertical-only hinting and fractional glyph positions, close to what
        // DirectWrite (VS Code, Windows UI) does for proportional fonts
        hinting = .LIGHT_SUBPIXEL
    case .Editor:
        font_size = frontend.medit.config.editor_font_size
        font_name = frontend.medit.config.editor_font_name
        font_path = frontend.medit.config.editor_font_path
        fallback_font_path = FALLBACK_EDITOR_FONT_PATH
        // No subpixel positioning to keep glyphs aligned on the cell grid
        hinting = .LIGHT
    }
    return
}

@(private="file")
load_font :: proc(
    frontend:   ^Frontend,
    font_id:    FontId,
    font_path:  string,
    font_size:  f32,
    font_face:  int,
    hinting:    sdl_ttf.Hinting,
) -> (ok: bool) {
    font := &frontend.fonts[font_id]

    if font.props == 0 {
        font.props = sdl.CreateProperties()
        ensure(font.props != 0)
    }

    editor_font_path := strings.clone_to_cstring(font_path, context.temp_allocator)
    sdl.SetStringProperty(font.props, PROP_NAME, editor_font_path)
    sdl.SetFloatProperty( font.props, PROP_SIZE, font_size)
    sdl.SetNumberProperty(font.props, PROP_HDPI, DEFAULT_FONT_HDPI)
    sdl.SetNumberProperty(font.props, PROP_VDPI, DEFAULT_FONT_VDPI)
    sdl.SetNumberProperty(font.props, PROP_FACE, sdl.Sint64(font_face))

    font.main = sdl_ttf.OpenFontWithProperties(font.props)
    if font.main == nil {
        return false
    }
    sdl_ttf.SetFontHinting(font.main, hinting)
    text_engine_register_font(frontend.text_engine, font.main, font_path, font_face, font_size)

    if font_id == .Editor && !sdl_ttf.FontIsFixedWidth(font.main) {
        fmt.eprintfln("Warning: %s font '%s' is not fixed-width",
            font_id_to_string(font_id), editor_font_path,
        )
    }

    line_spacing := cast(int)sdl_ttf.GetFontLineSkip(font.main)
    font_height := cast(int)sdl_ttf.GetFontHeight(font.main)

    font.line_spacing = line_spacing
    font.line_centering_offset = (line_spacing - font_height + 1) / 2

    w: c.int
    sdl_ttf.GetStringSize(font.main, raw_data(string("█")), 0, &w, nil)
    font.default_cursor_width = int(w)

    frontend.text_cache[font_id] = sdl_ttf.CreateText(
        &frontend.text_engine.interface,
        font.main,
        nil,
        0,
    )
    ensure(frontend.text_cache[font_id] != nil)

    width_factor := 0
    font.emoji = load_emoji_font_aligned_to(
        font.main,
        // "asset/font/NotoColorEmoji-Regular.ttf",
        "asset/font/OpenMoji-color-colr0_svg.ttf",
        // "asset/font/seguiemj.ttf",
        font_size,
        width_factor,
    )
    if font.emoji == nil {
        fmt.eprintfln("Warning: failed to load %s emoji font: %s",
            font_id_to_string(font_id), sdl.GetError(),
        )
    } else {
        sdl_ttf.SetFontHinting(font.emoji, hinting)
        if !sdl_ttf.AddFallbackFont(font.main, font.emoji) {
            fmt.eprintfln("Warning: failed to add %s emoji font: %s",
                font_id_to_string(font_id), sdl.GetError(),
            )
        }
    }

    return true
}

frontend_load_font :: proc(frontend: ^Frontend, font_id: FontId) {
    font := &frontend.fonts[font_id]

    font_size, font_name, font_path, fallback_font_path, hinting := font_settings(frontend, font_id)
    font_face_index := 0

    font_size *= frontend.display_scale // Scale to HiDPI and fractional displays

    if len(font_name) > 0 {
        path, index, found := _system_font_path(font_name, context.temp_allocator)
        fmt.eprintfln("Debug: %s _system_font_path: got '%s', %d, %v",
            font_id_to_string(font_id), path, index, found,
        )
        if found {
            font_path = path
            font_face_index = index
        } else {
            fmt.eprintfln("Warning: system %s font '%s' not found",
                font_id_to_string(font_id), font_name,
            )
        }
    }

    if len(font_path) == 0 {
        fmt.eprintfln("Warning: no usable %s font, falling back to %s",
            font_id_to_string(font_id), fallback_font_path,
        )
        font_path = fallback_font_path
    }

    ok := load_font(frontend, font_id, font_path, font_size, font_face_index, hinting)
    if !ok {
        fmt.eprintfln(
            "Warning: failed to load %s font from path '%s' (size %f): %s. Using fallback.",
            font_id_to_string(font_id), font_path, font_size, sdl.GetError(),
        )
        ok := load_font(frontend, font_id, fallback_font_path, font_size, 0, hinting)
        if ! ok {
            fmt.eprintfln(
                "Warning: failed to load fallback %s font from path '%s' (size %f): %s. Exiting.",
                font_id_to_string(font_id), fallback_font_path, font_size, sdl.GetError(),
            )
            os.exit(1)
        }
    }
}

frontend_unload_font :: proc(frontend: ^Frontend, font_id: FontId) {
    font := &frontend.fonts[font_id]

    sdl_ttf.DestroyText(frontend.text_cache[font_id])
    frontend.text_cache[font_id] = nil

    sdl_ttf.ClearFallbackFonts(font.main)
    sdl_ttf.CloseFont(font.main)
    sdl_ttf.CloseFont(font.emoji)

    font.main = nil
    font.emoji = nil
}

frontend_reload_fonts :: proc(frontend: ^Frontend) {
    for font_id in FontId {
        frontend_unload_font(frontend, font_id)
    }
    // Glyphs are keyed by font address, which a font loaded next can reuse
    text_engine_clear(frontend.text_engine)
    for font_id in FontId {
        frontend_load_font(frontend, font_id)
    }
    clay.ResetMeasureTextCache()
}

// **Note about emoji**
// A fallback font is used to render emoji. As we want emoji to fit in a grid
// cell, we compute the size of an emoji glyph (currently 😀) so that it is
// equal to the size of a letter glyph in the main editor font. The computation
// is using strings of a hundred glyphs for a better precision.
// This method works well for the currently used fonts and size but it is
// expected to be brittle. Also, rendered emoji are quite small and might not be
// properly readable at all...

@(private="file")
FONT_TEST_CHAR_COUNT :: 100

@(private="file")
EDITOR_FONT_TEST_STRING :: """
    ██████████
    ██████████
    ██████████
    ██████████
    ██████████
    ██████████
    ██████████
    ██████████
    ██████████
    ██████████
    """

@(private="file")
EMOJI_FONT_TEST_STRING :: """
    😀😀😀😀😀😀😀😀😀😀
    😀😀😀😀😀😀😀😀😀😀
    😀😀😀😀😀😀😀😀😀😀
    😀😀😀😀😀😀😀😀😀😀
    😀😀😀😀😀😀😀😀😀😀
    😀😀😀😀😀😀😀😀😀😀
    😀😀😀😀😀😀😀😀😀😀
    😀😀😀😀😀😀😀😀😀😀
    😀😀😀😀😀😀😀😀😀😀
    😀😀😀😀😀😀😀😀😀😀
    """

@(private="file")
glyph_width :: proc(font: ^sdl_ttf.Font, s: cstring) -> int {
    w: c.int
    if !sdl_ttf.MeasureString(font, transmute([^]u8)s, 0, 0, &w, nil) {
        fmt.eprintfln("Error: failed to get font metric: %s", sdl.GetError())
        return 0
    }
    return int(w) / FONT_TEST_CHAR_COUNT
}

@(private="file")
FORCE_MONOSPACE_FONTS_MAX_ITER :: 128

@(private="file")
load_emoji_font_aligned_to :: proc(
    font:           ^sdl_ttf.Font,
    path:           cstring,
    size:           f32,
    width_factor:   int,
) -> ^sdl_ttf.Font {
    if width_factor == 0 {
        return sdl_ttf.OpenFont(path, f32(size))
    }

    main_font_w := glyph_width(font, EDITOR_FONT_TEST_STRING)

    factor: f32 = 1.0
    for iter := FORCE_MONOSPACE_FONTS_MAX_ITER; iter > 0; iter -= 1 {
        emoji_font := sdl_ttf.OpenFont(path, f32(size) * factor)
        emoji_font_w := glyph_width(emoji_font, EMOJI_FONT_TEST_STRING)
        if (emoji_font_w > width_factor * main_font_w) {
            factor -= factor / 2.0
        } else if (emoji_font_w < width_factor * main_font_w) {
            factor += factor / 2.0
        } else if (emoji_font_w == width_factor * main_font_w) {
            return emoji_font
        }
        sdl_ttf.CloseFont(emoji_font)
    }
    sdl.SetError("cannot find a size aligned to the requested width factor")
    return nil
}
