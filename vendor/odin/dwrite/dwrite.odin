// Odin bindings for the DirectWrite (dwrite.h) subset used to locate fonts and
// rasterize glyphs.
// Names drop the C prefix, following vendor:directx conventions:
// IDWriteFactory -> dwrite.IFactory, DWRITE_FONT_WEIGHT -> dwrite.FONT_WEIGHT,
// DWriteCreateFactory -> dwrite.CreateFactory.
// Vtables are complete up to the last bound method; methods without a binding
// are kept as `rawptr` slots to preserve the layout.
package dwrite

import win32 "core:sys/windows"

foreign import dwrite "system:dwrite.lib"

BOOL            :: win32.BOOL
HRESULT         :: win32.HRESULT
IID             :: win32.IID
WCHAR           :: win32.WCHAR
FILETIME        :: win32.FILETIME
IUnknown        :: win32.IUnknown
IUnknown_VTable :: win32.IUnknown_VTable

// ---- Enumerations ---------------------------------------------------------

FACTORY_TYPE :: enum u32 {
    SHARED   = 0,
    ISOLATED = 1,
}

FONT_WEIGHT :: enum u32 {
    THIN        = 100,
    EXTRA_LIGHT = 200,
    ULTRA_LIGHT = 200,
    LIGHT       = 300,
    SEMI_LIGHT  = 350,
    NORMAL      = 400,
    REGULAR     = 400,
    MEDIUM      = 500,
    DEMI_BOLD   = 600,
    SEMI_BOLD   = 600,
    BOLD        = 700,
    EXTRA_BOLD  = 800,
    ULTRA_BOLD  = 800,
    BLACK       = 900,
    HEAVY       = 900,
    EXTRA_BLACK = 950,
    ULTRA_BLACK = 950,
}

FONT_STRETCH :: enum u32 {
    UNDEFINED       = 0,
    ULTRA_CONDENSED = 1,
    EXTRA_CONDENSED = 2,
    CONDENSED       = 3,
    SEMI_CONDENSED  = 4,
    NORMAL          = 5,
    MEDIUM          = 5,
    SEMI_EXPANDED   = 6,
    EXPANDED        = 7,
    EXTRA_EXPANDED  = 8,
    ULTRA_EXPANDED  = 9,
}

FONT_STYLE :: enum u32 {
    NORMAL  = 0,
    OBLIQUE = 1,
    ITALIC  = 2,
}

FONT_SIMULATION :: enum u32 {
    BOLD    = 0,
    OBLIQUE = 1,
}
FONT_SIMULATIONS :: distinct bit_set[FONT_SIMULATION; u32]

FONT_FACE_TYPE :: enum u32 {
    CFF                 = 0,
    TRUETYPE            = 1,
    OPENTYPE_COLLECTION = 2,
    TYPE1               = 3,
    VECTOR              = 4,
    BITMAP              = 5,
    UNKNOWN             = 6,
    RAW_CFF             = 7,
}

FONT_FILE_TYPE :: enum u32 {
    UNKNOWN             = 0,
    CFF                 = 1,
    TRUETYPE            = 2,
    OPENTYPE_COLLECTION = 3,
    TYPE1_PFM           = 4,
    TYPE1_PFB           = 5,
    VECTOR              = 6,
    BITMAP              = 7,
}

PIXEL_GEOMETRY :: enum u32 {
    FLAT = 0,
    RGB  = 1,
    BGR  = 2,
}

RENDERING_MODE :: enum u32 {
    DEFAULT           = 0,
    ALIASED           = 1,
    GDI_CLASSIC       = 2,
    GDI_NATURAL       = 3,
    NATURAL           = 4,
    NATURAL_SYMMETRIC = 5,
    OUTLINE           = 6,
}

MEASURING_MODE :: enum u32 {
    NATURAL     = 0,
    GDI_CLASSIC = 1,
    GDI_NATURAL = 2,
}

