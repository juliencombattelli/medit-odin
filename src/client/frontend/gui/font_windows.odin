package gui

import "core:path/filepath"
import "core:strings"
import win32 "core:sys/windows"

_system_font_path :: proc(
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
