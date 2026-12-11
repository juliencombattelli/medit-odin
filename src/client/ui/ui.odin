package ui

import "base:intrinsics"

import "core:math"

import "ext:clay"

Point :: distinct [2]int
PointF :: distinct [2]f32

Rect :: struct {pos, size: Point}
RectF :: struct {pos, size: PointF}

Color :: distinct [4]u8

color_from_u32 :: #force_inline proc "contextless" (code: u32) -> Color {
    return {
        u8(code >> (8 * 3)) & max(u8),
        u8(code >> (8 * 2)) & max(u8),
        u8(code >> (8 * 1)) & max(u8),
        u8(code >> (8 * 0)) & max(u8),
    }
}

point :: #force_inline proc "contextless" (x, y: int) -> Point {
    return {x, y}
}

pointf :: #force_inline proc "contextless" (x, y: f32) -> PointF {
    return {x, y}
}

rect :: #force_inline proc "contextless" (x, y, w, h: int) -> Rect {
    return {{x, y}, {w, h}}
}

rectf :: #force_inline proc "contextless" (x, y, w, h: f32) -> RectF {
    return {{x, y}, {w, h}}
}

point_to_clay_vector2 :: #force_inline proc "contextless" (p: Point) -> clay.Vector2 {
    return {f32(p.x), f32(p.y)}
}

pointf_to_clay_vector2 :: #force_inline proc "contextless" (p: PointF) -> clay.Vector2 {
    return {p.x, p.y}
}

to_clay_vector2 :: proc{point_to_clay_vector2, pointf_to_clay_vector2}

point_to_clay_dimensions :: #force_inline proc "contextless" (p: Point) -> clay.Dimensions {
    return {f32(p.x), f32(p.y)}
}

pointf_to_clay_dimensions :: #force_inline proc "contextless" (p: PointF) -> clay.Dimensions {
    return {p.x, p.y}
}

to_clay_dimensions :: proc{point_to_clay_dimensions, pointf_to_clay_dimensions}

@(private="file")
_rect_contains_point :: #force_inline proc "contextless" (
    rect:  $R,
    point: $P,
) -> bool
    where intrinsics.type_field_type(R, "pos") == P
{
    hi := rect.pos + rect.size
    return point.x >= rect.pos.x &&
           point.y >= rect.pos.y &&
           point.x < hi.x &&
           point.y < hi.y
}

@(private="file")
_rect_contains_rect :: #force_inline proc "contextless" (
    rect1, rect2: $R,
) -> bool {
    hi1 := rect1.pos + rect1.size
    hi2 := rect2.pos + rect2.size
    return rect2.pos.x >= rect1.pos.x &&
           rect2.pos.y >= rect1.pos.y &&
           hi2.x <= hi1.x &&
           hi2.y <= hi1.y
}

rect_contains_point :: #force_inline proc "contextless" (
    rect:  Rect,
    point: Point,
) -> bool {
    return _rect_contains_point(rect, point)
}

rectf_contains_pointf :: #force_inline proc "contextless" (
    rect:  RectF,
    point: PointF,
) -> bool {
    return _rect_contains_point(rect, point)
}

rect_contains_rect :: #force_inline proc "contextless" (
    rect1: Rect,
    rect2: Rect,
) -> bool {
    return _rect_contains_rect(rect1, rect2)
}

rectf_contains_rectf :: #force_inline proc "contextless" (
    rect1: RectF,
    rect2: RectF,
) -> bool {
    return _rect_contains_rect(rect1, rect2)
}

contains :: proc{
    rect_contains_point,
    rectf_contains_pointf,
    rect_contains_rect,
    rectf_contains_rectf,
}

#assert(size_of(PointF) == size_of(clay.Vector2))
#assert(align_of(PointF) >= align_of(clay.Vector2))


MouseButtonState :: enum {
    Released,
    ReleasedThisFrame,
    Pressed,
    PresedThisFrame,
}

MouseButtonKind :: enum {
    Left,
    Middle,
    Right,
    Side1,
    Side2,
}

MouseButtons :: bit_set[MouseButtonKind]

MouseButtonData :: struct {
    state:        MouseButtonState,
    click_origin: Point,
}

MouseState :: struct {
    cursor_pos:       Point,
    scroll_delta:     [2]f32,
    buttons:          [MouseButtonKind]MouseButtonData,
    is_inside_window: bool,
}

@(private="file")
set_mouse_button_state :: proc(
    button: ^MouseButtonData,
    pressed_this_frame: bool,
    pointer_pos: Point,
) {
    if pressed_this_frame {
        if button.state == .PresedThisFrame {
            button.state = .Pressed
        } else if button.state != .Pressed {
            button.state = .PresedThisFrame
            button.click_origin = pointer_pos
        }
    } else {
        if button.state == .ReleasedThisFrame {
            button.state = .Released
            button.click_origin = {}
        } else if button.state != .Released {
            button.state = .ReleasedThisFrame;
        }
    }
}

mouse_state_reset :: proc(mouse_state: ^MouseState) {
    mouse_state.scroll_delta = {}
}

mouse_state_update :: proc(mouse_state: ^MouseState, buttons: MouseButtons) {
    set_mouse_button_state(
        &mouse_state.buttons[.Left],
        .Left in buttons,
        mouse_state.cursor_pos);

    set_mouse_button_state(
        &mouse_state.buttons[.Middle],
        .Middle in buttons,
        mouse_state.cursor_pos);

    set_mouse_button_state(
        &mouse_state.buttons[.Right],
        .Right in buttons,
        mouse_state.cursor_pos);

    set_mouse_button_state(
        &mouse_state.buttons[.Side1],
        .Side1 in buttons,
        mouse_state.cursor_pos);

    set_mouse_button_state(
        &mouse_state.buttons[.Side2],
        .Side2 in buttons,
        mouse_state.cursor_pos);
}

DragState :: struct {
    click_origin: Point,
    active_id:    u32,
    is_droppable: bool,
}

Toggles :: enum {
    Fullscreen,
    ShowPanelLeft,
    ShowPanelRight,
    ShowPanelBotton,
    ShowStatusBar,
}

ClientAreaState :: struct {
    mouse:   MouseState,
    drag:    DragState,
    toggles: bit_set[Toggles],
}

CustomElementKind :: enum {
    Unknown,
    TitlebarButtonMinimize,
    TitlebarButtonMaximize,
    TitlebarButtonRestore,
    TitlebarButtonClose,
}

CustomElementData :: struct {
    kind: CustomElementKind,
    data: union {}
}
