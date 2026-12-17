package gui

import "core:path/filepath"
import "core:strings"
import win32 "core:sys/windows"

import dw "ext:dwrite"

// Gamma and grayscale contrast enhancement DirectWrite uses to blend text, set
// by the user with the ClearType Text Tuner
_system_text_contrast :: proc() -> (params: TextContrastParams, ok: bool) {
    factory: ^dw.IFactory
    if win32.FAILED(dw.CreateFactory(.SHARED, dw.IFactory_UUID, (^rawptr)(&factory))) do return
    defer factory->Release()

    defaults: ^dw.IRenderingParams
    if win32.FAILED(factory->CreateRenderingParams(&defaults)) do return
    defer defaults->Release()

    params.gamma = defaults->GetGamma()

    // Grayscale contrast exists since Windows 8, before ClearType contrast was used for both
    defaults1: ^dw.IRenderingParams1
    if win32.SUCCEEDED(defaults->QueryInterface(dw.IRenderingParams1_UUID, (^rawptr)(&defaults1))) {
        params.enhanced_contrast = defaults1->GetGrayscaleEnhancedContrast()
        defaults1->Release()
    } else {
        params.enhanced_contrast = defaults->GetEnhancedContrast()
    }
    return params, true
}

_system_font_path :: proc(
    name: string,
    allocator := context.allocator,
) -> (
    path:   string,
    index:  int,
    ok:     bool,
) {
    path, index, ok = system_font_path_dwrite(name, allocator)
    if !ok {
        path, index, ok = system_font_path_registry(name, allocator)
    }
    return
}

// `name` is either a family ("Cascadia Code"), selecting its regular face, or a
// family followed by a face name ("Cascadia Code SemiBold Italic").
// Unlike the registry lookup, this resolves the face index inside collections
// (.ttc) and never falls back to an unrelated family.
@(private = "file")
system_font_path_dwrite :: proc(
    name: string,
    allocator := context.allocator,
) -> (
    path:   string,
    index:  int,
    ok:     bool,
) {
    factory: ^dw.IFactory
    if win32.FAILED(dw.CreateFactory(.SHARED, dw.IFactory_UUID, (^rawptr)(&factory))) {
        return
    }
    defer factory->Release()

    collection: ^dw.IFontCollection
    if win32.FAILED(factory->GetSystemFontCollection(&collection, false)) do return
    defer collection->Release()

    font := dwrite_find_font(collection, strings.trim_space(name))
    if font == nil do return
    defer font->Release()

    face: ^dw.IFontFace
    if win32.FAILED(font->CreateFontFace(&face)) do return
    defer face->Release()

    file_count: u32
    if win32.FAILED(face->GetFiles(&file_count, nil)) || file_count == 0 do return
    files := make([]^dw.IFontFile, file_count, context.temp_allocator)
    if win32.FAILED(face->GetFiles(&file_count, raw_data(files))) do return
    defer for file in files do file->Release()

    // Multi-file faces only exist for Type 1 fonts, whose first file is the outline
    key: rawptr
    key_size: u32
    if win32.FAILED(files[0]->GetReferenceKey(&key, &key_size)) do return

    loader: ^dw.IFontFileLoader
    if win32.FAILED(files[0]->GetLoader(&loader)) do return
    defer loader->Release()

    // Only fonts backed by a file on disk can be handed to SDL_ttf by path
    local_loader: ^dw.ILocalFontFileLoader
    if win32.FAILED(loader->QueryInterface(
        dw.ILocalFontFileLoader_UUID,
        (^rawptr)(&local_loader),
    )) {
        return
    }
    defer local_loader->Release()

    path_len: u32
    if win32.FAILED(local_loader->GetFilePathLengthFromKey(key, key_size, &path_len)) do return
    path_buf := make([]u16, path_len + 1, context.temp_allocator)
    if win32.FAILED(local_loader->GetFilePathFromKey(
        key, key_size, raw_data(path_buf), path_len + 1,
    )) {
        return
    }

    file_path, err := win32.utf16_to_utf8(path_buf[:path_len], allocator)
    if err != nil do return
    return file_path, int(face->GetIndex()), true
}

// Try `name` as a family first, then move trailing words into the face name:
// "Cascadia Code SemiBold Italic" -> family "Cascadia Code", face "SemiBold Italic"
@(private = "file")
dwrite_find_font :: proc(collection: ^dw.IFontCollection, name: string) -> ^dw.IFont {
    family_end := len(name)
    for family_end > 0 {
        family_name := strings.trim_space(name[:family_end])
        face_name := strings.trim_space(name[family_end:])

        if family := dwrite_find_family(collection, family_name); family != nil {
            font := dwrite_find_face(family, face_name)
            family->Release()
            if font != nil do return font
        }

        family_end = strings.last_index_byte(name[:family_end], ' ')
    }
    return nil
}

