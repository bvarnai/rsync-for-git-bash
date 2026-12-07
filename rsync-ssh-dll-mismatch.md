# Analysis: "ssh dup() in/out/err failed" using rsync in Git Bash

## Overview

Running `rsync` over `ssh` in Git Bash (Git for Windows) or MSYS2 can fail at startup with `ssh dup() in/out/err failed`.

This is not a network or SSH configuration error. It is a process initialization failure caused by a **shared memory and file descriptor (FD) translation mismatch** between conflicting versions of `msys-2.0.dll`.

## Execution context

When you run `rsync -avz -e ssh ./local user@remote:/target`, the process tree is:

1. `rsync.exe` (parent process): initializes pipes for inter-process communication (IPC).
2. `ssh.exe` (child process): spawned by `rsync` (typically via `execvp` or `posix_spawnp`) to establish the transport layer.

In a native POSIX environment (like Linux), the parent process creates pipes and the forked child inherits standard file descriptors (`stdin`, `stdout`, `stderr`) directly.

## Root cause: MSYS2/Cygwin emulation constraints

Windows does not natively support the POSIX `fork()` model or POSIX file descriptors. Environments like Git Bash rely on `msys-2.0.dll` to emulate them.

### 1. File descriptor inheritance in MSYS

MSYS emulates POSIX pipes using underlying Windows handles. `msys-2.0.dll` maps each Windows handle back to a POSIX file descriptor (e.g., `fd 0`, `fd 1`, `fd 2`).

When `rsync` spawns `ssh`, it passes these Windows handles to the child process, which must translate them back into POSIX FDs.

### 2. The `dup()` system call

During initialization, `ssh` maps the inherited IPC pipes to its standard streams using `dup2()` or `dup()`, allowing `rsync` to write to `stdout` and `ssh` to read from `stdin`.

### 3. Path hazard (DLL mismatch and `installation_root` isolation)

The `dup()` failure or immediate child exit occurs when processes in the same execution tree load `msys-2.0.dll` from conflicting builds **or from different directory paths on disk**.

1. **Version mismatch across MSYS distributions:**

| Component   | Discovered path                        | Linked runtime          |
| ----------- | -------------------------------------- | ----------------------- |
| `rsync.exe` | `C:\msys64\usr\bin\rsync.exe`          | `msys-2.0.dll` (v3.4.1) |
| `ssh.exe`   | `C:\Program Files\Git\usr\bin\ssh.exe` | `msys-2.0.dll` (v3.3.5) |

If `rsync.exe` runs from a standalone MSYS2 installation, it initializes a shared memory region using the schema of its `msys-2.0.dll`. When it spawns `ssh.exe`, the OS loader resolves `ssh.exe` dependencies via `PATH`; if `PATH` points to Git for Windows, `ssh.exe` loads a different build of `msys-2.0.dll`.

2. **Directory-path mismatch (`installation_root` / `installation_key`) in MSYS2/Cygwin 3.5+/3.6+:**

Recent MSYS2/Cygwin runtimes key `cygheap` and shared-memory IPC (`installation_key`) to the directory path of `msys-2.0.dll` (`installation_root`). Because the Windows PE DLL loader always searches the executable's own directory before `PATH`, bundling `msys-2.0.dll` inside `bin/` next to `rsync.exe` forces `rsync.exe` to load `<install>\bin\msys-2.0.dll` while `bash` and `/usr/bin/ssh` load `<git-or-msys>\usr\bin\msys-2.0.dll`. Even when both DLL files are byte-for-byte identical (`sha256sum` match), the distinct `installation_root` breaks parent/child handoff:

- Running `rsync --version` directly from `bash` exits silently with code `127`.
- Starting `rsync.exe` from a native Windows process fails as soon as `rsync` spawns `/usr/bin/ssh`, causing `ssh` to terminate immediately and `rsync` to fail with `connection unexpectedly closed (0 bytes received so far)` (`code 12`).

### Mechanism of failure

1. `rsync` (DLL version A or `installation_root` A) passes Windows pipe handles to `ssh` (or receives inherited handles from `bash`).
2. `ssh` (DLL version B or `installation_root` B) attaches to or fails to locate the MSYS shared memory / `cygheap` context created by the parent.
3. Because the shared memory schema or `installation_key` differs, handle and FD translation fails (`dup()` returns `-1`, triggering `ssh dup() in/out/err failed`, or the process aborts during runtime initialization).

### Resolution

Every process in the execution tree must load binary-compatible `msys-2.0.dll` builds **from the exact same directory path (`installation_root`)**. Separate copies of an identical `msys-2.0.dll` in different directories are not interchangeable under MSYS2/Cygwin 3.5+/3.6+.

To support both Git Bash / MSYS2 and standalone native Windows (`cmd.exe` / PowerShell) without triggering a dual-path conflict:

- `bin/` contains `rsync.exe` and non-runtime support DLLs (`msys-crypto-*.dll`, `msys-iconv-*.dll`, `msys-lz4-*.dll`, `msys-xxhash-*.dll`, `msys-zstd-*.dll`), and must never contain `msys-2.0.dll`.
- `runtime/` holds the fallback `msys-2.0.dll` outside `bin/`.
- **Inside Git Bash / MSYS2:** `/etc/profile` places `/usr/bin` ahead of Windows `PATH`. Windows checks `bin/` (no `msys-2.0.dll`), searches `PATH`, and loads `/usr/bin/msys-2.0.dll` so `bash`, `rsync.exe`, and `/usr/bin/ssh` share the same `installation_root`. Never prepend `runtime/` ahead of `/usr/bin` in POSIX shell profiles (such as `~/.bashrc`), or Windows will load `runtime/msys-2.0.dll` and reintroduce the dual-path failure.
- **Standalone (`cmd.exe` / PowerShell):** When `/usr/bin` is not on `PATH`, appending `runtime/` to Windows `PATH` lets Windows resolve `runtime/msys-2.0.dll` as a fallback while `ssh` resolves to native Windows OpenSSH.
