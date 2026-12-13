package gui

import "base:runtime"

import "core:c"
import "core:fmt"

import sdl "vendor:sdl3"

import "ext:clay"

import "medit:client/ui"

// Regions of the titlebar that can't be used to drag the window
TitlebarRegionKind :: enum {
    Interactive,
    Minimize,
    Maximize,
    Close,
}

@(private="file")
to_ui_custom_element :: proc(region: TitlebarRegionKind) -> ui.CustomElementKind {
    switch region {
    case .Interactive:  return .Unknown
    case .Minimize:     return .TitlebarButtonMinimize
    case .Maximize:     return .TitlebarButtonMaximize
    case .Close:        return .TitlebarButtonClose
    }
    return .Unknown
}

TitlebarRegion :: struct {
    id:   clay.ElementId,
    kind: TitlebarRegionKind,
    rect: ui.Rect,
}

TitlebarState :: struct {
    regions:        [dynamic]TitlebarRegion,
    hovered_region: Maybe(TitlebarRegionKind),
    dimmed:         bool,
}

titlebar_mark_region :: proc(
    frontend:   ^Frontend,
    id:         clay.ElementId,
    kind:       TitlebarRegionKind,
) {
    append(&frontend.titlebar.regions, TitlebarRegion{id = id, kind = kind})
}

titlebar_resolve_regions_rect :: proc(frontend: ^Frontend) {
    for &r in frontend.titlebar.regions {
        data := clay.GetElementData(r.id)
        if !data.found do continue
        bb := data.boundingBox
        r.rect = ui.rect(
            x = int(bb.x),
            y = int(bb.y),
            w = int(bb.width),
            h = int(bb.height),
        )
    }
}

titlebar_region_at :: proc "contextless" (
    titlebar: ^TitlebarState,
    p:        ui.Point
) -> (TitlebarRegionKind, bool) {
    for r in titlebar.regions {
        if ui.contains(r.rect, p) do return r.kind, true
    }
    return {}, false
}

titlebar_init :: proc(frontend: ^Frontend) {
    when ODIN_OS == .Windows {
        titlebar_win32_init(frontend)
    } else {
        sdl.SetWindowHitTest(frontend.window, handle_sdl_window_hit_test, frontend)
    }
}

titlebar_update :: proc(frontend: ^Frontend) {
    mouse_position := frontend.client_area.mouse.cursor_pos
    frontend.titlebar.hovered_region = nil
    if region, is_region := titlebar_region_at(&frontend.titlebar, mouse_position); is_region {
        frontend.titlebar.hovered_region = region
    }

    // Apply titlebar control buttons actions
    if frontend.client_area.mouse.buttons[.Left].state == .ReleasedThisFrame {
        if (frontend.titlebar.hovered_region == .Minimize) {
            sdl.MinimizeWindow(frontend.window);
        }
        if (frontend.titlebar.hovered_region == .Maximize) {
            if .MAXIMIZED in sdl.GetWindowFlags(frontend.window) {
                sdl.RestoreWindow(frontend.window)
            } else {
                sdl.MaximizeWindow(frontend.window)
            }
        }
        if frontend.titlebar.hovered_region == .Close {
            frontend.medit.running = false
        }
    }
}

@(private="file")
layout_titlebar_icon :: proc(frontend: ^Frontend, icon: TitlebarRegionKind) {
    text_color := frontend.medit.config.theme.color_scheme.editor_fg
    ui_element := new(ui.CustomElementData, context.temp_allocator)
    ui_element.kind = to_ui_custom_element(icon)
    if ui_element.kind == .TitlebarButtonMaximize && .MAXIMIZED in sdl.GetWindowFlags(frontend.window) {
        ui_element.kind = .TitlebarButtonRestore
    }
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
    region:         TitlebarRegionKind,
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
        titlebar_mark_region(frontend, id, region)
        hovered := frontend.client_area.mouse.is_inside_window && clay.Hovered()
        if !hovered {
            layout_titlebar_icon(frontend, region)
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
            layout_titlebar_icon(frontend, region)
        }
    }
}

layout_menu_item :: proc(frontend: ^Frontend, $label: string) {
    theme := &frontend.medit.config.theme
    id := clay.ID(label)
    if clay.UI()({id = id, layout = {padding = {left = 6, right = 6}}}) {
        titlebar_mark_region(frontend, id, .Interactive)
        clay.Text(label, clay.TextConfig({
            fontId = u16(FontId.Ui),
            textColor = to_clay_color(theme.color_scheme.titlebar_text_fg),
        }))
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
        layout_menu_item(frontend, "File")
        layout_menu_item(frontend, "Edit")
        layout_menu_item(frontend, "Help")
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

    if at_title_bar {
        context = runtime.default_context()
        reg, hit := titlebar_region_at(&frontend.titlebar, area)
        fmt.printfln("region hit? %v : %v", hit, reg)
        if !hit {
            hit_test = .DRAGGABLE
        }
    }

    return hit_test
}
