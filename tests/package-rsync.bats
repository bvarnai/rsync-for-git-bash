#!/usr/bin/env bats
# Regression tests for scripts/package-rsync.sh.

setup() {
  TEST_SANDBOX="$(mktemp -d)"
  export TEST_SANDBOX

  MOCK_BIN="${TEST_SANDBOX}/mock-bin"
  USR_BIN="${TEST_SANDBOX}/usr/bin"
  INSTALL_PREFIX="${TEST_SANDBOX}/install"
  DIST_DIR="${TEST_SANDBOX}/dist"
  mkdir -p -- "${MOCK_BIN}" "${USR_BIN}" "${INSTALL_PREFIX}/bin" "${DIST_DIR}"

  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  PACKAGE_SCRIPT="${REPO_ROOT}/scripts/package-rsync.sh"

  printf 'fake-rsync-binary\n' > "${INSTALL_PREFIX}/bin/rsync.exe"

  # Create fake MSYS DLLs under mocked /usr/bin.
  local dll
  for dll in \
    msys-2.0.dll \
    msys-crypto-3.dll \
    msys-iconv-2.dll \
    msys-lz4-1.dll \
    msys-xxhash-0.dll \
    msys-zstd-1.dll; do
    printf 'fake-%s\n' "${dll}" > "${USR_BIN}/${dll}"
  done

  # Mock ldd emitting MSYS DLLs under ${TEST_SANDBOX}/usr/bin and a Windows DLL.
  cat > "${MOCK_BIN}/ldd" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

include_runtime="${MOCK_LDD_INCLUDE_RUNTIME:-1}"
runtime_name="${MOCK_LDD_RUNTIME_NAME:-msys-2.0.dll}"

if [[ "${include_runtime}" == "1" ]]; then
  printf '        %s => %s/usr/bin/%s (0x0000000210000000)\n' \
    "${runtime_name}" "${TEST_SANDBOX}" "${runtime_name}"
fi

for dll in \
  msys-crypto-3.dll \
  msys-iconv-2.dll \
  msys-lz4-1.dll \
  msys-xxhash-0.dll \
  msys-zstd-1.dll; do
  printf '        %s => %s/usr/bin/%s (0x0000000300000000)\n' \
    "${dll}" "${TEST_SANDBOX}" "${dll}"
done

printf '        KERNEL32.dll => /c/WINDOWS/System32/KERNEL32.dll (0x00007ff800000000)\n'
EOF
  chmod +x -- "${MOCK_BIN}/ldd"

  # Mock zip via python3 stdlib zipfile so tests run without zip installed.
  cat > "${MOCK_BIN}/zip" <<'EOF'
#!/usr/bin/env python3
import os
import sys
import zipfile

args = sys.argv[1:]
if args and args[0] == "-r":
    args = args[1:]

if len(args) < 2:
    sys.stderr.write("Usage: zip -r <output.zip> <paths...>\n")
    sys.exit(2)

output_zip = args[0]
inputs = args[1:]

with zipfile.ZipFile(output_zip, "w", compression=zipfile.ZIP_DEFLATED) as zf:
    for item in inputs:
        if os.path.isdir(item):
            for root, _, files in os.walk(item):
                for name in sorted(files):
                    full_path = os.path.join(root, name)
                    arcname = os.path.relpath(full_path, ".").replace(os.sep, "/")
                    zf.write(full_path, arcname)
        elif os.path.isfile(item):
            arcname = os.path.relpath(item, ".").replace(os.sep, "/")
            zf.write(item, arcname)
EOF
  chmod +x -- "${MOCK_BIN}/zip"

  export PATH="${MOCK_BIN}:${PATH}"
}

teardown() {
  rm -rf -- "${TEST_SANDBOX}"
}

list_zip_entries() {
  local zip_path="$1"
  python3 -c '
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as zf:
    for name in sorted(zf.namelist()):
        print(name)
' "${zip_path}"
}

