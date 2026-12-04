#+private
package gui

import "core:c"
import "core:fmt"

import sdl "vendor:sdl3"
import sdl_ttf "vendor:sdl3/ttf"

import "ext:clay"

import kb "medit:client/keybind"
import "medit:util/perf"
import "medit:client/ui"

Gui :: struct {
    client_area: ui.ClientAreaState,
    titlebar: TitlebarState,
}

Frontend :: struct {
    window:             ^sdl.Window,
    renderer:           ^sdl.Renderer,
    perf_counter:       perf.Counter,
    perf_counter_timer: sdl.TimerID,
    text_engine:        ^sdl_ttf.TextEngine,
    text_cache:         [FontId]^sdl_ttf.Text,
    fonts:              [FontId]Font,
    gui:                Gui,
    render_commands:    clay.ClayArray(clay.RenderCommand),
    // TODO move into a core editor struct
    running:            bool,
    keybinds:           kb.Keybinds,
}

frontend_create :: proc(frontend: ^Frontend) -> (ok: bool) {
    defer if !ok do frontend_destroy(frontend)

    sdl_ensure(sdl.Init({.VIDEO}), "SDL_Init") or_return

    frontend.window = sdl.CreateWindow("medit", 800, 600,
        {.HIDDEN, .BORDERLESS, .RESIZABLE})
    sdl_ensure(frontend.window != nil, "SDL_CreateWIndow") or_return

    frontend.renderer = sdl.CreateRenderer(frontend.window, nil)
    sdl_ensure(frontend.renderer != nil, "SDL_CreateRenderer") or_return

    titlebar_init(frontend.window)

    frontend_clay_init(frontend)

    return true
}

frontend_destroy :: proc(frontend: ^Frontend) {
    sdl.DestroyRenderer(frontend.renderer)
    sdl.DestroyWindow(frontend.window)
    sdl.Quit()
}

frontend_show :: proc(frontend: ^Frontend) -> (ok: bool) {
    sdl_ensure(sdl.ShowWindow(frontend.window), "") or_return
    return true
}

WAIT_FOR_EVENT_TIMEOUT_MS :: 100

EventReaction :: enum {
    RequestRender,
}

EventReactionSet :: bit_set[EventReaction]

frontend_handle_event :: proc(frontend: ^Frontend) -> EventReactionSet {
    if sdl.WaitEventTimeout(nil, WAIT_FOR_EVENT_TIMEOUT_MS) {
        perf.counter_frame_begin(&frontend.perf_counter)
        event: sdl.Event
        for sdl.PollEvent(&event) {
            frontend_dispatch_event(frontend, &event)
        }
        return {.RequestRender}
    }
    return {}
}

frontend_dispatch_event :: proc(frontend: ^Frontend, event: ^sdl.Event) {
    #partial switch event.type {
    case .QUIT: frontend.running = false
    case .WINDOW_RESIZED:
    case .KEY_DOWN:
        keybind_event := key_translate_event(event)
        if handled := kb.handle_event(&frontend.keybinds, &keybind_event); handled == true do break
        // TODO handle key press not handled by keybinds (unbindable keys)
    case .TEXT_INPUT:
    case .KEYMAP_CHANGED:
    case .MOUSE_WHEEL:
    }
}

frontend_update :: proc(frontend: ^Frontend) {
    clay.SetLayoutDimensions({800, 600}) // TODO get screen size

    mouse_buttons := frontend_get_mouse_state(frontend.window, &frontend.gui.client_area.mouse);
    cursor_pos := frontend.gui.client_area.mouse.cursor_pos
    clay.SetPointerState(ui.to_clay_vector2(cursor_pos),
        frontend.gui.client_area.mouse.buttons[.Left].state >= .Pressed);

    titlebar_update(frontend, 800)

    clay.BeginLayout()
    layout_titlebar(frontend)
    frontend.render_commands = clay.EndLayout()
}

frontend_clear :: proc(frontend: ^Frontend) {
    color := theme.color_scheme.editor_bg;
    sdl.SetRenderDrawColor(frontend.renderer, color.r, color.g, color.b, color.a);
    sdl.RenderClear(frontend.renderer)
}

frontend_draw_frame :: proc(frontend: ^Frontend) {
    frontend_clay_render_commands(frontend)

    greeting_text :: "😊 Medit 😊"
    frontend_draw_text(
        frontend,
        greeting_text,
        .Editor,
        {0, 0},
        {255, 255, 255, 255},
    )
}

frontend_render_frame :: proc(frontend: ^Frontend) {
    sdl.RenderPresent(frontend.renderer)
    perf.counter_frame_end(&frontend.perf_counter)
}

frontend_draw_text :: proc(
    frontend: ^Frontend,
    text: string,
    font_id: FontId,
    position: ui.Point,
    color: ui.Color,
) {
    if len(text) == 0 do return
    text_cache := frontend.text_cache[font_id]
    font := frontend.fonts[font_id]
    sdl_ttf.SetTextFont(text_cache, font.main)
    sdl_ttf.SetTextString(text_cache, raw_data(text), len(text))
    sdl_ttf.SetTextColor(text_cache, color.r, color.g, color.b, color.a)
    sdl_ttf.DrawRendererText(
        text_cache,
        f32(position.x),
        f32(position.y + font.line_centering_offset),
    )
}

frontend_get_mouse_state :: proc(window: ^sdl.Window, mouse_state: ^ui.MouseState) -> sdl.MouseButtonFlags {
    // Use SDL_GetGlobalMouseState as SDL_GetMouseState may not get an up-to-date state when mouse is over custom window
    // decorations on Windows

    gx, gy: c.float;
    mouse_buttons := sdl.GetGlobalMouseState(&gx, &gy);

    wx, wy: c.int;
    sdl.GetWindowPosition(window, &wx, &wy);
    ww, wh: c.int;
    sdl.GetWindowSize(window, &ww, &wh);

    mouse_state.cursor_pos.x = int(gx - c.float(wx));
    mouse_state.cursor_pos.y = int(gy - c.float(wy));

    mouse_state.is_inside_window = ui.contains(
        ui.rectf(f32(wx), f32(wy), f32(ww), f32(wh)),
        ui.pointf(gx, gy),
    );

    // printf("mouse_buttons=%u, x=%f, y=%f, inside? %s\n",
    //     mouse_buttons, mouse_state->pos.x, mouse_state->pos.y, mouse_state->is_inside_window ? "yes" : "no");

    return mouse_buttons;
}
