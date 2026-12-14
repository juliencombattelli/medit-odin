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
    dimmed:         bool,

    using platform: TitlebarPlatformState,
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

// What a point of the window is over. Each platform maps it to its own hit test values.
WindowHit :: enum {
    Client,  // window content, the titlebar's interactive elements included
    Caption, // titlebar background, which moves the window
    Minimize,
    Maximize,
    Close,
    ResizeTopLeft,
    ResizeTop,
    ResizeTopRight,
    ResizeRight,
    ResizeBottomRight,
    ResizeBottom,
    ResizeBottomLeft,
    ResizeLeft,
}

// `native_side_borders`: whether the left, right and bottom resize borders are provided by the native frame,
// outside the window's client area (Windows), instead of being inside it (Linux, where the window is borderless).
// The top border is always inside, as the titlebar replaces the native one.
window_hit_test :: proc "contextless" (frontend: ^Frontend, p: ui.Point, native_side_borders: bool) -> WindowHit {
    layout := &frontend.medit.config.theme.layout_settings
    window_flags := sdl.GetWindowFlags(frontend.window)

    if .FULLSCREEN in window_flags do return .Client

    // Resize borders take priority over the titlebar. A maximized window has none.
    if .MAXIMIZED not_in window_flags {
        w, h: c.int
        sdl.GetWindowSize(frontend.window, &w, &h)
        border := layout.window_resize_border
        at_left   := p.x < border
        at_right  := p.x > int(w) - border
        at_top    := p.y < border
        at_bottom := p.y > int(h) - border

        if at_top {
            if at_left do return .ResizeTopLeft
            if at_right do return .ResizeTopRight
            return .ResizeTop
        }
        if !native_side_borders {
            if at_bottom {
                if at_left do return .ResizeBottomLeft
                if at_right do return .ResizeBottomRight
                return .ResizeBottom
            }
            if at_left do return .ResizeLeft
            if at_right do return .ResizeRight
        }
    }

    if region, is_region := titlebar_region_at(&frontend.titlebar, p); is_region {
        switch region {
        case .Interactive: return .Client
        case .Minimize:    return .Minimize
        case .Maximize:    return .Maximize
        case .Close:       return .Close
        }
    }
    if p.y >= 0 && p.y < layout.titlebar_height do return .Caption
    return .Client
}

titlebar_init :: proc(frontend: ^Frontend) {
    titlebar_platform_init(frontend)
}

titlebar_handle_event :: proc(frontend: ^Frontend, event: ^sdl.Event) {
    titlebar_platform_handle_event(frontend, event)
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
            titlebar_toggle_maximize(frontend)
        }
        if frontend.titlebar.hovered_region == .Close {
            frontend.medit.running = false
        }
    }
}

// Windows 11 draws a 10px glyph on a 46x32 button
TITLEBAR_ICON_RATIO :: 3.2