@test "isolates msys-2.0.dll in runtime/ and keeps support DLLs in bin/" {
  local output_zip="${DIST_DIR}/rsync-test.zip"

  run env MSYS_USR_PREFIX="${TEST_SANDBOX}/usr" \
    bash "${PACKAGE_SCRIPT}" "${INSTALL_PREFIX}" "${output_zip}"
  [ "${status}" -eq 0 ]
  [ -f "${output_zip}" ]
  [ -f "${output_zip}.sha256" ]

  run list_zip_entries "${output_zip}"
  [ "${status}" -eq 0 ]

  local entries="${output}"
  grep -qx "bin/rsync.exe" <<< "${entries}"
  grep -qx "bin/msys-crypto-3.dll" <<< "${entries}"
  grep -qx "bin/msys-iconv-2.dll" <<< "${entries}"
  grep -qx "bin/msys-lz4-1.dll" <<< "${entries}"
  grep -qx "bin/msys-xxhash-0.dll" <<< "${entries}"
  grep -qx "bin/msys-zstd-1.dll" <<< "${entries}"
  grep -qx "runtime/msys-2.0.dll" <<< "${entries}"
  grep -qx "README.md" <<< "${entries}"
  grep -qx "LICENSE" <<< "${entries}"

  ! grep -qi "bin/msys-2.0.dll" <<< "${entries}"
  ! grep -qi "KERNEL32.dll" <<< "${entries}"

  [ ! -e "${INSTALL_PREFIX}/bin/msys-2.0.dll" ]
  [ -f "${INSTALL_PREFIX}/bin/msys-iconv-2.dll" ]

  run bash -c 'cd -- "$1" && sha256sum -c "$2"' _ "${DIST_DIR}" "rsync-test.zip.sha256"
  [ "${status}" -eq 0 ]
}

@test "removes stale msys-2.0.dll from install_prefix/bin before packaging" {
  local output_zip="${DIST_DIR}/rsync-stale.zip"
  printf 'stale-runtime-dll\n' > "${INSTALL_PREFIX}/bin/msys-2.0.dll"

  run env MSYS_USR_PREFIX="${TEST_SANDBOX}/usr" \
    bash "${PACKAGE_SCRIPT}" "${INSTALL_PREFIX}" "${output_zip}"
  [ "${status}" -eq 0 ]
  [ ! -e "${INSTALL_PREFIX}/bin/msys-2.0.dll" ]

  run list_zip_entries "${output_zip}"
  [ "${status}" -eq 0 ]
  ! grep -qi "bin/msys-2.0.dll" <<< "${output}"
  grep -qx "runtime/msys-2.0.dll" <<< "${output}"
}

@test "fails when msys-2.0.dll is missing from ldd dependencies" {
  local output_zip="${DIST_DIR}/rsync-missing-runtime.zip"

  run env \
    MSYS_USR_PREFIX="${TEST_SANDBOX}/usr" \
    MOCK_LDD_INCLUDE_RUNTIME=0 \
    bash "${PACKAGE_SCRIPT}" "${INSTALL_PREFIX}" "${output_zip}"
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"msys-2.0.dll"* ]]
  [ ! -e "${output_zip}" ]
}

@test "handles uppercase MSYS-2.0.DLL from ldd output" {
  local output_zip="${DIST_DIR}/rsync-uppercase.zip"
  cp -- "${USR_BIN}/msys-2.0.dll" "${USR_BIN}/MSYS-2.0.DLL"

  run env \
    MSYS_USR_PREFIX="${TEST_SANDBOX}/usr" \
    MOCK_LDD_RUNTIME_NAME="MSYS-2.0.DLL" \
    bash "${PACKAGE_SCRIPT}" "${INSTALL_PREFIX}" "${output_zip}"
  [ "${status}" -eq 0 ]
  [ ! -e "${INSTALL_PREFIX}/bin/msys-2.0.dll" ]
  [ ! -e "${INSTALL_PREFIX}/bin/MSYS-2.0.DLL" ]

  run list_zip_entries "${output_zip}"
  [ "${status}" -eq 0 ]
  grep -qx "runtime/msys-2.0.dll" <<< "${output}"
  ! grep -qi "bin/msys-2.0.dll" <<< "${output}"
}
