package client

import "ui"
import kb "keybind"

ColorScheme :: struct {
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
    dragged_tab_transparency: u8,
    bottom_panel_bg: ui.Color,
    panel_border: ui.Color,
    scrollbar_thumb_inactive: ui.Color,
    scrollbar_thumb_hovered: ui.Color,
    scrollbar_thumb_active: ui.Color,
    titlebar_bg: ui.Color,
    titlebar_text_fg: ui.Color,
    titlebar_menu_item_hovered: ui.Color,
    titlebar_ctrl_button_minimize_inactive: ui.Color,
    titlebar_ctrl_button_minimize_hovered: ui.Color,
    titlebar_ctrl_button_maximize_inactive: ui.Color,
    titlebar_ctrl_button_maximize_hovered: ui.Color,
    titlebar_ctrl_button_close_inactive: ui.Color,
    titlebar_ctrl_button_close_hovered: ui.Color,
    titlebar_dimming_overlay: ui.Color,
    window_outline: ui.Color,
}

LayoutMetrics :: struct {
    window_resize_border: int,
    window_corner_radius: int,
    titlebar_height: int,
    titlebar_button_width: int,
    titlebar_menu_item_corner_radius: int,
    titlebar_menu_item_horiz_padding: int,
    titlebar_menu_item_vert_padding: int,
    scrollbar_size: int,
    scrollbar_corner_radius: int,
    panels_gap: int,
    panels_corner_radius_top_left: int,
    panels_corner_radius_top_right: int,
    panels_corner_radius_bottom_left: int,
    panels_corner_radius_bottom_right: int,
}

Theme :: struct {
    color_scheme: ColorScheme,
    layout_metrics: LayoutMetrics,
}

Config :: struct {
    // Window and font sizes are in pixels at 100% scale: they are scaled to the display
    window_width: int,
    window_height: int,
    ui_font_size: f32,
    ui_font_name: string,
    ui_font_path: string,
    editor_font_size: f32,
    editor_font_name: string,
    editor_font_path: string,
    theme: Theme,
}

Medit :: struct {
    config: Config,
    running: bool,
    keybinds: kb.Keybinds,
}

default_config :: proc() -> Config {
    when ODIN_OS == .Windows {
        DEFAULT_UI_FONT_NAME :: "Segoe UI"
        DEFAULT_EDITOR_FONT_NAME :: "Consolas"
    } else {
        // Symbolic names used by fontconfig
        DEFAULT_UI_FONT_NAME :: "sans-serif"
        DEFAULT_EDITOR_FONT_NAME :: "monospace"
    }
    return {
        window_width = 800,
        window_height = 600,
        ui_font_size = 13,
        ui_font_name = DEFAULT_UI_FONT_NAME,
        editor_font_size = 14,
        editor_font_name = DEFAULT_EDITOR_FONT_NAME,
        theme = {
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
                dragged_tab_transparency = 0x9F,
                bottom_panel_bg = ui.color_from_u32(0x181818FF),
                panel_border = ui.color_from_u32(0x2B2B2BFF),
                scrollbar_thumb_inactive = ui.color_from_u32(0xFFFFFF1F),
                scrollbar_thumb_hovered = ui.color_from_u32(0xFFFFFF3F),
                scrollbar_thumb_active = ui.color_from_u32(0xFFFFFF5F),
                titlebar_bg = ui.color_from_u32(0x181818FF),
                titlebar_text_fg = ui.color_from_u32(0xD4D4D4FF),
                titlebar_menu_item_hovered = ui.color_from_u32(0x2D2D2DFF),
                titlebar_ctrl_button_minimize_inactive = ui.color_from_u32(0x181818FF),
                titlebar_ctrl_button_minimize_hovered = ui.color_from_u32(0x3D3D3DFF),
                titlebar_ctrl_button_maximize_inactive = ui.color_from_u32(0x181818FF),
                titlebar_ctrl_button_maximize_hovered = ui.color_from_u32(0x3D3D3DFF),
                titlebar_ctrl_button_close_inactive = ui.color_from_u32(0x181818FF),
                titlebar_ctrl_button_close_hovered = ui.color_from_u32(0xE81123FF),
                titlebar_dimming_overlay = ui.color_from_u32(0x18181880),
                window_outline = ui.color_from_u32(0x3F3F3FFF)
            },
            layout_metrics = {
                window_resize_border = 8,
                window_corner_radius = 12,
                titlebar_height = 42,
                titlebar_button_width = 56,
                titlebar_menu_item_corner_radius = 6,
                titlebar_menu_item_horiz_padding = 8,
                titlebar_menu_item_vert_padding = 4,
                scrollbar_size = 12,
                scrollbar_corner_radius = 6,
                panels_gap = 8,
                panels_corner_radius_top_left = 8,
                panels_corner_radius_top_right = 8,
                panels_corner_radius_bottom_left = 8,
                panels_corner_radius_bottom_right = 8,
            },
        },
    }
}
