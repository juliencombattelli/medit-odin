package gui

import "core:c"
import "core:strings"

import fc "ext:fontconfig"

// No system setting: callers use DirectWrite's defaults
_system_text_contrast :: proc() -> (params: TextContrastParams, ok: bool) {
    return
}

_system_font_path :: proc(
    name: string,
    allocator := context.allocator,
) -> (
    path:   string,
    index:  int,
    ok:     bool,
) {
    // Without Fontconfig, callers fall back to the bundled fonts
    if !fc.load() do return

    pat := fc.PatternCreate()
    if pat == nil do return
    defer fc.PatternDestroy(pat)

    // PatternAddString avoids NameParse's special handling of '-' and ':'
    family := strings.clone_to_cstring(name, context.temp_allocator)
    fc.PatternAddString(pat, fc.FAMILY, family)

    fc.ConfigSubstitute(nil, pat, .Pattern)
    fc.DefaultSubstitute(pat)

    accepted := accepted_families(pat, name, context.temp_allocator)

    result: fc.Result
    match := fc.FontMatch(nil, pat, &result)
    if match == nil do return
    defer fc.PatternDestroy(match)

    // A font can carry several family names (e.g. localized ones)
    // Reject fallback matches, e.g. "foo" resolving to the default sans-serif
    found := false
    match_loop: for n: c.int = 0;; n += 1 {
        got: cstring
        if fc.PatternGetString(match, fc.FAMILY, n, &got) != .Match do break
        for family in accepted {
            if strings.equal_fold(string(got), family) {
                found = true
                break match_loop
            }
        }
    }
    if !found do return

    file: cstring
    if fc.PatternGetString(match, fc.FILE, 0, &file) != .Match do return

    idx: c.int
    fc.PatternGetInteger(match, fc.INDEX, 0, &idx)

    // `file` belongs to `match`, which is destroyed on return: copy it
    return strings.clone(string(file), allocator), int(idx), true
}

// Families of the substituted pattern `pat` that legitimately satisfy `name`:
// - those the config prepended before `name` (aliases such as "sans-serif"),
// - `name` itself,
// - strong-bound ones right after `name` (metric aliases: Arial -> Liberation Sans).
// Weak families appended after `name` are generic fallbacks and are excluded,
// so an unknown name like "foo" only accepts itself.
// Returned strings are owned by `pat`.
@(private = "file")
accepted_families :: proc(
    pat:    ^fc.Pattern,
    name:   string,
    allocator := context.allocator,
) -> []string {
    families := make([dynamic]string, allocator)
    seen_name := false
    for n: c.int = 0;; n += 1 {
        v: fc.Value
        b: fc.ValueBinding
        if fc.PatternGetWithBinding(pat, fc.FAMILY, n, &v, &b) != .Match do break
        if v.type != .String do continue
        family := string(v.u.s)
        if strings.equal_fold(family, name) {
            seen_name = true
        } else if seen_name && b != .Strong {
            break
        }
        append(&families, family)
    }
    return families[:]
}
