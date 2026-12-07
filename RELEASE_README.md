# rsync for Git Bash

## Description

This package contains a standalone build of `rsync` compiled for Git for Windows (Git Bash). It is linked against the target Git for Windows `msys-2.0.dll` runtime to prevent Application Binary Interface (ABI) mismatch errors.

## Package layout & installation

- `bin/`: Contains `rsync.exe` and its non-runtime support DLLs (`msys-crypto-*.dll`, `msys-iconv-*.dll`, `msys-lz4-*.dll`, `msys-xxhash-*.dll`, `msys-zstd-*.dll`).
- `runtime/`: Contains the fallback `msys-2.0.dll` isolated outside `bin/` so Git Bash and MSYS2 load their own `/usr/bin/msys-2.0.dll` first.

Configure `PATH` for your environment:

- **Git Bash / MSYS2:** Add only `bin/` to `PATH` (for example, `export PATH="$HOME/rsync-git-bash/bin:$PATH"` in `~/.bashrc`). Never prepend `runtime/` ahead of `/usr/bin` in POSIX shell profiles, or `rsync` and `/usr/bin/ssh` will load `msys-2.0.dll` from different directories.
- **Standalone (`cmd.exe` / PowerShell):** Add `bin/` to Windows `PATH`, and append `runtime/` to Windows `PATH` after any MSYS2 `/usr/bin` entries so `rsync.exe` falls back to `runtime/msys-2.0.dll` when `/usr/bin` is absent.

## About rsync

`rsync` is an open-source utility that provides fast incremental file transfer.
For documentation and source code, visit the [rsync project page](https://rsync.samba.org/).

## License

`rsync` is free software; you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation; either version 3 of the License, or (at your option) any later version.

A copy of the GNU General Public License (GPLv3) should be included with this package or can be found at [https://www.gnu.org/licenses/gpl-3.0.html](https://www.gnu.org/licenses/gpl-3.0.html).

## No warranty and liability

THIS SOFTWARE IS PROVIDED "AS IS" WITHOUT WARRANTY OF ANY KIND, EITHER EXPRESSED OR IMPLIED, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE. THE ENTIRE RISK AS TO THE QUALITY AND PERFORMANCE OF THE PROGRAM IS WITH YOU. SHOULD THE PROGRAM PROVE DEFECTIVE, YOU ASSUME THE COST OF ALL NECESSARY SERVICING, REPAIR OR CORRECTION.

IN NO EVENT UNLESS REQUIRED BY APPLICABLE LAW OR AGREED TO IN WRITING WILL ANY COPYRIGHT HOLDER, OR ANY OTHER PARTY WHO MODIFIES AND/OR CONVEYS THE PROGRAM AS PERMITTED ABOVE, BE LIABLE TO YOU FOR DAMAGES, INCLUDING ANY GENERAL, SPECIAL, INCIDENTAL OR CONSEQUENTIAL DAMAGES ARISING OUT OF THE USE OR INABILITY TO USE THE PROGRAM (INCLUDING BUT NOT LIMITED TO LOSS OF DATA OR DATA BEING RENDERED INACCURATE OR LOSSES SUSTAINED BY YOU OR THIRD PARTIES OR A FAILURE OF THE PROGRAM TO OPERATE WITH ANY OTHER PROGRAMS), EVEN IF SUCH HOLDER OR OTHER PARTY HAS BEEN ADVISED OF THE POSSIBILITY OF SUCH DAMAGES.
