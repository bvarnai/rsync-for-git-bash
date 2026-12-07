#!/bin/bash
#
# Package script for rsync within the MSYS2 (Git for Windows SDK) environment.
#
# Usage:
#   ./package-rsync.sh <rsync-install-prefix> <output-zip-path>

set -euo pipefail

# Print an error message to STDERR and exit.
#
# Globals:
#   None
# Arguments:
#   Error message string.
# Returns:
#   None
err() {
  echo "[$(date +'%Y-%m-%dT%H:%M:%S%z')]: ERROR: $*" >&2
  exit 1
}

# Log a message with timestamp.
log() {
  echo "[$(date +'%Y-%m-%dT%H:%M:%S%z')]: $*"
}

# Safely install a package with retry logic.
install_package() {
  local -r package="$1"
  local retry_count=0
  local max_retries=3

  while [[ $retry_count -lt $max_retries ]]; do
    # Remove any stale pacman lock
    if [[ -f "/var/lib/pacman/db.lck" ]]; then
      rm -f /var/lib/pacman/db.lck
    fi

    if pacman -Sy --noconfirm "$package"; then
      log "Package '$package' installed successfully."
      return 0
    fi

    retry_count=$((retry_count + 1))
    if [[ $retry_count -lt $max_retries ]]; then
      log "Failed to install '$package', retrying... (attempt $((retry_count + 1))/$max_retries)"
      sleep 5
    fi
  done

  err "Failed to install package '$package' after $max_retries attempts"
}