TEXTURE_TYPE :: enum u32 {
    ALIASED_1x1   = 0, // 1 byte per pixel, for the ALIASED rendering mode
    CLEARTYPE_3x1 = 1, // 3 bytes (R, G, B coverage) per pixel, for other rendering modes
}

// ---- Structures -----------------------------------------------------------

GLYPH_OFFSET :: struct {
    advanceOffset:  f32,
    ascenderOffset: f32,
}

GLYPH_RUN :: struct {
    fontFace:      ^IFontFace,
    fontEmSize:    f32,
    glyphCount:    u32,
    glyphIndices:  [^]u16,
    glyphAdvances: [^]f32,          // Optional
    glyphOffsets:  [^]GLYPH_OFFSET, // Optional
    isSideways:    BOOL,
    bidiLevel:     u32,
}

MATRIX :: struct {
    m11, m12, m21, m22, dx, dy: f32,
}

// ---- Functions ------------------------------------------------------------

@(default_calling_convention = "system")
foreign dwrite {
    @(link_name = "DWriteCreateFactory")
    CreateFactory :: proc(factoryType: FACTORY_TYPE, iid: ^IID, factory: ^rawptr) -> HRESULT ---
}

// ---- Interfaces -----------------------------------------------------------

IFactory_UUID_STRING :: "B859EE5A-D838-4B5B-A2E8-1ADC7D93DB48"
IFactory_UUID := &IID{0xB859EE5A, 0xD838, 0x4B5B, {0xA2, 0xE8, 0x1A, 0xDC, 0x7D, 0x93, 0xDB, 0x48}}
IFactory :: struct #raw_union {
    #subtype iunknown: IUnknown,
    using idwritefactory_vtable: ^IFactory_VTable,
}
IFactory_VTable :: struct {
    using iunknown_vtable: IUnknown_VTable,
    GetSystemFontCollection:        proc "system" (this: ^IFactory, fontCollection: ^^IFontCollection, checkForUpdates: BOOL) -> HRESULT,
    CreateCustomFontCollection:     rawptr,
    RegisterFontCollectionLoader:   rawptr,
    UnregisterFontCollectionLoader: rawptr,
    CreateFontFileReference:        proc "system" (this: ^IFactory, filePath: win32.wstring, lastWriteTime: ^FILETIME, fontFile: ^^IFontFile) -> HRESULT,
    CreateCustomFontFileReference:  rawptr,
    CreateFontFace:                 proc "system" (this: ^IFactory, fontFaceType: FONT_FACE_TYPE, numberOfFiles: u32, fontFiles: [^]^IFontFile, faceIndex: u32, fontFaceSimulationFlags: FONT_SIMULATIONS, fontFace: ^^IFontFace) -> HRESULT,
    // Default parameters for the primary monitor, from the user's ClearType settings
    CreateRenderingParams:          proc "system" (this: ^IFactory, renderingParams: ^^IRenderingParams) -> HRESULT,
    CreateMonitorRenderingParams:   rawptr,
    CreateCustomRenderingParams:    rawptr,
    RegisterFontFileLoader:         rawptr,
    UnregisterFontFileLoader:       rawptr,
    CreateTextFormat:               rawptr,
    CreateTypography:               rawptr,
    GetGdiInterop:                  rawptr,
    CreateTextLayout:               rawptr,
    CreateGdiCompatibleTextLayout:  rawptr,
    CreateEllipsisTrimmingSign:     rawptr,
    CreateTextAnalyzer:             rawptr,
    CreateNumberSubstitution:       rawptr,
    // `transform` is optional
    CreateGlyphRunAnalysis:         proc "system" (this: ^IFactory, glyphRun: ^GLYPH_RUN, pixelsPerDip: f32, transform: ^MATRIX, renderingMode: RENDERING_MODE, measuringMode: MEASURING_MODE, baselineOriginX: f32, baselineOriginY: f32, glyphRunAnalysis: ^^IGlyphRunAnalysis) -> HRESULT,
}

