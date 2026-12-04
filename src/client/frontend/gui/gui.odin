package gui

import "core:fmt"
import "core:time"

import "medit:client"

ErrorCode :: enum {
    FailedToStart,
}

Error :: union {
    ErrorCode,
}

run :: proc(medit: ^client.Medit) -> Error {
    fmt.println("Running in GUI mode")

    frontend := Frontend {
        medit = medit,
    }

    if !frontend_create(&frontend) do return .FailedToStart
    defer frontend_destroy(&frontend)

    if !frontend_ttf_setup(&frontend) do return .FailedToStart
    defer frontend_ttf_teardown(&frontend)

    frontend.medit.running = true
    frontend_show(&frontend)

    perf_counter_periodic_report_start(&frontend, 1 * time.Second)
    defer perf_counter_periodic_report_stop(&frontend)

    for frontend.medit.running {
        defer free_all(context.temp_allocator)
        reaction := frontend_handle_event(&frontend)
        if .RequestRender not_in reaction do continue

        frontend_update(&frontend)
        frontend_clear(&frontend)
        frontend_draw_frame(&frontend)
        frontend_render_frame(&frontend)
    }

    return nil
}
