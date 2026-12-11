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
tools/luaprot/luaprot.py        opcode-junk protection, applied after compiling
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
   It mirrors your `scripts/` folder structure with `.luac` files, already
   compiled **and** protected.

## What the workflow does

1. **Compile** - `luajit.exe -b` turns every `scripts/**.lua` into `out/**.luac`.
2. **Protect** - `tools/luaprot/luaprot.py` runs on each `.luac`, inserting
   randomized junk opcodes into every prototype to make the bytecode harder
   to disassemble/decompile. It writes `name-prot.luac`; the workflow then
   overwrites the plain `name.luac` with that protected version, so the
   artifact only contains the final, protected files.

## Notes

- `luajit.exe` is a 32-bit (x86) Windows build. `luajit.exe`, `lua51.dll` and the `jit/`
  folder must stay together.
- LuaJIT bytecode only loads on a LuaJIT of the same version and word size
  (32-bit vs 64-bit). If your target is 64-bit, compile with a matching 64-bit LuaJIT.
- The workflow sets `LUA_PATH` so `luajit.exe` can find the `jit/` folder
  (otherwise: "jit.* modules not installed").
- A syntax error in any script fails the run and names the file.
- `luaprot.py`'s protection strength/randomness is controlled by the
  `random_top`, `random_bottom`, `loops` and `unknowns` variables at the top
  of `tools/luaprot/luaprot.py` - edit them and commit to change the tuning.
- `luaprot.py` normally ends by waiting for a keypress (`pause`); the
  workflow redirects its input from `NUL` so it returns immediately in CI.
- Artifacts are kept 90 days by default.

## Local use (Windows, no GitHub)

Drag a `.lua` file onto `tools\compile.bat`.
Or: `tools\luajit\luajit.exe -b input.lua output.luac`