IFontCollection_UUID_STRING :: "A84CEE02-3EEA-4EEE-A827-87C1A02A0FCC"
IFontCollection_UUID := &IID{0xA84CEE02, 0x3EEA, 0x4EEE, {0xA8, 0x27, 0x87, 0xC1, 0xA0, 0x2A, 0x0F, 0xCC}}
IFontCollection :: struct #raw_union {
    #subtype iunknown: IUnknown,
    using idwritefontcollection_vtable: ^IFontCollection_VTable,
}
IFontCollection_VTable :: struct {
    using iunknown_vtable: IUnknown_VTable,
    GetFontFamilyCount:  proc "system" (this: ^IFontCollection) -> u32,
    GetFontFamily:       proc "system" (this: ^IFontCollection, index: u32, fontFamily: ^^IFontFamily) -> HRESULT,
    // `familyName` is matched case-insensitively against every localized family name
    FindFamilyName:      proc "system" (this: ^IFontCollection, familyName: win32.wstring, index: ^u32, exists: ^BOOL) -> HRESULT,
    GetFontFromFontFace: proc "system" (this: ^IFontCollection, fontFace: ^IFontFace, font: ^^IFont) -> HRESULT,
}

IFontList_UUID_STRING :: "1A0D8438-1D97-4EC1-AEF9-A2FB86ED6ACB"
IFontList_UUID := &IID{0x1A0D8438, 0x1D97, 0x4EC1, {0xAE, 0xF9, 0xA2, 0xFB, 0x86, 0xED, 0x6A, 0xCB}}
IFontList :: struct #raw_union {
    #subtype iunknown: IUnknown,
    using idwritefontlist_vtable: ^IFontList_VTable,
}
IFontList_VTable :: struct {
    using iunknown_vtable: IUnknown_VTable,
    GetFontCollection: proc "system" (this: ^IFontList, fontCollection: ^^IFontCollection) -> HRESULT,
    GetFontCount:      proc "system" (this: ^IFontList) -> u32,
    GetFont:           proc "system" (this: ^IFontList, index: u32, font: ^^IFont) -> HRESULT,
}

IFontFamily_UUID_STRING :: "DA20D8EF-812A-4C43-9802-62EC4ABD7ADD"
IFontFamily_UUID := &IID{0xDA20D8EF, 0x812A, 0x4C43, {0x98, 0x02, 0x62, 0xEC, 0x4A, 0xBD, 0x7A, 0xDD}}
IFontFamily :: struct #raw_union {
    #subtype idwritefontlist: IFontList,
    using idwritefontfamily_vtable: ^IFontFamily_VTable,
}
IFontFamily_VTable :: struct {
    using idwritefontlist_vtable: IFontList_VTable,
    GetFamilyNames:       proc "system" (this: ^IFontFamily, names: ^^ILocalizedStrings) -> HRESULT,
    GetFirstMatchingFont: proc "system" (this: ^IFontFamily, weight: FONT_WEIGHT, stretch: FONT_STRETCH, style: FONT_STYLE, matchingFont: ^^IFont) -> HRESULT,
    GetMatchingFonts:     proc "system" (this: ^IFontFamily, weight: FONT_WEIGHT, stretch: FONT_STRETCH, style: FONT_STYLE, matchingFonts: ^^IFontList) -> HRESULT,
}

