package gui

import "core:c"

import sdl "vendor:sdl3"

import "ext:clay"

import "medit:client/ui"

TitlebarHoveredButton :: enum {
    // TODO add support for Restore button
    None,
    Minimize,
    Maximize,
    Close,
}

@(private="file")
to_ui_custom_element :: proc(button: TitlebarHoveredButton) -> ui.CustomElementKind {
    switch button {
    case .None:     return .Unknown
    case .Minimize: return .TitlebarButtonMinimize
    case .Maximize: return .TitlebarButtonMaximize
    case .Close:    return .TitlebarButtonClose
    }
    return .Unknown
}

TitlebarState :: struct {
    hovered_button:         TitlebarHoveredButton,
    pressed_button:         TitlebarHoveredButton,
    minimize_button_rect:   ui.Rect,
    maximize_button_rect:   ui.Rect,
    close_button_rect:      ui.Rect,
    dimmed:                 bool,
}

titlebar_init :: proc(frontend: ^Frontend) {
    when ODIN_OS == .Windows {
        titlebar_win32_init(frontend)
    } else {
        sdl.SetWindowHitTest(frontend.window, handle_sdl_window_hit_test, frontend)
    }
}

titlebar_update :: proc(frontend: ^Frontend) {
    titlebar_recalc_button_rects(frontend)

    mouse_position := frontend.client_area.mouse.cursor_pos
    frontend.titlebar.hovered_button = titlebar_button_at(mouse_position, &frontend.titlebar)

    // Apply titlebar control buttons actions
    if frontend.client_area.mouse.buttons[.Left].state == .ReleasedThisFrame {
        if (frontend.titlebar.hovered_button == .Minimize) {
            sdl.MinimizeWindow(frontend.window);
        }
        if (frontend.titlebar.hovered_button == .Maximize) {
            if .MAXIMIZED in sdl.GetWindowFlags(frontend.window) {
                sdl.RestoreWindow(frontend.window)
            } else {
                sdl.MaximizeWindow(frontend.window)
            }
        }
        if frontend.titlebar.hovered_button == .Close {
            frontend.medit.running = false
        }
    }
}

@(private="file")
titlebar_recalc_button_rects :: proc(frontend: ^Frontend) {
    titlebar := &frontend.titlebar
    theme := &frontend.medit.config.theme
    window_width := frontend.window_dimensions.size.x

    titlebar.minimize_button_rect = ui.rect(
        x = window_width - (theme.layout_settings.titlebar_button_width * 3),
        y = 0,
        w = theme.layout_settings.titlebar_button_width,
        h = theme.layout_settings.titlebar_height,
    )

    titlebar.maximize_button_rect = ui.rect(
        x = window_width - (theme.layout_settings.titlebar_button_width * 2),
        y = 0,
        w = theme.layout_settings.titlebar_button_width,
        h = theme.layout_settings.titlebar_height,
    )

    titlebar.close_button_rect = ui.rect(
        x = window_width - (theme.layout_settings.titlebar_button_width * 1),
        y = 0,
        w = theme.layout_settings.titlebar_button_width,
        h = theme.layout_settings.titlebar_height,
    )
}

@(private="file")
titlebar_button_at :: proc(
    point: ui.Point,
    state: ^TitlebarState,
) -> TitlebarHoveredButton {
    if (ui.contains(state.minimize_button_rect, point)) {
        return .Minimize
    }
    if (ui.contains(state.maximize_button_rect, point)) {
        return .Maximize
    }
    if (ui.contains(state.close_button_rect, point)) {
        return .Close
    }
    return .None
}

@(private="file")
layout_titlebar_icon :: proc(frontend: ^Frontend, icon: TitlebarHoveredButton) {
    text_color := frontend.medit.config.theme.color_scheme.editor_fg
    ui_element := new(ui.CustomElementData, context.temp_allocator)
    ui_element.kind = to_ui_custom_element(icon)
    if clay.UI()({
        layout = {
            sizing = {
                width = clay.SizingFixed(10),
                height = clay.SizingFixed(10),
            },
        },
        backgroundColor = to_clay_color(text_color),
        custom = {customData = ui_element},
    }) {}
}

