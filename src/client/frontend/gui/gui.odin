package gui

import "core:fmt"
import "core:time"

import "ext:clay"

ErrorCode :: enum {
    FailedToStart,
}

Error :: union {
    ErrorCode,
}

run :: proc() -> Error {
    fmt.println("Running in GUI mode")

    frontend: Frontend
    if !frontend_create(&frontend) do return .FailedToStart
    defer frontend_destroy(&frontend)

    if !frontend_ttf_setup(&frontend) do return .FailedToStart
    defer frontend_ttf_teardown(&frontend)

    frontend.running = true
    frontend_show(&frontend)

    perf_counter_periodic_report_start(&frontend, 1 * time.Second)
    defer perf_counter_periodic_report_stop(&frontend)

    greeting_text :: "😊😊😊😊😊😊ùùùù😊"

    for frontend.running {
        defer free_all(context.temp_allocator)
        reaction := frontend_handle_event(&frontend)
        if .RequestRender not_in reaction do continue

        clay.BeginLayout()
        render_commands := clay.EndLayout()

        frontend_clear(&frontend)
        sdl_clay_render_clay_commands(&frontend, &render_commands)
        frontend_draw_text(
            &frontend,
            greeting_text,
            .Editor,
            {0, 0},
            {255, 255, 255, 255},
        )
        frontend_render_frame(&frontend)
    }

    return nil
}