IFont_UUID_STRING :: "ACD16696-8C14-4F5D-877E-FE3FC1D32737"
IFont_UUID := &IID{0xACD16696, 0x8C14, 0x4F5D, {0x87, 0x7E, 0xFE, 0x3F, 0xC1, 0xD3, 0x27, 0x37}}
IFont :: struct #raw_union {
    #subtype iunknown: IUnknown,
    using idwritefont_vtable: ^IFont_VTable,
}
IFont_VTable :: struct {
    using iunknown_vtable: IUnknown_VTable,
    GetFontFamily:           proc "system" (this: ^IFont, fontFamily: ^^IFontFamily) -> HRESULT,
    GetWeight:               proc "system" (this: ^IFont) -> FONT_WEIGHT,
    GetStretch:              proc "system" (this: ^IFont) -> FONT_STRETCH,
    GetStyle:                proc "system" (this: ^IFont) -> FONT_STYLE,
    IsSymbolFont:            proc "system" (this: ^IFont) -> BOOL,
    GetFaceNames:            proc "system" (this: ^IFont, names: ^^ILocalizedStrings) -> HRESULT,
    GetInformationalStrings: rawptr,
    GetSimulations:          proc "system" (this: ^IFont) -> FONT_SIMULATIONS,
    GetMetrics:              rawptr,
    HasCharacter:            proc "system" (this: ^IFont, unicodeValue: u32, exists: ^BOOL) -> HRESULT,
    CreateFontFace:          proc "system" (this: ^IFont, fontFace: ^^IFontFace) -> HRESULT,
}

IFontFace_UUID_STRING :: "5F49804D-7024-4D43-BFA9-D25984F53849"
IFontFace_UUID := &IID{0x5F49804D, 0x7024, 0x4D43, {0xBF, 0xA9, 0xD2, 0x59, 0x84, 0xF5, 0x38, 0x49}}
IFontFace :: struct #raw_union {
    #subtype iunknown: IUnknown,
    using idwritefontface_vtable: ^IFontFace_VTable,
}
IFontFace_VTable :: struct {
    using iunknown_vtable: IUnknown_VTable,
    GetType:                      proc "system" (this: ^IFontFace) -> FONT_FACE_TYPE,
    // Call with `fontFiles == nil` to query the number of files
    GetFiles:                     proc "system" (this: ^IFontFace, numberOfFiles: ^u32, fontFiles: [^]^IFontFile) -> HRESULT,
    // Index of the face within its font file (non-zero for collections)
    GetIndex:                     proc "system" (this: ^IFontFace) -> u32,
    GetSimulations:               proc "system" (this: ^IFontFace) -> FONT_SIMULATIONS,
    IsSymbolFont:                 proc "system" (this: ^IFontFace) -> BOOL,
    GetMetrics:                   rawptr,
    GetGlyphCount:                proc "system" (this: ^IFontFace) -> u16,
    GetDesignGlyphMetrics:        rawptr,
    // Maps code points with the font's cmap, giving 0 for missing ones
    GetGlyphIndices:              proc "system" (this: ^IFontFace, codePoints: [^]u32, codePointCount: u32, glyphIndices: [^]u16) -> HRESULT,
    TryGetFontTable:              rawptr,
    ReleaseFontTable:             rawptr,
    GetGlyphRunOutline:           rawptr,
    GetRecommendedRenderingMode:  proc "system" (this: ^IFontFace, emSize: f32, pixelsPerDip: f32, measuringMode: MEASURING_MODE, renderingParams: ^IRenderingParams, renderingMode: ^RENDERING_MODE) -> HRESULT,
    GetGdiCompatibleMetrics:      rawptr,
    GetGdiCompatibleGlyphMetrics: rawptr,
}

IFontFile_UUID_STRING :: "739D886A-CEF5-47DC-8769-1A8B41BEBBB0"
IFontFile_UUID := &IID{0x739D886A, 0xCEF5, 0x47DC, {0x87, 0x69, 0x1A, 0x8B, 0x41, 0xBE, 0xBB, 0xB0}}
IFontFile :: struct #raw_union {
    #subtype iunknown: IUnknown,
    using idwritefontfile_vtable: ^IFontFile_VTable,
}
IFontFile_VTable :: struct {
    using iunknown_vtable: IUnknown_VTable,
    // The key is owned by the font file: it stays valid while the file is alive
    GetReferenceKey: proc "system" (this: ^IFontFile, fontFileReferenceKey: ^rawptr, fontFileReferenceKeySize: ^u32) -> HRESULT,
    GetLoader:       proc "system" (this: ^IFontFile, fontFileLoader: ^^IFontFileLoader) -> HRESULT,
    Analyze:         proc "system" (this: ^IFontFile, isSupportedFontType: ^BOOL, fontFileType: ^FONT_FILE_TYPE, fontFaceType: ^FONT_FACE_TYPE, numberOfFaces: ^u32) -> HRESULT,
}

