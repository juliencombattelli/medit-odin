package gui

import "core:c"
import "core:fmt"
import "core:os"
import "core:strings"

import sdl "vendor:sdl3"
import sdl_ttf "vendor:sdl3/ttf"

FontId :: enum {
    Ui,
    Editor,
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

    frontend.text_engine = sdl_ttf.CreateRendererTextEngine(frontend.renderer)
    sdl_ensure(
        frontend.text_engine != nil,
        "TTF_CreateRendererTextEngine",
    ) or_return

    for font_id, index in FontId {
        frontend_load_font(frontend, font_id)
    }
    return true
}

frontend_ttf_teardown :: proc(frontend: ^Frontend) {
    for font_id, index in FontId {
        frontend_unload_font(frontend, font_id)
    }

    sdl_ttf.DestroyRendererTextEngine(frontend.text_engine)
    frontend.text_engine = nil

    sdl_ttf.Quit()
}

PROP_NAME :: sdl_ttf.PROP_FONT_CREATE_FILENAME_STRING
PROP_SIZE :: sdl_ttf.PROP_FONT_CREATE_SIZE_FLOAT
PROP_HDPI :: sdl_ttf.PROP_FONT_CREATE_HORIZONTAL_DPI_NUMBER
PROP_VDPI :: sdl_ttf.PROP_FONT_CREATE_VERTICAL_DPI_NUMBER

// TODO should be stored in config?
DEFAULT_FONT_HDPI :: 96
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
) {
    switch font_id {
    case .Ui:
        font_size = frontend.medit.config.ui_font_size
        font_name = frontend.medit.config.ui_font_name
        font_path = frontend.medit.config.ui_font_path
        fallback_font_path = FALLBACK_UI_FONT_PATH
    case .Editor:
        font_size = frontend.medit.config.editor_font_size
        font_name = frontend.medit.config.editor_font_name
        font_path = frontend.medit.config.editor_font_path
        fallback_font_path = FALLBACK_EDITOR_FONT_PATH
    }
    return
}

frontend_load_font :: proc(frontend: ^Frontend, font_id: FontId) {
    font := &frontend.fonts[font_id]

    font_size, font_name, font_path, fallback_font_path := font_settings(frontend, font_id)

    if len(font_name) > 0 {
        path, found := _system_font_path(font_name, context.temp_allocator)
        if found {
            font_path = path
        } else {
            fmt.eprintfln("Warning: system font '%s' not found", font_name)
        }
    }

    if len(font_path) == 0 {
        fmt.eprintfln(
            "Warning: no usable font for %v, falling back to %s",
            font_id,
            fallback_font_path,
        )
        font_path = fallback_font_path
    }

    if font.props == 0 {
        font.props = sdl.CreateProperties()
        ensure(font.props != 0)
    }

    editor_font_path := strings.clone_to_cstring(font_path, context.temp_allocator)
    sdl.SetStringProperty(font.props, PROP_NAME, editor_font_path)
    sdl.SetFloatProperty(font.props, PROP_SIZE, font_size)
    sdl.SetNumberProperty(font.props, PROP_HDPI, DEFAULT_FONT_HDPI)
    sdl.SetNumberProperty(font.props, PROP_VDPI, DEFAULT_FONT_VDPI)

    font.main = sdl_ttf.OpenFontWithProperties(font.props)
    if font.main == nil {
        // TODO implement fallback
        fmt.eprintfln(
            "Failed to load editor font from \"%s\" (size %f): %s",
            font_path,
            font_size,
            sdl.GetError(),
        )
        os.exit(1)
    }

    if font_id == .Editor && !sdl_ttf.FontIsFixedWidth(font.main) {
        fmt.eprintfln(
            "Warning: editor font '%s' is not fixed-width\n",
            editor_font_path,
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
        frontend.text_engine,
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
        fmt.eprintfln(
            "Warning: failed to load fallback emoji font: %s",
            sdl.GetError(),
        )
    } else if !sdl_ttf.AddFallbackFont(font.main, font.emoji) {
        fmt.eprintfln(
            "Warning: failed to add fallback emoji font: %s",
            sdl.GetError(),
        )
    }
}

frontend_unload_font :: proc(frontend: ^Frontend, font_id: FontId) {
    font := &frontend.fonts[font_id]

    sdl_ttf.DestroyText(frontend.text_cache[font_id])
    frontend.text_cache[font_id] = nil

    sdl_ttf.ClearFallbackFonts(font.main)
    sdl_ttf.CloseFont(font.main)
    sdl_ttf.CloseFont(font.emoji)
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