@(private = "file")
dwrite_find_family :: proc(
    collection: ^dw.IFontCollection,
    family_name: string,
) -> ^dw.IFontFamily {
    wname := win32.utf8_to_wstring(family_name, context.temp_allocator)
    index: u32
    exists: win32.BOOL
    if win32.FAILED(collection->FindFamilyName(wname, &index, &exists)) || !exists {
        return nil
    }
    family: ^dw.IFontFamily
    if win32.FAILED(collection->GetFontFamily(index, &family)) do return nil
    return family
}

@(private = "file")
dwrite_find_face :: proc(family: ^dw.IFontFamily, face_name: string) -> ^dw.IFont {
    if len(face_name) == 0 {
        font: ^dw.IFont
        if win32.FAILED(family->GetFirstMatchingFont(.NORMAL, .NORMAL, .NORMAL, &font)) {
            return nil
        }
        return font
    }

    for i in 0 ..< family->GetFontCount() {
        font: ^dw.IFont
        if win32.FAILED(family->GetFont(i, &font)) do continue
        // Simulated faces (synthetic bold/oblique) have no file of their own
        if font->GetSimulations() == {} && dwrite_has_face_name(font, face_name) {
            return font
        }
        font->Release()
    }
    return nil
}

@(private = "file")
dwrite_has_face_name :: proc(font: ^dw.IFont, face_name: string) -> bool {
    names: ^dw.ILocalizedStrings
    if win32.FAILED(font->GetFaceNames(&names)) do return false
    defer names->Release()

    for i in 0 ..< names->GetCount() {
        length: u32
        if win32.FAILED(names->GetStringLength(i, &length)) do continue
        buf := make([]u16, length + 1, context.temp_allocator)
        if win32.FAILED(names->GetString(i, raw_data(buf), length + 1)) do continue
        localized, err := win32.utf16_to_utf8(buf[:length], context.temp_allocator)
        if err == nil && strings.equal_fold(localized, face_name) do return true
    }
    return false
}

// Lookup through the registry list of installed font files. Entries are keyed
// by display name ("Consolas Bold (TrueType)"), so faces stored in their own
// file can be selected, but the face index in collections is always 0.
@(private = "file")
system_font_path_registry :: proc(
    name: string,
    allocator := context.allocator,
) -> (
    path:   string,
    index:  int,
    ok:     bool,
) {
    subkey := win32.utf8_to_wstring(
        "SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Fonts",
        context.temp_allocator,
    )
    roots := [?]win32.HKEY{win32.HKEY_LOCAL_MACHINE, win32.HKEY_CURRENT_USER}

    for root in roots {
        hkey: win32.HKEY
        if win32.RegOpenKeyExW(root, subkey, 0, win32.KEY_READ, &hkey) !=
           i32(win32.ERROR_SUCCESS) {
            continue
        }
        defer win32.RegCloseKey(hkey)

        name_buf: [256]u16
        data_buf: [512]u16

        for index: u32 = 0;; index += 1 {
            name_len := u32(len(name_buf))
            data_bytes := u32(size_of(data_buf))
            val_type: u32

            res := win32.RegEnumValueW(
                hkey,
                index,
                raw_data(name_buf[:]),
                &name_len,
                nil,
                &val_type,
                (^win32.BYTE)(raw_data(data_buf[:])),
                &data_bytes,
            )
            if res != i32(win32.ERROR_SUCCESS) {
                break
            }
            if val_type != win32.REG_SZ {
                continue
            }

            reg_name, err1 := win32.utf16_to_utf8(
                name_buf[:name_len],
                context.temp_allocator,
            )
            if err1 != nil do continue

            // Strip registry suffix like " (TrueType)" or " (OpenType)"
            clean_name := reg_name
            if paren_idx := strings.index(clean_name, " ("); paren_idx != -1 {
                clean_name = clean_name[:paren_idx]
            }

            if strings.equal_fold(strings.trim_space(clean_name), name) {
                wide_chars := data_bytes / size_of(u16)
                if wide_chars > 0 && data_buf[wide_chars - 1] == 0 {
                    wide_chars -= 1
                }

                file_val, err2 := win32.utf16_to_utf8(
                    data_buf[:wide_chars],
                    context.temp_allocator,
                )
                if err2 != nil do continue

                // User-installed fonts store a full path; system fonts store just the filename
                if filepath.is_abs(file_val) {
                    return strings.clone(file_val, allocator), 0, true
                }
                joined, join_err := filepath.join(
                    {"C:\\Windows\\Fonts", file_val},
                    allocator,
                )
                if join_err != nil do continue
                return joined, 0, true
            }
        }
    }

    return "", 0, false
}
