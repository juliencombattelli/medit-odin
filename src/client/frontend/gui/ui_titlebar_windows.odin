package gui

// Custom titlebar, Windows implementation.
//
// The window keeps its native frame but its non-client area is shrunk to nothing (WM_NCCALCSIZE), so our
// titlebar is drawn in the client area. Then the window procedure answers WM_NCHITTEST itself: Windows
// sees the drawn titlebar as a real caption (HTCAPTION) with real caption buttons (HTMINBUTTON,
// HTMAXBUTTON, HTCLOSE) and resize borders (HTTOP*), and provides the native behaviors for them: drag,
// double-click to maximize, Aero Snap, the snap layouts flyout when hovering the maximize button, etc.
//
// Why SDL's own features aren't enough:
// - SDL_SetWindowHitTest can only report draggable, resizable or normal areas. It can't report caption
//   buttons, so Windows 11 snap layouts can't be shown for our maximize button.
// - A borderless SDL window loses parts of the native frame look, so the rounded corners are requested
//   back from DWM.
// - SDL doesn't expose the non-client messages. They're needed to keep the hover state of the caption
//   buttons up to date (WM_NCMOUSEMOVE/WM_NCMOUSELEAVE) and to keep DefWindowProc from running its modal
//   caption button tracking loop, which would freeze our main loop (WM_NCLBUTTON*). This is done by
//   subclassing SDL's window procedure (custom_wndproc), which forwards everything else to SDL.

import "base:runtime"
import "core:fmt"
import "core:sys/windows"

import sdl "vendor:sdl3"

import "medit:client"
import "medit:client/ui"

TitlebarPlatformState :: struct {}

titlebar_platform_init :: proc(frontend: ^Frontend) -> bool {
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

titlebar_platform_handle_event :: proc(frontend: ^Frontend, event: ^sdl.Event) {
    // Nothing to do: titlebar events are handled by the window procedure (see custom_wndproc)
}

PROP_MEDIT_WIN32_SDL_WNDPROC :: "medit.win32.sdl_wndproc"
PROP_MEDIT_WIN32_FRONTEND :: "medit.win32.frontend"

@(private="file")
win32_screen_to_client :: proc "contextless" (
    hwnd: windows.HWND,
    x, y: windows.LONG,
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
hit_test_to_titlebar_region :: proc "contextless" (
    hit: windows.WPARAM,
) -> (TitlebarRegionKind, bool) {
    switch hit {
    case windows.HTMINBUTTON: return .Minimize, true
    case windows.HTMAXBUTTON: return .Maximize, true
    case windows.HTCLOSE: return .Close, true
    }
    return {}, false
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
    titlebar := &frontend.titlebar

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
        window_flags := sdl.GetWindowFlags(frontend.window)
        if .FULLSCREEN in window_flags do return windows.HTCLIENT
        point := win32_screen_to_client(hwnd, windows.GET_X_LPARAM(lparam), windows.GET_Y_LPARAM(lparam))
        hit := windows.DefWindowProcW(hwnd, msg, wparam, lparam)
        if hit != windows.HTCLIENT do return hit
        // The default hit testing done by DefWindowProc never returns HTTOP* when the mouse is in the top border
        // due to the custom WM_NCCALCSIZE calculation. A maximized window has no resize border.
        maximized := windows.IsZoomed(hwnd) == windows.TRUE
        if !maximized && point.y < theme.layout_settings.window_resize_border {
            rect: windows.RECT
            windows.GetClientRect(hwnd, &rect)
            if point.x < theme.layout_settings.window_resize_border do return windows.HTTOPLEFT
            if int(rect.right) - point.x < theme.layout_settings.window_resize_border do return windows.HTTOPRIGHT
            return windows.HTTOP
        }
        if region, hit := titlebar_region_at(titlebar, point); hit {
            switch region {
            case .Minimize:    return windows.HTMINBUTTON
            case .Maximize:    return windows.HTMAXBUTTON // keeps snap layouts working
            case .Close:       return windows.HTCLOSE
            case .Interactive: return windows.HTCLIENT
            }
        }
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
    case windows.WM_NCLBUTTONDOWN, windows.WM_NCLBUTTONDBLCLK, windows.WM_NCLBUTTONUP:
        // Swallow clicks on our custom caption buttons so DefWindowProc never sees them.
        // On button down, DefWindowProc would start a modal button-tracking loop for HTMIN/HTMAX/HTCLOSE that freezes our
        // main loop, and would only fire WM_SYSCOMMAND if the button is released inside the button rect Windows computes
        // for a standard frame, which does not match ours. Button up is swallowed too, as DefWindowProc never saw the down.
        // The button actions are applied by titlebar_update from the hovered region and the global mouse state.
        if _, hit := hit_test_to_titlebar_region(wparam); hit {
            wake_sdl_event_loop()
            return 0
        }
    }

    return windows.CallWindowProcW(sdl_wndproc, hwnd, msg, wparam, lparam)
}
