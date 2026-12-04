package util

import "core:c"
import "core:path/filepath"

relative_location :: proc(location := #caller_location) -> string {
    PROJECT_ROOT :: #directory + ".."
    file, err := filepath.rel(
        PROJECT_ROOT,
        location.file_path,
        context.temp_allocator,
    )
    if err != nil do file = location.file_path
    return file
}

// Ensure some conversions can be done without data loss
#assert(size_of(int) >= size_of(c.int), "c.int -> int may truncate on this target")
#assert(size_of(i32) >= size_of(c.int), "c.int -> i32 may truncate on this target")
#assert(size_of(f32) >= size_of(c.float), "c.float -> f32 may truncate on this target")
