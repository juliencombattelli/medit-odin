package gui

import "base:runtime"
import "core:fmt"
import "core:sys/windows"

import sdl "vendor:sdl3"

import "medit:client"
import "medit:client/ui"

titlebar_win32_init :: proc(frontend: ^Frontend) -> bool {
    hwnd := cast(windows.HWND)sdl.GetPointerProperty(
        sdl.GetWindowProperties(frontend.window),
        sdl.PROP_WINDOW_WIN32_HWND_POINTER,
        nil,
    )
    if (hwnd == nil) {
        fmt.eprintln("No HWND")
        return false
    }

    corner := windows.DWM_WINDOW_CORNER_PREFERENCE.DEFAULT
    windows.DwmSetWindowAttribute(hwnd,
        cast(windows.DWORD)windows.DWMWINDOWATTRIBUTE.DWMWA_WINDOW_CORNER_PREFERENCE,
        &corner, size_of(corner),
    )

    original_wndproc_ptr := windows.SetWindowLongPtrW(
        hwnd, windows.GWLP_WNDPROC, windows.LONG_PTR(uintptr(rawptr(custom_wndproc))),
    )
    original_wndproc := windows.WNDPROC(rawptr(uintptr(original_wndproc_ptr)))
    windows.SetPropW(hwnd, PROP_MEDIT_WIN32_SDL_WNDPROC, windows.HANDLE(original_wndproc))
    windows.SetPropW(hwnd, PROP_MEDIT_WIN32_FRONTEND, windows.HANDLE(frontend))

    windows.SetWindowPos(hwnd, nil, 0, 0, 0, 0,
        windows.SWP_FRAMECHANGED | windows.SWP_NOMOVE | windows.SWP_NOSIZE \
        | windows.SWP_NOZORDER | windows.SWP_NOACTIVATE
    )

    return true
}

PROP_MEDIT_WIN32_SDL_WNDPROC :: "medit.win32.sdl_wndproc"
PROP_MEDIT_WIN32_FRONTEND :: "medit.win32.frontend"

@(private="file")
win32_screen_to_client :: proc "contextless" (
    hwnd: windows.HWND,
    x, y: windows.LONG
) -> ui.Point {
    context = runtime.default_context()
    point := windows.POINT{x, y}
    ensure(windows.ScreenToClient(hwnd, &point) == windows.TRUE)
    return {int(point.x), int(point.y)}
}

@(private="file")
wake_sdl_event_loop :: proc "contextless" () {
    context = runtime.default_context()
    event := sdl.Event{ type = .USER }
    sdl_ensure(sdl.PushEvent(&event), "SDL_PushEvent")
}

@(private="file")
hit_test_to_titlebar_button :: proc "contextless" (hit: windows.WPARAM) -> TitlebarHoveredButton {
    switch hit {
        case windows.HTMINBUTTON: return .Minimize
        case windows.HTMAXBUTTON: return .Maximize
        case windows.HTCLOSE: return .Close
    }
    return .None
}

