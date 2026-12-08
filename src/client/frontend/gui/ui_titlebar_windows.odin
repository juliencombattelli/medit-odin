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
            wake_sdl_event_loop()
        case windows.WM_NCLBUTTONDOWN:
        case windows.WM_NCLBUTTONUP:
            // Swallow left-button-down on our custom caption buttons.
            // Left to DefWindowProc, a caption hit-test (HTMIN/HTMAX/HTCLOSE) starts a modal button-tracking loop:
            // it captures the mouse and spins its own message loop until release, which freezes our main loop (and its
            // per-frame SDL_GetGlobalMouseState poll) and then fires WM_SYSCOMMAND itself, double-handling the click and
            // desyncing our edge detector. Returning 0 suppresses all of that so our portable poll is the single click authority.
            // We also send a dummy event to the SDL mainloop as something happened.
            if (wparam == windows.HTMINBUTTON || wparam == windows.HTMAXBUTTON || wparam == windows.HTCLOSE) {
                wake_sdl_event_loop()
                return 0
            }
    }

    return windows.CallWindowProcW(sdl_wndproc, hwnd, msg, wparam, lparam)
}
