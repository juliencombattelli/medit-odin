# Install the Windows SDK using xwin:
# $ xwin --accept-license splat --use-winsysroot-style --preserve-ms-arch-notation --output ~/.local/share/winsysroot
# Install the SDL3 and SDL3_ttf .lib and .dll from the Windows Odin build and place them into $(odin root)/vendor/sdl3
# TODO: integrate this into build.odin
odin build src -debug -collection:medit=src -collection:ext=vendor/odin \
  -target:windows_amd64 -linker:lld \
  -windows-sdk-root:$HOME/.local/share/winsysroot \
  -out:out/medit.exe
cp "$(odin root)"/vendor/sdl3/SDL3.dll "$(odin root)"/vendor/sdl3/ttf/SDL3_ttf.dll out/
