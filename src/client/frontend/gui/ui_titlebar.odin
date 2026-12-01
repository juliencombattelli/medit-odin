package gui

import "core:c"

import sdl "vendor:sdl3"

import "medit:client/ui"

TitlebarHoveredButton :: enum {
    None,
    Minimize,
    Maximize,
    Close,
}

TitlebarState :: struct {
    hovered_button: TitlebarHoveredButton,
    minimize_button_rect: ui.Rect,
    maximize_button_rect: ui.Rect,
    close_button_rect: ui.Rect,
}

titlebar_init :: proc(window: ^sdl.Window) {
    when ODIN_OS == .Windows {
        // TODO
    } else {
        sdl.SetWindowHitTest(window, _handle_sdl_window_hit_test, nil)
    }
}

titlebar_update :: proc(gui: ^Gui, window_width: int)
{
    titlebar_recalc_button_rects(&gui.titlebar, window_width);

    mouse_position := gui.client_area.mouse.cursor_pos
    gui.titlebar.hovered_button = titlebar_button_at(
        ui.Point{cast(int)mouse_position.x, cast(int)mouse_position.y},
        &gui.titlebar);
}

titlebar_recalc_button_rects :: proc(
    titlebar: ^TitlebarState,
    window_width: int
) {
    titlebar.minimize_button_rect = ui.rect(
        x = window_width - cast(int)(theme.layout_settings.titlebar_button_width * 3),
        y = 0,
        w = cast(int)theme.layout_settings.titlebar_button_width,
        h = cast(int)theme.layout_settings.titlebar_height,
    );

    titlebar.maximize_button_rect = ui.rect(
        x = window_width - cast(int)(theme.layout_settings.titlebar_button_width * 2),
        y = 0,
        w = cast(int)theme.layout_settings.titlebar_button_width,
        h = cast(int)theme.layout_settings.titlebar_height,
    );

    titlebar.close_button_rect = ui.rect(
        x = window_width - cast(int)(theme.layout_settings.titlebar_button_width * 1),
        y = 0,
        w = cast(int)theme.layout_settings.titlebar_button_width,
        h = cast(int)theme.layout_settings.titlebar_height,
    );
}

titlebar_button_at :: proc(
    point: ui.Point,
    state: ^TitlebarState
) -> TitlebarHoveredButton {
    if (ui.contains(state.minimize_button_rect, point)) {
        return .Minimize;
    }
    if (ui.contains(state.maximize_button_rect, point)) {
        return .Maximize;
    }
    if (ui.contains(state.close_button_rect, point)) {
        return .Close;
    }
    return .None;
}

// TODO config stub, to be moved to a dedicated package
Theme :: struct {
    layout_settings: struct {
        dragged_tab_transparency: u8,
        titlebar_height: u32,
        titlebar_button_width: u32,
        window_resize_border: u32,
        scrollbar_size: u32,
        scrollbar_corner_radius: u32,
        panels_gap: u16,
        panels_corner_radius: struct {
            top_feft: f32,
            top_right: f32,
            bottom_left: f32,
            bottom_right: f32,
        },
    }
}
theme :: Theme{
    layout_settings = {
        scrollbar_corner_radius = 6,
        scrollbar_size = 12,
        dragged_tab_transparency = 0x9F,
        panels_gap = 8,
        panels_corner_radius = {8, 8, 8, 8},
        titlebar_height = 32,
        titlebar_button_width = 46,
        window_resize_border = 8,
    }
}

@(private = "file")
_handle_sdl_window_hit_test :: proc "c" (
    window: ^sdl.Window,
    _area: ^sdl.Point,
    _data: rawptr
) -> sdl.HitTestResult {
    // Meditor* medit = (Meditor*)_data;
    // Theme* theme = &medit->config.theme;
    area := sdl.Point{_area.x, _area.y}

    width: c.int = 0
    height: c.int = 0
    sdl.GetWindowSize(window, &width, &height);

    at_left      := area.x < cast(c.int)theme.layout_settings.window_resize_border;
    at_right     := area.x > width - cast(c.int)theme.layout_settings.window_resize_border;
    at_top       := area.y < cast(c.int)theme.layout_settings.titlebar_height / 4;
    at_title_bar := area.y < cast(c.int)theme.layout_settings.titlebar_height;
    at_bottom    := area.y > height - cast(c.int)theme.layout_settings.window_resize_border;

    hit_test := sdl.HitTestResult.NORMAL;

    if (at_top) {
        if (at_left) {
            hit_test = .RESIZE_TOPLEFT;
        } else if (at_right) {
            hit_test = .RESIZE_TOPRIGHT;
        } else {
            hit_test = .RESIZE_TOP;
        }
    } else if (at_bottom) {
        if (at_left) {
            hit_test = .RESIZE_BOTTOMLEFT;
        } else if (at_right) {
            hit_test = .RESIZE_BOTTOMRIGHT;
        } else {
            hit_test = .RESIZE_BOTTOM;
        }
    } else if (at_left) {
        hit_test = .RESIZE_LEFT;
    } else if (at_right) {
        hit_test = .RESIZE_RIGHT;
    } else if (at_title_bar) {
        // if (!medit_is_point_in_rect(area, medit->ui.titlebar_state.minimize_button_rect)
        //     && !medit_is_point_in_rect(area, medit->ui.titlebar_state.maximize_button_rect)
        //     && !medit_is_point_in_rect(area, medit->ui.titlebar_state.close_button_rect))
        // {
            hit_test = .DRAGGABLE;
        // }
    }

    // printf("Window hit test: %d\n", hit_test);

    return hit_test;
}
