package gui

import "core:c"
import "core:strings"


import fc "ext:fontconfig"

_system_font_path :: proc(
    name: string,
    allocator := context.allocator,
) -> (
    path:   string,
    index:  int,
    ok:     bool,
) {
    pat := fc.PatternCreate()
    if pat == nil do return
    defer fc.PatternDestroy(pat)

    // PatternAddString avoids NameParse's special handling of '-' and ':'
    cfamily := strings.clone_to_cstring(name, context.temp_allocator)
    fc.PatternAddString(pat, fc.FAMILY, cfamily)

    fc.ConfigSubstitute(nil, pat, .Pattern)
    fc.DefaultSubstitute(pat)

    result: fc.Result
    match := fc.FontMatch(nil, pat, &result)
    if match == nil do return
    defer fc.PatternDestroy(match)

    // TODO Evaluate if exact matching is preferable
    // A font can carry several family names (e.g. localized ones)
    // found := false
    // for n: c.int = 0;; n += 1 {
    //     got: cstring
    //     if fc.PatternGetString(match, fc.FAMILY, n, &got) != .Match do break
    //     if strings.equal_fold(string(got), name) {
    //         found = true
    //         break
    //     }
    // }
    // if !found do return

    file: cstring
    if fc.PatternGetString(match, fc.FILE, 0, &file) != .Match do return

    idx: c.int
    fc.PatternGetInteger(match, fc.INDEX, 0, &idx)

    // `file` belongs to `match`, which is destroyed on return: copy it
    return strings.clone(string(file), allocator), int(idx), true
}
