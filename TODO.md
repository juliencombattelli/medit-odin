# TODO

## Client

- [ ] Add a `show_message` API to display error with frontend specific implementation
    * [ ] GUI: display the message on a new window or notification popup
    * [ ] TUI: display the message in the message area (last lines) or notification popup
    * [ ] both: send also each messages to a log file
    * [ ] replace every `fmt.print*` with this
- [ ] Some monospace fonts are not reported as fixed-width for multi-cells chars
    `isFixedPitch` can be set to false in that case (like NotoSansMono)
    Comparing two basic short and long chars like `l` and `M` could be good enough
- [ ] Ensure the system menu is showing when right-clicking the titlebar on
    Windows (it is not working on wine currently...)
