// Odin bindings for the Fontconfig symbols used to match fonts.
// Names drop the C prefix: FcFontMatch -> fontconfig.FontMatch,
// FcPattern -> fontconfig.Pattern, FC_FAMILY -> fontconfig.FAMILY.
// The library is loaded at runtime: call `load` before using any function.
package fontconfig

import "core:c"
import "core:dynlib"

// ---- Basic types ----------------------------------------------------------

Bool :: b32 // typedef int FcBool

Result :: enum c.int {
    Match,
    NoMatch,
    TypeMismatch,
    NoId,
    OutOfMemory,
}

MatchKind :: enum c.int {
    Pattern,
    Font,
    Scan,
}

Type :: enum c.int {
    Unknown = -1,
    Void,
    Integer,
    Double,
    String,
    Bool,
    Matrix,
    CharSet,
    FTFace,
    LangSet,
    Range,
}

ValueBinding :: enum c.int {
    Weak,
    Strong,
    Same,
}

Value :: struct {
    type: Type,
    u:    struct #raw_union {
        s:   cstring, // owned by the pattern: do not free
        i:   c.int,
        b:   Bool,
        d:   f64,
        ptr: rawptr,
    },
}

// Opaque handles
Pattern :: struct {}
Config :: struct {}

// ---- Property names (FC_* macros) -----------------------------------------

FAMILY :: "family"
FILE :: "file"
INDEX :: "index"

// ---- Functions ------------------------------------------------------------
// Resolved at runtime by `load`, so Fontconfig is an optional dependency.
// They are nil until `load` succeeds.

PatternCreate: proc "c" () -> ^Pattern
PatternDestroy: proc "c" (p: ^Pattern)
PatternAddString: proc "c" (p: ^Pattern, object: cstring, s: cstring) -> Bool
// Strings returned through `s` are owned by the pattern: do not free.
PatternGetString: proc "c" (p: ^Pattern, object: cstring, n: c.int, s: ^cstring) -> Result
PatternGetInteger: proc "c" (p: ^Pattern, object: cstring, n: c.int, i: ^c.int) -> Result
PatternGetWithBinding: proc "c" (p: ^Pattern, object: cstring, id: c.int, v: ^Value, b: ^ValueBinding) -> Result

// config == nil means the current configuration.
ConfigSubstitute: proc "c" (config: ^Config, p: ^Pattern, kind: MatchKind) -> Bool
DefaultSubstitute: proc "c" (p: ^Pattern)
FontMatch: proc "c" (config: ^Config, p: ^Pattern, result: ^Result) -> ^Pattern

// ---- Loading --------------------------------------------------------------

@(private)
LoadState :: enum {
    NotTried,
    Loaded,
    Failed,
}

@(private)
load_state: LoadState

// Loads the Fontconfig shared library and resolves all functions.
// Returns false if the library or any symbol is missing; the result is cached,
// and the library stays loaded for the lifetime of the process. Not thread-safe.
load :: proc() -> bool {
    if load_state != .NotTried do return load_state == .Loaded
    load_state = .Failed

    // The unversioned name only exists when the development package is installed
    library, loaded := dynlib.load_library("libfontconfig.so.1")
    if !loaded {
        library, loaded = dynlib.load_library("libfontconfig.so")
    }
    if !loaded do return false

    symbols := [?]struct {
        ptr:  ^rawptr,
        name: string,
    } {
        {(^rawptr)(&PatternCreate), "FcPatternCreate"},
        {(^rawptr)(&PatternDestroy), "FcPatternDestroy"},
        {(^rawptr)(&PatternAddString), "FcPatternAddString"},
        {(^rawptr)(&PatternGetString), "FcPatternGetString"},
        {(^rawptr)(&PatternGetInteger), "FcPatternGetInteger"},
        {(^rawptr)(&PatternGetWithBinding), "FcPatternGetWithBinding"},
        {(^rawptr)(&ConfigSubstitute), "FcConfigSubstitute"},
        {(^rawptr)(&DefaultSubstitute), "FcDefaultSubstitute"},
        {(^rawptr)(&FontMatch), "FcFontMatch"},
    }
    for symbol in symbols {
        address, found := dynlib.symbol_address(library, symbol.name)
        if !found {
            for s in symbols do s.ptr^ = nil
            dynlib.unload_library(library)
            return false
        }
        symbol.ptr^ = address
    }

    load_state = .Loaded
    return true
}
