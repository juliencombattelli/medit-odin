// Odin bindings for the Fontconfig symbols used to match fonts.
// Names drop the C prefix: FcFontMatch -> fontconfig.FontMatch,
// FcPattern -> fontconfig.Pattern, FC_FAMILY -> fontconfig.FAMILY.
package fontconfig

import "core:c"

foreign import lib "system:fontconfig"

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

@(default_calling_convention = "c", link_prefix = "Fc")
foreign lib {
    PatternCreate :: proc() -> ^Pattern ---
    PatternDestroy :: proc(p: ^Pattern) ---
    PatternAddString :: proc(p: ^Pattern, object: cstring, s: cstring) -> Bool ---
    // Strings returned through `s` are owned by the pattern: do not free.
    PatternGetString :: proc(p: ^Pattern, object: cstring, n: c.int, s: ^cstring) -> Result ---
    PatternGetInteger :: proc(p: ^Pattern, object: cstring, n: c.int, i: ^c.int) -> Result ---
    PatternGetWithBinding :: proc(p: ^Pattern, object: cstring, id: c.int, v: ^Value, b: ^ValueBinding) -> Result ---

    // config == nil means the current configuration.
    ConfigSubstitute :: proc(config: ^Config, p: ^Pattern, kind: MatchKind) -> Bool ---
    DefaultSubstitute :: proc(p: ^Pattern) ---
    FontMatch :: proc(config: ^Config, p: ^Pattern, result: ^Result) -> ^Pattern ---
}
