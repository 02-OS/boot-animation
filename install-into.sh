#!/usr/bin/env bash
# Copy the Zero Portal boot payload onto an archiso airootfs or installed root.
set -euo pipefail
umask 022

usage() {
  echo "Usage: install-into.sh [--activate] AIROOTFS" >&2
}

activate=0
dest=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --activate)
      activate=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "Unknown option: $1" >&2
      usage
      exit 1
      ;;
    *)
      if [[ -n "${dest}" ]]; then
        echo "Unexpected argument: $1" >&2
        usage
        exit 1
      fi
      dest="$1"
      shift
      ;;
  esac
done

if [[ -z "${dest}" || ! -d "${dest}" ]]; then
  usage
  exit 1
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
src="${root}/airootfs"
if [[ ! -d "${src}/etc/plymouth" || ! -d "${src}/usr/share/plymouth/themes/02-zero-portal" || ! -d "${src}/usr/share/gnome-shell/extensions/02-zero-portal@02os" ]]; then
  echo "Error: invalid payload layout under ${src}" >&2
  exit 1
fi

dest_real="$(cd "${dest}" && pwd -P)"
if [[ "${dest_real}" == "${root}" || "${dest_real}" == "${src}" ]]; then
  echo "Error: destination ${dest} cannot be the source repository" >&2
  exit 1
fi

if [[ ! -d "${dest_real}/etc" || ! -d "${dest_real}/usr" ]]; then
  echo "Error: ${dest} does not look like a valid AIROOTFS/root layout (expected etc/ and usr/)" >&2
  exit 1
fi

target_has_cmd() {
  local target_root="$1" cmd="$2"
  local candidate
  for candidate in \
    "${target_root}/usr/bin/${cmd}" \
    "${target_root}/usr/sbin/${cmd}" \
    "${target_root}/bin/${cmd}" \
    "${target_root}/sbin/${cmd}"; do
    if [[ -e "${candidate}" || -L "${candidate}" ]]; then
      return 0
    fi
  done
  return 1
}

if [[ "${activate}" -eq 1 ]]; then
  if [[ "${dest_real}" == "/" ]]; then
    for cmd in plymouth-set-default-theme mkinitcpio systemd-tmpfiles dconf; do
      if ! command -v "${cmd}" >/dev/null 2>&1; then
        echo "Error: --activate requires '${cmd}' in PATH" >&2
        exit 1
      fi
    done
    if [[ "${EUID}" -ne 0 ]]; then
      echo "Error: --activate on '/' requires root privileges" >&2
      exit 1
    fi
  else
    for host_cmd in arch-chroot systemd-tmpfiles; do
      if ! command -v "${host_cmd}" >/dev/null 2>&1; then
        echo "Error: --activate on a target rootfs requires '${host_cmd}' on the host" >&2
        exit 1
      fi
    done
    if [[ ! -e "${dest_real}/usr/bin/sh" && ! -L "${dest_real}/usr/bin/sh" ]]; then
      echo "Error: --activate requires either '/' or a runnable rootfs with /usr/bin/sh" >&2
      exit 1
    fi
    for target_cmd in plymouth-set-default-theme mkinitcpio dconf; do
      if ! target_has_cmd "${dest_real}" "${target_cmd}"; then
        echo "Error: --activate requires '${target_cmd}' inside ${dest_real}" >&2
        exit 1
      fi
    done
    if ! arch-chroot "${dest_real}" /usr/bin/sh -c 'exit 0' >/dev/null 2>&1; then
      echo "Error: --activate preflight failed: cannot execute chroot inside ${dest_real} (root privileges and a runnable rootfs are required)" >&2
      exit 1
    fi
  fi
fi

copy_payload_file() {
  local rel="$1"
  local src_file="${src}/${rel}"
  local dst_file="${dest_real}/${rel}"
  if [[ ! -f "${src_file}" || -L "${src_file}" ]]; then
    echo "Error: expected regular payload file ${src_file}" >&2
    exit 1
  fi
  if [[ "$(id -u)" -eq 0 ]]; then
    install -D -o 0 -g 0 -m 644 -- "${src_file}" "${dst_file}"
  else
    install -D -m 644 -- "${src_file}" "${dst_file}"
  fi
}

copy_payload_leaf_dir() {
  local rel="$1"
  local src_dir="${src}/${rel}"
  local dst_dir="${dest_real}/${rel}"
  mkdir -p -- "${dst_dir}"
  cp -a --no-preserve=ownership -- "${src_dir}/." "${dst_dir}/"
  if [[ "$(id -u)" -eq 0 ]]; then
    chown -hR 0:0 -- "${dst_dir}"
  fi
  find "${dst_dir}" -type d -exec chmod 755 -- {} +
  find "${dst_dir}" -type f -exec chmod 644 -- {} +
}

copy_payload_file "etc/plymouth/plymouthd.conf"
copy_payload_file "usr/lib/tmpfiles.d/02os-zero-portal.conf"
copy_payload_file "usr/share/02os/boot-splash.bmp"
copy_payload_leaf_dir "usr/share/plymouth/themes/02-zero-portal"
copy_payload_leaf_dir "usr/share/gnome-shell/extensions/02-zero-portal@02os"
echo "Installed 02 boot animation into ${dest_real}"

if [[ "${activate}" -eq 1 ]]; then
  if [[ "${dest_real}" == "/" ]]; then
    plymouth-set-default-theme 02-zero-portal
    if [[ -f /etc/plymouth/plymouthd.confe && ! -L /etc/plymouth/plymouthd.confe ]]; then
      rm -f -- /etc/plymouth/plymouthd.confe
    fi
    chown 0:0 -- /etc/plymouth/plymouthd.conf
    chmod 644 -- /etc/plymouth/plymouthd.conf
    mkinitcpio -P
    systemd-tmpfiles --create /usr/lib/tmpfiles.d/02os-zero-portal.conf
    dconf update
    echo "Activated 02-zero-portal theme, initramfs, tmpfiles, and dconf"
  else
    arch-chroot "${dest_real}" plymouth-set-default-theme 02-zero-portal
    if [[ -f "${dest_real}/etc/plymouth/plymouthd.confe" && ! -L "${dest_real}/etc/plymouth/plymouthd.confe" ]]; then
      rm -f -- "${dest_real}/etc/plymouth/plymouthd.confe"
    fi
    [[ "$(id -u)" -ne 0 ]] || chown 0:0 -- "${dest_real}/etc/plymouth/plymouthd.conf"
    chmod 644 -- "${dest_real}/etc/plymouth/plymouthd.conf"
    arch-chroot "${dest_real}" mkinitcpio -P
    systemd-tmpfiles --root="${dest_real}" --create /usr/lib/tmpfiles.d/02os-zero-portal.conf
    arch-chroot "${dest_real}" dconf update
    echo "Activated 02-zero-portal inside ${dest_real}"
  fi
else
  cat <<'EOF'
Post-install steps inside the target/installed system:
  plymouth-set-default-theme 02-zero-portal
  mkinitcpio -P
  systemd-tmpfiles --create /usr/lib/tmpfiles.d/02os-zero-portal.conf
  dconf update
EOF
fi