@(private="file")
layout_titlebar_icon :: proc(frontend: ^Frontend, icon: TitlebarRegionKind) {
    ls := &frontend.medit.config.theme.layout_settings
    cs := &frontend.medit.config.theme.color_scheme
    ui_element := new(ui.CustomElementData, context.temp_allocator)
    ui_element.kind = to_ui_custom_element(icon)
    if ui_element.kind == .TitlebarButtonMaximize && .MAXIMIZED in sdl.GetWindowFlags(frontend.window) {
        ui_element.kind = .TitlebarButtonRestore
    }
    icon_size := c.float(min(ls.titlebar_button_width, ls.titlebar_height)) / TITLEBAR_ICON_RATIO
    if clay.UI()({
        layout = {
            sizing = {
                width = clay.SizingFixed(icon_size),
                height = clay.SizingFixed(icon_size),
            },
        },
        backgroundColor = to_clay_color(cs.editor_fg),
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
    ls := &frontend.medit.config.theme.layout_settings
    cs := &frontend.medit.config.theme.color_scheme
    button_layout := clay.LayoutConfig{
        sizing = {
            width = clay.SizingFixed(c.float(ls.titlebar_button_width)),
            height = clay.SizingGrow({}),
        },
        childAlignment = {x = .Center, y = .Center},
    }
    corners := clay.CornerRadius{}
    if region == .Close && frontend_must_decorate_frame(frontend) {
        corners = clay.CornerRadius{topRight = c.float(ls.window_rounded_corner)}
    }
    if clay.UI()({id = id,
        layout = button_layout,
        backgroundColor = to_clay_color(clay.Hovered() ? hovered_color : inactive_color),
        cornerRadius = corners,
    }) {
        titlebar_mark_region(frontend, id, region)
        layout_titlebar_icon(frontend, region)
    }
}

layout_menu_item :: proc(frontend: ^Frontend, $label: string) {
    ls := &frontend.medit.config.theme.layout_settings
    cs := &frontend.medit.config.theme.color_scheme
    id := clay.ID(label)
    hovered := frontend.client_area.mouse.is_inside_window && clay.PointerOver(id)
    padding := u16(ls.titlebar_menu_item_horiz_padding / 2)
    if clay.UI()({id = id,
        layout = {padding = {left = padding, right = padding}},
        backgroundColor = hovered ? to_clay_color(cs.titlebar_menu_item_hovered) : {},
        cornerRadius = clay.CornerRadiusAll(c.float(ls.titlebar_menu_item_rounded_corner)),
    }) {
        titlebar_mark_region(frontend, id, .Interactive)
        clay.Text(label, clay.TextConfig({
            fontId = u16(FontId.Ui),
            textColor = to_clay_color(cs.titlebar_text_fg),
        }))
    }
}

@(private="file")
layout_titlebar_menubar :: proc(frontend: ^Frontend) {
    ls := &frontend.medit.config.theme.layout_settings
    if clay.UI()({id = clay.ID("titlebar_menubar"),
        layout = {padding = {left = u16(ls.titlebar_menu_item_horiz_padding)}},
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
    cs := &frontend.medit.config.theme.color_scheme
    if clay.UI()({id = clay.ID("titlebar_window_title"),
        floating = {
            attachTo = .Parent,
            attachment = {element = .CenterCenter, parent = .CenterCenter},
        },
    }) {
        clay.Text("medit", clay.TextConfig({
            fontId = u16(FontId.Ui),
            textColor = to_clay_color(cs.titlebar_text_fg),
        }))
    }
}

@(private="file")
layout_titlebar_ctrl_buttons :: proc(frontend: ^Frontend) {
    cs := &frontend.medit.config.theme.color_scheme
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
            cs.titlebar_ctrl_button_minimize_inactive,
            cs.titlebar_ctrl_button_minimize_hovered)
        layout_titlebar_ctrl_button(frontend, clay.ID("titlebar_ctrl_button_max"), .Maximize,
            cs.titlebar_ctrl_button_maximize_inactive,
            cs.titlebar_ctrl_button_maximize_hovered)
        layout_titlebar_ctrl_button(frontend, clay.ID("titlebar_ctrl_button_close"), .Close,
            cs.titlebar_ctrl_button_close_inactive,
            cs.titlebar_ctrl_button_close_hovered)
    }
}

@(private="file")
layout_titlebar_dimming_overlay :: proc(frontend: ^Frontend) {
    ls := &frontend.medit.config.theme.layout_settings
    cs := &frontend.medit.config.theme.color_scheme
    corners := clay.CornerRadius{}
    if frontend_must_decorate_frame(frontend) {
        corners = {
            topLeft = c.float(ls.window_rounded_corner),
            topRight = c.float(ls.window_rounded_corner),
        }
    }
    if clay.UI()({id = clay.ID("titlebar_dimming_overlay"),
        layout = {
            sizing = {
                width = clay.SizingGrow({}),
                height = clay.SizingGrow({}),
            },
        },
        cornerRadius = corners,
        backgroundColor = to_clay_color(cs.titlebar_dimming_overlay),
        floating = {
            attachTo = .Parent,
            zIndex = cast(i16)ZIndices.DimOverlay,
            pointerCaptureMode = .Passthrough,
        },
    }) {}
}

@(private="file")
ZIndices :: enum i16 {
    DimOverlay = 1,
}

layout_titlebar :: proc(frontend: ^Frontend) {
    ls := &frontend.medit.config.theme.layout_settings
    cs := &frontend.medit.config.theme.color_scheme
    corners := clay.CornerRadius{}
    if frontend_must_decorate_frame(frontend) {
        corners = {
            topLeft = c.float(ls.window_rounded_corner),
            topRight = c.float(ls.window_rounded_corner),
        }
    }
    if clay.UI()({id = clay.ID("titlebar"),
        layout = {
            sizing = {
                width = clay.SizingGrow({}),
                height = clay.SizingFixed(c.float(ls.titlebar_height)),
            },
        },
        cornerRadius = corners,
        backgroundColor = to_clay_color(cs.tab_bar_bg),
    }) {
        layout_titlebar_menubar(frontend)
        layout_titlebar_window_title(frontend)
        layout_titlebar_ctrl_buttons(frontend)
        if frontend.titlebar.dimmed {
            layout_titlebar_dimming_overlay(frontend)
        }
    }
}

titlebar_toggle_maximize :: proc(frontend: ^Frontend) {
    if .MAXIMIZED in sdl.GetWindowFlags(frontend.window) {
        sdl.RestoreWindow(frontend.window)
    } else {
        sdl.MaximizeWindow(frontend.window)
    }
}
