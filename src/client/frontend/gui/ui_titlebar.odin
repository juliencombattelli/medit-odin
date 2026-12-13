package gui

import "core:c"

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
    pressed_region: Maybe(TitlebarRegionKind),
    dimmed:         bool,

    // A press in the drag area becomes a window move once the pointer travels far enough
    drag_pending:   bool,
    drag_origin:    ui.Point,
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
    } else when ODIN_OS == .Linux {
        titlebar_linux_init(frontend)
    }
}

titlebar_deinit :: proc(frontend: ^Frontend) {
    when ODIN_OS == .Linux do titlebar_linux_deinit()
}

titlebar_update :: proc(frontend: ^Frontend) {
    mouse_position := frontend.client_area.mouse.cursor_pos
    frontend.titlebar.hovered_region = nil
    if region, is_region := titlebar_region_at(&frontend.titlebar, mouse_position); is_region {
        frontend.titlebar.hovered_region = region
    }

    // A button acts when pressed and released on it, not when a drag that started elsewhere (e.g. a window move,
    // during which the layout can be stale) ends over it
    t := &frontend.titlebar
    #partial switch frontend.client_area.mouse.buttons[.Left].state {
    case .PresedThisFrame:
        t.pressed_region = t.hovered_region
    case .ReleasedThisFrame:
        pressed, was_pressed := t.pressed_region.?
        hovered, is_hovered := t.hovered_region.?
        t.pressed_region = nil
        if !was_pressed || !is_hovered || pressed != hovered do break
        #partial switch hovered {
        case .Minimize: sdl.MinimizeWindow(frontend.window)
        case .Maximize: titlebar_toggle_maximize(frontend)
        case .Close:    frontend.medit.running = false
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

titlebar_toggle_maximize :: proc "contextless" (frontend: ^Frontend) {
    if .MAXIMIZED in sdl.GetWindowFlags(frontend.window) {
        sdl.RestoreWindow(frontend.window)
    } else {
        sdl.MaximizeWindow(frontend.window)
    }
}

// Whether `pos` is in the titlebar but not on an interactive element
titlebar_is_drag_area :: proc "contextless" (frontend: ^Frontend, pos: ui.Point) -> bool {
    if pos.y >= frontend.medit.config.theme.layout_settings.titlebar_height do return false
    _, is_region := titlebar_region_at(&frontend.titlebar, pos)
    return !is_region
}

// Distance the pointer must travel with the button held before a press in the drag area moves the window
@(private="file")
DRAG_THRESHOLD :: 4

// Handles presses in the drag area that SDL delivers as regular mouse events (on Windows they never reach SDL,
// the titlebar is handled natively through WM_NCHITTEST)
titlebar_handle_event :: proc(frontend: ^Frontend, event: ^sdl.Event) {
    when ODIN_OS != .Windows {
        t := &frontend.titlebar
        #partial switch event.type {
        case .MOUSE_BUTTON_DOWN:
            pos := ui.Point{int(event.button.x), int(event.button.y)}
            if !titlebar_is_drag_area(frontend, pos) do break
            switch event.button.button {
            case sdl.BUTTON_LEFT:
                if event.button.clicks % 2 == 0 {
                    titlebar_toggle_maximize(frontend)
                    t.drag_pending = false
                } else {
                    t.drag_pending = true
                    t.drag_origin = pos
                }
            case sdl.BUTTON_RIGHT:
                sdl.ShowWindowSystemMenu(frontend.window, c.int(event.button.x), c.int(event.button.y))
            }
        case .MOUSE_BUTTON_UP:
            if event.button.button == sdl.BUTTON_LEFT do t.drag_pending = false
        case .MOUSE_MOTION:
            if !t.drag_pending do break
            pos := ui.Point{int(event.motion.x), int(event.motion.y)}
            if abs(pos.x - t.drag_origin.x) > DRAG_THRESHOLD || abs(pos.y - t.drag_origin.y) > DRAG_THRESHOLD {
                t.drag_pending = false
                titlebar_linux_begin_move(frontend)
            }
        }
    }
}