IFontFileLoader_UUID_STRING :: "727CAD4E-D6AF-4C9E-8A08-D695B11CAA49"
IFontFileLoader_UUID := &IID{0x727CAD4E, 0xD6AF, 0x4C9E, {0x8A, 0x08, 0xD6, 0x95, 0xB1, 0x1C, 0xAA, 0x49}}
IFontFileLoader :: struct #raw_union {
    #subtype iunknown: IUnknown,
    using idwritefontfileloader_vtable: ^IFontFileLoader_VTable,
}
IFontFileLoader_VTable :: struct {
    using iunknown_vtable: IUnknown_VTable,
    CreateStreamFromKey: rawptr,
}

ILocalFontFileLoader_UUID_STRING :: "B2D9F3EC-C9FE-4A11-A2EC-D86208F7C0A2"
ILocalFontFileLoader_UUID := &IID{0xB2D9F3EC, 0xC9FE, 0x4A11, {0xA2, 0xEC, 0xD8, 0x62, 0x08, 0xF7, 0xC0, 0xA2}}
ILocalFontFileLoader :: struct #raw_union {
    #subtype idwritefontfileloader: IFontFileLoader,
    using idwritelocalfontfileloader_vtable: ^ILocalFontFileLoader_VTable,
}
ILocalFontFileLoader_VTable :: struct {
    using idwritefontfileloader_vtable: IFontFileLoader_VTable,
    // Length excludes the null terminator
    GetFilePathLengthFromKey: proc "system" (this: ^ILocalFontFileLoader, fontFileReferenceKey: rawptr, fontFileReferenceKeySize: u32, filePathLength: ^u32) -> HRESULT,
    // `filePathSize` includes the null terminator
    GetFilePathFromKey:       proc "system" (this: ^ILocalFontFileLoader, fontFileReferenceKey: rawptr, fontFileReferenceKeySize: u32, filePath: [^]WCHAR, filePathSize: u32) -> HRESULT,
    GetLastWriteTimeFromKey:  proc "system" (this: ^ILocalFontFileLoader, fontFileReferenceKey: rawptr, fontFileReferenceKeySize: u32, lastWriteTime: ^FILETIME) -> HRESULT,
}

IGlyphRunAnalysis_UUID_STRING :: "7D97DBF7-E085-42D4-81E3-6A883BDED118"
IGlyphRunAnalysis_UUID := &IID{0x7D97DBF7, 0xE085, 0x42D4, {0x81, 0xE3, 0x6A, 0x88, 0x3B, 0xDE, 0xD1, 0x18}}
IGlyphRunAnalysis :: struct #raw_union {
    #subtype iunknown: IUnknown,
    using idwriteglyphrunanalysis_vtable: ^IGlyphRunAnalysis_VTable,
}
IGlyphRunAnalysis_VTable :: struct {
    using iunknown_vtable: IUnknown_VTable,
    // Bounds in pixels, relative to the baseline origin given to CreateGlyphRunAnalysis. Empty
    // when the texture type doesn't match the rendering mode.
    GetAlphaTextureBounds: proc "system" (this: ^IGlyphRunAnalysis, textureType: TEXTURE_TYPE, textureBounds: ^win32.RECT) -> HRESULT,
    CreateAlphaTexture:    proc "system" (this: ^IGlyphRunAnalysis, textureType: TEXTURE_TYPE, textureBounds: ^win32.RECT, alphaValues: [^]u8, bufferSize: u32) -> HRESULT,
    GetAlphaBlendParams:   proc "system" (this: ^IGlyphRunAnalysis, renderingParams: ^IRenderingParams, blendGamma: ^f32, blendEnhancedContrast: ^f32, blendClearTypeLevel: ^f32) -> HRESULT,
}

