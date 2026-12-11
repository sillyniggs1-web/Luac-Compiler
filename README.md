# Lua -> .luac compiler (GitHub Actions)

Compiles your `.lua` scripts to LuaJIT bytecode (`.luac`) automatically on GitHub,
using the bundled `luajit.exe` (`luajit -b`).

## Layout

```
.github/workflows/compile.yml   the workflow
scripts/                        put your .lua files here (subfolders OK)
tools/luajit/                   luajit.exe, lua51.dll, jit/  (keep together!)
tools/compile.bat               local use: drag a .lua onto it -> .luac next to it
tools/luajit.bat                local use: runs luajit.exe
.gitattributes                  keeps .exe/.dll from being corrupted by git
```

## Setup (one time)

1. Create a new GitHub repository.
2. Upload everything in this folder to it (keep the folder structure,
   including the hidden `.github` folder).
3. Make sure Actions is enabled: repo -> **Actions** tab.

## Use

1. Add or edit files in `scripts/` and commit/push.
2. The workflow runs automatically (or: Actions -> *Compile Lua to .luac* -> **Run workflow**).
3. Open the finished run and download the **compiled-luac** artifact at the bottom.
   It mirrors your `scripts/` folder structure with `.luac` files.

## Notes

- `luajit.exe` is a 32-bit (x86) Windows build. `luajit.exe`, `lua51.dll` and the `jit/`
  folder must stay together.
- LuaJIT bytecode only loads on a LuaJIT of the same version and word size
  (32-bit vs 64-bit). If your target is 64-bit, compile with a matching 64-bit LuaJIT.
- A syntax error in any script fails the run and names the file.
- Artifacts are kept 90 days by default.

## Local use (Windows, no GitHub)

Drag a `.lua` file onto `tools\compile.bat`.
Or: `tools\luajit\luajit.exe -b input.lua output.luac`