@(private="file")
layout_titlebar_ctrl_button :: proc(
    frontend:       ^Frontend,
    id:             clay.ElementId,
    button:         TitlebarHoveredButton,
    inactive_color: ui.Color,
    hovered_color:  ui.Color,
) {
    theme := &frontend.medit.config.theme
    button_layout := clay.LayoutConfig{
        sizing = {
            width = clay.SizingFixed(f32(theme.layout_settings.titlebar_button_width)),
            height = clay.SizingGrow({}),
        },
        childAlignment = {x = .Center, y = .Center},
    }

    if clay.UI()({id = id,
        layout = button_layout,
        backgroundColor = to_clay_color(inactive_color),
    }) {
        hovered := frontend.client_area.mouse.is_inside_window && clay.Hovered()
        if !hovered {
            layout_titlebar_icon(frontend, button)
        } else if clay.UI()({
            // Drawn above the dimming overlay so a hovered button keeps its colors when the window is unfocused
            layout = button_layout,
            backgroundColor = to_clay_color(hovered_color),
            floating = {
                attachTo = .Parent,
                zIndex = TITLEBAR_HOVERED_BUTTON_Z_INDEX,
                pointerCaptureMode = .Passthrough,
            },
        }) {
            layout_titlebar_icon(frontend, button)
        }
    }
}

@(private="file")
layout_titlebar_menubar :: proc(frontend: ^Frontend) {
    theme := &frontend.medit.config.theme
    if clay.UI()({id = clay.ID("titlebar_menubar"),
        layout = {
            childGap = 16,
            padding = {left = 16},
        },
        floating = {
            attachTo = .Parent,
            attachment = {element = .LeftCenter, parent = .LeftCenter},
        },
    }) {
        clay.Text("File", clay.TextConfig({
            fontId = u16(FontId.Ui),
            textColor = to_clay_color(theme.color_scheme.titlebar_text_fg),
        }))
        clay.Text("Edit", clay.TextConfig({
            fontId = u16(FontId.Ui),
            textColor = to_clay_color(theme.color_scheme.titlebar_text_fg),
        }))
        clay.Text("Help", clay.TextConfig({
            fontId = u16(FontId.Ui),
            textColor = to_clay_color(theme.color_scheme.titlebar_text_fg),
        }))
    }
}

@(private="file")
layout_titlebar_window_title :: proc(frontend: ^Frontend) {
    theme := &frontend.medit.config.theme
    if clay.UI()({id = clay.ID("titlebar_window_title"),
        floating = {
            attachTo = .Parent,
            attachment = {element = .CenterCenter, parent = .CenterCenter},
        },
    }) {
        clay.Text("medit", clay.TextConfig({
            fontId = u16(FontId.Ui),
            textColor = to_clay_color(theme.color_scheme.titlebar_text_fg),
        }))
    }
}

@(private="file")
layout_titlebar_ctrl_buttons :: proc(frontend: ^Frontend) {
    theme := &frontend.medit.config.theme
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
        layout_titlebar_ctrl_button(frontend, clay.ID("titlebar_ctrl_button_min"), .Minimize,
            theme.color_scheme.titlebar_ctrl_button_minimize_inactive,
            theme.color_scheme.titlebar_ctrl_button_minimize_hovered)
        layout_titlebar_ctrl_button(frontend, clay.ID("titlebar_ctrl_button_max"), .Maximize,
            theme.color_scheme.titlebar_ctrl_button_maximize_inactive,
            theme.color_scheme.titlebar_ctrl_button_maximize_hovered)
        layout_titlebar_ctrl_button(frontend, clay.ID("titlebar_ctrl_button_close"), .Close,
            theme.color_scheme.titlebar_ctrl_button_close_inactive,
            theme.color_scheme.titlebar_ctrl_button_close_hovered)
    }
}

