package gui

import win32 "core:sys/windows"

import dw "ext:dwrite"

// ClearType glyphs rasterized by DirectWrite, from the same font file SDL_ttf
// lays the text out with: glyph indices are shared.

@(private="file")
SubpixelFace :: struct {
    factory:        ^dw.IFactory,
    face:           ^dw.IFontFace,
    em_size:        f32,
    rendering_mode: dw.RENDERING_MODE,
}

// ClearType parameters when it is enabled system-wide, which is how Windows
// (and so VS Code) renders text
_system_subpixel_params :: proc() -> (params: SubpixelParams, ok: bool) {
    smoothing: win32.BOOL
    win32.SystemParametersInfoW(win32.SPI_GETFONTSMOOTHING, 0, &smoothing, 0)
    smoothing_type: win32.UINT
    win32.SystemParametersInfoW(win32.SPI_GETFONTSMOOTHINGTYPE, 0, &smoothing_type, 0)
    if !smoothing || smoothing_type != win32.FE_FONTSMOOTHINGCLEARTYPE do return

    factory: ^dw.IFactory
    if win32.FAILED(dw.CreateFactory(.SHARED, dw.IFactory_UUID, (^rawptr)(&factory))) do return
    defer factory->Release()

    defaults: ^dw.IRenderingParams
    if win32.FAILED(factory->CreateRenderingParams(&defaults)) do return
    defer defaults->Release()

    switch defaults->GetPixelGeometry() {
    case .FLAT: return // Not a striped LCD: ClearType has nothing to gain
    case .RGB:  params.bgr = false
    case .BGR:  params.bgr = true
    }
    params.enhanced_contrast = defaults->GetEnhancedContrast()
    return params, true
}

_subpixel_face_create :: proc(path: string, face_index: int, size_px: f32) -> (handle: rawptr, ok: bool) {
    factory: ^dw.IFactory
    if win32.FAILED(dw.CreateFactory(.SHARED, dw.IFactory_UUID, (^rawptr)(&factory))) do return
    defer if !ok do factory->Release()

    file: ^dw.IFontFile
    wpath := win32.utf8_to_wstring(path, context.temp_allocator)
    if win32.FAILED(factory->CreateFontFileReference(wpath, nil, &file)) do return
    defer file->Release()

    supported: win32.BOOL
    file_type: dw.FONT_FILE_TYPE
    face_type: dw.FONT_FACE_TYPE
    face_count: u32
    if win32.FAILED(file->Analyze(&supported, &file_type, &face_type, &face_count)) do return
    if !supported || u32(face_index) >= face_count do return

    files := [1]^dw.IFontFile{file}
    face: ^dw.IFontFace
    if win32.FAILED(factory->CreateFontFace(face_type, 1, raw_data(files[:]), u32(face_index), {}, &face)) {
        return
    }
    defer if !ok do face->Release()

    params: ^dw.IRenderingParams
    if win32.FAILED(factory->CreateRenderingParams(&params)) do return
    defer params->Release()

    // Follows the font's gasp table, e.g. full hinting (GDI_CLASSIC) at small sizes for some fonts
    mode: dw.RENDERING_MODE
    if win32.FAILED(face->GetRecommendedRenderingMode(size_px, 1, .NATURAL, params, &mode)) {
        mode = .NATURAL_SYMMETRIC
    }
    // Large sizes are recommended as outlines, which can't be rasterized to a ClearType texture
    if mode == .OUTLINE || mode == .ALIASED || mode == .DEFAULT do mode = .NATURAL_SYMMETRIC

    subpixel_face := new(SubpixelFace)
    subpixel_face^ = {factory, face, size_px, mode}
    return subpixel_face, true
}

_subpixel_face_destroy :: proc(handle: rawptr) {
    subpixel_face := (^SubpixelFace)(handle)
    subpixel_face.face->Release()
    subpixel_face.factory->Release()
    free(subpixel_face)
}

// The glyph the font's cmap maps `codepoint` to, 0 if none
_subpixel_glyph_index :: proc(handle: rawptr, codepoint: rune) -> u32 {
    subpixel_face := (^SubpixelFace)(handle)
    cp := u32(codepoint)
    index: u16
    if win32.FAILED(subpixel_face.face->GetGlyphIndices(&cp, 1, &index)) do return 0
    return u32(index)
}

// Coverage of the red, green and blue subpixels of each pixel, with the glyph
// origin on the baseline at (0, 0): `left` and `top` place the bitmap from it.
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
    subpixel_face := (^SubpixelFace)(handle)

    index := u16(glyph_index)
    run := dw.GLYPH_RUN{
        fontFace     = subpixel_face.face,
        fontEmSize   = subpixel_face.em_size,
        glyphCount   = 1,
        glyphIndices = &index,
    }
    analysis: ^dw.IGlyphRunAnalysis
    if win32.FAILED(subpixel_face.factory->CreateGlyphRunAnalysis(
        &run, 1, nil, subpixel_face.rendering_mode, .NATURAL, 0, 0, &analysis,
    )) {
        return
    }
    defer analysis->Release()

    bounds: win32.RECT
    if win32.FAILED(analysis->GetAlphaTextureBounds(.CLEARTYPE_3x1, &bounds)) do return
    w = bounds.right - bounds.left
    h = bounds.bottom - bounds.top
    if w <= 0 || h <= 0 {
        // Blank glyph (e.g. space)
        return nil, 0, 0, 0, 0, true
    }

    rgb = make([]u8, w * h * 3, allocator)
    if win32.FAILED(analysis->CreateAlphaTexture(.CLEARTYPE_3x1, &bounds, raw_data(rgb), u32(len(rgb)))) {
        delete(rgb, allocator)
        return
    }
    return rgb, w, h, bounds.left, bounds.top, true
}