# Main function to orchestrate packaging.
#
# Globals:
#   None
# Arguments:
#   Path to the rsync installation prefix (e.g ~/build/rsync or absolute path).
#   Path where the final .zip file should be saved.
# Returns:
#   None
main() {
  if [[ $# -ne 2 ]]; then
    err "Usage: ${0} <rsync-install-prefix> <output-zip-path>"
  fi

  local -r install_prefix="$1"
  local -r output_zip="$2"
  local -r msys_usr_prefix="${MSYS_USR_PREFIX:-/usr}"
  local -r msys_usr_dir="${msys_usr_prefix%/}/"
  STAGING_DIR="$(mktemp -d)"
  local -r staging_dir="${STAGING_DIR}"

  log "Install prefix: $install_prefix"
  log "Output zip: $output_zip"
  log "Staging directory: $staging_dir"

  # Trap to ensure cleanup on exit
  trap 'rm -rf -- "${STAGING_DIR}"' EXIT INT TERM

  # Ensure zip is installed in the MSYS2 environment
  if ! command -v zip &> /dev/null; then
    log "Installing zip package..."
    install_package zip
  fi

  # Ensure sha256sum is installed (provided by coreutils)
  if ! command -v sha256sum &> /dev/null; then
    log "Installing coreutils package for sha256sum..."
    install_package coreutils
  fi

  log "Step 1: Preparing staging directory..."
  # Keep rsync.exe and support DLLs in bin/, and isolate fallback msys-2.0.dll in runtime/.
  local -r bin_dir="${staging_dir}/bin"
  local -r runtime_dir="${staging_dir}/runtime"
  mkdir -p -- "${bin_dir}" "${runtime_dir}"

  if [[ ! -d "${install_prefix}" ]]; then
    err "Install prefix not found at ${install_prefix}"
  fi

  # Copy binaries from the install prefix
  if [[ ! -d "${install_prefix}/bin" ]]; then
    err "bin directory not found in install prefix: ${install_prefix}/bin"
  fi

  # Remove any stale runtime DLL from prior local packaging runs so it cannot enter bin/.
  rm -f -- "${install_prefix}/bin/msys-2.0.dll" "${install_prefix}/bin/MSYS-2.0.DLL"

  log "Copying binaries from ${install_prefix}/bin..."
  cp -rv -- "${install_prefix}/bin/"* "${bin_dir}/"

  local -r rsync_exe="${bin_dir}/rsync.exe"
  if [[ ! -f "${rsync_exe}" ]]; then
    err "rsync.exe not found at ${rsync_exe}"
  fi

  log "Step 2: Resolving MSYS DLL dependencies..."
  # We extract actual file paths from ldd output and filter for MSYS DLLs (located in /usr/...).
  # Windows system DLLs (C:\Windows) are inherently present on the target machine and ignored.
  local -r ldd_output="${staging_dir}/.ldd_output"
  if ! ldd "${rsync_exe}" > "${ldd_output}"; then
    cat -- "${ldd_output}" >&2
    err "ldd failed on ${rsync_exe}"
  fi

  local dll_count=0
  local dll_name=""
  while IFS= read -r dll_path; do
    if [[ -n "${dll_path}" && -f "${dll_path}" ]]; then
      dll_name="$(basename -- "${dll_path}")"
      if [[ "${dll_name,,}" == "msys-2.0.dll" ]]; then
        log "  -> Copying fallback runtime: ${dll_name} -> runtime/msys-2.0.dll"
        cp -v -- "${dll_path}" "${runtime_dir}/msys-2.0.dll"
      else
        log "  -> Copying dependency: ${dll_name}"
        cp -v -- "${dll_path}" "${bin_dir}/"
        cp -v -- "${dll_path}" "${install_prefix}/bin/" || true
      fi
      dll_count=$((dll_count + 1))
    fi
  done < <(awk -v prefix="${msys_usr_dir}" 'index(tolower($3), tolower(prefix)) == 1 && tolower($3) ~ /\.dll$/ {print $3}' "${ldd_output}" | sort -u)
  rm -f -- "${ldd_output}"

  log "Copied $dll_count MSYS DLL dependencies."

  # Verify runtime DLL isolation invariants before archiving.
  if [[ -e "${bin_dir}/msys-2.0.dll" || -e "${bin_dir}/MSYS-2.0.DLL" ]]; then
    err "msys-2.0.dll must not be present in ${bin_dir}"
  fi
  if [[ -e "${install_prefix}/bin/msys-2.0.dll" || -e "${install_prefix}/bin/MSYS-2.0.DLL" ]]; then
    err "msys-2.0.dll must not be present in ${install_prefix}/bin"
  fi
  if [[ ! -f "${runtime_dir}/msys-2.0.dll" ]]; then
    err "Fallback runtime msys-2.0.dll missing from ${runtime_dir}"
  fi

  log "Step 2.5: Copying readme and versions..."
  local script_dir
  script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &> /dev/null && pwd)"
  local -r project_root="$(dirname -- "${script_dir}")"

  local -a zip_files=("bin" "runtime")

  if [[ -f "${project_root}/RELEASE_README.md" ]]; then
    cp "${project_root}/RELEASE_README.md" "${staging_dir}/README.md"
    zip_files+=("README.md")
  else
    log "Warning: RELEASE_README.md not found at ${project_root}/RELEASE_README.md"
  fi

  if [[ -f "${project_root}/RELEASE_VERSIONS.md" ]]; then
    cp "${project_root}/RELEASE_VERSIONS.md" "${staging_dir}/VERSIONS.md"
    zip_files+=("VERSIONS.md")
  else
    log "Warning: RELEASE_VERSIONS.md not found at ${project_root}/RELEASE_VERSIONS.md"
  fi

  if [[ -f "${project_root}/LICENSE" ]]; then
    cp "${project_root}/LICENSE" "${staging_dir}/LICENSE"
    zip_files+=("LICENSE")
  else
    log "Warning: LICENSE not found at ${project_root}/LICENSE"
  fi

  log "Step 3: Creating ZIP archive..."
  cd "${staging_dir}"

  # Remove an existing zip file if it exists to ensure a clean package
  rm -f "${output_zip}"
  zip -r "${output_zip}" "${zip_files[@]}"

  log "Step 4: Generating SHA256 checksum..."
  # Run sha256sum from the directory where the zip was created to ensure the filename in the hash file is just the basename.
  (cd "$(dirname "${output_zip}")" && sha256sum "$(basename "${output_zip}")" > "$(basename "${output_zip}").sha256")

  log "Packaging complete! Archive created at ${output_zip}"
  log "Checksum file: ${output_zip}.sha256"
}

main "$@"