@(private="file")
layout_titlebar_dimming_overlay :: proc(frontend: ^Frontend) {
    theme := &frontend.medit.config.theme
    if clay.UI()({id = clay.ID("titlebar_dimming_overlay"),
        layout = {
            sizing = {
                width = clay.SizingGrow({}),
                height = clay.SizingGrow({}),
            },
        },
        backgroundColor = to_clay_color(theme.color_scheme.titlebar_dimming_overlay),
        floating = {
            attachTo = .Parent,
            zIndex = TITLEBAR_DIMMING_OVERLAY_Z_INDEX,
            pointerCaptureMode = .Passthrough,
        },
    }) {}
}

@(private="file")
TITLEBAR_DIMMING_OVERLAY_Z_INDEX :: 1
@(private="file")
TITLEBAR_HOVERED_BUTTON_Z_INDEX :: TITLEBAR_DIMMING_OVERLAY_Z_INDEX + 1

layout_titlebar :: proc(frontend: ^Frontend) {
    theme := &frontend.medit.config.theme
    if clay.UI()({id = clay.ID("titlebar"),
        layout = {
            sizing = {
                width = clay.SizingGrow({}),
                height = clay.SizingFixed(f32(theme.layout_settings.titlebar_height)),
            },
        },
        backgroundColor = to_clay_color(theme.color_scheme.tab_bar_bg),
    }) {
        layout_titlebar_menubar(frontend)
        layout_titlebar_window_title(frontend)
        layout_titlebar_ctrl_buttons(frontend)
        if frontend.titlebar.dimmed {
            layout_titlebar_dimming_overlay(frontend)
        }
    }
}

@(private="file")
handle_sdl_window_hit_test :: proc "c" (
    window: ^sdl.Window,
    _area: ^sdl.Point,
    _data: rawptr
) -> sdl.HitTestResult {
    frontend := cast(^Frontend)_data
    theme := &frontend.medit.config.theme
    area := ui.Point{int(_area.x), int(_area.y)}
    window_flags := sdl.GetWindowFlags(window)

    if .FULLSCREEN in window_flags do return .NORMAL

    w, h: c.int
    sdl.GetWindowSize(window, &w, &h)

    width := int(w)
    height := int(h)

    at_left      := area.x < theme.layout_settings.window_resize_border
    at_right     := area.x > width - theme.layout_settings.window_resize_border
    at_top       := area.y < theme.layout_settings.titlebar_height / 4
    at_title_bar := area.y < theme.layout_settings.titlebar_height
    at_bottom    := area.y > height - theme.layout_settings.window_resize_border

    hit_test := sdl.HitTestResult.NORMAL

    if .MAXIMIZED not_in window_flags {
        if (at_top) {
            if (at_left) {
                hit_test = .RESIZE_TOPLEFT
            } else if (at_right) {
                hit_test = .RESIZE_TOPRIGHT
            } else {
                hit_test = .RESIZE_TOP
            }
        } else if (at_bottom) {
            if (at_left) {
                hit_test = .RESIZE_BOTTOMLEFT
            } else if (at_right) {
                hit_test = .RESIZE_BOTTOMRIGHT
            } else {
                hit_test = .RESIZE_BOTTOM
            }
        } else if (at_left) {
            hit_test = .RESIZE_LEFT
        } else if (at_right) {
            hit_test = .RESIZE_RIGHT
        }
    }

    at_ctrl_button :=
        ui.contains(frontend.titlebar.minimize_button_rect, area) ||
        ui.contains(frontend.titlebar.maximize_button_rect, area) ||
        ui.contains(frontend.titlebar.close_button_rect, area)
    if at_title_bar && !at_ctrl_button && hit_test == .NORMAL {
        hit_test = .DRAGGABLE
    }

    return hit_test
}