@(private="file")
custom_wndproc :: proc "system" (
    hwnd:   windows.HWND,
    msg:    windows.UINT,
    wparam: windows.WPARAM,
    lparam: windows.LPARAM,
) -> windows.LRESULT {
    sdl_wndproc := cast(windows.WNDPROC)windows.GetPropW(hwnd, PROP_MEDIT_WIN32_SDL_WNDPROC)
    frontend := cast(^Frontend)windows.GetPropW(hwnd, PROP_MEDIT_WIN32_FRONTEND)
    theme := &frontend.medit.config.theme
    titlebar := &frontend.gui.titlebar

    switch msg {
        case windows.WM_NCCALCSIZE:
            if wparam != 0 {
                p := cast(^windows.NCCALCSIZE_PARAMS)rawptr(uintptr(lparam))
                frame_x := windows.GetSystemMetrics(windows.SM_CXFRAME) + windows.GetSystemMetrics(windows.SM_CXPADDEDBORDER)
                frame_y := windows.GetSystemMetrics(windows.SM_CYFRAME) + windows.GetSystemMetrics(windows.SM_CXPADDEDBORDER)
                maximized := windows.IsZoomed(hwnd)
                p.rgrc[0].left += frame_x
                p.rgrc[0].right -= frame_x
                p.rgrc[0].bottom -= frame_y
                if maximized do p.rgrc[0].top += frame_x // avoid off-screen clip
                return 0
            }
        case windows.WM_NCHITTEST:
            point := win32_screen_to_client(hwnd, windows.GET_X_LPARAM(lparam), windows.GET_Y_LPARAM(lparam))
            hit := windows.DefWindowProcW(hwnd, msg, wparam, lparam)
            if hit != windows.HTCLIENT do return hit
            // The default hit testing done by DefWindowProc never returns HTTOP* when the mouse is in the top border
            // due to the custom WM_NCCALCSIZE calculation
            if (point.y < theme.layout_settings.window_resize_border) {
                rect: windows.RECT
                windows.GetClientRect(hwnd, &rect)
                if point.x < theme.layout_settings.window_resize_border do return windows.HTTOPLEFT
                if int(rect.right) - point.x < theme.layout_settings.window_resize_border do return windows.HTTOPRIGHT
                return windows.HTTOP
            }
            if ui.contains(titlebar.maximize_button_rect, point) do return windows.HTMAXBUTTON
            if ui.contains(titlebar.minimize_button_rect, point) do return windows.HTMINBUTTON
            if ui.contains(titlebar.close_button_rect, point) do return windows.HTCLOSE
            if point.y >= 0 && point.y < theme.layout_settings.titlebar_height do return windows.HTCAPTION
            return windows.HTCLIENT
        case windows.WM_NCMOUSEMOVE:
            // Windows sends WM_NCMOUSELEAVE only after TrackMouseEvent requests it. The request is consumed when
            // the message fires, so request it again from non-client motion to clear the hover without waiting for another render.
            tracking := windows.TRACKMOUSEEVENT{
                cbSize = size_of(windows.TRACKMOUSEEVENT),
                dwFlags = windows.TME_LEAVE | windows.TME_NONCLIENT,
                hwndTrack = hwnd,
            }
            windows.TrackMouseEvent(&tracking)
            wake_sdl_event_loop()
        case windows.WM_NCMOUSELEAVE:
            titlebar.pressed_button = .None
            wake_sdl_event_loop()
        case windows.WM_NCLBUTTONDOWN, windows.WM_NCLBUTTONDBLCLK:
            // Handle clicks on our custom caption buttons ourselves instead of DefWindowProc.
            // Left to DefWindowProc, a caption hit-test (HTMIN/HTMAX/HTCLOSE) starts a modal button-tracking loop that
            // freezes our main loop and only fires WM_SYSCOMMAND if the button is released inside the button rect
            // computed by Windows for a standard frame, which does not match our custom button rects.
            if button := hit_test_to_titlebar_button(wparam); button != .None {
                titlebar.pressed_button = button
                wake_sdl_event_loop()
                return 0
            }
        case windows.WM_NCLBUTTONUP:
            if button := hit_test_to_titlebar_button(wparam); button != .None {
                pressed := titlebar.pressed_button
                titlebar.pressed_button = .None
                if pressed == button {
                    switch button {
                        case .None:
                        case .Minimize:
                            windows.PostMessageW(hwnd, windows.WM_SYSCOMMAND, windows.SC_MINIMIZE, 0)
                        case .Maximize:
                            command: windows.WPARAM = windows.IsZoomed(hwnd) ? windows.SC_RESTORE : windows.SC_MAXIMIZE
                            windows.PostMessageW(hwnd, windows.WM_SYSCOMMAND, command, 0)
                        case .Close:
                            windows.PostMessageW(hwnd, windows.WM_SYSCOMMAND, windows.SC_CLOSE, 0)
                    }
                }
                wake_sdl_event_loop()
                return 0
            }
            titlebar.pressed_button = .None
    }

    return windows.CallWindowProcW(sdl_wndproc, hwnd, msg, wparam, lparam)
}
