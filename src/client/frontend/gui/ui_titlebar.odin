package gui

import "ext:clay"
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

titlebar_update :: proc(frontend: ^Frontend, window_width: int)
{
    titlebar_recalc_button_rects(&frontend.gui.titlebar, window_width);

    mouse_position := frontend.gui.client_area.mouse.cursor_pos
    frontend.gui.titlebar.hovered_button = titlebar_button_at(mouse_position, &frontend.gui.titlebar);
}

titlebar_recalc_button_rects :: proc(
    titlebar: ^TitlebarState,
    window_width: int
) {
    titlebar.minimize_button_rect = ui.rect(
        x = window_width - (theme.layout_settings.titlebar_button_width * 3),
        y = 0,
        w = theme.layout_settings.titlebar_button_width,
        h = theme.layout_settings.titlebar_height,
    );

    titlebar.maximize_button_rect = ui.rect(
        x = window_width - (theme.layout_settings.titlebar_button_width * 2),
        y = 0,
        w = theme.layout_settings.titlebar_button_width,
        h = theme.layout_settings.titlebar_height,
    );

    titlebar.close_button_rect = ui.rect(
        x = window_width - (theme.layout_settings.titlebar_button_width * 1),
        y = 0,
        w = theme.layout_settings.titlebar_button_width,
        h = theme.layout_settings.titlebar_height,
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

select_titlebar_ctrl_button_color :: proc(
    frontend: ^Frontend,
    inactive: ui.Color,
    hovered: ui.Color,
) -> clay.Color
{
    if frontend.gui.client_area.mouse.is_inside_window && clay.Hovered() {
         return to_clay_color(hovered);
    }
    return to_clay_color(inactive)
}


layout_titlebar :: proc(frontend: ^Frontend) {
    if clay.UI()({id = clay.ID("titlebar"),
        layout = {
            sizing = {
                width = clay.SizingGrow({}),
                height = clay.SizingFixed(f32(theme.layout_settings.titlebar_height)),
            },
        },
        backgroundColor = to_clay_color(theme.color_scheme.tab_bar_bg),
    }) {
        if clay.UI()({id = clay.ID("titlebar_ctrl_buttons"),
            layout = {
                sizing = {
                    width = clay.SizingGrow({}),
                    height = clay.SizingGrow({}),
                },
            },
        }) {
            if clay.UI()({id = clay.ID("titlebar_filler"),
                layout = {
                    sizing = {
                        width = clay.SizingGrow({}),
                        height = clay.SizingGrow({}),
                    },
                },
            }) {}
            if clay.UI()({id = clay.ID("titlebar_ctrl_button_min"),
                layout = {
                    sizing = {
                        width = clay.SizingFixed(f32(theme.layout_settings.titlebar_button_width)),
                        height = clay.SizingGrow({}),
                    },
                },
                backgroundColor = select_titlebar_ctrl_button_color(frontend,
                    theme.color_scheme.titlebar_ctrl_button_minimize_inactive,
                    theme.color_scheme.titlebar_ctrl_button_minimize_hovered),
            }) {}
            if clay.UI()({id = clay.ID("titlebar_ctrl_button_max"),
                layout = {
                    sizing = {
                        width = clay.SizingFixed(f32(theme.layout_settings.titlebar_button_width)),
                        height = clay.SizingGrow({}),
                    },
                },
                backgroundColor = select_titlebar_ctrl_button_color(frontend,
                    theme.color_scheme.titlebar_ctrl_button_maximize_inactive,
                    theme.color_scheme.titlebar_ctrl_button_maximize_hovered),
            }) {}
            if clay.UI()({id = clay.ID("titlebar_ctrl_button_close"),
                layout = {
                    sizing = {
                        width = clay.SizingFixed(f32(theme.layout_settings.titlebar_button_width)),
                        height = clay.SizingGrow({}),
                    },
                },
                backgroundColor = select_titlebar_ctrl_button_color(frontend,
                    theme.color_scheme.titlebar_ctrl_button_close_inactive,
                    theme.color_scheme.titlebar_ctrl_button_close_hovered),
            }) {}
        }
    }
}

// TODO config stub, to be moved to a dedicated package
Theme :: struct {
    color_scheme: struct {
        editor_fg: ui.Color,
        editor_bg: ui.Color,
        line_number: ui.Color,
        line_number_current: ui.Color,
        sidebar_bg: ui.Color,
        cursor: ui.Color,
        menu_bar_bg: ui.Color,
        status_bar_bg: ui.Color,
        tab_bar_bg: ui.Color,
        tab_bar_bg_hovered: ui.Color,
        tab_bar_bg_displayed: ui.Color,
        bottom_panel_bg: ui.Color,
        panel_border: ui.Color,
        scrollbar_thumb_inactive: ui.Color,
        scrollbar_thumb_hovered: ui.Color,
        scrollbar_thumb_active: ui.Color,
        titlebar_ctrl_button_minimize_inactive: ui.Color,
        titlebar_ctrl_button_minimize_hovered: ui.Color,
        titlebar_ctrl_button_maximize_inactive: ui.Color,
        titlebar_ctrl_button_maximize_hovered: ui.Color,
        titlebar_ctrl_button_close_inactive: ui.Color,
        titlebar_ctrl_button_close_hovered: ui.Color,
    },
    layout_settings: struct {
        dragged_tab_transparency: u8,
        titlebar_height: int,
        titlebar_button_width: int,
        window_resize_border: int,
        scrollbar_size: int,
        scrollbar_corner_radius: int,
        panels_gap: int,
        panels_corner_radius: struct {
            top_feft: f32,
            top_right: f32,
            bottom_left: f32,
            bottom_right: f32,
        },
    },
}
theme := Theme{
    color_scheme = {
        editor_fg = ui.color_from_u32(0xD4D4D4FF),
        editor_bg = ui.color_from_u32(0x1F1F1FFF),
        line_number = ui.color_from_u32(0x6e7681FF),
        line_number_current = ui.color_from_u32(0xD4D4D4FF),
        sidebar_bg = ui.color_from_u32(0x181818FF),
        cursor = ui.color_from_u32(0xD4D4D4FF),
        menu_bar_bg = ui.color_from_u32(0x181818FF),
        status_bar_bg = ui.color_from_u32(0x181818FF),
        tab_bar_bg = ui.color_from_u32(0x181818FF),
        tab_bar_bg_hovered = ui.color_from_u32(0x1F1F1FFF),
        // TODO dark blue while we don't have the accent bar
        tab_bar_bg_displayed = ui.color_from_u32(0x00001FFF),
        bottom_panel_bg = ui.color_from_u32(0x181818FF),
        panel_border = ui.color_from_u32(0x2B2B2BFF),
        scrollbar_thumb_inactive = ui.color_from_u32(0xFFFFFF1F),
        scrollbar_thumb_hovered = ui.color_from_u32(0xFFFFFF3F),
        scrollbar_thumb_active = ui.color_from_u32(0xFFFFFF5F),
        titlebar_ctrl_button_minimize_inactive = ui.color_from_u32(0x1F1F1FFF),
        titlebar_ctrl_button_minimize_hovered = ui.color_from_u32(0x3D3D3DFF),
        titlebar_ctrl_button_maximize_inactive = ui.color_from_u32(0x1F1F1FFF),
        titlebar_ctrl_button_maximize_hovered = ui.color_from_u32(0x3D3D3DFF),
        titlebar_ctrl_button_close_inactive = ui.color_from_u32(0x1F1F1FFF),
        titlebar_ctrl_button_close_hovered = ui.color_from_u32(0xE81123FF),
    },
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
    area := ui.Point{int(_area.x), int(_area.y)}

    w, h: c.int
    sdl.GetWindowSize(window, &w, &h);

    width := int(w)
    height := int(h)

    at_left      := area.x < theme.layout_settings.window_resize_border;
    at_right     := area.x > width - theme.layout_settings.window_resize_border;
    at_top       := area.y < theme.layout_settings.titlebar_height / 4;
    at_title_bar := area.y < theme.layout_settings.titlebar_height;
    at_bottom    := area.y > height - theme.layout_settings.window_resize_border;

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