IRenderingParams_UUID_STRING :: "2F0DA53A-2ADD-47CD-82EE-D9EC34688E75"
IRenderingParams_UUID := &IID{0x2F0DA53A, 0x2ADD, 0x47CD, {0x82, 0xEE, 0xD9, 0xEC, 0x34, 0x68, 0x8E, 0x75}}
IRenderingParams :: struct #raw_union {
    #subtype iunknown: IUnknown,
    using idwriterenderingparams_vtable: ^IRenderingParams_VTable,
}
IRenderingParams_VTable :: struct {
    using iunknown_vtable: IUnknown_VTable,
    GetGamma:            proc "system" (this: ^IRenderingParams) -> f32,
    // ClearType contrast enhancement
    GetEnhancedContrast: proc "system" (this: ^IRenderingParams) -> f32,
    GetClearTypeLevel:   proc "system" (this: ^IRenderingParams) -> f32,
    GetPixelGeometry:    proc "system" (this: ^IRenderingParams) -> PIXEL_GEOMETRY,
    GetRenderingMode:    proc "system" (this: ^IRenderingParams) -> RENDERING_MODE,
}

// dwrite_1.h
IRenderingParams1_UUID_STRING :: "94413CF4-A6FC-4248-8B50-6674348FCAD3"
IRenderingParams1_UUID := &IID{0x94413CF4, 0xA6FC, 0x4248, {0x8B, 0x50, 0x66, 0x74, 0x34, 0x8F, 0xCA, 0xD3}}
IRenderingParams1 :: struct #raw_union {
    #subtype idwriterenderingparams: IRenderingParams,
    using idwriterenderingparams1_vtable: ^IRenderingParams1_VTable,
}
IRenderingParams1_VTable :: struct {
    using idwriterenderingparams_vtable: IRenderingParams_VTable,
    GetGrayscaleEnhancedContrast: proc "system" (this: ^IRenderingParams1) -> f32,
}

ILocalizedStrings_UUID_STRING :: "08256209-099A-4B34-B86D-C22B110E7771"
ILocalizedStrings_UUID := &IID{0x08256209, 0x099A, 0x4B34, {0xB8, 0x6D, 0xC2, 0x2B, 0x11, 0x0E, 0x77, 0x71}}
ILocalizedStrings :: struct #raw_union {
    #subtype iunknown: IUnknown,
    using idwritelocalizedstrings_vtable: ^ILocalizedStrings_VTable,
}
ILocalizedStrings_VTable :: struct {
    using iunknown_vtable: IUnknown_VTable,
    GetCount:            proc "system" (this: ^ILocalizedStrings) -> u32,
    FindLocaleName:      proc "system" (this: ^ILocalizedStrings, localeName: win32.wstring, index: ^u32, exists: ^BOOL) -> HRESULT,
    // Lengths exclude the null terminator; buffer sizes include it
    GetLocaleNameLength: proc "system" (this: ^ILocalizedStrings, index: u32, length: ^u32) -> HRESULT,
    GetLocaleName:       proc "system" (this: ^ILocalizedStrings, index: u32, localeName: [^]WCHAR, size: u32) -> HRESULT,
    GetStringLength:     proc "system" (this: ^ILocalizedStrings, index: u32, length: ^u32) -> HRESULT,
    GetString:           proc "system" (this: ^ILocalizedStrings, index: u32, stringBuffer: [^]WCHAR, size: u32) -> HRESULT,
}
