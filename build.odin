package build

import "base:runtime"
import "core:fmt"
import "core:log"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:terminal"
import "core:terminal/ansi"
import "core:time"

SEP :: filepath.SEPARATOR_STRING

BUILD_SRC_FILE :: "." + SEP + "build.odin"
when ODIN_OS == .Windows {
    BUILD_EXE_FILE :: "." + SEP + "build.exe"
    OLD_BUILD_EXE_FILE :: BUILD_EXE_FILE + ".old"
} else {
    BUILD_EXE_FILE :: "." + SEP + "build"
}

main :: proc() {
    context.logger = setup_logger()
    if is_up_to_date(BUILD_SRC_FILE, BUILD_EXE_FILE) {
        rebuild_builder()
        reexec_builder()
    }
    build_medit()
}

DEFAULT_OUT_DIR :: []string{".", "out"}

BASE_ARGS :: []string {
    "odin",
    "build",
    "src",
    "-debug",
    "-show-timings",
    "-collection:medit=src",
    "-collection:ext=vendor/odin",
}

when ODIN_OS == .Windows {
    // radlink (Odin's default Windows linker) crashes when linking clay.lib
    PLATFORM_ARGS :: []string{"-linker:msvc"}
} else {
    PLATFORM_ARGS :: []string{}
}

build_medit :: proc() -> ! {
    log.info("Building medit...")
    out_dir := join_paths(DEFAULT_OUT_DIR)
    os.make_directory_all(out_dir)
    state := process_run(
        BASE_ARGS, PLATFORM_ARGS,
        {fmt.tprintf("-out:%s", join_paths(DEFAULT_OUT_DIR, {"medit"}))},
        os.args[1:],
    )
    log.infof("Executable written to %s", join_paths(DEFAULT_OUT_DIR, {"medit"}))
    when ODIN_OS == .Windows {
        if state.success && state.exit_code == 0 {
            copy_odin_vendored_dlls(DEFAULT_OUT_DIR)
        }
    }
    os.exit(state.exit_code)
}

// Dynamically linked libraries on Windows must sit next to the executable for
// the loader to find them
copy_odin_vendored_dlls :: proc(out_dir: []string) {
    DLLS :: [][]string{
        {"vendor", "sdl3", "SDL3.dll"},
        {"vendor", "sdl3", "ttf", "SDL3_ttf.dll"},
    }

    state, stdout, stderr, err := os.process_exec(
        {command = {"odin", "root"}},
        context.temp_allocator,
    )
    if err != nil || state.exit_code != 0 {
        log.errorf("Could not query the Odin root: %v %s", err, stderr)
        os.exit(1)
    }
    odin_root_dir := join_paths({strings.trim_space(string(stdout))})

    for parts in DLLS {
        src := join_paths({odin_root_dir}, parts)
        dst := join_paths(out_dir, {parts[len(parts) - 1]})
        if is_up_to_date(dst, src) do continue
        log.infof("Copying %s into %s",
            join_paths({"<odin-root>"}, parts),
            join_paths(out_dir, {parts[len(parts) - 1]}),
        )
        if copy_err := os.copy_file(dst, src); copy_err != nil {
            log.errorf("Could not copy %s: %v", src, copy_err)
            os.exit(1)
        }
    }
}

rebuild_builder :: proc() {
    log.infof("%s was modified, reboostrapping the build system...", BUILD_SRC_FILE)
    // Windows cannot overwrite a running executable, but it can rename it
    when ODIN_OS == .Windows {
        os.remove(OLD_BUILD_EXE_FILE)
        if err := os.rename(BUILD_EXE_FILE, OLD_BUILD_EXE_FILE); err != nil {
            log.errorf("Could not move %s aside: %v", BUILD_EXE_FILE, err)
            os.exit(1)
        }
    }
    state := process_run({
        "odin", "build", BUILD_SRC_FILE,
        "-file", "-show-timings", fmt.tprintf("-out:%s", BUILD_EXE_FILE),
    })
    if !state.success || state.exit_code != 0 {
        when ODIN_OS == .Windows {
            os.rename(OLD_BUILD_EXE_FILE, BUILD_EXE_FILE)
        }
        os.exit(state.exit_code)
    }
    log.infof("Builder executable written to %s", BUILD_EXE_FILE)
}

reexec_builder :: proc() -> ! {
    state := process_run({BUILD_EXE_FILE}, os.args[1:])
    os.exit(state.exit_code)
}

////////////////////////////////////////////////////////////////////////////////
/// General utilities
////////////////////////////////////////////////////////////////////////////////

setup_logger :: proc() -> log.Logger {
    opts: log.Options
    if terminal.is_terminal(os.stdout) {
        opts += {.Terminal_Color}
    }
    return log.Logger {
        procedure = logger_proc,
        lowest_level = .Debug,
        options = opts,
    }
}

logger_proc :: proc(
    data: rawptr,
    level: log.Level,
    text: string,
    options: log.Options,
    location := #caller_location,
) {
    DEBUG :: ansi.CSI + ansi.FAINT + ansi.SGR
    INFO :: ansi.CSI + ansi.BOLD + ansi.SGR
    WARNING :: ansi.CSI + ansi.BOLD + ansi.FG_YELLOW + ansi.SGR
    ERROR :: ansi.CSI + ansi.BOLD + ansi.FG_RED + ansi.SGR
    RESET :: ansi.CSI + ansi.RESET + ansi.SGR

    color :: proc(options: log.Options, seq: string) -> string {
        return .Terminal_Color in options ? seq : ""
    }

    switch level {
    case .Debug:
        fmt.eprintfln("%s-- %s%s", color(options, DEBUG), text, color(options, RESET))
    case .Info:
        fmt.eprintfln("%s-- %s%s", color(options, INFO), text, color(options, RESET))
    case .Warning:
        fmt.eprintfln("%s-- Warning: %s%s", color(options, WARNING), text, color(options, RESET))
    case .Error, .Fatal:
        fmt.eprintfln("%s-- Error: %s%s", color(options, ERROR), text, color(options, RESET))
    }
}

// Run a child process till its completion, sharing stdout and stderr
process_run :: proc(command: ..[]string) -> os.Process_State {
    cmds := make([dynamic]string, context.temp_allocator)
    for c in command {
        append(&cmds, ..c)
    }

    log.debugf("Running process: %v", cmds)

    proc_handle, err := os.process_start(
        {command = cmds[:], stdout = os.stdout, stderr = os.stderr},
    )
    ensure(err == nil)

    state, wait_err := os.process_wait(proc_handle)
    ensure(wait_err == nil)

    return state
}

// Return true if dst exists and is not older than src
is_up_to_date :: proc(dst, src: string) -> bool {
    dst_info, dst_err := os.stat(dst, context.temp_allocator)
    src_info, src_err := os.stat(src, context.temp_allocator)
    if dst_err != nil || src_err != nil do return false
    return time.diff(src_info.modification_time, dst_info.modification_time) >= 0
}

join_paths :: proc(parts: ..[]string) -> string {
    flat := make([dynamic]string, context.temp_allocator)
    for p in parts {
        append(&flat, ..p)
    }
    return filepath.join(flat[:]) or_else panic("out of memory")
}

