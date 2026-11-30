package ui

import "ext:clay"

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

MouseButtonData :: struct {
    state:        MouseButtonState,
    click_origin: [2]f32,
    foo: clay.Arena,
}

MouseState :: struct {
    cursor_pos:       [2]f32,
    scroll_delta:     [2]f32,
    buttons:          [MouseButtonKind]MouseButtonData,
    is_inside_window: bool,
}

DragState :: struct {
    click_origin: [2]f32,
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
